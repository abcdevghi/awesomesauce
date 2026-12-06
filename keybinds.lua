local gears = require("gears")
local awful = require("awful")
local hotkeys_popup = require("awful.hotkeys_popup")
local menubar = require("menubar")
local dwindle = require("dwindle")
local mouseresize = require("mouseresize")
local mainmenu = require("menu")
local colors = require("colors")

local mod, alt, ctrl, shift = "Mod4", "Mod1", "Control", "Shift"
local terminal = "kitty"
menubar.utils.terminal = terminal
local sink, source = "@DEFAULT_AUDIO_SINK@", "@DEFAULT_AUDIO_SOURCE@"

local M = {}

-- Helpers ---------------------------------------------------------------
local function sh(cmd)
    return function() awful.spawn.with_shell(cmd) end
end

local function key(mods, k, fn, desc, group)
    return awful.key(mods, k, fn, { description = desc, group = group })
end

-- Target tag at +/-step from the current one; nil at the edges (no wrap).
local function step_tag(step)
    local s = awful.screen.focused()
    local t = s.selected_tag
    return t and s.tags[t.index + step] or nil
end

local function step_nonempty_tag(step)
    local s = awful.screen.focused()
    local t = s.selected_tag
    if not t then return nil end
    local idx = t.index + step
    while s.tags[idx] do
        if #s.tags[idx]:clients() > 0 then return s.tags[idx] end
        idx = idx + step
    end
    return nil
end

local function go(step)
    return function() local t = step_tag(step); if t then t:view_only() end end
end

local function send(step)
    return function()
        local c = client.focus
        if not c then return end
        local t = c.screen.tags[(c.first_tag and c.first_tag.index or 1) + step]
        if t then
            c:move_to_tag(t)
            t:view_only() -- follow the window
            client.focus = c
            c:raise()
        end
    end
end

local function focus_dir(dir)
    return function()
        awful.client.focus.bydirection(dir)
        if client.focus then client.focus:raise() end
    end
end

local function swap_dir(dir)
    return function() awful.client.swap.bydirection(dir) end
end

local function volume(cmd)
    return function()
        awful.spawn.easy_async_with_shell(cmd, function()
            awesome.emit_signal("volume::update")
        end)
    end
end

local function toggle_scratch()
    local found
    for _, c in ipairs(client.get()) do
        if c.class == "scratch" or c.instance == "scratch" then found = c; break end
    end
    if not found then
        awful.spawn(terminal .. " --class scratch")
    elseif found.hidden then
        found.hidden = false
        found:raise()
        client.focus = found
    else
        found.hidden = true
    end
end

