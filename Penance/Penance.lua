_addon.name = 'Penance'
_addon.author = 'Psyn'
_addon.version = '1.1'
_addon.commands = {'penance', 'pen'}

require('luau')
local packets = require('packets')
local texts = require('texts')
local images = require('images')
local config = require('config')

local defaults = {
    pos = {
        x = 500,
        y = 200,
    },
    bar = {
        width = 200,
        height = 14,
    },
    chat_mode = 'p', -- 'p' for /p, 'echo' for windower.add_to_chat
    duration = 100,
}

local settings = config.load(defaults)

-- State
local tracking = false
local start_time = 0
local warned_5s = false
local target_name = ""

-- Text Object Setup
local text_box = texts.new('${name} [${time}s]', {
    pos = {x = settings.pos.x, y = settings.pos.y - 20},
    text = {size = 10, font = 'Consolas', stroke = {width = 1, alpha = 200, red = 0, green = 0, blue = 0}},
    bg = {visible = false},
    flags = {bold = true, draggable = true},
})

-- Background Bar (Dark Gray)
local bg_bar = images.new({
    pos = {x = settings.pos.x, y = settings.pos.y},
    size = {width = settings.bar.width, height = settings.bar.height},
    color = {alpha = 180, red = 35, green = 35, blue = 35},
    draggable = false,
    visible = false,
})

-- Active Fill Bar (Cyan/Teal)
local fill_bar = images.new({
    pos = {x = settings.pos.x, y = settings.pos.y},
    size = {width = settings.bar.width, height = settings.bar.height},
    color = {alpha = 220, red = 40, green = 190, blue = 230},
    draggable = false,
    visible = false,
})

local function set_ui_visibility(visible)
    text_box:visible(visible)
    bg_bar:visible(visible)
    fill_bar:visible(visible)
end

local function send_chat(msg)
    if settings.chat_mode == 'echo' then
        windower.add_to_chat(207, '[Penance] ' .. msg)
    else
        windower.send_command('input /' .. settings.chat_mode .. ' ' .. msg)
    end
end

local function start_penance(target)
    target_name = target or "Target"
    start_time = os.clock()
    tracking = true
    warned_5s = false
    set_ui_visibility(true)
end

local function reset_penance()
    tracking = false
    start_time = 0
    warned_5s = false
    set_ui_visibility(false)
end

-- Check if an ID belongs to you or your party
local function is_party_member(actor_id)
    local player = windower.ffxi.get_player()
    if not player then return false end
    if player.id == actor_id then return true end

    local party = windower.ffxi.get_party()
    if not party then return false end

    for pos = 0, 5 do
        local member = party['p' .. pos]
        if member and member.mob and member.mob.id == actor_id then
            return true
        end
    end
    return false
end

-- Drag Synchronization
text_box:register_event('drag', function(x, y)
    settings.pos.x = x
    settings.pos.y = y + 20
    bg_bar:pos(settings.pos.x, settings.pos.y)
    fill_bar:pos(settings.pos.x, settings.pos.y)
    config.save(settings)
end)

-- Incoming Action Packet (0x028)
windower.register_event('incoming chunk', function(id, data)
    if id == 0x028 then
        local act = packets.parse('incoming', data)

        -- Category 6: Job Ability, Param 16: Chi Blast
        if act.category == 6 and act.param == 16 then
            if is_party_member(act.actor_id) then
                local t_name = "Enemy"
                if act.targets and act.targets[1] then
                    local mob = windower.ffxi.get_mob_by_id(act.targets[1].id)
                    if mob and mob.name then
                        t_name = mob.name
                    end
                end
                start_penance(t_name)
            end
        end
    end
end)

-- Battlemod & Standard Chat Fallback
windower.register_event('incoming text', function(original, modified, mode)
    -- Catches default log and Battlemod simplified lines
    local cleaned = original:strip_format()
    if cleaned:find('Chi Blast') then
        local party = windower.ffxi.get_party()
        local player = windower.ffxi.get_player()

        local is_our_action = false
        if player and cleaned:find(player.name) then
            is_our_action = true
        elseif party then
            for pos = 0, 5 do
                local member = party['p' .. pos]
                if member and member.name and cleaned:find(member.name) then
                    is_our_action = true
                    break
                end
            end
        end

        if is_our_action and (os.clock() - start_time > 3) then
            local current_target = windower.ffxi.get_mob_by_target('t')
            local t_name = current_target and current_target.name or "Target"
            start_penance(t_name)
        end
    end
end)

-- Frame Render Loop
windower.register_event('prerender', function()
    if not tracking then return end

    local elapsed = os.clock() - start_time
    local remaining = math.max(0, settings.duration - elapsed)
    local pct = remaining / settings.duration

    fill_bar:size(math.floor(settings.bar.width * pct), settings.bar.height)

    text_box.name = target_name
    text_box.time = string.format('%.1f', remaining)

    if remaining <= 5 and not warned_5s then
        warned_5s = true
        send_chat(string.format('Penance on [%s] wearing off in 5s!', target_name))
    end

    if remaining <= 0 then
        send_chat(string.format('Penance on [%s] has EXPIRED!', target_name))
        reset_penance()
    end
end)

windower.register_event('zone change', function()
    reset_penance()
end)

-- CLI Commands
windower.register_event('addon command', function(cmd, ...)
    local args = {...}
    cmd = cmd and cmd:lower() or 'help'

    if cmd == 'test' then
        start_penance("Training Dummy")
    elseif cmd == 'stop' or cmd == 'reset' then
        reset_penance()
        windower.add_to_chat(207, '[Penance] Tracker reset.')
    elseif cmd == 'chat' then
        if args[1] then
            settings.chat_mode = args[1]:lower()
            config.save(settings)
            windower.add_to_chat(207, '[Penance] Output channel set to: /' .. settings.chat_mode)
        else
            windower.add_to_chat(207, '[Penance] Current chat channel: /' .. settings.chat_mode)
        end
    elseif cmd == 'pos' and tonumber(args[1]) and tonumber(args[2]) then
        settings.pos.x = tonumber(args[1])
        settings.pos.y = tonumber(args[2])
        text_box:pos(settings.pos.x, settings.pos.y - 20)
        bg_bar:pos(settings.pos.x, settings.pos.y)
        fill_bar:pos(settings.pos.x, settings.pos.y)
        config.save(settings)
        windower.add_to_chat(207, string.format('[Penance] Position updated to (%d, %d)', settings.pos.x, settings.pos.y))
    else
        windower.add_to_chat(207, 'Penance commands:')
        windower.add_to_chat(207, '  //pen test       - Simulate a 100s Penance timer')
        windower.add_to_chat(207, '  //pen stop       - Stop and hide the current timer')
        windower.add_to_chat(207, '  //pen chat <cmd> - Change report channel (e.g., p, echo, l, t)')
        windower.add_to_chat(207, '  //pen pos <x> <y>- Set screen coordinates')
    end
end)