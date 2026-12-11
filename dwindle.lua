-- Hyprland-style BSP dwindle layout:
--   * New tiled windows split the currently focused tiled window along its longer
--     axis (w >= h -> vertical split, else horizontal) in a persistent binary tree.
--   * Closing/floating a window collapses only its parent split and promotes its sibling.
--   * Swaps (drag-swap, Mod+Shift+Arrows, Mod+Ctrl+Return) swap leaves inside the tree.
--   * Supports per-split ratios, togglesplit (Mod+/), pseudo-tiling (Mod+Shift+d),
--     monocle (Mod+Shift+f), and 1:1 edge-drag / keyboard resizing.
local awful = require("awful")
local beautiful = require("beautiful")

local M = { name = "dwindle" }

local trees = setmetatable({}, { __mode = "k" })       -- tag/screen -> root BSP node
local prev_orders = setmetatable({}, { __mode = "k" }) -- tag/screen -> ordered client list
local focus_tick = setmetatable({}, { __mode = "k" })  -- client -> monotonic focus timestamp
local pseudo = setmetatable({}, { __mode = "k" })      -- client -> { width, height }
local monocle = setmetatable({}, { __mode = "k" })     -- client -> bool (Hyprland fullscreen 1)

local tick = 0
client.connect_signal("focus", function(c)
    tick = tick + 1
    focus_tick[c] = tick
end)

local function area(wa, single)
    if single then
        return { x = wa.x, y = wa.y, width = wa.width, height = wa.height }
    end
    local wg = beautiful.window_gap or 4
    local eg = beautiful.edge_gap or 5
    local inset = eg - wg / 2
    return { x = wa.x + inset, y = wa.y + inset, width = wa.width - 2 * inset, height = wa.height - 2 * inset }
end

local function sync_border(c, collapse)
    if not c or not c.valid or c.fullscreen then return end
    if c._base_bw == nil then
        c._base_bw = c.border_width or beautiful.border_width or 0
    end
    local target = collapse and 0 or c._base_bw
    if c.border_width ~= target then
        c.border_width = target
    end
end

local function resolve_screen(s)
    if type(s) == "number" then return screen[s] end
    if s and s.valid then return s end
    return awful.screen.focused()
end

local function tree_key(s)
    s = resolve_screen(s)
    return (s and s.selected_tag) or s
end

