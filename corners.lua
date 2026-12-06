-- Fake screen corners: small corner pieces that make the desktop area look like a
-- rounded rectangle (top pieces sit under the flush bar). Click-through, hidden
-- while a fullscreen window is shown.
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local cairo = require("lgi").cairo

local SIZE = (beautiful.window_radius or 10) + 2
-- the pieces under the bar share the popup opacity; the four screen-corner pieces stay pure black
local TOP_COLOR = (beautiful.bg_normal or "#1e1e2e") .. string.format("%02x", math.floor(255 * (beautiful.popup_opacity or 0.5) + 0.5))
local BLACK = "#000000"

local function piece(s, x, y, color, fx, fy)
    local w = wibox({
        screen = s, x = x, y = y, width = SIZE, height = SIZE, bg = "#00000000",
        ontop = true, visible = true, type = "dock", input_passthrough = true,
    })
    local d = wibox.widget.base.make_widget()
    function d:fit() return SIZE, SIZE end
    function d:draw(_, cr, ww, hh)
        cr:set_source(gears.color(color))
        cr:rectangle(0, 0, ww, hh)
        cr:new_sub_path()
        cr:arc(fx * ww, fy * hh, ww, 0, 2 * math.pi)
        cr:set_fill_rule(cairo.FillRule.EVEN_ODD)
        cr:fill()
    end
    w.widget = d
    return w
end

local function on_visible_tag(c)
    if c.minimized or c.hidden then return false end
    for _, t in ipairs(c:tags()) do
        if t.selected then return true end
    end
    return false
end

local function refresh(s)
    if not (s and s.valid) then return end
    local hide = false
    for _, c in ipairs(s.clients) do
        if c.fullscreen and on_visible_tag(c) then hide = true; break end
    end
    for _, w in ipairs(s._corners or {}) do w.visible = not hide end
end

local function refresh_all() for s in screen do refresh(s) end end
client.connect_signal("property::fullscreen", function(c) refresh(c.screen) end)
client.connect_signal("property::minimized", function(c) refresh(c.screen) end)
client.connect_signal("unmanage", function() gears.timer.delayed_call(refresh_all) end)
tag.connect_signal("property::selected", function(t) refresh(t.screen) end)

-- re-check shortly after (re)start, in case a window was already fullscreen or a screen changed
gears.timer.start_new(1, function()
    for s in screen do refresh(s) end
    return false
end)

return function(s, top_offset)
    local g = s.geometry
    local top = g.y + top_offset
    s._corners = {
        piece(s, g.x, top, TOP_COLOR, 1, 1),
        piece(s, g.x + g.width - SIZE, top, TOP_COLOR, 0, 1),
        piece(s, g.x, g.y, BLACK, 1, 1),
        piece(s, g.x + g.width - SIZE, g.y, BLACK, 0, 1),
        piece(s, g.x, g.y + g.height - SIZE, BLACK, 1, 0),
        piece(s, g.x + g.width - SIZE, g.y + g.height - SIZE, BLACK, 0, 0),
    }
end
