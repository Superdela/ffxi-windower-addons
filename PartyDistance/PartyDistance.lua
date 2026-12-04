_addon.name = 'PartyDistance'
_addon.author = 'Psyn'
_addon.version = '1.1.0'
_addon.commands = {'partydistance', 'pdist'}

require('tables')
require('strings')
local texts = require('texts')
local config = require('config')
local packets = require('packets')

local defaults = {
    pos = {x = 200, y = 200},
    text = {
        font = 'Consolas', size = 10, alpha = 255, red = 255, green = 255, blue = 255,
        stroke = {width = 1, alpha = 200, red = 0, green = 0, blue = 0},
    },
    bg = {visible = true, alpha = 150, red = 0, green = 0, blue = 0},
    padding = 6,
    flags = {draggable = true, bold = false},
    alliance = false,
}

-- Per-character settings. Dragging the box saves its position automatically
-- (the texts library calls config.save when you let go of the mouse).
local settings = config.load(defaults)
local hud = texts.new(settings)

local hidden = false          -- set by //pdist hide
local last_text = nil
local last_update = 0
local last_broadcast = 0
local UPDATE_INTERVAL = 0.1
local BROADCAST_INTERVAL = 1.0
local STALE_AFTER = 30        -- seconds before a far position is dropped

-- Positions for members beyond render range, keyed by lowercase name.
-- Filled from IPC (your own characters on this PC) and packet 0x0A0.
local far = {}
local id_to_name = {}

local function now() return os.time() end

local function my_position()
    local me = windower.ffxi.get_mob_by_target('me')
    local info = windower.ffxi.get_info()
    if not me or not info then return nil end
    return me.x, me.y, info.zone, me.name
end

local function far_distance(name, zone, mx, my)
    local p = far[name:lower()]
    if not p or p.zone ~= zone then return nil end
    local age = now() - p.t
    if age > STALE_AFTER then return nil end
    local dx, dy = p.x - mx, p.y - my
    return math.sqrt(dx * dx + dy * dy), age
end

-- Distance colours: <=6 light purple (geo bubble), <=10 green, <=21 yellow, >21 red
local function colorize(d, s)
    local c
    if d <= 6 then c = '200,160,255'
    elseif d <= 10 then c = '0,255,0'
    elseif d <= 21 then c = '255,255,0'
    else c = '255,60,60' end
    return '\\cs(' .. c .. ')' .. s .. '\\cr'
end

local function member_line(member, my_zone, mx, my)
    local dist_str
    if member.mob and member.mob.distance then
        local d = math.sqrt(member.mob.distance)
        dist_str = colorize(d, string.format('%.1f y', d))
    elseif member.zone ~= my_zone then
        dist_str = '(Other Zone)'
    else
        local d, age = far_distance(member.name, my_zone, mx, my)
        if d then
            -- '~' = beyond render range, from a relayed position
            dist_str = string.format('~%.0f y', d)
            if age >= 5 then dist_str = dist_str .. string.format(' (%ds)', age) end
            dist_str = colorize(d, dist_str)
        else
            dist_str = '(Out of Range)'
        end
    end
    return string.format('%-12s: %s', member.name, dist_str)
end

local function update_hud()
    if hidden then return end

    local party = windower.ffxi.get_party()
    local mx, my, my_zone = my_position()
    if not party or not party.p0 or not mx then
        hud:visible(false)
        last_text = nil
        return
    end

    local lines = {'=== Party Distances ==='}
    local count = 0

    local function add_group(prefix, first, last, header)
        local group = {}
        for i = first, last do
            local m = party[prefix .. i]
            if m and m.name and m.name ~= '' then
                if m.id then id_to_name[m.id] = m.name end
                group[#group + 1] = member_line(m, my_zone, mx, my)
            end
        end
        if #group > 0 then
            if header then lines[#lines + 1] = header end
            for _, l in ipairs(group) do lines[#lines + 1] = l end
            count = count + #group
        end
    end

    add_group('p', 1, 5)
    if settings.alliance then
        add_group('a1', 0, 5, '--- Alliance 2 ---')
        add_group('a2', 0, 5, '--- Alliance 3 ---')
    end

    if count == 0 then lines[#lines + 1] = 'Solo (No Party Members)' end

    local text = table.concat(lines, '\n')
    if text ~= last_text then
        hud:text(text)
        last_text = text
    end
    hud:visible(true)
end

-- Tell my other characters where I am.
local function broadcast()
    local x, y, zone, name = my_position()
    if not x or not name then return end
    windower.send_ipc_message(string.format('pdist|%s|%d|%.2f|%.2f', name, zone, x, y))
end

windower.register_event('ipc message', function(msg)
    if not msg or msg:sub(1, 6) ~= 'pdist|' then return end
    local parts = msg:split('|')
    local name, zone, x, y = parts[2], tonumber(parts[3]), tonumber(parts[4]), tonumber(parts[5])
    if name and zone and x and y then
        far[name:lower()] = {zone = zone, x = x, y = y, t = now()}
    end
end)

windower.register_event('incoming chunk', function(id, data)
    if id == 0x0A0 then
        -- Party member map position (server sends these for same-zone members)
        local p = packets.parse('incoming', data)
        local name = id_to_name[p.ID]
        if name then
            far[name:lower()] = {zone = p.Zone, x = p.X, y = p.Y, t = now()}
        end
    elseif id == 0x0DD then
        local p = packets.parse('incoming', data)
        if p.ID and p.Name and p.Name ~= '' then id_to_name[p.ID] = p.Name end
    end
end)

windower.register_event('prerender', function()
    local t = os.clock()
    if t - last_update >= UPDATE_INTERVAL then
        last_update = t
        update_hud()
    end
    if t - last_broadcast >= BROADCAST_INTERVAL then
        last_broadcast = t
        broadcast()
    end
end)

windower.register_event('unload', function()
    hud:destroy()
end)

windower.register_event('addon command', function(command, ...)
    command = command and command:lower()
    if command == 'hide' then
        hidden = true
        hud:visible(false)
    elseif command == 'show' then
        hidden = false
        last_text = nil
        update_hud()
    elseif command == 'alliance' or command == 'a' then
        settings.alliance = not settings.alliance
        config.save(settings)
        last_text = nil
        windower.add_to_chat(207, 'PartyDistance: alliance mode ' .. (settings.alliance and 'ON' or 'OFF'))
    elseif command == 'reset' then
        hud:pos(200, 200)
        config.save(settings)
        windower.add_to_chat(207, 'PartyDistance: HUD position reset to default.')
    else
        windower.add_to_chat(207, 'PartyDistance: //pdist [show | hide | alliance | reset]')
    end
end)
