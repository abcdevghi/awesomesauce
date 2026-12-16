-- Hyprland-style BSP dwindle layout:
--   * New tiled windows split the currently focused tiled window along its longer
--     axis (w >= h -> vertical split, else horizontal) in a persistent binary tree.
--   * M.next_axis ("v" or "h") forces the direction of the next split.
--   * Closing/floating a window collapses only its parent split and promotes its sibling.
--   * Swaps (drag-swap, Mod+Shift+Arrows, Mod+Ctrl+Return) swap leaves inside the tree.
--   * Supports per-split ratios, togglesplit (Mod+/), pseudo-tiling (Mod+Shift+d),
--     monocle (Mod+Shift+f), and 1:1 edge-drag / keyboard resizing.
local awful = require("awful")
local gears = require("gears")
local beautiful = require("beautiful")
local wibox = require("wibox")
local cairo = require("lgi").cairo

local M = { name = "dwindle" }

local trees = setmetatable({}, { __mode = "k" })        -- tag/screen -> root BSP node
local prev_orders = setmetatable({}, { __mode = "k" })  -- tag/screen -> ordered client list
local focus_tick = setmetatable({}, { __mode = "k" })   -- client -> monotonic focus timestamp
local pseudo = setmetatable({}, { __mode = "k" })       -- client -> { width, height }
local monocle = setmetatable({}, { __mode = "k" })      -- client -> bool (Hyprland fullscreen 1)
local dragging_tag = setmetatable({}, { __mode = "k" }) -- client -> tag/screen key while detached for drag
local reserved = setmetatable({}, { __mode = "k" })       -- client -> bool while temporarily hidden for preview
local reserved_order = setmetatable({}, { __mode = "k" }) -- tag/screen key -> ordered client list
local landing_geom = setmetatable({}, { __mode = "k" })   -- client -> outer geometry computed while hidden
local landing_inner = setmetatable({}, { __mode = "k" })  -- client -> inner geometry computed while hidden
local ghost_state = {}

