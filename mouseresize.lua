-- Super + right-drag resize: no cursor warping, works in tiling (dwindle) and floating.
local awful = require("awful")
local dwindle = require("dwindle")

local MIN = 120
local M = {}

function M.start(c)
    if not c or not c.valid or c.fullscreen then return end
    local last = mouse.coords()
    local start = { x = last.x, y = last.y }
    local tiled = (not c.floating) and awful.layout.get(c.screen) == dwindle
    local g0 = c:geometry()
    local left = start.x < g0.x + g0.width / 2
    local top = start.y < g0.y + g0.height / 2
    local st = tiled and dwindle.begin(c, start.x, start.y)

    mousegrabber.run(function(m)
        if not m.buttons[3] or not c.valid then return false end
        if tiled then
            local dx, dy = m.x - last.x, m.y - last.y
            last = { x = m.x, y = m.y }
            if st and (dx ~= 0 or dy ~= 0) then dwindle.drag(st, dx, dy) end
        else
            local dx, dy = m.x - start.x, m.y - start.y
            local x, y, w, h = g0.x, g0.y, g0.width, g0.height
            if left then x, w = x + dx, w - dx else w = w + dx end
            if top then y, h = y + dy, h - dy else h = h + dy end
            if w < MIN then if left then x = x - (MIN - w) end; w = MIN end
            if h < MIN then if top then y = y - (MIN - h) end; h = MIN end
            c:geometry({ x = x, y = y, width = w, height = h })
        end
        return true
    end, "bottom_right_corner")
end

return M
