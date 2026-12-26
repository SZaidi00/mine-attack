# Mine Attack

A standalone 2D RTS made in Godot 4.7.

## Premise
Mine ore underground, train an army, and destroy the enemy base. The game blends the mining/unit-training loop of **Stick War: Legacy** with the layered, upgrade-gated digging of **SteamWorld Dig**, wrapped in a cold, post-apocalyptic theme inspired by **Frostpunk**.

---

## Download and play

The easiest way to play is from a release:

1. Go to the [**Releases**](https://github.com/SZaidi00/mine-attack/releases) page.
2. Download the latest zip for your platform:
   - **macOS**: `MineAttack-macOS.zip`
   - **Windows**: `MineAttack-Windows.zip`
   - **Linux**: `MineAttack-Linux.zip`
3. Extract the zip.
   - **macOS**: open `MineAttack.app`. If Gatekeeper warns that the app is from an unidentified developer, right-click the app and choose **Open**.
   - **Windows**: run `MineAttack.exe`.
   - **Linux**: run `./MineAttack.x86_64` from the extracted folder.
4. Pick a difficulty and faction, then press **Play**.

> **Web build**: If you want to play in a browser, the `MineAttack.html` and supporting files are also attached to each release. Serve them over HTTP (not `file://`) — see the web instructions below.

---

## Getting it running locally

### Option A — Run in the Godot editor (recommended for development)

1. Install **Godot 4.7 or newer** from [godotengine.org/download](https://godotengine.org/download) (the standard build, not .NET).
2. Clone or download this repository.
3. Open Godot's project manager, click **Import**, and select the `project.godot` file in the project root.
4. Press **F5** (or the Play button). The main menu opens — pick a difficulty and press **Play**.

No other setup is required: there are no external dependencies, no build step, and all assets are included.

### Option B — Play in the browser (web export)

1. Export the web build (replace `godot` with the path to your Godot binary if it is not on your `PATH`):

   ```bash
   godot --headless --path . --export-release "Web" build/MineAttack.html
   ```

   > Requires the Godot 4.7 web export templates installed (Godot → Editor → Manage Export Templates).

2. Serve the `build/` folder over HTTP. **Opening the .html file directly (file://) will not work**, and Godot 4 web builds need cross-origin isolation headers, so use the included helper:

   ```bash
   python3 tools/serve_web.py 8080
   ```

3. Open **http://localhost:8080/MineAttack.html** in your browser.

### Running the tests

The project uses [GUT](https://github.com/bitwes/Gut) (bundled in `addons/gut/`). Run the suite headless:

```bash
godot --headless --path . -s addons/gut/gut_cmdln.gd -gdir=res://tests -gexit
```

### Exporting desktop and web builds

Run the release exporter (replace `godot` with the path to your Godot binary if it is not on your `PATH`):

```bash
tools/export_all.sh
```

This produces `build/MineAttack.html`, `build/MineAttack.app`, `build/MineAttack.exe`, `build/MineAttack.x86_64`, `MineAttack-macOS.zip`, `MineAttack-Windows.zip`, and `MineAttack-Linux.zip`.

---

## Controls

- **Left-click / drag**: select units (Shift adds to selection).
- **Right-click**: context order — move, attack, mine, chop trees, breach the wall, enter/exit the mine.
- **Click your base, then right-click**: choose where new units go. Your mine sends new miners to dig, trees near a lumber camp send them to chop, open ground gathers the army, **Shift** + ground is a waiting spot for miners, and the base itself clears both.
- **I**: select miners who are waiting for an order.
- **1 / 2 / 3 / 4 / 5 / 6**: train Miner / Swordsman / Archer / Wizard / Dragon / Pigeon.
- **Ctrl+A / Ctrl+M / Ctrl+F / Ctrl+D**: select all units / miners / fighters / dragons.
- **R**: open the research panel. **K / Delete**: disband selected units.
- **WASD / Arrow keys**: pan camera. **Mouse wheel**: zoom.
- **Tab**: toggle surface / underground camera view.
- **Space / Esc**: pause menu, with a **unit guide** (what every unit does, its numbers and what beats it) and the how-to-play page. Hovering a training button shows the same card.
- **F3**: debug overlay (debug builds).

## First-person mode

Pick **First Person** in the main menu (keyboard and mouse). Two AI commanders fight the war; you are one body in it.

- You start as a **miner**. Climb down the shaft, dig gold, carry it to your keep. Or walk up to a tree near a friendly lumber camp and chop: wood pays less, but your commander gets it for building. It goes in your own purse, and your commander gets a bonus on top.
- At your keep, press **E** for the armory and buy a class: Soldier 120, Archer 240, Wizard 420, Dragon 800. Better picks cost 90 and 250. If the gold your first pick can dig is running out, your commander pays what you are missing for the second one.
- A class stays yours until you die in it. Switching between miner and classes you own is free at the keep.
- Die in a bought class and you lose it. Die as a miner and you wait: 12 seconds, and longer each time in a row.
- Attack enemies whenever you like. Kills, structures and keep damage pay a little coin.
- The war has five phases. Armies march more often, keeps crack faster, and in the **Last Stand** both keeps crumble, so every match ends. No keep can fall in the first ten minutes, before **Open War**.

| Key | Action |
| --- | --- |
| **WASD**, mouse | Move, look |
| **Shift** | Sprint |
| **Left mouse** (hold) | Dig, swing, shoot |
| **Right mouse** | Class ability: Prospect, Block, Steady aim, Blink, Dive |
| **E** or **F** | Ladder, armory |
| **1–5**, **6** | In the armory: pick a class, buy a better pick |
| **-** and **=** | Mouse sensitivity |
| **Esc** | Pause |

## Playing the game

- Train units from the bottom bar and watch production in the queue panel on the right.
- Miners wait at the base until you send them to the mine, including the ones you start with. After that they dig, deliver, and go back by themselves.
- **Two resources.** Gold pays for units, research, traps and lumber camps. Timber pays for towers, walls, lanterns and engineer repairs. The **2D legacy** map (Mode in the main menu) has no forests, so everything costs gold there.
- **Lumber camp** (Build menu, 150 gold, 90 for Wild): miners can chop any tree within 8 cells of a finished camp. Right-click a tree with miners selected to send them. If the camp falls, its loggers stop.
- The **Gold / Timber** panel at the top left shows who is on which job. **+** and **−** move a miner, a click on the row selects the crew, and the switch below sets what new miners do.
- Wood is finite and equal for both sides. Trees block the way until they are felled. In Endless mode forests slowly grow back.
- Dragon fire sets forests alight. Fire spreads from tree to tree, burned wood is lost, and units standing in it get hurt.
- Miners dig blind: they don't know where ore is until a tile yields gold — then they remember it and come back.
- Upgrade miners (layers, carry, speed) and each fighter type (HP, damage) from the bottom bar.
- Stances: **Attack** (rush the enemy base), **Defend** (hold), **Garrison** (mine), **Rally** (right-click a point — fighters hunt everything on the surface, miners included).
- Archers and wizards keep their standoff range automatically; units slowly heal when out of combat.
- Dead miners drop their cargo where they fell — walk any miner over it to collect.
- Use the **1×/2×/3×** buttons in the top bar to change game speed. Every new game starts at 1×.

## Layers

- Layers 1–2: Miner Level 1
- Layers 3–4: Miner Level 2
- Layers 5–7: Miner Level 3

The central wall separating the two mines can be broken by miners on either side when ordered to mine it.

## Game concepts

### Factions
Before each match you pick one of four factions; the enemy's faction is a hidden random pick, revealed when you first see one of its units. Miners, swordsmen, wizards and dragons look different in every faction. Each faction grants passive stat modifiers and activates a set of unit abilities:

- **Arcane**: magic-focused — stronger wizards, **Rune Blade** first-strike bonus, **Blink**, **Arcane Shot**, **Mana Burn**, **Miner Reveal**.
- **Brute**: raw combat power — tankier swordsmen, **Berserk** rage, **Heavy Bolt**, **Fortify**, **Miner Fight Back**, **Dragon Crush**.
- **Industrial**: economy and production — cheaper fighters, bonus starting gold and an extra miner, faster tower building, cheaper walls, **Swarm**, **Volley**, **Supply Drop**.
- **Wild**: fights from the forest — swordsmen **Ambush** (standing still among trees hides them, and the first hit is stronger), archers and the dragon **Poison**, wizards **Mend** their allies. Chops faster, and its cheap lumber camps grow the trees back. Digs gold slower, and fire takes its cover away.

Each faction also has one unit nobody else can train (key **9**):

- **Oracle** (Arcane, 260 gold): a floating hooded seer. Its beam hits instantly, dragons included, and burns up to three times as hot the longer it stays on one target. Frail, and slow against a crowd.
- **Yeti** (Brute, 350): a huge beast of the ice. It charges, throws back and stuns everyone around the target, and does far more damage to walls, towers and keeps. Slow between charges.
- **Steambot** (Industrial, 280): a walking boiler with a cannon on its shoulder, the only ground unit that outranges a tower. Its shells lead walking troops, so only turning aside dodges them, and it cannot fire at anything close or flying.
- **Treant** (Wild, 300): roots hold up to four enemies in place. It heals near trees, burns well, and leaves up to three trees where it falls.

Hover the faction cards in the main menu to see the full description.

### Fog of war and vision
The map is hidden until your units or structures reveal it. **Lanterns** provide permanent vision and can be upgraded through three tiers. Place them from the build menu. Towers and walls also block sight and movement until destroyed.

### Weather and dynamic terrain
The battlefield changes over time:

- **Snowstorms** reduce vision and movement; surface units take frost damage. Get miners underground or back to the mine entry until the storm passes (underground units and buildings are safe).
- **Volcano eruptions** rain meteors on the surface, leaving burning ground that damages units and structures. They fall at random, and every side gets its share.
- **Lava rises** from the bottom of the mine, forcing you upward and eventually turning flooded cells into new ore.
- **Cave-ins** drop 3×3 rock blocks that deal damage and push units. A miner cut off from its ladder calls **SOS** and digs for the exit; up to two miners with room in their bags dig in to meet it.

### Research
Open the research panel with **R** to advance along mutually-exclusive branches. Completing a tech locks its alternative, but you can respec once per match for 500 gold. Research unlocks traps, burning-ground spells, stronger surface combat, guerrilla tactics, and siege master upgrades.

### Structures
Use the radial build menu to place:

- **Lanterns**: permanent vision, upgradeable through three tiers.
- **Towers**: ranged defense that attacks enemies in range.
- **Walls**: block enemy movement and sight.
- **Traps**: hidden area damage triggered by enemy units.

## Win condition

Destroy the enemy building before it destroys yours. Difficulty (Easy / Normal / Hard / Nightmare / Godly) scales the AI's economy, training speed, aggression, and how fiercely its sieges fight back.

---

## Automated releases

This repository includes a pre-push hook in `.githooks/pre-push`. When you push to `main`, it automatically:

1. Runs `tools/export_all.sh` to rebuild the macOS, Windows, and Linux zips.
2. Creates a new GitHub release with an auto-incremented patch version (e.g., `v0.1.0` → `v0.1.1`).
3. Attaches `MineAttack-macOS.zip`, `MineAttack-Windows.zip`, and `MineAttack-Linux.zip` to the release.

To enable the hook after cloning, run:

```bash
git config core.hooksPath .githooks
```

To skip the hook for a single push:

```bash
SKIP_RELEASE=1 git push origin main
```

To set a specific version instead of auto-incrementing:

```bash
VERSION_OVERRIDE=v0.2.0 git push origin main
```

# For my local
tools/export_all.sh
