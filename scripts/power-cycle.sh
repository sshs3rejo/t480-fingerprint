#!/bin/bash
# power-cycle.sh - Des-trava o sensor de digital (06cb:009a) via power-cycle USB.
#
# Quando o sensor "trava" (fica sem responder / timeout USB / loop de restart),
# um power-cycle USB via sysfs recria o estado do dispositivo. Rode como root:
#   sudo ./power-cycle.sh
set -uo pipefail

echo ">>> Power-cycle do sensor de digital $(date)"
echo ">>> 1/2 parando serviço"
systemctl stop python3-validity 2>/dev/null || true

DEV=""
for cand in /sys/bus/usb/devices/[0-9]*; do
  [ -d "$cand" ] || continue
  v=$(cat "$cand/idVendor" 2>/dev/null); p=$(cat "$cand/idProduct" 2>/dev/null)
  if [ "$v" = "06cb" ] && [ "$p" = "009a" ]; then DEV=$(basename "$cand"); break; fi
done
if [ -z "$DEV" ]; then
  echo "!! sensor 06cb:009a nao encontrado no sysfs"
  exit 1
fi

echo ">>> 2/2 power-cycle USB em $DEV"
echo 0 > "/sys/bus/usb/devices/$DEV/authorized"; echo "   authorized=0"
sleep 2
echo 1 > "/sys/bus/usb/devices/$DEV/authorized"; echo "   authorized=1"
sleep 3
echo "on" > "/sys/bus/usb/devices/$DEV/power/control" 2>/dev/null || true
echo "   power/control: $(cat /sys/bus/usb/devices/$DEV/power/control 2>/dev/null)"

echo ""
echo ">>> Reiniciando serviço e testando"
systemctl reset-failed python3-validity 2>/dev/null || true
systemctl restart python3-validity
sleep 6

echo ">>> Estado: $(systemctl is-active python3-validity)"
systemctl status python3-validity --no-pager | grep -E "Active:|Main PID:|restart counter" || true

echo ""
echo ">>> Teste:"
U="${SUDO_USER:-$(logname 2>/dev/null)}"
fprintd-list "$U" 2>/dev/null || fprintd-list 2>&1
echo ""
echo "Se o sensor continuar travado, tente: sudo /usr/share/python-validity/playground/factory-reset.py"
