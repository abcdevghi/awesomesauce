-- Palette switching: Catppuccin Mocha (default) or Material You generated from the wallpaper
-- with matugen. The choice is stored in the cache dir; switching restarts awesome.
local gears = require("gears")
local awful = require("awful")

local M = {}

local cache = gears.filesystem.get_cache_dir()
local MODE_FILE = cache .. "colors-mode"
local PAL_FILE = cache .. "colors-material.lua"
local ROFI_FILE = gears.filesystem.get_configuration_dir() .. "rofi-colors.rasi"

local CATPPUCCIN = {
    crust = "#11111b", mantle = "#181825", base = "#1e1e2e",
    surface0 = "#313244", surface1 = "#45475a",
    text = "#cdd6f4", subtext0 = "#a6adc8", overlay0 = "#6c7086",
    accent = "#74c7ec", on_accent = "#11111b",
    red = "#f38ba8", green = "#a6e3a1", yellow = "#f9e2af",
    zebra_a = "#262637", zebra_b = "#181825",
}

-- our name -> Material You (matugen) colour role
local KEYS = {
    { "crust", "surface_container_lowest" }, { "mantle", "surface_container_low" },
    { "base", "surface" }, { "surface0", "surface_container_high" },
    { "surface1", "surface_container_highest" }, { "text", "on_surface" },
    { "subtext0", "on_surface_variant" }, { "overlay0", "outline" },
    { "accent", "primary" }, { "on_accent", "on_primary" }, { "red", "error" },
    { "green", "tertiary" }, { "yellow", "secondary" },
    { "zebra_a", "surface_container" }, { "zebra_b", "surface_container_low" },
}

