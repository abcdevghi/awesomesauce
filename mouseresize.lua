-- Hyprland-style mouse move & resize:
--   Mod+LMB: drag floating windows smoothly; drag tiled windows to swap without oscillation.
--   Mod+RMB: corner-based resize without cursor warping in both tiling (dwindle/master) and floating.
local awful = require("awful")
local wibox = require("wibox")
local gears = require("gears")
local beautiful = require("beautiful")
local cairo = require("lgi").cairo
local dwindle = require("dwindle")
local master = require("master")

local MIN = 120
local M = {}

local preview_box, preview_canvas
local snap = {}
local settle_step = 0
local settle_timer = gears.timer({ timeout = 0.016 })

local function hide_preview()
    if settle_timer.started then settle_timer:stop() end
    settle_step = 0
    snap.img, snap.w, snap.h, snap.icon = nil, nil, nil, nil
    if preview_box then
        preview_box.visible = false
        preview_box.opacity = 1
    end
end

settle_timer:connect_signal("timeout", function()
    settle_step = settle_step + 1
    if settle_step <= 2 then
        return
    elseif settle_step == 3 then
        if preview_box then preview_box.opacity = 0.68 end
    elseif settle_step == 4 then
        if preview_box then preview_box.opacity = 0.34 end
    else
        hide_preview()
    end
end)

local function capture_snapshot(c, w, h)
    local ok_s, src = pcall(gears.surface, c.content)
    if not ok_s or not src then return nil, nil, nil end
    local sw, sh = w, h
    if gears.surface.get_size then
        local ok_sz, w2, h2 = pcall(gears.surface.get_size, src)
        if ok_sz and w2 and h2 and w2 > 0 and h2 > 0 then
            sw, sh = w2, h2
        end
    end
    if sw <= 0 or sh <= 0 then return nil, nil, nil end
    local img = cairo.ImageSurface(cairo.Format.ARGB32, sw, sh)
    local cr = cairo.Context(img)
    cr:set_source_surface(src, 0, 0)
    local ok_p = pcall(function() cr:paint() end)
    if not ok_p then return nil, nil, nil end
    return img, sw, sh
end

local function get_preview()
    if preview_box then return preview_box, preview_canvas end
    local radius = tonumber(beautiful.window_radius or beautiful.border_radius) or 10
    preview_canvas = wibox.widget.base.make_widget()
    function preview_canvas:fit(_, w, h) return w, h end
    function preview_canvas:draw(_, cr, w, h)
        if w <= 0 or h <= 0 then return end
        local rad = math.min(radius, w / 2, h / 2)
        cr:save()

        if snap.img and snap.w > 0 and snap.h > 0 then
            cr:save()
            gears.shape.rounded_rect(cr, w, h, rad)
            cr:clip()
            cr:scale(w / snap.w, h / snap.h)
            cr:set_source_surface(snap.img, 0, 0)
            local pat = cr:get_source()
            if pat and pat.set_filter then pat:set_filter(cairo.Filter.BILINEAR) end
            cr:paint()
            cr:restore()
        else
            local br, bg, bb = gears.color.parse_color(beautiful.bg_normal or "#1e1e2e")
            gears.shape.rounded_rect(cr, w, h, rad)
            cr:set_source_rgba(br or 0.12, bg or 0.12, bb or 0.18, 0.90)
            cr:fill()
            if snap.icon then
                local iw, ih = 32, 32
                if gears.surface.get_size then
                    local ok_sz, w2, h2 = pcall(gears.surface.get_size, snap.icon)
                    if ok_sz and w2 and h2 and w2 > 0 and h2 > 0 then
                        iw, ih = w2, h2
                    end
                end
                local sz = math.min(48, math.floor(math.min(w, h) * 0.45))
                cr:save()
                cr:translate(math.floor((w - sz) / 2), math.floor((h - sz) / 2))
                cr:scale(sz / iw, sz / ih)
                cr:set_source_surface(snap.icon, 0, 0)
                cr:paint()
                cr:restore()
            end
        end

        local col = beautiful.border_focus or beautiful.bg_focus or beautiful.popup_accent or "#74c7ec"
        local r, g, b = gears.color.parse_color(col)
        if w > 4 and h > 4 then
            cr:translate(1, 1)
            gears.shape.rounded_rect(cr, w - 2, h - 2, math.max(0, rad - 1))
            cr:set_source_rgba(r or 0.45, g or 0.78, b or 0.93, 1.0)
            cr:set_line_width(2)
            cr:stroke()
        end
        cr:restore()
    end

    preview_box = wibox({
        ontop = true,
        visible = false,
        input_passthrough = true,
        opacity = 1,
        bg = "#00000000",
        border_width = 0,
        type = "dnd",
        widget = preview_canvas,
    })
    return preview_box, preview_canvas
end

local function in_rect(x, y, g)
    return x >= g.x and x <= g.x + g.width and y >= g.y and y <= g.y + g.height
end

local function calc_geom(g0, dx, dy, left, top)
    local x, y, w, h = g0.x, g0.y, g0.width, g0.height
    if left then x, w = x + dx, w - dx else w = w + dx end
    if top then y, h = y + dy, h - dy else h = h + dy end
    if w < MIN then if left then x = x - (MIN - w) end; w = MIN end
    if h < MIN then if top then y = y - (MIN - h) end; h = MIN end
    return { x = x, y = y, width = w, height = h }
end

