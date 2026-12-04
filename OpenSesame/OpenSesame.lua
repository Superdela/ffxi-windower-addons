_addon.name = 'OpenSesame'
_addon.author = 'Psyn'
_addon.version = '2.4'
_addon.command = 'os'

local packets = require('packets')

-- State Toggles
local enabled = true             -- Master toggle (On/Off)
local allow_invis_open = true    -- Toggle: Allow opening doors while Invisible is up
local auto_reinvis = true        -- Toggle: Automatically re-apply Invisible when opening a door

-- Internal State & Settings
local check_distance = 5.5       -- Distance in yalms to detect doors
local last_open_time = 0
local cooldown = 2               -- Seconds between door interaction attempts
local expecting_door_invis_drop = false -- Flag set ONLY when interacting with a door/gate
local door_interact_timestamp = 0

-- Restricted Target Keywords: Only match targets with "door" or "gate" in their name
local target_keywords = {
    'door', 'gate'
}

-- Ignore List: targets whose name contains any of these (lowercase) are skipped.
-- Saved to data/settings.xml (shared by all characters) as a comma-separated list.
local config = require('config')
local settings = config.load({ignore = ''})
local ignore_list = {}
for word in tostring(settings.ignore):gmatch('[^,]+') do
    word = word:match('^%s*(.-)%s*$'):lower()
    if word ~= '' then table.insert(ignore_list, word) end
end

local function save_ignore_list()
    settings.ignore = table.concat(ignore_list, ',')
    config.save(settings, 'all')
end

-- Scan throttle: checks per second
local scan_interval = 0.25       -- seconds between scans (4 per second)
local last_scan = 0

local function is_ignored(mob_name)
    for _, word in ipairs(ignore_list) do
        if mob_name:find(word, 1, true) then return true end
    end
    return false
end

-- Check if player currently has Invisible (Buff ID 71)
local function is_invisible()
    local player = windower.ffxi.get_player()
    if not player or not player.buffs then return false end
    for _, buff_id in ipairs(player.buffs) do
        if buff_id == 71 then return true end
    end
    return false
end

-- Inject opening interaction packet (0x01A)
local function interact_with_target(mob)
    local p = packets.new('outgoing', 0x01A)
    p['Target'] = mob.id
    p['Target Index'] = mob.index
    p['Category'] = 0
    packets.inject(p)
    
    -- Flag that we just opened a door and expect Invisible to drop
    expecting_door_invis_drop = true
    door_interact_timestamp = os.time()
    
    windower.add_to_chat(207, '[Open Sesame] Interacting with: ' .. mob.name)
end

-- Core loop checking nearby entities
windower.register_event('prerender', function()
    if not enabled then return end

    local clock = os.clock()
    if clock - last_scan < scan_interval then return end
    last_scan = clock

    local now = os.time()

    -- Timeout the door flag if Invis wasn't removed within 3 seconds
    if expecting_door_invis_drop and (now - door_interact_timestamp > 3) then
        expecting_door_invis_drop = false
    end

    if now - last_open_time < cooldown then return end

    -- Check Invisible state restriction
    if is_invisible() and not allow_invis_open then return end

    local player = windower.ffxi.get_player()
    if not player or player.status ~= 0 then return end -- Idle only

    local mob_array = windower.ffxi.get_mob_array()
    for _, mob in pairs(mob_array) do
        if mob.valid_target and mob.is_npc and mob.distance:sqrt() <= check_distance then
            local mob_name = mob.name:lower()
            for _, keyword in ipairs(target_keywords) do
                if mob_name:find(keyword, 1, true) and not is_ignored(mob_name) then
                    interact_with_target(mob)
                    last_open_time = now
                    return
                end
            end
        end
    end
end)

-- Detect when Invisible drops
windower.register_event('lose buff', function(buff_id)
    -- Buff ID 71 = Invisible
    if buff_id == 71 then
        -- Only reapply if auto-reinvis is enabled AND this drop was caused by a door interaction
        if auto_reinvis and enabled and expecting_door_invis_drop then
            expecting_door_invis_drop = false
            windower.add_to_chat(207, '[Open Sesame] Door opened! Re-applying Prism Powder...')
            windower.chat.input('/item "Prism Powder" <me>')
        end
    end
end)

-- Helper to output current state
local function print_status()
    windower.add_to_chat(207, '[Open Sesame Status]')
    windower.add_to_chat(207, '  Master Switch: ' .. (enabled and 'ON' or 'OFF'))
    windower.add_to_chat(207, '  Open While Invisible: ' .. (allow_invis_open and 'ALLOWED' or 'PAUSED'))
    windower.add_to_chat(207, '  Reapply Invis on Door Open: ' .. (auto_reinvis and 'ENABLED (Prism Powder)' or 'DISABLED'))
end

-- Command Listener
windower.register_event('addon command', function(...)
    local args = {...}
    local cmd = args[1] and args[1]:lower() or 'status'

    if cmd == 'on' or cmd == 'enable' then
        enabled = true
        windower.add_to_chat(207, '[Open Sesame] Enabled.')
    elseif cmd == 'off' or cmd == 'disable' then
        enabled = false
        windower.add_to_chat(207, '[Open Sesame] Disabled.')
    elseif cmd == 'invis' or cmd == 'openinvis' then
        allow_invis_open = not allow_invis_open
        local status = allow_invis_open and 'ALLOW opening while Invisible' or 'PAUSE opening while Invisible'
        windower.add_to_chat(207, '[Open Sesame] Mode updated: ' .. status)
    elseif cmd == 'reinvis' or cmd == 'reapply' then
        auto_reinvis = not auto_reinvis
        local status = auto_reinvis and 'ENABLED (Will use Prism Powder when doors strip Invis)' or 'DISABLED'
        windower.add_to_chat(207, '[Open Sesame] Door Auto-Reinvis updated: ' .. status)
    elseif cmd == 'ignore' then
        local name = table.concat(args, ' ', 2):lower()
        if name == '' then
            -- No name given: ignore current target
            local t = windower.ffxi.get_mob_by_target('t')
            if not t then
                windower.add_to_chat(207, '[Open Sesame] Give a name or target something.')
                return
            end
            name = t.name:lower()
        end
        for i, word in ipairs(ignore_list) do
            if word == name then
                table.remove(ignore_list, i)
                save_ignore_list()
                windower.add_to_chat(207, '[Open Sesame] Removed from ignore list: ' .. name)
                return
            end
        end
        table.insert(ignore_list, name)
        save_ignore_list()
        windower.add_to_chat(207, '[Open Sesame] Ignoring: ' .. name)
    elseif cmd == 'ignorelist' or cmd == 'list' then
        windower.add_to_chat(207, '[Open Sesame] Ignore list: ' .. (#ignore_list > 0 and table.concat(ignore_list, ', ') or '(empty)'))
    elseif cmd == 'status' then
        print_status()
    else
        windower.add_to_chat(207, 'Open Sesame Commands:')
        windower.add_to_chat(207, ' //os on|off      - Toggle master script state')
        windower.add_to_chat(207, ' //os invis       - Toggle opening doors while Invisible is up')
        windower.add_to_chat(207, ' //os reinvis     - Toggle auto-using Prism Powder on door opening')
        windower.add_to_chat(207, ' //os ignore [name] - Toggle ignore (no name = current target)')
        windower.add_to_chat(207, ' //os list        - Show ignore list')
        windower.add_to_chat(207, ' //os status      - Display current settings')
    end
end)