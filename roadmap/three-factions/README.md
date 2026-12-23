# Three factions on one map

A free-for-all where Arcane, Brute and Industrial each hold a keep, and the last
one standing wins. It is a new mode. The 1v1 game stays as it is.

Status: playable. Tick "Three factions" on the faction screen (3D and first person,
not endless). Stages 1 and 2 are done, stage 4 is built, and stage 3 (whom the
commanders attack) is built and just meets its balance goals, with Brute at the
lower edge. To watch
three commanders without playing: `tools/war_sim/war_sim.tscn -- --round`.

![Map sketch](map.svg)

A rolled map in the game, fog off:

![The round map in the game](map-in-game.jpg)

## What the player gets

- **Standard:** pick a faction; two AI commanders play the other two.
- **First person:** three AI commanders fight, and you are one miner in one of
  the three armies.
- Attacking one rival leaves you open to the other, and a losing side can
  recover while the other two fight.

## Map

- **Shape:** a round valley about 100 cells across, ringed by mountains. Today's
  valley is 141 × 32.
- **Keeps:** three, in a triangle, about 65 cells apart. In 1v1 they are about
  105 apart, so armies meet sooner.
- **Fairness:** the walk between each pair of keeps, and from each keep to its
  mine and nearest forest, must match within 5%. This is measured on the real
  path: walking diagonally over square cells is not equally long in every
  direction, so a triangle that looks even may not be.
- **Middle:** a crater with gold lying on the surface. It runs out, and it is
  the reason to leave home early. All other gold is underground.
- **Crater trees:** a few trees scattered around the crater, the same number
  towards each side. They are extra timber for whoever holds the middle, and
  dragons can burn them. The three roads in stay clear.
- **Forests:** one small home grove per side, and one larger forest between
  each pair of keeps, besides the crater trees.

### Underground

The underground is a flat side view, so the three mines sit next to each other.
That alone would be unfair: the middle mine would have two neighbours to defend
against and the outer ones only one.

The fix is a **ring tunnel** joining the two outer ends. Every mine then has a
wall to break through on both sides and can be raided from both. The ring tunnel
starts walled off like the others, so all three mines start equally safe.

A mine's place underground no longer has to match its place on the surface. Each
mine entrance stores which shaft it leads to.

## Rules

| Question | Proposal | Why |
| --- | --- | --- |
| Who can you attack? | Both rivals, always. No alliances | Simple to read, and nothing to negotiate with an AI |
| What happens when a keep falls? | That side is out. Its units and buildings go; its mine stays open to anyone | The winner gets access, not a pile of gold that decides the match |
| You are knocked out in standard mode | Keep watching or leave | You can see who wins without being forced to |
| You are knocked out in first person | The match ends for you with your career summary | Your army is gone, so there is nobody left to play for |
| How does it end? | Last keep standing | The first-person war clock still forces an ending. Standard mode has no clock, so stage 3 checks it for stalemates |

The third side needs a colour that is not blue, red or the gold used by the
interface. The sketch uses purple; it has to be checked for colour-blind players.

## AI: who to attack

The 1v1 AI has one enemy and never chooses. Here each commander scores both
rivals and keeps its choice for at least 60 seconds:

1. **Strength seen.** Prefer the stronger rival, so nobody runs away with it.
2. **Revenge.** Prefer whoever damaged us in the last minute.
3. **Weakness.** Prefer a keep that is nearly down. (Distance is left out: the
   three keeps are equally far apart.)
4. **Dogpile limit.** Score a rival lower while the other AI is attacking it,
   unless it is clearly in the lead.

It only uses what its own scouts have seen, as in 1v1. It also keeps some
defenders home, because the third side can arrive while its army is away.

## Work, in order

### 1. Any number of sides, with no change to 1v1

The game assumes two sides nearly everywhere:

| Where | Uses of "player side" or "enemy side" |
| --- | --- |
| Shared state (economy, research, factions, stats) | 105 |
| Interface | 80 |
| AI and player controllers | 65 |
| World and buildings | 47 |
| 3D view | 34 |
| First person | 19 |
| Units | 18 |

- One list of the sides in the match, and one place that answers "who are my
  enemies?". About a dozen places now work it out as "the other one".
- The human is always on the first side, so the interface can keep asking about
  "the player". What has to go is code that reads "first side" as "left half of
  the map".
- The match ends when one side is left, not when any keep falls.