local function outer_geom(g, c)
    local bw = c.border_width or 0
    return {
        x = g.x - bw,
        y = g.y - bw,
        width = g.width + 2 * bw,
        height = g.height + 2 * bw,
    }
end

function M.start(c)
    if not c or not c.valid or c.fullscreen then return end
    local layout = awful.layout.get(c.screen)
    local mod = (not c.floating) and ((layout == dwindle and dwindle) or (layout == master and master) or nil)
    if (not c.floating) and (not mod) and (layout ~= awful.layout.suit.floating) then
        awful.mouse.client.resize(c)
        return
    end
    local start = mouse.coords()
    local g0 = c:geometry()
    local left = start.x < g0.x + g0.width / 2
    local top = start.y < g0.y + g0.height / 2
    local st = mod and mod.begin(c, start.x, start.y)
    if mod and not st then return end

    local use_h = (not mod) or (st.has_h ~= false)
    local use_v = (not mod) or (st.has_v ~= false)
    local cursor
    if use_h and use_v then
        cursor = (top and "top_" or "bottom_") .. (left and "left_corner" or "right_corner")
    elseif use_h then
        cursor = left and "left_side" or "right_side"
    elseif use_v then
        cursor = top and "top_side" or "bottom_side"
    else
        return
    end
    local last_dx, last_dy = 0, 0
    local last_geom = g0
    local pbox, pcanvas

    if mod then
        hide_preview()
        pbox, pcanvas = get_preview()
        snap.img, snap.w, snap.h = capture_snapshot(c, g0.width, g0.height)
        local ok_ic, ic = pcall(gears.surface, c.icon)
        snap.icon = (not snap.img and ok_ic) and ic or nil
        awesome._snapshot_client = c
        if mod.reserve then mod.reserve(c, true) end
        c.hidden = true
        pbox.opacity = 0.85
        pbox:geometry(outer_geom(g0, c))
        pcanvas:emit_signal("widget::redraw_needed")
        pbox.visible = true
    end

    mousegrabber.run(function(m)
        if not c.valid then
            if awesome._snapshot_client == c then awesome._snapshot_client = nil end
            if mod and mod.reserve then mod.reserve(c, false) end
            hide_preview()
            return false
        end

        if not m.buttons[3] then
            if mod then
                if mod.reserve then mod.reserve(c, false) end
                if last_geom then c:geometry(last_geom) end
                c.hidden = false
                if awesome._snapshot_client == c then awesome._snapshot_client = nil end
                if last_dx ~= 0 or last_dy ~= 0 then
                    mod.drag_abs(st, last_dx, last_dy)
                else
                    awful.layout.arrange(c.screen)
                end
                if c.valid then
                    client.focus = c
                    c:raise()
                end
                if pbox and pbox.visible then
                    pbox.opacity = 1
                    settle_step = 0
                    if not settle_timer.started then settle_timer:start() end
                else
                    hide_preview()
                end
            end
            return false
        end

        local dx, dy = m.x - start.x, m.y - start.y
        last_dx, last_dy = dx, dy

        if mod then
            local geom = mod.preview_abs and mod.preview_abs(st, dx, dy) or calc_geom(g0, dx, dy, left, top)
            if geom then
                last_geom = geom
                if pbox then
                    pbox:geometry(outer_geom(geom, c))
                    pcanvas:emit_signal("widget::redraw_needed")
                end
            end
        else
            local geom = calc_geom(g0, dx, dy, left, top)
            c:geometry(geom)
            c._float_geom = geom
        end
        return true
    end, cursor)
end

function M.start_move(c)
    if not c or not c.valid or c.fullscreen then return end
    if c.floating or awful.layout.get(c.screen) == awful.layout.suit.floating then
        local start = mouse.coords()
        local g0 = c:geometry()
        local orig_opacity = c.opacity
        c.opacity = math.min(orig_opacity or 1, 0.68)
        local prev_b4, prev_b5 = false, false
        mousegrabber.run(function(m)
            if not c.valid then return false end
            if not m.buttons[1] then
                c.opacity = orig_opacity or 1
                return false
            end
            local b4 = m.buttons[4] == true
            local b5 = m.buttons[5] == true
            local scroll = (b4 and not prev_b4) and -1 or ((b5 and not prev_b5) and 1 or 0)
            prev_b4, prev_b5 = b4, b5
            if scroll ~= 0 then
                local s = c.screen or awful.screen.focused()
                local cur_t = c.first_tag or (s and s.selected_tag)
                local next_t = cur_t and s and s.tags[cur_t.index + scroll]
                if next_t then
                    c:move_to_tag(next_t)
                    next_t:view_only()
                    client.focus = c
                    c:raise()
                end
            end
            local geom = {
                x = g0.x + (m.x - start.x),
                y = g0.y + (m.y - start.y),
                width = g0.width,
                height = g0.height,
            }
            c:geometry(geom)
            c._float_geom = geom
            return true
        end, "fleur")
        return
    end

    local blocked
    mousegrabber.run(function(m)
        if not m.buttons[1] or not c.valid then return false end
        if blocked and (not blocked.valid or not in_rect(m.x, m.y, blocked:geometry())) then
            blocked = nil
        end
        local list = awful.client.tiled(c.screen)
        for _, target in ipairs(list) do
            if target ~= c and target ~= blocked and target.valid and in_rect(m.x, m.y, target:geometry()) then
                c:swap(target)
                awful.layout.arrange(c.screen)
                blocked = target
                c:raise()
                break
            end
        end
        return true
    end, "fleur")
end

return M
