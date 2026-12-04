_addon.name     = 'HotSegs'
_addon.author   = 'Psyn'
_addon.version  = '2.5.0'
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

local settings = config.load(defaults)

-- State variables
local total_segments = 0
local gain_count     = 0
local last_gain      = 0
local run_start      = nil
local run_end        = nil
local in_sheol_c     = false
local posting        = false -- run is over, waiting to post the total
local pending_post   = nil

-- Initialize HUD text object (look matches SortieRadar: dark navy panel)
local hud = texts.new('', settings)
hud:draggable(true)
hud:font('Consolas')
hud:size(10)
hud:bg_color(14, 18, 32)
hud:bg_alpha(215)
hud:pad(6)
hud:stroke_width(1)
hud:stroke_alpha(160)

-- Inline colors (Windower text codes)
local C = {
    title = '\\cs(255,205,90)',
    zone  = '\\cs(90,200,255)',
    label = '\\cs(140,150,175)',
    value = '\\cs(240,240,245)',
    total = '\\cs(110,235,130)',
    gain  = '\\cs(255,220,90)',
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
    if not (in_sheol_c or posting) then
        hud:hide()
        return
    end

    local secs = elapsed()
    local last = '--'
    if gain_count > 0 then
        last = col(C.gain, '+' .. last_gain) .. col(C.dim, '  (' .. gain_count .. 'x)')
    end

    local lines = {
        col(C.title, 'Mog Segments') .. col(C.dim, '  |  ') .. col(C.zone, 'Sheol C'),
        col(C.dim, string.rep('-', 26)),
        row('Total', col(C.total, commas(total_segments))),
        row('Last', last),
        row('Time', col(C.value, fmt_time(secs))),
    }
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
    gain_count     = 0
    last_gain      = 0
    run_start      = in_sheol_c and os.time() or nil
    run_end        = nil
    update_hud()
end

-- Check initial zone on load
local zone_info = windower.ffxi.get_info()
if zone_info and zone_info.zone == SHEOL_C_ZONE_ID then
    in_sheol_c = true
    reset_tracker()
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
        last_gain = tonumber(gained)
        gain_count = gain_count + 1
        total_segments = total_segments + last_gain
        update_hud()
    end
end)

-- Tick the run timer once per second
local last_tick = 0
windower.register_event('prerender', function()
    if not in_sheol_c then return end
    local now = os.time()
    if now ~= last_tick then
        last_tick = now
        update_hud()
    end
end)

-- After a delay (lets chat come back after zoning): post the total, then reset and hide
local function finish_run()
    posting = true
    run_end = os.time()
    update_hud()
    pending_post = coroutine.schedule(function()
        pending_post = nil
        if total_segments > 0 and windower.ffxi.get_info().logged_in then
            windower.send_command('input /p Odyssey Sheol C done! Segments gained: ' .. total_segments
                .. ' (' .. fmt_time(elapsed()) .. ')')
        end
        posting = false
        reset_tracker() -- not in Sheol C, so this zeroes the count and hides the HUD
    end, settings.post_delay)
end

-- Zone transition listener
windower.register_event('zone change', function(new_zone_id, old_zone_id)
    if new_zone_id == SHEOL_C_ZONE_ID then
        if pending_post then
            coroutine.close(pending_post)
            pending_post = nil
        end
        posting = false
        in_sheol_c = true
        reset_tracker()
    elseif in_sheol_c then
        -- Leaving Sheol C (exit, warp or homepoint): keep the count and HUD as they are
        -- until the total has been posted.
        in_sheol_c = false
        finish_run()
    end
end)

-- In-game CLI slash commands
windower.register_event('addon command', function(cmd, ...)
    cmd = cmd and cmd:lower() or 'help'

    if cmd == 'test' then
        if not in_sheol_c then
            in_sheol_c = true
            run_start = run_start or os.time()
        end
        last_gain = 29
        gain_count = gain_count + 1
        total_segments = total_segments + 29
        update_hud()
        windower.add_to_chat(207, 'HotSegs Test: Forced in_sheol_c = true. Added +29 segments.')
    elseif cmd == 'reset' then
        reset_tracker()
        windower.add_to_chat(207, 'HotSegs: Segment count reset to 0.')
    elseif cmd == 'report' then
        windower.send_command('input /p Total Mog Segments this run: ' .. total_segments)
    elseif cmd == 'save' then
        config.save(settings)
        windower.add_to_chat(207, 'HotSegs: HUD position saved.')
    else
        windower.add_to_chat(207, 'HotSegs Commands:')
        windower.add_to_chat(207, '  //hs test   - Simulates adding 29 segments')
        windower.add_to_chat(207, '  //hs reset  - Resets segment count to 0')
        windower.add_to_chat(207, '  //hs report - Reports current segments to party chat')
        windower.add_to_chat(207, '  //hs save   - Saves current HUD screen position')
    end
end)
