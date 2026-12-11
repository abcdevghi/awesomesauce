#!/usr/bin/env bash
# Resets ~/.config/awesome (previous config is backed up) and installs this one.
set -euo pipefail

src="$(cd "$(dirname "$0")" && pwd)"
dst="$HOME/.config/awesome"

if [ -e "$dst" ]; then
    bak="$dst.bak.$(date +%s)"
    mv "$dst" "$bak"
    echo "Backup: $bak"
fi

mkdir -p "$dst"
cp "$src"/{rc,theme,keybinds,bar,popups,media,notifs,menu,rules,autostart,master,dwindle,mouseresize,swallow,controlcenter,corners,network,colors,apptheme}.lua "$dst"/
cp "$src"/screenshot.sh "$src"/clip.sh "$src"/lock.sh "$src"/rofi.rasi "$dst"/ && chmod +x "$dst"/screenshot.sh "$dst"/clip.sh "$dst"/lock.sh

echo "Syntax check:"
awesome -k "$dst/rc.lua"

echo "Missing dependencies:"
for b in kitty pcmanfm rofi rofimoji rofi-power-menu i3lock nitrogen picom playerctl wpctl pactl jq nvidia-smi fcitx5 notify-send pavucontrol scrot xclip clipnotify nmcli bluetoothctl ddcutil matugen cava curl; do
    command -v "$b" >/dev/null || echo "  $b"
done
