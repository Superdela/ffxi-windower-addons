_addon.name = 'SortieRadar'
_addon.author = 'Psyn'
_addon.version = '1.2.0'
_addon.commands = {'sr', 'sortieradar'}

local packets = require('packets')
local texts = require('texts')
local config = require('config')

local VALID_ZONES = S{133, 189, 275}
local POLL_INTERVAL = 0.5
local TRACK_RETRY = 10      -- seconds without a widescan update before re-requesting the track
local BITZER_PING = 5       -- seconds between update requests when the Bitzer isn't loaded
local BOSS_EXIT_DIST = 100  -- yalms from the boss arena landing spot that counts as "left the boss room"
local WARP_TOLERANCE = 3.0
-- West side (zone-in corridor), measured in game with //sr pos:
--   y > OVERLAP_N -> A only, OVERLAP_S..OVERLAP_N -> A + D, y < OVERLAP_S -> D only
local WEST_X = -700         -- the band applies west of this x (D device at x -576 stays D)
local OVERLAP_N = 100
local OVERLAP_S = -235
local START_EXTRA = 'D'     -- also show this sector's NM while in the overlap band
local DUAL_SWAP = 3         -- seconds per NM when alternating the widescan track

local function in_start_area(x, y, z)
    return z <= -100 and z >= -190 and x <= WEST_X and y >= OVERLAP_S and y <= OVERLAP_N
end

local defaults = {
    pos = {x = 25, y = 200},
    text = {font = 'Consolas', size = 10, stroke = {width = 1, alpha = 200}},
    bg = {alpha = 160, red = 0, green = 0, blue = 0},
    flags = {draggable = true}
}

local settings = config.load(defaults)
local hud = texts.new('', settings, settings)
-- Look: dark navy panel with some breathing room
hud:bg_color(14, 18, 32)
hud:bg_alpha(215)
hud:pad(6)
hud:stroke_width(1)
hud:stroke_alpha(160)

-- Inline colors (Windower text codes)
local C = {
    title  = '\\cs(255,205,90)',
    sector = '\\cs(90,200,255)',
    label  = '\\cs(140,150,175)',
    name   = '\\cs(240,240,245)',
    dim    = '\\cs(95,105,130)',
    dir    = '\\cs(120,220,255)',
    near   = '\\cs(110,235,130)',
    mid    = '\\cs(255,220,90)',
    far    = '\\cs(255,145,70)',
    dead   = '\\cs(255,90,90)',
    wait   = '\\cs(150,150,165)',
    reset  = '\\cr',
}
local function col(c, s) return c .. s .. C.reset end

-- Target indices for Sortie NMs and Basement Bitzers
local SECTORS = {
    ['A'] = { nm = {name = 'Abject Obdella',       index = 144} },
    ['B'] = { nm = {name = 'Biune Porxie',         index = 223} },
    ['C'] = { nm = {name = 'Cachaemic Bhoot',      index = 285} },
    ['D'] = { nm = {name = 'Demisang Deleterious', index = 373} },
    ['E'] = { nm = {name = 'Esurient Botulus',     index = 427}, bitzer = {name = 'Bitzer (E)', index = 837} },
    ['F'] = { nm = {name = 'Fetid Ixion',          index = 498}, bitzer = {name = 'Bitzer (F)', index = 838} },
    ['G'] = { nm = {name = 'Gyvewrapped Naraka',   index = 552}, bitzer = {name = 'Bitzer (G)', index = 839} },
    ['H'] = { nm = {name = 'Haughty Tulittia',     index = 622}, bitzer = {name = 'Bitzer (H)', index = 840} },
}

