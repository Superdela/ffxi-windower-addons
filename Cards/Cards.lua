_addon.name = 'Cards'
_addon.author = 'Psyn'
_addon.version = '1.0.0'
_addon.commands = {'cards'}

-- Synths every Crest Card you carry into spheres, one after another.
-- Pulls cards/crystals from Satchel/Sack/Case, opens one cluster when out of
-- crystals, and keeps Ionis up (stand near Fleuricette or Quiri-Aliri in Adoulin).
--   //cards start      begin
--   //cards stop       stop after the current synth
--   //cards delay 20   seconds between synths (min 12)
--   //cards            status

local config = require('config')
local packets = require('packets')
local res = require('resources')
require('coroutine')

local settings = config.load({delay = 20})

local LIGHTNING = {crystal = 4100, cluster = 4108, name = 'Lightng. Crystal', cname = 'Lightning Cluster'}
local WIND      = {crystal = 4098, cluster = 4106, name = 'Wind Crystal',     cname = 'Wind Cluster'}

-- card -> crystal (from Craft recipes.lua / BG-Wiki sphere table)
local cards = {
    {id = 9764, name = 'Fire Crest Card',      xtal = LIGHTNING}, -- Liquefaction / Fusion / Light
    {id = 9770, name = 'Light Crest Card',     xtal = WIND},      -- Transfixion  / Fusion / Light
    {id = 9766, name = 'Wind Crest Card',      xtal = WIND},      -- Detonation   / Fragmentation / Light
    {id = 9768, name = 'Lightning Crest Card', xtal = WIND},      -- Impaction    / Fragmentation / Light
    {id = 9765, name = 'Ice Crest Card',       xtal = LIGHTNING}, -- Induration   / Distortion / Darkness
    {id = 9769, name = 'Water Crest Card',     xtal = LIGHTNING}, -- Reverberation/ Distortion / Darkness
    {id = 9767, name = 'Earth Crest Card',     xtal = WIND},      -- Scission     / Gravitation / Darkness
    {id = 9771, name = 'Dark Crest Card',      xtal = WIND},      -- Compression  / Gravitation / Darkness
}

local IONIS = 512
local ionis_npcs = {
    {name = 'Fleuricette', zone = 256},
    {name = 'Quiri-Aliri', zone = 257},
}
local BAGS = {{5, 'Satchel'}, {6, 'Sack'}, {7, 'Case'}}

local running = false
local run_id = 0
local waiting_result = false
local want_ionis = false
local ionis_warned = false
local stats = {synths = 0, fails = 0, made = {}}

local function msg(t) windower.add_to_chat(207, '[Cards] ' .. t) end

------------------------------------------------------------------ inventory helpers
local function inv() return windower.ffxi.get_items(0) end

local function find(bag, id)  -- first slot index + total count
    local slot, total = nil, 0
    for i = 1, bag.max or 80 do
        local it = bag[i]
        if it and it.id == id and it.count > 0 then
            slot = slot or i
            total = total + it.count
        end
    end
    return slot, total
end

local function free(b) return (b.max or 0) - (b.count or 0) end

local function in_bags(id)
    for _, bag in ipairs(BAGS) do
        local b = windower.ffxi.get_items(bag[1])
        if b and b.enabled ~= false then
            local slot = find(b, id)
            if slot then return bag, slot, b[slot].count end
        end
    end
end

-- move a whole stack of id into inventory; true if something moved
local function pull(id, label)
    if free(inv()) < 1 then return false end
    local bag, slot, n = in_bags(id)
    if not bag then return false end
    windower.ffxi.get_item(bag[1], slot, n)
    msg('Pulled ' .. n .. ' ' .. label .. ' from ' .. bag[2] .. '.')
    coroutine.sleep(2)
    return true
end

local function idle()
    local p = windower.ffxi.get_player()
    return p and p.status == 0
end

local function wait_idle(secs)
    local t = os.clock()
    while not idle() do
        if os.clock() - t > secs then return false end
        coroutine.sleep(0.5)
    end
    return true
