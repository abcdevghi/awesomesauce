-- Network: bar indicator + dropdown (nmcli / NetworkManager).
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local dpi = require("beautiful.xresources").apply_dpi
local P = require("popups").util
local C, esc = P.C, P.esc

local M = {}
M.widget = wibox.widget.textbox()
M.widget.halign = "center"

local WIFI = { "󰤟", "󰤢", "󰤥", "󰤨" }
local ETH, OFF, DISABLED = "󰈀", "󰤭", "󰤮"

local state = { radio = true, devs = {}, nets = {} }

local function split_nm(line)
    line = line:gsub("\\:", "\1")
    local f = {}
    for field in (line .. ":"):gmatch("([^:]*):") do
        f[#f + 1] = (field:gsub("\1", ":"))
    end
    return f
end

local SCRIPT = [=[
echo '##RADIO'; nmcli radio wifi
echo '##DEV'; nmcli -t -f DEVICE,TYPE,STATE,CONNECTION dev
echo '##ROUTE'; ip -o route show default
echo '##WIFI'; nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY dev wifi list
]=]

local function parse(out)
    local sec
    local s = { radio = true, devs = {}, nets = {} }
    local best = {}
    local best_metric
    for line in out:gmatch("[^\n]+") do
        local m = line:match("^##(%u+)$")
        if m then sec = m
        elseif sec == "RADIO" then s.radio = line:find("enabled") ~= nil
        elseif sec == "DEV" then
            local f = split_nm(line)
            s.devs[#s.devs + 1] = { dev = f[1], type = f[2], state = f[3], conn = f[4] }
        elseif sec == "ROUTE" then
            -- the interface with the lowest default-route metric carries the traffic
            local dev = line:match(" dev (%S+)")
            local metric = tonumber(line:match(" metric (%d+)")) or 0
            if dev and (not best_metric or metric < best_metric) then
                best_metric = metric
                s.primary = dev
            end
        elseif sec == "WIFI" then
            local f = split_nm(line)
            local ssid, sig = f[2], tonumber(f[3]) or 0
            if ssid and ssid ~= "" and (not best[ssid] or sig > best[ssid].signal or f[1] == "*") then
                best[ssid] = { ssid = ssid, signal = sig, secure = (f[4] or "") ~= "" and f[4] ~= "--",
                               active = f[1] == "*" or (best[ssid] and best[ssid].active) }
            end
        end
    end
    for _, n in pairs(best) do s.nets[#s.nets + 1] = n end
    table.sort(s.nets, function(a, b)
        if a.active ~= b.active then return a.active end
        return a.signal > b.signal
    end)
    state = s
end

local function active_wifi()
    for _, n in ipairs(state.nets) do if n.active then return n end end
end

local function update_bar()
    for _, d in ipairs(state.devs) do
        if d.type == "ethernet" and d.state == "connected" then
            M.widget.text = ETH
            return
        end
    end
    local w = active_wifi()
    if w then
        local idx = math.min(4, math.max(1, math.ceil(w.signal / 25)))
        M.widget.text = string.format("%s %d%%", WIFI[idx], w.signal)
    elseif not state.radio then
        M.widget.markup = string.format("<span foreground='%s'>%s</span>", C.dim, DISABLED)
    else
        M.widget.markup = string.format("<span foreground='%s'>%s</span>", C.warn, OFF)
    end
end

-- Popup -------------------------------------------------------------------
local list = wibox.layout.fixed.vertical()
list.spacing = dpi(2)
local refresh

local function act(args, delay)
    awful.spawn.easy_async(args, function()
        if delay then gears.timer.start_new(delay, function() refresh(); return false end)
        else refresh() end
    end)
end

local CONNECT = [=[
ssid="$1"
if nmcli -w 15 dev wifi connect "$ssid" >/dev/null 2>&1; then
  notify-send "Wi-Fi" "Connected to $ssid"; exit 0
fi
pw=$(rofi -theme ~/.config/awesome/rofi.rasi -dmenu -password -p "Password for $ssid" </dev/null) || exit 1
[ -n "$pw" ] || exit 1
if nmcli -w 25 dev wifi connect "$ssid" password "$pw" >/dev/null 2>&1; then
  notify-send "Wi-Fi" "Connected to $ssid"
else
  notify-send -u critical "Wi-Fi" "Could not connect to $ssid"
fi
]=]

local wifi_btn, wifi_tb = P.button("", function()
    act({ "nmcli", "radio", "wifi", state.radio and "off" or "on" }, 1)
end)
local scan_btn = P.button("󰑓", function()
    act({ "nmcli", "dev", "wifi", "rescan" }, 2.5)
end)
local edit_btn = P.button("󰒓", function() awful.spawn("nm-connection-editor") end)

local head = wibox.layout.align.horizontal()
head:set_left(P.heading("Network"))
head:set_right(wibox.widget({ wifi_btn, scan_btn, edit_btn, spacing = dpi(6), layout = wibox.layout.fixed.horizontal }))

local content = wibox.layout.fixed.vertical()
content.spacing = dpi(8)
content.forced_width = dpi(340)
content:add(head)
content:add(list)

local popup

local function rebuild()
    list:reset()
    local has_wifi = false
    for _, d in ipairs(state.devs) do
        if d.type == "wifi" then has_wifi = true end
        if d.state == "connected" and d.type ~= "loopback" and d.type ~= "bridge" and d.type ~= "wifi-p2p" then
            local primary = d.dev == state.primary
            local t = wibox.widget.textbox()
            t.ellipsize = "end"
            t.font = P.font
            t.markup = string.format("<span foreground='%s'>%s</span> %s: %s (%s)%s",
                primary and C.accent or C.dim, primary and "●" or "○", esc(d.type or ""), esc(d.conn or ""),
                esc(d.dev or ""), primary and "  <span foreground='" .. C.dim .. "'>default route</span>" or "")
            list:add(t)
        end
    end
    -- no Wi-Fi adapter (a desktop with only Ethernet): hide everything Wi-Fi related
    wifi_btn.visible = has_wifi
    scan_btn.visible = has_wifi
    if has_wifi then
        if not state.radio then
            list:add(P.dim("Wi-Fi is off"))
        elseif #state.nets == 0 then
            list:add(P.dim("No networks found"))
        end
    end
    for i, n in ipairs(state.nets) do
        if i > 10 then break end
        local t = wibox.widget.textbox()
        t.ellipsize = "end"
        t.forced_width = dpi(310)
        t.font = P.font
        t.markup = string.format("<span foreground='%s'>%s</span> %s  <span foreground='%s'>%d%%%s</span>",
            n.active and C.accent or C.dim, n.active and "●" or "○", esc(n.ssid), C.dim, n.signal,
            n.secure and "  󰌾" or "")
        list:add(P.hover_row(t, (not n.active) and function()
            awful.spawn.easy_async({ "sh", "-c", CONNECT, "sh", n.ssid }, function() refresh() end)
        end or nil))
    end
    wifi_tb.text = state.radio and "󰖩 on" or "󰖪 off"
    P.set_active(wifi_btn, state.radio)
    if popup.popup.visible then popup.reposition() end
end

refresh = function(cb)
    awful.spawn.easy_async_with_shell(SCRIPT, function(out)
        parse(out)
        update_bar()
        rebuild()
        if cb then cb(state) end
        awesome.emit_signal("network::changed", state)
    end)
end

popup = P.new_popup(content, function() refresh() end)
M.popup = popup

function M.toggle_wifi()
    act({ "nmcli", "radio", "wifi", state.radio and "off" or "on" }, 1)
end

function M.is_wifi_on()
    return state.radio
end

function M.data()
    return state
end

M.refresh = refresh

function M.rescan()
    act({ "nmcli", "dev", "wifi", "rescan" }, 2.5)
end

function M.connect(ssid)
    if not ssid or ssid == "" then return end
    awful.spawn.easy_async({ "sh", "-c", CONNECT, "sh", ssid }, function() refresh() end)
end

function M.summary()
    for _, d in ipairs(state.devs) do
        if d.type == "ethernet" and d.state == "connected" then
            return string.format("Ethernet: %s (%s)", d.conn or "connected", d.dev or "")
        end
    end
    local w = active_wifi()
    if w then return string.format("Wi-Fi: %s (%d%%)", w.ssid, w.signal) end
    return state.radio and "Wi-Fi: disconnected" or "Wi-Fi: disabled"
end

gears.timer({ timeout = 10, autostart = true, call_now = true, callback = function() refresh() end })

return M
