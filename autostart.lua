local awful = require("awful")

local home = os.getenv("HOME")

-- Daemons: start only if not already running (safe across awesome restarts).
local function daemon(cmd, proc)
    awful.spawn.with_shell(string.format("pgrep -u \"$USER\" -x %s >/dev/null || (%s)", proc, cmd))
end

-- Every start / restart
awful.spawn.with_shell("dbus-update-activation-environment --systemd DISPLAY XAUTHORITY")
awful.spawn.with_shell("nitrogen --restore")
awful.spawn.with_shell("xset b off") -- no PC-speaker beep from the X bell
daemon("picom --config " .. home .. "/.config/picom/picom.conf", "picom")
daemon("fcitx5", "fcitx5")
daemon(home .. "/.config/awesome/clip.sh daemon", "clip.sh")

-- Once per login session (not on awesome restart)
local flag = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/awesome-session-apps"
local f = io.open(flag, "r")
if f then
    f:close()
else
    local w = io.open(flag, "w")
    if w then w:close() end
    awful.spawn.with_shell("zen-browser")
    awful.spawn.with_shell("warp-taskbar")
    awful.spawn.with_shell("fdm --hidden")
    awful.spawn.with_shell(home .. "/Applications/zalo_d0822d43a2ded5facc1ceeccf04120b6.appimage --no-sandbox")
end
