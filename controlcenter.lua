-- Unified Quick Settings popup:
--   1. Brightness slider
--   2. Master volume slider
--   3. Main tabs: Network | Audio
--   4. Contextual sub-bar:
--        Network -> wifi (toggle), refresh, config (+ Bluetooth list if adapter present)
--        Audio   -> in, out, apps
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local dpi = require("beautiful.xresources").apply_dpi

local popups = require("popups")
local network = require("network")

local P = popups.util
local Q = popups.quick
local C, esc = P.C, P.esc

local M = {}

local main_tab = "audio" -- "network" | "audio"
local audio_tab = "out"  -- "in" | "out" | "apps"
local bt = { available = false, powered = false, scanning = false, devices = {} }

-- Bluetooth backend (optional; only shown when an adapter is present) -----
local BT_SCRIPT = [=[
command -v bluetoothctl >/dev/null 2>&1 || exit 0
show=$(bluetoothctl show 2>/dev/null)
[ -n "$show" ] || exit 0
echo "##AVAIL"
echo "$show" | grep -q "Powered: yes" && echo "##POWER\t1" || echo "##POWER\t0"
echo "##ALL"
bluetoothctl devices 2>/dev/null | while read -r _ mac name; do
  [ -n "$mac" ] || continue
  info=$(bluetoothctl info "$mac" 2>/dev/null)
  conn=0; paired=0; bat=""
  echo "$info" | grep -q "Connected: yes" && conn=1
  echo "$info" | grep -q "Paired: yes" && paired=1
  bat=$(echo "$info" | sed -n 's/.*Battery Percentage:.*(\([0-9]*\)).*/\1/p' | head -n1)
  printf "%s\t%s\t%s\t%s\t%s\n" "$mac" "$name" "$conn" "$paired" "$bat"
done
]=]

local function parse_bt(out)
    local next_bt = { available = false, powered = false, scanning = bt.scanning, devices = {} }
    local sec
    for line in out:gmatch("[^\n]+") do
        if line == "##AVAIL" then
            next_bt.available = true
        elseif line:match("^##POWER\t") then
            next_bt.powered = (line:match("^##POWER\t(%d)") == "1")
        elseif line == "##ALL" then
            sec = "ALL"
        elseif sec == "ALL" then
            local f = P.split_tsv(line)
            local mac = f[1]
            if mac and mac:match("^%x%x:") then
                next_bt.devices[#next_bt.devices + 1] = {
                    mac = mac,
                    name = (f[2] and f[2] ~= "") and f[2] or mac,
                    connected = f[3] == "1",
                    paired = f[4] == "1",
                    battery = tonumber(f[5]),
                }
            end
        end
    end
    table.sort(next_bt.devices, function(a, b)
        if a.connected ~= b.connected then return a.connected end
        if a.paired ~= b.paired then return a.paired end
        return a.name:lower() < b.name:lower()
    end)
    bt = next_bt
end

-- Containers ---------------------------------------------------------------
local root_box = wibox.layout.fixed.vertical()
root_box.spacing = dpi(8)
root_box.forced_width = dpi(340)

local sliders_box = wibox.layout.fixed.vertical()
sliders_box.spacing = dpi(4)

local main_tabs_row = wibox.layout.flex.horizontal()
main_tabs_row.spacing = dpi(6)

local sub_bar_box = wibox.layout.fixed.vertical()
local body_box = wibox.layout.fixed.vertical()
body_box.spacing = dpi(6)

local render_sliders, render_main_tabs, render_sub_bar, render_body
local refresh_bt, refresh_all

local function popup_open()
    return M.popup and M.popup.popup.visible
end

local function active_bar_key()
    return (main_tab == "network") and "wifi" or audio_tab
end

local function emit_changed()
    awesome.emit_signal("controlcenter::changed", popup_open(), active_bar_key(), M.popup and M.popup.screen)
end

-- 1 & 2: Brightness + Master Volume sliders --------------------------------
render_sliders = function()
    sliders_box:reset()
    sliders_box:add(P.slider_row("󰃟", "󰃟", Q.brightness_get(), false, function(v)
        Q.brightness_set(v)
    end, function() end))

    local vd = Q.audio_data()
    local cur_vol, cur_mute = 0, false
    for _, f in ipairs(vd.sinks or {}) do
        if f[1] == vd.defsink then
            cur_vol = Q.pct_of(f[4])
            cur_mute = (f[3] == "true")
            break
        end
    end
    sliders_box:add(P.slider_row("󰕾", "󰝟", cur_vol, cur_mute,
        function(v) Q.pactl({ "pactl", "set-sink-volume", "@DEFAULT_SINK@", v .. "%" }) end,
        function() Q.pactl({ "pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle" }, function() Q.audio_refresh() end) end))
