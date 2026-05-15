# T480 Fingerprint Setup

Script único para configurar o leitor de digitais **Synaptics 06cb:009a** do ThinkPad T480 no Arch Linux.

## O que faz

1. Remove `libfprint` e `fprintd` padrão (incompatíveis com 06cb:009a)
2. Instala `python-validity` + `open-fprintd` (driver proprietário Synaptics)
3. Ativa os serviços e configura PAM (sudo, hyprlock, sddm)
4. Verifica se o sensor foi detectado

## Dependências

- Arch Linux
- `yay` instalado

## Uso

```bash
git clone https://github.com/SEU_USUARIO/t480-fingerprint
cd t480-fingerprint
./setup.sh
fprintd-enroll   # cadastrar o dedo
```

Testado em ThinkPad T480 com Arch Linux, Hyprland (end4 theme), kernel linux-zen.