local tick = 0
client.connect_signal("focus", function(c)
    if awesome._snapshot_client and c ~= awesome._snapshot_client then return end
    tick = tick + 1
    focus_tick[c] = tick
    if not c.floating and not c.fullscreen and c.screen then
        local cleared = false
        for _, m in ipairs(c.screen.clients) do
            if m ~= c and monocle[m] then
                monocle[m] = nil
                cleared = true
            end
        end
        if cleared then awful.layout.arrange(c.screen) end
    end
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

local function on_selected_tag(c, s)
    if not c or not c.valid or c.screen ~= s then return false end
    for _, t in ipairs(c:tags()) do
        if t.selected then return true end
    end
    return false
end

local function tiled_clients(s, base)
    local visible = base or awful.client.tiled(s)
    local key = tree_key(s)
    local vis_set = {}
    for _, cl in ipairs(visible) do vis_set[cl] = true end

    local has_res = false
    for cl, _ in pairs(reserved) do
        if not vis_set[cl] and cl.valid and not cl.floating and not cl.fullscreen and on_selected_tag(cl, s) then
            has_res = true
            break
        end
    end
    if not has_res then return visible end

    local out, seen = {}, {}
    local order = reserved_order[key] or prev_orders[key]
    if order then
        for _, cl in ipairs(order) do
            if (vis_set[cl] or reserved[cl]) and cl.valid and not cl.floating and not cl.fullscreen and on_selected_tag(cl, s) then
                out[#out + 1] = cl
                seen[cl] = true
            end
        end
    end
    for _, cl in ipairs(visible) do
        if not seen[cl] then
            out[#out + 1] = cl
            seen[cl] = true
        end
    end
    for cl, _ in pairs(reserved) do
        if not seen[cl] and cl.valid and not cl.floating and not cl.fullscreen and on_selected_tag(cl, s) then
            out[#out + 1] = cl
            seen[cl] = true
        end
    end
    return out
end

function M.reserve(c, on)
    if not c then return end
    local s = c.valid and resolve_screen(c.screen) or nil
    local key = s and tree_key(s) or nil
    if on then
        if key and not reserved_order[key] then
            local cur = prev_orders[key]
            if not cur and s then cur = awful.client.tiled(s) end
            if cur then
                local copy = {}
                for i, cl in ipairs(cur) do copy[i] = cl end
                reserved_order[key] = copy
            end
        end
        reserved[c] = true
    else
        reserved[c] = nil
        landing_geom[c] = nil
        landing_inner[c] = nil
        for rk, list in pairs(reserved_order) do
            local keep = false
            for _, cl in ipairs(list) do
                if reserved[cl] and cl.valid then keep = true; break end
            end
            if not keep then reserved_order[rk] = nil end
        end
    end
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
    node.axis = node.axis or ((w >= h) and "v" or "h") -- fixed once chosen
    local ax = node.axis
    if node.flipped then ax = (ax == "v") and "h" or "v" end
    return ax
end

-- Number of equal columns (ax "v") or rows (ax "h") inside a subtree
local function span(node, ax)
    if node.client or not node.axis then return 1 end
    local own = node.axis
    if node.flipped then own = (own == "v") and "h" or "v" end
    if own ~= ax then return 1 end
    return span(node.first, ax) + span(node.second, ax)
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
    local a, b = span(node.first, ax), span(node.second, ax)
    local r = node.ratio or a / (a + b) -- manual resize overrides
    node.eff = r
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
    if not root then
        M.next_axis = nil
        return { client = new_c }
    end
    local leaf, parent = find_leaf(root, target_c, nil)
    if not leaf then
        local leaves = {}
        collect_leaves(root, leaves)
        leaf = leaves[#leaves]
        if not leaf then return { client = new_c } end
        _, parent = find_leaf(root, leaf.client, nil)
    end
    local split_node = {
        axis = M.next_axis,
        flipped = false,
        first = leaf,
        second = { client = new_c },
    }
    M.next_axis = nil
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
    if new_count > 0 then
        for _, c in ipairs(cls) do monocle[c] = nil end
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
    local s = resolve_screen(p.screen)
    local cls = tiled_clients(s, p.clients)
    for _, c in ipairs(s.clients) do
        if c.fullscreen then return end -- leave the tree untouched
    end
    local key = tree_key(s)
    local has_drag = false
    for dc, dk in pairs(dragging_tag) do
        if dk == key and dc.valid then has_drag = true; break end
    end
    if #cls == 0 and not has_drag then
        trees[key] = nil
        prev_orders[key] = {}
        return
    end

    local root
    local single
    local wa
    if has_drag and trees[key] then
        root = trees[key]
        local leaves = {}
        collect_leaves(root, leaves)
        single = (#leaves <= 1) and (#cls == 1 and not pseudo[cls[1]])
        wa = area(p.workarea, single)
    else
        single = (#cls == 1) and not pseudo[cls[1]]
        wa = area(p.workarea, single)
        root = sync_tree(key, cls, wa)
    end
    local geos = {}
    -- First pass fixes new split directions, second sizes them evenly
    layout_tree(root, wa.x, wa.y, wa.width, wa.height, geos)
    layout_tree(root, wa.x, wa.y, wa.width, wa.height, geos)

    local half = single and 0 or math.floor((beautiful.window_gap or 4) / 2)

    local mono
    for _, c in ipairs(cls) do
        if monocle[c] then mono = c; break end
    end

    for _, c in ipairs(cls) do
        sync_border(c, single or (mono and c == mono))
        local bw = c.border_width or 0
        local target_g
        if mono and c == mono then
            target_g = {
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
                target_g = {
                    x = g.x + half + math.floor((max_w - pw) / 2),
                    y = g.y + half + math.floor((max_h - ph) / 2),
                    width = pw,
                    height = ph,
                }
            else
                target_g = {
                    x = g.x + half, y = g.y + half,
                    width = max_w, height = max_h,
                }
            end
        end
        if reserved[c] then
            local lg = {
                x = target_g.x - bw,
                y = target_g.y - bw,
                width = target_g.width + 2 * bw,
                height = target_g.height + 2 * bw,
            }
            landing_geom[c] = lg
            landing_inner[c] = target_g
            if ghost_state.mode == "land" and ghost_state.client == c then
                ghost_state.goal = lg
            end
        end
        p.geometries[c] = target_g
    end
end

local function layout_wa(s, single)
    local p = awful.layout.parameters(nil, s)
    return area((p and p.workarea) or s.workarea, single)
end

-- Find the nearest horizontal and vertical BSP divider nodes bordering client `c`
-- around pointer (px, py), matching Hyprland dwindle corner/edge resizing.
function M.begin(c, px, py)
    if not c or not c.valid then return nil end
    local s = resolve_screen(c.screen)
    local key = tree_key(s)
    local cls = tiled_clients(s)
    local wa = layout_wa(s, (#cls == 1) and not pseudo[c])
    local root = sync_tree(key, cls, wa)
    if not root then return nil end

    local ps = pseudo[c]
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
    local want_left = px and (px < mx) or false
    local want_top = py and (py < my) or false
    local hn = px and (want_left and left_n or right_n) or (right_n or left_n)
    local vn = py and (want_top and top_n or bottom_n) or (bottom_n or top_n)
    if not hn and not vn and not ps then return nil end

    return {
        s = s,
        client = c,
        hn = hn,
        vn = vn,
        has_h = (hn ~= nil) or (ps ~= nil),
        has_v = (vn ~= nil) or (ps ~= nil),
        h_sign = (hn and hn == left_n) and -1 or 1,
        v_sign = (vn and vn == top_n) and -1 or 1,
        left = want_left,
        top = want_top,
        pseudo0 = ps and { width = ps.width, height = ps.height } or nil,
        r0_h = hn and (hn.ratio or hn.eff) or nil,
        w0_h = hn and rects[hn] and rects[hn].w or nil,
        r0_v = vn and (vn.ratio or vn.eff) or nil,
        h0_v = vn and rects[vn] and rects[vn].h or nil,
    }
end

function M.drag_abs(st, total_dx, total_dy)
    if st.pseudo0 and pseudo[st.client] then
        local dw = (st.left and -total_dx or total_dx) * 2
        local dh = (st.top and -total_dy or total_dy) * 2
        pseudo[st.client].width = math.max(120, st.pseudo0.width + dw)
        pseudo[st.client].height = math.max(120, st.pseudo0.height + dh)
        awful.layout.arrange(st.s)
        return
    end
    if st.hn and st.w0_h and st.w0_h > 0 then
        st.hn.ratio = math.min(0.9, math.max(0.1, st.r0_h + total_dx / st.w0_h))
    end
    if st.vn and st.h0_v and st.h0_v > 0 then
        st.vn.ratio = math.min(0.9, math.max(0.1, st.r0_v + total_dy / st.h0_v))
    end
    awful.layout.arrange(st.s)
end

function M.preview_abs(st, total_dx, total_dy)
    local c = st and st.client
    if not c or not c.valid then return nil end
    local key = tree_key(st.s)
    local root = trees[key]
    if not root then return nil end

    local cls = tiled_clients(st.s)
    local single = (#cls == 1) and not pseudo[c]
    local wa = layout_wa(st.s, single)

    local prev_hr = st.hn and st.hn.ratio
    local prev_vr = st.vn and st.vn.ratio

    if not st.pseudo0 then
        if st.hn and st.w0_h and st.w0_h > 0 then
            st.hn.ratio = math.min(0.9, math.max(0.1, st.r0_h + total_dx / st.w0_h))
        end
        if st.vn and st.h0_v and st.h0_v > 0 then
            st.vn.ratio = math.min(0.9, math.max(0.1, st.r0_v + total_dy / st.h0_v))
        end
    end

    local geos = {}
    layout_tree(root, wa.x, wa.y, wa.width, wa.height, geos)

    if not st.pseudo0 then
        if st.hn then st.hn.ratio = prev_hr end
        if st.vn then st.vn.ratio = prev_vr end
    end

    local g = geos[c]
    if not g then return nil end

    local half = single and 0 or math.floor((beautiful.window_gap or 4) / 2)
    local bw = c.border_width or 0
    local max_w = math.max(1, g.w - 2 * half - 2 * bw)
    local max_h = math.max(1, g.h - 2 * half - 2 * bw)

    local ps = pseudo[c]
    if ps and st.pseudo0 then
        local dw = (st.left and -total_dx or total_dx) * 2
        local dh = (st.top and -total_dy or total_dy) * 2
        local pw = math.max(120, math.min(st.pseudo0.width + dw, max_w))
        local ph = math.max(120, math.min(st.pseudo0.height + dh, max_h))
        return {
            x = g.x + half + math.floor((max_w - pw) / 2),
            y = g.y + half + math.floor((max_h - ph) / 2),
            width = pw,
            height = ph,
        }
    end

    return {
        x = g.x + half,
        y = g.y + half,
        width = max_w,
        height = max_h,
    }
end

function M.drag(st, dx, dy)
    local key = tree_key(st.s)
    local root = trees[key]
    if not root then return end
    local wa = layout_wa(st.s)
    local geos, rects = {}, {}
    layout_tree(root, wa.x, wa.y, wa.width, wa.height, geos, rects)
    if st.hn and dx ~= 0 and rects[st.hn] and rects[st.hn].w > 0 then
        st.hn.ratio = math.min(0.9, math.max(0.1, (st.hn.ratio or st.hn.eff) + dx / rects[st.hn].w))
    end
    if st.vn and dy ~= 0 and rects[st.vn] and rects[st.vn].h > 0 then
        st.vn.ratio = math.min(0.9, math.max(0.1, (st.vn.ratio or st.vn.eff) + dy / rects[st.vn].h))
    end
    awful.layout.arrange(st.s)
end

function M.adjust(c, dx, dy)
    if pseudo[c] then
        pseudo[c].width = math.max(120, (pseudo[c].width or 120) + dx)
        pseudo[c].height = math.max(120, (pseudo[c].height or 120) + dy)
        awful.layout.arrange(c.screen)
        return true
    end
    local st = M.begin(c)
    if not st then return false end
    M.drag(st, dx * st.h_sign, dy * st.v_sign)
    return true
end

-- Hyprland togglesplit: flip the parent split axis (vertical <-> horizontal) of focused window
function M.toggle_split(c)
    if not c or not c.valid or c.floating then return false end
    local s = resolve_screen(c.screen)
    local key = tree_key(s)
    local cls = tiled_clients(s)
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

-- Rebuild the BSP tree and clear per-client pseudo/monocle overrides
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

-- Replace `old_c` with `new_c` in its existing BSP slot (used by window swallowing).
function M.replace(old_c, new_c)
    if not old_c or not new_c then return false end
    local key = (old_c.first_tag and trees[old_c.first_tag]) and old_c.first_tag or tree_key(old_c.screen)
    local root = trees[key]
    if not root then return false end
    local leaf = find_leaf(root, old_c, nil)
    if not leaf then return false end
    leaf.client = new_c
    if prev_orders[key] then
        for i, c in ipairs(prev_orders[key]) do
            if c == old_c then
                prev_orders[key][i] = new_c
                break
            end
        end
    end
    if pseudo[old_c] then
        pseudo[new_c] = pseudo[old_c]
        pseudo[old_c] = nil
    end
    if monocle[old_c] then
        monocle[new_c] = true
        monocle[old_c] = nil
    end
    return true
end

local function screen_at(x, y, fallback)
    for s in screen do
        local g = s.geometry
        if x >= g.x and x < g.x + g.width and y >= g.y and y < g.y + g.height then
            return s
        end
    end
    return fallback
end

-- i3-style drag and drop: place `c` on one side of `target` (supports cross-monitor)
function M.drop(c, target, side)
    if not c or not c.valid or not target or not target.valid then return end
    local s = target.screen
    local old_s = c.screen
    if old_s and old_s ~= s then
        local old_key = tree_key(old_s)
        if trees[old_key] then
            local old_leaves, old_keep = {}, {}
            collect_leaves(trees[old_key], old_leaves)
            for _, l in ipairs(old_leaves) do
                if l.client ~= c then old_keep[l.client] = true end
            end
            trees[old_key] = prune(trees[old_key], old_keep)
        end
        c:move_to_screen(s.index)
        if s.selected_tag then c:tags({ s.selected_tag }) end
    end

    local key = tree_key(s)
    local leaves, keep = {}, {}
    local cur_root = trees[key] or sync_tree(key, tiled_clients(s), layout_wa(s))
    collect_leaves(cur_root, leaves)
    for _, l in ipairs(leaves) do
        if l.client ~= c then keep[l.client] = true end
    end
    local root = prune(cur_root, keep)
    local leaf, parent = find_leaf(root, target, nil)
    if not leaf then return end

    local moved = { client = c }
    local before = (side == "left" or side == "top")
    local node = {
        axis = (side == "left" or side == "right") and "v" or "h",
        flipped = false,
        first = before and moved or leaf,
        second = before and leaf or moved,
    }
    if not parent then root = node
    elseif parent.first == leaf then parent.first = node
    else parent.second = node end

    trees[key] = root
    if old_s and old_s.valid and old_s ~= s then awful.layout.arrange(old_s) end
    awful.layout.arrange(s)
    if not c.hidden then
        client.focus = c
        c:raise()
    end
end

-- Swap two tiled clients by exchanging their BSP leaves (supports cross-monitor).
function M.swap(c, target)
    if not c or not c.valid or not target or not target.valid or c == target then
        return false
    end

    local s = target.screen
    local old_s = c.screen
    if old_s ~= s then
        local old_key = tree_key(old_s)
        local new_key = tree_key(s)
        local old_cls = tiled_clients(old_s)
        local new_cls = tiled_clients(s)
        local old_root = sync_tree(old_key, old_cls, area(old_s.workarea))
        local new_root = sync_tree(new_key, new_cls, area(s.workarea))
        local a = find_leaf(old_root, c, nil)
        local b = find_leaf(new_root, target, nil)
        if not a or not b then return false end
        a.client = target
        b.client = c
        c:move_to_screen(s.index)
        if s.selected_tag then c:tags({ s.selected_tag }) end
        target:move_to_screen(old_s.index)
        if old_s.selected_tag then target:tags({ old_s.selected_tag }) end
        awful.layout.arrange(old_s)
        awful.layout.arrange(s)
        if not c.hidden then
            client.focus = c
            c:raise()
        end
        return true
    end

    local key = tree_key(s)
    local cls = tiled_clients(s)
    local root = sync_tree(key, cls, area(s.workarea))
    if not root then return false end

    local a = find_leaf(root, c, nil)
    local b = find_leaf(root, target, nil)
    if not a or not b then return false end

    a.client, b.client = b.client, a.client
    awful.layout.arrange(s)
    if not c.hidden then
        client.focus = c
        c:raise()
    end
    return true
end

function M.neighbor(c, dir)
    if not c or not c.valid then return nil end
    local s = resolve_screen(c.screen)
    local cls = tiled_clients(s)
    local cg = c:geometry()
    local rects, clients = {}, {}
    for _, cl in ipairs(cls) do
        if cl ~= c and cl.valid then
            clients[#clients + 1] = cl
            rects[#clients] = cl:geometry()
        end
    end
    if #rects == 0 then return nil end
    local idx = gears.geometry.rectangle.get_in_direction(dir, rects, cg)
    return idx and clients[idx] or nil
end

function M.promote(c)
    if not c or not c.valid or c.floating then return false end
    local s = resolve_screen(c.screen)
    local key = tree_key(s)
    local cls = tiled_clients(s)
    local root = sync_tree(key, cls, area(s.workarea))
    if not root then return false end
    local leaves = {}
    collect_leaves(root, leaves)
    local first = leaves[1] and leaves[1].client
    if not first or first == c then return false end
    return M.swap(c, first)
end

-- Which tiled window and which drop zone is under the pointer.
-- The central 60% is the swap zone; the outer 20% strips keep edge-splitting.
local function drop_spot(c, x, y)
    local s = screen_at(x, y, c.screen)
    if not s then return nil end
    for _, t in ipairs(awful.client.tiled(s)) do
        local g = t:geometry()
        if t ~= c and x >= g.x and x < g.x + g.width and y >= g.y and y < g.y + g.height then
            local dx = (x - g.x) / g.width - 0.5
            local dy = (y - g.y) / g.height - 0.5

            if math.abs(dx) < 0.30 and math.abs(dy) < 0.30 then
                return t, "center", g, s
            end

            local side
            if math.abs(dx) > math.abs(dy) then
                side = dx < 0 and "left" or "right"
            else
                side = dy < 0 and "top" or "bottom"
            end
            return t, side, g, s
        end
    end
    return nil, nil, nil, s
end

local preview, preview_canvas, ghost, ghost_canvas, goal
local SPEED = 0.7 -- share of the remaining distance per frame (0-1, higher is faster)
local anim = require("gears").timer({ timeout = 1 / 60 })
anim:connect_signal("timeout", function()
    local now, step, done = preview:geometry(), {}, true
    for _, k in ipairs({ "x", "y", "width", "height" }) do
        local d = goal[k] - now[k]
        if math.abs(d) < 2 then
            step[k] = goal[k]
        else
            step[k] = math.floor(now[k] + d * SPEED + 0.5)
            done = false
        end
    end
    preview:geometry(step)
    if done then anim:stop() end
end)

local function ensure_preview()
    if preview then return preview end
    local radius = tonumber(beautiful.window_radius or beautiful.border_radius) or 10
    preview_canvas = wibox.widget.base.make_widget()
    function preview_canvas:fit(_, w, h) return w, h end
    function preview_canvas:draw(_, cr, w, h)
        if w <= 0 or h <= 0 then return end
        local col = beautiful.bg_focus or beautiful.border_focus or "#89b4fa"
        local r, g, b = gears.color.parse_color(col)
        r, g, b = r or 0.54, g or 0.71, b or 0.98
        local rad = math.min(radius, w / 2, h / 2)

        cr:save()
        gears.shape.rounded_rect(cr, w, h, rad)
        cr:set_source_rgba(r, g, b, 0.25)
        cr:fill()

        if w > 4 and h > 4 then
            cr:translate(1, 1)
            gears.shape.rounded_rect(cr, w - 2, h - 2, math.max(0, rad - 1))
            cr:set_source_rgba(r, g, b, 0.70)
            cr:set_line_width(2)
            cr:stroke()
        end
        cr:restore()
    end

    preview = wibox({
        ontop = true,
        type = "combo",
        visible = false,
        input_passthrough = true,
        bg = "#00000000",
        border_width = 0,
        widget = preview_canvas,
    })
    return preview
end

local function ensure_ghost()
    ensure_preview() -- created first so small translucent ghost always stacks above preview
    if ghost then return ghost end
    local radius = tonumber(beautiful.window_radius or beautiful.border_radius) or 10
    ghost_canvas = wibox.widget.base.make_widget()
    function ghost_canvas:fit(_, w, h) return w, h end
    function ghost_canvas:draw(_, cr, w, h)
        if w <= 0 or h <= 0 then return end
        local rad = math.min(radius, w / 2, h / 2)
        cr:save()

        if ghost_state.img and ghost_state.sw > 0 and ghost_state.sh > 0 then
            cr:save()
            gears.shape.rounded_rect(cr, w, h, rad)
            cr:clip()
            cr:scale(w / ghost_state.sw, h / ghost_state.sh)
            cr:set_source_surface(ghost_state.img, 0, 0)
            local pat = cr:get_source()
            if pat and pat.set_filter then pat:set_filter(cairo.Filter.BILINEAR) end
            cr:paint()
            cr:restore()
        else
            local br, bg, bb = gears.color.parse_color(beautiful.bg_normal or "#1e1e2e")
            gears.shape.rounded_rect(cr, w, h, rad)
            cr:set_source_rgba(br or 0.12, bg or 0.12, bb or 0.18, 0.90)
            cr:fill()
            if ghost_state.icon then
                local iw, ih = 32, 32
                if gears.surface.get_size then
                    local ok_sz, w2, h2 = pcall(gears.surface.get_size, ghost_state.icon)
                    if ok_sz and w2 and h2 and w2 > 0 and h2 > 0 then
                        iw, ih = w2, h2
                    end
                end
                local sz = math.min(48, math.floor(math.min(w, h) * 0.45))
                cr:save()
                cr:translate(math.floor((w - sz) / 2), math.floor((h - sz) / 2))
                cr:scale(sz / iw, sz / ih)
                cr:set_source_surface(ghost_state.icon, 0, 0)
                cr:paint()
                cr:restore()
            end
        end

        local col = beautiful.border_focus or beautiful.bg_focus or "#89b4fa"
        local r, g, b = gears.color.parse_color(col)
        if w > 4 and h > 4 then
            cr:translate(1, 1)
            gears.shape.rounded_rect(cr, w - 2, h - 2, math.max(0, rad - 1))
            cr:set_source_rgba(r or 0.54, g or 0.71, b or 0.98, 1.0)
            cr:set_line_width(2)
            cr:stroke()
        end
        cr:restore()
    end

    ghost = wibox({
        ontop = true,
        type = "dnd",
        opacity = 1,
        visible = false,
        input_passthrough = true,
        bg = "#00000000",
        border_width = 0,
        widget = ghost_canvas,
    })
    return ghost
end

local function make_ghost_surface(c, ow, oh)
    local ok_s, src = pcall(gears.surface, c.content)
    if not ok_s or not src then return nil, nil, nil end
    local sw, sh = ow, oh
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

local GHOST_LOW_OPACITY = 0.72
local ghost_anim = gears.timer({ timeout = 1 / 60 })
local ghost_settle = gears.timer({ timeout = 0.016 })
local settle_step = 0

local function hide_ghost_overlay()
    if ghost_settle.started then ghost_settle:stop() end
    settle_step = 0
    ghost_state.img = nil
    ghost_state.sw = nil
    ghost_state.sh = nil
    ghost_state.icon = nil
    ghost_state.op = nil
    if ghost then
        ghost.visible = false
        ghost.opacity = 1
    end
end

ghost_settle:connect_signal("timeout", function()
    settle_step = settle_step + 1
    -- Hold 2 frames (~32ms) at opacity 1 while X11 + picom paint the real window underneath,
    -- then cross-fade across 2 frames so blurred/translucent windows never pop sharply.
    if settle_step <= 2 then
        return
    elseif settle_step == 3 then
        if ghost then ghost.opacity = 0.68 end
    elseif settle_step == 4 then
        if ghost then ghost.opacity = 0.34 end
    else
        hide_ghost_overlay()
    end
end)

local function finish_landing()
    if ghost_anim.started then ghost_anim:stop() end
    local lc = ghost_state.client
    local goal_g = ghost_state.goal
    ghost_state.mode = nil
    ghost_state.client = nil
    ghost_state.goal = nil

    if lc then
        local inner = landing_inner[lc]
        M.reserve(lc, false)
        if lc.valid then
            if inner then lc:geometry(inner) end
            lc.hidden = false
            if awesome._snapshot_client == lc then awesome._snapshot_client = nil end
            client.focus = lc
            lc:raise()
            if lc.screen and lc.screen.valid then
                awful.layout.arrange(lc.screen)
            end
        elseif awesome._snapshot_client == lc then
            awesome._snapshot_client = nil
        end
    end

    if ghost and ghost.visible then
        ghost.opacity = 1
        if goal_g then ghost:geometry(goal_g) end
        settle_step = 0
        if not ghost_settle.started then ghost_settle:start() end
    else
        hide_ghost_overlay()
    end
end

ghost_anim:connect_signal("timeout", function()
    local cur = ghost_state.cur
    if not cur or not ghost then
        finish_landing()
        return
    end
    if ghost_state.mode == "shrink" then
        local dw = ghost_state.gw - cur.width
        local dh = ghost_state.gh - cur.height
        local dop = GHOST_LOW_OPACITY - (ghost_state.op or GHOST_LOW_OPACITY)
        local done = (math.abs(dw) < 2 and math.abs(dh) < 2 and math.abs(dop) < 0.02)
        cur.width = done and ghost_state.gw or math.floor(cur.width + dw * 0.35 + 0.5)
        cur.height = done and ghost_state.gh or math.floor(cur.height + dh * 0.35 + 0.5)
        cur.x = math.floor(ghost_state.mx - ghost_state.grab_rx * cur.width + 0.5)
        cur.y = math.floor(ghost_state.my - ghost_state.grab_ry * cur.height + 0.5)
        ghost_state.op = done and GHOST_LOW_OPACITY or (ghost_state.op + dop * 0.35)
        ghost.opacity = ghost_state.op
        ghost:geometry(cur)
        if done then
            ghost_anim:stop()
            ghost_state.mode = nil
        end
    elseif ghost_state.mode == "land" then
        local lc = ghost_state.client
        local goal_g = ghost_state.goal
        if not lc or not lc.valid or not goal_g then
            finish_landing()
            return
        end
        local done = true
        for _, k in ipairs({ "x", "y", "width", "height" }) do
            local d = goal_g[k] - cur[k]
            if math.abs(d) < 2 then
                cur[k] = goal_g[k]
            else
                cur[k] = math.floor(cur[k] + d * 0.42 + 0.5)
                done = false
            end
        end
        local dop = 1.0 - (ghost_state.op or GHOST_LOW_OPACITY)
        if math.abs(dop) < 0.02 then
            ghost_state.op = 1.0
        else
            ghost_state.op = (ghost_state.op or GHOST_LOW_OPACITY) + dop * 0.42
            done = false
        end
        ghost.opacity = ghost_state.op
        ghost:geometry(cur)
        if done then finish_landing() end
    else
        ghost_anim:stop()
    end
end)

function M.drag_move(c)
    if mousegrabber.isrunning() then return end
    if c.floating or c.fullscreen then
        if not c.fullscreen then awful.mouse.client.move(c) end
        return
    end
    if ghost_state.mode == "land" or ghost_state.client then
        finish_landing()
    end
    hide_ghost_overlay()
    ensure_ghost()

    local start_m = mouse.coords()
    local orig_geom = c:geometry()
    local bw = c.border_width or 0
    local start_outer = {
        x = orig_geom.x - bw,
        y = orig_geom.y - bw,
        width = math.max(1, orig_geom.width + 2 * bw),
        height = math.max(1, orig_geom.height + 2 * bw),
    }
    local ow = start_outer.width
    local oh = start_outer.height
    local grab_rx = math.max(0, math.min(1, (start_m.x - start_outer.x) / ow))
    local grab_ry = math.max(0, math.min(1, (start_m.y - start_outer.y) / oh))
    local sc = math.min(0.48, 460 / ow, 340 / oh)
    sc = math.max(sc, math.min(1, 180 / math.max(ow, oh)))
    local gw = math.max(80, math.floor(ow * sc + 0.5))
    local gh = math.max(60, math.floor(oh * sc + 0.5))

    ghost_state.img, ghost_state.sw, ghost_state.sh = make_ghost_surface(c, orig_geom.width, orig_geom.height)
    local ok_ic, ic = pcall(gears.surface, c.icon)
    ghost_state.icon = (not ghost_state.img and ok_ic) and ic or nil

    local orig_s = c.screen
    local orig_key = tree_key(orig_s)
    local orig_tag = c.first_tag or (orig_s and orig_s.selected_tag)

    -- Unmap real client while keeping its focus status & BSP slot/order reserved
    awesome._snapshot_client = c
    dragging_tag[c] = orig_key
    M.reserve(c, true)
    landing_geom[c] = start_outer
    landing_inner[c] = orig_geom
    c.hidden = true

    ghost_state.cur = {
        x = start_outer.x,
        y = start_outer.y,
        width = ow,
        height = oh,
    }
    ghost_state.gw = gw
    ghost_state.gh = gh
    ghost_state.op = 1.0
    ghost_state.grab_rx = grab_rx
    ghost_state.grab_ry = grab_ry
    ghost_state.mx = start_m.x
    ghost_state.my = start_m.y
    ghost_state.mode = "shrink"

    ghost.opacity = 1.0
    ghost:geometry(ghost_state.cur)
    ghost_canvas:emit_signal("widget::redraw_needed")
    ghost.visible = true
    if not ghost_anim.started then ghost_anim:start() end

    local target, side, drop_s
    local prev_b4, prev_b5 = false, false

    mousegrabber.run(function(m)
        if not c.valid then
            if awesome._snapshot_client == c then awesome._snapshot_client = nil end
            dragging_tag[c] = nil
            M.reserve(c, false)
            ghost_state.mode = nil
            ghost_state.client = nil
            if ghost_anim.started then ghost_anim:stop() end
            hide_ghost_overlay()
            if anim.started then anim:stop() end
            preview.visible = false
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
                if anim.started then anim:stop() end
                preview.visible = false
                c:move_to_tag(next_t)
                next_t:view_only()
            end
        end

        local g
        target, side, g, drop_s = drop_spot(c, m.x, m.y)
        if m.buttons[1] then
            ghost_state.mx = m.x
            ghost_state.my = m.y
            local cur = ghost_state.cur
            cur.x = math.floor(m.x - grab_rx * cur.width + 0.5)
            cur.y = math.floor(m.y - grab_ry * cur.height + 0.5)
            ghost:geometry(cur)

            if target or (drop_s and drop_s ~= c.screen) then
                local r
                if not target then
                    r = drop_s.workarea
                    side = "screen"
                elseif side == "center" then
                    -- Match the central 60% x 60% swap hitbox.
                    r = {
                        x = g.x + math.floor(g.width * 0.20),
                        y = g.y + math.floor(g.height * 0.20),
                        width = math.floor(g.width * 0.60),
                        height = math.floor(g.height * 0.60)
                    }
                else
                    r = { x = g.x, y = g.y, width = g.width, height = g.height }
                    if side == "left" or side == "right" then
                        r.width = math.floor(g.width / 2)
                    else
                        r.height = math.floor(g.height / 2)
                    end
                    if side == "right" then r.x = g.x + g.width - r.width end
                    if side == "bottom" then r.y = g.y + g.height - r.height end
                end
                goal = r

                -- Only set the initial grow-in geometry when the preview first appears;
                -- subsequent zone/target changes interpolate smoothly from current geometry.
                if not preview.visible then
                    if anim.started then anim:stop() end

                    local start
                    if side == "center" or side == "screen" then
                        local sw = math.max(1, math.floor(r.width * 0.20))
                        local sh = math.max(1, math.floor(r.height * 0.20))
                        start = {
                            x = r.x + math.floor((r.width - sw) / 2),
                            y = r.y + math.floor((r.height - sh) / 2),
                            width = sw,
                            height = sh
                        }
                    elseif side == "left" then
                        local t = math.min(6, r.width)
                        start = { x = r.x, y = r.y, width = t, height = r.height }
                    elseif side == "right" then
                        local t = math.min(6, r.width)
                        start = { x = r.x + r.width - t, y = r.y, width = t, height = r.height }
                    elseif side == "top" then
                        local t = math.min(6, r.height)
                        start = { x = r.x, y = r.y, width = r.width, height = t }
                    else -- bottom
                        local t = math.min(6, r.height)
                        start = { x = r.x, y = r.y + r.height - t, width = r.width, height = t }
                    end

                    preview:geometry(start)
                    preview.visible = true
                end

                if not anim.started then anim:start() end
            else
                if anim.started then anim:stop() end
                preview.visible = false
            end
            return true
        end

        if anim.started then anim:stop() end
        preview.visible = false
        dragging_tag[c] = nil
        local cur_tag = c.first_tag or (c.screen and c.screen.selected_tag)
        local same_origin = (c.screen == orig_s) and (cur_tag == orig_tag)

        if target and target.valid then
            if side == "center" then
                if same_origin then
                    M.swap(c, target)
                else
                    if target.screen ~= c.screen then
                        c:move_to_screen(target.screen.index)
                        if target.screen.selected_tag then c:tags({ target.screen.selected_tag }) end
                    end
                    M.swap(c, target)
                    if orig_s and orig_s.valid and orig_s ~= target.screen then awful.layout.arrange(orig_s) end
                end
            else
                M.drop(c, target, side)
            end
        elseif drop_s and drop_s ~= c.screen then
            c:move_to_screen(drop_s.index)
            if drop_s.selected_tag then c:tags({ drop_s.selected_tag }) end
            if orig_s and orig_s.valid then awful.layout.arrange(orig_s) end
            awful.layout.arrange(drop_s)
        else
            if orig_s and orig_s.valid and orig_s ~= c.screen then awful.layout.arrange(orig_s) end
            if c.screen and c.screen.valid then awful.layout.arrange(c.screen) end
        end

        local dest = landing_geom[c]
        if c.valid then
            local ds = resolve_screen(c.screen)
            local dkey = tree_key(ds)
            local dcls = tiled_clients(ds)
            local dsingle = (#dcls == 1) and not pseudo[c]
            local dwa = layout_wa(ds, dsingle)
            local droot = trees[dkey] or sync_tree(dkey, dcls, dwa)
            if droot then
                local dgeos = {}
                layout_tree(droot, dwa.x, dwa.y, dwa.width, dwa.height, dgeos)
                layout_tree(droot, dwa.x, dwa.y, dwa.width, dwa.height, dgeos)
                local dg = dgeos[c]
                if dg and not pseudo[c] then
                    local half = dsingle and 0 or math.floor((beautiful.window_gap or 4) / 2)
                    dest = {
                        x = dg.x + half,
                        y = dg.y + half,
                        width = math.max(1, dg.w - 2 * half),
                        height = math.max(1, dg.h - 2 * half),
                    }
                end
            end
        end
        dest = dest or start_outer
        ghost_state.client = c
        ghost_state.goal = {
            x = dest.x,
            y = dest.y,
            width = math.max(1, dest.width),
            height = math.max(1, dest.height),
        }
        ghost_state.mode = "land"
        if not ghost_anim.started then ghost_anim:start() end
        return false
    end, "fleur")
end

return M
