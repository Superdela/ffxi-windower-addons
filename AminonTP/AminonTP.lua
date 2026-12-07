_addon.name     = 'AminonTP'
_addon.author   = 'Psyn'
_addon.version  = '3.9.0'
_addon.commands = {'atp', 'aminontp'}

local packets = require('packets')
local texts   = require('texts')
local images  = require('images')
local config  = require('config')

-- Configuration
local TP_THRESHOLD = 320
local ABSORB_TP_SPELL_ID = 275
local DRK_JOB_ID = 8

local enabled = true
local debug_mode = false

local drk_chars = {}

-- Anti-Spam Debounce Lock (Stores timestamp of last report)
local last_report_time = 0
local DEBOUNCE_DELAY = 3 -- Seconds between allowed reports

local defaults = { pos = { x = 1250, y = 1100 } }
local settings = config.load(defaults)

-- B2 style (matches Errand / Gambit): navy glass, gold title, cyan frame
local hud = texts.new({
    pos = { x = settings.pos.x, y = settings.pos.y },
    text = { size = 10, font = 'Consolas', stroke = { width = 1, alpha = 150, red = 2, green = 6, blue = 16 } },
    bg = { alpha = 225, red = 7, green = 16, blue = 34 },
    padding = 8,
    flags = { draggable = true }
})

-- Thin frame drawn around the box: gold accent on top, cyan edges
local function new_bar(r, g, b, a)
    return images.new({ color = { alpha = a, red = r, green = g, blue = b },
                        size = { width = 1, height = 1 }, draggable = false })
end
local frame = {
    top    = new_bar(240, 223, 168, 230), -- gold
    left   = new_bar(47, 208, 255, 120),  -- cyan
    right  = new_bar(47, 208, 255, 120),
    bottom = new_bar(47, 208, 255, 120),
}
local frame_key = ''

local function update_frame(visible)
    if not visible then
        if frame_key ~= 'hidden' then
            for _, bar in pairs(frame) do bar:hide() end
            frame_key = 'hidden'
        end
        return
    end
    local x, y = hud:pos()
    local w, h = hud:extents()
    if not w or w == 0 then return end
    local key = x .. ':' .. y .. ':' .. w .. ':' .. h
    if key == frame_key then return end
    frame_key = key
    frame.top:pos(x, y);            frame.top:size(w, 2)
    frame.left:pos(x, y);           frame.left:size(1, h)
    frame.right:pos(x + w - 1, y);  frame.right:size(1, h)
    frame.bottom:pos(x, y + h - 1); frame.bottom:size(w, 1)
    for _, bar in pairs(frame) do bar:show() end
end

-- Sortie zones: Outer Ra'Kaznar [U1], [U2], [U3]
local SORTIE_ZONES = { [275] = true, [133] = true, [189] = true }

local function in_sortie()
    local info = windower.ffxi.get_info()
    return info and info.logged_in and SORTIE_ZONES[info.zone] or false
end

-- 'auto' = Sortie only, 'show' = everywhere, 'hide' = box hidden (alerts still work in Sortie)
local show_mode = 'auto'

local function tracking_active()
    if show_mode == 'show' then
        local info = windower.ffxi.get_info()
        return info and info.logged_in or false
    end
    return in_sortie()
end

-----------------------------------------------------------------
-- Check DRK Status
-----------------------------------------------------------------
local function is_local_player_drk()
    local player = windower.ffxi.get_player()
    if not player then return false end
    return player.main_job_id == DRK_JOB_ID or player.sub_job_id == DRK_JOB_ID
end

-----------------------------------------------------------------
-- Render HUD
-----------------------------------------------------------------
local C = {
    gold  = '\\cs(240,223,168)',
    cyan  = '\\cs(142,234,255)',
    pale  = '\\cs(207,230,255)',
    muted = '\\cs(127,184,208)',
    dim   = '\\cs(60,110,140)',
    ok    = '\\cs(95,255,176)',
    warn  = '\\cs(255,196,106)',
    bad   = '\\cs(255,138,138)',
    r     = '\\cr',
}
local RULE = C.dim .. string.rep('-', 30) .. C.r

