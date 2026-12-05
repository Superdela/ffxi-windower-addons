_addon.name     = 'HotSegs'
_addon.author   = 'Psyn'
_addon.version  = '2.7.0'
_addon.commands = {'hotsegs', 'hs'}

local texts  = require('texts')
local config = require('config')

-- Zone ID for Sheol C
local SHEOL_C_ZONE_ID = 298

-- Default HUD configuration
local defaults = {}
defaults.pos = {x = 100, y = 100}
defaults.text = {font = 'Consolas', size = 10, alpha = 255, stroke = {width = 1, alpha = 200}}
defaults.bg = {alpha = 215, red = 14, green = 18, blue = 32}
defaults.padding = 6
defaults.post_delay = 10 -- seconds to wait after zoning out before posting the total
defaults.last_run = {total = 0, time = 0} -- previous run's segments and length (seconds)

local settings = config.load(defaults)

-- State variables
local total_segments = 0
local run_start      = nil
local run_end        = nil
local in_sheol_c     = false
local posting        = false -- run is over, waiting to post the total
local pending_post   = nil
local test_mode      = false -- //hs test outside Sheol C: pause the zone check
local preview        = false -- //hs show: display the HUD anywhere so it can be dragged

-- Small log so Claude can see what happened (addons/HotSegs/data/log.txt)
local function log(msg)
    local f = io.open(windower.addon_path .. 'data/log.txt', 'a')
    if f then
        f:write(os.date('%Y-%m-%d %H:%M:%S') .. '  ' .. msg .. '\n')
        f:close()
    end
end

-- Initialize HUD text object (look matches SortieRadar: dark navy panel)
local hud = texts.new('', settings)

local function style_hud()
    hud:draggable(true)
    hud:font('Consolas')
    hud:size(10)
    hud:bg_color(14, 18, 32)
    hud:bg_alpha(215)
    hud:pad(6)
    hud:stroke_width(1)
    hud:stroke_alpha(160)
end
style_hud()

-- Inline colors (Windower text codes)
local C = {
    title = '\\cs(255,205,90)',
    zone  = '\\cs(90,200,255)',
    label = '\\cs(140,150,175)',
    value = '\\cs(240,240,245)',
    total = '\\cs(110,235,130)',
    last  = '\\cs(255,220,90)',
    dim   = '\\cs(95,105,130)',
    wait  = '\\cs(255,145,70)',
    reset = '\\cr',
}
local function col(c, s) return c .. s .. C.reset end

