# Four factions on one map

One human against three AI commanders, four factions on the map at once, and a
new faction, Wild, that lives off the forests. It builds on
[three factions](../three-factions/README.md); 1v1 and three sides stay playable.

## Stages

1. **The fourth side and its map.** Built. The menu offers 2, 3 or 4 sides.
2. **Wild**: numbers, abilities, look, AI strategy. Built.
3. **Signature units**: one per faction, and a look of its own for every
   faction's miner, swordsman, wizard and dragon. Built.
4. **Balance**: 1v1, three sides, four sides.
5. **Performance** on a real Mac, 300 units on the field plus one player on foot.

People playing against each other is not part of this. It needs networking, and
much of the game assumes one human on the blue side.

## The map

Four keeps in a square around the crater, a forest between every two neighbours,
and four mines side by side underground with a tunnel that joins the outer two.

- A side has two neighbours and one rival across the crater, about 1.4 times as
  far away. That is the same for everyone.
- Marches of the same kind differ by at most 5.5%. With three sides it is 4%. All
  gates face the same way, so in a square a march north is up to three cells
  shorter than the one back. Checked on 180 maps:
  `tools/round_map_check.tscn -- 0 180 4`.
- The board is a little larger (147 by 116 cells on the surface, up from 133 by
  104), each mine a little narrower (32 columns, down from 39).
- A side may have 75 units, not 100 (`Constants.MAX_UNITS_FOUR_SIDES`), so 300 in
  total. On an M4 MacBook Air four full armies of fighters run at about 41 fps
  with 75 a side, 32 with 87 and 26 with 100. To be raised if performance allows.

## Wild

| | What is special |
|---|---|
| Miners | Chop faster and carry more wood, dig gold more slowly |
| Lumber camps | Cheaper, and slowly replant the trees around them |
| Swordsmen | *Ambush*: hidden while standing still among trees, stronger first hit |
| Archers | *Poison*: damage over time, no healing meanwhile |
| Wizards | *Mend*: heal nearby allies |
| Dragon | Breathes poison, not fire, so its own forest does not burn |
| Weakness | Fire, and felled trees |

## Signature units

Each faction has one unit nobody else can train. It should show what the faction
is about and have a clear answer.

| Unit | Strength | Answer to it |
|---|---|---|
| Oracle (Arcane) | Beam that heats up to triple damage on one target, also against dragons | Many small targets, or anything that reaches it |
| Yeti (Brute) | Charge that throws back and stuns; breaks structures | Arrows while it is slow, dragons |
| Steambot (Industrial) | Outranges towers, splash damage | Turn aside, or get close; dragons |
| Treant (Wild) | Roots up to four enemies, heals near trees, leaves trees behind | Fire, fighting it in the open |

First person has no signature units to play as yet; they fight on both sides.

## Faction looks

Miners, swordsmen, wizards and dragons do the same job for everybody (faction
bonuses aside) but look different, and the unit cards use their names.

| | Miner | Swordsman | Wizard | Dragon |
|---|---|---|---|---|
| Arcane | Acolyte | Rune Armor | Star Mage | Crystal Dragon |
| Brute | Yeti Cub | Polar Bear | Troll Shaman | Ram Dragon |
| Industrial | Dwarf | Steam Knight | Volt Engineer | Iron Dragon |
| Wild | Mole | Stag Warrior | Mushroom Druid | Leaf Dragon |

So a faction can no longer stay secret once its people are in sight: a side
learns it when it first sees one of the units, not only at the keep. Archers,
engineers, crawlers and pigeons still look the same for everyone.

## Balance goals

- 1v1: every faction wins 35-65% overall.
- Three sides: every faction and mine wins 25-42% (an even share is 33%).
- Four sides: every faction and mine wins 17-33% (an even share is 25%).
- No match hits the time limit.

### Results

AI matches with Arcane's swordsmen at normal health (they had 10% less) and its
wizards 5% below normal (they had 10% less). No match hit the time limit.

| Wins | 1v1, before | Three sides, before | Three sides, now | Four sides, before | Four sides, now |
|---|---|---|---|---|---|
| Arcane | 42% | 23% | 33% | 29% | 27% |
| Brute | 64% | 41% | 36% | 24% | 24% |
| Industrial | 39% | 33% | 39% | 29% | 30% |
| Wild | 56% | 37% | 26% | 18% | 19% |
| Matches | 72 | 120 | 120 | 120 | 120 |

- In 1v1, Arcane now wins 58% (21 of 36). The pairings without it did not change.
- Four sides with the new health: every faction is inside the 17-33% goal. With
  120 matches each figure is accurate to about 8 points either way, so Wild at
  19% is not proven to be above 17%. These matches ran with the 100-unit limit
  and speed-ups of `feat/four-sides-100-units` merged in; no side had more than
  27 fighters at once, so the limit itself hardly matters here.
- Three sides: Arcane reached the last two as often as the others and then lost
  to Wild (9 of 36) and Industrial (11 of 32). 10% more gold did not help it.
