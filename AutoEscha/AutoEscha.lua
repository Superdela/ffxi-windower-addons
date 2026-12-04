_addon.name     = 'AutoEscha'
_addon.author   = 'Psyn'
_addon.version  = '5.3.0'
_addon.commands = {'autoescha', 'escha', 'es'}

-- Pops Escha / Reisenjima NMs from any nearby ??? as fast as possible.
-- Any ??? can pop any NM: the NM is chosen from the ??? menu.
-- Turns itself off on death, zoning, GM messages and (optionally) tells.
-- Old versions are kept in addons/AutoEscha/backup/.

local packets = require('packets')
local res     = require('resources')

---------------------------------------------------------------------------
-- Tuning
---------------------------------------------------------------------------
local REACH          = 5.5   -- yalms to a ??? we can poke
local FIGHT_RANGE    = 30    -- party-claimed mob within this = wait
local SPAWN_RADIUS   = 12    -- new mob this close to the ??? = our NM
local KEY_DELAY_1    = 0.3   -- menu open -> pick NM
local KEY_DELAY_2    = 1.8   -- pick -> confirm (your tuned value)
local MENU_TIMEOUT   = 4     -- no menu after poke -> give up this try
local SPAWN_TIMEOUT  = 8     -- no NM after confirm -> give up this try
local RETRY_DELAY    = 1.0
local MAX_FAILS      = 3     -- failed tries in a row -> turn off

-- Reisenjima HELM NMs + Kirin. (Warder of Chaos is a lottery NM, not a ??? pop.)
local DEFAULT_BLACKLIST = {
    'Kirin', 'Warder of Chaos',
    'Albumen', 'Erinys', 'Onychophora', 'Schah', 'Teles', 'Vinipata', 'Zerde',
}
local BLACKLIST_VERSION = '# v2'

local GEAS_ZONES = {
    [288] = "Escha - Zi'Tah",
    [289] = "Escha - Ru'Aun",
    [291] = "Reisenjima",
}

