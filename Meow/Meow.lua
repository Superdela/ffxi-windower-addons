_addon.name = 'Meow'
_addon.author = 'Psyn'
_addon.version = '1.2'
_addon.commands = {'meow'}

local running = false
local prng_state = nil

-- Custom 32-bit Linear Congruential Generator (LCG)
-- Completely avoids standard Lua math.random seed collisions across clients
local function init_prng()
    local player = windower.ffxi.get_player()
    local name_hash = 0
    local char_id = (player and player.id) or 0

    if player and player.name then
        for i = 1, #player.name do
            name_hash = (name_hash * 31 + string.byte(player.name, i)) % 2147483647
        end
    end

    -- Mix high-precision clock, time, char_id, and name hash into a 31-bit positive integer
    local time_component = math.floor((os.clock() * 100000) % 100000)
    prng_state = (os.time() + time_component + char_id + name_hash) % 2147483647

    -- Warm up the sequence
    for _ = 1, 10 do
        prng_state = (prng_state * 16807) % 2147483647
    end
end

-- Generates a pseudo-random integer between min and max
local function custom_random(min, max)
    if not prng_state then init_prng() end
    prng_state = (prng_state * 16807) % 2147483647
    local normalized = (prng_state - 1) / 2147483646
    return math.floor(min + normalized * (max - min + 1))
end

-- Pick a random delay between 1 and 10 minutes (60 to 600 seconds)
local function get_random_delay()
    return custom_random(60, 600)
end

-- Main loop
local function meow_loop()
    while running do
        local delay = get_random_delay()
        windower.add_to_chat(207, string.format('[Meow] Next meow in %d min %d sec.', math.floor(delay / 60), delay % 60))
        
        coroutine.sleep(delay)
        
        if running then
            windower.send_command('input /p Meow')
        end
    end
end

-- Command handler
windower.register_event('addon command', function(command, ...)
    command = command and command:lower() or 'help'
    
    if command == 'start' then
        if running then
            windower.add_to_chat(207, '[Meow] Already running!')
        else
            -- Re-initialize PRNG state on start to capture active character context
            init_prng()
            running = true
            windower.add_to_chat(207, '[Meow] Started! Unique custom PRNG initialized.')
            coroutine.schedule(meow_loop, 0)
        end
    elseif command == 'stop' then
        if not running then
            windower.add_to_chat(207, '[Meow] Is not running.')
        else
            running = false
            windower.add_to_chat(207, '[Meow] Stopped.')
        end
    else
        windower.add_to_chat(207, '[Meow] Commands:')
        windower.add_to_chat(207, '  //meow start - Starts the meow timer')
        windower.add_to_chat(207, '  //meow stop  - Stops the meow timer')
    end
end)

windower.register_event('load', function()
    init_prng()
end)