end

-- 3: Main tabs (Network | Audio) -------------------------------------------
local MAIN_TABS = {
    { id = "network", label = "󰖩  Network" },
    { id = "audio",   label = "󰕾  Audio" },
}
local main_tab_ui = {}

for _, t in ipairs(MAIN_TABS) do
    local tb = wibox.widget.textbox(t.label)
    tb.halign = "center"
    tb.font = P.font
    local w = wibox.widget({
        { tb, top = dpi(5), bottom = dpi(5), widget = wibox.container.margin },
        bg = C.hover, fg = C.fg, shape = P.rounded(dpi(6)),
        widget = wibox.container.background,
    })
    w._bg0 = C.hover
    w._goal_fg = C.fg
    w:connect_signal("mouse::enter", function() if not w._active then P.fade(w, C.hover2, nil, C.fg) end end)
    w:connect_signal("mouse::leave", function() if not w._active then P.fade(w, C.hover, nil, C.fg) end end)
    P.bind(w, {
        [1] = function()
            if main_tab == t.id then return end
            main_tab = t.id
            render_main_tabs(true)
            render_sub_bar()
            render_body()
            emit_changed()
        end,
    })
    main_tab_ui[t.id] = { w = w, tb = tb }
    main_tabs_row:add(w)
end

render_main_tabs = function(instant)
    for _, t in ipairs(MAIN_TABS) do
        P.set_active(main_tab_ui[t.id].w, main_tab == t.id, instant)
    end
end

-- 4: Sub-bar (Network: wifi, refresh, config | Audio: in, out, apps) -------
local wifi_btn, wifi_tb = P.button("", function() network.toggle_wifi() end)
local refresh_btn = P.button("󰑓", function()
    network.rescan()
    if bt.available and bt.powered and not bt.scanning then
        bt.scanning = true
        render_body()
        awful.spawn.easy_async({ "bluetoothctl", "--timeout", "6", "scan", "on" }, function()
            bt.scanning = false
            refresh_bt()
        end)
    end
end)
local config_btn = P.button("󰒓", function() awful.spawn("nm-connection-editor") end)

local net_sub_row = wibox.widget({
    wifi_btn, refresh_btn, config_btn,
    spacing = dpi(6), layout = wibox.layout.flex.horizontal,
})

local AUDIO_TABS = {
    { id = "in",   icon = "󰍬" },
    { id = "out",  icon = "󰕾" },
    { id = "apps", icon = "󰀻" },
}
local audio_tab_ui = {}
local audio_sub_row = wibox.layout.flex.horizontal()
audio_sub_row.spacing = dpi(6)

for _, t in ipairs(AUDIO_TABS) do
    local tb = wibox.widget.textbox(t.icon)
    tb.halign = "center"
    tb.font = P.font
    local w = wibox.widget({
        { tb, top = dpi(5), bottom = dpi(5), widget = wibox.container.margin },
        bg = C.hover, fg = C.fg, shape = P.rounded(dpi(6)),
        widget = wibox.container.background,
    })
    w._bg0 = C.hover
    w._goal_fg = C.fg
    w:connect_signal("mouse::enter", function() if not w._active then P.fade(w, C.hover2, nil, C.fg) end end)
    w:connect_signal("mouse::leave", function() if not w._active then P.fade(w, C.hover, nil, C.fg) end end)
    P.bind(w, {
        [1] = function()
            audio_tab = t.id
            render_sub_bar()
            render_body()
            emit_changed()
        end,
    })
    audio_tab_ui[t.id] = { w = w, tb = tb }
    audio_sub_row:add(w)
end

render_sub_bar = function()
    sub_bar_box:reset()
    if main_tab == "network" then
        local won = network.is_wifi_on()
        wifi_tb.text = won and "󰖩 on" or "󰖪 off"
        P.set_active(wifi_btn, won, true)
        sub_bar_box:add(net_sub_row)
    else
        local vd = Q.audio_data()
        for _, t in ipairs(AUDIO_TABS) do
            local ui = audio_tab_ui[t.id]
            local label = t.icon
            if t.id == "apps" and #(vd.apps or {}) > 0 then
                label = label .. " " .. #vd.apps
            end
            ui.tb.text = label
            P.set_active(ui.w, audio_tab == t.id, true)
        end
        sub_bar_box:add(audio_sub_row)
    end
