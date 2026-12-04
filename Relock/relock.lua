_addon.name     = 'relock'
_addon.author   = 'Psyn'
_addon.version  = '1.2.0'
_addon.command  = 'relock'

require('luau')
local config = require('config')

local defaults = {
    set = 1,
    interval = 2,
    enabled = true
}

local settings = config.load(defaults)
local last_check = 0
local is_naked = false

local function chat(msg, col)
    windower.add_to_chat(col or 207, '[relock] ' .. msg)
end

-- Remember a set as this character's default
local function remember_set(n)
    if n and n >= 1 and n <= 200 and n ~= settings.set then
        settings.set = n
        config.save(settings)
    end
end

-- Single path for every lockstyle send.
-- force = true for manual/IPC commands (ignores the auto toggle).
local function apply_lockstyle(custom_set, force, delay)
    if not force and not settings.enabled then return end

    local info = windower.ffxi.get_info()
    local player = windower.ffxi.get_player()
    if not info.logged_in or not player or player.status == 2 or player.status == 3 then
        return
    end

    if custom_set then remember_set(custom_set) end
    local set_to_use = settings.set

    local prefix = delay and ('@wait ' .. delay .. '; ') or ''
    windower.send_command(prefix .. 'input /lockstyleset ' .. tostring(set_to_use))
    chat('Lockstyle set ' .. set_to_use)
end

-- Check equipment state (empty main = stripped)
local function check_equipment()
    local items = windower.ffxi.get_items()
    if not items or not items.equipment then return end

    local stripped = items.equipment.main == 0

    if stripped and not is_naked then
        is_naked = true
    elseif not stripped and is_naked then
        is_naked = false
        apply_lockstyle(nil, false, 1.5)
    end
end

-- 1. Pulse check
windower.register_event('prerender', function()
    local now = os.clock()
    if now - last_check >= settings.interval then
        last_check = now
        check_equipment()
    end
end)

-- 2. Job change
windower.register_event('job change', function()
    apply_lockstyle(nil, false, 3)
end)

-- 3. IPC listener (other clients on this PC)
windower.register_event('ipc message', function(msg)
    local args = msg:split(' ')
    if not args[1] or args[1]:lower() ~= 'relock' then return end

    local action = args[2] and args[2]:lower() or ''
    if action == 'now' then
        apply_lockstyle(nil, true)
    elseif action == 'set' then
        local n = tonumber(args[3])
        if n then apply_lockstyle(n, true) end
    end
end)

-- 4. Commands
windower.register_event('addon command', function(cmd, ...)
    local args = {...}
    cmd = cmd and cmd:lower() or 'help'

    if cmd == 'all' or cmd == 'others' then
        local sub_cmd = args[1] and args[1]:lower() or 'now'
        local n = tonumber(args[2])

        if sub_cmd == 'set' and not (n and n >= 1 and n <= 200) then
            chat('Usage: //relock ' .. cmd .. ' set <1-200>', 123)
            return
        end

        local payload = 'relock ' .. sub_cmd .. (n and (' ' .. n) or '')
        windower.send_ipc_message(payload)

        if cmd == 'all' then
            apply_lockstyle(sub_cmd == 'set' and n or nil, true)
        end
        chat('Sent to ' .. (cmd == 'all' and 'all clients' or 'other clients') .. ': ' .. sub_cmd .. (n and (' ' .. n) or ''))

    elseif cmd == 'set' then
        local n = tonumber(args[1])
        if n and n >= 1 and n <= 200 then
            remember_set(n)
            chat('Default set saved: ' .. n)
        else
            chat('Usage: //relock set <1-200>', 123)
        end

    elseif cmd == 'now' or cmd == 'apply' then
        apply_lockstyle(tonumber(args[1]), true)

    elseif cmd == 'toggle' then
        settings.enabled = not settings.enabled
        config.save(settings)
        chat('Auto-relock ' .. (settings.enabled and 'ON' or 'OFF'))

    else
        chat('Commands:')
        windower.add_to_chat(207, '//relock set <n>        - save default set')
        windower.add_to_chat(207, '//relock now [n]        - apply now (n also saves)')
        windower.add_to_chat(207, '//relock all [now]      - apply on all clients (this PC)')
        windower.add_to_chat(207, '//relock all set <n>    - set + save n on all clients')
        windower.add_to_chat(207, '//relock others ...     - same, except this client')
        windower.add_to_chat(207, '//relock toggle         - auto-relock on/off')
    end
end)

windower.register_event('load', function()
    chat('Loaded. Set ' .. settings.set .. ', auto ' .. (settings.enabled and 'ON' or 'OFF'))
end)