-- 12345 -> "12,345"
local function commas(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub('(%d%d%d)', '%1,'):reverse()
    return (out:gsub('^,', ''))
end

local function elapsed()
    if not run_start then return 0 end
    return (run_end or os.time()) - run_start
end

local function fmt_time(sec)
    local h = math.floor(sec / 3600)
    local m = math.floor(sec % 3600 / 60)
    local s = sec % 60
    if h > 0 then return ('%d:%02d:%02d'):format(h, m, s) end
    return ('%d:%02d'):format(m, s)
end

local function row(label, value)
    return col(C.label, ('%-7s'):format(label)) .. ' ' .. value
end

-- Update HUD frame visibility and text buffer
local function update_hud()
    if not (in_sheol_c or posting or preview) then
        hud:hide()
        return
    end

    local last = col(C.dim, '--')
    local lr = settings.last_run
    if lr and tonumber(lr.total) and tonumber(lr.total) > 0 then
        last = col(C.last, commas(lr.total)) .. col(C.dim, '  (' .. fmt_time(tonumber(lr.time) or 0) .. ')')
    end

    local lines = {
        col(C.title, 'Mog Segments') .. col(C.dim, '  |  ') .. col(C.zone, 'Sheol C'),
        col(C.dim, string.rep('-', 26)),
        row('Total', col(C.total, commas(total_segments))),
        row('Time', col(C.value, fmt_time(elapsed()))),
        row('Last', last),
    }
    if preview and not (in_sheol_c or posting) then
        lines[#lines + 1] = col(C.dim, string.rep('-', 26))
        lines[#lines + 1] = col(C.wait, 'Drag me, then //hs show')
    end
    if posting then
        lines[#lines + 1] = col(C.dim, string.rep('-', 26))
        lines[#lines + 1] = col(C.wait, 'Run over - posting to party...')
    end

    hud:text(table.concat(lines, '\n'))
    hud:show()
end

-- Reset session variables
local function reset_tracker()
    total_segments = 0
    run_start      = in_sheol_c and os.time() or nil
    run_end        = nil
    update_hud()
end

-- After a delay (lets chat come back after zoning): post the total, save it as
-- the last run, then reset and hide
local function finish_run()
    posting = true
    run_end = os.time()
    update_hud()
    pending_post = coroutine.schedule(function()
        pending_post = nil
        local secs = elapsed()
        if total_segments > 0 then
            if windower.ffxi.get_info().logged_in then
                windower.send_command('input /p Odyssey Sheol C done! Segments gained: '
                    .. commas(total_segments) .. ' (' .. fmt_time(secs) .. ')')
            end
            settings.last_run = {total = total_segments, time = secs}
            config.save(settings)
        end
        log('Run posted: ' .. total_segments .. ' segments in ' .. fmt_time(secs))
        posting = false
        reset_tracker() -- not in Sheol C, so this zeroes the count and hides the HUD
    end, settings.post_delay)
end

-- Single place that handles entering / leaving Sheol C.
-- Called by the zone change event AND by a once-a-second zone check, so the HUD
-- still comes up if the zone change event is missed.
local function sync_zone(zone_id, source)
    if not zone_id or zone_id == 0 then return end
    local now_in = (zone_id == SHEOL_C_ZONE_ID)
    if now_in == in_sheol_c then return end

    if now_in then
        local ws = windower.get_windower_settings()
        local x, y = hud:pos()
        log(('Entered Sheol C (%s) hud pos %s,%s ui %sx%s'):format(source, tostring(x), tostring(y),
            tostring(ws.ui_x_res), tostring(ws.ui_y_res)))
        -- If the saved position is off screen, pull the HUD back on screen
        if x and y and ws.ui_x_res and (x > ws.ui_x_res - 150 or y > ws.ui_y_res - 100 or x < 0 or y < 0) then
            hud:pos(math.max(0, math.min(x, ws.ui_x_res - 250)), math.max(0, math.min(y, ws.ui_y_res - 150)))
            log('HUD was off screen, moved on screen')
        end
        if pending_post then
            coroutine.close(pending_post)
            pending_post = nil
        end
        posting = false
        in_sheol_c = true
        reset_tracker()
    else
        log('Left Sheol C to zone ' .. zone_id .. ' (' .. source .. ')')
        in_sheol_c = false
        finish_run()
    end
end

-- Re-apply our look if config reloads the XML settings (login / char change)
config.register(settings, function()
    style_hud()
    update_hud()
end)

-- Check initial zone on load
local zone_info = windower.ffxi.get_info()
if zone_info and zone_info.logged_in then
    sync_zone(zone_info.zone, 'load')
end

--------------------------------------------------------------------------------
-- Event Callbacks
--------------------------------------------------------------------------------

-- Intercept incoming system text across ALL chat windows with zero delay
windower.register_event('incoming text', function(original, modified, original_mode, modified_mode, blocked)
    if not in_sheol_c then return end

    -- Pattern matches: "You receive 29 moogle segments" or "You receive 100 moogle segments"
    local gained = original:match('[Yy]ou receive (%d+) moogle segments')
                or original:match('[Oo]btained (%d+) [Mm]og [Ss]egments')

    if gained then
        total_segments = total_segments + tonumber(gained)
        update_hud()
    end
end)

-- Once a second: check the zone (backup for missed zone events) and tick the timer
local last_tick = 0
windower.register_event('prerender', function()
    local now = os.time()
    if now == last_tick then return end
    last_tick = now

    local info = windower.ffxi.get_info()
    if info and info.logged_in and not test_mode then
        sync_zone(info.zone, 'poll')
    end
    if in_sheol_c then
        update_hud()
    end
end)

-- Zone transition listener
windower.register_event('zone change', function(new_zone_id, old_zone_id)
    test_mode = false
    sync_zone(new_zone_id, 'event')
end)

-- In-game CLI slash commands
windower.register_event('addon command', function(cmd, ...)
    cmd = cmd and cmd:lower() or 'help'

    if cmd == 'test' then
        if not in_sheol_c then
            test_mode = true
            in_sheol_c = true
            run_start = run_start or os.time()
        end
        total_segments = total_segments + 29
        update_hud()
        windower.add_to_chat(207, 'HotSegs Test: Forced in_sheol_c = true. Added +29 segments.')
    elseif cmd == 'reset' then
        if test_mode then
            -- end the test without posting; the zone check takes over again
            test_mode = false
            in_sheol_c = windower.ffxi.get_info().zone == SHEOL_C_ZONE_ID
        end
        reset_tracker()
        windower.add_to_chat(207, 'HotSegs: Segment count reset to 0.')
    elseif cmd == 'report' then
        windower.send_command('input /p Total Mog Segments this run: ' .. total_segments)
    elseif cmd == 'show' then
        preview = not preview
        if preview then
            -- make sure it starts somewhere visible
            local ws = windower.get_windower_settings()
            local x, y = hud:pos()
            if x and y and ws.ui_x_res and (x > ws.ui_x_res - 150 or y > ws.ui_y_res - 100 or x < 0 or y < 0) then
                hud:pos(100, 100)
            end
            windower.add_to_chat(207, 'HotSegs: HUD shown. Drag it, then //hs show again to save and hide.')
        else
            config.save(settings)
            windower.add_to_chat(207, 'HotSegs: HUD position saved.')
        end
        update_hud()
    elseif cmd == 'save' then
        config.save(settings)
        windower.add_to_chat(207, 'HotSegs: HUD position saved.')
    else
        windower.add_to_chat(207, 'HotSegs Commands:')
        windower.add_to_chat(207, '  //hs test   - Simulates adding 29 segments')
        windower.add_to_chat(207, '  //hs reset  - Resets segment count to 0')
        windower.add_to_chat(207, '  //hs report - Reports current segments to party chat')
        windower.add_to_chat(207, '  //hs show   - Show/hide HUD anywhere to drag it (saves on hide)')
        windower.add_to_chat(207, '  //hs save   - Saves current HUD screen position')
    end
end)
