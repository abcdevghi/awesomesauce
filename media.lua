-- Media pill (cava background, cover, progress line) and the big player view.
-- Requires: playerctl, cava (optional), curl (remote cover art).
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local dpi = require("beautiful.xresources").apply_dpi
local P = require("popups").util
local C, esc = P.C, P.esc

local M = {}

local st = {
    status = "", artist = "", title = "", album = "", art = "",
    length = 0, pos = 0, player = "", instance = "",
}
local players = {} -- instance -> { instance, name, status, artist, title, album, art, length }
local pinned_instance = nil -- nil = auto priority (Sonora > Spotify > other)

local function fmt_time(sec)
    sec = math.max(0, math.floor(sec or 0))
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

local function trunc(s, n)
    if utf8 and utf8.len(s) and utf8.len(s) > n then
        return s:sub(1, utf8.offset(s, n + 1) - 1) .. "…"
    end
    return s
end

-- Cava + progress line (drawn behind / on top of the pill content) ------
local bars = {}
local cava_w = wibox.widget.base.make_widget()
local function parse_rgb(hex, fallback)
    if type(hex) ~= "string" or not hex:match("^#%x%x%x%x%x%x") then hex = fallback end
    return tonumber(hex:sub(2, 3), 16) / 255,
           tonumber(hex:sub(4, 5), 16) / 255,
           tonumber(hex:sub(6, 7), 16) / 255
end
local ACCENT = (type(C.accent) == "string" and C.accent:match("^#%x%x%x%x%x%x")) and C.accent or "#74c7ec"
local AR, AG, AB = parse_rgb(ACCENT, "#74c7ec")

function cava_w:fit() return 0, 0 end -- size comes from the pill content

function cava_w:draw(_, cr, w, h)
    local n = #bars
    if n > 0 then
        local bw = w / n
        -- taller bars are more opaque: they glow brighter
        for i, v in ipairs(bars) do
            local k = math.min(1, v / 100)
            local bh = math.max(1, k * h)
            cr:set_source_rgba(AR, AG, AB, 0.10 + 0.45 * k * k)
            cr:rectangle((i - 1) * bw + 0.5, h - bh, math.max(bw - 1, 1), bh)
            cr:fill()
        end
    end
    if st.length > 0 then
        local frac = math.min(1, math.max(0, st.pos / st.length))
        local bh = dpi(2)
        cr:set_source_rgba(AR, AG, AB, 0.22)
        cr:rectangle(0, 0, w, bh)
        cr:fill()
        cr:set_source(gears.color(ACCENT))
        cr:rectangle(0, 0, w * frac, bh)
        cr:fill()
    end
end

local function redraw() cava_w:emit_signal("widget::redraw_needed") end

local cava_conf = gears.filesystem.get_cache_dir() .. "cava-awesome.conf"
local cava_pid

local function cava_start()
    if cava_pid then return end
    local f = io.open(cava_conf, "w")
    if not f then return end
    f:write([=[
[general]
bars = 28
framerate = 30
[input]
method = pulse
source = auto
[output]
method = raw
raw_target = /dev/stdout
data_format = ascii
ascii_max_range = 100
bar_delimiter = 59
frame_delimiter = 10
[smoothing]
noise_reduction = 77
]=])
    f:close()
    local r = awful.spawn.with_line_callback({ "cava", "-p", cava_conf }, {
        stdout = function(line)
            local b, n = {}, 0
            for v in line:gmatch("(%d+)") do n = n + 1; b[n] = tonumber(v) end
            bars = b
            redraw()
        end,
        exit = function() cava_pid = nil end,
    })
    if type(r) == "number" then cava_pid = r end
end

local function cava_stop()
    if cava_pid then
        awesome.kill(cava_pid, awesome.unix_signal.SIGTERM)
        cava_pid = nil
    end
    bars = {}
    redraw()
end

-- Pill ------------------------------------------------------------------
local cover_small = wibox.widget({
    forced_width = dpi(18), forced_height = dpi(18),
    valign = "center", halign = "center",
    clip_shape = P.rounded(dpi(3)), resize = true,
    widget = wibox.widget.imagebox,
})
local cover_slot = wibox.widget({
    cover_small,
    valign = "center", halign = "center", visible = false,
    widget = wibox.container.place,
})
local MEDIA_W = dpi(260)
local pill_text = wibox.widget.textbox()
pill_text.font = P.font
pill_text.halign = "right"

