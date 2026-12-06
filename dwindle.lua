-- Hyprland-style dwindle layout with per-window split ratios, smart aspect-ratio
-- splitting, togglesplit, pseudo-tiling, and monocle (maximize keeping bar).
-- Gaps: theme.window_gap between windows, theme.edge_gap to the screen edges.
local awful = require("awful")
local beautiful = require("beautiful")

local ratio = setmetatable({}, { __mode = "k" })   -- client -> share of its own split
local flipped = setmetatable({}, { __mode = "k" }) -- client -> bool (togglesplit)
local pseudo = setmetatable({}, { __mode = "k" })  -- client -> { width, height }
local monocle = setmetatable({}, { __mode = "k" }) -- client -> bool (Hyprland fullscreen 1)
local M = { name = "dwindle" }
local EPS = 2

local function area(wa)
    local wg = beautiful.window_gap or 4
    local eg = beautiful.edge_gap or 5
    local inset = eg - wg / 2
    return { x = wa.x + inset, y = wa.y + inset, width = wa.width - 2 * inset, height = wa.height - 2 * inset }
end

local function pick_axis(c, w, h)
    local ax = (w >= h) and "v" or "h"
    if flipped[c] then ax = (ax == "v") and "h" or "v" end
    return ax
end

local function compute(cls, wa)
    local geos, regions, axes = {}, {}, {}
    local x, y, w, h = wa.x, wa.y, wa.width, wa.height
    local n = #cls
    for i, c in ipairs(cls) do
        regions[c] = { x = x, y = y, w = w, h = h }
        if i == n then
            geos[c] = { x = x, y = y, w = w, h = h }
        else
            local r = ratio[c] or 0.5
            local ax = pick_axis(c, w, h)
            axes[c] = ax
            if ax == "v" then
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
    return geos, regions, axes
end

function M.arrange(p)
    local cls = p.clients
    if #cls == 0 then return end
    local wa = area(p.workarea)
    local geos = compute(cls, wa)
    local half = math.floor((beautiful.window_gap or 4) / 2)

    local mono
    for _, c in ipairs(cls) do
        if monocle[c] then mono = c; break end
    end

    for _, c in ipairs(cls) do
        local bw = c.border_width or 0
        if mono and c == mono then
            p.geometries[c] = {
                x = wa.x + half, y = wa.y + half,
                width = math.max(1, wa.width - 2 * half - 2 * bw),
                height = math.max(1, wa.height - 2 * half - 2 * bw),
            }
        else
            local g = geos[c]
            local max_w = math.max(1, g.w - 2 * half - 2 * bw)
            local max_h = math.max(1, g.h - 2 * half - 2 * bw)
            local ps = pseudo[c]
            if ps then
                local pw = math.max(120, math.min(ps.width or max_w, max_w))
                local ph = math.max(120, math.min(ps.height or max_h, max_h))
                p.geometries[c] = {
                    x = g.x + half + math.floor((max_w - pw) / 2),
                    y = g.y + half + math.floor((max_h - ph) / 2),
                    width = pw,
                    height = ph,
                }
            else
                p.geometries[c] = {
                    x = g.x + half, y = g.y + half,
                    width = max_w, height = max_h,
                }
            end
        end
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

    local geos, regions, axes = compute(list, area(s.workarea))
    local g = geos[c]
    local mx, my = g.x + g.w / 2, g.y + g.h / 2
    local left, right, top, bottom
    for k = 1, #list - 1 do
        local gk, rk = geos[list[k]], regions[list[k]]
        if axes[list[k]] == "v" then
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
    return {
        s = s, list = list, hk = hk, vk = vk,
        r0_h = hk and (ratio[list[hk]] or 0.5) or nil,
        w0_h = hk and regions[list[hk]].w or nil,
        r0_v = vk and (ratio[list[vk]] or 0.5) or nil,
        h0_v = vk and regions[list[vk]].h or nil,
    }
end

-- Move the picked dividers by absolute offset from drag start (1:1 pointer tracking, no drift)
function M.drag_abs(st, total_dx, total_dy)
    if st.hk and st.w0_h and st.w0_h > 0 then
        ratio[st.list[st.hk]] = math.min(0.9, math.max(0.1, st.r0_h + total_dx / st.w0_h))
    end
    if st.vk and st.h0_v and st.h0_v > 0 then
        ratio[st.list[st.vk]] = math.min(0.9, math.max(0.1, st.r0_v + total_dy / st.h0_v))
    end
    awful.layout.arrange(st.s)
end

-- Move the picked dividers by incremental dx / dy pixels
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

-- Hyprland togglesplit: flip split direction (vertical <-> horizontal)
function M.toggle_split(c)
    if not c or not c.valid or c.floating then return false end
    local s = c.screen
    local list = s.tiled_clients or awful.client.tiled(s)
    local idx
    for i, v in ipairs(list) do
        if v == c then idx = i; break end
    end
    if not idx then return false end
    local owner = (idx < #list) and list[idx] or list[idx - 1]
    if not owner then return false end
    flipped[owner] = not flipped[owner]
    awful.layout.arrange(s)
    return true
end

-- Hyprland pseudo: keep client centered at its preferred size inside its tiled cell
function M.toggle_pseudo(c)
    if not c or not c.valid or c.floating then return false end
    if pseudo[c] then
        pseudo[c] = nil
    else
        local fg = c._float_geom
        if fg and fg.width and fg.height then
            pseudo[c] = { width = fg.width, height = fg.height }
        else
            local g = c:geometry()
            pseudo[c] = {
                width = math.max(120, math.floor(g.width * 0.78)),
                height = math.max(120, math.floor(g.height * 0.78)),
            }
        end
    end
    awful.layout.arrange(c.screen)
    return true
end

-- Hyprland fullscreen 1 (maximize/monocle): fill workarea while keeping the bar visible
function M.toggle_monocle(c)
    if not c or not c.valid then return false end
    local s = c.screen
    local was = monocle[c]
    for _, cl in ipairs(s.clients) do monocle[cl] = nil end
    if not was then
        c.floating = false
        c.fullscreen = false
        monocle[c] = true
        c:raise()
        client.focus = c
    end
    awful.layout.arrange(s)
    return true
end

client.connect_signal("property::floating", function(c)
    if c.floating and monocle[c] then monocle[c] = nil end
end)
client.connect_signal("property::fullscreen", function(c)
    if c.fullscreen and monocle[c] then monocle[c] = nil end
end)

client.connect_signal("property::floating", function(c)
    if c.floating and monocle[c] then monocle[c] = nil end
end)
client.connect_signal("property::fullscreen", function(c)
    if c.fullscreen and monocle[c] then monocle[c] = nil end
end)

-- Reset split ratios, flips, pseudo, and monocle on a screen back to 50/50
function M.reset(s)
    s = s or awful.screen.focused()
    if not s then return end
    for _, c in ipairs(s.clients) do
        ratio[c] = nil
        flipped[c] = nil
        pseudo[c] = nil
        monocle[c] = nil
    end
    awful.layout.arrange(s)
end

return M
