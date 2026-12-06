_addon.name = 'AutoSynergySkilling'
_addon.author = 'Psyn'
_addon.version = '1.3.1'
_addon.commands = {'autosynergyskilling', 'synskill'}

-- Skill-up version of AutoSynergy: keeps feeding fewell until the synergy
-- fails on its own (no repairs/valve/lever), then loops.
-- Do not run together with AutoSynergy (both would act on the furnace).
-- Levels synergy by driving the Synergy Furnace with packets.
-- Packet flow based on the open-source Synergy addon (Colway / Sebastien Gomez).
--   Feed/act : poke furnace (0x01A) -> server opens menu (0x034) -> answer with
--              0x05B 147,143,143,<option>,143 (auto) then 0 (manual), hide menu.
--   Start    : first start is done by hand; the trade (0x036) and menu picks (0x05B)
--              are recorded and replayed for later loops.
-- Log for testing: addons/AutoSynergy/data/log.txt

require('tables')
require('strings')
require('logger')
require('pack')
res = require('resources')
packets = require('packets')
texts = require('texts')
config = require('config')

local defaults = {
    delay = 2.5,          -- seconds between furnace actions
    pressure_max = 70,    -- open pressure valve at/above this (Pz/Im)
    impurity_max = 60,    -- pull safety lever at/above this (%)
    repair_hpp = 30,      -- repair furnace when its HP% drops below this
    tolerance = 0,        -- stop feeding an element when need - current <= this
    max_actions = 150,    -- finish the synergy after this many actions
    leak_fix = true,      -- feed the counter element when a leak starts
    loop_delay = 6,       -- seconds between end of one synergy and next start
    min_fewell = 5,       -- stop/refill loop when any fewell is below this
    fail_element = 'auto', -- element to keep feeding (fire..dark), or auto = most fewell
    auto_refill = false,  -- re-fewell at the Synergy Engineer when low
    hide_start_menu = false,
    raw_log = false,      -- hex dumps of synergy packets in the log
    diag = false,         -- log every event/menu/trade packet (to find the claim step)
    hud = {pos = {x = 200, y = 300}, text = {size = 10, font = 'Consolas'},
           bg = {alpha = 180}},
}
local settings = config.load(defaults)

local EL = {'fire', 'ice', 'wind', 'earth', 'thunder', 'water', 'light', 'dark'}
local EL_IDX = {}
for i, v in ipairs(EL) do EL_IDX[v] = i end
EL_IDX.lightning = 5
local OPT = {thwack = 120, valve = 121, repair = 122, lever = 123, recycle = 124, finish = 110}
local LEAK_FIX = {2, 3, 4, 5, 6, 1, 8, 7} -- leak element -> element to feed
local FEWELL_LABEL ={'Fire', 'Ice', 'Wind', 'Earth', 'Lightning', 'Water', 'Light', 'Dark'}

local S = {
    running = false, looping = false, session = false, finishing = false,
    furnace = nil, cur = {}, need = {}, need_src = nil, fewell = {},
    pressure = nil, impurity = nil, leak = nil, leak_fixed = false, overload = false,
    pending = nil, last_action = 0, actions = 0, wait_update = false,
    trading = false, rec = nil, start = nil, session_t = 0, refills = 0, count = 0,
}

---------------------------------------------------------------- log
local data_dir = windower.addon_path .. 'data/'
if not windower.dir_exists(data_dir) then windower.create_dir(data_dir) end
local log_path = data_dir .. 'log.txt'

local function log(fmt, ...)
    local ok, msg = pcall(string.format, fmt, ...)
    if not ok then msg = fmt end
    local f = io.open(log_path, 'a')
    if f then
        f:write(os.date('%m-%d %H:%M:%S'), ' ', msg, '\n')
        f:close()
    end
end

local function hex(data)
    return (data:gsub('.', function(c) return string.format('%02X ', c:byte()) end))
end

