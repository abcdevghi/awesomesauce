-- Multi-app palette exporter: writes Catppuccin Mocha or Material You (matugen)
-- colours to every supported terminal, GUI toolkit, monitor, browser, and TUI app,
-- and hot-reloads running instances where supported.
local gears = require("gears")
local awful = require("awful")

local M = {}

local cache_awm = gears.filesystem.get_cache_dir()
local ENV_FILE = cache_awm .. "colors.env"

local function hex_rgb(h)
    return tonumber(h:sub(2, 3), 16), tonumber(h:sub(4, 5), 16), tonumber(h:sub(6, 7), 16)
end

local function rgb_tuple(h)
    local r, g, b = hex_rgb(h)
    return string.format("%d,%d,%d", r, g, b)
end

local function mix_hex(a, b, f)
    local ar, ag, ab = hex_rgb(a)
    local br, bg, bb = hex_rgb(b)
    local function ch(x, y) return math.max(0, math.min(255, math.floor(x + (y - x) * f + 0.5))) end
    return string.format("#%02x%02x%02x", ch(ar, br), ch(ag, bg), ch(ab, bb))
end

local function write_sync(path, s)
    gears.filesystem.make_parent_directories(path)
    local f = io.open(path, "w")
    if f then f:write(s); f:close() end
end

local function build_ansi(p, is_mat)
    if not is_mat then
        return {
            c0 = p.surface1, c8 = "#585b70",
            c1 = "#f38ba8", c9 = "#f38ba8",
            c2 = "#a6e3a1", c10 = "#a6e3a1",
            c3 = "#f9e2af", c11 = "#f9e2af",
            c4 = "#89b4fa", c12 = "#89b4fa",
            c5 = "#f5c2e7", c13 = "#f5c2e7",
            c6 = "#94e2d5", c14 = "#94e2d5",
            c7 = "#bac2de", c15 = p.subtext0,
        }
    end
    local mag = mix_hex(p.accent, p.red, 0.45)
    local cyan = mix_hex(p.accent, p.green, 0.45)
    return {
        c0 = p.surface1, c8 = p.overlay0,
        c1 = p.red, c9 = mix_hex(p.red, p.text, 0.25),
        c2 = p.green, c10 = mix_hex(p.green, p.text, 0.25),
        c3 = p.yellow, c11 = mix_hex(p.yellow, p.text, 0.25),
        c4 = p.accent, c12 = mix_hex(p.accent, p.text, 0.25),
        c5 = mag, c13 = mix_hex(mag, p.text, 0.25),
        c6 = cyan, c14 = mix_hex(cyan, p.text, 0.25),
        c7 = p.subtext0, c15 = p.text,
    }
end

-- Synchronous fast cache env so screenshot.sh & lock.sh always see latest colours immediately
function M.write_env(p, is_mat)
    local a = build_ansi(p, is_mat)
    write_sync(ENV_FILE, string.format([[AWM_MODE=%s
AWM_CRUST=%s
AWM_MANTLE=%s
AWM_BASE=%s
AWM_SURFACE0=%s
AWM_SURFACE1=%s
AWM_TEXT=%s
AWM_SUBTEXT0=%s
AWM_OVERLAY0=%s
AWM_ACCENT=%s
AWM_ON_ACCENT=%s
AWM_RED=%s
AWM_GREEN=%s
AWM_YELLOW=%s
AWM_CYAN=%s
AWM_MAGENTA=%s
]],
        is_mat and "material" or "catppuccin",
        p.crust, p.mantle, p.base, p.surface0, p.surface1,
        p.text, p.subtext0, p.overlay0, p.accent, p.on_accent,
        p.red, p.green, p.yellow, a.c6, a.c5))
end

local pending_timer

