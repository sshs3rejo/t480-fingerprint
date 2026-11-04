#!/bin/bash
# diagnose.sh - Diagnostica, reinicia e testa o sensor de digital do T480.
#
# Mostra o estado atual do serviço python-validity, verifica os patches,
# a regra udev, as units systemd e o PAM. Rode como root: sudo ./diagnose.sh
set -uo pipefail

FLASH=/usr/lib/python3.14/site-packages/validitysensor/flash.py
INIT=/usr/lib/python3.14/site-packages/validitysensor/init.py
UDEV=/etc/udev/rules.d/99-fingerprint-nosuspend.rules
PAM=/etc/pam.d/system-auth

USER="${SUDO_USER:-$(logname 2>/dev/null)}"

echo "=============================================="
echo " Diagnóstico do sensor de digital (06cb:009a)"
echo "=============================================="

echo -e "\n[1] Sensor no USB (lsusb):"
lsusb 2>/dev/null | grep -i "06cb:009a" || echo "  !! sensor NAO detectado no USB"

echo -e "\n[2] Estado do serviço python3-validity:"
systemctl status python3-validity --no-pager 2>/dev/null | grep -E "Active:|Main PID:|restart counter" \
  || echo "  !! serviço sem status"
echo "  is-active: $(systemctl is-active python3-validity 2>/dev/null)"
echo "  NRestarts: $(systemctl show python3-validity -p NRestarts 2>/dev/null | cut -d= -f2)"

echo -e "\n[3] Patches aplicados no python-validity:"
{
  grep -q "Flash info response too short" "$FLASH" 2>/dev/null && echo "  ✔ flash vazio (3e)" || echo "  ✘ flash vazio"
  grep -q "0x4f and rsp\[1\] == 0x04" "$FLASH" 2>/dev/null && echo "  ✔ assinatura inválida (044f)" || echo "  ✘ assinatura inválida"
  grep -q "_send_init_retry" "$INIT" 2>/dev/null && echo "  ✔ retry send_init + reordenação" || echo "  ✘ retry send_init"
} 2>/dev/null || echo "  !! pacote validitysensor nao encontrado"

echo -e "\n[4] Regra udev (autosuspend):"
if [ -f "$UDEV" ]; then
  if grep -Fq 'ENV{DEVTYPE}=="usb_device"' "$UDEV" && grep -Fq 'TEST=="power/control"' "$UDEV"; then
    echo "  ✔ regra udev corrigida"
  else
    echo "  ✘ regra udev antiga (rode fix-all.sh)"
  fi
  for d in /sys/bus/usb/devices/*/idVendor; do
    [ -r "$d" ] || continue
    [ "$(cat "$d" 2>/dev/null)" = "06cb" ] || continue
    dev=${d%/idVendor}
    [ "$(cat "$dev/idProduct" 2>/dev/null)" = "009a" ] || continue
    echo "  power/control: $(cat "$dev/power/control" 2>/dev/null || echo desconhecido)"
  done
else
  echo "  ✘ regra udev ausente (rode fix-all.sh)"
fi

echo -e "\n[5] Units systemd:"
fprintd_state=$(systemctl show fprintd.service -p UnitFileState --value 2>/dev/null)
if [ "$fprintd_state" = "masked" ]; then
  echo "  ✔ fprintd.service mascarado"
else
  echo "  ✘ fprintd.service não mascarado (estado: ${fprintd_state:-desconhecido})"
fi
for svc in open-fprintd python3-validity; do
  if systemctl show "$svc.service" -p ExecStart --value 2>/dev/null | grep -q -- '--debug'; then
    echo "  ✘ $svc.service ainda usa --debug"
  else
    echo "  ✔ $svc.service sem --debug"
  fi
done

echo -e "\n[6] PAM (system-auth):"
pam_line=$(grep -E '^auth[[:space:]]+sufficient[[:space:]]+pam_fprintd\.so' "$PAM" 2>/dev/null)
if [ -n "$pam_line" ]; then
  echo "  $pam_line"
  case "$pam_line" in
    *max-tries=3*timeout=10*) echo "  ✔ opções max-tries=3 timeout=10 presentes" ;;
    *) echo "  ✘ sem max-tries/timeout (rode fix-all.sh)" ;;
  esac
else
  echo "  ✘ linha pam_fprintd.so ausente (rode fix-all.sh)"
fi

echo -e "\n[7] Dispositivos cadastrados (fprintd-list $USER):"
if [ -n "$USER" ]; then
  fprintd-list "$USER" 2>&1 || echo "  (fprintd-list falhou)"
else
  fprintd-list 2>&1
fi

echo -e "\n[8] Últimos erros do serviço:"
journalctl -u python3-validity --no-pager -n 40 2>/dev/null \
  | grep -E "Traceback|Exception:|Error" | tail -5 || echo "  (sem erros recentes)"

echo ""
echo "Dica: se o sensor aparecer, cadastre: fprintd-enroll"