end

------------------------------------------------------------------ crystals / clusters
-- makes sure at least one crystal of x is in inventory; returns true or an error string
local function ensure_crystal(x)
    if find(inv(), x.crystal) then return true end
    if pull(x.crystal, x.name) and find(inv(), x.crystal) then return true end

    if not find(inv(), x.cluster) then
        if not pull(x.cluster, x.cname) then
            return 'Out of ' .. x.name .. 's and ' .. x.cname .. 's.'
        end
    end
    local _, clusters = find(inv(), x.cluster)
    if clusters > 1 and free(inv()) < 1 then return 'Inventory full, cannot open cluster.' end

    windower.send_command('input /item "' .. x.cname .. '" <me>')
    for _ = 1, 20 do  -- up to 10s for crystals to appear
        coroutine.sleep(0.5)
        if find(inv(), x.crystal) then
            coroutine.sleep(2)
            wait_idle(10)
            return true
        end
    end
    return 'Opening ' .. x.cname .. ' failed.'
end

------------------------------------------------------------------ Ionis
local function ionis_npc()
    local zone = windower.ffxi.get_info().zone
    for _, n in ipairs(ionis_npcs) do
        if n.zone == zone then
            local mob = windower.ffxi.get_mob_by_name(n.name)
            if mob and mob.valid_target and math.sqrt(mob.distance) < 6 then return mob end
        end
    end
end

local function has_ionis()
    for _, b in ipairs(windower.ffxi.get_player().buffs or {}) do
        if b == IONIS then return true end
    end
    return false
end

local function ensure_ionis()
    if has_ionis() then ionis_warned = false return end
    local mob = ionis_npc()
    if not mob then
        if not ionis_warned then msg('No Ionis and no Ionis NPC nearby - synthing without it.') end
        ionis_warned = true
        return
    end
    for _ = 1, 2 do
        want_ionis = mob.id
        packets.inject(packets.new('outgoing', 0x01A, {
            ['Target'] = mob.id, ['Target Index'] = mob.index, ['Category'] = 0, ['Param'] = 0,
        }))
        for _ = 1, 20 do
            coroutine.sleep(0.5)
            if has_ionis() then
                msg('Ionis up.')
                want_ionis = false
                coroutine.sleep(1)
                wait_idle(5)
                return
            end
        end
        want_ionis = false
    end
    msg('Could not get Ionis (enough bayld?). Continuing.')
    ionis_warned = true
end

windower.register_event('incoming chunk', function(id, data)
    if (id == 0x034 or id == 0x032) and want_ionis then
        local pk = packets.parse('incoming', data)
        if pk['NPC'] ~= want_ionis then return end
        packets.inject(packets.new('outgoing', 0x05B, {
            ['Target'] = pk['NPC'], ['Target Index'] = pk['NPC Index'],
            ['Option Index'] = 1, ['Automated Message'] = false,
            ['Zone'] = pk['Zone'], ['Menu ID'] = pk['Menu ID'],
        }))
        want_ionis = false
        return true
    elseif id == 0x06F and waiting_result then
        local pk = packets.parse('incoming', data)
        local r = pk['Result']
        if r == 0 or r == 2 then
            local item = res.items[pk['Item']]
            local name = item and item.en or tostring(pk['Item'])
            stats.made[name] = (stats.made[name] or 0) + (pk['Count'] or 1)
            msg('Made ' .. name .. (pk['Count'] and pk['Count'] > 1 and (' x' .. pk['Count']) or '') .. '.')
        elseif r == 1 or r == 5 then
            stats.fails = stats.fails + 1
            msg('Synth failed.')
        end
        waiting_result = false
    end
end)

------------------------------------------------------------------ synth
local function hash(crystal, item, count)  -- same as Craft
    local c = ((crystal % 6506) % 4238) % 4096
    local m = (c + 1) * 6 + 77
    local b = (c + 1) * 42 + 31
    local m2 = (8 * c + 26) + (item - 1) * (c + 35)
    return (m * item + b + m2 * (count - 1)) % 127
