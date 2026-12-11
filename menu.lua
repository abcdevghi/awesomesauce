-- Main menu (launcher right click, desktop right click, Mod+w). Rebuilt on every open so the
-- Material You entry always shows the current state. Uses a transparent screen backdrop while
-- alive so clicks outside close the menu and panel hover/tooltips/actions are blocked.
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local hotkeys_popup = require("awful.hotkeys_popup")
local colors = require("colors")
local dwindle = require("dwindle")

local terminal = "kitty"
local editor = os.getenv("EDITOR") or "nano"
local editor_cmd = terminal .. " -e " .. editor

-- rofi and scrot die when started while the menu still holds the keyboard/pointer grab,
-- so launch them a moment after the menu has closed.
local function later(cmd)
    return function()
        gears.timer.start_new(0.25, function()
            awful.spawn.with_shell(cmd)
            return false
        end)
    end
end

local awesome_menu = {
    { "󰌌  hotkeys", function() hotkeys_popup.show_help(nil, awful.screen.focused()) end },
    { "󰋖  manual", terminal .. " -e man awesome" },
    { "󰏫  edit config", editor_cmd .. " " .. awesome.conffile },
    { "󰕰  switch layout (tile / dwindle)", function() awful.layout.inc(1) end },
    { "󰃢  reset layout splits", function()
        local s = awful.screen.focused()
        if awful.layout.get(s) == dwindle then
            dwindle.reset(s)
        elseif s and s.selected_tag then
            local t = s.selected_tag
            t.master_width_factor = 0.5
            t.master_count = 1
            t.column_count = 1
            for _, c in ipairs(t:clients()) do
                c._allow_maximize = false
                c.maximized = false
                awful.client.setwfact(0.5, c)
            end
        end
    end },
    { "󰑓  restart", awesome.restart },
    { "󰍃  quit", function() awesome.quit() end },
}

local apps_menu = {
    { "󰆍  terminal (kitty)", terminal },
    { "󰖲  floating terminal", terminal .. " --class float_term" },
    { "󰈹  browser (zen)", "zen-browser" },
    { "󰉋  files (pcmanfm)", "pcmanfm" },
    { "󰸉  wallpaper (nitrogen)", "nitrogen" },
    { "󰓃  audio mixer (pavucontrol)", "pavucontrol" },
    { "󰍛  system monitor", function()
        awful.spawn.with_shell(terminal .. " -e sh -c 'command -v btop >/dev/null && exec btop || (command -v htop >/dev/null && exec htop || exec top)'")
    end },
}

local screenshot_menu = {
    { "󰩭  region (frozen)", later("~/.config/awesome/screenshot.sh region") },
    { "󰍹  full screen", later("~/.config/awesome/screenshot.sh full") },
    { "󰅍  full -> clipboard only", later("~/.config/awesome/screenshot.sh full-clip") },
    { "󰔛  region (5s delay)", later("~/.config/awesome/screenshot.sh region-delay") },
    { "󰔝  full (5s delay)", later("~/.config/awesome/screenshot.sh full-delay") },
}

local PAL_ORDER = {
    "accent", "on_accent", "base", "mantle", "crust",
    "surface0", "surface1", "text", "subtext0", "overlay0",
    "red", "green", "yellow", "zebra_a", "zebra_b",
}

local function copy_clip(label, val)
    awful.spawn.easy_async({ "sh", "-c", "printf '%s' \"$1\" | xclip -selection clipboard", "sh", val }, function()
        awful.spawn({ "notify-send", "Palette", "Copied " .. label .. ": " .. val })
    end)
end

local function color_swatch(hex, border)
    local ok, surf = pcall(function()
        return wibox.widget.draw_to_image_surface(wibox.widget({
            bg = hex,
            border_width = 1,
            border_color = border or "#6c7086",
            forced_width = 16,
            forced_height = 16,
            shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 3) end,
            widget = wibox.container.background,
        }), 16, 16)
    end)
    return ok and surf or nil
end

