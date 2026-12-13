#!/usr/bin/env bash
# configure_gateway.sh
# Automates 4.3 (read the EUI with chip_id) + 5 (inject gateway_ID and the
# network server target into global_conf.json) from a template in the repo.
#
# Usage:
#   ./configure_gateway.sh [options]
#
# Options (all optional; can also be set via environment variables):
#   --template FILE   global_conf template (def: <script dir>/global_conf.template.json)
#   --output FILE     generated file      (def: $HAL_DIR/packet_forwarder/global_conf.json)
#   --hal-dir DIR     sx1302_hal repo root (def: parent folder of this script)
#   --spi DEV         SPI device           (def: /dev/spidev0.0)
#   --server HOST     server_address      (def: the one in the template)
#   --port N          serv_port_up/down   (def: the one in the template)
#   --eui HEX16       Skip the SPI read and use this EUI
#   --print-eui       Only print the EUI and exit
#
# Examples:
#   sudo ./configure_gateway.sh
#   sudo ./configure_gateway.sh --server 127.0.0.1            # Local ChirpStack
#   sudo ./configure_gateway.sh --server eu1.cloud.thethings.network

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The script lives inside the sx1302_hal repo (e.g. packet_forwarder/): infer the root
HAL_DIR="${HAL_DIR:-$(cd "$SCRIPT_DIR/.." && pwd)}"
SPI_DEV="${SPI_DEV:-/dev/spidev0.0}"
TEMPLATE="${TEMPLATE:-$SCRIPT_DIR/global_conf.template.json}"
OUTPUT="${OUTPUT:-}"
SERVER=""
PORT=""
EUI=""
PRINT_ONLY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --template)  TEMPLATE="$2"; shift 2 ;;
    --output)    OUTPUT="$2"; shift 2 ;;
    --hal-dir)   HAL_DIR="$2"; shift 2 ;;
    --spi)       SPI_DEV="$2"; shift 2 ;;
    --server)    SERVER="$2"; shift 2 ;;
    --port)      PORT="$2"; shift 2 ;;
    --eui)       EUI="$2"; shift 2 ;;
    --print-eui) PRINT_ONLY=1; shift ;;
    -h|--help)   sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

OUTPUT="${OUTPUT:-$HAL_DIR/packet_forwarder/global_conf.json}"

# ---------- 4.3: get the EUI ----------
if [ -z "$EUI" ]; then
  CHIP_DIR="$HAL_DIR/util_chip_id"
  [ -x "$CHIP_DIR/chip_id" ] || { echo "ERROR: $CHIP_DIR/chip_id not found (was the HAL compiled?)" >&2; exit 1; }

  # If the packet_forwarder is running, the SPI is busy
  if systemctl is-active --quiet lora-gateway 2>/dev/null; then
    echo "ERROR: lora-gateway is active and using the SPI. Stop it (sudo systemctl stop lora-gateway) or use --eui." >&2
    exit 1
  fi

  # Subshell: do not change the script's directory (relative --template/--output paths)
  OUT="$(cd "$CHIP_DIR" && ./reset_lgw.sh start >/dev/null && ./chip_id -d "$SPI_DEV" 2>&1)" \
    || { echo "$OUT" >&2; echo "ERROR: chip_id failed" >&2; exit 1; }
  EUI="$(printf '%s\n' "$OUT" | grep -ioE 'EUI: *0x[0-9a-f]{16}' | head -n1 | grep -oiE '[0-9a-f]{16}$' || true)"
fi

EUI="$(printf '%s' "$EUI" | tr -d '[:space:]' | sed 's/^0[xX]//' | tr 'a-f' 'A-F')"
if ! printf '%s' "$EUI" | grep -qE '^[0-9A-F]{16}$'; then
  echo "ERROR: invalid EUI: '$EUI'" >&2
  exit 1
fi

echo "Gateway EUI: $EUI"
[ "$PRINT_ONLY" -eq 1 ] && exit 0

# ---------- 5: generate global_conf.json ----------
[ -f "$TEMPLATE" ] || { echo "ERROR: template not found: $TEMPLATE" >&2; exit 1; }
command -v python3 >/dev/null || { echo "ERROR: python3 is missing" >&2; exit 1; }

mkdir -p "$(dirname "$OUTPUT")"
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

EUI="$EUI" SERVER="$SERVER" PORT="$PORT" TEMPLATE="$TEMPLATE" python3 - > "$TMP" <<'PY'
import json, os
with open(os.environ["TEMPLATE"]) as f:
    conf = json.load(f)
gw = conf.setdefault("gateway_conf", {})
gw["gateway_ID"] = os.environ["EUI"]
if os.environ.get("SERVER"):
    gw["server_address"] = os.environ["SERVER"]
if os.environ.get("PORT"):
    gw["serv_port_up"] = gw["serv_port_down"] = int(os.environ["PORT"])
print(json.dumps(conf, indent=4))
PY

install -m 0644 "$TMP" "$OUTPUT"
echo "Generated: $OUTPUT (server: $(python3 -c "import json;print(json.load(open('$OUTPUT'))['gateway_conf']['server_address'])"))"
