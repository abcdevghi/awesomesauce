-- Popups and data widgets used by the bar. All colours come from theme.lua.
-- Requires: jq, pactl (pipewire-pulse), playerctl, nvidia-smi (optional).
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local dpi = require("beautiful.xresources").apply_dpi

-- Backgrounds are translucent (theme.ui_opacity) so picom can blur behind them; text colours stay solid
local ALPHA = string.format("%02x", math.floor(255 * (beautiful.popup_opacity or 0.82) + 0.5))
local function tr(c) return (type(c) == "string" and #c == 7) and (c .. ALPHA) or c end
local ACC_ALPHA = "ff" -- accent fills are opaque
local function tra(c) return (type(c) == "string" and #c == 7) and (c .. ACC_ALPHA) or c end

local C = {
    bg        = tr(beautiful.popup_bg or beautiful.bg_normal or "#181825"),
    fg        = beautiful.popup_fg or beautiful.fg_normal or "#cdd6f4",
    border    = beautiful.popup_border or beautiful.bg_focus or "#74c7ec",
    row       = tr(beautiful.popup_row or beautiful.bg_normal or "#1e1e2e"),
    hover     = tr(beautiful.popup_hover or beautiful.bg_minimize or "#313244"),
    hover2    = tr(beautiful.popup_hover2 or beautiful.bg_minimize or "#45475a"),
    dim       = beautiful.popup_dim or beautiful.fg_normal or "#a6adc8",
    accent    = beautiful.popup_accent or beautiful.bg_focus or "#74c7ec",
    accent_bg = tra(beautiful.popup_accent or beautiful.bg_focus or "#74c7ec"), -- accent as a background
    accent_fg = beautiful.fg_focus or "#11111b",
    graph_a   = tr(beautiful.graph_a or beautiful.bg_focus or "#74c7ec"),
    graph_b   = tr(beautiful.graph_b or beautiful.bg_urgent or "#f38ba8"),
    graph_c   = tr(beautiful.graph_c or beautiful.fg_normal or "#a6e3a1"),
    warn      = beautiful.warn or "#f9e2af",
    crit      = beautiful.bg_urgent or "#f38ba8",
}

local BAR_H = dpi(24)
local GAP = dpi(beautiful.bar_gap or 5)
local BAR_TOTAL = BAR_H + GAP -- the bar floats GAP below the screen edge
local esc = gears.string.xml_escape
local FONT_T = beautiful.font_text or beautiful.font -- proportional font for names and labels

-- Generic helpers -------------------------------------------------------
local function bind(w, map)
    local b = {}
    for n, fn in pairs(map) do b[#b + 1] = awful.button({}, n, fn) end
    w:buttons(b)
    return w
end

local function rounded(r)
    return function(cr, w, h) gears.shape.rounded_rect(cr, w, h, r or dpi(6)) end
end

local function hex7(x) return type(x) == "string" and (#x == 7 or #x == 9) and x:sub(1, 1) == "#" end

local function mix(a, b, f)
    if not hex7(a) or not hex7(b) then return b or a or "#1e1e2e" end
    local function rgba(h)
        local al = h:sub(8, 9)
        return tonumber(h:sub(2, 3), 16), tonumber(h:sub(4, 5), 16), tonumber(h:sub(6, 7), 16),
               tonumber(al ~= "" and al or "ff", 16)
    end
    local ar, ag, ab, aa = rgba(a)
    local br, bg, bb, ba = rgba(b)
    if not (ar and ag and ab and aa and br and bg and bb and ba) then return b end
    local function ch(x, y) return math.floor(x + (y - x) * f + 0.5) end
    if aa == 255 and ba == 255 then
        return string.format("#%02x%02x%02x", ch(ar, br), ch(ag, bg), ch(ab, bb))
    end
    return string.format("#%02x%02x%02x%02x", ch(ar, br), ch(ag, bg), ch(ab, bb), ch(aa, ba))
end

local function fade(w, to, dur, to_fg)
    dur = dur or 0.13
    local from = w._cur or w.bg
    local from_fg = w._curfg or w.fg or C.fg
    local fg_goal = to_fg or w._goal_fg
    if to_fg then w._goal_fg = to_fg end
    if w._tw then w._tw:stop(); w._tw = nil end
    if dur == 0 or not hex7(from) or not hex7(to) then
        w.bg = to
        w._cur = to
        if fg_goal then w.fg = fg_goal; w._curfg = fg_goal end
        return
    end
    local steps = math.max(1, math.floor(dur / 0.016))
    local i = 0
    w._tw = gears.timer.start_new(0.016, function()
        i = i + 1
        local e = (i / steps) * (2 - i / steps) -- ease out
        w._cur = mix(from, to, e)
        w.bg = w._cur
        if fg_goal then
            if hex7(from_fg) and hex7(fg_goal) then
                w._curfg = mix(from_fg, fg_goal, e)
                w.fg = w._curfg
            elseif i >= steps then
                w.fg = fg_goal
                w._curfg = fg_goal
            end
        end
        if i >= steps then w._tw = nil; return false end
        return true
    end)
end

-- Icon in its own fixed-width, centred box so wide glyphs are never clipped
local function icon(text, w)
    local t = wibox.widget.textbox(text)
    t.halign = "center"
    t.forced_width = dpi(w or 24)
    return t
end

local BTN_H = dpi(28)

local function button(text, fn, style)
    local tb = wibox.widget.textbox(text)
    tb.halign = "center"
    tb.valign = "center"
    tb.font = FONT_T
    local w = wibox.widget({
        { { tb, strategy = "min", width = dpi(26), widget = wibox.container.constraint },
          left = dpi(8), right = dpi(8), widget = wibox.container.margin },
        forced_height = BTN_H,
        bg = (style and style.bg) or C.hover, fg = C.fg, shape = rounded(dpi(6)),
        widget = wibox.container.background,
    })
    w._bg0 = (style and style.bg) or C.hover
    w._goal_fg = C.fg
    w:connect_signal("mouse::enter", function()
        if w._active then return end
        local hf = style and style.hover_fg
        if hf then w.fg = hf; w._curfg = hf; w._goal_fg = hf end
        fade(w, (style and style.hover) or C.hover2)
    end)
    w:connect_signal("mouse::leave", function()
        if w._active then return end
        w.fg = C.fg
        w._curfg = C.fg
        w._goal_fg = C.fg
        fade(w, w._bg0)
    end)
    bind(w, { [1] = fn })
    return w, tb
end

-- Active (sapphire) state with the same fade; hover leaves active widgets alone
local function set_active(w, on, instant)
    w._active = on and true or false
    fade(w, on and C.accent_bg or (w._bg0 or C.hover), instant and 0 or nil, on and C.accent_fg or C.fg)
end

local function hover_row(inner, fn)
    local w = wibox.widget({
        { inner, left = dpi(6), right = dpi(6), top = dpi(3), bottom = dpi(3), widget = wibox.container.margin },
        bg = C.bg, shape = rounded(dpi(4)), widget = wibox.container.background,
    })
    w:connect_signal("mouse::enter", function() fade(w, C.hover) end)
    w:connect_signal("mouse::leave", function() fade(w, C.bg) end)
    if fn then bind(w, { [1] = fn }) end
    return w
end

local function heading(text)
    local t = wibox.widget.textbox()
    t.font = FONT_T
    t.markup = string.format("<span foreground='%s'><b>%s</b></span>", C.accent, esc(text))
    return t
end

local function dim(text)
    local t = wibox.widget.textbox()
    t.font = FONT_T
    t.markup = string.format("<span foreground='%s'>%s</span>", C.dim, esc(text))
    return t
end

local function throttle(fn)
    local pending
    local t = gears.timer({
        timeout = 0.05, single_shot = true,
        callback = function() fn(pending) end,
    })
    return function(v)
        pending = v
        if not t.started then t:start() end
    end
end

local function split_tsv(line)
    local f = {}
    for field in (line .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = field end
    return f
end

local function pct_of(s) return tonumber((s or ""):match("%d+")) or 0 end

-- Popup manager ---------------------------------------------------------
local registry = {}
local menu_open = false
awesome.connect_signal("menu::opened", function() menu_open = true end)
awesome.connect_signal("menu::closed", function() menu_open = false end)

local function hide_all(except)
    for _, p in ipairs(registry) do
        if p ~= except then p.hide() end
    end
end
awesome.connect_signal("popups::hide", function() hide_all() end)

local function reposition_visible()
    for _, p in ipairs(registry) do
        if p.popup.visible then p.reposition() end
    end
end

local function new_popup(content, on_show, margin)
    local self = {}
    self.popup = awful.popup({
        widget = { content, margins = margin or dpi(10), widget = wibox.container.margin },
        visible = false, ontop = true, type = "popup_menu",
        bg = C.bg, fg = C.fg,
        border_width = 0,
        shape = rounded(dpi(8)),
    })

    function self.reposition()
        local s = self.screen or awful.screen.focused()
        local g = self.popup:geometry()
        local sg = s.geometry
        local outer = g.width -- no border
        local x = (self.anchor or mouse.coords().x) - outer / 2
        x = math.max(sg.x + dpi(6), math.min(x, sg.x + sg.width - outer - dpi(6)))
        local y = sg.y + BAR_TOTAL + dpi(4)
        x = math.floor(x)
        if self.popup.x ~= x then self.popup.x = x end
        if self.popup.y ~= y then self.popup.y = y end
    end

    -- Content is laid out asynchronously: re-clamp whenever the size changes
    self.popup:connect_signal("property::width", function()
        if self.popup.visible then self.reposition() end
    end)

    self.pinned = false

    function self.hide()
        self.popup.visible = false
        self.pinned = false
        self.hover_open = false
    end

    function self.show(s, anchor)
        hide_all(self)
        self.hover_open = false
        self.screen = s or awful.screen.focused()
        self.anchor = anchor or mouse.coords().x
        if on_show then on_show(self.screen) end
        self.popup.visible = true
        self.reposition()
        gears.timer.delayed_call(self.reposition)
    end

    function self.toggle(s, anchor)
        if self.popup.visible then self.hide() else self.show(s, anchor) end
    end

    -- Hover shows the popup; a click pins it open; a second click closes it.
    function self.hover_show(s, anchor)
        if menu_open then return end
        -- a regular (clicked or pinned) popup that is open blocks hover popups
        for _, p in ipairs(registry) do
            if p ~= self and p.popup.visible and not p.hover_open then return end
        end
        if not self.popup.visible then
            self.show(s, anchor)
            self.hover_open = true
        end
    end

    function self.hover_hide()
        if not self.pinned then self.hide() end
    end

    function self.click(s, anchor)
        if self.popup.visible and self.pinned then
            self.hide()
        elseif self.popup.visible then
            self.pinned = true
            self.hover_open = false
        else
            self.show(s, anchor)
            self.pinned = true
        end
    end

    registry[#registry + 1] = self
    return self
end

-- System monitors (graph popups) ---------------------------------------
local function monitor(title)
    local m = {}
    local rows = wibox.layout.fixed.vertical()
    rows.spacing = dpi(6)
    rows:add(heading(title))
    local info = wibox.widget.textbox()
    rows:add(info)

    function m.set_info(text)
        info.markup = string.format("<span foreground='%s'>%s</span>", C.dim, esc(text))
    end

    function m.series(name, color)
        local lbl = wibox.widget.textbox()
        local g = wibox.widget({
            max_value = 100, background_color = C.row, color = color,
            step_width = dpi(2), step_spacing = 0,
            forced_width = dpi(320), forced_height = dpi(70),
            widget = wibox.widget.graph,
        })
        rows:add(lbl)
        rows:add(g)
        return function(v, text)
            g:add_value(v)
            lbl.text = name .. "  " .. text
        end
    end

    m.popup = new_popup(rows)
    return m
end

-- Highlighting of unusually high load (sustained values; thresholds in percent)
local TH = {
    cpu  = { warn = 80, crit = 95 },
    mem  = { warn = 85, crit = 93 },
    swap = { warn = 50, crit = 80 },
    gpu  = { warn = 85, crit = 97 },
    vram = { warn = 85, crit = 95 },
}
local function level(v, t)
    if v >= t.crit then return 2 elseif v >= t.warn then return 1 end
    return 0
end
local function paint(text, lvl)
    if lvl >= 2 then
        return string.format("<span foreground='%s' weight='bold'>%s</span>", C.crit, esc(text))
    elseif lvl == 1 then
        return string.format("<span foreground='%s'>%s</span>", C.warn, esc(text))
    end
    return esc(text)
end
local function avg(hist, v, n)
    hist[#hist + 1] = v
    if #hist > n then table.remove(hist, 1) end
    local sum = 0
    for _, x in ipairs(hist) do sum = sum + x end
    return sum / #hist
end
local cpu_hist, gpu_hist = {}, {}

local cpu_mon = monitor("CPU")
local cpu_push = cpu_mon.series("Utilisation", C.graph_a)
local mem_mon = monitor("Memory")
local mem_push = mem_mon.series("RAM", C.graph_c)
local gpu_mon = monitor("GPU")
local gpu_push = gpu_mon.series("Utilisation", C.graph_a)
local gpu_vram_push = gpu_mon.series("VRAM", C.graph_b)

local cpu = wibox.widget.textbox()
do
    local pt, pi = 0, 0
    gears.timer({
        timeout = 1, autostart = true, call_now = true,
        callback = function()
            local f = io.open("/proc/stat", "r")
            if not f then return end
            local l = f:read("*l"); f:close()
            local v = {}
            for n in l:gmatch("%d+") do v[#v + 1] = tonumber(n) end
            local total = 0
            for i = 1, 8 do total = total + (v[i] or 0) end
            local idle = (v[4] or 0) + (v[5] or 0)
            local dt, di = total - pt, idle - pi
            pt, pi = total, idle
            local pct = dt > 0 and math.floor(100 * (dt - di) / dt + 0.5) or 0
            cpu.markup = paint(string.format("󰻠 %2d%%", pct), level(avg(cpu_hist, pct, 3), TH.cpu))
            cpu_push(pct, pct .. "%")
            local la = io.open("/proc/loadavg", "r")
            if la then
                local a, b, c = (la:read("*l") or ""):match("^(%S+) (%S+) (%S+)")
                la:close()
                if a then cpu_mon.set_info("Load average: " .. a .. "  " .. b .. "  " .. c) end
            end
        end,
    })
end

local mem = wibox.widget.textbox()
gears.timer({
    timeout = 2, autostart = true, call_now = true,
    callback = function()
        local f = io.open("/proc/meminfo", "r")
        if not f then return end
        local data = f:read("*a"); f:close()
        local function kb(key) return tonumber(data:match(key .. ":%s+(%d+)")) end
        local total, avail = kb("MemTotal"), kb("MemAvailable")
        local st, sf = kb("SwapTotal") or 0, kb("SwapFree") or 0
        if total and avail and total > 0 then
            local pct = math.floor(100 * (total - avail) / total + 0.5)
            local gib = 1048576
            local swap_pct = st > 0 and math.floor(100 * (st - sf) / st + 0.5) or 0
            local txt = string.format("󰍛 %2d%%", pct)
            if swap_pct >= TH.swap.warn then txt = txt .. string.format(" swap %d%%", swap_pct) end
            mem.markup = paint(txt, math.max(level(pct, TH.mem), level(swap_pct, TH.swap)))
            mem_push(pct, string.format("%.1f / %.1f GiB (%d%%)", (total - avail) / gib, total / gib, pct))
            mem_mon.set_info(string.format("Swap: %.1f / %.1f GiB", (st - sf) / gib, st / gib))
        end
    end,
})

local gpu = awful.widget.watch(
    { "nvidia-smi", "--query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu",
      "--format=csv,noheader,nounits" }, 2,
    function(w, out)
        local u, mu, mt, t = out:match("(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)")
        if not u then w.text = "󰢮 --"; return end
        u, mu, mt = tonumber(u), tonumber(mu), tonumber(mt)
        gpu_push(u, u .. "%")
        local vp = mt > 0 and math.floor(100 * mu / mt + 0.5) or 0
        gpu_vram_push(vp, string.format("%d / %d MiB (%d%%)", mu, mt, vp))
        local txt = string.format("󰢮 %2d%%", u)
        if vp >= TH.vram.warn then txt = txt .. string.format(" vram %d%%", vp) end
        w.markup = paint(txt, math.max(level(avg(gpu_hist, u, 2), TH.gpu), level(vp, TH.vram)))
        gpu_mon.set_info(string.format("Temperature: %s °C", t))
    end, wibox.widget.textbox())

-- Volume ----------------------------------------------------------------
local vol, vol_timer = awful.widget.watch(
    { "wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@" }, 2,
    function(w, out)
        local v = tonumber(out:match("Volume:%s+([%d%.]+)"))
        if not v then w.text = "󰝟 --"; return end
        local icon = out:find("MUTED") and "󰝟" or "󰕾"
        w.text = string.format("%s %d%%", icon, math.floor(v * 100 + 0.5))
    end, wibox.widget.textbox())
awesome.connect_signal("volume::update", function() vol_timer:emit_signal("timeout") end)

local vol_content = wibox.layout.fixed.vertical()
vol_content.spacing = dpi(8)
vol_content.forced_width = dpi(340)
local vol_body = wibox.layout.fixed.vertical()
vol_body.spacing = dpi(8)

local vtab = "out"
local vdata = { sinks = {}, srcs = {}, apps = {}, defsink = "", defsrc = "" }
local refresh_volume, render_volume

local function pactl(args, cb)
    awful.spawn.easy_async(args, function()
        awesome.emit_signal("volume::update")
        if cb then cb() end
    end)
end

local function slider_row(icon_on, icon_off, pct, muted, on_value, on_mute)
    local label = wibox.widget.textbox(string.format("%3d%%", pct))
    local mute_btn = icon(muted and icon_off or icon_on, 22)
    bind(mute_btn, { [1] = on_mute })
    local sl = wibox.widget({
        bar_shape = gears.shape.rounded_bar, bar_height = dpi(4),
        bar_color = C.hover2, bar_active_color = C.accent_bg,
        handle_shape = gears.shape.circle, handle_color = C.accent_bg, handle_width = dpi(14),
        minimum = 0, maximum = 100, value = pct,
        forced_height = dpi(18),
        widget = wibox.widget.slider,
    })
    local push = throttle(on_value)
    sl:connect_signal("property::value", function()
        local v = math.floor(sl.value + 0.5)
        label.text = string.format("%3d%%", v)
        push(v)
    end)
    local row = wibox.layout.align.horizontal()
    row:set_left(mute_btn)
    row:set_middle(wibox.widget({ sl, left = dpi(10), right = dpi(10), widget = wibox.container.margin }))
    row:set_right(label)
    return row
end

local function device_row(desc, active, fn)
    local t = wibox.widget.textbox()
    t.ellipsize = "end"
    t.forced_width = dpi(310)
    t.font = FONT_T
    t.markup = string.format("<span foreground='%s'>%s</span> %s",
        active and C.accent or C.dim, active and "●" or "○", esc(desc))
    return hover_row(t, fn)
end

local VOL_SCRIPT = [[
echo '##DEFSINK'; pactl get-default-sink
echo '##DEFSRC'; pactl get-default-source
echo '##SINKS'; pactl -f json list sinks | jq -r '.[] | [.name, .description, (.mute|tostring), (.volume | to_entries | .[0].value.value_percent // "0%")] | @tsv'
echo '##SRCS'; pactl -f json list sources | jq -r '.[] | select(.name | endswith(".monitor") | not) | [.name, .description, (.mute|tostring), (.volume | to_entries | .[0].value.value_percent // "0%")] | @tsv'
echo '##APPS'; pactl -f json list sink-inputs | jq -r '.[] | [(.index|tostring), (.properties["application.name"] // .properties["media.name"] // "Stream"), (.mute|tostring), (.volume | to_entries | .[0].value.value_percent // "0%")] | @tsv'
]]

local TABS = {
    { id = "out", icon = "󰕾" },
    { id = "in", icon = "󰍬" },
    { id = "apps", icon = "󰀻" },
}

local tabs_widget = wibox.layout.flex.horizontal()
tabs_widget.spacing = dpi(6)
local tab_ui = {}
for _, t in ipairs(TABS) do
    local tb = wibox.widget.textbox(t.icon)
    tb.halign = "center"
    tb.valign = "center"
    tb.font = FONT_T
    local w = wibox.widget({
        tb,
        forced_height = BTN_H,
        bg = C.hover, fg = C.fg, shape = rounded(dpi(6)),
        widget = wibox.container.background,
    })
    w._bg0 = C.hover
    w:connect_signal("mouse::enter", function() if not w._active then fade(w, C.hover2) end end)
    w:connect_signal("mouse::leave", function() if not w._active then fade(w, C.hover) end end)
    bind(w, { [1] = function() vtab = t.id; render_volume() end })
    tab_ui[t.id] = { w = w, tb = tb }
    tabs_widget:add(w)
end

local function update_tabs(instant)
    for _, t in ipairs(TABS) do
        local ui = tab_ui[t.id]
        local label = t.icon
        if t.id == "apps" and #vdata.apps > 0 then label = label .. " " .. #vdata.apps end
        ui.tb.text = label
        set_active(ui.w, t.id == vtab, instant)
    end
end

-- Monitor brightness (ddcutil, VCP 0x10) at the very top of the panel. ddcutil is slow and DDC is
-- flaky, so: the slider shows at once (last known value), the I2C bus is detected once so later calls
-- are faster, reads are retried, and slider writes are queued so only the latest value is sent.
local bright_box = wibox.layout.fixed.vertical()
local BRIGHT_FILE = gears.filesystem.get_cache_dir() .. "brightness"
local bright_cache, bright_busy, bright_pending, ddc_bus, ddc_detecting

local function read_saved()
    local f = io.open(BRIGHT_FILE, "r")
    if not f then return nil end
    local v = tonumber(f:read("*l"))
    f:close()
    return v
end

local function save_value(v)
    gears.filesystem.make_parent_directories(BRIGHT_FILE)
    local f = io.open(BRIGHT_FILE, "w")
    if f then f:write(tostring(v)); f:close() end
end

local function ddc(args, cb)
    local cmd = { "ddcutil" }
    if ddc_bus then cmd[#cmd + 1] = "--bus"; cmd[#cmd + 1] = ddc_bus end
    for _, a in ipairs(args) do cmd[#cmd + 1] = a end
    awful.spawn.easy_async(cmd, cb)
end

local function push_brightness(v)
    v = math.max(0, math.min(100, math.floor(v + 0.5)))
    bright_cache = v
    save_value(v)
    bright_pending = v
    if bright_busy then return end
    bright_busy = true
    local function run()
        local val = bright_pending
        bright_pending = nil
        ddc({ "setvcp", "10", tostring(val), "--noverify" }, function()
            if bright_pending then run() else bright_busy = false end
        end)
    end
    run()
end

local function build_brightness(cur)
    bright_box:reset()
    bright_box:add(slider_row("󰃟", "󰃟", cur, false, push_brightness, function() end))
    reposition_visible()
    awesome.emit_signal("brightness::changed", cur)
end

local function read_brightness(attempt)
    ddc({ "getvcp", "10", "--brief" }, function(out)
        local cur = out:match("VCP%s+10%s+C%s+(%d+)%s+%d+") or out:match("current value =%s*(%d+)")
        if cur then
            bright_cache = tonumber(cur)
            save_value(bright_cache)
            if not bright_busy then build_brightness(bright_cache) end
        elseif attempt < 3 then
            gears.timer.start_new(0.5, function() read_brightness(attempt + 1); return false end)
        end
    end)
end

local function refresh_brightness(cb)
    -- the slider always shows: last value this session, else the saved one, else 50
    bright_cache = bright_cache or read_saved() or 50
    build_brightness(bright_cache)
    if cb then cb(bright_cache) end
    if ddc_bus then read_brightness(1); return end
    if ddc_detecting then return end
    ddc_detecting = true
    awful.spawn.easy_async({ "ddcutil", "detect", "--brief" }, function(out)
        ddc_detecting = false
        ddc_bus = out:match("/dev/i2c%-(%d+)")
        read_brightness(1)
    end)
end

awesome.connect_signal("brightness::adjust", function(delta)
    bright_cache = bright_cache or read_saved() or 50
    local next_v = math.max(0, math.min(100, bright_cache + (delta or 0)))
    push_brightness(next_v)
    build_brightness(next_v)
end)

vol_content:add(bright_box)
vol_content:add(tabs_widget)
vol_content:add(vol_body)
update_tabs(true)

render_volume = function()
    vol_body:reset()
    update_tabs()

    if vtab == "out" then
        vol_body:add(heading("Output"))
        if #vdata.sinks == 0 then vol_body:add(dim("No output devices found")) end
        for _, f in ipairs(vdata.sinks) do
            vol_body:add(device_row(f[2] or f[1], f[1] == vdata.defsink, function()
                pactl({ "pactl", "set-default-sink", f[1] }, refresh_volume)
            end))
            if f[1] == vdata.defsink then
                vol_body:add(slider_row("󰕾", "󰝟", pct_of(f[4]), f[3] == "true",
                    function(v) pactl({ "pactl", "set-sink-volume", "@DEFAULT_SINK@", v .. "%" }) end,
                    function() pactl({ "pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle" }, refresh_volume) end))
            end
        end
    elseif vtab == "in" then
        vol_body:add(heading("Input"))
        if #vdata.srcs == 0 then vol_body:add(dim("No input devices found")) end
        for _, f in ipairs(vdata.srcs) do
            vol_body:add(device_row(f[2] or f[1], f[1] == vdata.defsrc, function()
                pactl({ "pactl", "set-default-source", f[1] }, refresh_volume)
            end))
            if f[1] == vdata.defsrc then
                vol_body:add(slider_row("󰍬", "󰍭", pct_of(f[4]), f[3] == "true",
                    function(v) pactl({ "pactl", "set-source-volume", "@DEFAULT_SOURCE@", v .. "%" }) end,
                    function() pactl({ "pactl", "set-source-mute", "@DEFAULT_SOURCE@", "toggle" }, refresh_volume) end))
            end
        end
    else
        vol_body:add(heading("Applications"))
        if #vdata.apps == 0 then vol_body:add(dim("No application is playing audio")) end
        for _, f in ipairs(vdata.apps) do
            local idx = f[1]
            vol_body:add(dim(f[2] or "Stream"))
            vol_body:add(slider_row("󰕾", "󰝟", pct_of(f[4]), f[3] == "true",
                function(v) pactl({ "pactl", "set-sink-input-volume", idx, v .. "%" }) end,
                function() pactl({ "pactl", "set-sink-input-mute", idx, "toggle" }, refresh_volume) end))
        end
    end

    reposition_visible()
end

refresh_volume = function(cb)
    awful.spawn.easy_async_with_shell(VOL_SCRIPT, function(out)
        local sec
        local d = { sinks = {}, srcs = {}, apps = {}, defsink = "", defsrc = "" }
        for line in out:gmatch("[^\n]+") do
            local m = line:match("^##(%u+)$")
            if m then sec = m
            elseif sec == "DEFSINK" then d.defsink = line
            elseif sec == "DEFSRC" then d.defsrc = line
            elseif sec == "SINKS" then d.sinks[#d.sinks + 1] = split_tsv(line)
            elseif sec == "SRCS" then d.srcs[#d.srcs + 1] = split_tsv(line)
            elseif sec == "APPS" then d.apps[#d.apps + 1] = split_tsv(line)
            end
        end
        vdata = d
        render_volume()
        if cb then cb(vdata) end
        awesome.emit_signal("audio::changed", vdata)
    end)
end

local vol_popup = new_popup(vol_content, function()
    refresh_volume()
    refresh_brightness()
end)

-- Calendar --------------------------------------------------------------
local CELL, SP = dpi(34), dpi(2)
local cal_y, cal_m = tonumber(os.date("%Y")), tonumber(os.date("%m"))
local today_btn

local function decorate(widget, flag)
    widget.halign = "center"
    if flag == "monthheader" or flag == "header" or flag == "yearheader" then
        return wibox.widget({ widget, bottom = dpi(8), widget = wibox.container.margin })
    end
    local cell = wibox.widget({
        { widget, top = dpi(4), bottom = dpi(4), widget = wibox.container.margin },
        strategy = "exact", width = CELL, widget = wibox.container.constraint,
    })
    if flag == "focus" then
        return wibox.widget({
            cell, bg = C.accent_bg, fg = C.accent_fg, shape = rounded(dpi(6)),
            widget = wibox.container.background,
        })
    end
    return cell
end

local calendar = wibox.widget({
    date = { year = tonumber(os.date("%Y")), month = tonumber(os.date("%m")), day = tonumber(os.date("%d")) },
    font = beautiful.font_text or beautiful.font, spacing = SP, start_sunday = false,
    forced_width = 7 * CELL + 6 * SP,
    fn_embed = decorate,
    widget = wibox.widget.calendar.month,
})

local calendar_box = wibox.widget({
    calendar,
    strategy = "max",
    height = dpi(230),
    widget = wibox.container.constraint,
})

local function set_cal(y, m)
    local t = os.date("*t")
    cal_y, cal_m = y, m
    if today_btn then set_active(today_btn, y == t.year and m == t.month) end
    if y == t.year and m == t.month then
        calendar.date = { year = y, month = m, day = t.day }
    else
        calendar.date = { year = y, month = m }
    end
end

local function shift(dy, dm)
    local total = cal_m + dm + dy * 12
    set_cal(cal_y + math.floor((total - 1) / 12), (total - 1) % 12 + 1)
end

bind(calendar, {
    [4] = function() shift(0, -1) end,
    [5] = function() shift(0, 1) end,
})

today_btn = button("󰃭", function() local t = os.date("*t"); set_cal(t.year, t.month) end)

local cal_controls = wibox.widget({
    (button("«", function() shift(-1, 0) end)),
    (button("‹", function() shift(0, -1) end)),
    (today_btn),
    (button("›", function() shift(0, 1) end)),
    (button("»", function() shift(1, 0) end)),
    spacing = dpi(4), layout = wibox.layout.flex.horizontal,
})

local cal_popup = new_popup(wibox.widget({
    cal_controls, calendar_box,
    spacing = dpi(8), forced_width = 7 * CELL + 6 * SP, layout = wibox.layout.fixed.vertical,
}), function()
    local t = os.date("*t")
    set_cal(t.year, t.month)
end, dpi(10))

return {
    BAR_H = BAR_H,
    BAR_TOTAL = BAR_TOTAL,
    GAP = GAP,
    cpu = { widget = cpu, popup = cpu_mon.popup },
    gpu = { widget = gpu, popup = gpu_mon.popup },
    mem = { widget = mem, popup = mem_mon.popup },
    vol = { widget = vol, popup = vol_popup },
    calendar = { popup = cal_popup },
    quick = {
        audio_data = function() return vdata end,
        audio_refresh = refresh_volume,
        pactl = pactl,
        pct_of = pct_of,
        brightness_get = function() return bright_cache or read_saved() or 50 end,
        brightness_set = push_brightness,
        brightness_refresh = refresh_brightness,
    },
    util = {
        C = C, esc = esc, font = FONT_T, icon = icon, fade = fade, mix = mix, set_active = set_active, bind = bind, rounded = rounded, button = button,
        hover_row = hover_row, heading = heading, dim = dim, throttle = throttle,
        split_tsv = split_tsv, slider_row = slider_row, device_row = device_row,
        new_popup = new_popup, reposition_visible = reposition_visible, BAR_H = BAR_H, BAR_TOTAL = BAR_TOTAL, BTN_H = BTN_H,
    },
}