local function read(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function write(path, s)
    local f = io.open(path, "w")
    if f then f:write(s); f:close() end
end

function M.is_material()
    return (read(MODE_FILE) or ""):find("material", 1, true) ~= nil
end

local function rel_lum(hex)
    local r = tonumber(hex:sub(2, 3), 16) / 255
    local g = tonumber(hex:sub(4, 5), 16) / 255
    local b = tonumber(hex:sub(6, 7), 16) / 255
    local function lin(c) return (c <= 0.04045) and (c / 12.92) or ((c + 0.055) / 1.055) ^ 2.4 end
    return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
end

local function mix_hex(a, b, f)
    local function ch(i)
        local x = tonumber(a:sub(i, i + 1), 16)
        local y = tonumber(b:sub(i, i + 1), 16)
        return math.max(0, math.min(255, math.floor(x + (y - x) * f + 0.5)))
    end
    return string.format("#%02x%02x%02x", ch(2), ch(4), ch(6))
end

local function resolve_palette()
    local p = {}
    for k, v in pairs(CATPPUCCIN) do p[k] = v end
    if M.is_material() then
        local chunk = loadfile(PAL_FILE)
        local ok, t = false, nil
        if chunk then ok, t = pcall(chunk) end
        if ok and type(t) == "table" then
            for k, v in pairs(t) do
                if CATPPUCCIN[k] and type(v) == "string" and v:match("^#%x%x%x%x%x%x$") then
                    p[k] = v
                end
            end
        end
        -- Ensure foreground/warning/accent colours remain readable against dark bar/popup backgrounds
        if rel_lum(p.base) < 0.25 then
            if rel_lum(p.text) < 0.45 then p.text = mix_hex(p.text, "#ffffff", 0.65) end
            if rel_lum(p.subtext0) < 0.22 then p.subtext0 = mix_hex(p.subtext0, p.text, 0.45) end
            for _, k in ipairs({ "accent", "red", "green", "yellow" }) do
                if rel_lum(p[k]) < 0.20 then
                    p[k] = mix_hex(p[k], p.text, 0.5)
                end
            end
            local la, lo = rel_lum(p.accent), rel_lum(p.on_accent)
            if math.abs(la - lo) < 0.22 then
                p.on_accent = (la > 0.35) and p.crust or p.text
            end
        end
    end
    return p
end

function M.current()
    return resolve_palette()
end

function M.palette()
    local p = resolve_palette()
    -- rofi reads its colours from a generated file (imported by rofi.rasi)
    gears.filesystem.make_parent_directories(ROFI_FILE)
    write(ROFI_FILE, string.format([[* {
    bg:      %sCC;
    bg-alt:  %sCC;
    surface: %sE6;
    fg:      %s;
    dim:     %s;
    accent:  %s;
    urgent:  %s;
}
element-text { highlight: bold %s; }
]], p.base, p.mantle, p.surface0, p.text, p.subtext0, p.accent, p.red, p.accent))
    local ok_at, at = pcall(require, "apptheme")
    if ok_at and at and at.apply then
        pcall(at.apply, p, M.is_material())
    end
    return p
end

local function notify(msg)
    awful.spawn({ "notify-send", "-u", "critical", "Material You", msg })
end

-- Run matugen on the nitrogen/feh wallpaper and save the palette; cb(true) on success
local function generate(cb)
    local parts = {}
    for _, k in ipairs(KEYS) do parts[#parts + 1] = 'c("' .. k[2] .. '")' end
    -- Supports matugen v2 (.colors.dark[$n]), v3 (.colors[$n].dark), and v4 (.colors[$n].dark.color)
    local prog = 'def val($x): if ($x | type) == "object" then ($x.color // $x.hex // empty) else $x end; '
        .. 'def c($n): val(.colors.dark[$n] // .colors[$n].dark // .colors[$n].default // .colors[$n]); ['
        .. table.concat(parts, ", ") .. "] | @tsv"
    local script = [=[
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
command -v matugen >/dev/null 2>&1 || { echo "__NO_MATUGEN__" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "__NO_JQ__" >&2; exit 1; }
wp=""
if [ -f "$HOME/.config/nitrogen/bg-saved.cfg" ]; then
  wp=$(awk -F= '/^file=/{gsub(/\r/, "", $2); print $2; exit}' "$HOME/.config/nitrogen/bg-saved.cfg" 2>/dev/null)
fi
if [ ! -f "$wp" ] && [ -f "$HOME/.fehbg" ]; then
  wp=$(sed -n "s/.*'\([^']*\)'.*/\1/p" "$HOME/.fehbg" | head -n1)
fi
[ -f "$wp" ] || { echo "__NO_WALLPAPER__" >&2; exit 1; }
flags=""
help=$(matugen image --help 2>&1 || true)
printf '%s' "$help" | grep -q -- '--source-color-index' && flags="$flags --source-color-index 0"
printf '%s' "$help" | grep -q -- '--quiet' && flags="$flags --quiet"
errf=$(mktemp "${TMPDIR:-/tmp}/matugen-err.XXXXXX")
# shellcheck disable=SC2086
raw=$(matugen image "$wp" --dry-run --json hex -m dark $flags 2>"$errf")
rc=$?
if [ "$rc" -ne 0 ] || [ -z "$raw" ]; then
  cat "$errf" >&2
  rm -f "$errf"
  exit 1
fi
rm -f "$errf"
if [ -f "$HOME/.config/matugen/config.toml" ]; then
  # shellcheck disable=SC2086
  matugen image "$wp" -m dark $flags >/dev/null 2>&1 || true
fi
printf '%s' "$raw" | sed -n '/^[[:space:]]*{/,$p' | jq -r "$1"
]=]
    awful.spawn.easy_async({ "sh", "-c", script, "sh", prog }, function(out, stderr)
        local vals = {}
        for v in (out:gsub("%s+$", "") .. "\t"):gmatch("([^\t]*)\t") do vals[#vals + 1] = v end
        local ok = #vals == #KEYS
        local lines = { "return {" }
        for i, k in ipairs(KEYS) do
            if not (vals[i] and vals[i]:match("^#%x%x%x%x%x%x$")) then ok = false; break end
            lines[#lines + 1] = string.format('    %s = "%s",', k[1], vals[i])
        end
        if not ok then
            local err = (stderr or ""):gsub("%s+$", "")
            if err:find("__NO_MATUGEN__", 1, true) then
                notify("matugen was not found in PATH (~/.local/bin and ~/.cargo/bin checked).")
            elseif err:find("__NO_JQ__", 1, true) then
                notify("jq was not found in PATH (required to parse matugen JSON).")
            elseif err:find("__NO_WALLPAPER__", 1, true) then
                notify("No wallpaper found in nitrogen or ~/.fehbg.")
            elseif err ~= "" then
                notify("matugen error: " .. err)
            else
                notify("Could not parse matugen JSON output (unexpected format).")
            end
            cb(false)
            return
        end
        lines[#lines + 1] = "}"
        gears.filesystem.make_parent_directories(PAL_FILE)
        write(PAL_FILE, table.concat(lines, "\n") .. "\n")
        cb(true)
    end)
end

function M.toggle()
    gears.filesystem.make_parent_directories(MODE_FILE)
    if M.is_material() then
        write(MODE_FILE, "catppuccin")
        awesome.restart()
    else
        generate(function(ok)
            if ok then
                write(MODE_FILE, "material")
                awesome.restart()
            end
        end)
    end
end

function M.refresh()
    generate(function(ok) if ok then awesome.restart() end end)
end

return M