function M.apply(p, is_mat)
    M.write_env(p, is_mat)

    -- Defer heavy cross-app writes slightly so AwesomeWM startup/restart stays instant
    if pending_timer then pending_timer:stop() end
    pending_timer = gears.timer.start_new(0.05, function()
        pending_timer = nil
        local a = build_ansi(p, is_mat)
        local bg2 = mix_hex(p.base, p.surface0, 0.5)
        local accent_soft = mix_hex(p.accent, p.base, 0.72)

        -- Pre-built payloads written to ~/.cache/awesome/stage/ and distributed cleanly by sh/python
        local stage = cache_awm .. "stage/"

        -- 1. Generic JSON / Shell / CSS / Pywal (~/.cache/awesome & ~/.cache/wal)
        local json_s = string.format([[{
  "wallpaper": "awesome-theme",
  "alpha": "100",
  "special": {
    "background": "%s",
    "foreground": "%s",
    "cursor": "%s"
  },
  "colors": {
    "color0": "%s", "color1": "%s", "color2": "%s", "color3": "%s",
    "color4": "%s", "color5": "%s", "color6": "%s", "color7": "%s",
    "color8": "%s", "color9": "%s", "color10": "%s", "color11": "%s",
    "color12": "%s", "color13": "%s", "color14": "%s", "color15": "%s"
  },
  "material": {
    "crust": "%s", "mantle": "%s", "base": "%s",
    "surface0": "%s", "surface1": "%s", "text": "%s",
    "subtext0": "%s", "overlay0": "%s", "accent": "%s",
    "on_accent": "%s", "red": "%s", "green": "%s", "yellow": "%s"
  }
}
]],
            p.base, p.text, p.accent,
            a.c0, a.c1, a.c2, a.c3, a.c4, a.c5, a.c6, a.c7,
            a.c8, a.c9, a.c10, a.c11, a.c12, a.c13, a.c14, a.c15,
            p.crust, p.mantle, p.base, p.surface0, p.surface1, p.text,
            p.subtext0, p.overlay0, p.accent, p.on_accent, p.red, p.green, p.yellow)
        write_sync(cache_awm .. "colors.json", json_s)

        local wal_lines = table.concat({
            p.base, a.c1, a.c2, a.c3, a.c4, a.c5, a.c6, a.c7,
            a.c8, a.c9, a.c10, a.c11, a.c12, a.c13, a.c14, a.c15,
        }, "\n") .. "\n"
        write_sync(stage .. "wal-colors", wal_lines)

        local css_vars = string.format([[:root {
  --wallpaper: none;
  --background: %s;
  --foreground: %s;
  --cursor: %s;
  --crust: %s;
  --mantle: %s;
  --base: %s;
  --surface0: %s;
  --surface1: %s;
  --text: %s;
  --subtext0: %s;
  --overlay0: %s;
  --accent: %s;
  --on-accent: %s;
  --color0: %s; --color1: %s; --color2: %s; --color3: %s;
  --color4: %s; --color5: %s; --color6: %s; --color7: %s;
  --color8: %s; --color9: %s; --color10: %s; --color11: %s;
  --color12: %s; --color13: %s; --color14: %s; --color15: %s;
}
]],
            p.base, p.text, p.accent,
            p.crust, p.mantle, p.base, p.surface0, p.surface1, p.text, p.subtext0, p.overlay0, p.accent, p.on_accent,
            a.c0, a.c1, a.c2, a.c3, a.c4, a.c5, a.c6, a.c7,
            a.c8, a.c9, a.c10, a.c11, a.c12, a.c13, a.c14, a.c15)
        write_sync(cache_awm .. "colors.css", css_vars)

        write_sync(cache_awm .. "colors.sh", string.format([[background='%s'
foreground='%s'
cursor='%s'
color0='%s'
color1='%s'
color2='%s'
color3='%s'
color4='%s'
color5='%s'
color6='%s'
color7='%s'
color8='%s'
color9='%s'
color10='%s'
color11='%s'
color12='%s'
color13='%s'
color14='%s'
color15='%s'
]], p.base, p.text, p.accent, a.c0, a.c1, a.c2, a.c3, a.c4, a.c5, a.c6, a.c7, a.c8, a.c9, a.c10, a.c11, a.c12, a.c13, a.c14, a.c15))

        -- 2. Kitty
        write_sync(stage .. "kitty.conf", string.format([[# Auto-generated by awesomesauce (colors.lua)
foreground              %s
background              %s
selection_foreground    %s
selection_background    %s
cursor                  %s
cursor_text_color       %s
url_color               %s
active_border_color     %s
inactive_border_color   %s
bell_border_color       %s
wayland_titlebar_color  %s
macos_titlebar_color    %s
active_tab_foreground   %s
active_tab_background   %s
inactive_tab_foreground %s
inactive_tab_background %s
tab_bar_background      %s
mark1_foreground %s
mark1_background %s
mark2_foreground %s
mark2_background %s
mark3_foreground %s
mark3_background %s
color0  %s
color8  %s
color1  %s
color9  %s
color2  %s
color10 %s
color3  %s
color11 %s
color4  %s
color12 %s
color5  %s
color13 %s
color6  %s
color14 %s
color7  %s
color15 %s
]],
            p.text, p.base, p.on_accent, p.accent, p.accent, p.on_accent, p.accent,
            p.accent, p.surface0, p.yellow, p.mantle, p.mantle,
            p.on_accent, p.accent, p.subtext0, p.mantle, p.crust,
            p.base, p.accent, p.base, p.green, p.base, p.yellow,
            a.c0, a.c8, a.c1, a.c9, a.c2, a.c10, a.c3, a.c11,
            a.c4, a.c12, a.c5, a.c13, a.c6, a.c14, a.c7, a.c15))

        -- 3. Alacritty
        write_sync(stage .. "alacritty.toml", string.format([[# Auto-generated by awesomesauce
[colors.primary]
background = "%s"
foreground = "%s"
dim_foreground = "%s"
bright_foreground = "%s"

[colors.cursor]
text = "%s"
cursor = "%s"

[colors.selection]
text = "%s"
background = "%s"

[colors.normal]
black = "%s"
red = "%s"
green = "%s"
yellow = "%s"
blue = "%s"
magenta = "%s"
cyan = "%s"
white = "%s"

[colors.bright]
black = "%s"
red = "%s"
green = "%s"
yellow = "%s"
blue = "%s"
magenta = "%s"
cyan = "%s"
white = "%s"
]],
            p.base, p.text, p.subtext0, p.text,
            p.on_accent, p.accent, p.on_accent, p.accent,
            a.c0, a.c1, a.c2, a.c3, a.c4, a.c5, a.c6, a.c7,
            a.c8, a.c9, a.c10, a.c11, a.c12, a.c13, a.c14, a.c15))

        -- 4. Foot
        write_sync(stage .. "foot.ini", string.format([=[# Auto-generated by awesomesauce
[colors]
foreground=%s
background=%s
regular0=%s
regular1=%s
regular2=%s
regular3=%s
regular4=%s
regular5=%s
regular6=%s
regular7=%s
bright0=%s
bright1=%s
bright2=%s
bright3=%s
bright4=%s
bright5=%s
bright6=%s
bright7=%s
selection-foreground=%s
selection-background=%s
urls=%s
]=],
            p.text:sub(2), p.base:sub(2),
            a.c0:sub(2), a.c1:sub(2), a.c2:sub(2), a.c3:sub(2), a.c4:sub(2), a.c5:sub(2), a.c6:sub(2), a.c7:sub(2),
            a.c8:sub(2), a.c9:sub(2), a.c10:sub(2), a.c11:sub(2), a.c12:sub(2), a.c13:sub(2), a.c14:sub(2), a.c15:sub(2),
            p.on_accent:sub(2), p.accent:sub(2), p.accent:sub(2)))

        -- 5. Ghostty
        write_sync(stage .. "ghostty", string.format([[background = %s
foreground = %s
cursor-color = %s
cursor-text = %s
selection-background = %s
selection-foreground = %s
palette = 0=%s
palette = 1=%s
palette = 2=%s
palette = 3=%s
palette = 4=%s
palette = 5=%s
palette = 6=%s
palette = 7=%s
palette = 8=%s
palette = 9=%s
palette = 10=%s
palette = 11=%s
palette = 12=%s
palette = 13=%s
palette = 14=%s
palette = 15=%s
]],
            p.base, p.text, p.accent, p.on_accent, p.accent, p.on_accent,
            a.c0, a.c1, a.c2, a.c3, a.c4, a.c5, a.c6, a.c7,
            a.c8, a.c9, a.c10, a.c11, a.c12, a.c13, a.c14, a.c15))

        -- 6. WezTerm
        write_sync(stage .. "wezterm.toml", string.format([[# Auto-generated by awesomesauce
[colors]
foreground = "%s"
background = "%s"
cursor_bg = "%s"
cursor_border = "%s"
cursor_fg = "%s"
selection_bg = "%s"
selection_fg = "%s"
ansi = ["%s", "%s", "%s", "%s", "%s", "%s", "%s", "%s"]
brights = ["%s", "%s", "%s", "%s", "%s", "%s", "%s", "%s"]
]],
            p.text, p.base, p.accent, p.accent, p.on_accent, p.accent, p.on_accent,
            a.c0, a.c1, a.c2, a.c3, a.c4, a.c5, a.c6, a.c7,
            a.c8, a.c9, a.c10, a.c11, a.c12, a.c13, a.c14, a.c15))

        -- 7. Konsole
        write_sync(stage .. "konsole.colorscheme", string.format([[
[Background]
Color=%s
[BackgroundFaint]
Color=%s
[BackgroundIntense]
Color=%s
[Color0]
Color=%s
[Color0Faint]
Color=%s
[Color0Intense]
Color=%s
[Color1]
Color=%s
[Color1Faint]
Color=%s
[Color1Intense]
Color=%s
[Color2]
Color=%s
[Color2Faint]
Color=%s
[Color2Intense]
Color=%s
[Color3]
Color=%s
[Color3Faint]
Color=%s
[Color3Intense]
Color=%s
[Color4]
Color=%s
[Color4Faint]
Color=%s
[Color4Intense]
Color=%s
[Color5]
Color=%s
[Color5Faint]
Color=%s
[Color5Intense]
Color=%s
[Color6]
Color=%s
[Color6Faint]
Color=%s
[Color6Intense]
Color=%s
[Color7]
Color=%s
[Color7Faint]
Color=%s
[Color7Intense]
Color=%s
[Foreground]
Color=%s
[ForegroundFaint]
Color=%s
[ForegroundIntense]
Color=%s
[General]
Description=awesomesauce
Opacity=1
]],
            rgb_tuple(p.base), rgb_tuple(p.mantle), rgb_tuple(p.surface0),
            rgb_tuple(a.c0), rgb_tuple(p.mantle), rgb_tuple(a.c8),
            rgb_tuple(a.c1), rgb_tuple(a.c1), rgb_tuple(a.c9),
            rgb_tuple(a.c2), rgb_tuple(a.c2), rgb_tuple(a.c10),
            rgb_tuple(a.c3), rgb_tuple(a.c3), rgb_tuple(a.c11),
            rgb_tuple(a.c4), rgb_tuple(a.c4), rgb_tuple(a.c12),
            rgb_tuple(a.c5), rgb_tuple(a.c5), rgb_tuple(a.c13),
            rgb_tuple(a.c6), rgb_tuple(a.c6), rgb_tuple(a.c14),
            rgb_tuple(a.c7), rgb_tuple(p.overlay0), rgb_tuple(a.c15),
            rgb_tuple(p.text), rgb_tuple(p.subtext0), rgb_tuple(p.text)))

        -- 8. GTK 3 & GTK 4 / libadwaita
        write_sync(stage .. "gtk-colors.css", string.format([[/* Auto-generated by awesomesauce (colors.lua) */
@define-color accent_color %s;
@define-color accent_bg_color %s;
@define-color accent_fg_color %s;
@define-color destructive_color %s;
@define-color destructive_bg_color %s;
@define-color destructive_fg_color %s;
@define-color success_color %s;
@define-color success_bg_color %s;
@define-color success_fg_color %s;
@define-color warning_color %s;
@define-color warning_bg_color %s;
@define-color warning_fg_color %s;
@define-color error_color %s;
@define-color error_bg_color %s;
@define-color error_fg_color %s;
@define-color window_bg_color %s;
@define-color window_fg_color %s;
@define-color view_bg_color %s;
@define-color view_fg_color %s;
@define-color headerbar_bg_color %s;
@define-color headerbar_fg_color %s;
@define-color headerbar_border_color %s;
@define-color headerbar_backdrop_color @window_bg_color;
@define-color headerbar_shade_color rgba(0, 0, 0, 0.36);
@define-color card_bg_color %s;
@define-color card_fg_color %s;
@define-color card_shade_color rgba(0, 0, 0, 0.36);
@define-color dialog_bg_color %s;
@define-color dialog_fg_color %s;
@define-color popover_bg_color %s;
@define-color popover_fg_color %s;
@define-color sidebar_bg_color %s;
@define-color sidebar_fg_color %s;
@define-color sidebar_backdrop_color %s;
@define-color sidebar_shade_color rgba(0, 0, 0, 0.25);
@define-color shade_color rgba(0, 0, 0, 0.36);
@define-color scrollbar_outline_color rgba(0, 0, 0, 0.5);
@define-color theme_bg_color %s;
@define-color theme_fg_color %s;
@define-color theme_base_color %s;
@define-color theme_text_color %s;
@define-color theme_selected_bg_color %s;
@define-color theme_selected_fg_color %s;
@define-color insensitive_bg_color %s;
@define-color insensitive_fg_color %s;
@define-color borders %s;
]],
            p.accent, p.accent, p.on_accent,
            p.red, p.red, p.on_accent,
            p.green, p.green, p.on_accent,
            p.yellow, p.yellow, p.on_accent,
            p.red, p.red, p.on_accent,
            p.base, p.text,
            p.mantle, p.text,
            p.mantle, p.text, p.surface0,
            p.surface0, p.text,
            p.mantle, p.text,
            p.mantle, p.text,
            p.mantle, p.text, p.crust,
            p.base, p.text, p.mantle, p.text, p.accent, p.on_accent, p.surface0, p.overlay0, p.surface0))

        -- 9. qt5ct / qt6ct
        local qt_active = table.concat({
            p.text, p.surface0, p.surface1, p.surface0, p.crust, p.mantle, p.text, p.text,
            p.text, p.mantle, p.base, p.crust, p.accent, p.on_accent, p.accent, a.c5,
            bg2, p.text, p.mantle, p.text, p.subtext0,
        }, ", ")
        local qt_disabled = table.concat({
            p.overlay0, p.surface0, p.surface1, p.surface0, p.crust, p.mantle, p.overlay0, p.overlay0,
            p.overlay0, p.mantle, p.base, p.crust, p.surface1, p.subtext0, p.overlay0, p.overlay0,
            bg2, p.overlay0, p.mantle, p.overlay0, p.overlay0,
        }, ", ")
        write_sync(stage .. "qt.conf", string.format("[ColorScheme]\nactive_colors=%s\ndisabled_colors=%s\ninactive_colors=%s\n",
            qt_active, qt_disabled, qt_active))

        -- 10. btop
        write_sync(stage .. "btop.theme", string.format([[# Auto-generated by awesomesauce
theme[main_bg]="%s"
theme[main_fg]="%s"
theme[title]="%s"
theme[hi_fg]="%s"
theme[selected_bg]="%s"
theme[selected_fg]="%s"
theme[inactive_fg]="%s"
theme[graph_text]="%s"
theme[meter_bg]="%s"
theme[proc_misc]="%s"
theme[cpu_box]="%s"
theme[mem_box]="%s"
theme[net_box]="%s"
theme[proc_box]="%s"
theme[div_line]="%s"
theme[temp_start]="%s"
theme[temp_mid]="%s"
theme[temp_end]="%s"
theme[cpu_start]="%s"
theme[cpu_mid]="%s"
theme[cpu_end]="%s"
theme[free_start]="%s"
theme[free_mid]="%s"
theme[free_end]="%s"
theme[cached_start]="%s"
theme[cached_mid]="%s"
theme[cached_end]="%s"
theme[available_start]="%s"
theme[available_mid]="%s"
theme[available_end]="%s"
theme[used_start]="%s"
theme[used_mid]="%s"
theme[used_end]="%s"
theme[download_start]="%s"
theme[download_mid]="%s"
theme[download_end]="%s"
theme[upload_start]="%s"
theme[upload_mid]="%s"
theme[upload_end]="%s"
theme[process_start]="%s"
theme[process_mid]="%s"
theme[process_end]="%s"
]],
            p.base, p.text, p.text, p.accent, p.surface0, p.accent, p.overlay0, p.subtext0,
            p.surface0, p.accent, p.accent, p.green, p.yellow, p.red, p.surface1,
            p.green, p.yellow, p.red,
            p.green, p.yellow, p.red,
            p.green, a.c6, p.accent,
            a.c6, p.accent, p.yellow,
            p.yellow, a.c5, p.red,
            p.green, p.yellow, p.red,
            p.accent, a.c6, p.green,
            p.yellow, a.c5, p.red,
            p.accent, a.c6, p.red))

        -- 11. Cava standalone theme
        write_sync(stage .. "cava-theme", string.format([=[[color]
background = '%s'
foreground = '%s'
gradient = 1
gradient_color_1 = '%s'
gradient_color_2 = '%s'
gradient_color_3 = '%s'
]=], p.base, p.accent, mix_hex(p.accent, p.base, 0.2), p.accent, a.c6))

        -- 12. Zathura
        write_sync(stage .. "zathura", string.format([[# Auto-generated by awesomesauce
set default-bg                  "%s"
set default-fg                  "%s"
set statusbar-bg                "%s"
set statusbar-fg                "%s"
set inputbar-bg                 "%s"
set inputbar-fg                 "%s"
set notification-bg             "%s"
set notification-fg             "%s"
set notification-error-bg       "%s"
set notification-error-fg       "%s"
set notification-warning-bg     "%s"
set notification-warning-fg     "%s"
set highlight-color             "%s"
set highlight-active-color      "%s"
set completion-bg               "%s"
set completion-fg               "%s"
set completion-highlight-bg     "%s"
set completion-highlight-fg     "%s"
set recolor-lightcolor          "%s"
set recolor-darkcolor           "%s"
]],
            p.base, p.text, p.mantle, p.text, p.surface0, p.text,
            p.mantle, p.text, p.red, p.on_accent, p.yellow, p.on_accent,
            accent_soft, p.accent, p.mantle, p.text, p.accent, p.on_accent,
            p.base, p.text))

        -- 13. Fuzzel
        write_sync(stage .. "fuzzel.ini", string.format([[# Auto-generated by awesomesauce
[colors]
background=%sdd
text=%sff
match=%sff
selection=%sff
selection-text=%sff
selection-match=%sff
border=%sff
]], p.base:sub(2), p.text:sub(2), p.accent:sub(2), p.surface0:sub(2), p.text:sub(2), p.accent:sub(2), p.accent:sub(2)))

        -- 14. Tmux
        write_sync(cache_awm .. "tmux-colors.conf", string.format([[# Auto-generated by awesomesauce
set -g status-style "bg=%s,fg=%s"
set -g pane-border-style "fg=%s"
set -g pane-active-border-style "fg=%s"
set -g message-style "bg=%s,fg=%s"
set -g mode-style "bg=%s,fg=%s"
setw -g window-status-style "fg=%s,bg=%s"
setw -g window-status-current-style "fg=%s,bg=%s,bold"
]], p.mantle, p.text, p.surface0, p.accent, p.surface0, p.accent, p.accent, p.on_accent, p.subtext0, p.mantle, p.on_accent, p.accent))

        -- 15. Neovim
        local nvim_lua = string.format([[-- Auto-generated by awesomesauce
return {
    crust = %q, mantle = %q, base = %q,
    surface0 = %q, surface1 = %q, text = %q,
    subtext0 = %q, overlay0 = %q, accent = %q,
    on_accent = %q, red = %q, green = %q, yellow = %q,
    cyan = %q, magenta = %q,
}
]], p.crust, p.mantle, p.base, p.surface0, p.surface1, p.text, p.subtext0, p.overlay0, p.accent, p.on_accent, p.red, p.green, p.yellow, a.c6, a.c5)
        write_sync(cache_awm .. "nvim-colors.lua", nvim_lua)

        -- 16. Starship palette snippet
        write_sync(cache_awm .. "starship-palette.toml", string.format([[# Copy/reference inside ~/.config/starship.toml
[palettes.awesomesauce]
crust = "%s"
mantle = "%s"
base = "%s"
surface0 = "%s"
surface1 = "%s"
text = "%s"
subtext0 = "%s"
overlay0 = "%s"
accent = "%s"
on_accent = "%s"
red = "%s"
green = "%s"
yellow = "%s"
cyan = "%s"
magenta = "%s"
]], p.crust, p.mantle, p.base, p.surface0, p.surface1, p.text, p.subtext0, p.overlay0, p.accent, p.on_accent, p.red, p.green, p.yellow, a.c6, a.c5))

        -- 17. Discord / Vesktop / Vencord theme CSS
        write_sync(stage .. "discord.theme.css", string.format([[/**
 * @name awesomesauce
 * @description Auto-generated Catppuccin / Material You palette from AwesomeWM
 * @author awesomesauce
 * @version 1.0
 */
:root, .theme-dark {
  --background-primary: %s !important;
  --background-secondary: %s !important;
  --background-secondary-alt: %s !important;
  --background-tertiary: %s !important;
  --background-floating: %s !important;
  --background-modifier-hover: %s !important;
  --background-modifier-active: %s !important;
  --background-modifier-selected: %s !important;
  --text-normal: %s !important;
  --text-muted: %s !important;
  --header-primary: %s !important;
  --header-secondary: %s !important;
  --interactive-normal: %s !important;
  --interactive-hover: %s !important;
  --interactive-active: %s !important;
  --brand-experiment: %s !important;
  --brand-500: %s !important;
  --brand-560: %s !important;
  --channeltextarea-background: %s !important;
}
]],
            p.base, p.mantle, p.crust, p.crust, p.mantle,
            p.surface0, p.surface1, p.surface0,
            p.text, p.subtext0, p.text, p.subtext0,
            p.subtext0, p.text, p.accent,
            p.accent, p.accent, mix_hex(p.accent, p.base, 0.2), p.surface0))

        -- 18. Xresources (xterm, urxvt, nsxiv/sxiv, dmenu, st)
        write_sync(cache_awm .. "Xresources", string.format([[! Auto-generated by awesomesauce
*.foreground:  %s
*.background:  %s
*.cursorColor: %s
*.color0:      %s
*.color1:      %s
*.color2:      %s
*.color3:      %s
*.color4:      %s
*.color5:      %s
*.color6:      %s
*.color7:      %s
*.color8:      %s
*.color9:      %s
*.color10:     %s
*.color11:     %s
*.color12:     %s
*.color13:     %s
*.color14:     %s
*.color15:     %s
]], p.text, p.base, p.accent,
            a.c0, a.c1, a.c2, a.c3, a.c4, a.c5, a.c6, a.c7,
            a.c8, a.c9, a.c10, a.c11, a.c12, a.c13, a.c14, a.c15))

        -- 19. KDE kdeglobals values helper args
        local kde_args = table.concat({
            rgb_tuple(p.base), rgb_tuple(p.mantle), rgb_tuple(p.surface0), rgb_tuple(p.surface1),
            rgb_tuple(p.text), rgb_tuple(p.subtext0), rgb_tuple(p.overlay0), rgb_tuple(p.accent),
            rgb_tuple(p.on_accent), rgb_tuple(p.red), rgb_tuple(p.green), rgb_tuple(p.yellow),
        }, ":")

        -- Distribute staged themes cleanly to detected/installed apps and reload live ones
        local apply_script = [=[
set -u
AWM_CACHE="$1"
STAGE="$AWM_CACHE/stage"
KDE_VALS="$2"
CFG="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
WAL="${XDG_CACHE_HOME:-$HOME/.cache}/wal"

has() { command -v "$1" >/dev/null 2>&1; }

# Ensure a line exists in a config file without clobbering user content
ensure_line_bottom() {
  file="$1"; line="$2"
  mkdir -p "$(dirname "$file")"
  touch "$file"
  grep -qF "$line" "$file" || printf '\n%s\n' "$line" >> "$file"
}
ensure_line_top() {
  file="$1"; line="$2"
  mkdir -p "$(dirname "$file")"
  if [ ! -f "$file" ]; then
    printf '%s\n' "$line" > "$file"
  elif ! grep -qF "$line" "$file"; then
    tmp=$(mktemp)
    { printf '%s\n' "$line"; cat "$file"; } > "$tmp" && mv "$tmp" "$file"
  fi
}

# Pywal cache (Pywalfox, Spicetify, VS Code Wal, etc.)
mkdir -p "$WAL"
cp "$STAGE/wal-colors" "$WAL/colors"
cp "$AWM_CACHE/colors.json" "$WAL/colors.json"
cp "$AWM_CACHE/colors.css" "$WAL/colors.css"
cp "$AWM_CACHE/colors.sh" "$WAL/colors.sh"

# Kitty + live reload
if has kitty || [ -d "$CFG/kitty" ]; then
  mkdir -p "$CFG/kitty/themes"
  cp "$STAGE/kitty.conf" "$CFG/kitty/awesomesauce.conf"
  cp "$STAGE/kitty.conf" "$CFG/kitty/themes/awesomesauce.conf"
  ensure_line_bottom "$CFG/kitty/kitty.conf" "include awesomesauce.conf"
  pkill -USR1 -u "$USER" kitty 2>/dev/null || true
fi

# Alacritty
if has alacritty || [ -d "$CFG/alacritty" ]; then
  mkdir -p "$CFG/alacritty"
  cp "$STAGE/alacritty.toml" "$CFG/alacritty/awesomesauce.toml"
  if [ -f "$CFG/alacritty/alacritty.toml" ] && ! grep -qF "awesomesauce.toml" "$CFG/alacritty/alacritty.toml"; then
    if grep -q '^\[general\]' "$CFG/alacritty/alacritty.toml"; then
      if has python3; then
        python3 - "$CFG/alacritty/alacritty.toml" <<'PY'
import sys, re
p = sys.argv[1]
s = open(p).read()
if "import" not in s.split("[general]", 1)[1].split("\n[", 1)[0]:
    s = re.sub(r'^(\[general\][^\S\n]*\r?\n)', r'\1import = ["~/.config/alacritty/awesomesauce.toml"]\n', s, count=1, flags=re.M)
    open(p, "w").write(s)
PY
      fi
    else
      printf '\n[general]\nimport = ["~/.config/alacritty/awesomesauce.toml"]\n' >> "$CFG/alacritty/alacritty.toml"
    fi
  fi
fi

# Foot
if has foot || [ -d "$CFG/foot" ]; then
  mkdir -p "$CFG/foot"
  cp "$STAGE/foot.ini" "$CFG/foot/awesomesauce.ini"
  if [ -f "$CFG/foot/foot.ini" ]; then
    ensure_line_bottom "$CFG/foot/foot.ini" "include=~/.config/foot/awesomesauce.ini"
  fi
fi

# Ghostty + live reload
if has ghostty || [ -d "$CFG/ghostty" ]; then
  mkdir -p "$CFG/ghostty/themes"
  cp "$STAGE/ghostty" "$CFG/ghostty/themes/awesomesauce"
  if [ -f "$CFG/ghostty/config" ] && ! grep -q '^theme[[:space:]]*=' "$CFG/ghostty/config"; then
    ensure_line_bottom "$CFG/ghostty/config" "theme = awesomesauce"
  fi
  pkill -USR2 -u "$USER" ghostty 2>/dev/null || true
fi

# WezTerm
if has wezterm || [ -d "$CFG/wezterm" ]; then
  mkdir -p "$CFG/wezterm/colors"
  cp "$STAGE/wezterm.toml" "$CFG/wezterm/colors/awesomesauce.toml"
fi

# Konsole
if has konsole || [ -d "$DATA/konsole" ]; then
  mkdir -p "$DATA/konsole"
  cp "$STAGE/konsole.colorscheme" "$DATA/konsole/awesomesauce.colorscheme"
fi

# GTK 3 & GTK 4
for v in gtk-3.0 gtk-4.0; do
  mkdir -p "$CFG/$v"
  cp "$STAGE/gtk-colors.css" "$CFG/$v/awesomesauce-colors.css"
  ensure_line_top "$CFG/$v/gtk.css" "@import 'awesomesauce-colors.css';"
done
if has gsettings; then
  gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' 2>/dev/null || true
fi

# Qt5ct & Qt6ct
for q in qt5ct qt6ct; do
  if has "$q" || [ -d "$CFG/$q" ]; then
    mkdir -p "$CFG/$q/colors"
    cp "$STAGE/qt.conf" "$CFG/$q/colors/awesomesauce.conf"
    if [ -f "$CFG/$q/$q.conf" ] && has python3; then
      python3 - "$CFG/$q/$q.conf" "$CFG/$q/colors/awesomesauce.conf" <<'PY'
import sys, re
p, col = sys.argv[1], sys.argv[2]
s = open(p).read()
if "[Appearance]" in s:
    s = re.sub(r'(?m)^color_scheme_path=.*$', f'color_scheme_path={col}', s)
    if "color_scheme_path=" not in s:
        s = re.sub(r'^(\[Appearance\][^\S\n]*\r?\n)', rf'\1color_scheme_path={col}\n', s, count=1, flags=re.M)
    s = re.sub(r'(?m)^custom_palette=.*$', 'custom_palette=true', s)
    if "custom_palette=" not in s:
        s = re.sub(r'^(\[Appearance\][^\S\n]*\r?\n)', r'\1custom_palette=true\n', s, count=1, flags=re.M)
    open(p, "w").write(s)
PY
    fi
  fi
done

# KDE / Dolphin kdeglobals
if (has dolphin || [ -f "$CFG/kdeglobals" ]) && has python3; then
  python3 - "$CFG/kdeglobals" "$KDE_VALS" <<'PY'
import sys, configparser, os
path, raw = sys.argv[1], sys.argv[2]
base, mantle, surf0, surf1, text, sub0, ov0, acc, on_acc, red, green, yellow = raw.split(":")
cp = configparser.RawConfigParser()
cp.optionxform = str
if os.path.exists(path):
    cp.read(path)
sections = {
    "Colors:Window": {
        "BackgroundNormal": base, "BackgroundAlternate": mantle,
        "ForegroundNormal": text, "ForegroundInactive": sub0,
        "ForegroundActive": acc, "ForegroundLink": acc,
        "ForegroundNegative": red, "ForegroundNeutral": yellow, "ForegroundPositive": green,
        "DecorationFocus": acc, "DecorationHover": acc,
    },
    "Colors:View": {
        "BackgroundNormal": mantle, "BackgroundAlternate": base,
        "ForegroundNormal": text, "ForegroundInactive": sub0,
        "ForegroundActive": acc, "ForegroundLink": acc,
        "ForegroundNegative": red, "ForegroundNeutral": yellow, "ForegroundPositive": green,
        "DecorationFocus": acc, "DecorationHover": acc,
    },
    "Colors:Button": {
        "BackgroundNormal": surf0, "BackgroundAlternate": surf1,
        "ForegroundNormal": text, "ForegroundInactive": sub0,
        "ForegroundActive": acc, "DecorationFocus": acc, "DecorationHover": acc,
    },
    "Colors:Selection": {
        "BackgroundNormal": acc, "BackgroundAlternate": acc,
        "ForegroundNormal": on_acc, "ForegroundInactive": on_acc,
        "ForegroundActive": on_acc, "DecorationFocus": acc, "DecorationHover": acc,
    },
    "Colors:Tooltip": {
        "BackgroundNormal": mantle, "BackgroundAlternate": base,
        "ForegroundNormal": text, "ForegroundInactive": sub0,
        "DecorationFocus": acc, "DecorationHover": acc,
    },
    "Colors:Header": {
        "BackgroundNormal": mantle, "BackgroundAlternate": base,
        "ForegroundNormal": text, "ForegroundInactive": sub0,
    },
    "General": {"ColorScheme": "awesomesauce"},
}
for sec, vals in sections.items():
    if not cp.has_section(sec):
        cp.add_section(sec)
    for k, v in vals.items():
        cp.set(sec, k, v)
os.makedirs(os.path.dirname(path), exist_ok=True)
with open(path, "w") as f:
    cp.write(f, space_around_delimiters=False)
PY
fi

# btop
if has btop || [ -d "$CFG/btop" ]; then
  mkdir -p "$CFG/btop/themes"
  cp "$STAGE/btop.theme" "$CFG/btop/themes/awesomesauce.theme"
  if [ -f "$CFG/btop/btop.conf" ]; then
    if grep -q '^color_theme' "$CFG/btop/btop.conf"; then
      sed -i 's|^color_theme.*|color_theme = "awesomesauce"|' "$CFG/btop/btop.conf"
    else
      printf '\ncolor_theme = "awesomesauce"\n' >> "$CFG/btop/btop.conf"
    fi
  fi
fi

# Cava
if has cava || [ -d "$CFG/cava" ]; then
  mkdir -p "$CFG/cava/themes"
  cp "$STAGE/cava-theme" "$CFG/cava/themes/awesomesauce"
  if [ -f "$CFG/cava/config" ] && has python3; then
    python3 - "$CFG/cava/config" <<'PY'
import sys, re
p = sys.argv[1]
s = open(p).read()
if "[color]" in s:
    body = s.split("[color]", 1)[1].split("\n[", 1)[0]
    if re.search(r'(?m)^[;#]?\s*theme\s*=', body):
        new_body = re.sub(r'(?m)^[;#]?\s*theme\s*=.*$', "theme = 'awesomesauce'", body, count=1)
        s = s.replace(body, new_body, 1)
    else:
        s = re.sub(r'^(\[color\][^\S\n]*\r?\n)', r"\1theme = 'awesomesauce'\n", s, count=1, flags=re.M)
else:
    s += "\n[color]\ntheme = 'awesomesauce'\n"
open(p, "w").write(s)
PY
  fi
  pkill -USR1 -u "$USER" cava 2>/dev/null || true
fi

# Zathura
if has zathura || [ -d "$CFG/zathura" ]; then
  mkdir -p "$CFG/zathura"
  cp "$STAGE/zathura" "$CFG/zathura/awesomesauce-colors"
  if [ -f "$CFG/zathura/zathurarc" ]; then
    ensure_line_bottom "$CFG/zathura/zathurarc" "include awesomesauce-colors"
  fi
fi

# Fuzzel (top-level include= only if fuzzel.ini does not already define [colors])
if has fuzzel || [ -d "$CFG/fuzzel" ]; then
  mkdir -p "$CFG/fuzzel"
  cp "$STAGE/fuzzel.ini" "$CFG/fuzzel/awesomesauce.ini"
  if [ -f "$CFG/fuzzel/fuzzel.ini" ] && ! grep -q '^\[colors\]' "$CFG/fuzzel/fuzzel.ini"; then
    ensure_line_top "$CFG/fuzzel/fuzzel.ini" "include=~/.config/fuzzel/awesomesauce.ini"
  fi
fi

# Xresources live merge
if has xrdb && [ -n "${DISPLAY:-}" ]; then
  xrdb -merge "$AWM_CACHE/Xresources" 2>/dev/null || true
fi

# Tmux live reload
if has tmux && tmux info >/dev/null 2>&1; then
  tmux source-file "$AWM_CACHE/tmux-colors.conf" 2>/dev/null || true
fi

# Neovim lua module
if [ -d "$CFG/nvim/lua" ]; then
  cp "$AWM_CACHE/nvim-colors.lua" "$CFG/nvim/lua/awesomesauce_colors.lua"
fi

# Discord / Vesktop / Vencord / Equicord
for dc in "$CFG/vesktop" "$CFG/Vencord" "$CFG/equicord" "$CFG/BetterDiscord"; do
  if [ -d "$dc" ]; then
    mkdir -p "$dc/themes"
    cp "$STAGE/discord.theme.css" "$dc/themes/awesomesauce.theme.css"
  fi
done

# Zen Browser & Firefox chrome CSS + Pywalfox
for prof in "$HOME/.zen"/*/chrome "$HOME/.mozilla/firefox"/*/chrome; do
  if [ -d "$prof" ]; then
    cp "$AWM_CACHE/colors.css" "$prof/awesomesauce-colors.css"
  fi
done
if has pywalfox; then
  pywalfox update 2>/dev/null || true
fi
]=]
        awful.spawn.easy_async({ "sh", "-c", apply_script, "sh", cache_awm, kde_args }, function() end)
        return false
    end)
end

return M
