_addon.name = 'Bridge'
_addon.author = 'Psyn'
_addon.version = '1.3.0'
_addon.commands = {'bridge', 'br'}

--[[
Bridge: sends commands between PCs on the same LAN (UDP). See README.md for setup.

How it works
- One window per PC is the "hub": the first one that binds the UDP port. Windows on the same PC
  agree on a single hub through an IPC heartbeat (alphabetically first character name wins).
- //br send <target> <cmd> runs Send on this PC and sends the command over UDP to the other PCs;
  their hub hands it to their local Send addon. @others/@party/@zone are rewritten so they mean
  the same thing on the other PC.
- //br sw / warp shortcuts / run / sge do the same for Superwarp, any command and Sage.
- //br <name> follow is cross-PC follow (ported from FastFollow).
- The receiving hub drops duplicates, and a flood guard turns Bridge off above max_rate msgs/s.
]]

local socket = require('socket')
local config = require('config')

local defaults = {
    port = 13580,                     -- not lan_ipc's 13579, so the two can't fight over it
    peers = '192.168.77.1,192.168.77.2', -- cable IPs (Wi-Fi was 10.0.0.202,10.0.0.5); each PC works out which one is itself
    max_rate = 60,                    -- messages per second before Bridge shuts itself off
    -- what the other PC's hub runs to follow the sender after a cross-PC 'sge ... follow'
    -- ({name} = sender). Change with //br sgefollow <command>, e.g. //br sgefollow /follow {name}
    sge_follow = 'sge follow {name}',
}
local settings = config.load(defaults)

local PROTO = 'BR1'
local DEDUPE_WINDOW = 0.5   -- seconds: copies of the same message inside this window are dropped
local SKIP_TTL = 2          -- seconds a skip mark stays valid
local BIND_RETRY = 5        -- seconds between attempts to become hub
local MAX_RECV_PER_FRAME = 25

-- superwarp's warp-type shortcuts (from superwarp/map/*.lua short_name); //br hp a norg 2 etc.
local WARP_ALIASES = {}
for _, a in ipairs({'hp', 'ho', 'wp', 'wa', 'sg', 'sur', 'ew', 'ea', 'un', 'uy', 'ab', 'aa',
        'pwp', 'pw', 'po', 'ps', 'vw', 'vo', 'spd', 'ca', 'cn', 'mg', 'in', 'inc',
        'li', 'te', 'ap', 'od', 'ody', 'so', 'se', 'we', 'woe'}) do
    WARP_ALIASES[a] = true
end
local HUB_BEAT = 2          -- seconds between hub heartbeats over local IPC
local HUB_TIMEOUT = 6       -- no heartbeat for this long = hub is gone, others may take over

local state = {
    enabled = true,
    debug = false,
    hub = false,
    sock_in = nil,
    sock_out = nil,
    self_ip = nil,
    peers = {},       -- remote PC IPs
    allowed = {},     -- IPs we accept packets from
    seen = {},        -- hub dedupe: key -> time
    skip = {},        -- msg -> expiry time
    rate_start = 0,
    rate_count = 0,
    last_bind_try = -math.huge,
    last_sweep = 0,
    last_beat = 0,
    other_hub = nil,      -- name of another local window that says it is hub
    other_hub_seen = -math.huge,
    start_after = 0,      -- random startup delay so windows loading together don't all grab the port
}

local function now() return socket.gettime() end

local function char_name()
    local p = windower.ffxi.get_player()
    return p and p.name or '?'
end

local function chat(msg, color)
    windower.add_to_chat(color or 207, '[Bridge] ' .. msg)
end

local log_path = windower.addon_path .. 'data/log.txt'
local function log(fmt, ...)
    local f = io.open(log_path, 'a')
    if f then
        f:write(string.format('%s %s/%s %s\n', os.date('%H:%M:%S'), tostring(state.self_ip),
            char_name(), string.format(fmt, ...)))
        f:close()
    end