end

-- 5: Body ------------------------------------------------------------------
render_body = function()
    body_box:reset()

    if main_tab == "network" then
        local ns = network.data()
        local has_wifi = false
        for _, d in ipairs(ns.devs or {}) do
            if d.type == "wifi" then has_wifi = true end
            if d.state == "connected" and d.type ~= "loopback" and d.type ~= "bridge" and d.type ~= "wifi-p2p" then
                local primary = (d.dev == ns.primary)
                local t = wibox.widget.textbox()
                t.ellipsize = "end"
                t.font = P.font
                t.markup = string.format("<span foreground='%s'>%s</span> %s: %s (%s)%s",
                    primary and C.accent or C.dim, primary and "●" or "○", esc(d.type or ""), esc(d.conn or ""),
                    esc(d.dev or ""), primary and "  <span foreground='" .. C.dim .. "'>default route</span>" or "")
                body_box:add(t)
            end
        end

        wifi_btn.visible = has_wifi
        refresh_btn.visible = has_wifi or bt.available
        if has_wifi then
            if not ns.radio then
                body_box:add(P.dim("Wi-Fi is off"))
            elseif #(ns.nets or {}) == 0 then
                body_box:add(P.dim("No networks found"))
            end
        end
        for i, n in ipairs(ns.nets or {}) do
            if i > 8 then break end
            local t = wibox.widget.textbox()
            t.ellipsize = "end"
            t.forced_width = dpi(310)
            t.font = P.font
            t.markup = string.format("<span foreground='%s'>%s</span> %s  <span foreground='%s'>%d%%%s</span>",
                n.active and C.accent or C.dim, n.active and "●" or "○", esc(n.ssid), C.dim, n.signal,
                n.secure and "  󰌾" or "")
            body_box:add(P.hover_row(t, (not n.active) and function() network.connect(n.ssid) end or nil))
        end

        if bt.available then
            local bt_toggle = P.button(bt.powered and "󰂯 on" or "󰂲 off", function()
                awful.spawn.easy_async({ "bluetoothctl", "power", bt.powered and "off" or "on" }, function()
                    gears.timer.start_new(0.4, function() refresh_bt(); return false end)
                end)
            end)
            P.set_active(bt_toggle, bt.powered, true)
            local bt_mgr = P.button("󰒓", function() awful.spawn("blueman-manager") end)
            local bt_hdr = wibox.layout.align.horizontal()
            bt_hdr:set_left(P.heading("Bluetooth"))
            bt_hdr:set_right(wibox.widget({ bt_toggle, bt_mgr, spacing = dpi(6), layout = wibox.layout.fixed.horizontal }))
            body_box:add(bt_hdr)

            if not bt.powered then
                body_box:add(P.dim("Bluetooth is off"))
            elseif #bt.devices == 0 then
                body_box:add(P.dim(bt.scanning and "Scanning…" or "No Bluetooth devices"))
            else
                for i, d in ipairs(bt.devices) do
                    if i > 6 then break end
                    local meta = d.connected and (d.battery and (d.battery .. "%") or "connected")
                        or (d.paired and "paired" or "new")
                    local t = wibox.widget.textbox()
                    t.ellipsize = "end"
                    t.forced_width = dpi(310)
                    t.font = P.font
                    t.markup = string.format("<span foreground='%s'>%s</span> %s  <span foreground='%s'>%s</span>",
                        d.connected and C.accent or C.dim, d.connected and "●" or "○",
                        esc(d.name), C.dim, esc(meta))
                    body_box:add(P.hover_row(t, function()
                        local cmd
                        if d.connected then
                            cmd = { "bluetoothctl", "disconnect", d.mac }
                        elseif d.paired then
                            cmd = { "bluetoothctl", "connect", d.mac }
                        else
                            cmd = { "sh", "-c", "bluetoothctl pair \"$1\" && bluetoothctl trust \"$1\" && bluetoothctl connect \"$1\"", "sh", d.mac }
                        end
                        awful.spawn.easy_async(cmd, function()
                            gears.timer.start_new(0.6, function() refresh_bt(); return false end)
                        end)
                    end))
                end
            end
        end
    else
        local vd = Q.audio_data()
        if audio_tab == "in" then
            body_box:add(P.heading("Input"))
            if #(vd.srcs or {}) == 0 then body_box:add(P.dim("No input devices found")) end
            for _, f in ipairs(vd.srcs or {}) do
                body_box:add(P.device_row(f[2] or f[1], f[1] == vd.defsrc, function()
                    Q.pactl({ "pactl", "set-default-source", f[1] }, function() Q.audio_refresh() end)
                end))
                if f[1] == vd.defsrc then
                    body_box:add(P.slider_row("󰍬", "󰍭", Q.pct_of(f[4]), f[3] == "true",
                        function(v) Q.pactl({ "pactl", "set-source-volume", "@DEFAULT_SOURCE@", v .. "%" }) end,
                        function() Q.pactl({ "pactl", "set-source-mute", "@DEFAULT_SOURCE@", "toggle" }, function() Q.audio_refresh() end) end))
                end
            end
        elseif audio_tab == "out" then
            body_box:add(P.heading("Output"))
            if #(vd.sinks or {}) == 0 then body_box:add(P.dim("No output devices found")) end
            for _, f in ipairs(vd.sinks or {}) do
                body_box:add(P.device_row(f[2] or f[1], f[1] == vd.defsink, function()
                    Q.pactl({ "pactl", "set-default-sink", f[1] }, function() Q.audio_refresh() end)
                end))
            end
        else
            body_box:add(P.heading("Applications"))
            if #(vd.apps or {}) == 0 then body_box:add(P.dim("No application is playing audio")) end
            for _, f in ipairs(vd.apps or {}) do
                local idx = f[1]
                body_box:add(P.dim(f[2] or "Stream"))
                body_box:add(P.slider_row("󰕾", "󰝟", Q.pct_of(f[4]), f[3] == "true",
                    function(v) Q.pactl({ "pactl", "set-sink-input-volume", idx, v .. "%" }) end,
                    function() Q.pactl({ "pactl", "set-sink-input-mute", idx, "toggle" }, function() Q.audio_refresh() end) end))
            end
        end
    end

    if popup_open() then M.popup.reposition() end
