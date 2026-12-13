#!/usr/bin/env bash
# configure_gateway.sh
# Automatiza 4.3 (leer EUI con chip_id) + 5 (inyectar gateway_ID y destino
# del servidor de red en global_conf.json) a partir de una plantilla del repo.
#
# Uso:
#   ./configure_gateway.sh [opciones]
#
# Opciones (todas opcionales; también por variable de entorno):
#   --template FILE   Plantilla global_conf (def: <dir del script>/global_conf.template.json)
#   --output FILE     Fichero generado    (def: $HAL_DIR/packet_forwarder/global_conf.json)
#   --hal-dir DIR     Raíz del repo sx1302_hal (def: carpeta padre de este script)
#   --spi DEV         Dispositivo SPI     (def: /dev/spidev0.0)
#   --server HOST     server_address      (def: el que traiga la plantilla)
#   --port N          serv_port_up/down   (def: el que traiga la plantilla)
#   --eui HEX16       Saltar lectura por SPI y usar este EUI
#   --print-eui       Solo mostrar el EUI y salir
#
# Ejemplos:
#   sudo ./configure_gateway.sh
#   sudo ./configure_gateway.sh --server 127.0.0.1            # ChirpStack local
#   sudo ./configure_gateway.sh --server eu1.cloud.thethings.network

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# El script vive dentro del repo sx1302_hal (p. ej. packet_forwarder/): deduce la raíz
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
    *) echo "Opción desconocida: $1" >&2; exit 1 ;;
  esac
done

OUTPUT="${OUTPUT:-$HAL_DIR/packet_forwarder/global_conf.json}"

# ---------- 4.3: obtener el EUI ----------
if [ -z "$EUI" ]; then
  CHIP_DIR="$HAL_DIR/util_chip_id"
  [ -x "$CHIP_DIR/chip_id" ] || { echo "ERROR: no existe $CHIP_DIR/chip_id (¿compilado el HAL?)" >&2; exit 1; }

  # Si el packet_forwarder está corriendo, el SPI está ocupado
  if systemctl is-active --quiet lora-gateway 2>/dev/null; then
    echo "ERROR: lora-gateway está activo y ocupa el SPI. Páralo (sudo systemctl stop lora-gateway) o usa --eui." >&2
    exit 1
  fi

  # Subshell: no cambiamos el directorio del script (rutas relativas de --template/--output)
  OUT="$(cd "$CHIP_DIR" && ./reset_lgw.sh start >/dev/null && ./chip_id -d "$SPI_DEV" 2>&1)" \
    || { echo "$OUT" >&2; echo "ERROR: chip_id falló" >&2; exit 1; }
  EUI="$(printf '%s\n' "$OUT" | grep -ioE 'EUI: *0x[0-9a-f]{16}' | head -n1 | grep -oiE '[0-9a-f]{16}$' || true)"
fi

EUI="$(printf '%s' "$EUI" | tr -d '[:space:]' | sed 's/^0[xX]//' | tr 'a-f' 'A-F')"
if ! printf '%s' "$EUI" | grep -qE '^[0-9A-F]{16}$'; then
  echo "ERROR: EUI no válido: '$EUI'" >&2
  exit 1
fi

echo "Gateway EUI: $EUI"
[ "$PRINT_ONLY" -eq 1 ] && exit 0

# ---------- 5: generar global_conf.json ----------
[ -f "$TEMPLATE" ] || { echo "ERROR: no existe la plantilla $TEMPLATE" >&2; exit 1; }
command -v python3 >/dev/null || { echo "ERROR: falta python3" >&2; exit 1; }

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
echo "Generado: $OUTPUT (server: $(python3 -c "import json;print(json.load(open('$OUTPUT'))['gateway_conf']['server_address'])"))"
