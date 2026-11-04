# Como funciona

Este documento explica a arquitetura da solução e cada correção aplicada ao sensor de digital do ThinkPad T480.

## O problema

O leitor **Synaptics Validity 06cb:009a** (Metallica MIS Touch Fingerprint Reader) **não é suportado** pelo driver `libfprint` padrão presente no Arch Linux. Ele usa um protocolo proprietário da Synaptics que precisa de um driver próprio: [`python-validity`](https://github.com/uunicorn/python-validity).

Porém, mesmo instalando o `python-validity`, o sensor **não inicializa** em sistemas modernos com **Python 3.14 + libusb 1.0.30 + pyusb 1.3.1**. Isso é um conjunto de bugs já conhecido e documentado no upstream, no issue [#272](https://github.com/uunicorn/python-validity/issues/272), e também relatado no [#231](https://github.com/uunicorn/python-validity/issues/231).

## Arquitetura

```
fprintd-enroll / sudo -v
        │
        ▼
 fprintd-clients (CLI) ──► open-fprintd.service ──► D-Bus: net.reactivated.Fprint
                                     │
                                     ▼
                  python3-validity.service (dbus-service)
                                     │
                                     ▼
              /usr/lib/python-validity  (traduz D-Bus em comandos USB)
                                     │
                                     ▼
                     Validity sensor 06cb:009a (via libusb/pyusb)
```

1. **`open-fprintd.service`** — daemon que expõe a API fprintd (a mesma que o `libfprint` usaria) por D-Bus.
2. **`python3-validity.service`** — driver de baixo nível que fala diretamente com o sensor por USB (libusb), incluindo TLS e particionamento do flash.
3. Se o `python3-validity` **crashar**, o `open-fprintd` não encontra nenhum dispositivo → `fprintd-enroll` mostra `list_devices failed:` / `No devices found`.

## As correções (issue #272)

São **4 bugs** em cadeia. Cada um derruba o serviço se não for corrigido:

### 1. Autosuspend USB → `USBTimeoutError`

**Sintoma:** o serviço crasha com `usb.core.USBTimeoutError: [Errno 110] Operation timed out`.

A regra udev padrão do `python-validity` define `power/control=auto`, então o sensor dorme após ~2s de inatividade. Ao acordar para ser lido, dá timeout.

**Correção:** regra udev `/etc/udev/rules.d/99-fingerprint-nosuspend.rules` que força `power/control=on`, mantendo o sensor sempre acordado:

```
ACTION=="add|change", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTRS{idVendor}=="06cb", ATTRS{idProduct}=="009a", TEST=="power/control", ATTR{power/control}="on"
```

As cláusulas extras evitam que a regra seja aplicada na interface USB (`1-9:1.0`), que não tem o atributo `power/control`:

- `ENV{DEVTYPE}=="usb_device"` — só o dispositivo, não a interface.
- `TEST=="power/control"` — só escreve se o atributo existir.

Sem isso, o boot registra `Could not chase sysfs attribute ".../power/control"` e a regra é ignorada na interface.

### 2. Flash vazio / não inicializado → `struct.error`

**Sintoma:** `struct.error: unpack requires a buffer of 14 bytes` em `get_flash_info()`.

Quando o flash está vazio, o comando `3e` responde apenas `0000` (só o status), sem o header de 14 bytes. O código tentava desempacotar mesmo assim.

**Correção:** em `flash.py`, se a resposta for curta (`len(rsp) < 0xe`), trata como flash não inicializado (retorna `FlashInfo` vazio) em vez de crashar, permitindo que o `init_flash()` formate.

### 3. Ordem errada no `open_common()` → crash na inicialização

**Sintoma:** o flash não era formatado corretamente porque o firmware era carregado na ordem errada.

No código original, `open_common()` chamava `init_flash()` **antes** de `usb.send_init()` (que carrega o firmware `fwext`). Sem o firmware carregado, os comandos de flash protegidos davam timeout/erro.

**Correção:** em `init.py`, reordena para carregar o firmware **primeiro** (`send_init()` antes de `init_flash()`).

### 4. Busy transitório + assinatura inválida → `Failed: 04d9` / `Signature validation failed: 044f`

**Sintoma:** após um power-cycle/reset, o sensor responde os primeiros comandos com status `busy` (ex.: `04d9`, `0x0104`). E, se a partição 2 tinha um firmware corrompido de tentativas anteriores, o `upload_fwext` falha com `Signature validation failed: 044f`.

**Correções:**
- Em `init.py`, envolve o `send_init()` num **retry loop** (até 8 tentativas, 2s de intervalo) para absorver o estado busy transitório.
- Em `flash.py` (`get_fw_info`), trata o status `0x044f` (assinatura inválida) como "firmware ausente", permitindo que o `upload_fwext` faça um **re-upload limpo** em vez de crashar.

## Correções de integração (fora do issue #272)

Além dos quatro bugs de inicialização, a stack precisa de ajustes para conviver com os outros pacotes e com o desktop.

### `fprintd.service` quebrado e conflito de `BusName`

O pacote `fprintd-clients-git` instala uma unit `fprintd.service` com `ExecStart=/usr/lib/fprintd` — binário que não existe — e com o mesmo `BusName` (`net.reactivated.Fprint`) do `open-fprintd.service`. O systemd registra:

```
fprintd.service: Two services allocated for the same bus name net.reactivated.Fprint, refusing operation.
```

e a unit fica em `LoadState=error`. Ela não é necessária: quem implementa o serviço é o `open-fprintd`. A correção é mascarar a unit:

```bash
sudo systemctl mask fprintd.service
sudo systemctl daemon-reload
```

### Logs de debug e journal gigante

As units do `open-fprintd` e do `python3-validity` sobem com `--debug`. O driver despeja o conteúdo TLS em hexadecimal no journal, o que faz o journal crescer centenas de MB. Os drop-ins abaixo removem a flag:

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

### Timeout do PAM

O `pam_fprintd.so` tem timeout padrão de **30 segundos** e 3 tentativas. Se a digital não for reconhecida, o `sudo` ou o login pode ficar parado até 30s antes de liberar a senha. A linha usada é:

```
auth       sufficient   pam_fprintd.so max-tries=3 timeout=10
```

`sufficient` permite que a senha seja usada como fallback; `max-tries=3` limita as tentativas e `timeout=10` reduz a espera.

### Hyprlock (opcional)

O Hyprlock tem autenticação por digital nativa. A configuração fica em `~/.config/hypr/hyprlock.conf`:

```ini
auth {
    fingerprint {
        enabled = true
        ready_message = Toque no sensor
        present_message = Lendo...
        retry_delay = 250
    }
}
```

A senha continua funcionando como fallback. Teste com `loginctl lock-session`.

## Por que o `setup.sh` sozinho não bastava

O `setup.sh` da primeira versão instalava os pacotes, mas **não aplicava** os patches acima. Por isso o serviço ficava em *restart loop* (com `list_devices failed`). A versão atual do `setup.sh` chama o `fix-all.sh` ao final, aplicando tudo automaticamente.

## Limitação: patches sobrescritos na atualização

Como os patches alteram arquivos dentro do pacote (`/usr/lib/python3.14/site-packages/validitysensor/`), um upgrade do `python-validity` **sobrescreve** essas alterações e o sensor para de funcionar.

A solução é **idempotente**: basta rodar `sudo ./fix-all.sh` de novo após qualquer atualização que toque o pacote. O script detecta quais patches faltam e os reaplica.
