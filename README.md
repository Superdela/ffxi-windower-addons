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
| AminonTP | `//atp` | Aminon helper |
| AutoEscha | `//es` | Pops Escha / Reisenjima NMs from nearby ???. Stops on death, zoning, GM messages and tells. |
| AutoTrump | `//at` | Trust/trump helper |
| Balthier | `//bal` | |
| Bridge | `//br` | Sends commands between Windower instances, including across PCs that share a Windower folder |
| HotSegs | `//hs` | Sheol C segment HUD. Posts the total on zone-out, then resets. |
| Meow | `//meow` | |
| OpenSesame | | |
| PartyDistance | `//pdist` | Shows distance to party members |
| Penance | `//pen` | |
| QuestionMarkers | `//qm` | Highlights ??? targets. Includes a native DLL (`libs/_TargetRing.dll`) built from `src/`. |
| Relock | | |
| RemoteEquip | `//remoteequip` | Gear viewer with SP ability timers and inventory. Run `icon_extractor.lua` to build the `icons/` folder. |
| SortieRadar | `//sr` | Sortie HUD |

## Warning

Some of these addons automate gameplay. Automation is against the FFXI
terms of service and can get accounts banned. Use at your own risk.
