-- AwesomeWM config ported from i3 (Catppuccin Mocha). Target: awesome 4.3 / git.
pcall(require, "luarocks.loader")

local gears = require("gears")
local awful = require("awful")
require("awful.autofocus")
local beautiful = require("beautiful")

-- awesome is the notification daemon now (dunst removed)
local naughty = require("naughty")
local new_naughty = naughty.layout ~= nil -- 4.4+/git; error display lives in notifs.lua

-- Error handling (old naughty only) ------------------------------------
if not new_naughty then
    if awesome.startup_errors then
        naughty.notify({ preset = naughty.config.presets.critical,
            title = "Startup errors", text = awesome.startup_errors })
    end
    do
        local in_error = false
        awesome.connect_signal("debug::error", function(err)
            if in_error then return end
            in_error = true
            naughty.notify({ preset = naughty.config.presets.critical,
                title = "Error", text = tostring(err) })
            in_error = false
        end)
    end
end

-- Theme / layouts -------------------------------------------------------
beautiful.init(gears.filesystem.get_configuration_dir() .. "theme.lua")

-- Master-stack (2 left masters by default), with dwindle kept available via Mod+\
awful.layout.layouts = { require("master"), require("dwindle") }

-- Notification daemon + history (needs the theme loaded first)
require("notifs")

-- Screens: workspaces 1-9 per screen, one bar per screen ----------------
local bar = require("bar")
awful.screen.connect_for_each_screen(function(s)
    awful.tag({ "1", "2", "3", "4", "5", "6", "7", "8", "9" }, s, awful.layout.layouts[1])
    bar(s)
end)

-- Input / rules ---------------------------------------------------------
local keybinds = require("keybinds")
root.keys(keybinds.globalkeys)
root.buttons(keybinds.rootbuttons)
awful.rules.rules = require("rules")(keybinds.clientkeys, keybinds.clientbuttons)

-- Signals ---------------------------------------------------------------
client.connect_signal("manage", function(c)
    -- New windows join the stack instead of stealing the master slot
    if not awesome.startup then awful.client.setslave(c) end
    if awesome.startup and not c.size_hints.user_position
        and not c.size_hints.program_position then
        awful.placement.no_offscreen(c)
    end
end)

-- Apps (kitty, ...) that ask to start maximized stay tiled instead
local function unmaximize(c)
    if c._allow_maximize then return end
    if c.maximized then c.maximized = false end
    if c.maximized_horizontal then c.maximized_horizontal = false end
    if c.maximized_vertical then c.maximized_vertical = false end
end
client.connect_signal("property::maximized", unmaximize)
client.connect_signal("property::maximized_horizontal", unmaximize)
client.connect_signal("property::maximized_vertical", unmaximize)

-- Rounded windows (X11 shape; see theme.window_shape_native)
if beautiful.window_shape_native then
    local radius = beautiful.window_radius or 10
    local function round(cr, w, h) gears.shape.rounded_rect(cr, w, h, radius) end
    local function apply(c)
        local cls = (c.class or ""):lower()
        if cls == "spectacle" or c.type ~= "normal" and c.type ~= "dialog" then return end
        c.shape = (not c.fullscreen) and round or nil
    end
    client.connect_signal("manage", apply)
    client.connect_signal("property::fullscreen", apply)
end

-- Border colour follows focus
client.connect_signal("focus", function(c) c.border_color = beautiful.border_focus end)
client.connect_signal("unfocus", function(c) c.border_color = beautiful.border_normal end)

-- focus_follows_mouse yes (Hyprland-like: do not steal focus while a context menu is alive)
local mainmenu = require("menu")
client.connect_signal("mouse::enter", function(c)
    if mainmenu.is_open() then return end
    local btns = mouse.coords().buttons
    if btns[1] or btns[2] or btns[3] then return end
    c:emit_signal("request::activate", "mouse_enter", { raise = false })
end)

-- Window swallowing + Autostart -----------------------------------------
require("swallow")
require("autostart")
