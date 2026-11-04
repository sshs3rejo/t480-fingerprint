#!/bin/bash
# ============================================================================
#  fix-all.sh - Consolida TODAS as correcoes do sensor de digital T480
#               (Validity 06cb:009a / python-validity 0.15)
#
#  Corrige: https://github.com/uunicorn/python-validity/issues/272
#  - Autosuspend USB (timeout)
#  - Flash vazio (struct.error / unpack)
#  - Ordem errada do open_common (upload antes de formatar)
#  - Busy transitivo no send_init (01 -> 04d9)
#  - Particao 2 com assinatura invalida (044f)
#
#  IDEMPOTENTE: pode rodar quantas vezes quiser, inclusive apos atualizar o
#  pacote python-validity (os patches sao reaplicados se faltarem).
#
#  Uso: sudo ./fix-all.sh [--power-cycle] [--firmware]
#       --power-cycle : faz power-cycle USB antes (para sensor travado)
#       --firmware    : re-baixa o firmware do sensor
# ============================================================================
set -euo pipefail

FLASH=/usr/lib/python3.14/site-packages/validitysensor/flash.py
INIT=/usr/lib/python3.14/site-packages/validitysensor/init.py
UDEV=/etc/udev/rules.d/99-fingerprint-nosuspend.rules
PAM=/etc/pam.d/system-auth
DEV_ID="06cb:009a"

POWER_CYCLE=0
DO_FIRMWARE=0
for a in "$@"; do
  case "$a" in
    --power-cycle) POWER_CYCLE=1 ;;
    --firmware)    DO_FIRMWARE=1 ;;
  esac
done

log(){ echo -e "\e[1;34m>> $*\e[0m"; }
ok(){  echo -e "   \e[32mOK\e[0m $*"; }
warn(){ echo -e "   \e[33m!! $*\e[0m"; }

[ "$(id -u)" = 0 ] || { echo "Rode como root: sudo $0"; exit 1; }

# --------------------------------------------------------------------------
log "1/7 Corrigindo regra udev (desativa autosuspend do sensor)"
UDEV_RULE='ACTION=="add|change", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTRS{idVendor}=="06cb", ATTRS{idProduct}=="009a", TEST=="power/control", ATTR{power/control}="on"'
if [ -f "$UDEV" ] && [ "$(cat "$UDEV")" = "$UDEV_RULE" ]; then
  ok "regra udev ja esta correta: $UDEV"
else
  printf '%s\n' "$UDEV_RULE" > "$UDEV"
  udevadm control --reload-rules || warn "falha ao recarregar regras udev"
  udevadm trigger --subsystem-match=usb --attr-match=idVendor=06cb 2>/dev/null || udevadm trigger || true
  if udevadm verify "$UDEV" >/dev/null 2>&1; then
    ok "regra udev criada/atualizada e validada"
  else
    ok "regra udev criada/atualizada"
  fi
fi

# --------------------------------------------------------------------------
log "2/7 Corrigindo PAM e units systemd"
PAM_LINE='auth       sufficient   pam_fprintd.so max-tries=3 timeout=10'
if [ -f "$PAM" ]; then
  if grep -q "pam_fprintd.so" "$PAM"; then
    sed -i -E "s|^auth[[:space:]]+sufficient[[:space:]]+pam_fprintd\\.so.*$|$PAM_LINE|" "$PAM"
    ok "linha do PAM atualizada: max-tries=3 timeout=10"
  else
    sed -i "1a $PAM_LINE" "$PAM"
    ok "linha do PAM adicionada: max-tries=3 timeout=10"
  fi
else
  warn "arquivo $PAM nao encontrado; PAM nao configurado"
fi

systemctl mask fprintd.service 2>/dev/null || warn "nao foi possivel mascarar fprintd.service"
systemctl reset-failed fprintd.service 2>/dev/null || true
mkdir -p /etc/systemd/system/open-fprintd.service.d \
         /etc/systemd/system/python3-validity.service.d
