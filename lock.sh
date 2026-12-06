#!/usr/bin/env bash
# Lock screen with i3lock-color palette if supported, otherwise plain i3lock.
env_file="${XDG_CACHE_HOME:-$HOME/.cache}/awesome/colors.env"
[ -f "$env_file" ] && . "$env_file"

base="${AWM_BASE:-#1e1e2e}"
mantle="${AWM_MANTLE:-#181825}"
surface0="${AWM_SURFACE0:-#313244}"
text="${AWM_TEXT:-#cdd6f4}"
accent="${AWM_ACCENT:-#74c7ec}"
red="${AWM_RED:-#f38ba8}"
green="${AWM_GREEN:-#a6e3a1}"
yellow="${AWM_YELLOW:-#f9e2af}"

if i3lock --help 2>&1 | grep -q -- '--ring-color'; then
  exec i3lock \
    --color="${base#\#}ff" \
    --inside-color="${mantle#\#}cc" \
    --ring-color="${surface0#\#}ff" \
    --line-uses-inside \
    --keyhl-color="${accent#\#}ff" \
    --bshl-color="${red#\#}ff" \
    --separator-color="${mantle#\#}ff" \
    --insidever-color="${mantle#\#}cc" \
    --ringver-color="${yellow#\#}ff" \
    --insidewrong-color="${mantle#\#}cc" \
    --ringwrong-color="${red#\#}ff" \
    --verif-color="${text#\#}ff" \
    --wrong-color="${red#\#}ff" \
    --time-color="${text#\#}ff" \
    --date-color="${text#\#}aa" \
    --clock \
    --indicator
else
  exec i3lock -c "${base#\#}"
fi
