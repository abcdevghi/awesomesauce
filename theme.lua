-- Catppuccin Mocha
local gears = require("gears")
local theme = {}

theme.font = "JetBrainsMono Nerd Font 10"
theme.ui_opacity = 0.5      -- bar background opacity (text stays solid)
theme.popup_opacity = 0.5   -- popups, toasts, tooltips and menus: a little more see-through
local BAR_A = string.format("%02x", math.floor(255 * theme.ui_opacity + 0.5))
local ACC_A = "ff" -- accent fills are opaque
-- Proportional font for names, titles and labels (falls back to the Nerd Font for icons)
theme.font_text = "Space Grotesk, JetBrainsMono Nerd Font 10.5"
theme.tooltip_font = theme.font_text
theme.menu_font = theme.font_text

local pal = require("colors").palette() -- Catppuccin Mocha or Material You
local base, mantle, crust = pal.base, pal.mantle, pal.crust
local surface0, surface1 = pal.surface0, pal.surface1
local text, subtext0, overlay0 = pal.text, pal.subtext0, pal.overlay0
local sapphire, red = pal.accent, pal.red

theme.bg_normal   = base
theme.fg_normal   = text
theme.bg_focus    = sapphire
theme.fg_focus    = pal.on_accent
theme.bg_urgent   = red
theme.fg_urgent   = crust
theme.bg_minimize = surface0
theme.fg_minimize = subtext0
theme.bg_systray  = crust -- opaque: the tray is an X child window and cannot be translucent (alpha 0 draws black). Tune to match the bar
theme.systray_icon_spacing = 6

-- i3: default_border pixel 0, no gaps
theme.useless_gap   = 5
theme.border_width  = 1  -- Windows 11 style 1 px outline
theme.border_normal = surface0 -- unfocused: very subtle
theme.border_focus  = overlay0 -- focused: a bit brighter (use sapphire for an accent outline)
theme.border_marked = red

-- Taglist (matches i3 bar workspace colours)
theme.taglist_bg_focus    = "#00000000"
theme.pill_occupied = surface0 -- base colour of workspaces that have windows (drawn by the pill)
theme.taglist_fg_focus    = pal.on_accent
theme.taglist_bg_occupied = "#00000000"
theme.taglist_fg_occupied = text
theme.taglist_bg_empty    = "#00000000"
theme.taglist_fg_empty    = subtext0
theme.taglist_bg_urgent   = "#00000000"
theme.taglist_fg_urgent   = crust

theme.hotkeys_bg                 = mantle
theme.hotkeys_fg                 = text
theme.hotkeys_border_color       = sapphire
theme.hotkeys_border_width       = 0
theme.hotkeys_modifiers_fg       = sapphire
theme.hotkeys_font               = theme.font
theme.hotkeys_description_font   = theme.font
theme.hotkeys_group_margin       = 12

theme.separator_color = overlay0
theme.surface0 = surface0
theme.surface1 = surface1
theme.mantle   = mantle

-- Tasklist (focused window highlighted subtly, bar stays calm)
theme.tasklist_bg_focus    = surface0 .. BAR_A
theme.tasklist_fg_focus    = text
theme.tasklist_bg_normal   = base .. BAR_A
theme.tasklist_fg_normal   = subtext0
theme.tasklist_bg_minimize = base .. BAR_A
theme.tasklist_fg_minimize = overlay0
theme.tasklist_bg_urgent   = red .. BAR_A
theme.tasklist_fg_urgent   = crust

-- awful.menu
theme.menu_height       = 24
theme.menu_width        = 240
theme.menu_bg_normal    = mantle .. string.format("%02x", math.floor(255 * theme.popup_opacity + 0.5))
theme.menu_fg_normal    = text
theme.menu_bg_focus     = sapphire .. ACC_A
theme.menu_fg_focus     = pal.on_accent
theme.menu_border_width = 0
theme.menu_border_color = sapphire

-- awful.tooltip
theme.tooltip_bg           = mantle .. string.format("%02x", math.floor(255 * theme.popup_opacity + 0.5))
theme.tooltip_fg           = text
theme.tooltip_border_color = sapphire
theme.tooltip_border_width = 0

-- Popups (graphs, volume, notifications, calendar)
theme.popup_bg     = mantle
theme.popup_fg     = text
theme.popup_border = sapphire
theme.popup_row    = base
theme.popup_hover  = surface0
theme.popup_hover2 = surface1
theme.popup_dim    = subtext0
theme.popup_accent = sapphire
theme.graph_a      = sapphire
theme.graph_b      = red
theme.graph_c      = pal.green

-- Notification toasts (naughty)
theme.notification_font         = theme.font_text
theme.notification_bg           = mantle .. string.format("%02x", math.floor(255 * theme.popup_opacity + 0.5))
theme.notification_fg           = text
theme.notification_border_color = sapphire
theme.notification_border_width = 0
theme.notification_margin       = 10
theme.notification_max_width    = 420
theme.notification_icon_size    = 48
theme.notification_shape        = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 12) end

-- Floating bar, rounded corners, zebra blocks
theme.window_gap          = 4       -- between tiled windows
theme.edge_gap            = 5       -- windows to screen edges
theme.bar_gap             = 0       -- 0 = flush bar; >0 floats it
theme.bar_radius          = 10
theme.window_radius       = 10
theme.window_shape_native = false   -- rounding is done by picom (corner-radius); true = hard-edged X11 shape
theme.zebra_a             = pal.zebra_a
theme.zebra_b             = pal.zebra_b
theme.warn                = pal.yellow
theme.corner_color        = "#000000" -- fake bottom screen corners

return theme
