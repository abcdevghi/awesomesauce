#!/usr/bin/env bash
# Lightweight screenshots: scrot -z (frozen selection, coloured border) + xclip.
# usage: screenshot.sh region | full | full-clip

# Ignore a second trigger (key repeat, double bind) while a capture is running or just ended.
# A second capture would see the first one's toast and overwrite the screenshot.
# (No file lock: xclip stays alive to serve the clipboard and would keep a lock forever.)
stamp="${XDG_RUNTIME_DIR:-/tmp}/screenshot.stamp"
pgrep -x scrot >/dev/null && exit 0
now=$(date +%s%N)
last=$(cat "$stamp" 2>/dev/null || echo 0)
[ $(( (now - last) / 1000000 )) -lt 1200 ] && exit 0
echo "$now" >"$stamp"

dir="$HOME/Pictures/Screenshots"
mkdir -p "$dir"
f="$dir/$(date +%F_%H-%M-%S_%3N).png"
env_file="${XDG_CACHE_HOME:-$HOME/.cache}/awesome/colors.env"
[ -f "$env_file" ] && . "$env_file"
accent="${AWM_ACCENT:-#74c7ec}"
# xclip stays alive in the background to serve the clipboard, so it must not inherit the lock (fd 9)
clip() { xclip -selection clipboard -t image/png -i "$1" 9>&-; }

case "${1:-region}" in
  region)
    # --freeze holds the screen still while you drag; Esc cancels
    scrot -z --select --freeze --line style=solid,width=2,color="$accent" "$f" || exit 0
    [ -s "$f" ] || exit 0
    clip "$f"
    notify-send "Screenshot copied and saved" "$f"
    ;;
  full)
    scrot -z "$f" && clip "$f" && notify-send "Screenshot copied and saved" "$f"
    ;;
  full-clip)
    scrot -z "$f" && clip "$f" && rm -f "$f" && notify-send "Screenshot copied"
    ;;
  # delayed: start it, then open rofi (or anything else that grabs the keyboard)
  full-delay)
    notify-send -t 1500 "Screenshot in 5 s" "Get your window ready"
    sleep 5
    scrot -z "$f" && clip "$f" && notify-send "Screenshot copied and saved" "$f"
    ;;
  region-delay)
    notify-send -t 1500 "Region screenshot in 5 s" "Get your window ready"
    sleep 5
    scrot -z --select --freeze --line style=solid,width=2,color="$accent" "$f" || exit 0
    [ -s "$f" ] || exit 0
    clip "$f"
    notify-send "Screenshot copied and saved" "$f"
    ;;
esac

date +%s%N >"$stamp"
