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

---

## 1. `list_devices failed: / No devices found`

Este é o erro **mais comum**. Significa que o `open-fprintd.service` está rodando, mas o `python3-validity.service` (que conversa com o sensor) **crashou** e entrou em *restart loop*.

**Verificar:**
```bash
systemctl status python3-validity
journalctl -u python3-validity | grep -E "Exception|Traceback"
```

**Solução:** rode a correção completa, que aplica os 4 patches do [issue #272](docs/HOW-IT-WORKS.md):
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

**Solução:** garantir que a regra udev de "no-suspend" exista (criada pelo `fix-all.sh`):
```bash
cat /etc/udev/rules.d/99-fingerprint-nosuspend.rules
# Deve conter: SUBSYSTEM=="usb", ATTRS{idVendor}=="06cb", ATTRS{idProduct}=="009a", ATTR{power/control}="on"
```

Se não existir, recrie:
```bash
sudo tee /etc/udev/rules.d/99-fingerprint-nosuspend.rules <<'EOF'
SUBSYSTEM=="usb", ATTRS{idVendor}=="06cb", ATTRS{idProduct}=="009a", ATTR{power/control}="on"
EOF
sudo udevadm control --reload-rules
sudo udevadm trigger
```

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

## Scripts de referência

| Comando | O que faz |
|---------|-----------|
| `sudo ./fix-all.sh` | Reaplica todas as correções + reinicia + testa |
| `sudo ./fix-all.sh --power-cycle` | Idem + destrava o sensor via power-cycle USB |
| `sudo ./fix-all.sh --firmware` | Idem + re-baixa o firmware do sensor |
| `sudo ./scripts/power-cycle.sh` | Só o power-cycle USB |
| `sudo ./scripts/diagnose.sh` | Relatório completo do estado |
| `sudo fprintd-enroll` | Cadastrar o dedo |
| `sudo whoami` | Testar autenticação |

Se nenhuma das soluções acima resolver, abra uma issue no repositório com a saída de:
```bash
sudo ./scripts/diagnose.sh
journalctl -u python3-validity -b
```
