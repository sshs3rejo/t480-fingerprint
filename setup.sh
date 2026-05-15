#!/bin/bash
set -e

SENSOR_VENDOR="06cb"
SENSOR_PRODUCT="009a"

echo "=== T480 Fingerprint Setup ==="
echo ""

# Detect sensor
detected=false
for d in /sys/bus/usb/devices/*/idVendor; do
    v=$(cat "$d" 2>/dev/null)
    p=$(cat "$(dirname "$d")/idProduct" 2>/dev/null)
    if [ "$v" = "$SENSOR_VENDOR" ] && [ "$p" = "$SENSOR_PRODUCT" ]; then
        detected=true
        break
    fi
done

if ! $detected; then
    echo "Sensor $SENSOR_VENDOR:$SENSOR_PRODUCT não encontrado."
    echo "Este script é específico para o leitor Synaptics do T480."
    exit 1
fi
echo "Sensor $SENSOR_VENDOR:$SENSOR_PRODUCT detectado."
echo ""

# Check yay
if ! command -v yay &>/dev/null; then
    echo "yay não encontrado. Instale primeiro:"
    echo "  sudo pacman -S --needed git base-devel"
    echo "  git clone https://aur.archlinux.org/yay.git /tmp/yay"
    echo "  cd /tmp/yay && makepkg -si"
    exit 1
fi

# 1. Cleanup
echo "[1/5] Limpando bibliotecas antigas..."
sudo rm -f /usr/lib/libfprint-2.so /usr/lib/libfprint-2.so.2 /usr/lib/libfprint-2.so.2.0.0
sudo rm -f /usr/lib/libfprint-2-tod.so /usr/lib/libfprint-2-tod.so.1
sudo rm -f /usr/lib/pkgconfig/libfprint-2*.pc
sudo ldconfig 2>/dev/null
echo "  OK"
echo ""

# 2. Install standard libfprint
echo "[2/5] Instalando libfprint..."
sudo pacman -S --noconfirm libfprint
echo "  OK"
echo ""

# 3. Remove standard fprintd (conflicts with open-fprintd)
echo "[3/5] Removendo fprintd padrão..."
sudo pacman -Rdd --noconfirm fprintd 2>/dev/null || true
echo "  OK"
echo ""

# 4. Install python-validity (pulls open-fprintd + fprintd-clients)
echo "[4/5] Instalando python-validity..."
yay -S --noconfirm python-validity
echo "  OK"
echo ""

# 5. Enable services + PAM
echo "[5/5] Ativando serviços e configurando PAM..."
sudo systemctl enable --now python3-validity.service
sudo systemctl enable --now open-fprintd.service
sudo systemctl enable open-fprintd-resume.service open-fprintd-suspend.service 2>/dev/null || true
if ! grep -q "pam_fprintd.so" /etc/pam.d/system-auth; then
    sudo sed -i '1a auth       sufficient   pam_fprintd.so' /etc/pam.d/system-auth
fi
echo "  OK"
echo ""

sleep 2
fprintd-list "$USER"

echo ""
echo "=== Pronto! ==="
echo "Cadastre seu dedo: fprintd-enroll"
echo "Teste: sudo whoami"
