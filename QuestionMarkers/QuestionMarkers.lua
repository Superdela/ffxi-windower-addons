_addon.name = 'QuestionMarkers'
_addon.author = 'Psyn'
_addon.version = '3.2.0'
_addon.commands = {'qm', 'questionmarkers'}

local addon_path = windower.addon_path:gsub('\\', '/')
package.cpath = package.cpath .. ';' .. addon_path .. '/libs/?.dll'

local loaded, load_error = pcall(require, '_TargetRing')

-- ARGB Color for ??? highlights (Neon Gold / Yellow-Orange: 0xAARRGGBB)
local QUEST_RING_COLOR = 0xE6FFD700 
local QUEST_RING_RADIUS = 0.85       -- Radius of the ring under the ???

-- Names to highlight (Case-sensitive).
-- Saved to data/settings.xml (shared by all characters) as a comma-separated list.
-- The defaults below are used until the list is first changed with //qm add or remove.
local config = require('config')
local settings = config.load({
    targets = '???,Point,Target Point,Warmachine,Ethereal Ingress',
})

local TARGET_NAMES = {}
for name in tostring(settings.targets):gmatch('[^,]+') do
    name = name:match('^%s*(.-)%s*$')
    if name ~= '' then TARGET_NAMES[name] = true end
end

local function save_targets()
    local names = {}
    for name in pairs(TARGET_NAMES) do names[#names + 1] = name end
    table.sort(names)
    settings.targets = table.concat(names, ',')
    config.save(settings, 'all')
end

local function chat(color, message)
    windower.add_to_chat(color, 'QuestionMarkers: ' .. message)
end

local function available()
    return loaded and _TargetRing ~= nil
end

local function submit_ring(mob, radius, color)
    if not mob then return end

    _TargetRing.add(
        tonumber(mob.index) or 0,
        tonumber(mob.x) or 0,
        tonumber(mob.y) or 0,
        tonumber(mob.z) or 0,
        radius or QUEST_RING_RADIUS,
        color or QUEST_RING_COLOR
    )
end

windower.register_event('load', function()
    if available() then
        _TargetRing.start()
        chat(207, 'Plugin loaded. Tracking ??? points.')
    end
end)

windower.register_event('unload', function()
    if available() then
        _TargetRing.clear()
        _TargetRing.stop()
    end
end)

windower.register_event('addon command', function(command, ...)
    if not available() then
        chat(167, 'The plugin module failed to load: ' .. tostring(load_error))
        return
    end

    command = command and command:lower() or 'status'
    local args = {...}

    if command == 'objects' then
        chat(207, _TargetRing.objects())
    elseif command == 'on' then
        _TargetRing.start()
        chat(207, 'enabled')
    elseif command == 'off' then
        _TargetRing.clear()
        _TargetRing.stop()
        chat(207, 'disabled')
    elseif command == 'add' and args[1] then
        local name = table.concat(args, ' '):match('^%s*(.-)%s*$')
        if name:find(',', 1, true) then
            chat(167, 'Names cannot contain commas.')
            return
        end
        TARGET_NAMES[name] = true
        save_targets()
        chat(207, 'Added highlight target: ' .. name)
    elseif command == 'remove' and args[1] then
        local name = table.concat(args, ' '):match('^%s*(.-)%s*$')
        if not TARGET_NAMES[name] then
            chat(167, 'Not in the list (names are case-sensitive): ' .. name)
            return
        end
        TARGET_NAMES[name] = nil
        save_targets()
        chat(207, 'Removed highlight target: ' .. name)
    elseif command == 'list' then
        chat(207, 'Active highlight targets:')
        for name in pairs(TARGET_NAMES) do
            chat(207, ' - ' .. name)
        end
    else
        chat(207, _TargetRing.status())
    end
end)

windower.register_event('prerender', function()
    if not available() then
        return
    end

    _TargetRing.clear()

    local player = windower.ffxi.get_player()
    if not player or player.status == 4 then
        return
    end

    local mob_array = windower.ffxi.get_mob_array()
    if not mob_array then
        return
    end

    for _, mob in pairs(mob_array) do
        if mob and mob.valid_target and mob.name and TARGET_NAMES[mob.name] then
            submit_ring(mob, QUEST_RING_RADIUS, QUEST_RING_COLOR)
        end
    end
end)