-- Global keys -----------------------------------------------------------
M.globalkeys = gears.table.join(
    -- Session & theme
    key({ mod }, "r", awesome.restart, "reload awesome", "session"),
    key({ mod, shift }, "e", awesome.quit, "exit awesome", "session"),
    key({ mod }, "F1", hotkeys_popup.show_help, "show keybind help", "session"),
    key({ mod }, "w", function() mainmenu:show() end, "main menu", "session"),
    key({ mod }, "Escape", function() awesome.emit_signal("popups::hide"); mainmenu:hide() end, "hide popups & menus", "session"),
    key({ mod, shift }, "c", function() colors.toggle() end, "toggle Material You / Catppuccin", "session"),
    key({ mod, ctrl }, "c", function() colors.refresh() end, "refresh Material You from wallpaper", "session"),
    key({ mod }, "x", function()
        awful.prompt.run({
            prompt = "Lua: ",
            textbox = awful.screen.focused().promptbox.widget,
            exe_callback = awful.util.eval,
            history_path = awful.util.get_cache_dir() .. "/history_eval",
        })
    end, "lua prompt", "session"),
    key({ ctrl, alt }, "l", sh("i3lock"), "lock screen", "session"),
    key({ mod }, "l", sh("rofi -theme ~/.config/awesome/rofi.rasi -show p -modi p:rofi-power-menu -no-show-icons"), "power menu", "session"),

    -- Applications & Popups
    key({ mod }, "Return", sh(terminal), "terminal", "apps"),
    key({ mod, shift }, "Return", sh(terminal .. " --class float_term"), "floating terminal", "apps"),
    key({ mod }, "b", sh("zen-browser"), "web browser", "apps"),
    key({ mod, shift }, "b", sh(terminal .. " -e sh -c 'command -v btop >/dev/null && exec btop || (command -v htop >/dev/null && exec htop || exec top)'"), "system monitor", "apps"),
    key({ mod, shift }, "r", function() awful.screen.focused().promptbox:run() end, "run prompt", "apps"),
    key({ mod }, "p", function() menubar.show() end, "application menubar", "apps"),
    key({ mod, shift }, "p", sh("pavucontrol"), "audio mixer (pavucontrol)", "apps"),
    key({ mod }, "e", sh("dolphin"), "file manager", "apps"),
    key({ mod }, "t", sh("nitrogen"), "wallpaper picker", "apps"),
    key({ mod }, "grave", toggle_scratch, "scratchpad terminal", "apps"),
    key({ ctrl }, "space", sh("rofi -theme ~/.config/awesome/rofi.rasi -show drun -show-icons"), "launcher", "apps"),
    key({ mod }, "space", sh("rofi -theme ~/.config/awesome/rofi.rasi -show drun -show-icons"), "launcher", "apps"),
    key({ alt }, "Tab", sh("rofi -theme ~/.config/awesome/rofi.rasi -show window"), "window switcher", "apps"),
    key({ ctrl }, "Tab", sh("rofi -theme ~/.config/awesome/rofi.rasi -show window"), "window switcher", "apps"),
    key({ mod }, "period", sh([[rofimoji --selector-args="-theme $HOME/.config/awesome/rofi.rasi -no-show-icons -sort -sorting-method fzf -theme-str 'listview { columns: 2; }'"]]), "emoji picker", "apps"),
    key({ mod }, "v", sh("~/.config/awesome/clip.sh pick"), "clipboard history (text and images)", "apps"),
    key({ mod }, "n", function() awesome.emit_signal("notifs::toggle") end, "notification history", "apps"),
    key({ mod, ctrl }, "n", function() awesome.emit_signal("notifs::dnd") end, "toggle do-not-disturb", "apps"),
    key({ mod, shift }, "n", function() awesome.emit_signal("notifs::clear") end, "clear notification history", "apps"),
    key({ mod, shift }, "t", function() awesome.emit_signal("tray::toggle") end, "toggle systray", "apps"),
    key({ mod }, "F2", function() awesome.emit_signal("popups::calendar_toggle") end, "toggle calendar", "apps"),
    key({ mod }, "F3", function() awesome.emit_signal("popups::vol_toggle") end, "toggle volume & brightness", "apps"),
    key({ mod }, "F4", function() awesome.emit_signal("network::toggle") end, "toggle network popup", "apps"),

    -- Focus (arrows + vim HJKL)
    key({ alt }, "Left", focus_dir("left"), "focus left", "focus"),
    key({ alt }, "Right", focus_dir("right"), "focus right", "focus"),
    key({ alt }, "Up", focus_dir("up"), "focus up", "focus"),
    key({ alt }, "Down", focus_dir("down"), "focus down", "focus"),
    key({ alt }, "h", focus_dir("left"), "focus left", "focus"),
    key({ alt }, "j", focus_dir("down"), "focus down", "focus"),
    key({ alt }, "k", focus_dir("up"), "focus up", "focus"),
    key({ alt }, "l", focus_dir("right"), "focus right", "focus"),
    key({ mod }, "j", function() awful.client.focus.byidx(1); if client.focus then client.focus:raise() end end, "focus next window", "focus"),
    key({ mod }, "k", function() awful.client.focus.byidx(-1); if client.focus then client.focus:raise() end end, "focus previous window", "focus"),
    key({ mod }, "u", awful.client.urgent.jumpto, "jump to urgent window", "focus"),
    key({ alt, shift }, "Left", function() awful.screen.focus_bydirection("left") end, "focus output left", "focus"),
    key({ alt, shift }, "Right", function() awful.screen.focus_bydirection("right") end, "focus output right", "focus"),

    -- Move windows within the workspace
    key({ mod, shift }, "Left", swap_dir("left"), "swap left", "window"),
    key({ mod, shift }, "Right", swap_dir("right"), "swap right", "window"),
    key({ mod, shift }, "Up", swap_dir("up"), "swap up", "window"),
    key({ mod, shift }, "Down", swap_dir("down"), "swap down", "window"),
    key({ mod, shift }, "j", function() awful.client.swap.byidx(1) end, "swap with next window", "window"),
    key({ mod, shift }, "k", function() awful.client.swap.byidx(-1) end, "swap with previous window", "window"),

    -- Workspaces (1-9, no wrap)
    key({ mod }, "Left", go(-1), "previous workspace", "workspace"),
    key({ mod }, "Right", go(1), "next workspace", "workspace"),
    key({ mod }, "Page_Up", function() local t = step_nonempty_tag(-1); if t then t:view_only() end end, "previous occupied workspace", "workspace"),
    key({ mod }, "Page_Down", function() local t = step_nonempty_tag(1); if t then t:view_only() end end, "next occupied workspace", "workspace"),
    key({ mod }, "Tab", awful.tag.history.restore, "last workspace", "workspace"),
    key({ ctrl, mod }, "Left", send(-1), "send window to previous workspace", "workspace"),
    key({ ctrl, mod }, "Right", send(1), "send window to next workspace", "workspace"),

    -- Layout
    key({ mod }, "bracketright", function() if client.focus then dwindle.adjust(client.focus, 40, 0) end end, "move divider right", "layout"),
    key({ mod, shift }, "bracketright", function() if client.focus then dwindle.adjust(client.focus, 0, 40) end end, "move divider down", "layout"),
    key({ mod }, "bracketleft", function() if client.focus then dwindle.adjust(client.focus, -40, 0) end end, "move divider left", "layout"),
    key({ mod, shift }, "bracketleft", function() if client.focus then dwindle.adjust(client.focus, 0, -40) end end, "move divider up", "layout"),
    key({ mod }, "equal", function() dwindle.reset(awful.screen.focused()) end, "reset dwindle split ratios", "layout"),
    key({ mod, ctrl }, "m", function()
        local c = awful.client.restore()
        if c then client.focus = c; c:raise() end
    end, "restore minimised window", "layout"),

    -- Screenshots (screenshot.sh: scrot with frozen selection, copies and saves)
    key({ mod, shift }, "s", sh("~/.config/awesome/screenshot.sh region"), "screenshot: select region (copied and saved)", "screenshot"),
    key({}, "Print", sh("~/.config/awesome/screenshot.sh full"), "screenshot: all screens (copied and saved)", "screenshot"),
    key({ ctrl }, "Print", sh("~/.config/awesome/screenshot.sh full-clip"), "screenshot: all screens to clipboard", "screenshot"),
    key({ mod, ctrl }, "s", sh("~/.config/awesome/screenshot.sh full-delay"), "screenshot: all screens after 5 s", "screenshot"),
    key({ mod, ctrl, shift }, "s", sh("~/.config/awesome/screenshot.sh region-delay"), "screenshot: region after 5 s", "screenshot"),

    -- Media / volume / brightness
    key({}, "XF86AudioRaiseVolume", volume("wpctl set-volume -l 1.0 " .. sink .. " 5%+"), "volume up", "media"),
    key({}, "XF86AudioLowerVolume", volume("wpctl set-volume " .. sink .. " 5%-"), "volume down", "media"),
    key({}, "XF86AudioMute", volume("wpctl set-mute " .. sink .. " toggle"), "mute", "media"),
    key({ mod }, "Up", volume("wpctl set-volume -l 1.0 " .. sink .. " 5%+"), "volume up", "media"),
    key({ mod }, "Down", volume("wpctl set-volume " .. sink .. " 5%-"), "volume down", "media"),
    key({ mod, shift }, "m", volume("wpctl set-mute " .. sink .. " toggle"), "mute audio", "media"),
    key({}, "XF86AudioMicMute", sh("wpctl set-mute " .. source .. " toggle"), "mute microphone", "media"),
    key({}, "XF86AudioPlay", sh("playerctl play-pause"), "play/pause", "media"),
    key({}, "XF86AudioNext", sh("playerctl next"), "next track", "media"),
    key({}, "XF86AudioPrev", sh("playerctl previous"), "previous track", "media"),
    key({}, "XF86AudioStop", sh("playerctl stop"), "stop", "media"),
    key({ mod, alt }, "space", sh("playerctl play-pause"), "play/pause", "media"),
    key({ mod }, "comma", sh("playerctl previous"), "previous track", "media"),
    key({ mod, shift }, "period", sh("playerctl next"), "next track", "media"),
    key({}, "XF86MonBrightnessUp", function() awesome.emit_signal("brightness::adjust", 10) end, "brightness up", "media"),
    key({}, "XF86MonBrightnessDown", function() awesome.emit_signal("brightness::adjust", -10) end, "brightness down", "media")
)

