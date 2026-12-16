-- Master-stack layout (2 masters on the left by default):
--   * 1 window:  full workarea
--   * 2 windows: side-by-side 50/50 split (unless nmaster was explicitly changed from 2)
--   * 3+ windows: `nmaster` (default 2) stacked on the left, remaining stacked on the right
--   * Supports 1:1 corner/edge drag & keyboard resizing, column toggles, monocle & pseudo.
local awful = require("awful")
local beautiful = require("beautiful")

local M = { name = "master" }

local states = setmetatable({}, { __mode = "k" })  -- tag/screen -> { mwfact, nmaster, ncol, wfact }
local pseudo = setmetatable({}, { __mode = "k" })         -- client -> { width, height }
local monocle = setmetatable({}, { __mode = "k" })        -- client -> bool
local reserved = setmetatable({}, { __mode = "k" })       -- client -> bool while hidden for resize preview
local reserved_order = setmetatable({}, { __mode = "k" }) -- state_key -> ordered client list

local function clamp(v, lo, hi)
    return math.min(hi, math.max(lo, v))
end

local function resolve_screen(s)
    if type(s) == "number" then return screen[s] end
    if s and s.valid then return s end
    return awful.screen.focused()
end

local function state_key(s)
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

local function tiled_with_reserved(s, base)
    local key = state_key(s)
    local saved = reserved_order[key]
    if not saved then return base end
    local any = false
    for _, cl in ipairs(saved) do
        if reserved[cl] and cl.valid then any = true; break end
    end
    if not any then
        reserved_order[key] = nil
        return base
    end
    local out, seen = {}, {}
    for _, cl in ipairs(saved) do
        if cl.valid and not cl.floating and not cl.fullscreen and on_selected_tag(cl, s)
            and ((not cl.hidden) or reserved[cl]) then
            out[#out + 1] = cl
            seen[cl] = true
        end
    end
    for _, cl in ipairs(base) do
        if not seen[cl] then
            out[#out + 1] = cl
            seen[cl] = true
        end
    end
    return out
end

function M.reserve(c, on)
    if not c or not c.valid then return end
    local s = resolve_screen(c.screen)
    local key = state_key(s)
    if on then
        reserved[c] = true
        if key and not reserved_order[key] then
            reserved_order[key] = s.tiled_clients or awful.client.tiled(s)
        end
    else
        reserved[c] = nil
        if key and reserved_order[key] then
            local keep = false
            for _, cl in ipairs(reserved_order[key]) do
                if reserved[cl] and cl.valid then keep = true; break end
            end
            if not keep then reserved_order[key] = nil end
        end
    end
end

local function get_state(s)
    local k = state_key(s)
    local st = states[k]
    if not st then
        st = {
            mwfact = 0.5,
            nmaster = 2,
            ncol = 1,
            wfact = setmetatable({}, { __mode = "k" }),
        }
        states[k] = st
    end
    return st
end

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

-- Build columns `{ { clients = {...}, x, w }, ... }` for `cls`
local function compute_columns(cls, wa, st)
    local n = #cls
    if n == 0 then return {} end

    -- Keep 2 windows side-by-side instead of two full-width rows when using default nmaster=2
    local nm = (n == 2 and st.nmaster == 2) and 1 or math.min(st.nmaster, n)
    if nm <= 0 then nm = 0 end

    local cols = {}
    local n_right = n - nm

    if nm > 0 then
        local mc = {}
        for i = 1, nm do mc[i] = cls[i] end
        local mw = (n_right == 0) and wa.width or math.floor(wa.width * st.mwfact)
        cols[#cols + 1] = { clients = mc, x = wa.x, w = mw, is_master = true }
    end

    if n_right > 0 then
        local rx = (nm > 0) and (wa.x + math.floor(wa.width * st.mwfact)) or wa.x
        local rw = (nm > 0) and (wa.width - math.floor(wa.width * st.mwfact)) or wa.width
        local ncols = math.min(st.ncol, n_right)
        local base_per = math.floor(n_right / ncols)
        local extra = n_right % ncols
        local idx = nm + 1
        local cur_x = rx
        for col_i = 1, ncols do
            local count = base_per + (col_i <= extra and 1 or 0)
            local cw = (col_i == ncols) and (rx + rw - cur_x) or math.floor(rw / ncols)
            local cc = {}
            for j = 1, count do
                cc[j] = cls[idx]
                idx = idx + 1
            end
            cols[#cols + 1] = { clients = cc, x = cur_x, w = cw, is_master = false }
            cur_x = cur_x + cw
        end
    end

    return cols
end

local function layout_column(col, y, h, st, geos)
    local cc = col.clients
    local k = #cc
    if k == 0 then return end
    local total_w = 0
    for _, c in ipairs(cc) do
        total_w = total_w + math.max(0.1, st.wfact[c] or 1.0)
    end
    local cur_y = y
    local used_w = 0
    for i, c in ipairs(cc) do
        local ch
        if i == k then
            ch = y + h - cur_y
        else
            local wt = math.max(0.1, st.wfact[c] or 1.0)
            used_w = used_w + wt
            local target_bottom = y + math.floor(h * (used_w / total_w))
            ch = math.max(1, target_bottom - cur_y)
        end
        geos[c] = { x = col.x, y = cur_y, w = col.w, h = ch }
        cur_y = cur_y + ch
    end
end

function M.arrange(p)
    local s = resolve_screen(p.screen)
    local cls = tiled_with_reserved(s, p.clients)
    if #cls == 0 then return end
    local st = get_state(s)
    local single = (#cls == 1) and not pseudo[cls[1]]
    local wa = area(p.workarea, single)
    local half = single and 0 or math.floor((beautiful.window_gap or 4) / 2)

    local mono
    for _, c in ipairs(cls) do
        if monocle[c] then mono = c; break end
    end

    local geos = {}
    local cols = compute_columns(cls, wa, st)
    for _, col in ipairs(cols) do
        layout_column(col, wa.y, wa.height, st, geos)
    end

    for _, c in ipairs(cls) do
        sync_border(c, single or (mono and c == mono))
        if not c.hidden then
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
end

function M.begin(c, px, py)
    if not c or not c.valid then return nil end
    local s = resolve_screen(c.screen)
    local st = get_state(s)
    local cls = tiled_with_reserved(s, s.tiled_clients or awful.client.tiled(s))
    if #cls == 0 then return nil end
    local single = (#cls == 1) and not pseudo[c]
    local wa = area(s.workarea, single)

    local cols = compute_columns(cls, wa, st)
    local geos = {}
    local my_col, my_col_idx, my_idx
    for ci, col in ipairs(cols) do
        layout_column(col, wa.y, wa.height, st, geos)
        for i, cl in ipairs(col.clients) do
            if cl == c then
                my_col = col
                my_col_idx = ci
                my_idx = i
            end
        end
    end
    if not my_col then return nil end

    local ps = pseudo[c]
    local g = geos[c]
    local mx, my = g.x + g.w / 2, g.y + g.h / 2
    local want_left = px and (px < mx) or false
    local want_top = py and (py < my) or false

    local has_h, h_scale = false, 1
    if #cols > 1 then
        if px then
            if want_left then
                if my_col_idx == 2 then
                    has_h = true
                elseif my_col_idx > 2 then
                    has_h = true
                    h_scale = #cols - 1
                end
            else
                if my_col_idx == 1 then
                    has_h = true
                end
            end
        else
            has_h = true
        end
    end

    local pair_idx
    if #my_col.clients > 1 then
        if py then
            if want_top then
                pair_idx = (my_idx > 1) and (my_idx - 1) or nil
            else
                pair_idx = (my_idx < #my_col.clients) and (my_idx + 1) or nil
            end
        elseif my_idx < #my_col.clients then
            pair_idx = my_idx + 1
        else
            pair_idx = my_idx - 1
        end
    end

    if not has_h and not pair_idx and not ps then return nil end

    local h0 = {}
    local total_wt = 0
    for i, cl in ipairs(my_col.clients) do
        h0[i] = geos[cl].h
        total_wt = total_wt + math.max(0.1, st.wfact[cl] or 1.0)
    end

    return {
        s = s,
        st = st,
        client = c,
        single = single,
        has_h = has_h or (ps ~= nil),
        has_v = (pair_idx ~= nil) or (ps ~= nil),
        mw_active = has_h,
        h_scale = h_scale,
        left = want_left,
        top = want_top,
        pseudo0 = ps and { width = ps.width, height = ps.height } or nil,
        wa_w = wa.width,
        mw0 = st.mwfact,
        col_cls = my_col.clients,
        idx = my_idx,
        pair_idx = pair_idx,
        h0 = h0,
        col_h = wa.height,
        total_wt = total_wt,
    }
end

function M.drag_abs(drag, total_dx, total_dy)
    if drag.pseudo0 and pseudo[drag.client] then
        local dw = (drag.left and -total_dx or total_dx) * 2
        local dh = (drag.top and -total_dy or total_dy) * 2
        pseudo[drag.client].width = math.max(120, drag.pseudo0.width + dw)
        pseudo[drag.client].height = math.max(120, drag.pseudo0.height + dh)
        awful.layout.arrange(drag.s)
        return
    end
    if drag.mw_active and drag.wa_w > 0 then
        drag.st.mwfact = clamp(drag.mw0 + (total_dx * (drag.h_scale or 1)) / drag.wa_w, 0.15, 0.85)
    end
    if drag.pair_idx and drag.col_h > 0 then
        local idx, pidx = drag.idx, drag.pair_idx
        local sum_h = drag.h0[idx] + drag.h0[pidx]
        local min_h = math.min(80, math.floor(sum_h * 0.25))
        local delta = (idx < pidx) and total_dy or -total_dy
        local nh_c = clamp(drag.h0[idx] + delta, min_h, sum_h - min_h)
        local nh_p = sum_h - nh_c
        drag.st.wfact[drag.col_cls[idx]] = drag.total_wt * (nh_c / drag.col_h)
        drag.st.wfact[drag.col_cls[pidx]] = drag.total_wt * (nh_p / drag.col_h)
    end
    awful.layout.arrange(drag.s)
end

function M.preview_abs(drag, total_dx, total_dy)
    local c = drag and drag.client
    if not c or not c.valid then return nil end
    local st = drag.st
    local cls = tiled_with_reserved(drag.s, drag.s.tiled_clients or awful.client.tiled(drag.s))
    if #cls == 0 then return nil end
    local single = (#cls == 1) and not pseudo[c]
    local wa = area(drag.s.workarea, single)

    local prev_mw = st.mwfact
    local idx, pidx = drag.idx, drag.pair_idx
    local prev_wc = idx and st.wfact[drag.col_cls[idx]]
    local prev_wp = pidx and st.wfact[drag.col_cls[pidx]]

    if not drag.pseudo0 then
        if drag.mw_active and drag.wa_w > 0 then
            st.mwfact = clamp(drag.mw0 + (total_dx * (drag.h_scale or 1)) / drag.wa_w, 0.15, 0.85)
        end
        if pidx and drag.col_h > 0 then
            local sum_h = drag.h0[idx] + drag.h0[pidx]
            local min_h = math.min(80, math.floor(sum_h * 0.25))
            local delta = (idx < pidx) and total_dy or -total_dy
            local nh_c = clamp(drag.h0[idx] + delta, min_h, sum_h - min_h)
            local nh_p = sum_h - nh_c
            st.wfact[drag.col_cls[idx]] = drag.total_wt * (nh_c / drag.col_h)
            st.wfact[drag.col_cls[pidx]] = drag.total_wt * (nh_p / drag.col_h)
        end
    end

    local geos = {}
    local cols = compute_columns(cls, wa, st)
    for _, col in ipairs(cols) do
        layout_column(col, wa.y, wa.height, st, geos)
    end

    if not drag.pseudo0 then
        st.mwfact = prev_mw
        if idx then st.wfact[drag.col_cls[idx]] = prev_wc end
        if pidx then st.wfact[drag.col_cls[pidx]] = prev_wp end
    end

    local g = geos[c]
    if not g then return nil end

    local half = single and 0 or math.floor((beautiful.window_gap or 4) / 2)
    local bw = c.border_width or 0
    local max_w = math.max(1, g.w - 2 * half - 2 * bw)
    local max_h = math.max(1, g.h - 2 * half - 2 * bw)

    local ps = pseudo[c]
    if ps and drag.pseudo0 then
        local dw = (drag.left and -total_dx or total_dx) * 2
        local dh = (drag.top and -total_dy or total_dy) * 2
        local pw = math.max(120, math.min(drag.pseudo0.width + dw, max_w))
        local ph = math.max(120, math.min(drag.pseudo0.height + dh, max_h))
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

function M.adjust(c, dx, dy)
    if pseudo[c] then
        pseudo[c].width = math.max(120, (pseudo[c].width or 120) + dx)
        pseudo[c].height = math.max(120, (pseudo[c].height or 120) + dy)
        awful.layout.arrange(c.screen)
        return true
    end
    local drag = M.begin(c)
    if not drag then return false end
    -- Keyboard vertical resize always grows/shrinks `c` itself
    if drag.pair_idx and drag.idx > drag.pair_idx then
        dy = -dy
    end
    M.drag_abs(drag, dx, dy)
    return true
end

function M.inc_master(s, d)
    s = resolve_screen(s)
    if not s then return end
    local st = get_state(s)
    st.nmaster = clamp(st.nmaster + d, 0, 5)
    awful.layout.arrange(s)
end

function M.cycle_ncol(s)
    s = resolve_screen(s)
    if not s then return end
    local st = get_state(s)
    st.ncol = (st.ncol % 2) + 1
    awful.layout.arrange(s)
end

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

function M.reset(s)
    s = resolve_screen(s)
    if not s then return end
    states[state_key(s)] = nil
    for _, c in ipairs(s.clients) do
        pseudo[c] = nil
        monocle[c] = nil
    end
    awful.layout.arrange(s)
end

return M
