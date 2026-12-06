-- Main menu (launcher right click, desktop right click, Mod+w). Rebuilt on every open so the
-- Material You entry always shows the current state.
local awful = require("awful")
local gears = require("gears")
local hotkeys_popup = require("awful.hotkeys_popup")
local colors = require("colors")

local terminal = "kitty"
local editor = os.getenv("EDITOR") or "nano"
local editor_cmd = terminal .. " -e " .. editor

-- rofi dies when started while the menu still holds the keyboard/pointer grab,
-- so launch it a moment after the menu has closed.
local function later(cmd)
    return function()
        gears.timer.start_new(0.25, function()
            awful.spawn.with_shell(cmd)
            return false
        end)
    end
end

local awesome_menu = {
    { "hotkeys", function() hotkeys_popup.show_help(nil, awful.screen.focused()) end },
    { "manual", terminal .. " -e man awesome" },
    { "edit config", editor_cmd .. " " .. awesome.conffile },
    { "restart", awesome.restart },
    { "quit", function() awesome.quit() end },
}

local function build()
    local items = {
        { "awesome", awesome_menu },
        { "terminal", terminal },
        { "files", "dolphin" },
        { "launcher", later("rofi -theme ~/.config/awesome/rofi.rasi -show drun -show-icons") },
        { "power menu", later("rofi -theme ~/.config/awesome/rofi.rasi -show p -modi p:rofi-power-menu -no-show-icons") },
        { colors.is_material() and "󰸌  Material You: on (switch off)" or "󰸌  Material You: off (switch on)",
          function() colors.toggle() end },
    }
    if colors.is_material() then
        items[#items + 1] = { "󰑓  Refresh colours from wallpaper", function() colors.refresh() end }
    end
    return awful.menu({ items = items })
end

local M = {}
local current

function M:hide()
    if current then current:hide() end
end

function M:show(args)
    if current then current:hide() end
    current = build()
    current:show(args)
end

function M:toggle(args)
    if current and current.wibox and current.wibox.visible then
        current:hide()
    else
        self:show(args)
    end
end

return M
