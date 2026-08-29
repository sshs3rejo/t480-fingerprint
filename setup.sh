#!/bin/bash
# ============================================================================
#  setup.sh - Instala o driver do sensor de digital do ThinkPad T480
#             (Synaptics Validity 06cb:009a) no Arch Linux e aplica as
#             correcoes automaticamente.
#
#  Uso: ./setup.sh
#  Depois: sudo fprintd-enroll
# ============================================================================
set -euo pipefail

SENSOR_VENDOR="06cb"
SENSOR_PRODUCT="009a"

echo "=== T480 Fingerprint Setup ==="
echo ""

# ---------------------------------------------------------------------------
# 1. Verificar presenca do sensor
# ---------------------------------------------------------------------------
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
    echo "Sensor $SENSOR_VENDOR:$SENSOR_PRODUCT nao encontrado."
    echo "Este script e especifico para o leitor Synaptics do T480."
    exit 1
fi
echo "Sensor $SENSOR_VENDOR:$SENSOR_PRODUCT detectado."

# ---------------------------------------------------------------------------
# 2. Verificar yay
# ---------------------------------------------------------------------------
if ! command -v yay &>/dev/null; then
    echo "yay nao encontrado. Instale primeiro:"
    echo "  sudo pacman -S --needed git base-devel"
    echo "  git clone https://aur.archlinux.org/yay.git /tmp/yay"
    echo "  cd /tmp/yay && makepkg -si"
    exit 1
fi

# ---------------------------------------------------------------------------
# 3. Limpar bibliotecas antigas (incompativeis com 06cb:009a)
# ---------------------------------------------------------------------------
echo "[1/5] Limpando bibliotecas antigas..."
sudo rm -f /usr/lib/libfprint-2.so /usr/lib/libfprint-2.so.2 /usr/lib/libfprint-2.so.2.0.0
sudo rm -f /usr/lib/libfprint-2-tod.so /usr/lib/libfprint-2-tod.so.1
sudo rm -f /usr/lib/pkgconfig/libfprint-2*.pc
sudo ldconfig 2>/dev/null
echo "  OK"

# ---------------------------------------------------------------------------
# 4. Instalar libfprint (padrao) e remover fprintd (conflita com open-fprintd)
# ---------------------------------------------------------------------------
echo "[2/5] Instalando libfprint..."
sudo pacman -S --noconfirm libfprint
echo "  OK"

echo "[3/5] Removendo fprintd padrao..."
sudo pacman -Rdd --noconfirm fprintd 2>/dev/null || true
echo "  OK"

# ---------------------------------------------------------------------------
# 5. Instalar python-validity (puxa open-fprintd + fprintd-clients)
# ---------------------------------------------------------------------------
echo "[4/5] Instalando python-validity..."
yay -S --noconfirm python-validity
echo "  OK"

# ---------------------------------------------------------------------------
# 6. Ativar servicos e configurar PAM
# ---------------------------------------------------------------------------
echo "[5/5] Ativando servicos e configurando PAM..."
sudo systemctl enable --now python3-validity.service
sudo systemctl enable --now open-fprintd.service
sudo systemctl enable open-fprintd-resume.service open-fprintd-suspend.service 2>/dev/null || true
if ! grep -q "pam_fprintd.so" /etc/pam.d/system-auth 2>/dev/null; then
    sudo sed -i '1a auth       sufficient   pam_fprintd.so' /etc/pam.d/system-auth
fi
echo "  OK"

# ---------------------------------------------------------------------------
# 7. Aplicar correcoes (issue #272) - necessario para o 06cb:009a funcionar
# ---------------------------------------------------------------------------
echo ""
echo "--------------------------------------------------------------------------------"
echo " IMPORTANTE: aplicando correcoes do sensor 06cb:009a (issue #272)"
echo " Sem isso, o sensor fica em restarta-loop ('list_devices failed')."
echo "--------------------------------------------------------------------------------"
sudo bash "$(dirname "$0")/fix-all.sh"
echo ""
echo "=== Instalacao concluida. Agora cadastre seu dedo: ==="
echo "  sudo fprintd-enroll"
echo "  sudo whoami   # testa a autenticacao"
