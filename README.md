# T480 Fingerprint

> Configuração e correção completa do leitor de digitais **Synaptics Validity 06cb:009a** (Metallica MIS Touch Fingerprint Reader) do **ThinkPad T480** no Arch Linux.

Este repositório instala o driver do sensor e aplica **todas as correções** necessárias para o sensor funcionar de forma estável, incluindo um conjunto de *bugs* conhecidos documentados no upstream ([python-validity issue #272](https://github.com/uunicorn/python-validity/issues/272)).

## Índice

- [Funcionalidades](#funcionalidades)
- [Requisitos](#requisitos)
- [Instalação rápida](#instalação-rápida)
- [Uso](#uso)
  - [Cadastrar o dedo](#cadastrar-o-dedo)
  - [Testar](#testar)
- [Scripts](#scripts)
- [Problemas comuns](#problemas-comuns)
- [Como funciona](#como-funciona)
- [Diagnóstico](#diagnóstico)
- [Documentação](#documentação)
- [Licença](#licença)

## Funcionalidades

- ✅ Instala o driver `python-validity` + `open-fprintd` (compatível com 06cb:009a)
- ✅ Configura PAM com fallback rápido para senha (`max-tries=3 timeout=10`)
- ✅ Aplica as correções do [issue #272](https://github.com/uunicorn/python-validity/issues/272):
  - Desativa o **autosuspend USB** (evita `USBTimeoutError`)
  - Corrige **flash vazio / não inicializado** (evita `struct.error`)
  - Corrige a **ordem de inicialização** do `open_common`
  - Adiciona **retry no busy** do `send_init` (evita `Failed: 04d9`)
  - Trata **assinatura inválida da partição** (evita `Signature validation failed: 044f`)
- ✅ Desativa o `--debug` dos serviços, que geram hex dumps de TLS no journal
- ✅ Mascara o `fprintd.service` quebrado do `fprintd-clients-git`, que conflita com o `open-fprintd` pelo mesmo `BusName`
- ✅ Integração opcional com o **Hyprlock** (desbloqueio por digital)
- ✅ Script **idempotente** — pode rodar quantas vezes quiser, inclusive após atualizar o pacote

## Requisitos

- Arch Linux (testado em CachyOS/Arch com kernel linux-zen)
- `yay` (AUR helper) instalado
- ThinkPad T480 com sensor Synaptics `06cb:009a`

> **Última validação:** nov/2026, kernel `7.2.14-zen1-1-zen`, `python-validity 0.15-1`, `open-fprintd 0.7-2` e `fprintd-clients-git 1.90.1.r2.g54e56d6-10`.

## Instalação rápida

```bash
git clone https://github.com/sshs3rejo/t480-fingerprint
cd t480-fingerprint
./setup.sh          # instala o driver + aplica todas as correções
```

## Uso

### Cadastrar o dedo

```bash
fprintd-enroll
```

> **Não use `sudo`:** com `sudo`, o comando roda como root e cadastra a digital para o **root**, não para o seu usuário. Se quiser ser explícito, use `fprintd-enroll "$USER"`.

Siga as instruções no terminal: encoste e levante o dedo no sensor o número de vezes pedido.

### Testar

```bash
sudo -k          # limpa o cache de autenticação
sudo -v          # deve pedir o dedo em vez da senha
fprintd-verify   # verifica a impressão cadastrada
```

### Hyprlock (opcional)

Se você usa Hyprland com [Hyprlock](https://github.com/hyprwm/hyprlock), adicione ao `~/.config/hypr/hyprlock.conf`:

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

A senha continua funcionando como fallback. Para testar:

```bash
loginctl lock-session
```

> O bloco segue o exemplo oficial do Hyprlock. O teste visual depende de bloquear a sessão; se o desbloqueio por digital não funcionar, remova o bloco e continue usando a senha.

## Scripts

| Script | Descrição | Uso |
|--------|-----------|-----|
| [`setup.sh`](setup.sh) | Instala o driver e aplica as correções | `./setup.sh` |
| [`fix-all.sh`](fix-all.sh) | **Correção principal** (idempotente) após instalar ou atualizar | `sudo ./fix-all.sh` |
| [`scripts/diagnose.sh`](scripts/diagnose.sh) | Diagnóstico completo do sensor | `sudo ./scripts/diagnose.sh` |
| [`scripts/power-cycle.sh`](scripts/power-cycle.sh) | Des-trava o sensor via power-cycle USB | `sudo ./scripts/power-cycle.sh` |

### `fix-all.sh` opções

```bash
sudo ./fix-all.sh                 # aplica tudo + reinicia + testa
sudo ./fix-all.sh --power-cycle   # se o sensor travar, faz power-cycle USB
sudo ./fix-all.sh --firmware      # re-baixa o firmware do sensor
```

## Problemas comuns

Sintoma: `fprintd-enroll` retorna `list_devices failed:`

Isso acontece porque o serviço `python3-validity.service` está em *restart loop*. A causa normalmente é uma das [correções](docs/HOW-IT-WORKS.md) não aplicadas. **Solução:** rode `sudo ./fix-all.sh`.

Se após as correções **ainda** não funcionar ou estiver instável, tente:

```bash
sudo ./fix-all.sh --power-cycle
sudo ./fix-all.sh --firmware
```

Outros dois sintomas que o `fix-all.sh` corrige:

- `Two services allocated for the same bus name net.reactivated.Fprint` — unit `fprintd.service` quebrada do `fprintd-clients-git`; o script mascara a unit.
- Journal crescendo com `DEBUG:root` e hex dumps de TLS — serviços rodando com `--debug`; o script instala drop-ins sem a flag.

> **Importante:** os patches são aplicados nos arquivos do pacote em `/usr/lib/python3.14/site-packages/`. Ao atualizar o `python-validity` (`yay -Syu`), eles são **sobrescritos** e o sensor para de funcionar. Nesse caso, basta rodar `sudo ./fix-all.sh` de novo.

Veja o guia completo em [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## Como funciona

O sensor `06cb:009a` **não** é suportado pelo driver `libfprint` padrão; ele precisa do driver proprietário Synaptics via [`python-validity`](https://github.com/uunicorn/python-validity). A explicação técnica de cada correção está em [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md).

## Diagnóstico

Para um relatório detalhado do estado do sensor (dispositivo USB, serviço, patches, dedos cadastrados e erros):

```bash
sudo ./scripts/diagnose.sh
```

## Documentação

- [Guia de solução de problemas](docs/TROUBLESHOOTING.md) — códigos de erro, conflito de `BusName`, logs de debug e como resolver cada um
- [Como funciona](docs/HOW-IT-WORKS.md) — arquitetura, o issue #272, as correções de integração e o Hyprlock

## Licença

[MIT](LICENSE)