local function update_hud()
    local now = os.time()
    local lines = {
        C.gold .. '<> A B S O R B - T P' .. C.r,
        RULE,
    }

    local names = {}
    for name, data in pairs(drk_chars) do
        if data.is_drk then table.insert(names, name) end
    end
    table.sort(names)

    for _, name in ipairs(names) do
        local data = drk_chars[name]
        local is_high = now < (data.high_tp_until or 0)

        -- Cooldown column: only known for characters running the addon
        local status
        if not data.live then
            status = C.dim .. '  --  ' .. C.r
        elseif data.recast and data.recast > 0 then
            status = C.warn .. string.format('%5ds', data.recast) .. C.r
        else
            status = C.ok .. 'READY ' .. C.r
        end

        local tp = ''
        if data.last_tp and data.last_tp > 0 then
            local tc = is_high and C.bad or (data.last_tp >= TP_THRESHOLD and C.gold or C.muted)
            tp = tc .. string.format('%5d TP', data.last_tp) .. C.r
        end

        local dot  = is_high and C.bad .. '!' or (data.live and C.cyan .. '*' or C.dim .. '*')
        local nm   = (is_high and C.bad or C.pale) .. string.format('%-12s', name)
        table.insert(lines, dot .. C.r .. ' ' .. nm .. C.r .. ' ' .. status .. ' ' .. tp)
    end

    if #names == 0 then
        table.insert(lines, C.muted .. '  No DRKs in party' .. C.r)
    end

    table.insert(lines, RULE)
    table.insert(lines, C.dim .. 'alert at ' .. C.r .. C.gold .. TP_THRESHOLD .. C.r .. C.dim .. ' TP' .. C.r)

    hud:text(table.concat(lines, '\n'))
end

-----------------------------------------------------------------
-- Send Party Alert (With Debounce Check)
-----------------------------------------------------------------
local function send_alert(message)
    local now = os.time()
    
    -- Block if we reported within the last 3 seconds
    if now - last_report_time < DEBOUNCE_DELAY then
        return
    end
    
    last_report_time = now

    local party = windower.ffxi.get_party()
    if party and party.p1 then
        windower.send_command('input /p ' .. message)
    else
        windower.add_to_chat(123, '[AminonTP Alert] ' .. message)
    end
end

-----------------------------------------------------------------
-- Broadcast Status via IPC
-----------------------------------------------------------------
local last_ipc_broadcast = 0
local function broadcast_local_status(tp_drained)
    local player = windower.ffxi.get_player()
    if not player then return end

    local is_drk = is_local_player_drk()
    if not is_drk then return end

    local recasts = windower.ffxi.get_spell_recasts()
    local recast_seconds = 0
    if recasts and recasts[ABSORB_TP_SPELL_ID] then
        recast_seconds = math.ceil(recasts[ABSORB_TP_SPELL_ID] / 60)
    end

    tp_drained = tp_drained or (drk_chars[player.name] and drk_chars[player.name].last_tp or 0)

    local msg = string.format('AminonTP:UPDATE:%s:%s:%d:%d',
        player.name,
        is_drk and '1' or '0',
        recast_seconds,
        tp_drained
    )

    drk_chars[player.name] = {
        is_drk = is_drk,
        live = true,
        recast = recast_seconds,
        high_tp_until = (drk_chars[player.name] and drk_chars[player.name].high_tp_until) or 0,
        last_tp = tp_drained
    }

    windower.send_ipc_message(msg)
end

-----------------------------------------------------------------
-- Party / Alliance Helpers
-----------------------------------------------------------------
local PARTY_KEYS    = { 'p0', 'p1', 'p2', 'p3', 'p4', 'p5' }
local ALLIANCE_KEYS = { 'a10', 'a11', 'a12', 'a13', 'a14', 'a15',
                        'a20', 'a21', 'a22', 'a23', 'a24', 'a25' }

