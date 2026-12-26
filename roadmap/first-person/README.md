# First-person mode

You are one body on a battlefield two AIs are fighting over.

## Brief

- First-person view inside the existing 3D world. You start as a **miner**.
- Mine gold, carry it home, and it becomes **your own purse** (separate from the
  team's treasury). Spend it to become a soldier, archer, wizard, or dragon.
- Class prices are their own table, not the RTS training costs.
- You can go back to being a miner at any time to earn more.
- Die as a bought class: that class is lost and must be bought again.
  Die as a miner: wait out a respawn timer.
- Both teams are run by AI commanders that own economy, training, and strategy.
  The match must escalate to war and end; two turtling AIs is a bug.

## How the war is made to end

Two commanders left alone mass behind towers and trade three units at a time.
`WarClock` walks every match through five phases both sides share:

| Phase | From | What changes |
| --- | --- | --- |
| Mustering | 0:00 | Keeps are warded: 10% damage, and never below 70% health |
| Skirmish | 4:00 | Smaller, more frequent waves; 20% keep damage, never below 40% |
| Open War | 10:00 | The wards are gone (40% damage). Waves ignore the "we would lose" veto and never retreat |
| Total War | 16:00 | Keeps stop healing; armies stop turning back to defend; 90% damage |
| Last Stand | 21:00 | Both keeps crumble at the same, growing rate; 200% damage |

Both treasuries also get a stipend that grows by phase, so a side that lost its
miners can still field armies. The last phase is the guarantee: two untouched
keeps fall in under five minutes, so no match can run past about 26 minutes.
Whoever did more damage before then wins.

The health floor (`FP_WAR_KEEP_FLOOR`) is what sets the shortest match. A lower
damage share alone does not: an army that wins the first big fight camps at the
keep and grinds it down in a few minutes at any share.

## The player's career

| | Miner | Soldier | Archer | Wizard | Dragon |
| --- | --- | --- | --- | --- | --- |
| Price | free | 120 | 240 | 420 | 800 |
| Right mouse | Prospect | Block | Steady aim | Blink | Dive |

- Deposits pay the player in full. The commander gets 75% on top, so mining
  helps the war even if you never fight.
- Bounties are small on purpose: a life as a soldier earns back about half its
  price, so a lost class always means another trip down the mine.
- Better gear, bought at the armory (keys 7 and 8) for the class you are wearing:
  a weapon (sword, bow, staff, fire) and armor, three levels each. Level 2 is 25%
  more damage or health, level 3 is 50%. The miner has armor; the pick is its
  weapon. Gear is kept when the class is lost, like the pick. Prices are in
  `Constants.FP_GEAR` and have not been measured in full matches yet.
- Picks cost 90 and 250. Gold in the two layers of the first pick never grows
  back, and the armies' miners dig there too, so a slow player could be stuck
  with it for good. Once half of what is left there would not pay for the
  second pick, the commander adds what is missing (`commander_pays_pick`).
- Miner respawn: 12 s, plus 4 s per miner death in a row, at most 28 s.
- Fallen miners drop their gold and any miner can pick it up.

## Measuring

`tools/war_sim/run.sh "1 2 3 4" 4 --player --difficulty 1` plays full matches
with a scripted player and prints winner, length and career. Re-run it after
changing any `FP_*` constant.

## Not done yet

- Touch and gamepad controls (the menu button is hidden on touch devices).
- The player cannot build or use faction abilities.