local function raw(tag, data)
    if settings.raw_log then log('%s %s', tag, hex(data)) end
end

local function clean(s)
    s = s:gsub('\239(.)', function(c)
        local i = c:byte() - 0x1E
        return EL[i] and ('[' .. EL[i] .. ']') or ''
    end)
    return (s:gsub('[%z\1-\31\127-\255]', ''))
end

local function say(msg)
    windower.add_to_chat(207, '[SynSkill] ' .. msg)
    log('SAY %s', msg)
end

local function vals(t)
    local o = {}
    for i = 1, 8 do o[i] = tostring(t[i] or '-') end
    return table.concat(o, ' ')
end

---------------------------------------------------------------- start record file
local function start_path()
    local p = windower.ffxi.get_player()
    return data_dir .. 'start_' .. (p and p.name or 'unknown') .. '.lua'
end

local function save_start(rec)
    local f = io.open(start_path(), 'w')
    if not f then return end
    f:write('return {\n  items = {\n')
    for _, it in ipairs(rec.items) do
        f:write(string.format('    {id = %d, count = %d},\n', it.id, it.count))
    end
    f:write('  },\n  seq = {\n')
    for _, r in ipairs(rec.seq) do
        f:write(string.format('    {opt = %d, auto = %s, menu = %d, u1 = %d, u2 = %d},\n',
            r.opt, tostring(r.auto), r.menu, r.u1, r.u2))
    end
    f:write('  },\n}\n')
    f:close()
    S.start = rec
    say(string.format('Recorded start: %d item(s), %d menu step(s).', #rec.items, #rec.seq))
end

local function load_start()
    local f = io.open(start_path(), 'r')
    if not f then S.start = nil return end
    local txt = f:read('*all')
    f:close()
    local fn = loadstring(txt)
    local ok, t = pcall(fn or function() end)
    S.start = ok and type(t) == 'table' and t or nil
end

---------------------------------------------------------------- packets out
local function nearest(name, maxd)
    local best, bd
    for _, m in pairs(windower.ffxi.get_mob_array()) do
        if m.name == name and m.valid_target ~= false then
            local d = math.sqrt(m.distance)
            if d <= (maxd or 6) and (not bd or d < bd) then best, bd = m, d end
        end
    end
    return best, bd
end

local function send5b(t, opt, auto, menu, u1, u2)
    local zone = windower.ffxi.get_info().zone
    packets.inject(packets.new('outgoing', 0x05B, {
        ['Target'] = t.id, ['Target Index'] = t.index, ['Option Index'] = opt,
        ['_unknown1'] = u1 or 0, ['_unknown2'] = u2 or 0,
        ['Automated Message'] = auto and true or false,
        ['Zone'] = zone, ['Menu ID'] = menu,
    }))
end

local function poke(t)
    packets.inject(packets.new('outgoing', 0x01A, {
        ['Target'] = t.id, ['Target Index'] = t.index, ['Category'] = 0, ['Param'] = 0,
    }))
end

local function request_currency()
    packets.inject(packets.new('outgoing', 0x10F))
end

---------------------------------------------------------------- control
local schedule_next

local function stop_all(reason)
    if S.running or S.looping or S.pending then say('Stopped: ' .. reason) end
    S.running, S.looping, S.pending = false, false, nil
end

local function act(opt, reason)
    local f = S.furnace
    local mob = f and windower.ffxi.get_mob_by_index(f.index)
    if not mob then
        log('ACT fail: furnace not found (opt %d, %s)', opt, reason)
        return false
    end
    S.pending = {kind = 'feed', opt = opt, t = os.clock()}
    S.last_action = os.clock()
    S.actions = S.actions + 1
    S.wait_update = opt >= 100 and opt <= 107
    log('ACT #%d opt=%d (%s) dist=%.1f hpp=%d cur=[%s] need=[%s] P=%s I=%s',
        S.actions, opt, reason, math.sqrt(mob.distance), mob.hpp or -1,
        vals(S.cur), vals(S.need), tostring(S.pressure), tostring(S.impurity))
    poke(f)
    return true
end

local function begin_session(p)
    S.session, S.finishing = true, false
    S.furnace = {id = p['Target'], index = p['Target Index'], zone = p['Zone'], menu = p['Menu ID'] - 3}
    S.cur, S.pressure, S.impurity = {}, nil, nil
    S.leak, S.leak_fixed, S.overload = nil, false, false
    S.actions, S.wait_update, S.pending = 0, false, nil
    S.session_t, S.last_action = os.clock(), os.clock()
    S.trading = false
    log('SESSION start furnace=%d idx=%d zone=%d menu=%d need=[%s] src=%s',
        S.furnace.id, S.furnace.index, S.furnace.zone, S.furnace.menu, vals(S.need), tostring(S.need_src))
    request_currency()
end

local function end_session(reason)
    if not S.session then return end
    S.session, S.finishing, S.pending = false, false, nil
    S.claimed = false -- each synergy needs a fresh claim
    S.count = S.count + 1
    log('SESSION end (%s) #%d actions=%d cur=[%s] need=[%s]',
        reason, S.count, S.actions, vals(S.cur), vals(S.need))
    request_currency()
    if S.looping then schedule_next(settings.loop_delay) end
end

local function refill()
    local eng = nearest('Synergy Engineer', 6)
    if not eng then say('No Synergy Engineer within 6 yalms.') return false end
    S.pending = {kind = 'refill', npc = {id = eng.id, index = eng.index}, t = os.clock()}
    log('REFILL poke engineer %d', eng.id)
    poke(eng)
    return true
end

local function start_next()
    if not S.looping or S.session then return end
    if not S.start then stop_all('no recorded start - do one synergy by hand first') return end
    local low
    for i = 1, 8 do
        if S.fewell[i] and S.fewell[i] < settings.min_fewell then low = i end
    end
    if low then
        if settings.auto_refill and S.refills < 3 then
            S.refills = S.refills + 1
            if refill() then schedule_next(8) return end
        end
        stop_all('low ' .. EL[low] .. ' fewell (' .. S.fewell[low] .. ')')
        return
    end
    S.refills = 0
    local fur = nearest('Synergy Furnace', 6)
    if not fur then stop_all('no Synergy Furnace within 6 yalms') return end

    -- step 1: talk to the furnace to claim it (no menu, server replies with messages)
    if not S.claimed then
        S.pending = {kind = 'claim', f = {id = fur.id, index = fur.index}, t = os.clock()}
        log('CLAIM poke furnace %d', fur.id)
        poke(fur)
        return
    end

    local inv = windower.ffxi.get_items(0)
    local used, pk, n = {}, {['Target'] = fur.id, ['Target Index'] = fur.index}, 0
    for _, it in ipairs(S.start.items) do
        local slot
        if it.id == 0 then
            slot = 0
        else
            for k = 1, (inv.max or 80) do
                local e = inv[k]
                if e and not used[k] and e.id == it.id and e.count >= it.count and e.status == 0 then
                    slot = k
                    break
                end
            end
        end
        if not slot then
            local r = res and res.items and res.items[it.id]
            stop_all('out of materials (item ' .. (r and r.english or it.id) .. ')')
            return
        end
        used[slot] = true
        n = n + 1
        pk['Item Index ' .. n] = slot
        pk['Item Count ' .. n] = it.count
    end
    pk['Number of Items'] = n
    S.need, S.need_src, S.trading = {}, nil, true
    S.pending = {kind = 'start', f = {id = fur.id, index = fur.index}, t = os.clock()}
    log('START trade to furnace %d, %d item(s)', fur.id, n)
    packets.inject(packets.new('outgoing', 0x036, pk))
end

schedule_next = function(delay)
    coroutine.schedule(start_next, delay)
end

---------------------------------------------------------------- decide
local function decide()
    if S.finishing then
        if os.clock() - S.last_action > 12 then
            log('WARN finish sent 12s ago but session did not end')
            S.last_action = os.clock()
        end
        return
    end
    -- Skilling mode: keep feeding fewell until the furnace fails on its own.
    -- No thwack, repair, valve or lever - the session ends when it breaks.
    if S.wait_update and os.clock() - S.last_action < 5 then return end
    S.wait_update = false
    if S.actions >= settings.max_actions then
        S.finishing = true
        return act(OPT.finish, 'max actions (no failure yet)')
    end
    local bi
    local fe = EL_IDX[tostring(settings.fail_element):lower()]
    if fe and (not S.fewell[fe] or S.fewell[fe] > 0) then
        bi = fe
    else
        -- feed the element we have the most fewell of
        local most
        for i = 1, 8 do
            local n = S.fewell[i] or 0
            if n > 0 and (not most or n > most) then bi, most = i, n end
        end
        if not bi and not next(S.fewell) then bi = 1 end -- counts unknown yet
    end
    if not bi then
        S.looping = false
        S.finishing = true
        say('Out of fewell - finishing and stopping loop.')
        return act(OPT.finish, 'out of fewell')
    end
    return act(99 + bi, string.format('skill feed %s (fewell %s)', EL[bi], tostring(S.fewell[bi] or '?')))
end

---------------------------------------------------------------- HUD
local hud = texts.new(settings.hud)

local function hud_update()
    if not (S.session or S.running or S.looping) then hud:hide() return end
    local lines = {}
    lines[1] = string.format('SynSkill (fail)  %s%s  done:%d', S.running and 'ON' or 'off',
        S.looping and ' LOOP' or '', S.count)
    if S.session then
        local c, n = {}, {}
        for i = 1, 8 do
            if (S.need[i] or 0) ~= 0 or (S.cur[i] or 0) ~= 0 then
                c[#c + 1] = string.format('%s %d/%d', EL[i]:sub(1, 3), S.cur[i] or 0, S.need[i] or 0)
            end
        end
        lines[2] = table.concat(c, '  ')
        lines[3] = string.format('P:%s I:%s act:%d%s%s', tostring(S.pressure or '-'),
            tostring(S.impurity or '-'), S.actions, S.leak and (' LEAK ' .. EL[S.leak]) or '',
            S.overload and ' OVERLOAD' or '')
    end
    local fw = {}
    for i = 1, 8 do fw[i] = EL[i]:sub(1, 2) .. tostring(S.fewell[i] or '?') end
    lines[#lines + 1] = 'fewell ' .. table.concat(fw, ' ')
    hud:text(table.concat(lines, '\n'))
    hud:show()
end

local last_tick = 0
windower.register_event('prerender', function()
    local now = os.clock()
    if now - last_tick < 0.25 then return end
    last_tick = now

    local p = windower.ffxi.get_player()
    if p and (p.status == 2 or p.status == 3) and (S.running or S.looping) then
        stop_all('dead')
    end
    if S.pending and now - S.pending.t > 6 then
        log('TIMEOUT no menu for pending %s opt=%s', S.pending.kind, tostring(S.pending.opt))
        local kind = S.pending.kind
        S.pending = nil
        if (kind == 'start' or kind == 'claim') and S.looping then
            S.claimed = false -- re-claim before the next trade
            schedule_next(settings.loop_delay)
        end
    end
    if S.session and S.running and not S.pending and now - S.last_action >= settings.delay then
        decide()
    end
    hud_update()
end)

---------------------------------------------------------------- incoming
local DIAG_IN = {[0x032] = true, [0x033] = true, [0x034] = true, [0x052] = true, [0x02A] = true,
    [0x036] = true, [0x053] = true, [0x05C] = true}
local DIAG_OUT = {[0x01A] = true, [0x036] = true, [0x05B] = true, [0x016] = true, [0x05C] = true}

windower.register_event('incoming chunk', function(id, data)
    if settings.diag and DIAG_IN[id] then log('DIAG IN 0x%03X %s', id, hex(data)) end
    if id == 0x034 then
        local p = packets.parse('incoming', data)
        local P = S.pending
        local name = windower.ffxi.get_mob_name and windower.ffxi.get_mob_name(p['NPC']) or ''
        if P or S.session or name == 'Synergy Furnace' or name == 'Synergy Engineer' then
            log('IN 0x034 npc=%d (%s) menu=%d pending=%s', p['NPC'], tostring(name), p['Menu ID'],
                P and P.kind or 'none')
            raw('   hex', data)
        end
        if not P then return end
        if P.kind == 'feed' and S.furnace and p['NPC'] == S.furnace.id then
            local m = S.furnace.menu or p['Menu ID']
            if m ~= p['Menu ID'] then log('NOTE stored menu %d vs 0x034 menu %d', m, p['Menu ID']) end
            for _, o in ipairs({147, 143, 143, P.opt, 143}) do send5b(S.furnace, o, true, m) end
            send5b(S.furnace, 0, false, m)
            S.pending = nil
            return true
        elseif P.kind == 'start' and p['NPC'] == P.f.id then
            -- accept the objective / "Yes, commence" (option 150) and hide the menu
            log('START replay %d step(s)', #S.start.seq)
            for _, r in ipairs(S.start.seq) do send5b(P.f, r.opt, r.auto, r.menu, r.u1, r.u2) end
            S.pending = nil
            return true
        elseif P.kind == 'refill' and p['NPC'] == P.npc.id then
            local m = p['Menu ID']
            log('REFILL menu=%d (known good 11001)', m)
            send5b(P.npc, 3, true, m)
            send5b(P.npc, 8, false, m)
            S.pending = nil
            coroutine.schedule(request_currency, 2)
            return true
        end

    elseif id == 0x052 and S.pending and S.pending.kind == 'claim' then
        -- claim poke finished (event released); text may not have matched
        log('CLAIM poke released - trading ingredients')
        S.claimed = true
        S.pending = nil
        coroutine.schedule(start_next, 1.5)

    elseif id == 0x05C and (S.session or S.trading) then
        local b = function(i) return data:byte(i) or 0 end
        if b(33) == 0 and b(18) ~= 0 and b(19) ~= 0 and b(20) ~= 0 then
            local alt = {}
            for i = 1, 8 do
                S.cur[i] = b(3 + 2 * i) - 100
                alt[i] = b(4 + 2 * i) - 100
            end
            if S.need_src ~= 'text' then S.need, S.need_src = alt, '0x05C' end
            S.wait_update = false
            log('STATE cur=[%s] need=[%s] alt05C=[%s]', vals(S.cur), vals(S.need), vals(alt))
        elseif b(6) == 0 and b(7) == 0 and b(8) == 0 and b(33) < 100 then
            for i = 1, 8 do S.fewell[i] = b(1 + 4 * i) % 128 end
            log('FEWELL(0x05C) [%s]', vals(S.fewell))
        else
            log('IN 0x05C unknown')
        end
        raw('   hex', data)

    elseif id == 0x113 then
        local p = packets.parse('incoming', data)
        for i = 1, 8 do S.fewell[i] = p['Synergy Fewell (' .. FEWELL_LABEL[i] .. ')'] end
        log('FEWELL [%s]', vals(S.fewell))

    elseif id == 0x038 and S.session and S.furnace then
        local mob = data:unpack('I', 5)
        if mob == S.furnace.id then
            local t = data:sub(13, 16)
            local n = tonumber(t:match('^ef8(%d)$') or '')
            log('ANIM %s', t)
            if n and n >= 1 and n <= 8 then
                if S.leak == n then
                    S.leak = nil
                else
                    S.leak, S.leak_fixed = n, false
                end
                log('LEAK %s', S.leak and EL[S.leak] or 'cleared')
            end
        end

    elseif id == 0x028 and S.session and S.furnace then
        local p = packets.parse('incoming', data)
        if p['Actor'] == S.furnace.id then
            log('FURNACE action cat=%d param=%s', p['Category'], tostring(p['Target 1 Action 1 Param']))
            if p['Category'] == 7 then
                S.overload = not S.overload
            elseif p['Category'] == 3 or p['Category'] == 11 then
                S.overload = false
            end
        end

    elseif id == 0x04F and S.session then
        end_session('0x04F')

    -- GM-message and tell stops removed at user's request; death and zoning still stop.
    elseif id == 0x00A then
        if S.running or S.looping then stop_all('zoned') end
        S.session, S.trading = false, false
    end
end)

---------------------------------------------------------------- outgoing
windower.register_event('outgoing chunk', function(id, data, modified, injected)
    if settings.diag and DIAG_OUT[id] then
        log('DIAG OUT 0x%03X inj=%s %s', id, tostring(injected), hex(data))
    end
    if id == 0x036 then
        local p = packets.parse('outgoing', data)
        if windower.ffxi.get_mob_name(p['Target']) ~= 'Synergy Furnace' then return end
        S.trading = true
        log('OUT 0x036 trade to furnace (injected=%s)', tostring(injected))
        raw('   hex', data)
        if not injected then
            local inv = windower.ffxi.get_items(0)
            local rec = {items = {}, seq = {}}
            for i = 1, math.min(9, p['Number of Items'] or 9) do
                local idx, cnt = p['Item Index ' .. i], p['Item Count ' .. i]
                if cnt and cnt > 0 then
                    local item_id = (idx == 0) and 0 or (inv[idx] and inv[idx].id) or -1
                    rec.items[#rec.items + 1] = {id = item_id, count = cnt}
                    log('   item slot=%d id=%d count=%d', idx, item_id, cnt)
                end
            end
            S.rec = rec
            S.need, S.need_src = {}, nil
        end

    elseif id == 0x05B then
        local p = packets.parse('outgoing', data)
        local name = windower.ffxi.get_mob_name(p['Target'])
        if name ~= 'Synergy Furnace' and name ~= 'Synergy Engineer' then return end
        if settings.raw_log or not injected then
            log('OUT 0x05B %s opt=%d auto=%s menu=%d inj=%s', name, p['Option Index'],
                tostring(p['Automated Message']), p['Menu ID'], tostring(injected))
        end
        if name ~= 'Synergy Furnace' then return end
        if S.rec and not injected then
            S.rec.seq[#S.rec.seq + 1] = {opt = p['Option Index'], auto = p['Automated Message'] and true or false,
                menu = p['Menu ID'], u1 = p['_unknown1'] or 0, u2 = p['_unknown2'] or 0}
        end
        if p['Option Index'] == 150 and not S.session then
            if S.rec and not injected then
                if #S.rec.items > 0 then save_start(S.rec) end
                S.rec = nil
            end
            begin_session(p)
        end
    end
end)

---------------------------------------------------------------- text
windower.register_event('incoming text', function(original, modified, mode)
    local watch = S.session or S.trading
    if original:find('Difficulty:') and watch then
        local need, found = {}, false
        for c, v in original:gmatch('\239(.)%s*([+-]?%d+)') do
            local i = c:byte() - 0x1E
            if EL[i] then need[i] = tonumber(v) found = true end
        end
        if found then
            for i = 1, 8 do need[i] = need[i] or 0 end
            S.need, S.need_src = need, 'text'
            log('NEED (text) [%s]', vals(need))
        end
    end
    local pr = original:match('Internal pressure: (%d+)')
    if pr then S.pressure = tonumber(pr) end
    local im = original:match('Impurity ratio: (%d+)%%')
    if im then S.impurity = tonumber(im) end
    if original:find('no longer leaking') then S.leak = nil end
    if original:find('Synergy crucible set') or original:find('now have claim over the synergy furnace') then
        S.claimed = true
        if S.pending and S.pending.kind == 'claim' then
            log('CLAIMED (text) - trading ingredients')
            S.pending = nil
            coroutine.schedule(start_next, 1.5)
        end
    end
    if original:find('claim over the synergy furnace has expired') or original:find('relinquished') then
        S.claimed = false
    end
    if original:find('relinquished') or original:find('claim over the synergy furnace has expired') then
        end_session('claim ended')
    end
    if original:find('skill rises') or original:find('skill reaches level') then
        log('SKILL %s', clean(original))
        watch = false
    end
    if watch and mode and mode > 15 then log('TEXT[%d] %s', mode, clean(original)) end
end)

---------------------------------------------------------------- commands
local function help()
    say('//synskill on | off | loop | status | refill | feed <el> | thwack | finish')
    say('//synskill set <key> <value> | log raw on/off | log clear | log mark <note> | forget')
end

windower.register_event('addon command', function(cmd, ...)
    cmd = (cmd or 'help'):lower()
    local args = {...}
    if cmd == 'on' or cmd == 'start' then
        S.running = true
        say('Auto-solve ON. Start a synergy by hand (it will be recorded).')
    elseif cmd == 'loop' then
        S.running, S.looping = true, true
        load_start()
        say('Loop ON.' .. (S.start and '' or ' No recorded start yet - do one by hand first.'))
        if S.start and not S.session then start_next() end
    elseif cmd == 'off' or cmd == 'stop' then
        stop_all('by command')
        S.running, S.looping = false, false
    elseif cmd == 'status' then
        say(string.format('running=%s loop=%s session=%s done=%d start=%s', tostring(S.running),
            tostring(S.looping), tostring(S.session), S.count, S.start and 'recorded' or 'none'))
        say('cur=[' .. vals(S.cur) .. '] need=[' .. vals(S.need) .. '] fewell=[' .. vals(S.fewell) .. ']')
    elseif cmd == 'refill' then
        refill()
    elseif cmd == 'feed' and args[1] and EL_IDX[args[1]:lower()] then
        if S.session then act(99 + EL_IDX[args[1]:lower()], 'manual') end
    elseif OPT[cmd] then
        if S.session then
            if cmd == 'finish' then S.finishing = true end
            act(OPT[cmd], 'manual')
        end
    elseif cmd == 'set' and args[1] and args[2] then
        local k, v = args[1], args[2]
        if defaults[k] == nil or type(defaults[k]) == 'table' then say('Unknown setting ' .. k) return end
        if type(defaults[k]) == 'boolean' then
            settings[k] = (v == 'true' or v == 'on')
        elseif type(defaults[k]) == 'string' then
            settings[k] = v:lower()
        else
            settings[k] = tonumber(v) or settings[k]
        end
        config.save(settings)
        say(k .. ' = ' .. tostring(settings[k]))
        log('SET %s = %s', k, tostring(settings[k]))
    elseif cmd == 'log' then
        local a = (args[1] or ''):lower()
        if a == 'raw' then
            settings.raw_log = (args[2] == 'on')
            config.save(settings)
            say('raw log ' .. (settings.raw_log and 'on' or 'off'))
        elseif a == 'clear' then
            local f = io.open(log_path, 'w')
            if f then f:close() end
            say('Log cleared.')
        elseif a == 'mark' then
            log('MARK %s', table.concat(args, ' ', 2))
            say('Marked.')
        end
    elseif cmd == 'forget' then
        os.remove(start_path())
        S.start = nil
        say('Recorded start forgotten.')
    else
        help()
    end
end)

windower.register_event('load', 'login', function()
    if not windower.ffxi.get_info().logged_in then return end
    load_start()
    log('=== AutoSynergySkilling %s loaded (start %s) ===', _addon.version, S.start and 'recorded' or 'none')
    request_currency()
end)
