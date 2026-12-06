-- Main menu (launcher right click, desktop right click, Mod+w). Rebuilt on every open so the
-- Material You entry always shows the current state.
local awful = require("awful")
local gears = require("gears")
local hotkeys_popup = require("awful.hotkeys_popup")
local colors = require("colors")
local dwindle = require("dwindle")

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
    { "reset dwindle splits", function() dwindle.reset(awful.screen.focused()) end },
    { "restart", awesome.restart },
    { "quit", function() awesome.quit() end },
}

local apps_menu = {
    { "terminal (kitty)", terminal },
    { "floating terminal", terminal .. " --class float_term" },
    { "browser (zen)", "zen-browser" },
    { "files (dolphin)", "dolphin" },
    { "wallpaper (nitrogen)", "nitrogen" },
    { "audio mixer (pavucontrol)", "pavucontrol" },
    { "system monitor", function()
        awful.spawn.with_shell(terminal .. " -e sh -c 'command -v btop >/dev/null && exec btop || (command -v htop >/dev/null && exec htop || exec top)'")
    end },
}

local screenshot_menu = {
    { "region (frozen)", later("~/.config/awesome/screenshot.sh region") },
    { "full screen", later("~/.config/awesome/screenshot.sh full") },
    { "full -> clipboard only", later("~/.config/awesome/screenshot.sh full-clip") },
    { "region (5s delay)", later("~/.config/awesome/screenshot.sh region-delay") },
    { "full (5s delay)", later("~/.config/awesome/screenshot.sh full-delay") },
}

local function build()
    local items = {
        { "awesome", awesome_menu },
        { "apps", apps_menu },
        { "screenshot", screenshot_menu },
        { "terminal", terminal },
        { "files", "dolphin" },
        { "launcher", later("rofi -theme ~/.config/awesome/rofi.rasi -show drun -show-icons") },
        { "window switcher", later("rofi -theme ~/.config/awesome/rofi.rasi -show window") },
        { "clipboard history", later("~/.config/awesome/clip.sh pick") },
        { "emoji picker", later([[rofimoji --selector-args="-theme $HOME/.config/awesome/rofi.rasi -no-show-icons -sort -sorting-method fzf -theme-str 'listview { columns: 2; }'"]]) },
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

-- Per-client right-click context menu (used by tasklist and Mod+Alt+RMB)
function M:show_client(c, args)
    if not c or not c.valid then return end
    if current then current:hide() end
    local move_tags = {}
    local s = c.screen or awful.screen.focused()
    for i, t in ipairs(s.tags) do
        move_tags[#move_tags + 1] = {
            "Workspace " .. (t.name or i),
            function()
                if not c.valid then return end
                c:move_to_tag(t)
                t:view_only()
                client.focus = c
                c:raise()
            end,
        }
    end
    local items = {
        { c.minimized and "restore" or "minimize", function()
            if not c.valid then return end
            c.minimized = not c.minimized
            if not c.minimized then client.focus = c; c:raise() end
        end },
        { c.floating and "tile window" or "float window", function()
            if c.valid then c.floating = not c.floating end
        end },
        { c.fullscreen and "exit fullscreen" or "fullscreen", function()
            if c.valid then c.fullscreen = not c.fullscreen; c:raise() end
        end },
        { c.ontop and "unpin on top" or "keep on top", function()
            if c.valid then c.ontop = not c.ontop end
        end },
        { c.sticky and "unstick" or "sticky (all workspaces)", function()
            if c.valid then c.sticky = not c.sticky end
        end },
        { "promote to master", function()
            if c.valid then c:swap(awful.client.getmaster()) end
        end },
        { "center window", function()
            if not c.valid then return end
            c.floating = true
            awful.placement.centered(c, { honor_workarea = true })
        end },
        { "move to workspace", move_tags },
        { "all windows...", function() awful.menu.client_list({ theme = { width = 260 } }) end },
        { "close", function() if c.valid then c:kill() end end },
        { "force kill", function() if c.valid and c.pid then awful.spawn({ "kill", "-9", tostring(c.pid) }) end end },
    }
    current = awful.menu({ items = items })
    current:show(args)
end

-- Custom menu helper (e.g. clock right-click actions)
function M:show_custom(items, args)
    if current then current:hide() end
    current = awful.menu({ items = items })
    current:show(args)
end

return M