-- Returns: set of alliance names (incl. own party), sorted list of own-party names
local function get_party_names()
    local all, mine = {}, {}
    local party = windower.ffxi.get_party()
    if not party then return all, mine end
    for _, k in ipairs(PARTY_KEYS) do
        local m = party[k]
        if m and m.name then
            all[m.name] = true
            table.insert(mine, m.name)
        end
    end
    for _, k in ipairs(ALLIANCE_KEYS) do
        local m = party[k]
        if m and m.name then all[m.name] = true end
    end
    table.sort(mine)
    return all, mine
end

-----------------------------------------------------------------
-- Reporter Order
-- The caster reports instantly. Everyone else waits a turn based on
-- alphabetical order in the party (1s, 2s, ...). As soon as any alert
-- shows up in party chat, everyone still waiting cancels. So exactly
-- one person posts, even if the caster doesn't have the addon.
-----------------------------------------------------------------
local REPORT_STEP = 1 -- seconds between each person's turn
local pending_alert = nil

local function report_delay(caster_name)
    local player = windower.ffxi.get_player()
    if player.name == caster_name then return 0 end
    local _, mine = get_party_names()
    local rank = 0
    for _, name in ipairs(mine) do
        if name ~= caster_name then
            rank = rank + 1
            if name == player.name then break end
        end
    end
    return rank * REPORT_STEP
end

-----------------------------------------------------------------
-- Process Absorb-TP Event
-----------------------------------------------------------------
local function handle_absorb_tp_event(caster_name, tp_drained)
    local player = windower.ffxi.get_player()
    if not player then return end

    local now = os.time()
    local is_high = tp_drained >= TP_THRESHOLD

    if not drk_chars[caster_name] then
        drk_chars[caster_name] = { is_drk = true }
    end

    drk_chars[caster_name].last_tp = tp_drained
    if is_high then
        drk_chars[caster_name].high_tp_until = now + 10
    end

    if is_high then
        local message = ('High TP - %s Absorb-TP drained %d TP!'):format(caster_name, tp_drained)
        local delay = report_delay(caster_name)
        if delay == 0 then
            send_alert(message)
        else
            -- Wait our turn; cancelled if someone else posts the alert first
            if pending_alert then pending_alert.cancelled = true end
            local job = { cancelled = false }
            pending_alert = job
            coroutine.schedule(function()
                if not job.cancelled then send_alert(message) end
                if pending_alert == job then pending_alert = nil end
            end, delay)
        end
    end

    if player.name == caster_name then
        broadcast_local_status(tp_drained)
    end
end

-----------------------------------------------------------------
-- Action Listener (reads the game's action data, not chat text,
-- so the caster and TP amount are exact and party chat is ignored)
-----------------------------------------------------------------
windower.register_event('action', function(act)
    if not enabled or not tracking_active() then return end
    -- Category 4 = spell finished casting
    if act.category ~= 4 or act.param ~= ABSORB_TP_SPELL_ID then return end

    local target = act.targets and act.targets[1]
    local action = target and target.actions and target.actions[1]
    if not action then return end

    local caster = windower.ffxi.get_mob_by_id(act.actor_id)
    if not caster or not caster.name then return end

    -- Only party / alliance members (skips monsters and outsiders)
    local members = get_party_names()
    if not members[caster.name] then return end

    if debug_mode then
        windower.add_to_chat(207, string.format('[AminonTP Debug] %s Absorb-TP msg=%d param=%d',
            caster.name, action.message or -1, action.param or -1))
    end

    -- Message 454 = "<n> TP drained from <target>"
    if action.message == 454 and (action.param or 0) > 0 then
        handle_absorb_tp_event(caster.name, action.param)
    end
end)