-- The title scrolls only when it is wider than the block and a track is playing
local marquee = wibox.widget({
    pill_text,
    layout = wibox.container.scroll.horizontal,
    max_size = MEDIA_W,
    step_function = wibox.container.scroll.step_functions.waiting_nonlinear_back_and_forth,
    speed = 50,
    fps = 30,
})
marquee:pause()
local last_info = ""

local title_slot = wibox.widget({
    { marquee, halign = "right", valign = "center", widget = wibox.container.place },
    strategy = "exact", width = MEDIA_W, widget = wibox.container.constraint,
})

local content = wibox.widget({
    title_slot,
    cover_slot,
    spacing = dpi(6), layout = wibox.layout.fixed.horizontal,
})

-- No background of its own: the visualizer fills the whole bar block (zebra and hover colours show through)
M.pill = wibox.widget({
    {
        cava_w,
        { content, left = dpi(8), right = dpi(8), widget = wibox.container.margin },
        layout = wibox.layout.stack,
    },
    widget = wibox.container.background,
})

-- Cover art --------------------------------------------------------------
local big_cover, cover_frame

local COVER_SCRIPT = [=[
url="$1"
case "$url" in
  file://*)
    p="${url#file://}"
    printf '%b' "$(printf '%s' "$p" | sed 's/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')"
    ;;
  http://*|https://*)
    dir="${XDG_CACHE_HOME:-$HOME/.cache}/awesome-covers"
    mkdir -p "$dir"
    f="$dir/$(printf '%s' "$url" | md5sum | cut -d' ' -f1)"
    [ -s "$f" ] || curl -sfL --max-time 10 "$url" -o "$f"
    [ -s "$f" ] && printf '%s' "$f"
    ;;
esac
]=]

local function load_cover(url)
    cover_small.image = nil
    cover_slot.visible = false
    if big_cover then big_cover.image = nil end
    if cover_frame then cover_frame.visible = false end
    if url == "" then return end
    awful.spawn.easy_async({ "sh", "-c", COVER_SCRIPT, "sh", url }, function(out)
        local path = out:gsub("%s+$", "")
        if path ~= "" and st.art == url then
            cover_small.image = path
            cover_slot.visible = true
            if big_cover then
                big_cover.image = path
                cover_frame.visible = true
            end
        end
    end)
end

local function ctl_target()
    return (st.instance ~= "" and st.instance) or "sonora,spotify,%any"
end

