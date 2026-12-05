# Bridge

Bridge lets you send commands between PCs. If you multibox FFXI on two or more PCs, the normal
`//send` only reaches the windows on the PC you typed it on. `//br send` reaches every window on
every PC.

> **Early development.** Bridge works on the author's two-PC setup, but it has not been tested
> much anywhere else. The setup below is specific: every step matters, and if one is skipped the
> PCs won't hear each other. Expect rough edges and please report problems.

---

## What it can do

| Command | What it does |
|---|---|
| `//br send <target> <cmd>` | Like `//send`, but reaches both PCs. Short form `//br s`. |
| `//br sw <args>` | Runs a Superwarp command on both PCs when the args include `all`/`a` or `party`/`p`. |
| `//br hp|wp|sg|od|li|ew|un|... <args>` | Superwarp shortcuts, e.g. `//br od a`. |
| `//br run <cmd>` | Runs any command here and once on the other PC (its hub window). |
| `//br <name> follow` | `<name>` follows you, even if they're on the other PC. Repeat to stop. |
| `//br all follow` or `//br follow` | Everyone follows you. Repeat to stop. |
| `//br stop` | Everyone stops following. |
| `//br sge <args>` | Runs a Sage command on both PCs. |
| `//br sgefollow <cmd>` | Sets how the other PC follows you after `//br sge ... follow` (`{name}` = you). |
| `//br` | Status: on/off, hub or not, this PC's IP, peers, port. |
| `//br on` / `//br off` | Turn Bridge on, or off as a kill switch. |
| `//br ping` | Test the connection to the other PC(s). |
| `//br peers <ip> <ip> ...` | Set the LAN IP of every PC (including this one). |
| `//br debug` | Log every message to `data/log.txt`. |

`<target>` works the same as the Send addon: a character name, `@all`, `@others`, `@party`,
`@zone` or a job like `@whm`.

---

## Requirements

- **Two or more Windows PCs on the same local network** (a home router, or a direct cable
  between the PCs). Bridge does **not** work over the internet and should never be exposed to it.
- **Windower 4 on every PC.**
- **The Send addon** (comes with Windower) **loaded in every game window**, on every PC.
  `//br send` hands commands to Send.
- Optional: **Superwarp** for the warp commands, and **Sage** for `//br sge`.

---

## Setup

Do every step on **every PC**, unless it says otherwise.

### 1. Give each PC a fixed LAN IP

Bridge finds the other PCs by IP address, so the addresses must not change.

- Easiest: in your router's settings, reserve an IP for each PC (often called "DHCP
  reservation" or "static lease").
- Or set a static IP in Windows: Settings > Network & internet > your adapter > IP assignment >
  Edit > Manual.

To see a PC's current IP, open PowerShell and run:

```powershell
ipconfig
```

Use the **IPv4 Address** of the adapter that connects the PCs (for example `192.168.1.20`).
Write down the IP of every PC.

**Direct cable between two PCs:** give each PC's cable adapter a manual IP on its own subnet,
e.g. `192.168.77.1` and `192.168.77.2`, subnet mask `255.255.255.0`, no gateway. Then use those
IPs in step 4.

### 2. Make the network "Private"

Windows blocks most incoming traffic on "Public" networks.

Settings > Network & internet > your adapter (Wi-Fi or Ethernet) > Network profile type >
**Private network**.

### 3. Allow Bridge through the firewall

Bridge listens on **UDP port 13580**. Open PowerShell **as Administrator** and run:

```powershell
New-NetFirewallRule -DisplayName "Windower Bridge" -Direction Inbound -Protocol UDP -LocalPort 13580 -Action Allow -Profile Private
```

If you use a different antivirus/firewall (Norton, Bitdefender, etc.), allow UDP 13580 there too.

### 4. Install the addon

1. Copy the `Bridge` folder into `Windower/addons/` on every PC.
2. Load it in **every** game window: `//lua load bridge`.
   To load it automatically, add `lua load bridge` to `Windower/scripts/init.txt`.
3. Make sure Send is loaded too: `//lua load send`.

### 5. Tell Bridge the IP of every PC

In any one game window on each PC, type the **same list** on every PC, including that PC's
own IP:

```
//br peers 192.168.1.20 192.168.1.21
```

Bridge works out which IP is its own and treats the rest as the other PCs. The list is saved to
`Bridge/data/settings.xml` for all characters on that PC.

If you see *"Could not find this PC's IP in the peers list"*, the IP you entered for this PC
is wrong. Check it with `ipconfig` again.

### 6. Check it works

1. Type `//br` in a window on each PC. You should see your own IP, the other PC(s) as peers, and
   after a few seconds one window per PC reports **"This window is now the hub for this PC."**
2. On PC 1 type `//br ping`. The **hub window** on PC 1 should show
   `Pong from <PC 2 IP> (hub: <name>)`.
3. Do the same from PC 2.
4. Try a real command: `//br send @all /wave`. Every character on both PCs should wave.

If ping works from both sides, you're set up.

---

## How it works (short version)

- On each PC, one game window becomes the **hub**: it owns the UDP port and receives messages
  from the other PCs. The windows on one PC agree on a single hub automatically. If the hub
  window closes, another window takes over within a few seconds.
- `//br send` runs the command on your PC through Send, then sends it to the other PCs. Their hub
  passes it to Send there. Targets like `@others`, `@party` and `@zone` are adjusted so they
  mean the same thing on the other PC.
- Duplicate messages are dropped, and a **flood guard** turns Bridge off if more than 60 messages
  a second come through (to protect the game). Turn it back on with `//br on`.
- Bridge only accepts messages from the IPs in your peers list.

---

## Troubleshooting

| Problem | Try this |
|---|---|
| `Could not find this PC's IP in the peers list` | Run `ipconfig` and fix the IP with `//br peers ...`. |
| Ping gets no pong | Check steps 2 and 3 on the **other** PC (Private network + firewall rule). Make sure the other PC has a hub (`//br` on it). |
| Ping works one way only | The PC that never receives has the firewall problem. |
| No window says it's the hub | Another program may be using UDP 13580. Unload and reload Bridge in one window. |
| `//br send` works on this PC but not the other | Load Send on the other PC's windows. |
| Bridge says it turned itself OFF | The flood guard tripped. Find what was spamming, then `//br on`. |
| Need more detail | `//br debug`, then read `Bridge/data/log.txt`. |

Settings live in `Bridge/data/settings.xml`:

- `port`: UDP port (default 13580). Must be the same on every PC, and the firewall rule must match.
- `peers`: comma-separated IPs of every PC.
- `max_rate`: flood guard limit in messages per second (default 60).
- `sge_follow`: command the other PC runs after `//br sge ... follow`.

---

## Credits

Follow movement, zoning and cast-pause logic ported from **FastFollow** by DiscipleOfEris.
