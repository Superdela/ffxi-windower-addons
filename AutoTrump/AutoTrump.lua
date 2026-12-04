_addon.name = 'AutoTrump'
_addon.author = 'Psyn'
_addon.version = '1.1'
_addon.commands = {'autotrump', 'at'}

local TRUMP_CARD_ID = 2974
local TRUMP_CASE_ID = 5870
local THRESHOLD = 10
local COOLDOWN = 12 -- Seconds to wait between actions

-- Windower bag IDs for portable storage
local STORAGE_BAGS = {
    { id = 5, name = 'Mog Satchel' },
    { id = 6, name = 'Mog Sack' },
    { id = 7, name = 'Mog Case' },
}

local enabled = true
local last_attempt = 0

-- Checks if player is COR/xxx or xxx/COR
local function is_corsair()
    local player = windower.ffxi.get_player()
    if not player then return false end
    return player.main_job == 'COR' or player.sub_job == 'COR'
end

-- Checks if player is free to move/use items (Idle or Engaged)
local function can_act()
    local player = windower.ffxi.get_player()
    if not player then return false end
    return player.status == 0 or player.status == 1
end

-- Counts Trump Cards and Trump Card Cases across inventory and portable bags
local function scan_bags()
    local inv = windower.ffxi.get_items(0)
    if not inv then return 0, 0, 0, false end

    local cards = 0
    local inv_cases = 0
    local storage_cases = 0
    local has_space = inv.count < inv.max

    -- Scan Main Inventory (bag 0)
    for i = 1, inv.max do
        local item = inv[i]
        if item and item.id then
            if item.id == TRUMP_CARD_ID then
                cards = cards + item.count
            elseif item.id == TRUMP_CASE_ID then
                inv_cases = inv_cases + item.count
            end
        end
    end

    -- Scan Satchel (5), Sack (6), and Case (7)
    for _, bag in ipairs(STORAGE_BAGS) do
        local storage = windower.ffxi.get_items(bag.id)
        if storage then
            for i = 1, storage.max do
                local item = storage[i]
                if item and item.id == TRUMP_CASE_ID then
                    storage_cases = storage_cases + item.count
                end
            end
        end
    end

    return cards, inv_cases, storage_cases, has_space
end

-- Pulls a single Trump Card Case from Satchel, Sack, or Case into main inventory
local function pull_case_from_storage()
    for _, bag in ipairs(STORAGE_BAGS) do
        local storage = windower.ffxi.get_items(bag.id)
        if storage then
            for i = 1, storage.max do
                local item = storage[i]
                if item and item.id == TRUMP_CASE_ID and item.count > 0 then
                    windower.ffxi.get_item(bag.id, i, 1)
                    windower.add_to_chat(207, string.format('[AutoTrump] Pulled 1 Trump Card Case from %s.', bag.name))
                    return true
                end
            end
        end
    end
    return false
end

local function check_and_use()
    if not enabled then return end
    if os.clock() - last_attempt < COOLDOWN then return end
    if not is_corsair() or not can_act() then return end

    local cards, inv_cases, storage_cases, has_space = scan_bags()
    local total_cases = inv_cases + storage_cases

    if cards < THRESHOLD and total_cases > 0 then
        if inv_cases > 0 then
            -- Ensure space exists for the 99 cards (either an existing card stack or an open slot)
            if has_space or cards > 0 then
                last_attempt = os.clock()
                windower.add_to_chat(207, string.format('[AutoTrump] Trump Cards low (%d). Opening a Trump Card Case...', cards))

                if total_cases == 1 then
                    -- Color 123 (Red/Orange alert) for final case warning
                    windower.add_to_chat(123, '[AutoTrump] WARNING: Using your LAST Trump Card Case! Remember to restock.')
                end

                windower.send_command('input /item "Trump Card Case" <me>')
            end
        elseif has_space then
            -- No cases in main inventory, pull one from Satchel/Sack/Case first
            if pull_case_from_storage() then
                -- Short cooldown so the next check uses the pulled case once packets settle
                last_attempt = os.clock() - (COOLDOWN - 2)
            end
        end
    end
end

-- Trigger checks on inventory updates and job changes
windower.register_event('add item', 'remove item', 'job change', function()
    coroutine.schedule(check_and_use, 1.5)
end)

-- Periodic backup check every 5 seconds
windower.register_event('prerender', function()
    if os.clock() - last_attempt >= 5 then
        check_and_use()
    end
end)

-- Chat commands: //at on | off | check
windower.register_event('addon command', function(cmd)
    cmd = cmd and cmd:lower() or 'toggle'
    if cmd == 'on' then
        enabled = true
        windower.add_to_chat(207, '[AutoTrump] Enabled.')
        check_and_use()
    elseif cmd == 'off' then
        enabled = false
        windower.add_to_chat(207, '[AutoTrump] Disabled.')
    elseif cmd == 'check' then
        local cards, inv_cases, storage_cases = scan_bags()
        windower.add_to_chat(207, string.format('[AutoTrump] Cards: %d | Inventory Cases: %d | Storage Cases: %d', cards, inv_cases, storage_cases))
        check_and_use()
    else
        enabled = not enabled
        windower.add_to_chat(207, '[AutoTrump] ' .. (enabled and 'Enabled.' or 'Disabled.'))
    end
end)