function M.ctl(args, cb)
    local cmd = { "playerctl", "-p", ctl_target() }
    for _, a in ipairs(args) do cmd[#cmd + 1] = a end
    if cb then awful.spawn.easy_async(cmd, cb) else awful.spawn(cmd) end
end

-- Big view ---------------------------------------------------------------
local function slider(maximum, value)
    return wibox.widget({
        bar_shape = gears.shape.rounded_bar, bar_height = dpi(4),
        bar_color = C.hover2, bar_active_color = C.accent_bg,
        handle_shape = gears.shape.circle, handle_color = C.accent, handle_width = dpi(12),
        minimum = 0, maximum = maximum, value = value,
        forced_height = dpi(16),
        widget = wibox.widget.slider,
    })
end

big_cover = wibox.widget({
    clip_shape = P.rounded(dpi(8)), resize = true,
    widget = wibox.widget.imagebox,
})
cover_frame = wibox.widget({
    big_cover, bg = C.row, shape = P.rounded(dpi(8)),
    forced_width = dpi(280), forced_height = dpi(280), visible = false,
    widget = wibox.container.background,
})

local player_label = P.dim("")
local switcher_row = wibox.layout.fixed.horizontal()
switcher_row.spacing = dpi(4)
switcher_row.visible = false
local big_title = wibox.widget.textbox()
big_title.ellipsize = "end"
big_title.font = P.font
big_title.forced_width = dpi(280)
local big_artist = wibox.widget.textbox()
big_artist.ellipsize = "end"
big_artist.font = P.font
big_artist.forced_width = dpi(280)
local big_album = wibox.widget.textbox()
big_album.ellipsize = "end"
big_album.font = P.font
big_album.forced_width = dpi(280)

local seek = slider(1, 0)
local pos_label = wibox.widget.textbox("0:00")
local len_label = wibox.widget.textbox("0:00")
local seeking_guard = false

local seek_push = P.throttle(function(v)
    st.pos = v
    M.ctl({ "position", tostring(v) })
    redraw()
end)
seek:connect_signal("property::value", function()
    if seeking_guard then return end
    pos_label.text = fmt_time(seek.value)
    seek_push(seek.value)
end)

local seek_row = wibox.layout.align.horizontal()
seek_row:set_left(pos_label)
seek_row:set_middle(wibox.widget({ seek, left = dpi(8), right = dpi(8), widget = wibox.container.margin }))
seek_row:set_right(len_label)

local details = { shuffle = "Off", loop = "None", volume = 0 }
local refresh_details

local shuffle_btn, shuffle_tb = P.button("󰒞", function()
    M.ctl({ "shuffle", "Toggle" }, function() refresh_details() end)
end)
local prev_btn = P.button("󰒮", function() M.ctl({ "previous" }) end)
local play_btn, play_tb = P.button("󰏤", function() M.ctl({ "play-pause" }) end)
local next_btn = P.button("󰒭", function() M.ctl({ "next" }) end)
local loop_btn, loop_tb = P.button("󰑗", function()
    local nxt = ({ None = "Playlist", Playlist = "Track", Track = "None" })[details.loop] or "None"
    M.ctl({ "loop", nxt }, function() refresh_details() end)
end)

local controls = wibox.widget({
    shuffle_btn, prev_btn, play_btn, next_btn, loop_btn,
    spacing = dpi(6), layout = wibox.layout.flex.horizontal,
})

local vol_slider = slider(100, 0)
local vol_label = wibox.widget.textbox("  0%")
local vol_guard = false
local vol_push = P.throttle(function(v)
    M.ctl({ "volume", string.format("%.2f", v / 100) })
end)
vol_slider:connect_signal("property::value", function()
    if vol_guard then return end
    vol_label.text = string.format("%3d%%", math.floor(vol_slider.value + 0.5))
    vol_push(vol_slider.value)
end)
local vol_row = wibox.layout.align.horizontal()
vol_row:set_left(P.icon("󰕾", 22))
vol_row:set_middle(wibox.widget({ vol_slider, left = dpi(8), right = dpi(8), widget = wibox.container.margin }))
vol_row:set_right(vol_label)

local meta_box = wibox.layout.fixed.vertical()
meta_box.spacing = dpi(3)

local content_big = wibox.layout.fixed.vertical()
content_big.spacing = dpi(10)
content_big.forced_width = dpi(300)
content_big:add(switcher_row)
content_big:add(player_label)
content_big:add(cover_frame)
content_big:add(wibox.widget({
    big_title, big_artist, big_album, layout = wibox.layout.fixed.vertical,
}))
content_big:add(seek_row)
content_big:add(controls)
content_big:add(vol_row)
local details_head = P.heading("Details")
content_big:add(details_head)
content_big:add(meta_box)

local render_switcher

M.popup = P.new_popup(content_big, function()
    if render_switcher then render_switcher() end
    refresh_details()
    M.poll_position()
end, dpi(14))

local function popup_visible() return M.popup.popup.visible end

local function update_big()
    big_title.markup = string.format("<span size='large'><b>%s</b></span>", esc(st.title))
    big_artist.markup = esc(st.artist)
    big_album.markup = string.format("<span foreground='%s'>%s</span>", C.dim, esc(st.album))
    big_artist.visible = st.artist ~= ""
    big_album.visible = st.album ~= ""
    seek_row.visible = st.length > 0
    play_tb.text = st.status == "Playing" and "󰏤" or "󰐊"
    len_label.text = fmt_time(st.length)
    pos_label.text = fmt_time(st.pos)
    seeking_guard = true
    seek.maximum = math.max(st.length, 1)
    seek.value = math.min(st.pos, seek.maximum)
    seeking_guard = false
end

local LABELS = {
    title = "Title", artist = "Artist", album = "Album", albumArtist = "Album artist",
    trackNumber = "Track", discNumber = "Disc", genre = "Genre", length = "Length",
    contentCreated = "Released", url = "URL", trackid = "Track ID", artUrl = "Cover URL",
    autoRating = "Auto rating", userRating = "Rating", asText = "Lyrics",
}
-- title, artist, album and length are already shown above, so Details leaves them out
local SHOWN = { title = true, artist = true, album = true, length = true }
local ORDER = { "albumArtist", "trackNumber", "discNumber", "genre", "contentCreated", "url", "trackid", "artUrl" }

local MONO_KEYS = { url = true, trackid = true, artUrl = true } -- machine text stays monospace

local function meta_row(key, value)
    local k = wibox.widget.textbox()
    k.markup = string.format("<span foreground='%s'>%s</span>", C.dim, esc(LABELS[key] or key))
    k.forced_width = dpi(96)
    k.font = P.font
    local v = wibox.widget.textbox()
    v.ellipsize = "end"
    v.forced_width = dpi(190)
    if not MONO_KEYS[key] then v.font = P.font end
    v.text = value
    return wibox.widget({ k, v, layout = wibox.layout.fixed.horizontal })
end

local DETAILS_SCRIPT = [=[
p="$1"
echo '##PLAYER'; playerctl -p "$p" metadata --format '{{playerName}}' 2>/dev/null
echo '##SHUFFLE'; playerctl -p "$p" shuffle 2>/dev/null
echo '##LOOP'; playerctl -p "$p" loop 2>/dev/null
echo '##VOL'; playerctl -p "$p" volume 2>/dev/null
echo '##META'; playerctl -p "$p" metadata 2>/dev/null
]=]

refresh_details = function()
    awful.spawn.easy_async({ "sh", "-c", DETAILS_SCRIPT, "sh", ctl_target() }, function(out)
        local sec, meta = nil, {}
        local player
        for line in out:gmatch("[^\n]+") do
            local m = line:match("^##(%u+)$")
            if m then
                sec = m
            elseif sec == "PLAYER" then player = line
            elseif sec == "SHUFFLE" then details.shuffle = line:match("%a+") or "Off"
            elseif sec == "LOOP" then details.loop = line:match("%a+") or "None"
            elseif sec == "VOL" then details.volume = tonumber(line:match("[%d%.]+")) or 0
            elseif sec == "META" then
                local _, key, val = line:match("^(%S+)%s+(%S+)%s+(.-)%s*$")
                if key then meta[key:match("[^:]+$")] = val end
            end
        end

        player_label.markup = string.format("<span foreground='%s'>%s</span>", C.dim,
            esc(player and player ~= "" and player or "No player"))

        local function state(btn, tb, glyph, on)
            tb.text = glyph
            P.set_active(btn, on)
        end
        state(shuffle_btn, shuffle_tb, details.shuffle == "On" and "󰒝" or "󰒞", details.shuffle == "On")
        local loop_glyph = ({ None = "󰑗", Track = "󰑘", Playlist = "󰑖" })[details.loop] or "󰑗"
        state(loop_btn, loop_tb, loop_glyph, details.loop ~= "None")

        vol_guard = true
        vol_slider.value = math.floor(details.volume * 100 + 0.5)
        vol_guard = false
        vol_label.text = string.format("%3d%%", math.floor(details.volume * 100 + 0.5))

        meta_box:reset()
        local shown = 0
        local seen = {}
        for _, k in ipairs(ORDER) do
            if meta[k] then
                seen[k] = true
                meta_box:add(meta_row(k, meta[k]))
                shown = shown + 1
            end
        end
        local rest = {}
        for k in pairs(meta) do
            if not seen[k] and not SHOWN[k] then rest[#rest + 1] = k end
        end
        table.sort(rest)
        for _, k in ipairs(rest) do
            local v = meta[k]
            if k == "asText" then v = trunc(v:gsub("\\n", " "), 80) end
            meta_box:add(meta_row(k, v))
            shown = shown + 1
        end
        details_head.visible = shown > 0

        update_big()
        if popup_visible() then M.popup.reposition() end
    end)
end

-- State updates (Sonora > Spotify > everything else) -----------------------
local pick_best

local function player_score(p)
    if not p or p.status == "" or p.status == "Stopped" then return -1 end
    if p.title == "" and p.artist == "" then return -1 end
    local id = ((p.name or "") .. " " .. (p.instance or "")):lower()
    local base = 100
    if id:find("sonora", 1, true) then
        base = 300
    elseif id:find("spotify", 1, true) then
        base = 200
    end
    -- Keep Sonora & Spotify above all other players even when paused:
    -- Sonora Playing (320) > Spotify Playing (310) > Sonora Paused (220) > Spotify Paused (210) > Other Playing (120) > Other Paused (110)
    local tier = (base >= 200) and ((p.status == "Playing") and 300 or 200) or 100
    local sub = (base == 300 or (base < 200 and p.status == "Playing")) and 20 or 10
    return tier + sub
end

local function chip_label(p)
    local low = ((p.name or "") .. " " .. (p.instance or "")):lower()
    local raw = (p.name ~= "" and p.name or p.instance):gsub("^%l", string.upper)
    if low:find("sonora", 1, true) then return "󰎆 Sonora"
    elseif low:find("spotify", 1, true) then return "󰓇 Spotify"
    elseif low:find("zen", 1, true) or low:find("firefox", 1, true) then return "󰈹 " .. trunc(raw, 8)
    elseif low:find("chrom", 1, true) or low:find("brave", 1, true) then return "󰊯 " .. trunc(raw, 8)
    elseif low:find("mpv", 1, true) or low:find("vlc", 1, true) then return "󰐌 " .. trunc(raw, 8)
    else return "󰝚 " .. trunc(raw, 8) end
end

render_switcher = function()
    local list = {}
    for _, p in pairs(players) do
        if player_score(p) >= 0 then list[#list + 1] = p end
    end
    table.sort(list, function(a, b)
        local sa, sb = player_score(a), player_score(b)
        if sa ~= sb then return sa > sb end
        return (a.instance or "") < (b.instance or "")
    end)
    switcher_row:reset()
    if #list < 2 then
        switcher_row.visible = false
        return
    end
    switcher_row.visible = true
    local auto_btn = P.button("Auto", function()
        pinned_instance = nil
        pick_best()
        render_switcher()
    end)
    P.set_active(auto_btn, pinned_instance == nil, true)
    switcher_row:add(auto_btn)
    for i, p in ipairs(list) do
        if i > 3 then break end
        local btn = P.button(chip_label(p), function()
            pinned_instance = p.instance
            pick_best()
            render_switcher()
        end)
        P.set_active(btn, pinned_instance == p.instance, true)
        switcher_row:add(btn)
    end
    if popup_visible() then M.popup.reposition() end
end

local function clear()
    st.status, st.artist, st.title, st.album, st.art, st.player, st.instance = "", "", "", "", "", "", ""
    st.length, st.pos = 0, 0
    pill_text.text = ""
    last_info = ""
    marquee:pause()
    marquee:reset_scrolling()
    cava_stop()
    load_cover("")
    update_big()
    if popup_visible() then M.popup.hide() end
    awesome.emit_signal("media::changed")
end

local function apply_selected(p)
    local prev_art = st.art
    local prev_track = st.instance .. "\0" .. st.artist .. "\0" .. st.title
    st.instance = p.instance
    st.player = p.name
    st.status = p.status
    st.artist, st.title, st.album = p.artist, p.title, p.album
    st.art = p.art
    if p.length > 0 or (p.instance .. "\0" .. p.artist .. "\0" .. p.title) ~= prev_track then
        st.length = p.length
    end
    if (p.instance .. "\0" .. p.artist .. "\0" .. p.title) ~= prev_track then
        st.pos = 0
    end

    local info = (st.artist ~= "" and (st.artist .. " - ") or "") .. st.title
    if info ~= last_info then
        last_info = info
        pill_text.text = info
        marquee:reset_scrolling()
    end
    if st.status == "Playing" then
        marquee:continue()
    else
        marquee:pause()
        marquee:reset_scrolling()
    end

    if st.status == "Playing" then cava_start() else cava_stop() end
    if st.art ~= prev_art then load_cover(st.art) end

    M.poll_position()
    redraw()
    update_big()
    if popup_visible() then
        if render_switcher then render_switcher() end
        refresh_details()
    end
    awesome.emit_signal("media::changed")
end

pick_best = function()
    if pinned_instance then
        local pp = players[pinned_instance]
        if player_score(pp) >= 0 then
            apply_selected(pp)
            return
        end
        pinned_instance = nil
    end
    local best, best_sc = nil, -1
    for _, p in pairs(players) do
        local sc = player_score(p)
        if sc > best_sc or (sc == best_sc and best and p.instance == st.instance) then
            best, best_sc = p, sc
        end
    end
    if best then
        apply_selected(best)
    else
        if st.instance ~= "" or st.status ~= "" then clear() end
    end
end

local POLL_SCRIPT = [=[
p="$1"
echo '##LIST'
playerctl -l 2>/dev/null || true
if [ -n "$p" ]; then
  echo '##POS'
  pos=$(playerctl -p "$p" position 2>/dev/null || true)
  if [ -z "$pos" ]; then
    pos=$(playerctl -p "$p" metadata --format '{{position}}' 2>/dev/null | awk '($1+0)>0{printf "%.3f", $1/1e6}')
  fi
  len=$(playerctl -p "$p" metadata mpris:length 2>/dev/null || true)
  printf '%s\t%s\n' "$pos" "$len"
fi
]=]

local function parse_player_line(line)
    local f = P.split_tsv(line)
    local inst, name, status = f[1], f[2], f[3]
    if not inst or inst == "" or not status or not status:match("^%a+$") then return nil end
    return {
        instance = inst,
        name = name or inst,
        status = status,
        artist = f[4] or "",
        title = f[5] or "",
        album = f[6] or "",
        art = f[7] or "",
        length = (tonumber(f[8]) or 0) / 1e6,
    }
end

local function resync_players()
    awful.spawn.easy_async({
        "playerctl", "-a", "metadata", "--format",
        "{{playerInstance}}\t{{playerName}}\t{{status}}\t{{artist}}\t{{title}}\t{{album}}\t{{mpris:artUrl}}\t{{mpris:length}}",
    }, function(out)
        local fresh = {}
        for line in out:gmatch("[^\n]+") do
            local p = parse_player_line(line)
            if p then fresh[p.instance] = p end
        end
        players = fresh
        pick_best()
    end)
end

local poll_busy = false
function M.poll_position()
    if poll_busy then return end
    poll_busy = true
    local target = st.instance
    awful.spawn.easy_async({ "sh", "-c", POLL_SCRIPT, "sh", target }, function(out)
        poll_busy = false
        local sec, alive, need_resync = nil, {}, false
        local pos_val, len_val
        for line in out:gmatch("[^\n]+") do
            if line == "##LIST" then sec = "LIST"
            elseif line == "##POS" then sec = "POS"
            elseif sec == "LIST" then
                alive[line] = true
                if not players[line] then need_resync = true end
            elseif sec == "POS" then
                local f = P.split_tsv(line)
                pos_val = tonumber(f[1])
                len_val = tonumber(f[2])
            end
        end

        local removed = false
        for inst in pairs(players) do
            if not alive[inst] then players[inst] = nil; removed = true end
        end

        if need_resync or removed then
            resync_players()
        end

        if target ~= "" and target == st.instance then
            local len_changed = false
            if len_val and len_val > 0 then
                local nl = len_val / 1e6
                if nl ~= st.length then st.length = nl; len_changed = true end
            end
            if pos_val then
                st.pos = pos_val
            elseif st.status == "Playing" and st.length > 0 then
                st.pos = math.min(st.length, st.pos + 1)
            end
            redraw()
            if popup_visible() then
                if len_changed then seek_row.visible = st.length > 0 end
                seeking_guard = true
                seek.maximum = math.max(st.length, 1)
                seek.value = math.min(st.pos, seek.maximum)
                seeking_guard = false
                pos_label.text = fmt_time(st.pos)
                len_label.text = fmt_time(st.length)
            end
        end
    end)
end

gears.timer({
    timeout = 1, autostart = true,
    callback = function()
        if st.status == "Playing" or popup_visible() or next(players) ~= nil then
            M.poll_position()
        end
    end,
})

local function apply_line(line)
    local p = parse_player_line(line)
    if not p then return end
    players[p.instance] = p
    pick_best()
end

do
    local pid
    local function start()
        pid = awful.spawn.with_line_callback({
            "playerctl", "-a", "--follow", "metadata", "--format",
            "{{playerInstance}}\t{{playerName}}\t{{status}}\t{{artist}}\t{{title}}\t{{album}}\t{{mpris:artUrl}}\t{{mpris:length}}",
        }, {
            stdout = apply_line,
            exit = function()
                players = {}
                clear()
                gears.timer.start_new(5, function() start(); return false end)
            end,
        })
        resync_players()
    end
    start()
    awesome.connect_signal("exit", function()
        if type(pid) == "number" then awesome.kill(pid, awesome.unix_signal.SIGTERM) end
        cava_stop()
    end)
end

function M.active() return st.status ~= "" and (st.title ~= "" or st.artist ~= "") end
function M.text()
    local t = (st.artist ~= "" and (st.artist .. " - ") or "") .. st.title
    return t ~= "" and t or "No player"
end

return M