local function build_palette_menu()
    local p = colors.current()
    local mode = colors.is_material() and "Material You" or "Catppuccin Mocha"
    local all_lines = {}
    for _, k in ipairs(PAL_ORDER) do
        if p[k] then all_lines[#all_lines + 1] = k .. " = " .. p[k] end
    end
    local sub = {
        { "󰅍  copy all (" .. mode .. ")", function()
            copy_clip(mode .. " palette", table.concat(all_lines, "\n"))
        end },
    }
    for _, k in ipairs(PAL_ORDER) do
        local hex = p[k]
        if hex then
            sub[#sub + 1] = {
                k .. " · " .. hex,
                function() copy_clip(k, hex) end,
                color_swatch(hex, p.overlay0),
            }
        end
    end
    return sub
end

local function build()
    local items = {
        { "󰣇  awesome", awesome_menu },
        { "󰀻  apps", apps_menu },
        { "󰄀  screenshot", screenshot_menu },
        { "󰆍  terminal", terminal },
        { "󰉋  files", "pcmanfm" },
        { "󰍉  launcher", later("rofi -theme ~/.config/awesome/rofi.rasi -show drun -show-icons") },
        { "󰖯  window switcher", later("rofi -theme ~/.config/awesome/rofi.rasi -show window") },
        { "󰅌  clipboard history", later("~/.config/awesome/clip.sh pick") },
        { "󰞅  emoji picker", later([[rofimoji --selector-args="-theme $HOME/.config/awesome/rofi.rasi -no-show-icons -sort -sorting-method fzf -theme-str 'listview { columns: 2; }'"]]) },
        { "󰐥  power menu", later("rofi -theme ~/.config/awesome/rofi.rasi -show p -modi p:rofi-power-menu -no-show-icons") },
        { "󰏘  palette colors", build_palette_menu() },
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
local open = false
local backdrops = setmetatable({}, { __mode = "k" })

local function hide_backdrops()
    for _, w in pairs(backdrops) do
        w.visible = false
    end
end

local function show_backdrops()
    for s in screen do
        local w = backdrops[s]
        if not w then
            -- type = "toolbar" avoids picom shadows, blur, and animations while catching
            -- pointer hover and outside clicks across the entire screen (including the panel).
            w = wibox({
                screen = s,
                bg = "#00000000",
                ontop = true,
                visible = false,
                type = "toolbar",
            })
            w:buttons(gears.table.join(
                awful.button({}, 1, function() M:hide() end),
                awful.button({}, 2, function() M:hide() end),
                awful.button({}, 3, function() M:hide() end),
                awful.button({}, 4, function() M:hide() end),
                awful.button({}, 5, function() M:hide() end)
            ))
            backdrops[s] = w
        end
        local g = s.geometry
        w.x, w.y, w.width, w.height = g.x, g.y, g.width, g.height
        w.visible = true
    end
end

function M.is_open()
    return open
end

function M:hide()
    local was_open = open
    open = false
    hide_backdrops()
    local c = current
    current = nil
    if c then c:hide() end
    if was_open then awesome.emit_signal("menu::closed") end
end

local function open_menu(menu_obj, args)
    M:hide()
    open = true
    awesome.emit_signal("popups::hide")
    awesome.emit_signal("menu::opened")
    show_backdrops()
    current = menu_obj
    if current.wibox then
        current.wibox:connect_signal("property::visible", function(w)
            if not w.visible and current and current.wibox == w then
                M:hide()
            end
        end)
    end
    current:show(args)
end

function M:show(args)
    open_menu(build(), args)
end

function M:toggle(args)
    if open then
        M:hide()
    else
        self:show(args)
    end
end

-- Per-client right-click context menu (used by tasklist and Mod+Alt+RMB)
function M:show_client(c, args)
    if not c or not c.valid then return end
    local move_tags = {}
    local s = c.screen or awful.screen.focused()
    for i, t in ipairs(s.tags) do
        move_tags[#move_tags + 1] = {
            "󰓩  Workspace " .. (t.name or i),
            function()
                if not c.valid then return end
                c:move_to_tag(t)
                t:view_only()
                client.focus = c
                c:raise()
            end,
        }
    end
    local function trunc(str, n)
        if utf8 and utf8.len(str) and utf8.len(str) > n then
            return str:sub(1, utf8.offset(str, n + 1) - 1) .. "…"
        end
        return str
    end
    local win_items = {}
    for _, cl in ipairs(client.get()) do
        if cl.valid then
            local title = trunc(cl.name or cl.class or "Window", 28)
            win_items[#win_items + 1] = {
                (cl.minimized and "󰖰  " or "󰖯  ") .. title,
                function()
                    if not cl.valid then return end
                    local t = cl.first_tag
                    if t then t:view_only() end
                    cl.minimized = false
                    client.focus = cl
                    cl:raise()
                end,
            }
        end
    end
    local items = {
        { c.minimized and "󰖯  restore" or "󰖰  minimize", function()
            if not c.valid then return end
            c.minimized = not c.minimized
            if not c.minimized then client.focus = c; c:raise() end
        end },
        { c.floating and "󰕬  tile window" or "󰖲  float window", function()
            if c.valid then c.floating = not c.floating end
        end },
        { c.fullscreen and "󰊔  exit fullscreen" or "󰊓  fullscreen", function()
            if c.valid then c.fullscreen = not c.fullscreen; c:raise() end
        end },
        { c.ontop and "󰐄  unpin on top" or "󰐃  keep on top", function()
            if c.valid then c.ontop = not c.ontop end
        end },
        { c.sticky and "󰆟  unstick" or "󰆞  sticky (all workspaces)", function()
            if c.valid then c.sticky = not c.sticky end
        end },
        { "󰁝  promote to master", function()
            if c.valid then c:swap(awful.client.getmaster()) end
        end },
        { "󰆾  center window", function()
            if not c.valid then return end
            c.floating = true
            awful.placement.centered(c, { honor_workarea = true })
        end },
        { "󰓩  move to workspace", move_tags },
        { "󰕴  all windows...", win_items },
        { "󰅖  close", function() if c.valid then c:kill() end end },
        { "󰚌  force kill", function() if c.valid and c.pid then awful.spawn({ "kill", "-9", tostring(c.pid) }) end end },
    }
    open_menu(awful.menu({ items = items }), args)
end

-- Custom menu helper (e.g. clock right-click actions)
function M:show_custom(items, args)
    open_menu(awful.menu({ items = items }), args)
end

return M
