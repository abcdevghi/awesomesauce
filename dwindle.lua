-- Dwindle layout with per-window split ratios, so tiled windows can be resized
-- (mouse drag or keys). Each window owns the split that separates it from the
-- remaining area: odd windows split vertically, even windows horizontally.
-- Gaps: theme.window_gap between windows, theme.edge_gap to the screen edges.
local awful = require("awful")
local beautiful = require("beautiful")

local ratio = setmetatable({}, { __mode = "k" }) -- client -> share of its own split
local M = { name = "dwindle" }
local EPS = 2

local function area(wa)
    local wg = beautiful.window_gap or 4
    local eg = beautiful.edge_gap or 5
    local inset = eg - wg / 2
    return { x = wa.x + inset, y = wa.y + inset, width = wa.width - 2 * inset, height = wa.height - 2 * inset }
end

local function compute(cls, wa)
    local geos, regions = {}, {}
    local x, y, w, h = wa.x, wa.y, wa.width, wa.height
    local n = #cls
    for i, c in ipairs(cls) do
        regions[c] = { x = x, y = y, w = w, h = h }
        if i == n then
            geos[c] = { x = x, y = y, w = w, h = h }
        else
            local r = ratio[c] or 0.5
            if i % 2 == 1 then
                local cw = math.floor(w * r)
                geos[c] = { x = x, y = y, w = cw, h = h }
                x, w = x + cw, w - cw
            else
                local ch = math.floor(h * r)
                geos[c] = { x = x, y = y, w = w, h = ch }
                y, h = y + ch, h - ch
            end
        end
    end
    return geos, regions
end

function M.arrange(p)
    local cls = p.clients
    if #cls == 0 then return end
    local geos = compute(cls, area(p.workarea))
    local half = math.floor((beautiful.window_gap or 4) / 2)
    for _, c in ipairs(cls) do
        local g, bw = geos[c], c.border_width or 0
        p.geometries[c] = {
            x = g.x + half, y = g.y + half,
            width = math.max(1, g.w - 2 * half - 2 * bw),
            height = math.max(1, g.h - 2 * half - 2 * bw),
        }
    end
end

-- Start a resize of window c. The dividers on the window's edges nearest to (px, py)
-- are picked (Hyprland style): the left or right divider for horizontal drags, the top
-- or bottom one for vertical drags. Without a pointer the right/bottom ones are preferred.
function M.begin(c, px, py)
    local s = c.screen
    local list = s.tiled_clients or awful.client.tiled(s)
    local found
    for _, v in ipairs(list) do
        if v == c then found = true; break end
    end
    if not found then return nil end

    local geos, regions = compute(list, area(s.workarea))
    local g = geos[c]
    local mx, my = g.x + g.w / 2, g.y + g.h / 2
    local left, right, top, bottom
    for k = 1, #list - 1 do
        local gk, rk = geos[list[k]], regions[list[k]]
        if k % 2 == 1 then
            local x = gk.x + gk.w
            if my >= rk.y and my <= rk.y + rk.h then
                if math.abs(x - g.x) <= EPS then left = k
                elseif math.abs(x - (g.x + g.w)) <= EPS then right = k end
            end
        else
            local y = gk.y + gk.h
            if mx >= rk.x and mx <= rk.x + rk.w then
                if math.abs(y - g.y) <= EPS then top = k
                elseif math.abs(y - (g.y + g.h)) <= EPS then bottom = k end
            end
        end
    end

    local hk, vk
    if px then hk = (px < mx) and (left or right) or (right or left) else hk = right or left end
    if py then vk = (py < my) and (top or bottom) or (bottom or top) else vk = bottom or top end
    if not hk and not vk then return nil end
    return { s = s, list = list, hk = hk, vk = vk }
end

-- Move the picked dividers by dx / dy pixels (they follow the pointer)
function M.drag(st, dx, dy)
    local _, regions = compute(st.list, area(st.s.workarea))
    local function bump(k, delta, size)
        local owner = st.list[k]
        if owner and size > 0 then
            ratio[owner] = math.min(0.9, math.max(0.1, (ratio[owner] or 0.5) + delta / size))
        end
    end
    if st.hk and dx ~= 0 then bump(st.hk, dx, regions[st.list[st.hk]].w) end
    if st.vk and dy ~= 0 then bump(st.vk, dy, regions[st.list[st.vk]].h) end
    awful.layout.arrange(st.s)
end

-- Keyboard nudge
function M.adjust(c, dx, dy)
    local st = M.begin(c)
    if not st then return false end
    M.drag(st, dx, dy)
    return true
end

-- Reset split ratios for all tiled windows on a screen back to 50/50
function M.reset(s)
    s = s or awful.screen.focused()
    if not s then return end
    for _, c in ipairs(s.tiled_clients or awful.client.tiled(s)) do
        ratio[c] = nil
    end
    awful.layout.arrange(s)
end

return M