end

-- next card we have (inventory first, then bags); returns card table or nil
local function next_card()
    for _, c in ipairs(cards) do
        if find(inv(), c.id) then return c end
    end
    for _, c in ipairs(cards) do
        if in_bags(c.id) then return c end
    end
end

local function synth(card)
    local i = inv()
    local cslot = find(i, card.id)
    local xslot = find(i, card.xtal.crystal)
    if not cslot or not xslot then return 'Missing card or crystal.' end
    local p = packets.new('outgoing', 0x096)
    p['Crystal'] = card.xtal.crystal
    p['Crystal Index'] = xslot
    p['Ingredient count'] = 1
    p['Ingredient 1'] = card.id
    p['Ingredient Index 1'] = cslot
    p['_unknown1'] = hash(card.xtal.crystal, card.id, 1)
    waiting_result = true
    packets.inject(p)
end

local function summary()
    local parts = {}
    for name, n in pairs(stats.made) do parts[#parts + 1] = name .. ' x' .. n end
    msg('Done: ' .. stats.synths .. ' synths, ' .. stats.fails .. ' fails. ' .. table.concat(parts, ', '))
end

local function stop(reason)
    if reason then msg(reason) end
    if running then summary() end
    running = false
    run_id = run_id + 1
end

local function loop(my_id)
    while running and my_id == run_id do
        if not windower.ffxi.get_info().logged_in then return stop('Logged out.') end
        if not wait_idle(30) then return stop('Not idle for 30s, stopping.') end

        ensure_ionis()
        if my_id ~= run_id then return end

        local card = next_card()
        if not card then return stop('No Crest Cards left.') end

        if free(inv()) < 1 then return stop('Inventory full.') end
        if not find(inv(), card.id) and not pull(card.id, card.name) then
            return stop('Could not pull ' .. card.name .. '.')
        end

        local ok = ensure_crystal(card.xtal)
        if ok ~= true then return stop(ok) end
        if free(inv()) < 1 then return stop('Inventory full.') end
        if my_id ~= run_id then return end

        local started = os.clock()
        local err = synth(card)
        if err then return stop(err) end
        stats.synths = stats.synths + 1

        while waiting_result and os.clock() - started < 30 do coroutine.sleep(0.5) end
        waiting_result = false
        wait_idle(15)
        local left = settings.delay - (os.clock() - started)
        if left > 0 then coroutine.sleep(left) end
    end
end

------------------------------------------------------------------ commands
local function status()
    local counts = {}
    local i = inv()
    for _, c in ipairs(cards) do
        local _, n = find(i, c.id)
        if n > 0 then counts[#counts + 1] = c.name:gsub(' Crest Card', '') .. ' ' .. n end
    end
    msg((running and 'RUNNING' or 'STOPPED') .. ' - delay ' .. settings.delay .. 's - Ionis ' ..
        (has_ionis() and 'up' or 'down') .. ' - cards in inv: ' ..
        (#counts > 0 and table.concat(counts, ', ') or 'none'))
end

windower.register_event('addon command', function(cmd, arg)
    cmd = cmd and cmd:lower() or ''
    if cmd == 'start' or cmd == 'on' then
        if running then msg('Already running.') return end
        running, ionis_warned = true, false
        stats = {synths = 0, fails = 0, made = {}}
        run_id = run_id + 1
        msg('Starting.')
        local id = run_id
        coroutine.schedule(function() loop(id) end, 0)
    elseif cmd == 'stop' or cmd == 'off' then
        stop('Stopped.')
    elseif cmd == 'delay' then
        local n = tonumber(arg)
        if not n then msg('Use: //cards delay 20') return end
        settings.delay = math.max(12, n)
        config.save(settings)
        status()
    else
        status()
    end
end)

windower.register_event('zone change', function()
    if running then stop('Zoned, stopping.') end
end)
