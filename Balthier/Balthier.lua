_addon.name = 'Balthier'
_addon.author = 'Psyn'
_addon.version = '0.0.3'
_addon.commands = {'balthier', 'bal'}

local config = require('config')

local defaults = {
    active   = {fps = 1, clip = 1},    -- 60 FPS, full draw distance
    inactive = {fps = 5, clip = 0.2},  -- 12 FPS, short draw distance
}
local settings = config.load(defaults)

local function apply(state, is_focused)
    windower.send_command('config FrameRateDivisor ' .. state.fps)
    windower.send_command('config ClippingPlane ' .. state.clip)

    if is_focused then
        local player = windower.ffxi.get_player()
        local name = player and player.name or 'Focused Window'
        windower.add_to_chat(207, ('[Balthier] %s active: 60 FPS'):format(name))
    end
end

local function refresh()
    if windower.has_focus() then
        apply(settings.active, true)
    else
        apply(settings.inactive, false)
    end
end

windower.register_event('gain focus', function() apply(settings.active, true) end)
windower.register_event('lose focus', function() apply(settings.inactive, false) end)
windower.register_event('load', refresh)
windower.register_event('login', refresh)

-- Back to full settings if the addon is unloaded
windower.register_event('unload', function()
    windower.send_command('config FrameRateDivisor 1')
    windower.send_command('config ClippingPlane 1')
end)

-- //bal clip <active> <inactive>   e.g. //bal clip 1 0.2
windower.register_event('addon command', function(cmd, a, b)
    cmd = cmd and cmd:lower()
    if cmd == 'clip' and tonumber(a) and tonumber(b) then
        settings.active.clip = tonumber(a)
        settings.inactive.clip = tonumber(b)
        config.save(settings, 'all')
        refresh()
        windower.add_to_chat(207, ('[Balthier] Clip: active %s, inactive %s'):format(a, b))
    else
        windower.add_to_chat(207, ('[Balthier] Clip: active %s, inactive %s'):format(
            settings.active.clip, settings.inactive.clip))
        windower.add_to_chat(207, '[Balthier] Usage: //bal clip <active> <inactive>')
    end
end)
