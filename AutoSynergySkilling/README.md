# AutoSynergySkilling

Author: Psyn

Levels synergy skill by failing on purpose. It claims the Synergy Furnace, trades your
ingredients, accepts the objective, then keeps feeding fewell until the synergy fails on its
own, and repeats.

For actually succeeding at synergy, use the sister addon **AutoSynergy**.
Do not load both at once.

## Setup

1. `//lua load AutoSynergySkilling`
2. Stand next to a Synergy Furnace.
3. `//synskill on`, then do **one synergy by hand** (talk to the furnace, trade the
   ingredients, accept). The addon records the trade and menu choice.
4. `//synskill loop` to repeat it automatically.

The recorded start is saved per character in `data/start_<name>.lua`.
`//synskill forget` deletes it so you can record a different recipe.

## How it plays

- Feeds the element you have the most fewell of (or `fail_element`) every `delay` seconds.
- No thwack, repair, valve or lever: the furnace runs until it breaks.
- If it hasn't failed after `max_actions` feeds, it finishes the synergy anyway.
- The furnace can hurt you when it overloads. Watch your HP.

## Loop

Each loop: claim the furnace (talk to it), trade the ingredients, accept the objective
(menu hidden), feed until it fails, wait, repeat.

The loop stops when:
- you die or zone
- you run out of materials
- any fewell drops below `min_fewell` (or it refills, if `auto_refill` is on)

## Commands (`//synskill` or `//autosynergyskilling`)

| Command | What it does |
|---|---|
| `on` / `off` | Auto mode on/off |
| `loop` | Loop using the recorded start |
| `status` | Show state, values and fewell |
| `refill` | Re-fewell at the Synergy Engineer (stand within 6 yalms) |
| `feed <element>` | Feed one element by hand |
| `thwack` `finish` | Furnace actions by hand |
| `set <key> <value>` | Change a setting |
| `log clear` / `log mark <note>` / `log raw on\|off` | Log tools |
| `forget` | Delete the recorded start |

## Settings (`//synskill set <key> <value>`)

| Key | Default | Meaning |
|---|---|---|
| `delay` | 2.5 | Seconds between feeds |
| `fail_element` | auto | Element to keep feeding, or `auto` = most fewell |
| `max_actions` | 150 | Finish after this many feeds if it hasn't failed |
| `loop_delay` | 6 | Seconds between synergies |
| `min_fewell` | 5 | Loop stops/refills below this |
| `auto_refill` | false | Re-fewell automatically when low |
| `diag` | false | Log every event/menu/trade packet (for troubleshooting) |

## Log

Actions and results are written to `data/log.txt`. For troubleshooting, turn on extra detail
with `//synskill set diag on` and `//synskill log raw on` (the log then grows fast).

## Notes

- Packet flow is based on the open-source Synergy addon by Colway / Sebastien Gomez.
- Only death and zoning stop it. It does not stop for tells or GM messages.
- Automation can get accounts banned. Use at your own risk.
