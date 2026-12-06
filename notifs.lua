-- Notifications handled by awesome itself (naughty), replacing dunst.
-- Toasts use naughty's native boxes. History and actions need awesome 4.4+/git
-- (naughty.layout present); on 4.3 the history works but without action buttons.
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local naughty = require("naughty")
local dpi = require("beautiful.xresources").apply_dpi
local P = require("popups").util
local C, esc = P.C, P.esc

local MAX = 50
local new_api = naughty.layout ~= nil

local M = { history = {}, dnd = false, new_api = new_api }

local function changed() awesome.emit_signal("notifs::changed") end

local function push(rec)
    table.insert(M.history, 1, rec)
    while #M.history > MAX do table.remove(M.history) end
    changed()
end

-- Daemon ------------------------------------------------------------------
if new_api then
    local ruled = require("ruled")
    if naughty.config.defaults then naughty.config.defaults.border_width = 0 end
    naughty.config.padding = dpi(16) -- distance from the workarea (bar) and screen edge
    naughty.config.spacing = dpi(12) -- between toasts

    ruled.notification.connect_signal("request::rules", function()
        ruled.notification.append_rule({
            rule = {},
            properties = { screen = awful.screen.preferred, implicit_timeout = 6 },
        })
        ruled.notification.append_rule({
            rule = { urgency = "critical" },
            properties = { implicit_timeout = 0 },
        })
    end)

    local margin = dpi(10)
    local menubar_utils = require("menubar.utils")

    -- Apps that send no icon: look one up from the app name
    local function resolve_icon(n)
        if n.icon then return end
        local name = (n.app_name or ""):lower()
        if name == "" then return end
        local ok, path = pcall(menubar_utils.lookup_icon, name)
        if ok and path then n.icon = path end
    end

    -- Action buttons with hover feedback (naughty's own list shows them as links)
    local function action_buttons(n)
        local row = wibox.layout.flex.horizontal()
        row.spacing = dpi(6)
        for _, a in ipairs(n.actions or {}) do
            if (a.name or "") ~= "" and a.id ~= "default" then
                local btn, tb = P.button(a.name, function() a:invoke(n) end)
                tb.halign = "center"
                row:add(btn)
            end
        end
        return row
    end

    -- Same size for every toast (two sizes: with and without buttons); buttons sit at the bottom
    naughty.connect_signal("request::display", function(n)
        resolve_icon(n)
        local buttons = action_buttons(n)
        local has_actions = #buttons.children > 0
        naughty.layout.box({
            notification = n,
            type = "notification",
            shape = P.rounded(dpi(12)),
            border_width = 0,
            widget_template = {
                {
                    {
                        {
                            naughty.widget.icon,
                            {
                                naughty.widget.title,
                                { naughty.widget.message, strategy = "max", height = dpi(40),
                                  widget = wibox.container.constraint },
                                spacing = dpi(4),
                                layout = wibox.layout.fixed.vertical,
                            },
                            fill_space = true,
                            spacing = margin,
                            layout = wibox.layout.fixed.horizontal,
                        },
                        wibox.widget.base.empty_widget(),
                        has_actions and buttons or wibox.widget.base.empty_widget(),
                        layout = wibox.layout.align.vertical,
                    },
                    margins = margin,
                    widget = wibox.container.margin,
                },
                id = "background_role",
                shape = P.rounded(dpi(12)),
                forced_width = dpi(380),
                forced_height = has_actions and dpi(124) or dpi(88),
                widget = naughty.container.background,
            },
        })
    end)

    naughty.connect_signal("request::display_error", function(message, startup)
        naughty.notification({
            urgency = "critical",
            title = "Error" .. (startup and " during startup" or ""),
            message = message,
        })
    end)

    naughty.connect_signal("added", function(n)
        resolve_icon(n)
        local rec = {
            app = n.app_name or "", title = n.title or "", message = n.message or "",
            icon = n.icon, time = os.time(), n = n, dead = false,
        }
        n:connect_signal("destroyed", function()
            rec.dead = true
            changed()
        end)
        push(rec)
    end)
else
    naughty.config.notify_callback = function(args)
        push({
            app = args.appname or "", title = args.title or "", message = args.text or "",
            time = os.time(), dead = true,
        })
        return args
    end
end

-- Do not disturb ------------------------------------------------------------
function M.is_dnd()
    if new_api then return naughty.suspended and true or false end
    return M.dnd
end

function M.toggle_dnd()
    local was = M.is_dnd()
    if was and naughty.resume then naughty.resume()
    elseif not was and naughty.suspend then naughty.suspend() end
    M.dnd = not was
    changed()
end

function M.summary()
    local n = #M.history
    return string.format("%d notification%s%s", n, n == 1 and "" or "s", M.is_dnd() and " · do not disturb" or "")
end

-- Bar widget ----------------------------------------------------------------
M.widget = wibox.widget.textbox()
M.widget.halign = "center"
local function update_widget()
    M.widget.text = M.is_dnd() and "󰂛" or ("󰂚 " .. #M.history)
end

-- History popup ---------------------------------------------------------------
local function trunc(s, n)
    if utf8 and utf8.len(s) and utf8.len(s) > n then
        return s:sub(1, utf8.offset(s, n + 1) - 1) .. "…"
    end
    return s
end

local list = wibox.layout.fixed.vertical()
list.spacing = dpi(8)

-- Cards fade and shrink out when cleared or dismissed
local faders = setmetatable({}, { __mode = "k" })
local animating = false

local function fader(child)
    local w = wibox.widget.base.make_widget()
    w._p = 1
    function w:fit(ctx, aw, ah) return wibox.widget.base.fit_widget(self, ctx, child, aw, ah) end
    function w:layout(_, aw, ah) return { wibox.widget.base.place_widget_at(child, 0, 0, aw, ah) } end
    function w:get_children() return { child } end
    function w:set_children() end
    function w:before_draw_children(_, cr, aw, ah)
        if self._p >= 1 then return end
        cr:push_group()
        local sc = 0.88 + 0.12 * self._p
        cr:translate(aw / 2, ah / 2)
        cr:scale(sc, sc)
        cr:translate(-aw / 2, -ah / 2)
    end
    function w:after_draw_children(_, cr)
        if self._p >= 1 then return end
        cr:pop_group_to_source()
        cr:paint_with_alpha(self._p)
    end
    return w
end

local function fade_out(items, done)
    if animating then return end
    local live = {}
    for _, f in ipairs(items) do
        if f then live[#live + 1] = f end
    end
    if #live == 0 then done(); return end
    animating = true
    local steps, i = 12, 0
    gears.timer.start_new(0.016, function()
        i = i + 1
        local p = 1 - i / steps
        p = p * p
        for _, f in ipairs(live) do
            f._p = p
            f:emit_signal("widget::redraw_needed")
        end
        if i >= steps then
            animating = false
            done()
            return false
        end
        return true
    end)
end

local function clear_all()
    local all = {}
    for _, f in pairs(faders) do all[#all + 1] = f end
    fade_out(all, function()
        M.history = {}
        changed()
    end)
end

local dnd_btn, dnd_tb = P.button("", function() M.toggle_dnd() end)
local clear_btn = P.button("Clear", clear_all)

local head = wibox.layout.align.horizontal()
head:set_left(P.heading("Notifications"))
head:set_right(wibox.widget({ dnd_btn, clear_btn, spacing = dpi(6), layout = wibox.layout.fixed.horizontal }))

-- Smooth scrolling: every card lives in a clipped viewport that is moved pixel-wise
local VISIBLE = 4
local CARD_W, CARD_H, GAP = dpi(382), dpi(96), dpi(8)
local VIEW_H = VISIBLE * CARD_H + (VISIBLE - 1) * GAP
local scroll, scroll_target = 0, 0
list.forced_width = CARD_W

local function max_scroll()
    return math.max(0, #M.history * (CARD_H + GAP) - GAP - VIEW_H)
end

local viewport = wibox.widget.base.make_widget()
function viewport:fit() return CARD_W, VIEW_H end
function viewport:layout(_, w, h)
    local total = math.max(h, #M.history * (CARD_H + GAP) - GAP)
    return { wibox.widget.base.place_widget_at(list, 0, -math.floor(scroll + 0.5), w, total) }
end
function viewport:before_draw_children(_, cr, w, h)
    cr:rectangle(0, 0, w, h)
    cr:clip()
end
function viewport:get_children() return { list } end
function viewport:set_children() end

local scrollbar = wibox.widget.base.make_widget()
function scrollbar:fit() return dpi(4), 0 end
function scrollbar:draw(_, cr, w, h)
    local ms = max_scroll()
    if ms <= 0 then return end
    cr:set_source(gears.color(C.hover))
    cr:rectangle(0, 0, w, h)
    cr:fill()
    local total = #M.history * (CARD_H + GAP) - GAP
    local th = math.max(dpi(16), h * VIEW_H / total)
    cr:set_source(gears.color(C.accent_bg))
    cr:rectangle(0, (h - th) * (scroll / ms), w, th)
    cr:fill()
end

local function apply_scroll()
    viewport:emit_signal("widget::layout_changed")
    scrollbar:emit_signal("widget::redraw_needed")
end

local scroll_timer
local function scroll_by(px)
    scroll_target = math.max(0, math.min(max_scroll(), scroll_target + px))
    if scroll_timer then return end
    scroll_timer = gears.timer.start_new(0.016, function()
        local d = scroll_target - scroll
        if math.abs(d) < 0.6 then
            scroll = scroll_target
            apply_scroll()
            scroll_timer = nil
            return false
        end
        scroll = scroll + d * 0.28
        apply_scroll()
        return true
    end)
end

local body = wibox.widget({
    viewport, scrollbar, spacing = dpi(6), layout = wibox.layout.fixed.horizontal,
})

local content = wibox.layout.fixed.vertical()
content.spacing = dpi(8)
content.forced_width = dpi(392)
content:add(head)
content:add(body)

local function remove(rec)
    for i, r in ipairs(M.history) do
        if r == rec then table.remove(M.history, i); break end
    end
    changed()
end

local function row(rec)
    local meta = wibox.widget.textbox()
    meta.ellipsize = "end"
    meta.font = P.font
    meta.markup = string.format("<span foreground='%s'>%s · %s</span>", C.dim,
        esc(rec.app ~= "" and rec.app or "notification"), os.date("%H:%M", rec.time))

    local title = wibox.widget.textbox()
    title.ellipsize = "end"
    title.font = P.font
    title.markup = "<b>" .. esc(rec.title) .. "</b>"

    local msg = (rec.message or ""):gsub("<[^>]+>", ""):gsub("\n", " "):gsub("%s+", " ")
    local body = wibox.widget.textbox()
    body.ellipsize = "end"
    body.font = P.font
    body.markup = string.format("<span foreground='%s'>%s</span>", C.dim, esc(msg))

    local text = wibox.layout.fixed.vertical()
    text.spacing = dpi(2)
    text:add(meta)
    text:add(title)
    text:add(body)

    -- Actions are only invokable while the notification is still open
    local btns
    if rec.n and not rec.dead and rec.n.actions then
        btns = wibox.layout.fixed.horizontal()
        btns.spacing = dpi(6)
        for _, a in ipairs(rec.n.actions) do
            if (a.name or "") ~= "" and a.id ~= "default" then
                btns:add((P.button(a.name, function() a:invoke(rec.n) end,
                    { bg = C.hover2, hover = C.accent_bg, hover_fg = C.accent_fg })))
            end
        end
        if #btns.children == 0 then btns = nil end
    end

    local inner
    if btns then
        inner = wibox.layout.align.vertical()
        inner:set_top(text)
        inner:set_bottom(btns)
    else
        inner = wibox.widget({ text, halign = "left", valign = "center", widget = wibox.container.place })
    end

    local del = P.icon("󰅖", 22)
    local card_hot = false
    local xbox = wibox.widget({
        { del, margins = dpi(3), widget = wibox.container.margin },
        bg = C.row, shape = P.rounded(dpi(6)), widget = wibox.container.background,
    })
    xbox:connect_signal("mouse::enter", function() P.fade(xbox, C.hover2) end)
    xbox:connect_signal("mouse::leave", function() P.fade(xbox, card_hot and C.hover or C.row) end)
    P.bind(xbox, { [1] = function() fade_out({ faders[rec] }, function() remove(rec) end) end })

    local r = wibox.layout.align.horizontal()
    if rec.icon then
        r:set_left(wibox.widget({
            { image = rec.icon, resize = true, forced_width = dpi(28), forced_height = dpi(28),
              widget = wibox.widget.imagebox },
            right = dpi(8), widget = wibox.container.margin,
        }))
    end
    r:set_middle(inner)
    r:set_right(xbox)
    local card = wibox.widget({
        { r, margins = dpi(8), widget = wibox.container.margin },
        bg = C.row, shape = P.rounded(dpi(6)),
        forced_width = CARD_W, forced_height = CARD_H,
        widget = wibox.container.background,
    })
    card:connect_signal("mouse::enter", function()
        card_hot = true
        P.fade(card, C.hover)
        P.fade(xbox, C.hover)
    end)
    card:connect_signal("mouse::leave", function()
        card_hot = false
        P.fade(card, C.row)
        P.fade(xbox, C.row)
    end)
    local f = fader(card)
    faders[rec] = f
    P.bind(card, {
        [2] = function() fade_out({ faders[rec] }, function() remove(rec) end) end,
        [3] = function()
            local clip_txt = (rec.title ~= "" and (rec.title .. ": ") or "") .. msg
            awful.spawn({ "sh", "-c", "printf '%s' \"$1\" | xclip -selection clipboard", "sh", clip_txt })
        end,
    })
    return f
end

local popup
local function rebuild()
    list:reset()
    for k in pairs(faders) do faders[k] = nil end
    if #M.history == 0 then
        list:add(wibox.widget({
            P.dim("No notifications"), halign = "center", valign = "center",
            forced_width = CARD_W, forced_height = VIEW_H, widget = wibox.container.place,
        }))
    else
        for _, rec in ipairs(M.history) do list:add(row(rec)) end
    end
    scroll_target = math.min(scroll_target, max_scroll())
    scroll = math.min(scroll, max_scroll())
    apply_scroll()
    dnd_tb.text = M.is_dnd() and "󰂛 DND on" or "󰂚 DND off"
    P.set_active(dnd_btn, M.is_dnd())
    if popup.popup.visible then popup.reposition() end
end

popup = P.new_popup(content, function()
    scroll, scroll_target = 0, 0
    rebuild()
end)
M.popup = popup

P.bind(content, {
    [4] = function() scroll_by(-(CARD_H + GAP) * 0.7) end,
    [5] = function() scroll_by((CARD_H + GAP) * 0.7) end,
})

awesome.connect_signal("notifs::changed", function()
    update_widget()
    if popup.popup.visible then rebuild() end
end)

awesome.connect_signal("notifs::toggle", function()
    local s = awful.screen.focused()
    popup.toggle(s, s.geometry.x + s.geometry.width - dpi(120))
end)
awesome.connect_signal("notifs::dnd", function() M.toggle_dnd() end)
awesome.connect_signal("notifs::clear", clear_all)
M.clear_all = clear_all

update_widget()

return M
