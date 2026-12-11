-- Smart auto-floating rules for app-spawned popups, portals, PiP, and dialogs.
local awful = require("awful")
local beautiful = require("beautiful")

local POPUP_TYPES = {
    dialog = true, utility = true, splash = true, toolbar = true,
    notification = true, dropdown_menu = true, popup_menu = true, tooltip = true,
}

local POPUP_ROLES = {
    "pop-up", "task_dialog", "gtkfilechooserdialog", "bubble", "preferences", "about",
}

local POPUP_CLASSES = {
    "pavucontrol", "nitrogen", "arandr", "blueman-manager", "nm-connection-editor",
    "fcitx5-config-qt", "rofimoji", "gpick", "xarchiver", "zenity", "yad",
    "xdg-desktop-portal", "polkit", "gnome-authentication-agent", "lxqt-policykit",
    "pinentry",
}

local POPUP_TITLES = {
    "picture-in-picture", "picture in picture", "extension:", "sign in -",
    "save file", "open file", "choose file", "select file", "select folder",
}

local function matches_any(haystack, needles)
    if not haystack or haystack == "" then return false end
    local low = haystack:lower()
    for _, n in ipairs(needles) do
        if low:find(n, 1, true) then return true end
    end
    return false
end

local function is_fixed_or_dialog_sized(c)
    local sh = c.size_hints
    if not sh then return false end
    if sh.min_width and sh.max_width and sh.min_width > 0 and sh.min_width == sh.max_width then
        return true
    end
    if sh.min_height and sh.max_height and sh.min_height > 0 and sh.min_height == sh.max_height then
        return true
    end
    if sh.max_width and sh.max_height and sh.max_width > 0 and sh.max_height > 0 then
        local wa = c.screen and c.screen.workarea
        if wa and sh.max_width < math.floor(wa.width * 0.72) and sh.max_height < math.floor(wa.height * 0.85) then
            return true
        end
    end
    return false
end

local function should_auto_float(c)
    if not c or not c.valid or c._user_tiled or c.fullscreen then return false end
    local cls = (c.class or ""):lower()
    if cls == "kitty" or cls == "alacritty" or cls == "wezterm" or cls == "foot" then
        return false
    end
    if c.transient_for ~= nil or c.modal then return true end
    if POPUP_TYPES[c.type or ""] then return true end
    if matches_any(c.role, POPUP_ROLES) then return true end
    if matches_any(c.class, POPUP_CLASSES) or matches_any(c.instance, POPUP_CLASSES) then return true end
    if matches_any(c.name, POPUP_TITLES) then return true end
    if is_fixed_or_dialog_sized(c) then return true end
    return false
end

local function place_popup(c)
    if not c or not c.valid or c.fullscreen then return end
    local wa = (c.screen or awful.screen.focused()).workarea
    local g = c:geometry()
    local max_w = math.floor(wa.width * 0.88)
    local max_h = math.floor(wa.height * 0.88)
    if g.width > max_w or g.height > max_h then
        c:geometry({
            width = math.min(g.width, max_w),
            height = math.min(g.height, max_h),
        })
    end
    local parent = c.transient_for
    if parent and parent.valid and parent.screen == c.screen then
        awful.placement.centered(c, { parent = parent, honor_workarea = true })
    else
        awful.placement.centered(c, { honor_workarea = true })
    end
    awful.placement.no_offscreen(c, { honor_workarea = true })
    c._float_geom = c:geometry()
end

local function check_late_popup(c)
    if not c or not c.valid or c.floating or c._user_tiled then return end
    if should_auto_float(c) then
        c.floating = true
        c._auto_floated = true
        place_popup(c)
        c:raise()
    end
end

client.connect_signal("property::transient_for", check_late_popup)
client.connect_signal("property::size_hints", check_late_popup)

return function(clientkeys, clientbuttons)
    return {
        -- Defaults for every window
        { rule = {},
          properties = {
              border_width = beautiful.border_width,
              border_color = beautiful.border_normal,
              focus = awful.client.focus.filter,
              raise = true,
              keys = clientkeys,
              buttons = clientbuttons,
              screen = awful.screen.preferred,
              placement = awful.placement.no_overlap + awful.placement.no_offscreen,
              size_hints_honor = false, -- no gaps around terminals in tiled layouts
              maximized = false, maximized_horizontal = false, maximized_vertical = false,
          },
          callback = function(c)
              if should_auto_float(c) then
                  c.floating = true
                  c._auto_floated = true
                  place_popup(c)
              end
          end },

        -- Floating utilities and dialogs
        { rule_any = {
              class = { "Pavucontrol", "pavucontrol", "Nitrogen", "Arandr", "Blueman-manager",
                        "Fcitx5-config-qt", "fcitx5-config-qt", "Rofimoji", "Gpick", "Xarchiver" },
              instance = { "pinentry" },
              type = { "dialog", "utility", "splash", "toolbar" },
              role = { "pop-up", "task_dialog", "GtkFileChooserDialog" },
          },
          properties = { floating = true },
          callback = function(c)
              c._auto_floated = true
              place_popup(c)
          end },

        -- kitty always tiles (never starts maximized or fullscreen)
        { rule = { class = "kitty" },
          properties = { floating = false, maximized = false, fullscreen = false } },

        -- Scratchpad terminal (Mod+grave)
        { rule_any = { class = { "scratch" }, instance = { "scratch" } },
          properties = { floating = true, sticky = true, ontop = true, skip_taskbar = true },
          callback = function(c)
              local wa = c.screen.workarea
              c:geometry({ width = math.floor(wa.width * 0.6), height = math.floor(wa.height * 0.6) })
              awful.placement.centered(c, { honor_workarea = true })
          end },

        -- Floating terminal (Mod+Shift+Return)
        { rule_any = { class = { "float_term" }, instance = { "float_term" } },
          properties = { floating = true },
          callback = function(c)
              local wa = c.screen.workarea
              c:geometry({ width = math.floor(wa.width * 0.55), height = math.floor(wa.height * 0.55) })
              awful.placement.centered(c, { honor_workarea = true })
          end },
    }
end
