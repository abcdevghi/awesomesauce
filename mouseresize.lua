-- Hyprland-style mouse move & resize:
--   Mod+LMB: drag floating windows smoothly; drag tiled windows to swap without oscillation.
--   Mod+RMB: corner-based resize without cursor warping in both tiling (dwindle/master) and floating.
local awful = require("awful")
local wibox = require("wibox")
local gears = require("gears")
local beautiful = require("beautiful")
local dwindle = require("dwindle")
local master = require("master")

local MIN = 120
local PREVIEW_BW = 4
local M = {}

local preview_box, preview_bg

local function get_preview()
    if preview_box then return preview_box, preview_bg end
    local radius = tonumber(beautiful.window_radius or beautiful.border_radius) or 10
    preview_bg = wibox.widget({
        bg = "#00000000",
        shape = function(cr, w, h)
            gears.shape.rounded_rect(cr, w, h, radius)
        end,
        shape_border_width = PREVIEW_BW,
        shape_border_color = beautiful.border_focus or "#74c7ec",
        widget = wibox.container.background,
    })
    preview_box = wibox({
        ontop = true,
        visible = false,
        bg = "#00000000",
        border_width = 0,
        type = "utility",
        widget = preview_bg,
    })
    return preview_box, preview_bg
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
    local pbox, pbg

    if mod then
        pbox, pbg = get_preview()
        pbg.shape_border_color = beautiful.bg_focus or beautiful.popup_accent or beautiful.border_focus or "#74c7ec"
        pbox:geometry(outer_geom(g0, c))
        pbox.visible = true
    end

    mousegrabber.run(function(m)
        if not c.valid then
            if pbox then pbox.visible = false end
            return false
        end

        if not m.buttons[3] then
            if mod then
                if pbox then pbox.visible = false end
                if last_dx ~= 0 or last_dy ~= 0 then
                    mod.drag_abs(st, last_dx, last_dy)
                end
            end
            return false
        end

        local dx, dy = m.x - start.x, m.y - start.y
        last_dx, last_dy = dx, dy

        if mod then
            local geom = mod.preview_abs and mod.preview_abs(st, dx, dy) or calc_geom(g0, dx, dy, left, top)
            if geom and pbox then
                pbox:geometry(outer_geom(geom, c))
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