-- Pop key items per zone: { NM name(s), key item name(s) } from BG-Wiki.
-- The ??? menu lists only the pops you hold, assumed in key item ID order.
-- Check with //escha held while the real menu is open.
local POPS = {
    [288] = {
        {'Wepwawet', "Wepwawet's tooth"}, {'Lustful Lydia', "Lydia's vine"},
        {'Aglaophotis', "Aglaophotis bud"}, {'Tangata Manu', "Tangata's wing"},
        {'Vidala', "Vidala's claw"}, {'Gestalt', "Gestalt's retina"},
        {'Angrboda', "Angrboda's necklace"}, {'Cunnast', "Cunnast's talon"},
        {'Revetaur', "Revetaur's horn"}, {'Ferrodon', "Ferrodon's scale"},
        {'Gulltop', "Gulltop's shell"}, {'Vyala', "Vyala's prey"},
        {'Ionos', "Ionos's webbing"}, {'Sensual Sandy', "Sandy's lasher"},
        {'Nosoi', "Nosoi's feather"}, {'Brittlis', {"Brittlis's ring", "Brittilis's ring"}},
        {'Kamohoalii', "Kamohoalii's fin"}, {'Umdhlebi', "Umdhlebi's flower"},
        {'Fleetstalker', "Fleetstalker's claw"}, {'Shockmaw', "Shockmaw's blubber"},
        {'Urmahlullu', {"Urmahlullu's armor", "Urmahlulu's armor"}},
        {{'Alpluachra', 'Bucca', 'Puca'}, "Coven's dust"},
        {'Blazewing', "Blazewing's pincer"}, {'Pazuzu', "Pazuzu's blade hilt"},
        {'Wrathare', "Wrathare's carrot"},
    },
    [289] = {
        {'Asida', "Asida's gel"}, {'Bia', "Bia's glove"}, {'Emputa', "Emputa's wing"},
        {'Khon', "Khon's scepter"}, {'Khun', "Khun's crown"}, {'Ma', "Ma's lance"},
        {'Met', "Met's ring"}, {'Peirithoos', "Peirithoos's hoof"}, {'Ruea', "Ruea's stone"},
        {'Sava Savanovic', "Sava Savanovic's cape"}, {'Tenodera', "Tenodera's scythe"},
        {'Wasserspeier', "Wasserspeier's horn"},
        {'Amymone', "Amymone's tooth"}, {'Hanbi', "Hanbi's nail"},
        {'Kammavaca', "Kammavaca's binding"}, {'Naphula', "Naphula's bracelet"},
        {'Palila', "Palila's talon"}, {'Yilan', "Yilan's scale"},
        {'Duke Vepar', "Duke Vepar's signet"}, {'Pakecet', "Pakecet's blubber"},
        {"Vir'ava", "Vir'ava's stalk"},
        {'Ark Angel EV', {"Ark Angel EV's sash", "EV's sash"}},
        {'Ark Angel GK', {"Ark Angel GK's bangle", "GK's bangle"}},
        {'Ark Angel HM', {"Ark Angel HM's coat", "HM's coat"}},
        {'Ark Angel MR', {"Ark Angel MR's buckle", "MR's buckle"}},
        {'Ark Angel TT', {"Ark Angel TT's necklace", "TT's necklace"}},
        {'Byakko', "Byakko's Pride"}, {'Genbu', "Genbu's Honor"},
        {'Kirin', "Kirin's Fervor"}, {'Seiryu', "Seiryu's Nobility"},
        {'Suzaku', "Suzaku's Benefaction"},
    },
    [291] = {
        {'Belphegor', "Belphegor's crown"}, {'Crom Dubh', "Crom Dubh's helm"},
        {'Dazzling Dolores', "Dazzling Dolores's vine"}, {'Golden Kist', "Golden Kist's key"},
        {'Kabandha', "Kabandha's wing"}, {'Mauve-wristed Gomberry', "Mauve-wristed Gomberry's knife"},
        {'Oryx', "Oryx's plumage"}, {'Sabotender Royal', "Sabotender Royal's needle"},
        {'Sang Buaya', "Sang Buaya's tusk"}, {'Selkit', "Selkit's pincer"},
        {'Taelmoth the Diremaw', "Taelmoth's staff"}, {'Zduhac', "Zduhac's talon"},
        {'Bashmu', "Bashmu's trinket"}, {'Gajasimha', "Gajasimha's mane"},
        {'Ironside', "Ironside's maul"}, {'Old Shuck', "Old Shuck's tuft"},
        {'Sarsaok', "Sarsaok's hoard"}, {'Strophadia', "Strophadia's pearl"},
        {'Maju', "Maju's claw"}, {'Neak', "Neak's treasure"}, {'Yakshi', "Yakshi's scroll"},
        {'Albumen', "Albumen's flower"}, {'Erinys', "Erinys's beak"},
        {'Onychophora', "Onychophora's soil"}, {'Schah', "Schah's gambit"},
        {'Teles', "Teles's hymn"}, {'Vinipata', "Vinipata's blade"}, {'Zerde', "Zerde's cup"},
    },
}

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
local state = {
    active     = false,
    phase      = 'idle',   -- idle | poking | menu | spawning
    t          = 0,
    target     = nil,      -- the ??? we are popping {id,index,x,y}
    before     = {},       -- mob ids near the ??? before we popped
    nm         = nil,      -- id of the NM we popped (wait for it to die)
    menu_log   = '',       -- menu data of the current pop (for the log)
    fails      = 0,
    next_try   = 0,
    next_tick  = 0,
    stop_tells = true,
    offset     = 1,        -- Down presses to reach the first pop in the menu
    expect     = nil,      -- POPS entry we chose for the current pop
    downs      = 0,
}

local blacklist = {}       -- [lower name] = display name

---------------------------------------------------------------------------
-- Files (addons/AutoEscha/data/)
---------------------------------------------------------------------------
local data_dir = windower.addon_path .. 'data/'
if not windower.dir_exists(data_dir) then windower.create_dir(data_dir) end

local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end

