-- Terminal window swallowing:
-- When a tiled terminal spawns a tiled GUI child (mpv, zathura, sxiv, etc.),
-- hide the terminal and place the child in its exact tiled slot until exit.
local awful = require("awful")
local gears = require("gears")
local dwindle = require("dwindle")

local TERMINALS = {
    kitty = true,
    alacritty = true,
    wezterm = true,
    foot = true,
    xterm = true,
    urxvt = true,
    ["st-256color"] = true,
    ["gnome-terminal"] = true,
}

local swallowed_by = setmetatable({}, { __mode = "k" }) -- child client -> parent terminal client

local function is_terminal(c)
    local cls = (c.class or ""):lower()
    local inst = (c.instance or ""):lower()
    if inst == "scratch" or inst == "float_term" or cls == "scratch" or cls == "float_term" then
        return false
    end
    return TERMINALS[cls] == true or TERMINALS[inst] == true
end

local function ppid_of(pid)
    local f = io.open("/proc/" .. tostring(pid) .. "/stat", "r")
    if not f then return nil end
    local line = f:read("*l")
    f:close()
    if not line then return nil end
    return tonumber(line:match("^%d+%s+%b()%s+%S+%s+(%d+)"))
end

local function find_swallow_parent(c)
    if not c or not c.valid or not c.pid then return nil end
    local by_pid = {}
    local tag = c.first_tag or (c.screen and c.screen.selected_tag)
    for _, cl in ipairs(client.get()) do
        if cl ~= c and cl.valid and not cl.hidden and not cl.minimized and not cl.floating
            and cl.screen == c.screen and is_terminal(cl) and cl.pid
            and (not tag or cl.first_tag == tag) then
            by_pid[cl.pid] = cl
        end
    end
    if not next(by_pid) then return nil end

    local cur = ppid_of(c.pid)
    for _ = 1, 16 do
        if not cur or cur <= 1 then break end
        if by_pid[cur] then return by_pid[cur] end
        cur = ppid_of(cur)
    end
    return nil
end

client.connect_signal("manage", function(c)
    if awesome.startup or not c or not c.valid then return end
    if is_terminal(c) then return end
    gears.timer.delayed_call(function()
        if not c.valid or c.floating or c._auto_floated or c.transient_for then return end
        local parent = find_swallow_parent(c)
        if not parent or not parent.valid or parent.hidden then return end
        swallowed_by[c] = parent
        c:swap(parent)
        if awful.layout.get(parent.screen) == dwindle then
            dwindle.replace(parent, c)
        end
        parent.hidden = true
        parent.skip_taskbar = true
        client.focus = c
        c:raise()
    end)
end)

client.connect_signal("unmanage", function(c)
    local parent = swallowed_by[c]
    if not parent then return end
    swallowed_by[c] = nil
    if parent.valid then
        if awful.layout.get(parent.screen) == dwindle then
            dwindle.replace(c, parent)
        end
        parent.hidden = false
        parent.skip_taskbar = false
        client.focus = parent
        parent:raise()
    end
end)
