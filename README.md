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
| AutoTrump | `//at` | Manages Trump Cards and grabs card cases from any available bag to keep you stocked. Warns when cards are low. |
| Balthier | `//bal` | He is the leading man. Manages the clipping plane and FPS of foreground and background instances. |
| HotSegs | `//hs` | Sheol C segment HUD. Posts the total on zone-out, then resets. |
| Meow | `//meow` | It Meows |
| OpenSesame | `//os` | Opens doors for you, even when it shouldn't. Has a door ignore list for specific doors you don't want opened: `//os ignore [name]` adds or removes a door (no name = current target), `//os list` shows the list. |
| PartyDistance | `//pdist` | Shows distance to party members |
| Penance | `//pen` | Tracks Penance and displays a timer. Posts 2 warnings to party chat near the end of the duration. |
| QuestionMarkers | `//qm` | Puts a ring around ??? targets. You can also choose other targets to ring: `//qm add <name>`, `//qm remove <name>`, `//qm list` (names are case-sensitive and saved to `data/settings.xml`). Includes a native DLL (`libs/_TargetRing.dll`) built from `src/`. Ring graphic and ring-drawing function by **BroGuyPal**. |
| Relock | `//relock` | Manages lockstyles across multiple instances. |
| RemoteEquip | `//remoteequip` | Gear viewer with SP ability timers and inventory. Works with a companion executable (`RemoteEquip.exe`) that shows every character's gear in one window and lets you change gear from it. The addon talks to it over local UDP ports 19890/19891. Run `icon_extractor.lua` to build the `icons/` folder. |
| SortieRadar | `//sr` | Sortie HUD |

## Warning

Some of these addons automate gameplay. Automation is against the FFXI
terms of service and can get accounts banned. Use at your own risk.