-----------------------------------------------------------------
-- Someone already posted the alert: cancel our pending turn
-----------------------------------------------------------------
windower.register_event('incoming text', function(original)
    if original:find('Absorb%-TP drained', 1) and original:find('High TP', 1, true) then
        if pending_alert then
            pending_alert.cancelled = true
            pending_alert = nil
        end
        last_report_time = os.time()
    end
end)

-----------------------------------------------------------------
-- Frame Loop & IPC Listener
-----------------------------------------------------------------
local function tick()
    -- Only active inside Sortie (or everywhere after //atp show)
    if not tracking_active() then
        hud:hide()
        return
    end

    broadcast_local_status()

    -- Drop anyone no longer in the party / alliance
    local members = get_party_names()
    for name in pairs(drk_chars) do
        if not members[name] then drk_chars[name] = nil end
    end

    update_hud()
    if show_mode == 'hide' then hud:hide() else hud:show() end
end

windower.register_event('prerender', function()
    if enabled then
        local now = os.time()
        if now - last_ipc_broadcast >= 1 then
            last_ipc_broadcast = now
            tick()
        end
    end
    -- Keep the frame glued to the box (follows while dragging)
    update_frame(enabled and hud:visible())
end)

windower.register_event('ipc message', function(msg)
    local prefix, cmd, sender, is_drk_str, recast_str, tp_str = msg:match('^([^:]+):([^:]+):([^:]+):(%d):(%d+):(%d+)$')
    if prefix == 'AminonTP' and cmd == 'UPDATE' and sender then
        local is_drk = (is_drk_str == '1')
        local recast = tonumber(recast_str) or 0
        local tp = tonumber(tp_str) or 0

        local existing = drk_chars[sender] or {}
        drk_chars[sender] = {
            is_drk = is_drk,
            live = true,
            recast = recast,
            high_tp_until = existing.high_tp_until or 0,
            last_tp = (tp > 0) and tp or existing.last_tp
        }
    end
end)

-----------------------------------------------------------------
-- Commands & Housekeeping
-----------------------------------------------------------------
windower.register_event('addon command', function(cmd, ...)
    cmd = cmd and cmd:lower()
    if cmd == 'toggle' then
        enabled = not enabled
        if not enabled then hud:hide() end -- shows again inside Sortie
        windower.add_to_chat(207, ('[AminonTP] Tracker %s.'):format(enabled and 'ENABLED' or 'DISABLED'))
    elseif cmd == 'show' or cmd == 'hide' or cmd == 'auto' then
        show_mode = cmd
        last_ipc_broadcast = 0 -- refresh the box on the next frame
        local msg = {
            show = 'Box shown everywhere. //atp auto = Sortie only.',
            hide = 'Box hidden. Alerts still work in Sortie. //atp auto = back to normal.',
            auto = 'Box shows in Sortie only.',
        }
        windower.add_to_chat(207, '[AminonTP] ' .. msg[cmd])
    elseif cmd == 'debug' then
        debug_mode = not debug_mode
        windower.add_to_chat(207, ('[AminonTP] Debug Mode %s.'):format(debug_mode and 'ENABLED' or 'DISABLED'))
    else
        windower.add_to_chat(207, '[AminonTP] Usage: //atp show | hide | auto | toggle | debug')
    end
end)

-- Save the box position if it moved (only works while logged in)
local function save_position()
    if not windower.ffxi.get_info().logged_in then return end
    local x, y = hud:pos_x(), hud:pos_y()
    if x ~= settings.pos.x or y ~= settings.pos.y then
        settings.pos.x = x
        settings.pos.y = y
        config.save(settings)
    end
end

-- Save as soon as the left mouse button is released after a drag
windower.register_event('mouse', function(type)
    if type == 2 then
        save_position()
    end
end)

-- When settings reload (login / character change), move the box to that character's spot
config.register(settings, function(s)
    hud:pos(s.pos.x, s.pos.y)
end)

windower.register_event('unload', save_position)

windower.register_event('load', function()
    broadcast_local_status()
    windower.add_to_chat(207, '[AminonTP v3.9] Loaded.')
end)