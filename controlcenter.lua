-- Unified Quick Settings Control Center:
--   * Quick toggles: Wi-Fi, Bluetooth, Do Not Disturb, Material You, Master/Dwindle layout
--   * Live sliders: Display brightness (ddcutil) & Master output volume
--   * Segmented tabs: Audio (Out / In / Apps), Wi-Fi (nmcli), Bluetooth (bluetoothctl)
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local dpi = require("beautiful.xresources").apply_dpi

local popups = require("popups")
local network = require("network")
local notifs = require("notifs")
local colors = require("colors")
local dwindle = require("dwindle")

local P = popups.util
local Q = popups.quick
local C, esc = P.C, P.esc

local M = {}

local active_tab = "out" -- "out" | "in" | "apps" | "wifi" | "bt"
local bt = { available = false, powered = false, scanning = false, devices = {} }

-- Bluetooth backend (bluetoothctl; degrades cleanly when absent) ----------
local BT_SCRIPT = [=[
command -v bluetoothctl >/dev/null 2>&1 || exit 0
show=$(bluetoothctl show 2>/dev/null)
[ -n "$show" ] || exit 0
echo "##AVAIL"
echo "$show" | grep -q "Powered: yes" && echo "##POWER\t1" || echo "##POWER\t0"
bluetoothctl devices Paired 2>/dev/null || bluetoothctl paired-devices 2>/dev/null || true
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

-- Layout builders ---------------------------------------------------------
local root_box = wibox.layout.fixed.vertical()
root_box.spacing = dpi(10)
root_box.forced_width = dpi(360)

local toggles_row1 = wibox.layout.flex.horizontal()
toggles_row1.spacing = dpi(6)
local toggles_row2 = wibox.layout.flex.horizontal()
toggles_row2.spacing = dpi(6)

local sliders_box = wibox.layout.fixed.vertical()
sliders_box.spacing = dpi(4)

local tabs_row = wibox.layout.flex.horizontal()
tabs_row.spacing = dpi(5)

local body_box = wibox.layout.fixed.vertical()
body_box.spacing = dpi(6)

local render_toggles, render_sliders, render_tabs, render_body
local refresh_bt, refresh_all

local function popup_open()
    return M.popup and M.popup.popup.visible
end

local function emit_changed()
    awesome.emit_signal("controlcenter::changed", popup_open(), active_tab, M.popup and M.popup.screen)
end

-- Quick toggle buttons
local wifi_btn, wifi_tb = P.button("󰖩 Wi-Fi", function() network.toggle_wifi() end)
local bt_btn, bt_tb = P.button("󰂯 BT", function()
    if not bt.available then return end
    awful.spawn.easy_async({ "bluetoothctl", "power", bt.powered and "off" or "on" }, function()
        gears.timer.start_new(0.4, function() refresh_bt(); return false end)
    end)
end)
local dnd_btn, dnd_tb = P.button("󰂚 DND", function()
    notifs.toggle_dnd()
    if render_toggles then render_toggles() end
end)
local mat_btn, mat_tb = P.button("󰸌 Palette", function()
    colors.toggle()
end)
local lay_btn, lay_tb = P.button("󰕰 Layout", function()
    awful.layout.inc(1)
    if render_toggles then render_toggles() end
end)

toggles_row1:add(wifi_btn)
toggles_row1:add(bt_btn)
toggles_row1:add(dnd_btn)
toggles_row2:add(mat_btn)
toggles_row2:add(lay_btn)

render_toggles = function()
    local won = network.is_wifi_on()
    wifi_tb.text = won and "󰖩 Wi-Fi" or "󰖪 Wi-Fi"
    P.set_active(wifi_btn, won, true)

    bt_btn.visible = bt.available
    if bt.available then
        bt_tb.text = bt.powered and "󰂯 BT on" or "󰂲 BT off"
        P.set_active(bt_btn, bt.powered, true)
    end

    local dnd = notifs.is_dnd()
    dnd_tb.text = dnd and "󰂛 DND on" or "󰂚 DND"
    P.set_active(dnd_btn, dnd, true)

    local mat = colors.is_material()
    mat_tb.text = mat and "󰸌 Material" or "󰸌 Mocha"
    P.set_active(mat_btn, mat, true)

    local is_dw = awful.layout.get(awful.screen.focused()) == dwindle
    lay_tb.text = is_dw and "󰕰 Dwindle" or "󰕰 Master"
    P.set_active(lay_btn, is_dw, true)
end

-- Sliders (Brightness + Master Volume)
render_sliders = function()
    sliders_box:reset()
    local b_val = Q.brightness_get()
    sliders_box:add(P.slider_row("󰃟", "󰃟", b_val, false, function(v)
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

-- Tabs
local TABS = {
    { id = "out",  label = "󰕾 Out" },
    { id = "in",   label = "󰍬 In" },
    { id = "apps", label = "󰀻 Apps" },
    { id = "wifi", label = "󰖩 Wi-Fi" },
    { id = "bt",   label = "󰂯 BT" },
}
local tab_ui = {}

for _, t in ipairs(TABS) do
    local tb = wibox.widget.textbox(t.label)
    tb.halign = "center"
    tb.font = P.font
    local w = wibox.widget({
        { tb, left = dpi(4), right = dpi(4), top = dpi(4), bottom = dpi(4), widget = wibox.container.margin },
        bg = C.hover, fg = C.fg, shape = P.rounded(dpi(5)),
        widget = wibox.container.background,
    })
    w._bg0 = C.hover
    w._goal_fg = C.fg
    w:connect_signal("mouse::enter", function() if not w._active then P.fade(w, C.hover2, nil, C.fg) end end)
    w:connect_signal("mouse::leave", function() if not w._active then P.fade(w, C.hover, nil, C.fg) end end)
    P.bind(w, {
        [1] = function()
            active_tab = t.id
            render_tabs(true)
            render_body()
            emit_changed()
        end,
    })
    tab_ui[t.id] = { w = w, tb = tb, def = t }
    tabs_row:add(w)
end

render_tabs = function(instant)
    local vd = Q.audio_data()
    for _, t in ipairs(TABS) do
        local ui = tab_ui[t.id]
        local txt = t.label
        if t.id == "apps" and #(vd.apps or {}) > 0 then
            txt = "󰀻 " .. #vd.apps
        end
        ui.tb.text = txt
        if t.id == "bt" then
            ui.w.visible = bt.available
            if not bt.available and active_tab == "bt" then active_tab = "wifi" end
        end
        P.set_active(ui.w, t.id == active_tab, instant)
    end
end

-- Body renderer
render_body = function()
    body_box:reset()
    local vd = Q.audio_data()

    if active_tab == "out" then
        local hdr = wibox.layout.align.horizontal()
        hdr:set_left(P.heading("Output Devices"))
        hdr:set_right(P.button("Mixer", function() awful.spawn("pavucontrol") end))
        body_box:add(hdr)
        if #(vd.sinks or {}) == 0 then body_box:add(P.dim("No output devices found")) end
        for _, f in ipairs(vd.sinks or {}) do
            body_box:add(P.device_row(f[2] or f[1], f[1] == vd.defsink, function()
                Q.pactl({ "pactl", "set-default-sink", f[1] }, function() Q.audio_refresh() end)
            end))
        end

    elseif active_tab == "in" then
        body_box:add(P.heading("Input Devices"))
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

    elseif active_tab == "apps" then
        body_box:add(P.heading("Application Streams"))
        if #(vd.apps or {}) == 0 then body_box:add(P.dim("No application is playing audio")) end
        for _, f in ipairs(vd.apps or {}) do
            local idx = f[1]
            body_box:add(P.dim(f[2] or "Stream"))
            body_box:add(P.slider_row("󰕾", "󰝟", Q.pct_of(f[4]), f[3] == "true",
                function(v) Q.pactl({ "pactl", "set-sink-input-volume", idx, v .. "%" }) end,
                function() Q.pactl({ "pactl", "set-sink-input-mute", idx, "toggle" }, function() Q.audio_refresh() end) end))
        end

    elseif active_tab == "wifi" then
        local ns = network.data()
        local hdr = wibox.layout.align.horizontal()
        hdr:set_left(P.heading("Network"))
        hdr:set_right(wibox.widget({
            P.button("󰑓 Scan", function() network.rescan() end),
            P.button("󰒓", function() awful.spawn("nm-connection-editor") end),
            spacing = dpi(5), layout = wibox.layout.fixed.horizontal,
        }))
        body_box:add(hdr)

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
                    esc(d.dev or ""), primary and "  <span foreground='" .. C.dim .. "'>default</span>" or "")
                body_box:add(t)
            end
        end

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
            t.forced_width = dpi(330)
            t.font = P.font
            t.markup = string.format("<span foreground='%s'>%s</span> %s  <span foreground='%s'>%d%%%s</span>",
                n.active and C.accent or C.dim, n.active and "●" or "○", esc(n.ssid), C.dim, n.signal,
                n.secure and "  󰌾" or "")
            body_box:add(P.hover_row(t, (not n.active) and function() network.connect(n.ssid) end or nil))
        end

    elseif active_tab == "bt" then
        local hdr = wibox.layout.align.horizontal()
        hdr:set_left(P.heading("Bluetooth"))
        hdr:set_right(wibox.widget({
            P.button(bt.scanning and "󰑓 Scanning…" or "󰑓 Scan", function()
                if not bt.available or not bt.powered or bt.scanning then return end
                bt.scanning = true
                render_body()
                awful.spawn.easy_async({ "bluetoothctl", "--timeout", "6", "scan", "on" }, function()
                    bt.scanning = false
                    refresh_bt()
                end)
            end),
            P.button("󰒓", function() awful.spawn("blueman-manager") end),
            spacing = dpi(5), layout = wibox.layout.fixed.horizontal,
        }))
        body_box:add(hdr)

        if not bt.available then
            body_box:add(P.dim("No Bluetooth adapter detected"))
        elseif not bt.powered then
            body_box:add(P.dim("Bluetooth is off"))
        elseif #bt.devices == 0 then
            body_box:add(P.dim("No devices found (click Scan)"))
        else
            for i, d in ipairs(bt.devices) do
                if i > 8 then break end
                local meta = {}
                if d.connected then
                    meta[#meta + 1] = d.battery and string.format("%d%%", d.battery) or "connected"
                elseif d.paired then
                    meta[#meta + 1] = "paired"
                else
                    meta[#meta + 1] = "new"
                end
                local t = wibox.widget.textbox()
                t.ellipsize = "end"
                t.forced_width = dpi(330)
                t.font = P.font
                t.markup = string.format("<span foreground='%s'>%s</span> %s  <span foreground='%s'>%s</span>",
                    d.connected and C.accent or C.dim, d.connected and "●" or "○",
                    esc(d.name), C.dim, esc(table.concat(meta, " · ")))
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

    if popup_open() then M.popup.reposition() end
end

refresh_bt = function()
    awful.spawn.easy_async_with_shell(BT_SCRIPT, function(out)
        parse_bt(out)
        render_toggles()
        render_tabs(true)
        if popup_open() then render_body() end
    end)
end

refresh_all = function()
    render_toggles()
    render_tabs(true)
    render_sliders()
    render_body()
    Q.brightness_refresh()
    Q.audio_refresh()
    network.refresh()
    refresh_bt()
end

root_box:add(P.heading("Quick Settings"))
root_box:add(toggles_row1)
root_box:add(toggles_row2)
root_box:add(sliders_box)
root_box:add(tabs_row)
root_box:add(body_box)

M.popup = P.new_popup(root_box, function()
    refresh_all()
end, dpi(12))

M.popup.popup:connect_signal("property::visible", function()
    emit_changed()
end)

function M.current_tab()
    return active_tab
end

function M.toggle_tab(tab, s, anchor)
    tab = tab or active_tab
    s = s or awful.screen.focused()
    if popup_open() and M.popup.screen == s and active_tab == tab then
        M.popup.hide()
        return
    end
    active_tab = tab
    if popup_open() and M.popup.screen == s then
        if anchor then M.popup.anchor = anchor end
        render_tabs(true)
        render_body()
        M.popup.reposition()
        emit_changed()
    else
        M.popup.show(s, anchor)
    end
end

-- Live sync signals from bar/other modules
awesome.connect_signal("audio::changed", function()
    if popup_open() then
        render_sliders()
        render_tabs(true)
        if active_tab == "out" or active_tab == "in" or active_tab == "apps" then render_body() end
    end
end)
awesome.connect_signal("brightness::changed", function()
    if popup_open() then render_sliders() end
end)
awesome.connect_signal("network::changed", function()
    if popup_open() then
        render_toggles()
        if active_tab == "wifi" then render_body() end
    end
end)
awesome.connect_signal("notifs::changed", function()
    if popup_open() then render_toggles() end
end)
tag.connect_signal("property::layout", function()
    if popup_open() then render_toggles() end
end)

-- Initial probe so Bluetooth toggle visibility is known early
refresh_bt()

return M