cat > /etc/systemd/system/open-fprintd.service.d/no-debug.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/lib/open-fprintd/open-fprintd
EOF
cat > /etc/systemd/system/python3-validity.service.d/no-debug.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/lib/python3-validity/dbus-service
EOF
systemctl daemon-reload
ok "fprintd.service mascarado e drop-ins sem --debug instalados"

# --------------------------------------------------------------------------
log "3/7 Baixando firmware do sensor (opcional: --firmware)"
if [ "$DO_FIRMWARE" = 1 ]; then
  systemctl stop python3-validity 2>/dev/null || true
  validity-sensors-firmware && ok "firmware baixado" || warn "falha ao baixar firmware"
else
  ok "pulado (use --firmware se quiser re-baixar)"
fi

# --------------------------------------------------------------------------
log "4/7 Power-cycle USB (opcional: --power-cycle)"
if [ "$POWER_CYCLE" = 1 ]; then
  DEV=""
  for cand in /sys/bus/usb/devices/[0-9]*; do
    [ -d "$cand" ] || continue
    v=$(cat "$cand/idVendor" 2>/dev/null); p=$(cat "$cand/idProduct" 2>/dev/null)
    if [ "$v" = "06cb" ] && [ "$p" = "009a" ]; then DEV=$(basename "$cand"); break; fi
  done
  if [ -n "$DEV" ]; then
    systemctl stop python3-validity 2>/dev/null || true
    echo 0 > "/sys/bus/usb/devices/$DEV/authorized"; sleep 2
    echo 1 > "/sys/bus/usb/devices/$DEV/authorized"; sleep 3
    echo on > "/sys/bus/usb/devices/$DEV/power/control" 2>/dev/null || true
    ok "power-cycle USB em $DEV"
  else
    warn "sensor $DEV_ID nao encontrado, pulando power-cycle"
  fi
else
  ok "pulado (use --power-cycle se o sensor travar)"
fi

# --------------------------------------------------------------------------
log "5/7 Aplicando patches no python-validity"
[ -f "$FLASH.bak-272" ] || { cp -a "$FLASH" "$FLASH.bak-272"; ok "backup flash.py"; }
[ -f "$INIT.bak-272" ]  || { cp -a "$INIT"  "$INIT.bak-272";  ok "backup init.py"; }

# --- 4.1 flash.py: tolerar flash vazio (resposta curta ao comando 3e)
python3 - "$FLASH" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
if "Flash info response too short" in s:
    sys.exit(0)  # ja aplicado
if "import logging" not in s:
    s = s.replace("import typing", "import typing\nimport logging", 1)
old = """def get_flash_info():
    rsp = tls.cmd(unhex('3e'))
    assert_status(rsp)
    rsp = rsp[2:]
    hdr = rsp[:0xe]
"""
new = """def get_flash_info():
    rsp = tls.cmd(unhex('3e'))
    assert_status(rsp)
    rsp = rsp[2:]
    if len(rsp) < 0xe:
        logging.info('Flash info response too short (%d bytes); assuming uninitialized flash' % len(rsp))
        return FlashInfo(None, 0, 0, 0, 0, [])
    hdr = rsp[:0xe]
"""
assert old in s, "flash.py: padrao 4.1 nao encontrado"
open(p, 'w').write(s.replace(old, new))
PYEOF
[ $? = 0 ] && ok "flash.py: tolerancia a flash vazio"

# --- 4.2 flash.py: tratar particao 2 com assinatura invalida (044f)
python3 - "$FLASH" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
if "0x4f and rsp[1] == 0x04" in s:
    sys.exit(0)  # ja aplicado