end

refresh_bt = function()
    awful.spawn.easy_async_with_shell(BT_SCRIPT, function(out)
        parse_bt(out)
        if popup_open() and main_tab == "network" then
            render_sub_bar()
            render_body()
        end
    end)
end

refresh_all = function()
    render_sliders()
    render_main_tabs(true)
    render_sub_bar()
    render_body()
    Q.brightness_refresh()
    Q.audio_refresh()
    network.refresh()
    refresh_bt()
end

root_box:add(sliders_box)
root_box:add(main_tabs_row)
root_box:add(sub_bar_box)
root_box:add(body_box)

M.popup = P.new_popup(root_box, function()
    refresh_all()
end, dpi(10))

M.popup.popup:connect_signal("property::visible", function()
    emit_changed()
end)

function M.current_tab()
    return active_bar_key()
end

function M.toggle_tab(tab, s, anchor)
    local next_main = (tab == "wifi" or tab == "bt" or tab == "network") and "network" or "audio"
    local next_audio = (tab == "in" or tab == "out" or tab == "apps") and tab or audio_tab
    s = s or awful.screen.focused()

    if popup_open() and M.popup.screen == s and main_tab == next_main
        and (next_main ~= "audio" or audio_tab == next_audio) then
        M.popup.hide()
        return
    end

    main_tab = next_main
    audio_tab = next_audio
    if popup_open() and M.popup.screen == s then
        if anchor then M.popup.anchor = anchor end
        render_main_tabs(true)
        render_sub_bar()
        render_body()
        M.popup.reposition()
        emit_changed()
    else
        M.popup.show(s, anchor)
    end
end

awesome.connect_signal("audio::changed", function()
    if popup_open() then
        render_sliders()
        if main_tab == "audio" then
            render_sub_bar()
            render_body()
        end
    end
end)
awesome.connect_signal("brightness::changed", function()
    if popup_open() then render_sliders() end
end)
awesome.connect_signal("network::changed", function()
    if popup_open() and main_tab == "network" then
        render_sub_bar()
        render_body()
    end
end)

refresh_bt()

return M
