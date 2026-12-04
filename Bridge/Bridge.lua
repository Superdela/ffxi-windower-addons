_addon.name = 'Bridge'
_addon.author = 'Psyn'
_addon.version = '1.0.0'
_addon.commands = {'bridge', 'br'}

--[[
Bridge: carries Windower IPC messages (Send, SendAllTarget, Superwarp, ...) between PCs on the LAN.

How it works
- One window per PC is the "hub": the first one that manages to bind the UDP port. It receives
  network messages and hands them to that PC's other windows over normal IPC.
- Every window forwards the local IPC messages it sees to the other PCs. The receiving hub drops
  duplicates, so a message is delivered once no matter how many windows forwarded it.
- Before delivering, the hub sends a "skip" mark so the windows that receive the message don't
  forward it back. This is what stops the echo storm that crashed lan_ipc.
- A window can't receive its own IPC, so the hub runs Send-format messages itself.

Limits
- A message only leaves a PC if at least one OTHER window on that PC sees it, so a PC running a
  single window can receive but not send.
- On the receiving PC, the hub window only gets Send/SendAllTarget messages; all other windows
  get everything.
]]

local socket = require('socket')
local config = require('config')

local defaults = {
    port = 13580,                     -- not lan_ipc's 13579, so the two can't fight over it
    peers = '10.0.0.202,10.0.0.5',    -- every PC's LAN IP; each PC works out which one is itself
    max_rate = 60,                    -- messages per second before Bridge shuts itself off
}
local settings = config.load(defaults)

local PROTO = 'BR1'
local DEDUPE_WINDOW = 0.5   -- seconds: copies of the same message inside this window are dropped
local SKIP_TTL = 2          -- seconds a skip mark stays valid
local BIND_RETRY = 5        -- seconds between attempts to become hub
local MAX_RECV_PER_FRAME = 25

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
    local s = socket.udp()
    s:settimeout(0)
    local ok = s:setsockname('*', settings.port)
    if ok then
        state.sock_in = s
        state.hub = true
        chat('This window is now the hub for this PC.')
        log('became hub')
    else
        s:close()
    end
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

local function deliver(body, from_ip)
    if state.debug then log('<- %s: %s', from_ip, body:sub(1, 80)) end
    windower.send_ipc_message('bridge:skip ' .. body)  -- local windows: don't forward this back
    windower.send_ipc_message(body)
    run_send_locally(body)
end

-- Local IPC -> other PCs
windower.register_event('ipc message', function(msg)
    if msg:sub(1, 7) == 'bridge:' then
        if msg:sub(1, 12) == 'bridge:skip ' then
            state.skip[msg:sub(13)] = now() + SKIP_TTL
        elseif msg:sub(1, 12) == 'bridge:info ' then
            chat(msg:sub(13))
        end
        return
    end

    local exp = state.skip[msg]
    if exp then
        state.skip[msg] = nil
        if exp >= now() then return end
    end

    if not state.enabled or #state.peers == 0 then return end
    if not rate_ok() then return end
    if state.debug then log('-> %s', msg:sub(1, 80)) end
    send_to_peers(msg)
end)

-- Hub: other PCs -> local windows
windower.register_event('prerender', function()
    local t = now()

    if not state.hub and t - state.last_bind_try >= BIND_RETRY then
        try_bind()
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
                send_to(ip, 'bridge:pong ' .. char_name())
            elseif body:sub(1, 12) == 'bridge:pong ' then
                local text = string.format('Pong from %s (hub: %s)', ip, body:sub(13))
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
            chat('Ping sent to ' .. table.concat(state.peers, ', ') .. ' - the reply shows on the hub window.')
        end
    elseif cmd == 'debug' then
        state.debug = not state.debug
        chat('Debug logging ' .. (state.debug and 'ON (data/log.txt)' or 'OFF'))
    elseif cmd == 'peers' and args[1] then
        settings.peers = table.concat(args, ',')
        config.save(settings, 'all')
        setup_peers()
        chat('Peers saved. Me: ' .. tostring(state.self_ip) .. ' | Others: ' .. table.concat(state.peers, ', '))
    elseif cmd == 'status' then
        chat(string.format('%s | %s | me: %s | peers: %s | port %d',
            state.enabled and 'ON' or 'OFF',
            state.hub and 'HUB' or 'forwarder',
            tostring(state.self_ip),
            #state.peers > 0 and table.concat(state.peers, ', ') or 'none',
            settings.port))
    else
        chat('//bridge             - status')
        chat('//bridge on | off    - enable / kill switch')
        chat('//bridge ping        - test the other PC')
        chat('//bridge debug       - log every message to data/log.txt')
        chat('//bridge peers <ip> <ip> ... - set every PC\'s LAN IP')
    end
end)

windower.register_event('unload', function()
    if state.sock_in then state.sock_in:close() end
    if state.sock_out then state.sock_out:close() end
end)

-- Startup
state.sock_out = socket.udp()
state.sock_out:settimeout(0)
setup_peers()
try_bind()
if not state.self_ip then
    chat('Could not find this PC\'s IP in the peers list. Use //bridge peers <ip> <ip>', 167)
else
    chat(string.format('Loaded as %s. Me: %s | Others: %s',
        state.hub and 'HUB' or 'forwarder', state.self_ip, table.concat(state.peers, ', ')))
end
log('loaded (%s)', state.hub and 'hub' or 'forwarder')
