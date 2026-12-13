#!/bin/sh

# Pines específicos del Waveshare SX1302 LoRaWAN Gateway HAT
SX1302_RESET_PIN=17     # Pin físico 11 (Reset SX1302)
SX1302_POWER_EN_PIN=18  # Pin físico 12 (Habilitación Mini-PCIe)

WAIT_GPIO() {
    sleep 0.1
}

reset() {
    echo "Ejecutando secuencia de reset en SX1302 (GPIO$SX1302_RESET_PIN, PWR GPIO$SX1302_POWER_EN_PIN)..."
    # Encender alimentación del módulo Mini-PCIe
    gpioset gpiochip0 $SX1302_POWER_EN_PIN=1
    WAIT_GPIO

    # Pulso de reset en SX1302
    gpioset gpiochip0 $SX1302_RESET_PIN=1
    WAIT_GPIO
    gpioset gpiochip0 $SX1302_RESET_PIN=0
    WAIT_GPIO
}

case "$1" in
    start)
        reset
        ;;
    stop)
        gpioset gpiochip0 $SX1302_RESET_PIN=0
        gpioset gpiochip0 $SX1302_POWER_EN_PIN=0
        ;;
    *)
        echo "Uso: $0 {start|stop}"
        exit 1
        ;;
esac
exit 0