end

-- Work out our own LAN IP and the list of remote peers from the shared settings
local function setup_peers()
    state.peers, state.allowed, state.self_ip = {}, {}, nil
    local list = settings.peers
    if type(list) == 'table' then
        local t = {}
        for _, v in pairs(list) do t[#t + 1] = tostring(v) end
        list = table.concat(t, ',')
    end
    local candidates = {}
    for ip in tostring(list):gmatch('[^,%s]+') do candidates[#candidates + 1] = ip end

    for _, ip in ipairs(candidates) do
        local u = socket.udp()
        local ok = u:setpeername(ip, settings.port)
        local local_ip = ok and u:getsockname()
        u:close()
        if local_ip and local_ip == ip then
            state.self_ip = ip
        end
    end
    for _, ip in ipairs(candidates) do
        if ip ~= state.self_ip then
            state.peers[#state.peers + 1] = ip
            state.allowed[ip] = true
        end
    end
end

local function try_bind()
    state.last_bind_try = now()
    if now() - state.other_hub_seen < HUB_TIMEOUT then return end
    local s = socket.udp()
    s:settimeout(0)
    local ok = s:setsockname('0.0.0.0', settings.port)  -- not '*': on some PCs that binds IPv6-only '::' and drops IPv4
    if ok then
        state.sock_in = s
        state.hub = true
        chat('This window is now the hub for this PC.')
        log('became hub')
    else
        s:close()
    end
end

local function step_down(winner)
    if state.sock_in then state.sock_in:close() end
    state.sock_in, state.hub = nil, false
    chat('Stepped down as hub; ' .. tostring(winner) .. ' is the hub for this PC.')
    log('stepped down, hub is %s', tostring(winner))
end

-- Flood guard: trip once and stay off until //bridge on
local function rate_ok()
    local t = now()
    if t - state.rate_start >= 1 then
        state.rate_start, state.rate_count = t, 0
    end
    state.rate_count = state.rate_count + 1
    if state.rate_count > settings.max_rate then
        state.enabled = false
        chat(string.format('Over %d msgs/sec - Bridge turned OFF to protect the game. //bridge on to resume.',
            settings.max_rate), 167)
        log('flood guard tripped (%d/s), disabled', state.rate_count)
        return false
    end
    return true
end

local function send_to_peers(body)
    if not state.self_ip then return end
    local payload = PROTO .. '|' .. state.self_ip .. '|' .. body
    for _, ip in ipairs(state.peers) do
        state.sock_out:sendto(payload, ip, settings.port)
    end
end

local function send_to(ip, body)
    if not state.self_ip then return end
    state.sock_out:sendto(PROTO .. '|' .. state.self_ip .. '|' .. body, ip, settings.port)
end

-------------------------------------------------------------------------------
-- Follow: FastFollow-style following that works across both PCs.
-- Movement / zoning / cast-pause logic ported from FastFollow by DiscipleOfEris.
-- The leader broadcasts its position (Bridge IPC on its PC + UDP to the other PC,
-- whose hub re-broadcasts it over Bridge IPC). Followers run toward it.
-------------------------------------------------------------------------------
local packets = require('packets')
local FOLLOW_MIN = 0.75 ^ 2      -- stop this close to the leader (yalms^2)
local FOLLOW_MAX = 50 ^ 2        -- don't chase further than this
local ZONE_SUPPRESS = 3
local ZONE_MIN = 1.0 ^ 2
local POS_INTERVAL = 0.1         -- leader position broadcasts per second = 10
local POS_STALE = 3              -- no position for this long = stand still
local TRAIL_STEP = 1.0 ^ 2       -- leader must move this far before a new breadcrumb
local TRAIL_REACH = 1.5 ^ 2      -- a breadcrumb this close counts as reached
local TRAIL_DIRECT = 3 ^ 2       -- this close to the leader: skip the trail, go straight
local TRAIL_MAX = 600            -- breadcrumbs kept (about 600 yalms of path)

-- Breadcrumbs: followers walk the leader's own path instead of a straight
-- line, so they go around walls and corners the way the leader did.
local trail = {}

local function trail_clear() trail = {} end

local function trail_add(zone, x, y)
    local last = trail[#trail]
    if last and last.zone ~= zone then trail = {} last = nil end
    if last and (x - last.x) ^ 2 + (y - last.y) ^ 2 < TRAIL_STEP then return end
    trail[#trail + 1] = {zone = zone, x = x, y = y}
    if #trail > TRAIL_MAX then table.remove(trail, 1) end
end

-- next point to run at: drop crumbs we've reached (or passed), return the first left
local function trail_next(me)
    local n = #trail
    if n == 0 then return nil end
    -- the furthest crumb we're already standing on: everything up to it is done
    local cut = 0
    for i = n, 1, -1 do
        local c = trail[i]
        if (c.x - me.x) ^ 2 + (c.y - me.y) ^ 2 < TRAIL_REACH then cut = i break end
    end
    if cut > 0 then
        local rest = {}
        for i = cut + 1, n do rest[#rest + 1] = trail[i] end
        trail = rest
    end
    return trail[1]
end

local fol = {
    lead = false,        -- this window is the leader
    name = nil,          -- leader name (lowercase) this window follows
    target = nil,        -- {zone, x, y} last leader position
    target_time = 0,
    running = false,
    casting = nil,
    last_zone = 0,
    last_pos_sent = 0,
    followers = {},      -- who follows this window: lowercase names and/or '@all'
}

local function dist_sq(a, b)
    local dx, dy = b.x - a.x, b.y - a.y
    return dx * dx + dy * dy
end

local function stop_running()
    if fol.running then
        windower.ffxi.run(false)
        fol.running = false
    end
end

-- to every Bridge window on this PC and to the other PC's hub
local function broadcast(body)
    windower.send_ipc_message(body)
    if state.enabled then send_to_peers(body) end
end

local function follow_zone(zone_line, zone_type, zone, x, y)
    coroutine.sleep(0.2 + math.random() * 2.5)
    local me = windower.ffxi.get_mob_by_target('me')
    local info = windower.ffxi.get_info()
    if not me or not info or info.zone ~= zone then return end

    local packet = packets.new('outgoing', 0x05E, {['Zone Line'] = zone_line, ['Type'] = zone_type})
    local pos = {x = x, y = y}
    local i = 0
    while dist_sq(me, pos) > ZONE_MIN and i < 12 do
        coroutine.sleep(0.25)
        me = windower.ffxi.get_mob_by_target('me')
        if not me then return end
        i = i + 1
    end
    if dist_sq(me, pos) <= ZONE_MIN then
        packets.inject(packet)
        fol.last_zone = now()
    end
end

-- returns true if body was a follow message
local function handle_follow(body)
    local kind, rest = body:match('^bridge:(%a+) ?(.*)$')
    if kind == 'ff' or kind == 'ffstop' then
        -- bridge:ff <who> <leader>      who = character name or @all
        -- bridge:ffstop <who> <leader>  leader may be * (stop everything)
        local who, leader = rest:match('^(%S+) (%S+)$')
        if not who then return true end
        local wl, ll, mine = who:lower(), leader:lower(), char_name():lower()

        if kind == 'ff' then
            if ll == mine then
                fol.followers[wl] = true
                fol.lead = true
                chat(wl == '@all' and 'Everyone is following you.' or (wl:sub(1, 1):upper() .. wl:sub(2) .. ' is following you.'))
            elseif wl == mine or wl == '@all' then
                stop_running()
                fol.casting, fol.target = nil, nil; trail_clear()
                fol.name = ll
                chat('Following ' .. leader .. '.')
                log('follow: following %s', leader)
            end
        else
            if ll == mine or ll == '*' then
                if wl == '@all' or ll == '*' then
                    fol.followers = {}
                else
                    fol.followers[wl] = nil
                end
                fol.lead = next(fol.followers) ~= nil
                if ll == mine then
                    chat(wl == '@all' and 'Everyone stopped following you.' or (wl:sub(1, 1):upper() .. wl:sub(2) .. ' stopped following you.'))
                end
            end
            if (wl == mine or wl == '@all') and fol.name and (ll == '*' or ll == fol.name) then
                fol.name, fol.target = nil, nil; trail_clear()
                fol.running = true
                stop_running()
                chat('Stopped following.')
            end
        end
        return true
    elseif kind == 'fpos' then
        local name, zone, x, y = rest:match('^(%S+) (%d+) (%S+) (%S+)$')
        if name and fol.name and name:lower() == fol.name then
            fol.target = {zone = tonumber(zone), x = tonumber(x), y = tonumber(y)}
            fol.target_time = now()
            trail_add(fol.target.zone, fol.target.x, fol.target.y)
        end
        return true
    elseif kind == 'fzone' then
        local name, line, ztype = rest:match('^(%S+) (%d+) (%d+)$')
        if name and fol.name and name:lower() == fol.name and fol.target then
            local t = fol.target
            coroutine.schedule(function()
                follow_zone(tonumber(line), tonumber(ztype), t.zone, t.x, t.y)
            end, 0)
        end
        return true
    end
    return false
end

windower.register_event('prerender', function()
    if not fol.lead and not fol.name then return end
    local t = now()

    if fol.lead then
        if t - fol.last_pos_sent >= POS_INTERVAL then
            local me = windower.ffxi.get_mob_by_target('me')
            local info = windower.ffxi.get_info()
            if me and info then
                fol.last_pos_sent = t
                broadcast(string.format('bridge:fpos %s %d %.2f %.2f', me.name, info.zone, me.x, me.y))
            end
        end
        return
    end

    local me = windower.ffxi.get_mob_by_target('me')
    local info = windower.ffxi.get_info()
    local player = windower.ffxi.get_player()
    if not me or not info or not player then return end

    if fol.casting and t - fol.casting > 12 then fol.casting = nil end  -- safety
    local st = player.status  -- 2/3 = dead, 4 = cutscene/menu event
    if fol.casting or st == 2 or st == 3 or st == 4 or not fol.target or t - fol.target_time > POS_STALE then
        stop_running()
        return
    end

    local d = dist_sq(fol.target, me)
    if fol.target.zone == info.zone and d > FOLLOW_MIN and d < FOLLOW_MAX then
        -- walk the leader's breadcrumbs; straight line when close
        local goal = fol.target
        if d <= TRAIL_DIRECT then
            trail_clear()                  -- caught up: old crumbs are behind us now
        else
            goal = trail_next(me) or fol.target
        end
        local gx, gy = goal.x - me.x, goal.y - me.y
        local len = math.max(0.1, math.sqrt(gx * gx + gy * gy))
        windower.ffxi.run(gx / len, gy / len)
        fol.running = true
    else
        stop_running()
    end
end)

windower.register_event('outgoing chunk', function(id, original, modified, injected, blocked)
    if blocked or id ~= 0x05E then return end
    if fol.lead then
        local p = packets.parse('outgoing', modified)
        broadcast(string.format('bridge:fzone %s %d %d', char_name(), p['Zone Line'], p['Type']))
    end
    if fol.name and now() - fol.last_zone < ZONE_SUPPRESS then
        return true
    end
    fol.last_zone = now()
end)

-- pause while casting / using an item (moving would interrupt it)
windower.register_event('action', function(act)
    if not fol.name then return end
    local p = windower.ffxi.get_player()
    if not p or act.actor_id ~= p.id then return end
    if act.category == 4 or act.category == 5
            or ((act.category == 8 or act.category == 9) and act.param == 28787) then
        fol.casting = nil
    elseif (act.category == 8 or act.category == 9) and act.param == 24931 then
        fol.casting = now()
        stop_running()
    end
end)

-- Same execution rules as the Send addon
local function execute_command(msg)
    if msg:sub(1, 2) == '//' then
        windower.send_command(msg:sub(3))
    elseif msg:sub(1, 1) == '/' then
        windower.send_command('input ' .. msg)
    elseif msg:sub(1, 3) == 'atc' then
        windower.add_to_chat(55, msg:sub(5))
    else
        windower.send_command(msg)
    end
end

-- The hub never receives its own IPC, so it runs Send-format messages itself
local function run_send_locally(body)
    local target, command = body:match('^send (%S+) (.+)$')
    if not target then return end
    target = target:lower()

    if target == '@all' or target == '@a' or target == '@others' or target == '@o' then
        execute_command(command)
        return
    end

    local info = windower.ffxi.get_info()
    local player = windower.ffxi.get_player()
    if not info.logged_in or not player then return end

    if target == player.name:lower() then
        execute_command(command)
    elseif target:sub(1, 1) == '@' then
        local arg = target:sub(2)
        if arg == player.main_job:lower() then
            execute_command(command)
        elseif arg:sub(1, 5) == 'party' then
            local sender = arg:sub(6)
            local party = windower.ffxi.get_party()
            for i = 1, 5 do
                local m = party['p' .. i]
                if m and m.name:lower() == sender then
                    execute_command(command)
                    return
                end
            end
        elseif arg:sub(1, 4) == 'zone' then
            if tonumber(arg:sub(5)) == info.zone then
                execute_command(command)
            end
        end
    end
end

-- A command arrived from another PC. Windower IPC only reaches the same addon, so Bridge
-- can't speak Send's IPC itself; instead it hands the command to this window's Send addon.
local function deliver(body, from_ip)
    if state.debug then log('<- %s: %s', from_ip, body:sub(1, 80)) end
    if body:sub(1, 8) == 'bridge:f' then
        -- follow traffic: pass to the other Bridge windows on this PC, and handle here
        windower.send_ipc_message(body)
        handle_follow(body)
        return
    end
    if body:sub(1, 11) == 'bridge:sge ' then
        -- 'bridge:sge <Sender> <sage args>': run the same Sage command on this PC, and if
        -- it was a follow, make this hub window follow the sender on the other PC
        local sender, sargs = body:sub(12):match('^(%S+) (.+)$')
        if not sender then return end
        windower.send_command('sge ' .. sargs)
        local l = ' ' .. sargs:lower() .. ' '
        if l:find(' follow ', 1, true) then
            local fc = tostring(settings.sge_follow):gsub('{name}', sender)
            coroutine.schedule(function()
                if fc:sub(1, 1) == '/' then
                    windower.send_command('input ' .. fc)
                else
                    windower.send_command(fc)
                end
            end, 1)
            log('sge follow from %s: %s', sender, fc)
        end
        return
    end
    if body:sub(1, 11) == 'bridge:run ' then
        -- one window per PC runs it (e.g. a superwarp 'all' command, which then
        -- covers the rest of that PC by itself)
        windower.send_command(body:sub(12))
        return
    end
    local target, command = body:match('^send (%S+) (.+)$')
    if not target then return end
    local t = target:lower()
    if t == '@all' or t == '@a' or t == '@others' or t == '@o' then
        -- everyone on this PC, including the hub window
        windower.send_command('send @all ' .. command)
    elseif t:match('^@party.') or t:match('^@zone%d') then
        -- party/zone of the sender: Send just relays these; the hub checks itself
        run_send_locally(body)
        windower.send_command('send ' .. target .. ' ' .. command)
    else
        -- character name or @job: Send handles both the hub and the other windows
        windower.send_command('send ' .. target .. ' ' .. command)
    end
end

-- Local IPC -> other PCs
windower.register_event('ipc message', function(msg)
    if msg:sub(1, 7) == 'bridge:' then
        if handle_follow(msg) then return end
        if msg:sub(1, 12) == 'bridge:skip ' then
            state.skip[msg:sub(13)] = now() + SKIP_TTL
        elseif msg:sub(1, 12) == 'bridge:info ' then
            chat(msg:sub(13))
        elseif msg:sub(1, 11) == 'bridge:hub ' then
            local other = msg:sub(12)
            state.other_hub, state.other_hub_seen = other, now()
            -- two hubs on one PC: the alphabetically first name keeps it
            if state.hub and other < char_name() then step_down(other) end
        end
        return
    end

    -- anything else is not ours (Windower IPC only reaches other Bridge windows anyway)
end)

-- Hub: other PCs -> local windows
windower.register_event('prerender', function()
    local t = now()

    if not state.hub and t >= state.start_after and t - state.last_bind_try >= BIND_RETRY then
        try_bind()
    end

    if state.hub and t - state.last_beat >= HUB_BEAT then
        state.last_beat = t
        windower.send_ipc_message('bridge:hub ' .. char_name())
    end

    if t - state.last_sweep >= 5 then
        state.last_sweep = t
        for k, v in pairs(state.seen) do if t - v > DEDUPE_WINDOW then state.seen[k] = nil end end
        for k, v in pairs(state.skip) do if v < t then state.skip[k] = nil end end
    end

    if not state.hub then return end

    for _ = 1, MAX_RECV_PER_FRAME do
        local data, ip = state.sock_in:receivefrom()
        if not data then break end

        local origin, body = data:match('^' .. PROTO .. '|([^|]+)|(.*)$')
        if body and state.allowed[ip] then
            if body == 'bridge:ping' then
                log('ping from %s, sending pong', ip)
                send_to(ip, 'bridge:pong ' .. char_name())
            elseif body:sub(1, 12) == 'bridge:pong ' then
                local text = string.format('Pong from %s (hub: %s)', ip, body:sub(13))
                log(text)
                chat(text)
                windower.send_ipc_message('bridge:info ' .. text)
            elseif state.enabled then
                local key = origin .. '|' .. body
                local last = state.seen[key]
                if not last or t - last > DEDUPE_WINDOW then
                    state.seen[key] = t
                    if rate_ok() then deliver(body, ip) end
                end
            end
        end
    end
end)

windower.register_event('addon command', function(cmd, ...)
    cmd = cmd and cmd:lower() or 'status'
    local args = {...}

    -- //br <name> follow  -> <name> follows me (again = stop)
    -- //br all follow     -> everyone follows me (again = stop); //br follow does the same
    -- //br stop           -> everyone stops following anyone
    if (args[1] and args[1]:lower() == 'follow') or (cmd == 'follow' and not args[1]) then
        local who = (cmd == 'follow') and '@all' or cmd
        if who == 'all' or who == 'a' or who == '@a' then who = '@all' end
        local mine = char_name()
        if who == mine:lower() then
            chat('You cannot follow yourself.', 167)
            return
        end
        local kind = fol.followers[who] and 'ffstop' or 'ff'
        local body = string.format('bridge:%s %s %s', kind, who, mine)
        handle_follow(body)
        broadcast(body)
        return
    elseif cmd == 'stop' or cmd == 'unfollow' then
        handle_follow('bridge:ffstop @all *')
        broadcast('bridge:ffstop @all *')
        chat('Everyone stopped following.')
        return
    end

    if cmd == 'on' then
        state.enabled = true
        state.rate_count = 0
        chat('ON')
    elseif cmd == 'off' then
        state.enabled = false
        chat('OFF (messages are no longer forwarded or delivered)')
    elseif cmd == 'ping' then
        if #state.peers == 0 then
            chat('No peers configured.', 167)
        else
            send_to_peers('bridge:ping')
            log('ping sent to %s', table.concat(state.peers, ', '))
            chat('Ping sent to ' .. table.concat(state.peers, ', ') .. ' - the reply shows on the hub window.')
        end
    elseif cmd == 'send' or cmd == 's' then
        if #args < 2 then
            chat('Usage: //br send <target> <command>   e.g. //br send @all /wave', 167)
            return
        end
        local target = args[1]
        local parts = {}
        for i = 2, #args do
            local a = windower.convert_auto_trans(args[i])
            parts[#parts + 1] = a:find(' ', 1, true) and ('"' .. a .. '"') or a
        end
        local command = table.concat(parts, ' '):gsub('<(%a+)id>', function(ts)
            local mob = windower.ffxi.get_mob_by_target(ts)
            return mob and tostring(mob.id) or ('<' .. ts .. 'id>')
        end)

        -- this PC: let Send do it exactly as //send would
        windower.send_command('send ' .. target .. ' ' .. command)

        -- other PCs: rewrite targets that depend on this window
        local t = target:lower()
        local player = windower.ffxi.get_player()
        local remote = target
        if t == '@others' or t == '@o' then
            remote = '@all'
        elseif (t == '@party' or t == '@p') and player then
            remote = '@party' .. player.name
        elseif (t == '@zone' or t == '@z') then
            remote = '@zone' .. tostring(windower.ffxi.get_info().zone)
        elseif player and t == player.name:lower() then
            return  -- only this character
        end
        if not state.enabled then
            chat('Bridge is OFF; only this PC got the command.', 167)
            return
        end
        if not rate_ok() then return end
        local body = 'send ' .. remote .. ' ' .. command
        if state.debug then log('-> %s', body:sub(1, 80)) end
        send_to_peers(body)
    elseif cmd == 'sw' or cmd == 'superwarp' or cmd == 'run' or WARP_ALIASES[cmd] then
        if #args == 0 and not WARP_ALIASES[cmd] then
            chat('Usage: //br sw <superwarp args>   e.g. //br sw hp all port jeuno', 167)
            chat('       //br run <command>          runs once on this window and once on the other PC', 167)
            return
        end
        local parts = {}
        for i = 1, #args do
            local a = windower.convert_auto_trans(args[i])
            parts[#parts + 1] = a:find(' ', 1, true) and ('"' .. a .. '"') or a
        end
        local command = table.concat(parts, ' ')
        if WARP_ALIASES[cmd] then
            command = cmd .. (command ~= '' and (' ' .. command) or '')  -- e.g. hp a norg 2
        elseif cmd ~= 'run' then
            command = 'sw ' .. command
        end

        windower.send_command(command)  -- this PC, exactly as typed

        if cmd ~= 'run' then
            -- only cross PCs when the warp is for a group (all / party)
            local group = false
            for i = 1, math.min(3, #args) do
                local a = args[i]:lower()
                if a == 'all' or a == 'a' or a == '@all' or a == 'party' or a == 'p' or a == '@party' then
                    group = true
                end
            end
            if not group then return end
        end
        if not state.enabled then
            chat('Bridge is OFF; only this PC got the command.', 167)
            return
        end
        if not rate_ok() then return end
        local body = 'bridge:run ' .. command
        if state.debug then log('-> %s', body:sub(1, 80)) end
        send_to_peers(body)
        chat('Also sent to the other PC: ' .. command)
    elseif cmd == 'sge' or cmd == 'sage' then
        if #args == 0 then
            chat('Usage: //br sge <sage command>   e.g. //br sge all follow', 167)
            return
        end
        local parts = {}
        for i = 1, #args do
            local a = windower.convert_auto_trans(args[i])
            parts[#parts + 1] = a:find(' ', 1, true) and ('"' .. a .. '"') or a
        end
        local sargs = table.concat(parts, ' ')
        windower.send_command('sge ' .. sargs)  -- this PC, as typed
        if not state.enabled then
            chat('Bridge is OFF; only this PC got the command.', 167)
            return
        end
        if not rate_ok() then return end
        local body = 'bridge:sge ' .. char_name() .. ' ' .. sargs
        if state.debug then log('-> %s', body:sub(1, 80)) end
        send_to_peers(body)
        chat('Also sent to the other PC: sge ' .. sargs)
    elseif cmd == 'sgefollow' then
        if args[1] then
            settings.sge_follow = table.concat(args, ' ')
            config.save(settings, 'all')
        end
        chat('Other PC hub follows you with: ' .. tostring(settings.sge_follow) .. '   ({name} = you)')
    elseif cmd == 'debug' then
        local v = args[1] and args[1]:lower()
        if v == 'on' then state.debug = true
        elseif v == 'off' then state.debug = false
        else state.debug = not state.debug end
        chat('Debug logging ' .. (state.debug and 'ON (data/log.txt)' or 'OFF'))
        log('debug %s', state.debug and 'ON' or 'OFF')
    elseif cmd == 'peers' and args[1] then
        settings.peers = table.concat(args, ',')
        config.save(settings, 'all')
        setup_peers()
        chat('Peers saved. Me: ' .. tostring(state.self_ip) .. ' | Others: ' .. table.concat(state.peers, ', '))
    elseif cmd == 'status' then
        log('status: %s, hub=%s, peers=%s', state.enabled and 'ON' or 'OFF', tostring(state.hub), table.concat(state.peers, ','))
        chat(string.format('%s | %s | me: %s | peers: %s | port %d',
            state.enabled and 'ON' or 'OFF',
            state.hub and 'HUB' or ('forwarder, hub is ' .. tostring(state.other_hub)),
            tostring(state.self_ip),
            #state.peers > 0 and table.concat(state.peers, ', ') or 'none',
            settings.port))
    else
        chat('//bridge             - status')
        chat('//bridge on | off    - enable / kill switch')
        chat('//bridge send <target> <cmd> - like //send, but reaches both PCs (//br s for short)')
        chat('//bridge sw <args>   - superwarp on both PCs, e.g. //br sw hp all port jeuno')
        chat('//bridge hp|wp|sg|od|li|ew|un|... <args> - superwarp shortcuts, e.g. //br od a')
        chat('//bridge <name> follow - <name> follows you; again = stop (//br all follow = everyone)')
        chat('//bridge stop        - everyone stops following')
        chat('//bridge sge <args> - Sage command on both PCs, e.g. //br sge all follow')
        chat('//bridge sgefollow <cmd> - how the other PC hub follows you, e.g. /follow {name}')
        chat('//bridge run <cmd> - run a command here and on the other PC hub window')
        chat('//bridge ping        - test the other PC')
        chat('//bridge debug       - log every message to data/log.txt')
        chat('//bridge peers <ip> <ip> ... - set every PC\'s LAN IP')
    end
end)

windower.register_event('unload', function()
    if fol.running then windower.ffxi.run(false) end
    log('unloaded%s', state.hub and ' (was hub)' or '')
    if state.sock_in then state.sock_in:close() end
    if state.sock_out then state.sock_out:close() end
end)

-- Startup
state.sock_out = socket.udp()
state.sock_out:settimeout(0)
setup_peers()
math.randomseed(math.floor(socket.gettime() * 1000) + os.clock() * 1000)
state.start_after = now() + 1 + math.random() * 3   -- listen for an existing hub first
state.last_bind_try = -math.huge
if not state.self_ip then
    chat('Could not find this PC\'s IP in the peers list. Use //bridge peers <ip> <ip>', 167)
else
    chat(string.format('v' .. _addon.version .. ' loaded. Me: %s | Others: %s (picking a hub in a few seconds)',
        state.self_ip, table.concat(state.peers, ', ')))
end
log('loaded')
