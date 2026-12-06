#!/usr/bin/env bash
# Simple clipboard history with image thumbnails (clipnotify + xclip + rofi).
#   clip.sh daemon   record clipboard changes
#   clip.sh pick     choose an entry in rofi and put it back on the clipboard
dir="${XDG_CACHE_HOME:-$HOME/.cache}/clip"
mkdir -p "$dir"
MAX=80

entries() { ls -1 "$dir" | grep -v '^\.tmp' | sort -r; }

daemon() {
  while clipnotify -s clipboard; do
    ts=$(date +%s%N)
    if xclip -selection clipboard -o -t TARGETS 2>/dev/null | grep -qx 'image/png'; then
      tmp="$dir/.tmp.$$"
      xclip -selection clipboard -o -t image/png >"$tmp" 2>/dev/null
      if [ -s "$tmp" ]; then
        h=$(md5sum <"$tmp" | cut -c1-32)
        rm -f "$dir"/*-"$h".png
        mv "$tmp" "$dir/$ts-$h.png"
      else
        rm -f "$tmp"
      fi
    else
      txt=$(xclip -selection clipboard -o 2>/dev/null)
      if [ -n "${txt//[[:space:]]/}" ] && [ "${#txt}" -lt 200000 ]; then
        h=$(printf '%s' "$txt" | md5sum | cut -c1-32)
        rm -f "$dir"/*-"$h".txt
        printf '%s' "$txt" >"$dir/$ts-$h.txt"
      fi
    fi
    entries | tail -n +$((MAX + 1)) | while read -r f; do rm -f "$dir/$f"; done
  done
}

pick() {
  mapfile -t files < <(entries)
  if [ "${#files[@]}" -eq 0 ]; then
    notify-send "Clipboard history is empty"
    exit 0
  fi
  idx=$(
    for f in "${files[@]}"; do
      case "$f" in
        *.png)
          secs=$(( ${f%%-*} / 1000000000 ))
          printf 'Image · %s\0icon\x1f%s\n' "$(date -d "@$secs" +%H:%M)" "$dir/$f"
          ;;
        *)
          head -c 360 "$dir/$f" | tr '\n\t' '  '
          printf '\n'
          ;;
      esac
    done | rofi -theme "$HOME/.config/awesome/rofi.rasi" -dmenu -i -show-icons -format i -p clip -eh 2 \
      -theme-str 'element-icon { size: 2.2em; } element-icon selected.normal { size: 10em; } listview { lines: 8; } * { font: "JetBrainsMono Nerd Font 10"; } element-text selected.normal { font: "JetBrainsMono Nerd Font 11"; }'
  )
  [ -n "$idx" ] || exit 0
  f="${files[$idx]}"
  case "$f" in
    *.png) xclip -selection clipboard -t image/png -i "$dir/$f" ;;
    *) xclip -selection clipboard <"$dir/$f" ;;
  esac
}

case "${1:-pick}" in
  daemon) daemon ;;
  pick) pick ;;
esac