-- Workspace number keys
for i = 1, 9 do
    M.globalkeys = gears.table.join(M.globalkeys,
        key({ mod }, "#" .. (i + 9), function()
            local t = awful.screen.focused().tags[i]
            if t then t:view_only() end
        end, "view workspace " .. i, "workspace"),
        key({ mod, shift }, "#" .. (i + 9), function()
            local c = client.focus
            if not c then return end
            local t = c.screen.tags[i]
            if t then
                c:move_to_tag(t)
                t:view_only() -- follow the window
                client.focus = c
                c:raise()
            end
        end, "send window to workspace " .. i .. " and follow", "workspace"),
        key({ mod, ctrl }, "#" .. (i + 9), function()
            local c = client.focus
            if not c then return end
            local t = c.screen.tags[i]
            if t then c:move_to_tag(t) end
        end, "send window to workspace " .. i .. " silently", "workspace"),
        key({ mod, alt }, "#" .. (i + 9), function()
            local t = awful.screen.focused().tags[i]
            if t then awful.tag.viewtoggle(t) end
        end, "toggle view workspace " .. i, "workspace")
    )
end

-- Client keys -----------------------------------------------------------
local function to_screen(dir)
    return function(c)
        local s = c.screen:get_next_in_direction(dir)
        if s then c:move_to_screen(s.index) end
    end
