_addon.name     = 'AminonTP'
_addon.author   = 'Psyn'
_addon.version  = '3.5.0'
_addon.commands = {'atp', 'aminontp'}

local packets = require('packets')
local texts   = require('texts')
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

local hud = texts.new({
    pos = { x = settings.pos.x, y = settings.pos.y },
    text = { size = 9, font = 'Consolas', stroke = { width = 1, alpha = 200 } },
    bg = { alpha = 180, red = 0, green = 0, blue = 0 },
    padding = 6,
    flags = { draggable = true }
})

hud:show()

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
local function update_hud()
    local now = os.time()
    local lines = { '\\cs(0,180,255)[Absorb-TP Cooldowns]\\cr' }
    
    local drk_count = 0
    for name, data in pairs(drk_chars) do
        if data.is_drk then
            drk_count = drk_count + 1
            local is_high = now < (data.high_tp_until or 0)
            local color_prefix = is_high and '\\cs(255,50,50)' or '\\cs(100,200,255)'
            
            local status_str = (data.recast and data.recast > 0) and string.format('%ds', data.recast) or 'READY'

            if data.last_tp and data.last_tp > 0 then
                table.insert(lines, string.format('%s%-10s : %-5s (%d TP)\\cr', color_prefix, name, status_str, data.last_tp))
            else
                table.insert(lines, string.format('%s%-10s : %s\\cr', color_prefix, name, status_str))
            end
        end
    end

    if drk_count == 0 then
        table.insert(lines, '\\cs(150,150,150)No active DRKs found\\cr')
    end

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
        recast = recast_seconds,
        high_tp_until = (drk_chars[player.name] and drk_chars[player.name].high_tp_until) or 0,
        last_tp = tp_drained
    }

    windower.send_ipc_message(msg)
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

    -- Trigger party report if local player was the caster and drained >= threshold
    if is_high and player.name:lower() == caster_name:lower() then
        send_alert(('High TP - Absorb-TP drained %d TP!'):format(tp_drained))
    end

    broadcast_local_status(tp_drained)
end

-----------------------------------------------------------------
-- Action Listener (reads the game's action data, not chat text,
-- so the caster and TP amount are exact and party chat is ignored)
-----------------------------------------------------------------
windower.register_event('action', function(act)
    if not enabled then return end
    -- Category 4 = spell finished casting
    if act.category ~= 4 or act.param ~= ABSORB_TP_SPELL_ID then return end

    local target = act.targets and act.targets[1]
    local action = target and target.actions and target.actions[1]
    if not action then return end

    local caster = windower.ffxi.get_mob_by_id(act.actor_id)
    if not caster or not caster.name then return end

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
-- Frame Loop & IPC Listener
-----------------------------------------------------------------
windower.register_event('prerender', function()
    if not enabled then return end
    local now = os.time()
    if now - last_ipc_broadcast >= 1 then
        broadcast_local_status()
        last_ipc_broadcast = now
    end
    update_hud()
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
        if enabled then hud:show() else hud:hide() end
        windower.add_to_chat(207, ('[AminonTP] Tracker %s.'):format(enabled and 'ENABLED' or 'DISABLED'))
    elseif cmd == 'debug' then
        debug_mode = not debug_mode
        windower.add_to_chat(207, ('[AminonTP] Debug Mode %s.'):format(debug_mode and 'ENABLED' or 'DISABLED'))
    else
        windower.add_to_chat(207, '[AminonTP] Usage: //atp toggle | //atp debug')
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
    windower.add_to_chat(207, '[AminonTP v3.5] Loaded.')
end)