-- Exact destination coordinates from FFXI server warp packets
local WARP_DESTINATIONS = {
    -- Entrance / Upper Floor Devices & Boss Exits
    {x = -836.0, y = -20.0,  z = -178.0, sector = 'A'},    -- Zone-in Start
    {x = -460.0, y = 96.0,   z = -150.0, sector = 'A'},    -- Device A / Ghatjot Exit
    {x = -460.0, y = 35.5,   z = -140.0, sector = 'A'},    -- Basement E -> A Return

    {x = -344.0, y = -20.0,  z = -150.0, sector = 'B'},    -- Device B / Leshonn Exit
    {x = -404.5, y = -20.0,  z = -140.0, sector = 'B'},    -- Basement F -> B Return

    {x = -460.0, y = -136.0, z = -150.0, sector = 'C'},    -- Device C / Skomora Exit
    {x = -460.0, y = -75.5,  z = -140.0, sector = 'C'},    -- Basement G -> C Return

    {x = -576.0, y = -20.0,  z = -150.0, sector = 'D'},    -- Device D / Degei Exit
    {x = -515.5, y = -20.0,  z = -140.0, sector = 'D'},    -- Basement H -> D Return

    -- Basement Drops & Basement Boss Exits
    {x = 580.0,  y = 31.5,   z = 100.0,  sector = 'E'},    -- Drop to E
    {x = 280.0,  y = 276.0,  z = 70.0,   sector = 'E'},    -- Dhartok Exit -> E
    {x = 186.5,  y = -20.0,  z = 60.0,   sector = 'E'},    -- Aminon Exit -> E

    {x = 631.5,  y = -20.0,  z = 100.0,  sector = 'F'},    -- Drop to F
    {x = 876.0,  y = 280.0,  z = 70.0,   sector = 'F'},    -- Gartell Exit -> F

    {x = 580.0,  y = -71.5,  z = 100.0,  sector = 'G'},    -- Drop to G
    {x = 880.0,  y = -316.0, z = 70.0,   sector = 'G'},    -- Triboulex Exit -> G

    {x = 528.5,  y = -20.0,  z = 100.0,  sector = 'H'},    -- Drop to H
    {x = 284.0,  y = -320.0, z = 70.0,   sector = 'H'},    -- Aita Exit -> H

    -- Boss Arenas (Upper & Lower)
    {x = -900.0, y = 416.0,  z = -200.0, sector = 'Boss'}, -- Ghatjot
    {x = -24.0,  y = 420.0,  z = -200.0, sector = 'Boss'}, -- Leshonn
    {x = -20.0,  y = -456.0, z = -200.0, sector = 'Boss'}, -- Skomora
    {x = -896.0, y = -460.0, z = -200.0, sector = 'Boss'}, -- Degei
    {x = 624.0,  y = -620.0, z = 100.0,  sector = 'Boss'}, -- Basement Bosses (Dhartok/Gartell/Triboulex/Aita)
    {x = 184.0,  y = -660.0, z = 100.0,  sector = 'Boss'}, -- Aminon
}

local state = {
    sector = 'A',
    enabled = true,
    last_poll = 0,
    nm = {x = 0, y = 0, z = 0, status = 'Querying...'},
    bitzer = {x = 0, y = 0, z = 0, status = 'Querying...'},
    dual = nil,                     -- extra sector shown in the zone-in area
    nm2 = {x = 0, y = 0, z = 0, status = 'Querying...'},
    tracking_index = nil,           -- index the widescan track currently points at
    track_sent_at = -math.huge,     -- last time we sent a widescan track request
    last_track_update = -math.huge, -- last time the server sent us a track update
    bitzer_ping_at = -math.huge,
    boss_dest = nil,                -- arena landing spot we warped into
    prev_sector = nil,              -- sector we were in before the boss room
}

local log_path = windower.addon_path .. 'data/log.txt'
local function log(fmt, ...)
    local f = io.open(log_path, 'a')
    if f then
        f:write(os.date('%H:%M:%S') .. ' ' .. string.format(fmt, ...) .. '\n')
        f:close()
    end
end