end

M.clientkeys = gears.table.join(
    key({ mod }, "q", function(c) c:kill() end, "close", "window"),
    key({ mod, shift }, "q", function(c)
        if c.pid then awful.spawn({ "kill", "-9", tostring(c.pid) }) end
    end, "force kill", "window"),
    key({ mod }, "f", function(c) c.fullscreen = not c.fullscreen; c:raise() end, "fullscreen", "window"),
    key({ mod }, "d", awful.client.floating.toggle, "toggle floating", "window"),
    key({ mod, alt }, "c", function(c)
        c.floating = true
        awful.placement.centered(c, { honor_workarea = true })
    end, "center floating window", "window"),
    key({ mod }, "m", function(c) c.minimized = true end, "minimise", "window"),
    key({ mod }, "o", function(c) c.ontop = not c.ontop end, "toggle on top", "window"),
    key({ mod }, "s", function(c) c.sticky = not c.sticky end, "toggle sticky", "window"),
    key({ mod, ctrl }, "Return", function(c) c:swap(awful.client.getmaster()) end, "promote to master", "window"),
    key({ mod, alt }, "Left", to_screen("left"), "move window to output left", "window"),
    key({ mod, alt }, "Right", to_screen("right"), "move window to output right", "window")
)

-- Mouse -----------------------------------------------------------------
-- Mod+scroll switches workspace (1-9, no wrap); replaces mouse-scroll-move.py
local function hide_popups() awesome.emit_signal("popups::hide") end

M.rootbuttons = gears.table.join(
    awful.button({}, 1, function() hide_popups(); mainmenu:hide() end),
    awful.button({}, 2, function() awful.spawn(terminal) end),
    awful.button({}, 3, function() hide_popups(); mainmenu:toggle() end),
    awful.button({ mod }, 4, go(-1)),
    awful.button({ mod }, 5, go(1)),
    awful.button({ mod, ctrl }, 4, send(-1)),
    awful.button({ mod, ctrl }, 5, send(1))
)

-- floating_modifier: Mod+LMB move, Mod+RMB resize, Mod+Alt+RMB client menu
M.clientbuttons = gears.table.join(
    awful.button({}, 1, function(c)
        hide_popups()
        mainmenu:hide()
        c:emit_signal("request::activate", "mouse_click", { raise = true })
    end),
    awful.button({ mod }, 1, function(c)
        c:emit_signal("request::activate", "mouse_click", { raise = true })
        awful.mouse.client.move(c)
    end),
    awful.button({ mod }, 2, function(c) c:kill() end),
    awful.button({ mod }, 3, function(c)
        c:emit_signal("request::activate", "mouse_click", { raise = true })
        mouseresize.start(c)
    end),
    awful.button({ mod, alt }, 3, function(c)
        c:emit_signal("request::activate", "mouse_click", { raise = true })
        mainmenu:show_client(c)
    end),
    awful.button({ mod }, 4, go(-1)),
    awful.button({ mod }, 5, go(1)),
    awful.button({ mod, ctrl }, 4, send(-1)),
    awful.button({ mod, ctrl }, 5, send(1))
)

M.go, M.send = go, send

return M