local function read_lines(file)
    local out = {}
    local h = io.open(data_dir .. file, 'r')
    if not h then return out, false end
    for line in h:lines() do
        line = trim(line)
        if line ~= '' then out[#out + 1] = line end
    end
    h:close()
    return out, true
end

local function write_lines(file, lines)
    local h = io.open(data_dir .. file, 'w')
    if not h then return end
    h:write(table.concat(lines, '\n') .. '\n')
    h:close()
end

local function log(text)
    local h = io.open(data_dir .. 'log.txt', 'a')
    if not h then return end
    h:write(os.date('%Y-%m-%d %H:%M:%S ') .. text .. '\n')
    h:close()
end

local function msg(text)
    windower.add_to_chat(207, '[AutoEscha] ' .. tostring(text))
    log(text)
end

local function save_blacklist()
    local lines = {}
    for _, name in pairs(blacklist) do lines[#lines + 1] = name end
    table.sort(lines)
    table.insert(lines, 1, BLACKLIST_VERSION)
    write_lines('blacklist.txt', lines)
end

local function save_offset()
    write_lines('offset.txt', { tostring(state.offset) })
end

do
    local names = read_lines('blacklist.txt')
    local current = names[1] == BLACKLIST_VERSION
    for _, n in ipairs(names) do
        if n:sub(1, 1) ~= '#' then blacklist[n:lower()] = n end
    end
    if not current then   -- new or old file: merge in the defaults once
        for _, n in ipairs(DEFAULT_BLACKLIST) do blacklist[n:lower()] = n end
        save_blacklist()
    end

    local o = read_lines('offset.txt')[1]
    if o and tonumber(o) then state.offset = tonumber(o) end
end

---------------------------------------------------------------------------
-- Pop key items -> menu order
---------------------------------------------------------------------------
local function as_list(v) return type(v) == 'table' and v or { v } end

-- Resolve key item names to IDs once.
do
    local by_name = {}
    for id, ki in pairs(res.key_items) do
        local n = ki.english or ki.en
        if n then by_name[n:lower()] = id end
    end
    for zone, list in pairs(POPS) do
        for _, e in ipairs(list) do
            e.names = as_list(e[1])
            for _, kn in ipairs(as_list(e[2])) do
                if by_name[kn:lower()] then e.ki = by_name[kn:lower()]; break end
            end
            if not e.ki then log('Key item not found: ' .. as_list(e[2])[1]) end
        end
    end
end

local function is_blacklisted(entry)
    for _, n in ipairs(entry.names) do
        if blacklist[n:lower()] then return true end
    end
    return false
end

-- Pops held in this zone, in assumed menu order (key item ID).
local function held_pops(zone)
    local held = {}
    for _, id in ipairs(windower.ffxi.get_key_items() or {}) do held[id] = true end
    local out = {}
    for _, e in ipairs(POPS[zone] or {}) do
        if e.ki and held[e.ki] then out[#out + 1] = e end
    end
    table.sort(out, function(a, b) return a.ki < b.ki end)
    return out
end

-- First non-blacklisted pop: returns entry, its 0-based row, the list.
local function choose_pop(zone)
    local list = held_pops(zone)
    for i, e in ipairs(list) do
        if not is_blacklisted(e) then return e, i - 1, list end
    end
    return nil, nil, list
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function dist2d(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

local function reset()
    state.phase  = 'idle'
    state.target = nil
    state.before = {}
end

local function stop(reason)
    if not state.active then return end
    state.active = false
    state.nm = nil
    reset()
    msg('OFF: ' .. reason)
end

local function party_ids()
    local ids = {}
    local party = windower.ffxi.get_party()
    if party then
        for _, m in pairs(party) do
            if type(m) == 'table' and m.mob then ids[m.mob.id] = true end
        end
    end
    return ids
end

-- A party-claimed monster still alive nearby = a fight is going on.
local function party_fighting_nearby()
    local ids = party_ids()
    for _, mob in pairs(windower.ffxi.get_mob_array()) do
        if mob.spawn_type == 16 and mob.hpp > 0 and mob.valid_target
           and mob.claim_id ~= 0 and ids[mob.claim_id]
           and math.sqrt(mob.distance) <= FIGHT_RANGE then
            return true
        end
    end
    return false
end

local function nearest_qqq(range)
    local best, best_d
    for _, mob in pairs(windower.ffxi.get_mob_array()) do
        if mob.name == '???' and mob.valid_target then
            local d = math.sqrt(mob.distance)
            if d <= range and (not best_d or d < best_d) then
                best, best_d = mob, d
            end
        end
    end
    return best
end

local function monsters_near(pos, radius)
    local ids = {}
    for _, mob in pairs(windower.ffxi.get_mob_array()) do
        if mob.spawn_type == 16 and dist2d(mob, pos) <= radius then
            ids[mob.id] = mob
        end
    end
    return ids
end

local function fail(why)
    state.fails = state.fails + 1
    msg(why .. ' (try ' .. state.fails .. '/' .. MAX_FAILS .. ')')
    reset()
    state.next_try = os.clock() + RETRY_DELAY
    if state.fails >= MAX_FAILS then stop('too many failed pops') end
end

---------------------------------------------------------------------------
-- Popping
---------------------------------------------------------------------------
local function poke(qqq, entry, row)
    state.expect = entry
    state.downs  = state.offset + row
    state.target = { id = qqq.id, index = qqq.index, x = qqq.x, y = qqq.y }
    state.before = monsters_near(qqq, SPAWN_RADIUS)
    state.phase  = 'poking'
    state.t      = os.clock()

    windower.send_command('input /targetid ' .. qqq.id)
    packets.inject(packets.new('outgoing', 0x01A, {
        ['Target']       = qqq.id,
        ['Target Index'] = qqq.index,
        ['Category']     = 0,   -- NPC interaction
        ['Param']        = 0,
    }))
end

-- Menu is open: move down to the chosen pop, select, then confirm.
local function answer_menu()
    state.phase = 'menu'
    local downs = {}
    for _ = 1, state.downs do
        downs[#downs + 1] = 'setkey down down; wait 0.1; setkey down up; wait 0.15'
    end
    local select_cmd = table.concat(downs, '; ')
        .. (#downs > 0 and '; ' or '') .. 'setkey enter down; wait 0.1; setkey enter up'

    coroutine.schedule(function()
        coroutine.sleep(KEY_DELAY_1)
        if state.phase ~= 'menu' then return end
        windower.send_command(select_cmd)

        coroutine.sleep(KEY_DELAY_2 + 0.25 * math.max(state.downs - 1, 0))
        if state.phase ~= 'menu' then return end
        windower.send_command('setkey up down; wait 0.2; setkey up up; wait 0.2; setkey enter down; wait 0.2; setkey enter up')

        coroutine.sleep(0.6)
        if state.phase ~= 'menu' then return end
        state.phase = 'spawning'
        state.t = os.clock()
    end, 0)
end

local function find_new_nm()
    for id, mob in pairs(monsters_near(state.target, SPAWN_RADIUS)) do
        if not state.before[id] and mob.hpp > 0 and mob.valid_target then
            return mob
        end
    end
    return nil
end

local function tick()
    local player = windower.ffxi.get_player()
    if not player then return end
    if player.status == 2 or player.status == 3 then return stop('you died') end

    local info = windower.ffxi.get_info()
    if not info or not GEAS_ZONES[info.zone] then return end
    local now = os.clock()

    if state.phase == 'poking' then
        if now - state.t > MENU_TIMEOUT then fail('No menu from ???') end
        return
    elseif state.phase == 'menu' then
        if now - state.t > MENU_TIMEOUT + KEY_DELAY_1 + KEY_DELAY_2 + 3 then fail('Menu stuck') end
        return
    elseif state.phase == 'spawning' then
        local nm = find_new_nm()
        if nm then
            state.fails = 0
            state.nm = nm.id
            local want = state.expect and state.expect.names[1] or '?'
            log(string.format('POP got=%s want=%s downs=%d %s', nm.name, want, state.downs, state.menu_log))
            reset()
            local ok = false
            for _, n in ipairs(state.expect and state.expect.names or {}) do
                if n:lower() == nm.name:lower() then ok = true end
            end
            if not ok then
                return stop('Wanted ' .. want .. ' but got ' .. nm.name .. '. Menu order differs, tell Claude.')
            end
            msg('Popped ' .. nm.name)
        elseif now - state.t > SPAWN_TIMEOUT then
            fail('No NM appeared')
        end
        return
    end

    -- idle: wait for our NM to die
    if state.nm then
        local m = windower.ffxi.get_mob_by_id(state.nm)
        if m and m.hpp > 0 and m.valid_target then return end
        state.nm = nil
    end

    if now < state.next_try then return end
    if player.status == 1 then return end           -- engaged
    if party_fighting_nearby() then return end

    local qqq = nearest_qqq(REACH)
    if not qqq then return end
    local entry, row = choose_pop(info.zone)
    if not entry then return stop('no non-blacklisted pops held') end
    poke(qqq, entry, row)
end

windower.register_event('prerender', function()
    if not state.active then return end
    local now = os.clock()
    if now < state.next_tick then return end
    state.next_tick = now + 0.1
    tick()
end)

---------------------------------------------------------------------------
-- Packets
---------------------------------------------------------------------------
windower.register_event('incoming chunk', function(id, data)
    if not state.active then return end

    if (id == 0x032 or id == 0x034) and state.phase == 'poking' then
        local p = packets.parse('incoming', data)
        if state.target and p['NPC'] == state.target.id then
            -- Menu data is logged with each pop so the NM list can be
            -- decoded later (needed for a real blacklist / packet mode).
            local params = ''
            if id == 0x034 then
                params = data:sub(9, 40):gsub('.', function(c) return string.format('%02X', c:byte()) end)
            end
            state.menu_log = string.format('menu=0x%03X/%d params=%s', id, p['Menu ID'] or -1, params)
            answer_menu()
        end

    elseif id == 0x017 then
        local mode, gm = data:byte(5), data:byte(6)
        if gm and gm ~= 0 then
            stop('GM message')
        elseif mode == 3 and state.stop_tells then
            stop('tell received')
        end
    end
end)

---------------------------------------------------------------------------
-- Capture mode: log the menu packets of manual pops, to build packet mode.
---------------------------------------------------------------------------
local CAPTURE_IN  = { [0x032] = true, [0x034] = true, [0x052] = true, [0x05C] = true }
local CAPTURE_OUT = { [0x01A] = true, [0x05B] = true, [0x05C] = true, [0x016] = true, [0x036] = true }
local capture = false

local function hex(s)
    return (s:gsub('.', function(c) return string.format('%02X', c:byte()) end))
end

windower.register_event('incoming chunk', function(id, data)
    if capture and CAPTURE_IN[id] then
        log(string.format('CAP in  0x%03X %s', id, hex(data)))
    end
end)

windower.register_event('outgoing chunk', function(id, data)
    if capture and CAPTURE_OUT[id] then
        log(string.format('CAP out 0x%03X %s', id, hex(data)))
    end
end)

local function capture_keys()
    local ids = {}
    for _, kid in ipairs(windower.ffxi.get_key_items() or {}) do ids[#ids + 1] = kid end
    table.sort(ids)
    log('CAP held KIs: ' .. table.concat(ids, ','))
end

---------------------------------------------------------------------------
-- Pop buying (Affi / Dremi / Shiftrix)
-- Modes: off | smart (auto when within BUY_RANGE of the NPC) | buy (//es buy all)
-- For now the items are traded automatically and YOU pick the pop in the
-- NPC menu (it tells you which). Packet menu answers come after a capture.
---------------------------------------------------------------------------
local BUY_NPCS     = { [288] = 'Affi', [289] = 'Dremi', [291] = 'Shiftrix' }
local BUY_RANGE    = 5
local BUY_TIMEOUT  = 30    -- seconds to wait for the key item after trading

local function one(name, qty) return { { name, qty or 1 } } end

-- Trade options per NM: list of options, each a list of {item name, qty}.
local RECIPES = {
    [288] = {
        ['Ionos'] = { one("Ayapec's Shell", 5) }, ['Kamohoalii'] = { one("Ayapec's Shell", 5) },
        ['Nosoi'] = { one("Ayapec's Shell", 5) },
        ['Brittlis'] = { one('Ethereal Incense', 5) }, ['Sensual Sandy'] = { one('Ethereal Incense', 5) },
        ['Umdhlebi'] = { one('Ethereal Incense', 5) },
        ['Fleetstalker'] = { one('Riftborn Boulder', 5) }, ['Shockmaw'] = { one('Beitetsu', 5) },
        ['Urmahlullu'] = { one('Pluton', 5) },
        ['Alpluachra'] = { { {'Ashweed', 1}, {'Gravewood Log', 1} } },
        ['Blazewing']  = { { {'Duskcrawler', 1}, {'Gravewood Log', 1} } },
        ['Pazuzu']     = { { {'Ashweed', 1}, {'Duskcrawler', 1} } },
        ['Wrathare']   = { { {'Ashweed', 1}, {'Duskcrawler', 1}, {'Gravewood Log', 1} } },
    },
    [289] = {
        ['Amymone'] = { one("Mhuufya's Beak", 5) }, ['Hanbi'] = { one("Azrael's Eye", 5) },
        ['Kammavaca'] = { one("Vedrfolnir's Wing", 5) }, ['Naphula'] = { one("Camahueto's Fur", 5) },
        ['Palila'] = { one("Vidmapire's Claw", 5) }, ['Yilan'] = { one("Centurio's Armor", 5) },
        ['Duke Vepar'] = { one('Yggdreant Root') }, ['Pakecet'] = { one('Waktza Crest') },
        ["Vir'ava"] = { one('Cehuetzi Pelt') },
        ['Ark Angel EV'] = { { {'Parchment', 1}, {'Illuminink', 1} }, { {'Ashen Crayfish', 1}, {'Ashweed', 1} } },
        ['Ark Angel GK'] = { { {'Parchment', 1}, {'Illuminink', 1} }, { {'Ashen Crayfish', 1}, {'Gravewood Log', 1} } },
        ['Ark Angel HM'] = { { {'Parchment', 1}, {'Illuminink', 1} }, { {'Ashweed', 1}, {'Gravewood Log', 1} } },
        ['Ark Angel MR'] = { { {'Parchment', 1}, {'Illuminink', 1} }, { {'Ashen Crayfish', 1}, {'Duskcrawler', 1} } },
        ['Ark Angel TT'] = { { {'Parchment', 1}, {'Illuminink', 1} }, { {'Duskcrawler', 1}, {'Gravewood Log', 1} } },
        ['Byakko'] = { one('Byakko Scrap', 3) }, ['Genbu'] = { one('Genbu Scrap', 3) },
        ['Seiryu'] = { one('Seiryu Scrap', 3) }, ['Suzaku'] = { one('Suzaku Scrap', 3) },
        ['Kirin'] = { one('Byakko Scrap', 5), one('Genbu Scrap', 5), one('Seiryu Scrap', 5), one('Suzaku Scrap', 5) },
    },
    [291] = {
        ['Bashmu'] = { one("Gramk-Droog's grand coffer") },
        ['Gajasimha'] = { one("Ignor-Mnt's grand coffer", 2) },
        ['Ironside'] = { one("Durs-Vike's grand coffer", 2) },
        ['Old Shuck'] = { one("Liij-Vok's grand coffer", 2) },
        ['Sarsaok'] = { one("Tryl-Wuj's grand coffer", 2) },
        ['Strophadia'] = { one("Ymmr-Ulvid's grand coffer", 2) },
        ['Maju'] = { one("Sovereign Behemoth's hide") }, ['Neak'] = { one("Tolba's Shell") },
        ['Yakshi'] = { one("Hidhaegg's Scale") },
        -- HELM NMs are blacklisted by default, so these are never bought unless unblacklisted.
        ['Albumen'] = { { {'Ashweed', 3}, {'Void Grass', 3} }, { {'Vermihumus', 1}, {'Coalition Humus', 1} } },
        ['Erinys'] = { { {'Voidsnapper', 3}, {'Ashweed', 3} } },
        ['Onychophora'] = { { {'Void Crystal', 3}, {'Void Grass', 3} } },
        ['Schah'] = { { {'Voidsnapper', 3}, {'Gravewood Log', 3} } },
        ['Teles'] = { { {'Void Crystal', 3}, {'Voidsnapper', 3} } },
        ['Vinipata'] = { { {'Void Crystal', 3}, {'Duskcrawler', 3} } },
        ['Zerde'] = { { {'Void Grass', 3}, {'Ashen Crayfish', 3} } },
    },
}

-- Tier 1: the first 12 pops of each zone (from the user).
local T1_RECIPE = {
    [288] = { one('Gold Ingot', 2) },
    [289] = { one('Steel Ingot', 2) },
    [291] = { one('Behemoth Leather', 1), one('Ancient Lumber', 2), one('Darksteel Buckler', 1) },
}

-- Attach recipes to POPS entries and resolve item names to ID sets.
do
    local by_name = {}
    for id, it in pairs(res.items) do
        for _, n in ipairs({ it.en or it.english, it.enl or it.english_log }) do
            if n then
                n = n:lower()
                by_name[n] = by_name[n] or {}
                by_name[n][id] = true
            end
        end
    end
    for zone, list in pairs(POPS) do
        for i, e in ipairs(list) do
            local raw = (i <= 12) and T1_RECIPE[zone] or RECIPES[zone][e.names[1]]
            if raw then
                e.recipe = {}
                for _, opt in ipairs(raw) do
                    local parts, ok = {}, true
                    for _, p in ipairs(opt) do
                        local ids = by_name[p[1]:lower()]
                        if not ids then ok = false; log('Item not found: ' .. p[1]) end
                        parts[#parts + 1] = { name = p[1], qty = p[2], ids = ids or {} }
                    end
                    if ok then e.recipe[#e.recipe + 1] = parts end
                end
            end
        end
    end
end

local buy = {
    mode    = 'off',
    current = nil,   -- { entry, t }
    skipped = {},    -- [ki] = true (session): menu cancelled / timed out
    next_t  = 0,
}
do
    local m = read_lines('buymode.txt')[1]
    if m == 'off' or m == 'smart' or m == 'buy' then buy.mode = m end
end

-- Inventory: counts[id], slots[id] = { {index, count}, ... }
local function read_inventory()
    local counts, slots = {}, {}
    local inv = windower.ffxi.get_items(0)
    if not inv then return counts, slots end
    for index = 1, inv.max or 80 do
        local it = inv[index]
        if it and it.id and it.id ~= 0 and (it.status or 0) == 0 then
            counts[it.id] = (counts[it.id] or 0) + it.count
            slots[it.id] = slots[it.id] or {}
            table.insert(slots[it.id], { index = index, count = it.count })
        end
    end
    return counts, slots
end

local function available(counts, part)
    local n = 0
    for id in pairs(part.ids) do n = n + (counts[id] or 0) end
    return n
end

local function take(counts, part)
    local need = part.qty
    for id in pairs(part.ids) do
        local use = math.min(need, counts[id] or 0)
        counts[id] = (counts[id] or 0) - use
        need = need - use
        if need == 0 then return end
    end
end

-- Pops you don't hold, not blacklisted, that your inventory can pay for.
local function plan_buys(zone)
    local held = {}
    for _, id in ipairs(windower.ffxi.get_key_items() or {}) do held[id] = true end
    local counts = read_inventory()
    local out = {}
    for _, e in ipairs(POPS[zone] or {}) do
        if e.ki and e.recipe and not held[e.ki] and not is_blacklisted(e) and not buy.skipped[e.ki] then
            for _, opt in ipairs(e.recipe) do
                local can = true
                for _, part in ipairs(opt) do
                    if available(counts, part) < part.qty then can = false; break end
                end
                if can then
                    for _, part in ipairs(opt) do take(counts, part) end
                    out[#out + 1] = { entry = e, option = opt }
                    break
                end
            end
        end
    end
    return out
end

local function buy_npc(zone)
    local name = BUY_NPCS[zone]
    local npc = name and windower.ffxi.get_mob_by_name(name)
    if npc and npc.valid_target and math.sqrt(npc.distance) <= BUY_RANGE then return npc end
    return nil
end

local function trade_for(npc, option)
    local _, slots = read_inventory()
    local fields = { ['Target'] = npc.id, ['Target Index'] = npc.index }
    local n = 0
    for _, part in ipairs(option) do
        local need = part.qty
        for id in pairs(part.ids) do
            for _, s in ipairs(slots[id] or {}) do
                if need == 0 then break end
                local use = math.min(need, s.count)
                n = n + 1
                fields['Item Index ' .. n] = s.index
                fields['Item Count ' .. n] = use
                need = need - use
            end
        end
        if need > 0 or n > 8 then return false end
    end
    fields['Number of Items'] = n
    packets.inject(packets.new('outgoing', 0x036, fields))
    return true
end

local function option_text(option)
    local t = {}
    for _, p in ipairs(option) do t[#t + 1] = p.name .. ' x' .. p.qty end
    return table.concat(t, ' + ')
end

local function ki_name(e)
    local ki = res.key_items[e.ki]
    return ki and (ki.en or ki.english) or e.names[1]
end

-- Start the next purchase. Returns true if one was started.
local function buy_next(zone, npc)
    local plan = plan_buys(zone)
    local nxt = plan[1]
    if not nxt then return false end
    if not trade_for(npc, nxt.option) then
        buy.skipped[nxt.entry.ki] = true
        msg('Could not build trade for ' .. nxt.entry.names[1])
        return true
    end
    capture = true   -- record the menu answer so it can be automated later
    capture_keys()
    log('BUY want=' .. ki_name(nxt.entry) .. ' with ' .. option_text(nxt.option))
    buy.current = { entry = nxt.entry, t = os.clock() }
    msg('Traded ' .. option_text(nxt.option) .. ' -> pick "' .. ki_name(nxt.entry) .. '"')
    return true
end

local buy_all_requested = false

local function buy_tick()
    if buy.mode == 'off' then return end
    if state.phase ~= 'idle' then return end
    local now = os.clock()
    if now < buy.next_t then return end
    buy.next_t = now + 0.5

    local info = windower.ffxi.get_info()
    local zone = info and info.zone
    if not BUY_NPCS[zone] then return end
    local player = windower.ffxi.get_player()
    if not player or player.status == 2 or player.status == 3 then return end

    if buy.current then
        local held = false
        for _, id in ipairs(windower.ffxi.get_key_items() or {}) do
            if id == buy.current.entry.ki then held = true end
        end
        if held then
            msg('Bought ' .. ki_name(buy.current.entry))
            buy.current = nil
        elseif now - buy.current.t > BUY_TIMEOUT then
            msg('No ' .. ki_name(buy.current.entry) .. ' after ' .. BUY_TIMEOUT .. 's, skipping it.')
            buy.skipped[buy.current.entry.ki] = true
            buy.current = nil
        end
        return
    end

    if player.status == 4 then return end   -- still in a menu
    if buy.mode == 'buy' and not buy_all_requested then return end

    local npc = buy_npc(zone)
    if not npc then
        if buy_all_requested then
            buy_all_requested = false
            msg('Not within ' .. BUY_RANGE .. ' yalms of ' .. BUY_NPCS[zone] .. '.')
        end
        return
    end

    if buy_next(zone, npc) then
        buy.captured = true
    else
        if buy_all_requested then msg('Buying done.') end
        buy_all_requested = false
        if buy.captured then
            buy.captured = false
            capture = false
            capture_keys()
        end
    end
end

windower.register_event('prerender', buy_tick)

windower.register_event('status change', function(new)
    if new == 2 or new == 3 then stop('you died') end
end)

windower.register_event('zone change', function() stop('zoned') end)
windower.register_event('logout', function() stop('logged out') end)

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
local function help()
    msg('//escha on | off | status')
    msg('//escha held  (menu list as the addon sees it)')
    msg('//escha offset <n>  (Down presses to first pop, now ' .. state.offset .. ')')
    msg('//escha bl | bl add <NM> | bl del <NM>')
    msg('//es mode off|smart|buy   //es buy (preview)   //es buy all')
    msg('//escha tells  (toggle stop on tell)')
end

windower.register_event('addon command', function(cmd, ...)
    cmd = cmd and cmd:lower() or 'help'
    local args = {...}

    if cmd == 'on' then
        state.active, state.nm, state.next_try, state.fails = true, nil, 0, 0
        reset()
        msg('ON')
    elseif cmd == 'off' then
        stop('manual')
    elseif cmd == 'status' then
        msg(string.format('Active: %s | phase: %s | offset: %d | stop on tell: %s',
            tostring(state.active), state.phase, state.offset, tostring(state.stop_tells)))
    elseif cmd == 'held' then
        local info = windower.ffxi.get_info()
        local zone = info and info.zone
        if not POPS[zone] then return msg('Not in an Escha zone.') end
        local entry, _, list = choose_pop(zone)
        if #list == 0 then return msg('No pops held for this zone.') end
        for i, e in ipairs(list) do
            local tag = is_blacklisted(e) and ' [blacklisted]' or (e == entry and ' <- next' or '')
            msg(i .. '. ' .. e.names[1] .. tag)
        end
    elseif cmd == 'offset' then
        local n = tonumber(args[1])
        if not n or n < 0 or n > 10 then return msg('Usage: //escha offset <0-10>') end
        state.offset = math.floor(n)
        save_offset()
        msg('Offset set to ' .. state.offset)
    elseif cmd == 'bl' then
        local sub = (args[1] or ''):lower()
        local name = table.concat(args, ' ', 2)
        if sub == 'add' and name ~= '' then
            blacklist[name:lower()] = name
            save_blacklist()
            msg('Blacklisted ' .. name)
        elseif (sub == 'del' or sub == 'remove') and name ~= '' then
            blacklist[name:lower()] = nil
            save_blacklist()
            msg('Removed ' .. name)
        else
            local names = {}
            for _, n in pairs(blacklist) do names[#names + 1] = n end
            table.sort(names)
            msg('Blacklist: ' .. (#names > 0 and table.concat(names, ', ') or '(empty)'))
        end
    elseif cmd == 'mode' then
        local m = (args[1] or ''):lower()
        if m ~= 'off' and m ~= 'smart' and m ~= 'buy' then
            return msg('Buy mode: ' .. buy.mode .. '  (//es mode off|smart|buy)')
        end
        buy.mode = m
        buy_all_requested = false
        write_lines('buymode.txt', { m })
        msg('Buy mode: ' .. m)
    elseif cmd == 'buy' then
        local info = windower.ffxi.get_info()
        local zone = info and info.zone
        if not BUY_NPCS[zone] then return msg('Not in an Escha zone.') end
        if (args[1] or ''):lower() == 'all' then
            if buy.mode ~= 'buy' then return msg('Set //es mode buy first (now ' .. buy.mode .. ').') end
            buy.skipped = {}
            buy_all_requested = true
            msg('Buying all affordable pops...')
        else
            local plan = plan_buys(zone)
            if #plan == 0 then return msg('Nothing to buy with what you carry.') end
            for i, p in ipairs(plan) do
                msg(i .. '. ' .. ki_name(p.entry) .. ' <- ' .. option_text(p.option))
            end
        end
    elseif cmd == 'capture' then
        capture = not capture
        if capture then
            stop('capture mode')
            capture_keys()
            msg('Capture ON: pop NMs by hand, then //escha capture to stop.')
        else
            capture_keys()
            msg('Capture OFF. Packets saved to data/log.txt')
        end
    elseif cmd == 'tells' then
        state.stop_tells = not state.stop_tells
        msg('Stop on tell: ' .. tostring(state.stop_tells))
    else
        help()
    end
end)
