-- Floating, rounded wibar with zebra-striped blocks.
-- The wibar window itself is transparent and spans the screen width; the visible
-- bar is drawn inside it with GAP margins. The launcher segment extends into the
-- left/top margin, so a click at the very corner of the screen still hits it.
--   left:   launcher, taglist, promptbox
--   middle: tasklist (focused window first)
--   right:  media pill, monitors, volume, notifications, systray, clock
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local dpi = require("beautiful.xresources").apply_dpi

local popups = require("popups")
local media = require("media")
local notifs = require("notifs")
local network = require("network")
local controlcenter = require("controlcenter")
local mainmenu = require("menu")

local BAR_H = popups.BAR_H
local GAP = popups.GAP
local BAR_TOTAL = popups.BAR_TOTAL
local RADIUS = dpi(beautiful.bar_radius or 10)
-- Bar backgrounds are translucent (theme.ui_opacity); text and icons stay solid
local ALPHA = string.format("%02x", math.floor(255 * (beautiful.ui_opacity or 0.9) + 0.5))
local function tr(c) return (type(c) == "string" and #c == 7) and (c .. ALPHA) or c end
local BAR_BG = tr(beautiful.bg_normal or "#1e1e2e")
local ZEBRA_A = tr(beautiful.zebra_a or beautiful.bg_normal or "#262637")
local ZEBRA_B = tr(beautiful.zebra_b or beautiful.bg_normal or "#181825")
local HOVER = tr(beautiful.popup_hover2 or beautiful.bg_minimize or "#45475a")
local esc = gears.string.xml_escape

-- Helpers ---------------------------------------------------------------
local function bind(w, map)
    local b = {}
    for n, fn in pairs(map) do
        b[#b + 1] = awful.button({}, n, function(...)
            if mainmenu.is_open() then
                mainmenu:hide()
                return
            end
            fn(...)
        end)
    end
    w:buttons(b)
    return w
end

local function pad(w, l, r)
    return wibox.widget({ w, left = dpi(l or 8), right = dpi(r or 8), widget = wibox.container.margin })
end

local function run(cmd)
    return function() awful.spawn.with_shell(cmd) end
end

local function cap(tl, tr, br, bl)
    if GAP == 0 then return nil end -- flush bar: square ends
    return function(cr, w, h)
        gears.shape.partially_rounded_rect(cr, w, h, tl, tr, br, bl, RADIUS)
    end
end

-- One visible segment of the bar. Returns the outer widget (margins, hit area)
-- and the inner background container (colour, shape).
local function seg(widget, o)
    o = o or {}
    local bgc = wibox.widget({ widget, bg = o.bg, shape = o.shape, widget = wibox.container.background })
    local outer = wibox.widget({
        bgc, top = GAP, left = o.left or 0, right = o.right or 0, widget = wibox.container.margin,
    })
    return outer, bgc
end

local function step_tag(s, d)
    local t = s.selected_tag
    local target = t and s.tags[t.index + d]
    if target then target:view_only() end
end

local function tip(objects, text_fn)
    local tt = awful.tooltip({
        objects = objects,
        timer_function = function()
            if mainmenu.is_open() then return nil end
            return text_fn()
        end,
        delay_show = 0.5,
    })
    awesome.connect_signal("menu::opened", function()
        for _, obj in ipairs(objects) do
            obj:emit_signal("mouse::leave")
        end
        if tt.visible ~= nil then tt.visible = false end
    end)
    return tt
end

-- Focus history: the most recently focused client represents its workspace
local focus_stamp = setmetatable({}, { __mode = "k" })
local stamp = 0
client.connect_signal("focus", function(c)
    if awesome._snapshot_client and c ~= awesome._snapshot_client then return end
    stamp = stamp + 1
    focus_stamp[c] = stamp
    for _, t in ipairs(c:tags()) do t:emit_signal("property::name") end -- refresh taglist icons
end)

local function pick_client(t)
    local best, best_stamp = nil, -1
    for _, c in ipairs(t:clients()) do
        local st = focus_stamp[c] or 0
        if st > best_stamp then best, best_stamp = c, st end
    end
    return best
end

local function first_char(str)
    return (str or "?"):match("[%z\1-\127\194-\244][\128-\191]*") or "?"
end

-- Workspace pill ---------------------------------------------------------
local mix = popups.util.mix

local ACC_ALPHA = "ff" -- accent fills are opaque
local function tra(c) return (type(c) == "string" and #c == 7) and (c .. ACC_ALPHA) or c end
local PILL_EMPTY = (beautiful.bg_normal or "#1e1e2e") .. "00" -- same colour as the bar, fully transparent
local PILL_OCC = tr(beautiful.pill_occupied or "#313244")
local PILL_ACTIVE = tra(beautiful.bg_focus or "#74c7ec")
local PILL_URGENT = tra(beautiful.bg_urgent or "#f38ba8")
local PILL_HOVER = tr(beautiful.popup_hover2 or beautiful.bg_minimize or "#45475a")
local TEXT = beautiful.fg_normal or "#cdd6f4"
local ON_ACTIVE = beautiful.fg_focus or "#11111b"

local function paint(self)
    local base = self._occupied and PILL_OCC or PILL_EMPTY
    local bg, fg = mix(base, PILL_ACTIVE, self._f), mix(TEXT, ON_ACTIVE, self._f)
    local h = self._h or 0
    if h > 0 then
        local sel = self._f > 0.5
        bg = mix(bg, sel and TEXT or PILL_HOVER, (sel and 0.18 or 0.6) * h)
    end
    if self._urgent and self._flash then bg, fg = PILL_URGENT, ON_ACTIVE end
    if self._dropping then bg, fg = mix(base, PILL_ACTIVE, 0.5), mix(TEXT, ON_ACTIVE, 0.5) end
    self._pill.bg = bg
    self._num.markup = string.format("<span foreground='%s'>%s</span>", fg, esc(self._name or ""))
    self._letter.markup = string.format("<span foreground='%s'>%s</span>", fg, esc(self._letter_text or ""))
end

local function animate(self, target)
    if self._anim then self._anim:stop() end
    self._anim = gears.timer.start_new(0.016, function()
        local d = target - self._f
        if math.abs(d) <= 0.12 then
            self._f = target
            paint(self)
            self._anim = nil
            return false
        end
        self._f = self._f + (d > 0 and 0.12 or -0.12)
        paint(self)
        return true
    end)
end

local function set_urgent(self, on)
    if on and not self._urgent then
        self._urgent, self._flash = true, true
        gears.timer.start_new(0.5, function()
            self._flash = not self._flash
            paint(self)
            return self._urgent
        end)
    elseif not on and self._urgent then
        self._urgent, self._flash = false, false
    end
end

local function animate_hover(self, target)
    if self._hanim then self._hanim:stop() end
    self._hanim = gears.timer.start_new(0.016, function()
        local d = target - self._h
        if math.abs(d) <= 0.15 then
            self._h = target
            paint(self)
            self._hanim = nil
            return false
        end
        self._h = self._h + (d > 0 and 0.15 or -0.15)
        paint(self)
        return true
    end)
end

local function update_tag(self, t)
    if not self._init then
        self._init = true
        self._pill = self:get_children_by_id("pill")[1]
        self._num = self:get_children_by_id("num")[1]
        self._icon = self:get_children_by_id("icon")[1]
        self._letter = self:get_children_by_id("letter")[1]
        self._f = t.selected and 1 or 0
        self._h = 0
        self:connect_signal("mouse::enter", function() if not mainmenu.is_open() then animate_hover(self, 1) end end)
        self:connect_signal("mouse::leave", function() animate_hover(self, 0) end)
        awesome.connect_signal("menu::opened", function() animate_hover(self, 0) end)
    end
    local c = pick_client(t)
    self._occupied = c ~= nil
    self._name = t.name
    self._tag = t
    if c then
        self._num.visible = false
        if c.icon then
            self._icon.client = c
            self._icon.visible = true
            self._letter.visible = false
        else
            self._icon.visible = false
            self._letter_text = first_char(c.class):upper()
            self._letter.visible = true
        end
    else
        self._num.visible = true
        self._icon.visible = false
        self._letter.visible = false
    end

    local urgent = false
    for _, cl in ipairs(t:clients()) do
        if cl.urgent then urgent = true; break end
    end
    set_urgent(self, urgent and not t.selected)

    -- selecting is instant; only deselecting fades out
    if t.selected then
        if self._anim then self._anim:stop(); self._anim = nil end
        self._f = 1
        paint(self)
    elseif self._f ~= 0 then
        animate(self, 0)
    else
        paint(self)
    end
end

-- Drag the focused app's icon from the current workspace onto another workspace -------
local function cell_at(x, y)
    for sc in screen do
        local w = sc.wibar
        if w then
            for _, r in ipairs(w:find_widgets(x - w.x, y - w.y) or {}) do
                if r.widget._tag then return r.widget end
            end
        end
    end
end

local function set_drop(cell, on)
    if cell and cell._pill then
        cell._dropping = on
        paint(cell)
    end
end

local function start_icon_drag(c)
    if not c or not c.valid then return end
    local face = c.icon and wibox.widget({ image = c.icon, resize = true, widget = wibox.widget.imagebox })
        or wibox.widget({ text = first_char(c.class):upper(), halign = "center", widget = wibox.widget.textbox })
    local ghost = wibox({
        width = dpi(32), height = dpi(32), ontop = true, visible = false, type = "dock",
        bg = beautiful.popup_bg or beautiful.bg_normal, input_passthrough = true,
        shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, dpi(8)) end,
    })
    ghost.widget = wibox.widget({ face, margins = dpi(5), widget = wibox.container.margin })
    local m0 = mouse.coords()
    ghost.x, ghost.y = m0.x - dpi(16), m0.y - dpi(16)
    ghost.visible = true

    local hover
    mousegrabber.run(function(m)
        if not c.valid then
            ghost.visible = false
            set_drop(hover, false)
            return false
        end
        ghost.x, ghost.y = m.x - dpi(16), m.y - dpi(16)
        local cell = cell_at(m.x, m.y)
        if cell and cell._tag == c.first_tag then cell = nil end -- dropping back = abort
        if cell ~= hover then
            set_drop(hover, false)
            hover = cell
            set_drop(hover, true)
        end
        if m.buttons[1] then return true end

        ghost.visible = false
        set_drop(hover, false)
        local t = hover and hover._tag
        if t then
            c:move_to_tag(t)
            t:view_only()
            client.focus = c
            c:raise()
        end
        return false
    end, "fleur")
end

-- Systray: one instance, living in a dropdown (the tray cannot be translucent, so it stays out of the bar)
local tray = wibox.widget.systray()
tray.base_size = dpi(20)
local tray_popup = popups.util.new_popup(wibox.widget({
    tray, strategy = "min", width = dpi(80), height = dpi(28), widget = wibox.container.constraint,
}), function(s)
    if tray.set_screen then tray:set_screen(s) end
end)
local tray_updaters = {}
local function tray_update() for _, f in ipairs(tray_updaters) do f() end end
awesome.connect_signal("tray::toggle", function()
    local sc = awful.screen.focused()
    tray_popup.toggle(sc, sc.geometry.x + sc.geometry.width - dpi(60))
end)
awesome.connect_signal("systray::update", tray_update)

awesome.connect_signal("popups::vol_toggle", function()
    local sc = awful.screen.focused()
    controlcenter.toggle_tab("out", sc, sc.geometry.x + sc.geometry.width - dpi(180))
end)
awesome.connect_signal("network::toggle", function()
    local sc = awful.screen.focused()
    controlcenter.toggle_tab("wifi", sc, sc.geometry.x + sc.geometry.width - dpi(100))
end)
awesome.connect_signal("controlcenter::bt_toggle", function()
    local sc = awful.screen.focused()
    controlcenter.toggle_tab("bt", sc, sc.geometry.x + sc.geometry.width - dpi(100))
end)
awesome.connect_signal("popups::calendar_toggle", function()
    local sc = awful.screen.focused()
    popups.calendar.popup.toggle(sc, sc.geometry.x + sc.geometry.width - dpi(90))
end)

-- Per-screen bar --------------------------------------------------------
return function(s)
    -- Launcher (fixed width so the glyph is never clipped)
    local launcher_icon = wibox.widget({
        text = "󰀻", halign = "center", forced_width = dpi(28), widget = wibox.widget.textbox,
    })
    local launcher, launcher_bg = seg(launcher_icon, { bg = ZEBRA_A, shape = cap(true, false, false, true), left = GAP })
    bind(launcher, {
        [1] = run("rofi -theme ~/.config/awesome/rofi.rasi -show drun -show-icons"),
        [2] = run("kitty"),
        [3] = function()
            mainmenu:toggle({ coords = { x = s.geometry.x, y = s.geometry.y + BAR_TOTAL } })
        end,
    })
    launcher_bg.fg = TEXT
    launcher:connect_signal("mouse::enter", function() if not mainmenu.is_open() then popups.util.fade(launcher_bg, HOVER, nil, TEXT) end end)
    launcher:connect_signal("mouse::leave", function() popups.util.fade(launcher_bg, ZEBRA_A, nil, TEXT) end)
    awesome.connect_signal("menu::opened", function() popups.util.fade(launcher_bg, ZEBRA_A, nil, TEXT) end)

    s.promptbox = awful.widget.prompt()

    s.taglist = awful.widget.taglist({
        screen = s,
        filter = awful.widget.taglist.filter.all,
        buttons = gears.table.join(
            awful.button({}, 1, function(t)
                if mainmenu.is_open() then mainmenu:hide(); return end
                local was_selected = t.selected
                t:view_only()
                local c = client.focus
                if was_selected and c and c.first_tag == t then start_icon_drag(c) end
            end),
            awful.button({ "Mod4" }, 1, function(t)
                if mainmenu.is_open() then mainmenu:hide(); return end
                local c = client.focus
                if c then
                    c:move_to_tag(t)
                    t:view_only() -- follow the window
                    client.focus = c
                    c:raise()
                end
            end),
            awful.button({}, 2, function(t)
                if mainmenu.is_open() then mainmenu:hide(); return end
                if client.focus then client.focus:move_to_tag(t) end
            end),
            awful.button({}, 3, function(t)
                if mainmenu.is_open() then mainmenu:hide(); return end
                awful.tag.viewtoggle(t)
            end),
            awful.button({ "Mod4" }, 3, function(t)
                if mainmenu.is_open() then mainmenu:hide(); return end
                if client.focus then client.focus:toggle_tag(t) end
            end),
            awful.button({}, 4, function()
                if mainmenu.is_open() then mainmenu:hide(); return end
                step_tag(s, -1)
            end),
            awful.button({}, 5, function()
                if mainmenu.is_open() then mainmenu:hide(); return end
                step_tag(s, 1)
            end)
        ),
        layout = { spacing = dpi(2), layout = wibox.layout.fixed.horizontal },
        widget_template = {
            {
                { id = "pill", widget = wibox.container.background },
                {
                    {
                        { id = "num", halign = "center", forced_width = dpi(16), widget = wibox.widget.textbox },
                        { id = "icon", forced_width = dpi(16), forced_height = dpi(16), widget = awful.widget.clienticon },
                        { id = "letter", halign = "center", forced_width = dpi(16), widget = wibox.widget.textbox },
                        layout = wibox.layout.fixed.horizontal,
                    },
                    left = dpi(5), right = dpi(5), top = dpi(4), bottom = dpi(4),
                    widget = wibox.container.margin,
                },
                layout = wibox.layout.stack,
            },
            id = "background_role",
            widget = wibox.container.background,
            create_callback = function(self, t) update_tag(self, t) end,
            update_callback = function(self, t) update_tag(self, t) end,
        },
    })

    local taglist_seg = seg(wibox.widget({
        s.taglist, s.promptbox, layout = wibox.layout.fixed.horizontal,
    }), { bg = BAR_BG })

    -- Middle: tasklist (icon for every window, title only for the focused one)
    s.tasklist = awful.widget.tasklist({
        screen = s,
        filter = function(c, scr)
            if c == awesome._snapshot_client and c.screen == scr then
                for _, t in ipairs(c:tags()) do
                    if t.selected then return true end
                end
            end
            return awful.widget.tasklist.filter.currenttags(c, scr)
        end,
        buttons = gears.table.join(
            awful.button({}, 1, function(c)
                if mainmenu.is_open() then mainmenu:hide(); return end
                if c == client.focus then
                    c.minimized = true
                else
                    c:emit_signal("request::activate", "tasklist", { raise = true })
                end
            end),
            awful.button({}, 2, function(c)
                if mainmenu.is_open() then mainmenu:hide(); return end
                c:kill()
            end),
            awful.button({}, 3, function(c)
                if mainmenu.is_open() then mainmenu:hide(); return end
                mainmenu:show_client(c)
            end),
            awful.button({}, 4, function()
                if mainmenu.is_open() then mainmenu:hide(); return end
                awful.client.focus.byidx(1)
            end),
            awful.button({}, 5, function()
                if mainmenu.is_open() then mainmenu:hide(); return end
                awful.client.focus.byidx(-1)
            end)
        ),
        source = function()
            local f = awesome._snapshot_client or client.focus
            local list = {}
            if f then list[1] = f end
            for _, c in ipairs(client.get()) do
                if c ~= f then list[#list + 1] = c end
            end
            return list
        end,
        layout = { spacing = dpi(4), layout = wibox.layout.fixed.horizontal },
        widget_template = {
            {
                {
                    { id = "clienticon", forced_width = dpi(18), forced_height = dpi(18),
                      widget = awful.widget.clienticon },
                    { { id = "text_role", ellipsize = "end", font = beautiful.font_text or beautiful.font,
                        widget = wibox.widget.textbox },
                      left = dpi(6), strategy = "max", width = dpi(340),
                      widget = wibox.container.constraint },
                    layout = wibox.layout.fixed.horizontal,
                },
                left = dpi(8), right = dpi(8), top = dpi(3), bottom = dpi(3),
                widget = wibox.container.margin,
            },
            id = "background_role",
            widget = wibox.container.background,
            create_callback = function(self, c)
                self._client = c
                self:get_children_by_id("clienticon")[1].client = c
                self:get_children_by_id("text_role")[1].visible = (c == (awesome._snapshot_client or client.focus))
                if c == awesome._snapshot_client then
                    self.bg = beautiful.tasklist_bg_focus
                    self.fg = beautiful.tasklist_fg_focus
                end
                tip({ self }, function() return (self._client and self._client.valid) and (self._client.name or "") or "" end)
            end,
            update_callback = function(self, c)
                self._client = c
                self:get_children_by_id("clienticon")[1].client = c
                self:get_children_by_id("text_role")[1].visible = (c == (awesome._snapshot_client or client.focus))
                if c == awesome._snapshot_client then
                    self.bg = beautiful.tasklist_bg_focus
                    self.fg = beautiful.tasklist_fg_focus
                end
            end,
        },
    })
    local tasklist_seg = seg(s.tasklist, { bg = BAR_BG })

    -- Right: zebra-striped blocks ---------------------------------------
    local blocks = {}
    local by_outer = {}
    local function block(widget, opts)
        local outer, bgc = seg(widget, opts)
        bgc.fg = TEXT
        bgc._curfg = TEXT
        bgc._goal_fg = TEXT
        local b = { outer = outer, bg = bgc, color = bgc.bg }
        blocks[#blocks + 1] = b
        by_outer[outer] = b
        outer:connect_signal("mouse::enter", function() if not b.active and not mainmenu.is_open() then popups.util.fade(bgc, HOVER, nil, TEXT) end end)
        outer:connect_signal("mouse::leave", function() if not b.active then popups.util.fade(bgc, b.color, nil, TEXT) end end)
        awesome.connect_signal("menu::opened", function() if not b.active then popups.util.fade(bgc, b.color, nil, TEXT) end end)
        return outer
    end
    local function restripe()
        local i = 0
        for _, b in ipairs(blocks) do
            if b.outer.visible ~= false then
                i = i + 1
                b.color = (i % 2 == 1) and ZEBRA_B or ZEBRA_A
                if not b.active then popups.util.fade(b.bg, b.color, 0, TEXT) end
            end
        end
    end

    -- Media pill
    local function mctl(args) return function() media.ctl(args) end end
    local media_pill = bind(wibox.widget({
        media.pill, top = 0, bottom = 0, left = 0, right = 0,
        widget = wibox.container.margin,
    }), {
        [1] = function() media.popup.toggle(s) end,
        [2] = mctl({ "next" }),
        [3] = mctl({ "play-pause" }),
        [4] = mctl({ "volume", "0.05+" }),
        [5] = mctl({ "volume", "0.05-" }),
        [8] = mctl({ "previous" }),
        [9] = mctl({ "next" }),
    })
    local media_block = block(media_pill)
    media_block.visible = media.active()
    awesome.connect_signal("media::changed", function()
        media_block.visible = media.active()
        restripe()
    end)

    -- System monitors: graph on hover, click pins it open, right-click opens TUI monitor
    local function monitor_block(mon, rmb_cmd)
        local b = block(pad(mon.widget))
        bind(b, {
            [1] = function() mon.popup.click(s) end,
            [2] = function() mon.popup.toggle(s) end,
            [3] = rmb_cmd and run(rmb_cmd) or nil,
        })
        b:connect_signal("mouse::enter", function() if not mainmenu.is_open() then mon.popup.hover_show(s) end end)
        b:connect_signal("mouse::leave", function() mon.popup.hover_hide() end)
        return b
    end
    local sys_mon_cmd = "kitty -e sh -c 'command -v btop >/dev/null && exec btop || (command -v htop >/dev/null && exec htop || exec top)'"
    local gpu_mon_cmd = "kitty -e sh -c 'command -v nvtop >/dev/null && exec nvtop || exec watch -n1 nvidia-smi'"
    local cpu_block = monitor_block(popups.cpu, sys_mon_cmd)
    local gpu_block = monitor_block(popups.gpu, gpu_mon_cmd)
    local mem_block = monitor_block(popups.mem, sys_mon_cmd)

    -- Tray button (shown only while some app has a tray icon); opens the dropdown
    local tray_btn
    if s == screen.primary then
        local tray_icon = popups.util.icon("󰅀", 24)
        tray_btn = bind(block(pad(tray_icon, 6, 6)), {
            [1] = function() tray_popup.toggle(s) end,
        })
        tray_popup.popup:connect_signal("property::visible", function()
            tray_icon.text = tray_popup.popup.visible and "󰅃" or "󰅀" -- up while open
        end)
        local function upd()
            local n = awesome.systray()
            tray_btn.visible = (n or 0) > 0
            if (n or 0) == 0 then tray_popup.hide() end
            restripe()
        end
        tray_updaters[#tray_updaters + 1] = upd
        tray_btn.visible = false
    end

    local notif_block = bind(block(pad(wibox.widget({ notifs.widget, strategy = "min", width = dpi(26),
        widget = wibox.container.constraint }))), {
        [1] = function() notifs.popup.toggle(s) end,
        [2] = function() notifs.clear_all() end,
        [3] = function() notifs.toggle_dnd() end,
    })

    local function sink(args)
        return function()
            awful.spawn.easy_async(args, function() awesome.emit_signal("volume::update") end)
        end
    end
    local vol_block = bind(block(pad(popups.vol.widget)), {
        [1] = function() controlcenter.toggle_tab("out", s) end,
        [2] = sink({ "wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle" }),
        [3] = run("pavucontrol"),
        [4] = sink({ "wpctl", "set-volume", "-l", "1.0", "@DEFAULT_AUDIO_SINK@", "5%+" }),
        [5] = sink({ "wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "5%-" }),
    })

    local clock_24h = true
    local clock = wibox.widget.textclock("%a %d/%m/%y %T", 1)
    local function copy_clip(val, label)
        awful.spawn.easy_async({ "sh", "-c", "printf '%s' \"$1\" | xclip -selection clipboard", "sh", val }, function()
            awful.spawn({ "notify-send", "Clock", "Copied " .. label .. ": " .. val })
        end)
    end
    local clock_block = bind(block(pad(clock)), {
        [1] = function() popups.calendar.popup.toggle(s) end,
        [2] = function() copy_clip(os.date("%Y-%m-%d %H:%M:%S"), "timestamp") end,
        [3] = function()
            mainmenu:show_custom({
                { "󰅍  Copy ISO date/time", function() copy_clip(os.date("%Y-%m-%d %H:%M:%S"), "ISO timestamp") end },
                { "󰔚  Copy Unix epoch", function() copy_clip(tostring(os.time()), "Unix epoch") end },
                { clock_24h and "󰥔  Switch to 12-hour clock" or "󰥔  Switch to 24-hour clock", function()
                    clock_24h = not clock_24h
                    clock.format = clock_24h and "%a %d/%m/%y %T" or "%a %d/%m/%y %I:%M:%S %p"
                end },
            })
        end,
    })

    -- Power: rofi power menu (RMB: lock screen, MMB: reload awesome)
    local power_icon = wibox.widget({
        text = "󰐥", halign = "center", forced_width = dpi(26), widget = wibox.widget.textbox,
    })
    local power_block = bind(block(pad(power_icon, 4, 4),
        { shape = cap(false, true, true, false), right = GAP }), {
        [1] = run("rofi -theme ~/.config/awesome/rofi.rasi -show p -modi p:rofi-power-menu -no-show-icons"),
        [2] = awesome.restart,
        [3] = run("~/.config/awesome/lock.sh"),
    })

    local right = wibox.layout.fixed.horizontal()
    for _, b in ipairs({ media_block, cpu_block, gpu_block, mem_block }) do
        right:add(b)
    end
    if tray_btn then right:add(tray_btn) end
    right:add(notif_block)
    right:add(vol_block)
    right:add(clock_block)
    right:add(power_block)
    restripe()
    if tray_btn then tray_updaters[#tray_updaters]() end

    -- A tile turns sapphire while its popup is open on this screen
    local function highlight_with(outer, pop)
        local b = by_outer[outer]
        if not b then return end
        pop.popup:connect_signal("property::visible", function()
            local on = pop.popup.visible and pop.screen == s
            b.active = on
            if on then
                popups.util.fade(b.bg, PILL_ACTIVE, nil, ON_ACTIVE)
            else
                popups.util.fade(b.bg, b.color, nil, TEXT)
            end
        end)
    end
    highlight_with(media_block, media.popup)
    highlight_with(cpu_block, popups.cpu.popup)
    highlight_with(gpu_block, popups.gpu.popup)
    highlight_with(mem_block, popups.mem.popup)
    highlight_with(notif_block, notifs.popup)
    highlight_with(clock_block, popups.calendar.popup)
    if tray_btn then highlight_with(tray_btn, tray_popup) end

    awesome.connect_signal("controlcenter::changed", function(open, _, scr)
        local vb = by_outer[vol_block]
        local on = open and scr == s
        if vb then
            vb.active = on
            popups.util.fade(vb.bg, on and PILL_ACTIVE or vb.color, nil, on and ON_ACTIVE or TEXT)
        end
    end)

    s.wibar = awful.wibar({
        position = "top", screen = s, height = BAR_TOTAL,
        bg = GAP > 0 and "#00000000" or BAR_BG,
    })
    s.wibar:setup({
        layout = wibox.layout.align.horizontal,
        { layout = wibox.layout.fixed.horizontal, launcher, taglist_seg },
        tasklist_seg,
        right,
    })

    -- Mod+scroll over the bar: switch workspace; Mod+Ctrl+scroll: send window
    local kb = require("keybinds")
    s.wibar:buttons(gears.table.join(
        awful.button({ "Mod4" }, 4, function() if mainmenu.is_open() then mainmenu:hide(); return end; kb.go(-1)() end),
        awful.button({ "Mod4" }, 5, function() if mainmenu.is_open() then mainmenu:hide(); return end; kb.go(1)() end),
        awful.button({ "Mod4", "Control" }, 4, function() if mainmenu.is_open() then mainmenu:hide(); return end; kb.send(-1)() end),
        awful.button({ "Mod4", "Control" }, 5, function() if mainmenu.is_open() then mainmenu:hide(); return end; kb.send(1)() end)
    ))

    require("corners")(s, BAR_TOTAL)
end
