local awful = require("awful")
local beautiful = require("beautiful")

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
          } },

        -- Floating utilities and dialogs
        { rule_any = {
              class = { "Pavucontrol", "pavucontrol", "Nitrogen", "Arandr", "Blueman-manager",
                        "Fcitx5-config-qt", "fcitx5-config-qt", "Rofimoji", "Gpick", "Xarchiver" },
              instance = { "pinentry" },
              type = { "dialog", "utility", "splash" },
              role = { "pop-up", "task_dialog" },
          },
          properties = { floating = true } },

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
