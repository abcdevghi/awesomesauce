-- Hyprland-style mouse move & resize:
--   Mod+LMB: drag floating windows smoothly; drag tiled windows to swap without oscillation.
--   Mod+RMB: corner-based resize without cursor warping in both tiling (dwindle) and floating.
local awful = require("awful")
local dwindle = require("dwindle")
local master = require("master")

local MIN = 120
local M = {}

local function in_rect(x, y, g)
    return x >= g.x and x <= g.x + g.width and y >= g.y and y <= g.y + g.height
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

    local cursor = (top and "top_" or "bottom_") .. (left and "left_corner" or "right_corner")

    mousegrabber.run(function(m)
        if not m.buttons[3] or not c.valid then return false end
        local dx, dy = m.x - start.x, m.y - start.y
        if mod then
            mod.drag_abs(st, dx, dy)
        else
            local x, y, w, h = g0.x, g0.y, g0.width, g0.height
            if left then x, w = x + dx, w - dx else w = w + dx end
            if top then y, h = y + dy, h - dy else h = h + dy end
            if w < MIN then if left then x = x - (MIN - w) end; w = MIN end
            if h < MIN then if top then y = y - (MIN - h) end; h = MIN end
            c:geometry({ x = x, y = y, width = w, height = h })
            c._float_geom = { x = x, y = y, width = w, height = h }
        end
        return true
    end, cursor)
end

function M.start_move(c)
    if not c or not c.valid or c.fullscreen then return end
    if c.floating or awful.layout.get(c.screen) == awful.layout.suit.floating then
        awful.mouse.client.move(c)
        return
    end

    local blocked
    mousegrabber.run(function(m)
        if not m.buttons[1] or not c.valid then return false end
        if blocked and (not blocked.valid or not in_rect(m.x, m.y, blocked:geometry())) then
            blocked = nil
        end
        local list = c.screen.tiled_clients or awful.client.tiled(c.screen)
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
