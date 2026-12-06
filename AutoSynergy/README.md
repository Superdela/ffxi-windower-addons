# AutoSynergy

Author: Psyn

Automates synergy at a Synergy Furnace using packets. It claims the furnace, trades your
ingredients, accepts the objective, feeds fewell to match the target values, handles furnace
problems and finishes the synergy, then repeats.

For skill-ups by failing on purpose, use the sister addon **AutoSynergySkilling**.
Do not load both at once.

## Setup

1. `//lua load AutoSynergy`
2. Stand next to a Synergy Furnace.
3. `//asyn on`, then do **one synergy by hand** (talk to the furnace, trade the ingredients,
   accept). The addon records the trade and menu choice and finishes that synergy for you.
4. `//asyn loop` to repeat it automatically.

The recorded start is saved per character in `data/start_<name>.lua`.
`//asyn forget` deletes it so you can record a different recipe.

## How it plays

- Feeds the element furthest below its target; finishes when all targets are met.
- Overload: thwack. Furnace HP low: repair.
- High pressure: pressure valve. High impurity: safety lever.
- Leak: feeds the counter element once.

## Loop

Each loop: claim the furnace (talk to it), trade the ingredients, accept the objective
(menu hidden), solve, finish, wait, repeat.

The loop stops when:
- you die or zone
- you run out of materials
- any fewell drops below `min_fewell` (or it refills, if `auto_refill` is on)

## Commands (`//asyn` or `//autosynergy`)

| Command | What it does |
|---|---|
| `on` / `off` | Auto-solve on/off |
| `loop` | Loop using the recorded start |
| `status` | Show state, values and fewell |
| `refill` | Re-fewell at the Synergy Engineer (stand within 6 yalms) |
| `feed <element>` | Feed one element by hand (fire, ice, wind, earth, thunder, water, light, dark) |
| `thwack` `valve` `lever` `repair` `finish` | Furnace actions by hand |
| `set <key> <value>` | Change a setting |
| `log clear` / `log mark <note>` / `log raw on\|off` | Log tools |
| `forget` | Delete the recorded start |

## Settings (`//asyn set <key> <value>`)

| Key | Default | Meaning |
|---|---|---|
| `delay` | 2.5 | Seconds between furnace actions |
| `pressure_max` | 70 | Open the pressure valve at/above this |
| `impurity_max` | 60 | Pull the safety lever at/above this % |
| `repair_hpp` | 30 | Repair the furnace below this HP % |
| `tolerance` | 0 | Stop feeding an element within this of its target |
| `max_actions` | 150 | Finish after this many actions |
| `leak_fix` | true | Feed the counter element on a leak |
| `loop_delay` | 6 | Seconds between synergies |
| `min_fewell` | 10 | Loop stops/refills below this |
| `auto_refill` | false | Re-fewell automatically when low |

## Log

Actions and results are written to `data/log.txt`. For troubleshooting, add raw packet dumps
with `//asyn log raw on` (the log then grows fast).
`//asyn log clear` before a test, `//asyn log mark <note>` to flag a moment.

## Notes

- Packet flow is based on the open-source Synergy addon by Colway / Sebastien Gomez.
- Only death and zoning stop it. It does not stop for tells or GM messages.
- Automation can get accounts banned. Use at your own risk.
