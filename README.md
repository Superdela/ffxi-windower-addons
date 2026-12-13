# FFXI Windower 4 addons

Lua addons for [Windower 4](https://www.windower.net/) (Final Fantasy XI), by Psyn.

## Install

Copy an addon's folder into `Windower/addons/`, then in game:

```
//lua load <name>
```

Settings and logs are created in each addon's `data/` folder on first run.

## Addons

| Addon | Commands | What it does |
|---|---|---|
| AminonTP | `//atp` | Tracks Absorb-TP and reports to chat when an absorb is high. HUD shows the cooldown on multibox instances. |
| AutoSynergy | `//asyn` | Automates synergy at the Synergy Furnace: claims it, trades your ingredients, feeds fewell to match the targets, handles overload/pressure/impurity and loops. Record one synergy by hand first. See [AutoSynergy/README.md](AutoSynergy/README.md). |
| AutoSynergySkilling | `//synskill` | Synergy skill-ups: same loop as AutoSynergy, but keeps feeding fewell until the synergy fails. Don't load both at once. See [AutoSynergySkilling/README.md](AutoSynergySkilling/README.md). |
| AutoTrump | `//at` | Manages Trump Cards and grabs card cases from any available bag to keep you stocked. Warns when cards are low. |
| Balthier | `//bal` | He is the leading man. Manages the clipping plane and FPS of foreground and background instances. |
| Bridge | `//br` | Enables commands between PCs: `//br send` works like `//send` but reaches every PC on your LAN, plus cross-PC Superwarp and follow. **Early development; setup is specific:** follow [Bridge/README.md](Bridge/README.md) step by step. |
| Cards | `//cards` | Turns all your Crest Cards into spheres, one synth after another. Pulls cards and crystals from Satchel/Sack/Case, opens one cluster when you run out of crystals, and keeps Ionis up when you stand near Fleuricette or Quiri-Aliri in Adoulin. `//cards start`, `//cards stop`, `//cards delay <sec>`. |
| HotSegs | `//hs` | Sheol C segment HUD (total, run time, last run). Posts the total to party after zoning out, then resets. `//hs show` shows the HUD anywhere so you can drag it. |
| Meow | `//meow` | It Meows |
| OpenSesame | `//os` | Opens doors for you, even when it shouldn't. Has a door ignore list for specific doors you don't want opened: `//os ignore [name]` adds or removes a door (no name = current target), `//os list` shows the list. |
| PartyDistance | `//pdist` | Shows distance to party members |
| Penance | `//pen` | Tracks Penance and displays a timer. Posts 2 warnings to party chat near the end of the duration. |
| QuestionMarkers | `//qm` | Puts a ring around ??? targets. You can also choose other targets to ring: `//qm add <name>`, `//qm remove <name>`, `//qm list` (names are case-sensitive and saved to `data/settings.xml`). Includes a native DLL (`libs/_TargetRing.dll`) built from `src/`. Ring graphic and ring-drawing function by **BroGuyPal**. |
| Relock | `//relock` | Manages lockstyles across multiple instances. |
| SortieRadar | `//sr` | Sortie HUD |

## Also by Psyn

- [RemoteEquip](https://github.com/Superdela/RemoteEquip): multibox gear viewer, addon and companion app.

## Warning

Some of these addons automate gameplay. Automation is against the FFXI
terms of service and can get accounts banned. Use at your own risk.
