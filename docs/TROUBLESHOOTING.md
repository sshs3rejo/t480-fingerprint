# Solução de problemas

Este guia cobre os problemas mais comuns com o sensor de digital `06cb:009a` do ThinkPad T480 e como resolvê-los.

> **Dica geral:** para um diagnóstico rápido, rode `sudo ./scripts/diagnose.sh`.

---

## Índice de sintomas

- [`list_devices failed: / No devices found`](#1-list_devices-failed--no-devices-found)
- [`USBTimeoutError: [Errno 110] Operation timed out`](#2-usbtimeouterror-errno-110-operation-timed-out)
- [`struct.error: unpack requires a buffer of 14 bytes`](#3-structerror-unpack-requires-a-buffer-of-14-bytes)
- [`Exception: Failed: 04d9` / `Failed: 2faa` / `Failed: 1c43`](#4-exception-failed-04d9--failed-2faa--failed-1c43)
- [`Signature validation failed: 044f` (ou `0x4f04`)](#5-signature-validation-failed-044f-ou-0x4f04)
- [`Refusing to start more than 10 times per minute`](#6-refusing-to-start-more-than-10-times-per-minute)
- [Sensor para de funcionar após atualizar o sistema](#7-sensor-para-de-funcionar-após-atualizar-o-sistema)
- [Alerta "desbloqueado por outro meio sem senha" (KWallet / gnome-keyring)](#8-alerta-desbloqueado-por-outro-meio-sem-senha-kwallet--gnome-keyring)
- [`Two services allocated for the same bus name net.reactivated.Fprint`](#9-two-services-allocated-for-the-same-bus-name-netreactivatedfprint)
- [Journal gigante / `DEBUG:root` / hex dump TLS](#10-journal-gigante--debugroot--hex-dump-tls)

---

## 1. `list_devices failed: / No devices found`

Este é o erro **mais comum**. Significa que o `open-fprintd.service` está rodando, mas o `python3-validity.service` (que conversa com o sensor) **crashou** e entrou em *restart loop*.

**Verificar:**
```bash
systemctl status python3-validity
journalctl -u python3-validity | grep -E "Exception|Traceback"
```

**Solução:** rode a correção completa, que aplica os 4 patches do [issue #272](HOW-IT-WORKS.md):
```bash
sudo ./fix-all.sh
```

Se ainda assim não resolver, combos:
```bash
sudo ./fix-all.sh --power-cycle   # destrava o sensor
sudo ./fix-all.sh --firmware      # re-baixa o firmware
```

---

## 2. `USBTimeoutError: [Errno 110] Operation timed out`

O sensor entrou em **autosuspend** e não respondeu no tempo esperado.

**Causa:** a regra udev padrão usa `power/control=auto`.

**Solução:** garantir que a regra udev de "no-suspend" exista e esteja na versão corrigida (criada pelo `fix-all.sh`):
```bash
cat /etc/udev/rules.d/99-fingerprint-nosuspend.rules
# Deve conter:
# ACTION=="add|change", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTRS{idVendor}=="06cb", ATTRS{idProduct}=="009a", TEST=="power/control", ATTR{power/control}="on"
```

Se não existir ou estiver na versão antiga, recrie:
```bash
sudo tee /etc/udev/rules.d/99-fingerprint-nosuspend.rules <<'EOF'
ACTION=="add|change", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTRS{idVendor}=="06cb", ATTRS{idProduct}=="009a", TEST=="power/control", ATTR{power/control}="on"
EOF
sudo udevadm control --reload-rules
sudo udevadm trigger
```

> Se no boot aparecer `Could not chase sysfs attribute ".../power/control"`, você está com a regra antiga. As cláusulas `ENV{DEVTYPE}=="usb_device"` e `TEST=="power/control"` evitam o erro na interface USB.

E faça um power-cycle para acordar o sensor:
```bash
sudo ./scripts/power-cycle.sh
```

---

## 3. `struct.error: unpack requires a buffer of 14 bytes`

O flash do sensor está **vazio/não inicializado** e o comando `3e` retornou apenas o status (`0000`) sem dados.

**Solução:** o patch de "flash vazio" no `flash.py` deve estar aplicado. Reaplique tudo:
```bash
sudo ./fix-all.sh
```

---

## 4. `Exception: Failed: 04d9` / `Failed: 2faa` / `Failed: 1c43`

Erros de **status** que o sensor retorna. São normalmente **transitórios** (estado `busy` após reset/power-cycle) e o retry resolve.

**Solução:** o patch de retry no `send_init` deve estar aplicado:
```bash
sudo ./fix-all.sh
```

Se o problema persistir com `2faa` (rejeição), faça um power-cycle e tente o factory reset:
```bash
sudo ./scripts/power-cycle.sh
sudo /usr/share/python-validity/playground/factory-reset.py
```

---

## 5. `Signature validation failed: 044f` (ou `0x4f04`)

A partição 2 do flash contém um **firmware corrompido/incompleto** (de tentativas anteriores), e o sensor rejeita sua assinatura.

**Solução:** o patch que trata `044f` como "firmware ausente" deve estar aplicado, permitindo o **re-upload limpo**:
```bash
sudo ./fix-all.sh
systemctl restart python3-validity
```

---

## 6. `Refusing to start more than 10 times per minute`

O `dbus-service` tem um *backoff* interno: se o serviço crasha mais de 10 vezes por minuto, ele para de tentar. Não é a causa, é a **consequência** de um dos erros acima.

Depois de corrigir a causa raiz, limpe o estado e reinicie:
```bash
sudo systemctl reset-failed python3-validity
sudo systemctl restart python3-validity
```

---

## 7. Sensor para de funcionar após atualizar o sistema

Ao rodar `yay -Syu`, o pacote `python-validity` pode ser atualizado, e os patches são **sobrescritos**.

**Solução:** é só reaplicar (o script é idempotente):
```bash
sudo ./fix-all.sh
```

---

## 8. Alerta "desbloqueio por outro meio sem senha" (KWallet / gnome-keyring)

**Sintoma:** ao entrar na sessão (via SDDM ou pela tela de bloqueio) com a digital, aparece uma **janela/diálogo** do gnome-keyring ou KWallet dizendo, por exemplo, *"Seu chaveiro de sessão não foi desbloqueado automaticamente quando você iniciou a sessão neste computador"* (*Unlock Login Keyring*), ou *"desbloqueado por outro meio sem senha"*.

**Causa:** a autenticação por **fingerprint não fornece a senha ao PAM**. Como consequência, os gerenciadores de senhas que dependem da senha do login para abrir o cofre **não conseguem desbloquear**:
- **gnome-keyring** (cofre `login`) — iniciado na sessão, mostra o diálogo via `gcr-prompter`.
- **KWallet** (no SDDM/KDE) — iniciado no login via `pam_kwallet5.so`, mostra aviso de sessão sem senha.

Isso **não** é um problema do sensor, mas do keyring. Não afeta o sensor em si.

### Verificar a causa

```bash
# gnome-keyring rodando?
pgrep -l gnome-keyring

# KWallet / gnome-keyring no PAM do SDDM?
grep -E "kwallet|gnome_keyring" /etc/pam.d/sddm

# Daemon do gnome-keyring iniciado pelo systemd do usuário?
systemctl --user is-enabled gnome-keyring-daemon.socket gnome-keyring-daemon.service
```

### Solução (para sistemas sem KDE/GNOME, ex.: end4/Hyprland)

Como ambientes leves como o **end4/Hyprland** não dependem do cofre do gnome-keyring via login (eles têm seu próprio handling de keyring), o recomendado é **desabilitar o gnome-keyring** e o KWallet.

**1. KWallet no SDDM** — remover as linhas `pam_kwallet5.so` / `pam_gnome_keyring.so` de `/etc/pam.d/sddm` (fazer backup antes):
```bash
sudo cp /etc/pam.d/sddm /etc/pam.d/sddm.bak
sudo sed -i '/pam_kwallet5\.so/d; /pam_gnome_keyring\.so/d' /etc/pam.d/sddm
```

**2. Desabilitar o gnome-keyring do systemd do usuário:**
```bash
systemctl --user disable gnome-keyring-daemon.service gnome-keyring-daemon.socket
systemctl --user stop gnome-keyring-daemon.service gnome-keyring-daemon.socket
# remover o vínculo global (senão o socket religa por demanda)
sudo rm -f /etc/systemd/user/sockets.target.wants/gnome-keyring-daemon.socket
```

**3. Remover o autostart do gnome-keyring** do seu gerenciador de sessão. No end4 (Hyprland), remover a linha do `~/.config/hypr/hyprland/execs.lua`:
```lua
-- hl.exec_cmd("gnome-keyring-daemon --start --components=secrets")
```

Após isso, faça **logout/login** (ou reinicie) para confirmar que o diálogo não aparece mais.

> **Para reverter** e voltar a usar o gnome-keyring (guardar senhas de apps):
> ```bash
> systemctl --user enable --now gnome-keyring-daemon.socket
> # e re-adicionar a linha do gnome-keyring no autostart da sessão
> ```
> Nesse caso, o diálogo volta a aparecer quando o login for feito por fingerprint (é esperado: digite a senha do keyring para desbloquear o cofre).

---

## 9. `Two services allocated for the same bus name net.reactivated.Fprint`

**Sintoma:** `systemctl status fprintd.service` mostra `LoadState=error`, e o journal repete:

```
fprintd.service: Two services allocated for the same bus name net.reactivated.Fprint, refusing operation.
```

**Causa:** o pacote `fprintd-clients-git` instala uma unit `fprintd.service` com `ExecStart=/usr/lib/fprintd` (binário inexistente) e o mesmo `BusName` do `open-fprintd.service`. Ela não é usada, mas conflita com o daemon correto.

**Solução:** mascarar a unit quebrada e reiniciar o daemon:

```bash
sudo systemctl mask fprintd.service
sudo systemctl daemon-reload
sudo systemctl restart open-fprintd.service
```

O `fix-all.sh` já faz isso.

---

## 10. Journal gigante / `DEBUG:root` / hex dump TLS

**Sintoma:** `journalctl --disk-usage` mostra centenas de MB e o journal contém linhas `DEBUG:root:>tls>` com blocos hexadecimais.

**Causa:** as units do `open-fprintd` e do `python3-validity` sobem com `--debug`, e o driver grava o tráfego TLS no journal.

**Solução:** instalar drop-ins que removem a flag e reiniciar os serviços:

```bash
sudo mkdir -p /etc/systemd/system/open-fprintd.service.d \
              /etc/systemd/system/python3-validity.service.d
sudo tee /etc/systemd/system/open-fprintd.service.d/no-debug.conf >/dev/null <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/lib/open-fprintd/open-fprintd
EOF
sudo tee /etc/systemd/system/python3-validity.service.d/no-debug.conf >/dev/null <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/lib/python-validity/dbus-service
EOF
sudo systemctl daemon-reload
sudo systemctl restart open-fprintd.service python3-validity.service
```

Para conferir:

```bash
systemctl show open-fprintd.service python3-validity.service -p ExecStart --value
journalctl -u open-fprintd -u python3-validity --since "5 min ago" | grep -c 'DEBUG:root'
```

Opcionalmente, reduza o journal antigo (remove apenas arquivos arquivados):

```bash
sudo journalctl --vacuum-size=200M
```

O `fix-all.sh` já instala os drop-ins.

---

## Scripts de referência

| Comando | O que faz |
|---------|-----------|
| `sudo ./fix-all.sh` | Reaplica todas as correções + reinicia + testa |
| `sudo ./fix-all.sh --power-cycle` | Idem + destrava o sensor via power-cycle USB |
| `sudo ./fix-all.sh --firmware` | Idem + re-baixa o firmware do sensor |
| `sudo ./scripts/power-cycle.sh` | Só o power-cycle USB |
| `sudo ./scripts/diagnose.sh` | Relatório completo do estado |
| `fprintd-enroll` | Cadastrar o dedo |
| `sudo -v` | Testar autenticação |

Se nenhuma das soluções acima resolver, abra uma issue no repositório com a saída de:
```bash
sudo ./scripts/diagnose.sh
journalctl -u python3-validity -b
```