local function collect_leaves(node, out)
    if not node then return end
    if node.client then
        out[#out + 1] = node
    else
        collect_leaves(node.first, out)
        collect_leaves(node.second, out)
    end
end

local function find_leaf(node, c, parent)
    if not node then return nil, nil end
    if node.client then
        if node.client == c then return node, parent end
        return nil, nil
    end
    local l, p = find_leaf(node.first, c, node)
    if l then return l, p end
    return find_leaf(node.second, c, node)
end

-- Prune leaves not in `keep_set`, collapsing redundant single-child split nodes.
local function prune(node, keep_set)
    if not node then return nil end
    if node.client then
        return keep_set[node.client] and node or nil
    end
    local f = prune(node.first, keep_set)
    local sc = prune(node.second, keep_set)
    if not f then return sc end
    if not sc then return f end
    node.first, node.second = f, sc
    return node
end

local function node_axis(node, w, h)
    local ax = (w >= h) and "v" or "h"
    if node.flipped then ax = (ax == "v") and "h" or "v" end
    return ax
end

-- Compute leaf and split-node rectangles without padding.
local function layout_tree(node, x, y, w, h, geos, rects, parents, axes)
    if not node then return end
    if rects then rects[node] = { x = x, y = y, w = w, h = h } end
    if node.client then
        geos[node.client] = { x = x, y = y, w = w, h = h }
        return
    end
    if parents then
        parents[node.first] = node
        parents[node.second] = node
    end
    local ax = node_axis(node, w, h)
    if axes then axes[node] = ax end
    local r = node.ratio or 0.5
    if ax == "v" then
        local cw = math.floor(w * r)
        layout_tree(node.first, x, y, cw, h, geos, rects, parents, axes)
        layout_tree(node.second, x + cw, y, w - cw, h, geos, rects, parents, axes)
    else
        local ch = math.floor(h * r)
        layout_tree(node.first, x, y, w, ch, geos, rects, parents, axes)
        layout_tree(node.second, x, y + ch, w, h - ch, geos, rects, parents, axes)
    end
end

-- Split target leaf `target_c` (in-place on its parent slot or root) with `new_c`.
local function split_leaf(root, target_c, new_c)
    if not root then return { client = new_c } end
    local leaf, parent = find_leaf(root, target_c, nil)
    if not leaf then
        local leaves = {}
        collect_leaves(root, leaves)
        leaf = leaves[#leaves]
        if not leaf then return { client = new_c } end
        _, parent = find_leaf(root, leaf.client, nil)
    end
    local split_node = {
        flipped = false,
        ratio = 0.5,
        first = leaf,
        second = { client = new_c },
    }
    if not parent then
        return split_node
    elseif parent.first == leaf then
        parent.first = split_node
    else
        parent.second = split_node
    end
    return root
end

-- Keep BSP leaves synchronized with AwesomeWM's tiled client list & swaps.
local function sync_tree(key, cls, wa)
    if #cls == 0 then
        trees[key] = nil
        prev_orders[key] = {}
        return nil
    end

    local in_cls = {}
    for _, c in ipairs(cls) do in_cls[c] = true end

    local root = prune(trees[key], in_cls)

    -- Handle client reordering (from c:swap / swap.bydirection / Mod+LMB drag)
    local prev = prev_orders[key]
    if root and prev and #prev == #cls then
        local same_set = true
        for _, c in ipairs(prev) do
            if not in_cls[c] then same_set = false; break end
        end
        if same_set then
            local cur = {}
            for i, c in ipairs(prev) do cur[i] = c end
            for i = 1, #cls do
                if cur[i] ~= cls[i] then
                    for j = i + 1, #cls do
                        if cur[j] == cls[i] then
                            local a, b = cur[i], cur[j]
                            local la = find_leaf(root, a, nil)
                            local lb = find_leaf(root, b, nil)
                            if la and lb then
                                la.client, lb.client = lb.client, la.client
                            end
                            cur[i], cur[j] = cur[j], cur[i]
                            break
                        end
                    end
                end
            end
        end
    end

    -- Add newly appearing tiled clients:
    -- * Single new client -> split the most recently focused existing leaf.
    -- * Multi-client batch (startup/restart) -> chain along last added leaf.
    local in_tree = {}
    do
        local leaves = {}
        collect_leaves(root, leaves)
        for _, l in ipairs(leaves) do in_tree[l.client] = true end
    end

    local new_count = 0
    for _, c in ipairs(cls) do
        if not in_tree[c] then new_count = new_count + 1 end
    end

    local last_added
    for _, c in ipairs(cls) do
        if not in_tree[c] then
            local target
            if root then
                if new_count > 1 and last_added then
                    target = last_added
                else
                    local best_tick = -1
                    local leaves = {}
                    collect_leaves(root, leaves)
                    for _, l in ipairs(leaves) do
                        local t = focus_tick[l.client] or 0
                        if t > best_tick then
                            best_tick = t
                            target = l.client
                        end
                    end
                end
            end
            root = split_leaf(root, target, c)
            in_tree[c] = true
            last_added = c
        end
    end

    trees[key] = root
    local order = {}
    for i, c in ipairs(cls) do order[i] = c end
    prev_orders[key] = order
    return root
end

function M.arrange(p)
    local cls = p.clients
    local s = resolve_screen(p.screen)
    local key = tree_key(s)
    if #cls == 0 then
        trees[key] = nil
        prev_orders[key] = {}
        return
    end

    local single = (#cls == 1) and not pseudo[cls[1]]
    local wa = area(p.workarea, single)
    local root = sync_tree(key, cls, wa)
    local geos = {}
    layout_tree(root, wa.x, wa.y, wa.width, wa.height, geos)

    local half = single and 0 or math.floor((beautiful.window_gap or 4) / 2)

    local mono
    for _, c in ipairs(cls) do
        if monocle[c] then mono = c; break end
    end

    for _, c in ipairs(cls) do
        sync_border(c, single or (mono and c == mono))
        local bw = c.border_width or 0
        if mono and c == mono then
            p.geometries[c] = {
                x = wa.x + half, y = wa.y + half,
                width = math.max(1, wa.width - 2 * half - 2 * bw),
                height = math.max(1, wa.height - 2 * half - 2 * bw),
            }
        else
            local g = geos[c] or { x = wa.x, y = wa.y, w = wa.width, h = wa.height }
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

-- Find the nearest horizontal and vertical BSP divider nodes bordering client `c`
-- around pointer (px, py), matching Hyprland dwindle corner/edge resizing.
function M.begin(c, px, py)
    if not c or not c.valid then return nil end
    local s = resolve_screen(c.screen)
    local key = tree_key(s)
    local wa = area(s.workarea)
    local cls = s.tiled_clients or awful.client.tiled(s)
    local root = sync_tree(key, cls, wa)
    if not root then return nil end

    local geos, rects, parents, axes = {}, {}, {}, {}
    layout_tree(root, wa.x, wa.y, wa.width, wa.height, geos, rects, parents, axes)

    local leaf = find_leaf(root, c, nil)
    if not leaf then return nil end
    local g = geos[c]
    if not g then return nil end

    local left_n, right_n, top_n, bottom_n
    local cur = leaf
    while parents[cur] do
        local p = parents[cur]
        local is_first = (p.first == cur)
        if axes[p] == "v" then
            if is_first and not right_n then right_n = p
            elseif not is_first and not left_n then left_n = p end
        else
            if is_first and not bottom_n then bottom_n = p
            elseif not is_first and not top_n then top_n = p end
        end
        cur = p
    end

    local mx, my = g.x + g.w / 2, g.y + g.h / 2
    local hn = px and ((px < mx) and (left_n or right_n) or (right_n or left_n)) or (right_n or left_n)
    local vn = py and ((py < my) and (top_n or bottom_n) or (bottom_n or top_n)) or (bottom_n or top_n)
    if not hn and not vn then return nil end

    return {
        s = s,
        hn = hn,
        vn = vn,
        r0_h = hn and (hn.ratio or 0.5) or nil,
        w0_h = hn and rects[hn] and rects[hn].w or nil,
        r0_v = vn and (vn.ratio or 0.5) or nil,
        h0_v = vn and rects[vn] and rects[vn].h or nil,
    }
end

function M.drag_abs(st, total_dx, total_dy)
    if st.hn and st.w0_h and st.w0_h > 0 then
        st.hn.ratio = math.min(0.9, math.max(0.1, st.r0_h + total_dx / st.w0_h))
    end
    if st.vn and st.h0_v and st.h0_v > 0 then
        st.vn.ratio = math.min(0.9, math.max(0.1, st.r0_v + total_dy / st.h0_v))
    end
    awful.layout.arrange(st.s)
end

function M.drag(st, dx, dy)
    local key = tree_key(st.s)
    local root = trees[key]
    if not root then return end
    local wa = area(st.s.workarea)
    local geos, rects = {}, {}
    layout_tree(root, wa.x, wa.y, wa.width, wa.height, geos, rects)
    if st.hn and dx ~= 0 and rects[st.hn] and rects[st.hn].w > 0 then
        st.hn.ratio = math.min(0.9, math.max(0.1, (st.hn.ratio or 0.5) + dx / rects[st.hn].w))
    end
    if st.vn and dy ~= 0 and rects[st.vn] and rects[st.vn].h > 0 then
        st.vn.ratio = math.min(0.9, math.max(0.1, (st.vn.ratio or 0.5) + dy / rects[st.vn].h))
    end
    awful.layout.arrange(st.s)
end

function M.adjust(c, dx, dy)
    local st = M.begin(c)
    if not st then return false end
    M.drag(st, dx, dy)
    return true
end

-- Hyprland togglesplit: flip the parent split axis (vertical <-> horizontal) of focused window
function M.toggle_split(c)
    if not c or not c.valid or c.floating then return false end
    local s = resolve_screen(c.screen)
    local key = tree_key(s)
    local cls = s.tiled_clients or awful.client.tiled(s)
    local root = sync_tree(key, cls, area(s.workarea))
    if not root then return false end
    local _, parent = find_leaf(root, c, nil)
    if not parent then return false end
    parent.flipped = not parent.flipped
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
    if c.floating then
        if monocle[c] then monocle[c] = nil end
        sync_border(c, false)
    end
end)
client.connect_signal("property::fullscreen", function(c)
    if c.fullscreen and monocle[c] then monocle[c] = nil end
end)

-- Rebuild 50/50 BSP tree and clear per-client pseudo/monocle overrides
function M.reset(s)
    s = resolve_screen(s)
    if not s then return end
    local key = tree_key(s)
    trees[key] = nil
    prev_orders[key] = nil
    for _, c in ipairs(s.clients) do
        pseudo[c] = nil
        monocle[c] = nil
    end
    awful.layout.arrange(s)
end

return M