local function center_text(str, width)
    str = tostring(str)
    if #str >= width then return str end
    local lpad = math.floor((width - #str) / 2)
    local rpad = width - #str - lpad
    return string.rep(' ', lpad) .. str .. string.rep(' ', rpad)
end

local function get_cardinal(px, py, tx, ty)
    local angle = math.atan2(tx - px, ty - py) * (180 / math.pi)
    if angle < 0 then angle = angle + 360 end
    local dirs = {'N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'}
    local dir = dirs[math.floor((angle + 22.5) / 45) % 8 + 1]
    return center_text(dir, 4)
end

-- Widescan track: sent once per sector; the server keeps streaming updates on its own.
local function request_track(index)
    packets.inject(packets.new('outgoing', 0x0F5, {
        ['Index'] = index,
        ['_junk1'] = 0,
    }))
    state.track_sent_at = os.clock()
    state.tracking_index = index
end

local function cancel_widescan()
    packets.inject(packets.new('outgoing', 0x0F6, {
        ['_junk1'] = 0,
    }))
end

local function inject_npc_ping(index)
    packets.inject(packets.new('outgoing', 0x016, {
        ['Target Index'] = index,
    }))
    state.bitzer_ping_at = os.clock()
end

local function set_sector(new_sector, silent)
    new_sector = new_sector:upper()
    if new_sector == 'BOSS' then
        if state.sector ~= 'Boss' then
            state.sector = 'Boss'
            cancel_widescan()
            hud:hide()
            if not silent then
                windower.add_to_chat(207, 'SortieRadar: Boss Room detected - HUD hidden.')
            end
        end
        return
    end

    if not SECTORS[new_sector] then return end
    if state.sector == new_sector and hud:visible() then return end

    cancel_widescan()
    state.sector = new_sector
    state.boss_dest = nil
    state.nm = {x = 0, y = 0, z = 0, status = 'Querying...'}
    state.bitzer = {x = 0, y = 0, z = 0, status = 'Querying...'}
    state.last_track_update = -math.huge
    state.bitzer_ping_at = -math.huge
    if state.enabled then
        request_track(SECTORS[new_sector].nm.index)
    end

    if not silent then
        windower.add_to_chat(207, string.format('SortieRadar: Tracking Sector [%s]', state.sector))
    end
end

-- Check exact landing coordinates from a warp packet
local function find_warp_dest(x, y, z)
    for _, dest in ipairs(WARP_DESTINATIONS) do
        if math.abs(x - dest.x) <= WARP_TOLERANCE and math.abs(y - dest.y) <= WARP_TOLERANCE
            and math.abs(z - dest.z) <= WARP_TOLERANCE then
            return dest
        end
    end
    return nil
end

local function handle_landing(dest, x, y, z, source)
    if dest.sector == 'Boss' then
        if state.sector == 'Boss' then return end
        state.prev_sector = state.sector
        state.boss_dest = dest
        log('%s: entered boss room at (%.1f, %.1f, %.1f), came from %s', source, x, y, z, tostring(state.prev_sector))
        set_sector('Boss', false)
    elseif dest.sector ~= state.sector then
        log('%s: landed in %s at (%.1f, %.1f, %.1f)', source, dest.sector, x, y, z)
        set_sector(dest.sector, false)
    end
end

-- Only evaluates walking transitions on the Upper Floor (A/B/C/D)
local function evaluate_upper_floor(x, y, z)
    -- Strictly ignore if in Basement (z > -100) or inside an Upper Boss Room (z < -190)
    if z > -100 or z < -190 then return nil end

    -- West side: A in the north and the overlap band (D shown as extra), D south of it
    if x <= WEST_X then
        return y >= OVERLAP_S and 'A' or 'D'
    end

    -- Between the west side and the hub: north of the D corridor belongs to A
    if x <= -560 and y > 25 then return 'A' end

    -- Central Hub & 4 Wing Corridors
    if y >= 15 and x >= -560 and x <= -360 then
        return 'A'
    elseif x >= -360 and y >= -65 and y <= 25 then
        return 'B'
    elseif y <= -65 and x >= -560 and x <= -360 then
        return 'C'
    elseif x <= -560 and y >= -65 and y <= 25 then
        return 'D'
    end
    return nil
end

-- Bitzer position comes from the client's own entity list; we only ask the server
-- (at most every BITZER_PING seconds) when the Bitzer isn't loaded.
local function update_bitzer(index, now)
    local mob = windower.ffxi.get_mob_by_index(index)
    if mob and (mob.x ~= 0 or mob.y ~= 0) then
        if mob.hpp == 0 or mob.status == 2 or mob.status == 3 then
            state.bitzer.status = 'Dead / Despawned'
        else
            state.bitzer.x, state.bitzer.y, state.bitzer.z = mob.x, mob.y, mob.z
            state.bitzer.status = 'Tracked'
        end
    else
        if state.bitzer.status ~= 'Tracked' then
            state.bitzer.status = 'Out of range'
        end
        if now - state.bitzer_ping_at >= BITZER_PING then
            inject_npc_ping(index)
        end
    end
end

local function render_hud()
    if not state.enabled or state.sector == 'Boss' then
        hud:hide()
        return
    end

    local player = windower.ffxi.get_mob_by_target('me')
    local data = SECTORS[state.sector]
    if not player or not data then
        hud:hide()
        return
    end

    local width = 30
    local rule = col(C.dim, string.rep('-', width))
    local lines = T{}

    -- Header: title left, sector badge right
    local title = 'SORTIE RADAR'
    local badge = '[ ' .. state.sector .. (state.dual and (' + ' .. state.dual) or '') .. ' ]'
    lines:insert(col(C.title, title) .. string.rep(' ', width - #title - #badge) .. col(C.sector, badge))
    lines:insert(rule)

    local function target_lines(tag, name, t)
        lines:insert(col(C.label, tag) .. ' ' .. col(C.name, name))
        if t.status == 'Tracked' then
            local dist = math.sqrt((t.x - player.x)^2 + (t.y - player.y)^2)
            local dc = dist <= 20 and C.near or dist <= 60 and C.mid or C.far
            local dir = get_cardinal(player.x, player.y, t.x, t.y)
            lines:insert(string.format('    %s  %s  %s',
                col(dc, string.format('%6.1fy', dist)),
                col(C.dir, dir),
                col(C.dim, string.format('(%.0f, %.0f)', t.x, t.y))))
        elseif t.status == 'Dead / Despawned' then
            lines:insert('    ' .. col(C.dead, 'Dead / despawned'))
        else
            lines:insert('    ' .. col(C.wait, t.status))
        end
    end

    target_lines('NM ', data.nm.name, state.nm)

    -- Zone-in area: second NM
    if state.dual then
        lines:insert(rule)
        target_lines('NM ', SECTORS[state.dual].nm.name, state.nm2)
    end

    -- Bitzer (E-H only)
    if data.bitzer then
        lines:insert(rule)
        target_lines('BTZ', data.bitzer.name, state.bitzer)
    end

    hud:text(lines:concat('\n'))
    hud:show()
end

-- Incoming Packet Listener
windower.register_event('incoming chunk', function(id, data)
    if id ~= 0x065 and id ~= 0x05B and id ~= 0x0F5 then return end
    local info = windower.ffxi.get_info()
    if not VALID_ZONES:contains(info.zone) then return end

    -- 0x065 = Reposition/Teleport, 0x05B = Spawn/Event Position Update
    if id == 0x065 or id == 0x05B then
        local p = packets.parse('incoming', data)
        local me = windower.ffxi.get_player()
        -- Only our own character's warps (other players/mobs use these packets too)
        if me and p['ID'] == me.id and p['X'] and p['Y'] and p['Z'] then
            local dest = find_warp_dest(p['X'], p['Y'], p['Z'])
            if dest then
                handle_landing(dest, p['X'], p['Y'], p['Z'], string.format('pkt 0x%03X', id))
            end
        end
        return
    end

    -- 0x0F5 = Wide Scan track update
    if state.sector == 'Boss' then return end
    local s_data = SECTORS[state.sector]
    if not s_data then return end

    local p = packets.parse('incoming', data)
    local t
    if p['Index'] == s_data.nm.index then
        t = state.nm
    elseif state.dual and p['Index'] == SECTORS[state.dual].nm.index then
        t = state.nm2
    else
        return
    end
    if p['Status'] ~= 1 then
        -- Server reset the track (zone/new scan): allow a re-request on the next poll
        if not state.dual then
            state.last_track_update = -math.huge
            state.track_sent_at = -math.huge
        end
        return
    end
    if p['X'] == 0 and p['Y'] == 0 and p['Z'] == 0 then
        t.status = 'Dead / Despawned'
    else
        t.x, t.y, t.z = p['X'], p['Y'], p['Z']
        t.status = 'Tracked'
    end
    state.last_track_update = os.clock()
end)

-- Main Poll Loop (2x per second). Reads only; sends packets only when needed.
windower.register_event('prerender', function()
    local now = os.clock()
    if now - state.last_poll < POLL_INTERVAL then return end
    state.last_poll = now

    local info = windower.ffxi.get_info()
    if not info.logged_in or not VALID_ZONES:contains(info.zone) then
        hud:hide()
        return
    end

    local player = windower.ffxi.get_mob_by_target('me')
    if player then
        -- Backup for warp packets: are we standing on a known landing spot?
        local dest = find_warp_dest(player.x, player.y, player.z)
        if dest then
            handle_landing(dest, player.x, player.y, player.z, 'pos')
        end

        -- Left the boss room without hitting a known exit spot: go back to where we came from
        if state.sector == 'Boss' and state.boss_dest then
            local d = math.sqrt((player.x - state.boss_dest.x)^2 + (player.y - state.boss_dest.y)^2)
            if d > BOSS_EXIT_DIST then
                local back = evaluate_upper_floor(player.x, player.y, player.z) or state.prev_sector or 'A'
                log('left boss room, landed at (%.1f, %.1f, %.1f) -> %s', player.x, player.y, player.z, back)
                state.boss_dest = nil
                set_sector(back, false)
            end
        end

        -- Walking checks ONLY run on upper floor corridors (never basement, never boss rooms)
        if state.sector ~= 'Boss' then
            local walk_sector = evaluate_upper_floor(player.x, player.y, player.z)
            if walk_sector and walk_sector ~= state.sector then
                set_sector(walk_sector, false)
            end
        end
    end

    if state.enabled and state.sector ~= 'Boss' then
        local s_data = SECTORS[state.sector]
        if s_data then
            -- Zone-in area: also show the extra sector's NM, alternating the single widescan track
            local was_dual = state.dual
            if state.sector == 'A' and player and in_start_area(player.x, player.y, player.z) then
                state.dual = START_EXTRA
            else
                state.dual = nil
            end
            if state.dual and not was_dual then
                state.nm2 = {x = 0, y = 0, z = 0, status = 'Querying...'}
            end

            if state.dual then
                if now - state.track_sent_at >= DUAL_SWAP then
                    local other = SECTORS[state.dual].nm.index
                    request_track(state.tracking_index == s_data.nm.index and other or s_data.nm.index)
                end
            elseif state.tracking_index ~= s_data.nm.index then
                -- Just left the zone-in area while the track pointed at the extra NM
                request_track(s_data.nm.index)
            elseif state.nm.status ~= 'Dead / Despawned'
                and now - state.last_track_update >= TRACK_RETRY
                and now - state.track_sent_at >= TRACK_RETRY then
                -- Re-request the track only if updates stopped (not when the NM is known dead)
                request_track(s_data.nm.index)
            end
            if s_data.bitzer then
                update_bitzer(s_data.bitzer.index, now)
            end
            render_hud()
        end
    end
end)

-- Save HUD position on mouse release after dragging
windower.register_event('mouse', function(type)
    if type == 2 and hud:visible() then
        config.save(settings)
    end
end)

windower.register_event('addon command', function(cmd, ...)
    local args = {...}
    cmd = cmd and cmd:lower() or 'help'

    if cmd == 'track' or cmd == 'set' then
        if args[1] then
            set_sector(args[1], false)
        else
            windower.add_to_chat(207, 'SortieRadar: Specify sector (//sr track <A-H> or //sr set <A-H>)')
        end
    elseif cmd == 'save' then
        config.save(settings)
        windower.add_to_chat(207, string.format('SortieRadar: Position saved (%d, %d)', settings.pos.x, settings.pos.y))
    elseif cmd == 'on' then
        state.enabled = true
        state.track_sent_at = -math.huge
        state.last_track_update = -math.huge
        render_hud()
    elseif cmd == 'off' then
        state.enabled = false
        cancel_widescan()
        hud:hide()
    elseif cmd == 'pos' then
        local p = windower.ffxi.get_mob_by_target('me')
        if p then
            windower.add_to_chat(207, string.format('SortieRadar: (%.1f, %.1f, %.1f) sector %s', p.x, p.y, p.z, state.sector))
            log('manual pos: (%.1f, %.1f, %.1f) sector %s', p.x, p.y, p.z, state.sector)
        end
    else
        windower.add_to_chat(207, 'SortieRadar Commands:')
        windower.add_to_chat(207, '  //sr track <A-H> | //sr set <A-H> - Manually switch sector')
        windower.add_to_chat(207, '  //sr save                         - Save HUD screen position')
        windower.add_to_chat(207, '  //sr on / off                     - Show or hide HUD')
        windower.add_to_chat(207, '  //sr pos                          - Print + log your position')
    end
end)

windower.register_event('unload', function()
    cancel_widescan()
    config.save(settings)
end)