old = """    if len(rsp) == 2 and rsp[1] == 4 and rsp[0] == 0xb0:
        return None

    assert_status(rsp)
"""
new = """    if len(rsp) == 2 and rsp[1] == 4 and rsp[0] == 0xb0:
        return None

    if len(rsp) == 2 and rsp[0] == 0x4f and rsp[1] == 0x04:
        import logging as _l
        _l.warning('Partition %d has invalid signature (0x044f); treating as empty' % partition)
        return None

    assert_status(rsp)
"""
assert old in s, "flash.py: padrao 4.2 nao encontrado"
open(p, 'w').write(s.replace(old, new))
PYEOF
[ $? = 0 ] && ok "flash.py: assinatura invalida (044f) tratada"

# --- 4.3 init.py: reordenar open_common + retry no send_init
python3 - "$INIT" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
if "_send_init_retry" in s:
    sys.exit(0)  # ja aplicado (reordenacao + retry presentes)
old = """def open_common():
    init_data_dir()
    init_flash()
    usb.send_init()
"""
new = """def _send_init_retry():
    # issue #272: sensor responde busy/erro nos primeiros comandos apos
    # power-cycle. Tenta varias vezes antes de desistir.
    import time
    last = None
    for attempt in range(8):
        try:
            usb.send_init()
            return
        except Exception as e:
            last = e
            time.sleep(2)
    raise last


def open_common():
    init_data_dir()
    _send_init_retry()
    init_flash()
"""
assert old in s, "init.py: padrao 4.3 nao encontrado"
open(p, 'w').write(s.replace(old, new))
PYEOF
[ $? = 0 ] && ok "init.py: reordenacao + retry do send_init"

# --------------------------------------------------------------------------
log "6/7 Reiniciando os servicos"
python3 -m py_compile "$FLASH" "$INIT" && ok "sintaxe dos patched .py OK" \
  || { warn "FALHA de sintaxe! restaurando backups"; cp -a "$FLASH.bak-272" "$FLASH"; cp -a "$INIT.bak-272" "$INIT"; exit 1; }

systemctl stop python3-validity 2>/dev/null || true
systemctl reset-failed python3-validity 2>/dev/null || true
systemctl restart open-fprintd.service
systemctl restart python3-validity.service
sleep 2

echo -n "   aguardando inicializacao..."
for i in $(seq 1 15); do
  sleep 2
  if ! systemctl is-active python3-validity >/dev/null 2>&1; then
    echo; warn "serviço morreu em t+$((i*2))s (veja log abaixo)"; break
  fi
  echo -n "."
done
echo
echo "   Estado: $(systemctl is-active python3-validity)"
systemctl status python3-validity --no-pager | grep -E "Active:|Main PID:|restart counter" || true

# --------------------------------------------------------------------------
log "7/7 Teste (fprintd-list)"
sleep 2
fprintd-list "$SUDO_USER" 2>/dev/null || fprintd-list "$(logname 2>/dev/null)" 2>/dev/null || fprintd-list || true

echo ""
echo "== Estado das correcoes =="
FP_STATE=$(systemctl show fprintd.service -p UnitFileState --value 2>/dev/null)
echo "   fprintd.service: ${FP_STATE:-desconhecido}"
if systemctl show open-fprintd.service python3-validity.service -p ExecStart --value 2>/dev/null | grep -q -- '--debug'; then
  warn "algum servico ainda usa --debug"
else
  ok "servicos sem --debug"
fi

echo ""
echo "== Ultimos erros (se houver) =="
journalctl -u python3-validity --no-pager -n 30 | grep -E "Traceback|Exception:|Error" | tail -5 || true

echo ""
echo "== Concluido =="
if systemctl is-active python3-validity >/dev/null 2>&1 \
   && fprintd-list "$(logname 2>/dev/null || echo "$SUDO_USER")" 2>/dev/null | grep -q "found 1 devices"; then
  echo "   Sensor OK! Cadastre o dedo:  fprintd-enroll"
  echo "   Teste a autenticacao:        sudo -v"
else
  echo "   Sensor ainda nao completamente funcional."
  echo "   Dicas: sudo $0 --power-cycle   ou   sudo $0 --firmware"
  echo "   Se persistir, rode: sudo $0 --power-cycle --firmware"
fi
