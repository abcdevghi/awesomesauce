-- AwesomeWM config ported from i3 (Catppuccin Mocha). Target: awesome 4.3 / git.
pcall(require, "luarocks.loader")

local gears = require("gears")
local awful = require("awful")
require("awful.autofocus")
local orig_focus_filter = awful.client.focus.filter
awful.client.focus.filter = function(c)
    if awesome._snapshot_client and c ~= awesome._snapshot_client then
        return nil
    end
    return orig_focus_filter(c)
end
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

-- Dwindle only: every window is an equal leaf that can be split
local dwindle = require("dwindle")
awful.layout.layouts = { dwindle }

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
local mainmenu = require("menu")
root.keys(keybinds.globalkeys)
root.buttons(keybinds.rootbuttons)
awful.rules.rules = require("rules")(keybinds.clientkeys, keybinds.clientbuttons)

-- Signals ---------------------------------------------------------------
local function sync_floating_layer(c)
    if not c or not c.valid then return end
    -- Keep floating windows in the floating layer above tiled windows (i3/Hyprland style)
    if c.fullscreen or c.ontop then
        if c.above then c.above = false end
    else
        local want_above = c.floating and true or false
        if c.above ~= want_above then c.above = want_above end
    end
end

client.connect_signal("manage", function(c)
    c.size_hints_honor = false -- terminals fill their cell exactly
    sync_floating_layer(c)
    if awesome.startup and not c.size_hints.user_position
        and not c.size_hints.program_position then
        awful.placement.no_offscreen(c)
    end
end)

client.connect_signal("property::floating", sync_floating_layer)
client.connect_signal("property::ontop", sync_floating_layer)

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

-- Hide background clients on the same tag during fullscreen so:
--   - blur-allowed apps only render/blur the wallpaper behind them
--   - opaque apps unredirect cleanly with nothing rendered underneath
local function shares_tag(a, b)
    for _, ta in ipairs(a:tags()) do
        for _, tb in ipairs(b:tags()) do
            if ta == tb then return true end
        end
    end
    return false
end

local function sync_fullscreen_backdrop(s)
    if not s or not s.valid then return end
    local fs_clients = {}
    for _, cl in ipairs(s.clients) do
        if cl.fullscreen then fs_clients[#fs_clients + 1] = cl end
    end

    if #fs_clients > 0 then
        for _, other in ipairs(s.clients) do
            if not other.fullscreen and not other.hidden then
                for _, fs in ipairs(fs_clients) do
                    if shares_tag(other, fs) then
                        other._fs_hidden = true
                        other.hidden = true
                        break
                    end
                end
            end
        end
    end

    for _, other in ipairs(s.all_clients) do
        if other._fs_hidden then
            local blocked = false
            for _, fs in ipairs(fs_clients) do
                if fs ~= other and shares_tag(other, fs) then
                    blocked = true
                    break
                end
            end
            if not blocked then
                other._fs_hidden = nil
                other.hidden = false
            end
        end
    end
end

client.connect_signal("property::fullscreen", function(c)
    sync_floating_layer(c)
    sync_fullscreen_backdrop(c.screen)
end)
client.connect_signal("unmanage", function(c)
    if awesome._snapshot_client == c then awesome._snapshot_client = nil end
    if c.fullscreen then
        c.fullscreen = false
        sync_fullscreen_backdrop(c.screen)
    end
end)
tag.connect_signal("property::selected", function(t)
    if t and t.screen then sync_fullscreen_backdrop(t.screen) end
    gears.timer.delayed_call(function()
        if awesome._snapshot_client then return end
        if mainmenu.is_open() then return end
        if keybinds.allow_mouse_enter and not keybinds.allow_mouse_enter() then return end
        local mc = mouse.current_client
        if mc and mc.valid and mc:isvisible() and client.focus ~= mc then
            client.focus = mc
        end
    end)
end)
client.connect_signal("tagged", function(c) sync_fullscreen_backdrop(c.screen) end)
client.connect_signal("untagged", function(c, t) sync_fullscreen_backdrop((t and t.screen) or c.screen) end)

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
client.connect_signal("focus", function(c)
    if awesome._snapshot_client and c ~= awesome._snapshot_client then
        c.border_color = beautiful.border_normal
        if not awesome._snapshot_clearing then
            awesome._snapshot_clearing = true
            client.focus = nil
            awesome._snapshot_clearing = false
        end
        return
    end
    c.border_color = beautiful.border_focus
end)
client.connect_signal("unfocus", function(c)
    if awesome._snapshot_client == c then
        c.border_color = beautiful.border_focus
        return
    end
    c.border_color = beautiful.border_normal
end)

-- focus_follows_mouse yes (Hyprland-like: do not steal focus while a context menu is alive)
client.connect_signal("mouse::enter", function(c)
    if awesome._snapshot_client then return end
    if mainmenu.is_open() then return end
    if keybinds.allow_mouse_enter and not keybinds.allow_mouse_enter() then return end
    local btns = mouse.coords().buttons
    if btns[1] or btns[2] or btns[3] then return end
    c:emit_signal("request::activate", "mouse_enter", { raise = false })
end)

-- Window swallowing + Autostart -----------------------------------------
require("swallow")
require("autostart")