**Done when:** the whole test suite passes, tests only change where they set up
sides, and 36 AI matches give the same win rates and lengths as before, within
normal spread.

### 2. The map

Round valley, crater, three mines, ring tunnel, minimap and camera limits.

**Done when:** the 5% fairness rule holds on 200 random maps, and every keep can
reach both others on all of them.

**Measured** with `godot --headless --path . res://tools/round_map_check.tscn` on
the paths the game finds, 200 maps: none breaks the rule. Largest gap between
sides: keep to keep 3.9%, keep to mine 3.0%, keep to trees 0.9%, keep to the
crater gold 4.2% (average over its rocks). Keeps are 61 to 64 cells apart.

**Crater gold:** nine rocks of 180 gold, three turned towards each keep, in plain
sight. A bag holds three times what it does in the mine, or the long walk would
never pay. By the walking distances and digging speeds of a first-level miner that
is about 1.4 gold a second against 1 in the mine; stage 3 measures it in play.

### Performance check, before stage 3 starts

Compare a full 1v1 match (200 units) with a full three-way match (300 units) on
the round map, at 1× and 10× speed:

- time per frame for the simulation, average and worst 1%;
- time per frame for the 3D view, and draw calls, on a real graphics card
  (`tools/capture/run_bench.sh`);
- match loading time.

**Done when** the three-way match costs at most 1.5 times the 1v1 match per
frame, in line with the extra units, and adds no new stutters over 50 ms.

**First pass done (before the round map exists).** Script and engine time per frame
in the 3D game without drawing, two armies marching into each other on the 1v1
map, old and new code run side by side on the same Linux machine:

| Units | Before | After |
|---|---|---|
| 200 | 29.8 ms | 18.1 ms |
| 300 | 50.3 ms | 27.9 ms |

Graphics cost is not in these numbers. `stress_300` and `battle_300` in
`tools/capture/run_bench.sh` measure it on a real graphics card.

**On a MacBook Air (M4, 1920×1080), after stage 2.** Frame times stop at 16.7 ms
because the display caps them, so "16.7" means "60 fps or better".

| Run | Average | Slowest 5% | Longest |
|---|---|---|---|
| 200 units fighting | 16.7 ms | 20 ms | 30 ms |
| 300 units standing, 1v1 map | 16.7 ms | 18 ms | 32 ms |
| 300 units standing, round map | 17.4 ms | 30 ms | 46 ms |
| 300 units fighting, 1v1 map | 24 ms | 29–32 ms | 45 ms |

No frame took longer than 50 ms. The slow frames came from work bunched into
single frames: the minimap repainted every cell four times a second, whole armies
looked for targets in the same frame, and all sides' scouting was updated at once.
All three are now spread out. Old and new code side by side on Linux, without
drawing: slowest 5% on the round map 55 → 21 ms, in the battle 37 → 26 ms. The Mac
run has to be repeated with that version.

### 3. The AI and balance

**Done when**, over at least 60 AI matches:

- each faction wins 25–42% (an even share is 33%);
- each position on the map wins 25–42%;
- no match hits the time limit;
- the first side knocked out is not usually the one both others attacked from
  the start.

**Measured over 60 matches** (map seeds 3001–3060): no time limit was hit, the
longest took 16 minutes.

| | Wins | | Wins | | Wins |
|---|---|---|---|---|---|
| Arcane | 33% | Left mine | 25% | Blue | 30% |
| Brute | 25% | Middle mine | 37% | Red | 37% |
| Industrial | 42% | Right mine | 38% | Purple | 33% |

With 60 matches each figure can be off by about 12 points. Brute is the weak spot:
it was the first side out in 29 of 60 and mines a third less gold than
Industrial. The first side out was fought by both others for most of the opening
four minutes in fewer than a third of the first 51 matches.

### 4. First person and the interface

Third side on the scoreboard, minimap, end screen and faction picker.

## Risks

- **Speed.** Up to 300 units instead of 200, a third fog map, and a larger grid
  for finding paths. See the performance check below.
- **Stage 1 touches 84 of the 173 script files.** It should be merged before other
  large changes start, or both sides will conflict constantly.
- **Balance has to be measured twice.** A faction that is fair in 1v1 may not be
  in a three-way war: Industrial gains most from being left alone.

## Decided

- A fallen side's mine stays open to both survivors.
- The ring tunnel starts walled off.
- The crater has surface gold, with a few trees around it.
