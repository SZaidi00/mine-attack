# Online play: up to four people

People play against and with each other on the four-sided map. One hosts and gets
a room key, the others type it. There are no accounts and no public room list.

- [Try it on one Mac](#try-it-on-one-mac)
- [How a match is put together](#how-a-match-is-put-together)
- [The approach, and why](#the-approach-and-why)
- [Hosting the room server](#hosting-the-room-server)
- [Steps](#steps), [tests](#tests), [to be tested on a real Mac](#to-be-tested-on-a-real-mac),
  [not done](#not-done), [open decisions](#open-decisions)

## Try it on one Mac

Three Terminal windows, all in the project folder. Replace `godot` with
`/Applications/Godot.app/Contents/MacOS/Godot` if it is not on the path.

```bash
godot --headless --path . --import     # once, after switching to this branch
python3 tools/relay/relay.py           # window 1: the room server, leave it running
godot --path .                         # window 2: the first player
godot --path .                         # window 3: the second player
```

First player: **Play Online** > **Host a room**. The key is at the top. Second
player: **Play Online**, type the key, **Join**, **Ready**. The first one starts.

**Two Macs on the same Wi-Fi:** start the server with
`python3 tools/relay/relay.py --bind 0.0.0.0`, find that Mac's address with
`ipconfig getifaddr en0`, and enter `ws://<address>:8377` as the room server in
both games.

## How a match is put together

The room has four seats. The host fills free ones with AI commanders of any
difficulty, each its own, or leaves them empty. That works the same with one, two
or three free seats. Everybody picks a faction and a team.

- **Teams.** Sides with the same team number share what they see, cannot hurt each
  other, walk through each other's walls and win together. Everybody on a team of
  their own is a free-for-all.
- **Two players** can therefore play each other with the other seats empty, play
  each other with AI in between, or be allies against one or two AI. Three buttons
  set the usual line-ups: *Everybody alone*, *Players against AI*, *Two against two*.
- Seats around the crater: allies sit next to each other, two lone sides across
  from each other. An empty seat's ground belongs to nobody and cannot be built on.
- Factions are open in the lobby, so nobody needs to scout them. Two sides may play
  the same one.
- Nobody can pause or change the speed. Weather is that of Normal difficulty.
- When a keep falls its player can stay and watch. After the match, *Back to room*
  brings everybody back into the same room.

**Dropping out.** The game reconnects by itself for 50 seconds. After 12 seconds an
AI commander looks after the side, at the difficulty of its seat (Normal), and hands it back when
the player returns. That also works after a crash: start the game and type the same
key. If the *host's* connection drops, everybody waits up to a minute. If the host
quits, the match is over: it runs on the host's machine.

## The approach, and why

**The host's machine runs the match and sends every guest what its side can see.**
A small server passes the messages along.

What had to fit: four sides, up to 400 units, desktop and web, fog that holds,
home routers, people dropping out and coming back.

| | Host sends state (chosen) | Server runs the match | Everybody runs the same match (lockstep) |
|---|---|---|---|
| Fog | Holds: a guest never receives what it cannot see | Holds for everybody, the host too | Broken by design: every machine knows everything |
| Needs | Nothing new in the rules | The same, plus a machine that runs a whole match per room | Identical results on every machine, bit for bit |
| Data | Measured below: 1 to 19 kB/s per guest | The same | Least: only orders |
| Dropping out, coming back | Send the current state, done | The same | Replay the whole match, or build a state transfer anyway |
| Cost | A tiny server | One CPU core per match | A tiny server |
| Weak spot | The host has no delay and could cheat; the match ends with the host | Hosting costs and upkeep | One rounding difference and the match falls apart |

**Lockstep is out because the simulation is not deterministic**, checked in the code:

- Everything moves in `_process(delta)`, by the length of the frame just drawn.
- Movement, separation and aiming use floats and `sin`/`cos`, which a web build and
  a Mac need not round alike.
- Some 80 lines with unseeded `randf`/`randi` in units, weather, terrain events
  and the AI.
- Fog is worked out one side per *rendered* frame (`GridFogOfWar.tick`), and the
  crowd squares once per frame (`UnitCrowd`). What a unit notices depends on the
  frame rate.
- Coin pickups go through the physics engine; ids depend on creation order.

Changing all that means rewriting the simulation and re-doing the balance. A
**dedicated server** uses the same messages as the chosen approach. The host's
half (`HostSync`) reads the match and nothing else, so it can move to a headless
Godot later if cheating hosts or ending matches become a problem.

**Why a relay and WebSockets.** Two home routers do not let each other in, but both
let their owners out. So host and guests connect *out* to one address, and no port
needs opening. WebSockets work in desktop and web builds alike without plugins.
Direct connections (WebRTC) would save a detour, but need a native add-on on
desktop, and a relay anyway for pairs whose routers refuse. The price: a lost packet
holds up the ones behind it, which shows as a short stutter on bad Wi-Fi.

### How it works

- Orders are plain data (`scripts/net/side_orders.gd`). The mouse, the keyboard and
  the panels all make them. In single player and on the host they are carried out at
  once, on a guest they travel to the host. The host checks each one: own units
  only, visible targets only, the same prices and building rules.
- Ten times a second `HostSync` reads what there is and sends each guest the
  differences. A unit is 28 bytes, or 8 when it only moved. Ground is sent when it
  has changed *and* somebody looks at it.
- `NetReplica` puts that into the same scene single player uses, with the scene's
  own rules asleep (`GameManager.is_replica`). So the interface, the fog and the 3D
  view need no second version.
- The game takes for granted that you are side 0 (blue). Every guest swaps its number
  with 0 (`MatchSetup.local_team`). Everybody is blue at home.
- The map layout travels as data and the rock comes from the seed. Every guest
  reports a checksum of its ground; if it differs, the host sends the ground whole.

**What fog does not cover.** A guest knows the map seed, so a modified game could
work out where gold *was* at the start. Units, buildings, digging and money of others
never reach it. The host's machine knows everything.

### Measured (cloud machine, no graphics, real separate processes)

| | |
|---|---|
| Quiet match, 2 to 4 players | 1 to 2 kB/s per guest |
| 400 fighters around the crater, 4 players | up to 19 kB/s per guest, so about 57 kB/s up for the host |
| Host's extra work | up to 6.4 ms in one frame in that battle, about 1 ms in a quiet match |
| An hour of play for four | well under 200 MB through the server |

## Hosting the room server

`tools/relay/relay.py` is one file and needs only Python. It passes messages on and
stores nothing. A match is a few kilobytes a second, so the smallest machine anywhere
is plenty. **Nothing has been deployed or paid for.** Prices are what the providers
or reviewers listed in December 2026; check before ordering.

| | Cost | Good for | Mind |
|---|---|---|---|
| **Your Mac + Cloudflare quick tunnel** | Free, no account | A first evening with friends | New address every time; the Mac must stay on; meant for trying out |
| **Render, free plan** | Free | Playing now and then | Sleeps after 15 quiet minutes; the first player then waits about a minute, so the first try to host may fail. The paid plan (about $7 a month) does not sleep |
| **Fly.io**, smallest machine | About $2.20 a month plus $0.02 to 0.04 per GB | Always on, a fixed address. **Recommended** | Needs a card |
| **Own small server** (Hetzner and others) | About €4 to 6 a month | If you want one anyway | You look after updates and the certificate |

Whichever it is, the address starts with `wss://` (encrypted). A web build served
over https can use nothing else.

**Free, tonight:**

```bash
brew install cloudflared
python3 tools/relay/relay.py                          # window 1
cloudflared tunnel --url http://localhost:8377        # window 2, prints https://<words>.trycloudflare.com
```

Everybody enters `wss://<words>.trycloudflare.com` as the room server. (Cloudflare
documents WebSockets for its tunnels in general but does not mention the quick ones,
and this has not been tried.)

**Fly.io:**

```bash
brew install flyctl && fly auth signup
cd tools/relay
fly launch --name <a-name-of-yours> --internal-port 8377 --vm-memory 256 --ha=false --no-deploy
# in the fly.toml it wrote: auto_stop_machines = "off", min_machines_running = 1
fly deploy --ha=false
```

One machine only (`--ha=false`): rooms live in memory, and with two machines
friends could land on different ones. Address: `wss://<a-name-of-yours>.fly.dev`.

**Render:** New > Web Service > this repository, root directory `tools/relay`,
language Docker, plan Free. Address: `wss://<name>.onrender.com`.

**Then build the address into the game** so that nobody has to type it: Project
Settings > `mineattack/online/relay_url` (in `project.godot`), and export. A player can
still enter another one in the Play Online screen. `-- --relay=<address>` on the
command line beats both.

The server limits rooms (500), message sizes and speed, and slows down guessing: 12
wrong keys a minute per address. Keys have five letters, 33 million possibilities.

## Steps

1. **Sides**: allies, several people, a difficulty per AI. Built.
2. **Orders as data** for any side. Built.
3. **Room server**. Built.
4. **Session**: rooms, lobby, AI seats, teams, starting together. Built.
5. **State**: host to guests, by sight. Built.
6. **Dropping out**: reconnect, AI stand-in, return. Built.
7. **On real machines over the internet**: smoothness, delay, feel. Open.
8. **Balance** with people and teams. Open.

## Tests

```bash
python3 tools/relay/test_relay.py             # the room server, over real sockets
python3 tools/net_test/run.py                 # whole matches between separate game processes
python3 tools/net_test/run.py two takeover    # only some
```

`run.py` plays through the real session with scripted players and compares, every five
seconds, each guest's screen with what the host says that side should see: units,
structures, sight, ground, money. GUT: `test_online_rules`, `test_net_setup`,
`test_net_lobby`, `test_online_match`.

## To be tested on a real Mac

- Two windows side by side: do units on the guest's screen glide, or do they step?
  Movement is smoothed over 0.13 s (`UnitReplica.GLIDE_SEC`).
- Frame rate of host and guest with four full armies. The host's macOS window in the
  background runs at 30 frames a second.
- Delay between click and reaction over the internet, and on bad Wi-Fi.
- Sounds and effects on the guest: blows, arrows, dragon breath, meteors, lava, cave-ins.
- A web build as guest, and as host. A browser slows down a hidden tab, so a host
  must keep it in view.
- The lobby on a phone.

## Not done

- **Taking control of a unit** (V) is switched off online.
- **The match ends with the host.** Nobody else can take it over.
- Guests do not see coin pickups, corpses or the small coin numbers at the keep.
- No chat, no pings to an ally, no shared control or gifts between allies.
- Fighting is not predicted on the guest: a unit reacts one round trip after the click.
- An AI stand-in does not know what its player was up to.

## Open decisions

- Where the room server runs (above).
- Are two people alone on the four-sided map too far apart? The three-sided or the 1v1
  map would need the same work as this one did, but less of it.
- Shared sight between allies: always on now.
- May two sides pick the same faction? Allowed now; single player never does it.
