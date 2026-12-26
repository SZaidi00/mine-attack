extends Node

# ─── DEBUG ───
const DEBUG: bool = false
const DEBUG_SEED: int = 12345

# ─── ECONOMY ───
const STARTING_COIN: int = 500
const STARTING_MINERS: int = 2
const MAX_UNITS: int = 100
const MAX_UNITS_FOUR_SIDES: int = 75  # four armies of 100 fighters run at about 26 fps on an M4 Air
# The training queue is uncapped — limited only by coin and population.
# Welfare trickle (EconomyManager): a team with zero living miners and not
# enough coin to buy one gains WELFARE_COIN every WELFARE_INTERVAL seconds of
# game time, so a wiped economy can always re-staff eventually. The AI's amount
# is scaled by the difficulty coin multiplier (rates, never rules).
const WELFARE_COIN: int = 10
const WELFARE_INTERVAL: float = 30.0
# Baseline income: both teams trickle a little coin every interval from match
# start, so the early game never stalls waiting on the first deposit trips.
# The AI's share scales with the difficulty coin multiplier (rates, never
# rules). Welfare (above) remains the anti-death-spiral rescue for wiped
# economies.
const BASELINE_INCOME_COIN: int = 5
const BASELINE_INCOME_INTERVAL: float = 10.0

# ─── UNIT COSTS ───
const COSTS: Dictionary = {
	"miner": 50,
	"swordsman": 100,
	"archer": 150,
	"wizard": 250,
	"dragon": 400,
	"pigeon": 100,
	"engineer": 75,
	"crawler": 120,
	"oracle": 260,
	"yeti": 350,
	"steambot": 280,
	"treant": 300,
}

# ─── TRAIN TIMES (seconds) ───
const TRAIN_TIMES: Dictionary = {
	"miner": 3.0,
	"swordsman": 5.0,
	"archer": 6.0,
	"wizard": 10.0,
	"dragon": 14.0,
	"pigeon": 8.0,
	"engineer": 6.0,
	"crawler": 8.0,
	"oracle": 10.0,
	"yeti": 13.0,
	"steambot": 11.0,
	"treant": 12.0,
}

# ─── UNIT STATS ───
# Fighter stats are authoritative in scripts/resources/units/*.tres.
# (The old FIGHTER_STATS dictionary was removed in Phase 2 to avoid a second
# source of truth.)

const MINER_STATS: Dictionary = {
	1: { "hp": 50, "speed": 60, "mine_dps": 12, "carry": 20, "max_layer": 2 },
	2: { "hp": 75, "speed": 70, "mine_dps": 24, "carry": 30, "max_layer": 4 },
	3: { "hp": 100, "speed": 80, "mine_dps": 50, "carry": 40, "max_layer": 7 }
}

# Authoritative mining swing stats per upgrade level. DPS = damage * swings.
const MINING_STATS: Dictionary = {
	1: { "damage": 6, "swings": 2.0 },   # 12 dps
	2: { "damage": 8, "swings": 3.0 },   # 24 dps
	3: { "damage": 10, "swings": 5.0 },  # 50 dps
}

# ─── TIMBER ───
# Second resource (step two of the field economy). Miners chop trees inside
# the range of a lumber camp; timber pays for towers, walls, lanterns and
# engineer repairs. Prices kept their old numbers, so one timber is worth
# about one gold.
const STARTING_TIMBER: int = 200
# Per miner level: wood cut per second and wood carried per trip.
const LOGGER_STATS: Dictionary = {
	1: { "chop_per_sec": 1.0, "carry": 20 },
	2: { "chop_per_sec": 1.4, "carry": 28 },
	3: { "chop_per_sec": 1.8, "carry": 36 },
}
const LOGGER_SWINGS_PER_SEC: float = 1.6
# Forest generation (GridForest): trees per side, in exactly equal numbers.
# Home grove near the keep, side forest behind the lines, big middle forest.
const FOREST_TREE_WOOD: int = 90
const FOREST_GROVES: Array[Dictionary] = [
	{ "id": "home", "trees": 14 },
	{ "id": "side", "trees": 26 },
	{ "id": "middle", "trees": 40 },
]
# Rows kept free of trees along the front road, so armies always have a lane.
const FOREST_OPEN_FRONT_ROWS: int = 5
# Dragon fire: how long a tree burns, what it loses, how the blaze spreads.
const FOREST_BURN_TIME: float = 8.0
const FOREST_BURN_LOSS: float = 0.5
const FOREST_BURN_FELL_BELOW: int = 25  # less wood than this left = it falls
const FOREST_SPREAD_AT: float = 2.5
const FOREST_SPREAD_CHANCE: float = 0.32
const FOREST_SPREAD_GENERATIONS: int = 2
const FOREST_MIN_IGNITE_RADIUS: float = 40.0
# Endless mode only: a felled tree grows back after this long.
const FOREST_REGROW_SEC: float = 150.0

# ─── SIGNATURE UNITS ───
# One extra fighter per faction (FactionData.signature_unit), rules in
# unit_signature.gd, numbers in COSTS / FIGHTER_UPGRADES and the unit's .tres.
const SIGNATURE_UNITS: Dictionary = { "oracle": "arcane", "yeti": "brute", "steambot": "industrial", "treant": "wild" }
# Who can hurt a dragon (pigeons too).
const ANTI_AIR_UNITS: Array[String] = ["archer", "wizard", "oracle"]
# Oracle: each hit in a row on the same target burns hotter, up to the maximum.
const ORACLE_HEAT_STEP: float = 0.25
const ORACLE_HEAT_MAX: float = 3.0
# Yeti: runs at a target this far away, then slams everyone around it.
const YETI_CHARGE_MIN_PX: float = 72.0
const YETI_CHARGE_MAX_PX: float = 224.0
const YETI_CHARGE_SEC: float = 2.5
const YETI_CHARGE_COOLDOWN: float = 12.0
const YETI_CHARGE_SPEED: float = 2.6
const YETI_SLAM_RADIUS_PX: float = 52.0
const YETI_SLAM_DAMAGE_MULT: float = 1.5  # of its normal hit
const YETI_SLAM_PUSH_PX: float = 32.0
const YETI_SLAM_STUN_SEC: float = 0.7
# Treant: roots, healing near trees, a grove where it falls, and fear of fire.
const TREANT_ROOT_COOLDOWN: float = 10.0
const TREANT_ROOT_RADIUS_PX: float = 104.0
const TREANT_ROOT_TARGETS: int = 4
const TREANT_ROOT_SEC: float = 2.5
const TREANT_HEAL_PER_SEC: int = 5
const TREANT_FIRE_MULT: float = 1.5
const TREANT_SPROUTS: int = 3

# ─── WILD FACTION ───
# Ambush (swordsman): standing still among trees hides it from every rival
# until one comes close; the first strike out of hiding hits harder.
const AMBUSH_STILL_SEC: float = 1.5
const AMBUSH_COVER_CELLS: int = 2  # trees this close count as cover...
const AMBUSH_COVER_TREES: int = 2  # ...and it takes this many, none on fire
const AMBUSH_REVEAL_PX: float = 64.0
const AMBUSH_STRIKE_SEC: float = 5.0  # how long after leaving cover the bonus lasts
const AMBUSH_DAMAGE_MULT: float = 1.75
# Poison (archer, and the dragon's breath): damage over time. A poisoned unit
# neither regenerates nor can be mended.
const POISON_TICK_SEC: float = 1.0
const POISON_ARROW_DPS: float = 2.0
const POISON_ARROW_SEC: float = 4.0
const POISON_BREATH_DPS: float = 5.0
const POISON_BREATH_SEC: float = 5.0
# Mend (wizard): heals the worst wounded allies around it.
const MEND_INTERVAL_SEC: float = 3.0
const MEND_RADIUS_PX: float = 128.0
const MEND_TARGETS: int = 3
const MEND_HP: int = 12
# A stump within range of a Wild lumber camp grows back after this long.
const CAMP_REPLANT_SEC: float = 120.0

# ─── LUMBER CAMP ───
# Costs gold, never timber, so a side can always get back into the wood.
const LUMBER_CAMP_COST: int = 150
const LUMBER_CAMP_HP: int = 350
const LUMBER_CAMP_BUILD_TIME: float = 8.0
const LUMBER_CAMP_RANGE_CELLS: int = 8
const LUMBER_CAMP_VISION: int = 4
const LUMBER_CAMP_MAX_COUNT: int = 3
const LUMBER_CAMP_MIN_DISTANCE: int = 5  # cells between own camps

# How far an idle miner scans for dropped coin pickups (killed-miner cargo).
const MINER_COIN_SCAN_RANGE_CELLS: int = 8

# ─── MINER UPGRADES ───
const MINER_UPGRADE_COSTS: Dictionary = {
	2: 500,   # L1 → L2
	3: 1500   # L2 → L3
}

# ─── FIGHTER UPGRADES ───
# Team-wide per-type levels (like miner upgrades). Level 1 rows mirror the
# .tres base stats; levels 2–3 are authoritative overrides applied on top
# (roughly +30% HP and +25% damage per level).
const FIGHTER_UPGRADE_COSTS: Dictionary = {
	"swordsman": { 2: 400, 3: 1200 },
	"archer": { 2: 500, 3: 1500 },
	"wizard": { 2: 600, 3: 1800 },
	"dragon": { 2: 800, 3: 2400 },
	"oracle": { 2: 600, 3: 1800 },
	"yeti": { 2: 700, 3: 2100 },
	"steambot": { 2: 600, 3: 1800 },
	"treant": { 2: 650, 3: 1950 },
}
const FIGHTER_UPGRADES: Dictionary = {
	"swordsman": {
		1: { "hp": 150, "damage": 7.5 },
		2: { "hp": 195, "damage": 9.5 },
		3: { "hp": 245, "damage": 12.0 },
	},
	"archer": {
		1: { "hp": 80, "damage": 12.0 },
		2: { "hp": 105, "damage": 15.0 },
		3: { "hp": 130, "damage": 19.0 },
	},
	"wizard": {
		1: { "hp": 60, "damage": 37.5 },
		2: { "hp": 80, "damage": 47.0 },
		3: { "hp": 100, "damage": 58.0 },
	},
	"dragon": {
		1: { "hp": 120, "damage": 45.0 },
		2: { "hp": 155, "damage": 56.0 },
		3: { "hp": 200, "damage": 70.0 },
	},
	"oracle": {
		1: { "hp": 120, "damage": 7.0 },
		2: { "hp": 155, "damage": 9.0 },
		3: { "hp": 195, "damage": 11.0 },
	},
	"yeti": {
		1: { "hp": 440, "damage": 24.0 },
		2: { "hp": 570, "damage": 30.0 },
		3: { "hp": 720, "damage": 37.5 },
	},
	"steambot": {
		1: { "hp": 90, "damage": 54.0 },
		2: { "hp": 115, "damage": 67.5 },
		3: { "hp": 145, "damage": 84.0 },
	},
	"treant": {
		1: { "hp": 400, "damage": 18.0 },
		2: { "hp": 520, "damage": 22.5 },
		3: { "hp": 650, "damage": 28.0 },
	},
}

# ─── BUILDINGS ───
const PLAYER_BUILDING_HP: float = 5000.0
const ENEMY_BUILDING_HP: float = 5000.0

# ─── FOG OF WAR (Revamp Phase 1) ───
# Vision radii in grid cells. Miners only light the layer they are on (a
# miner's lamp does not shine up the shaft); surface fighters and buildings
# light only the surface, while underground lanterns light only the
# underground. A tile left behind by vision stays "remembered" for
# FOG_MEMORY_DURATION seconds of game time, then fades back to full fog.
const VISION_MINER_SURFACE: int = 4
const VISION_MINER_UNDERGROUND: int = 3
const VISION_SWORDSMAN: int = 8
const VISION_ARCHER: int = 12
const VISION_WIZARD: int = 10
const VISION_DRAGON: int = 14
const VISION_PIGEON: int = 2
const VISION_ENGINEER: int = 6
# Crawlers live underground: their lamp lights the mine like a miner's
# (slightly farther — raiding is their job), and only the layer they are on.
const VISION_CRAWLER: int = 4
const VISION_SIGNATURE: Dictionary = { "oracle": 10, "yeti": 8, "steambot": 8, "treant": 8 }
const VISION_BUILDING: int = 6
# Surface sight around a team's own mine entry (the portal is crewed and lit),
# so the shaft mouth never sits in the dark between the base and midfield.
const VISION_MINE_ENTRY: int = 3
# Built walls carry a brazier: a tiny surface light radius (just the wall
# cell and its neighbors) so a wall line is never pitch dark.
const VISION_WALL: int = 1
const FOG_MEMORY_DURATION: float = 10.0
const FOG_COLOR: Color = Color("#05070a")
# Alpha of the fog overlay on remembered tiles (revealed tiles draw none).
const FOG_MEMORY_ALPHA: float = 0.7

# ─── LANTERNS (Revamp Phase 1) ───
# Surface lanterns: static vision structures, built on the own half's surface
# row and upgraded in place T1 → T2 → T3. Radii are deliberately smaller than
# the half-map width so a single lantern (even T3) cannot light the entire
# side; players must place several lanterns and/or upgrade them to maintain
# coverage. Max count is raised so a lighting network is affordable.
# Lantern, tower and wall prices are in TIMBER; traps, camps, units and
# research cost gold.
const LANTERN_T1_COST: int = 200
const LANTERN_T2_COST: int = 600
const LANTERN_T3_COST: int = 1000
const LANTERN_T1_VISION: int = 4
const LANTERN_T2_VISION: int = 7
const LANTERN_T3_VISION: int = 10
const LANTERN_HP: int = 500
const LANTERN_BUILD_TIME: float = 5.0
const LANTERN_MAX_COUNT: int = 8
const LANTERN_MIN_DISTANCE: int = 3  # cells between surface lanterns
# Underground lanterns: placed in dug-out tunnel cells; they permanently
# reveal buried ore in their radius for the owning team (like an Ore Sonar
# scan that never expires).
const UNDERGROUND_LANTERN_COST: int = 100
const UNDERGROUND_LANTERN_VISION: int = 5
const UNDERGROUND_LANTERN_HP: int = 200
const UNDERGROUND_LANTERN_BUILD_TIME: float = 3.0
const UNDERGROUND_LANTERN_MAX_COUNT: int = 7
const UNDERGROUND_LANTERN_MIN_DISTANCE: int = 2  # cells between underground lanterns

# ─── PLACEABLE STRUCTURES (Revamp Phase 3) ───
# Sentry towers: static surface defenses that auto-attack the highest-priority
# enemy in range (fighters > miners > buildings) and double as vision sources.
# Factions override cost/HP/damage/cooldown/build speed (see FactionData).
# TOWER_VISION is deliberately smaller than the 10-row surface band is tall,
# so a single tower — even one placed mid-band — cannot light the whole band;
# full-width coverage takes a second tower and/or lanterns (like the lantern
# radii below, it is also smaller than the half-map width). Vision is shorter
# than attack range on purpose: a lone tower out-shoots its own sight and
# relies on the team's lanterns/pigeons/units to spot far targets.
const TOWER_COST: int = 300
const TOWER_HP: int = 800
const TOWER_RANGE_CELLS: int = 8
const TOWER_DAMAGE: int = 12
const TOWER_COOLDOWN: float = 1.2
const TOWER_BUILD_TIME: float = 8.0
const TOWER_MAX_COUNT: int = 4
const TOWER_VISION: int = 4  # surface only
const TOWER_MIN_BUILDING_DISTANCE: int = 2  # cells from any building/mine entry
# Placeable walls: single-cell surface barriers that block movement (A* solid
# once built) and projectiles. Destroyed by fighter attacks. Adjacent same-team
# walls link into a chain (posts + rails — see WallSegment). Factions override
# cost and max count (Industrial: 30g, 15).
# (PLACED_ prefix: WALL_HP/WALL_* already name the central wall's constants.)
const PLACED_WALL_COST: int = 50
const PLACED_WALL_HP: int = 400
const PLACED_WALL_BUILD_TIME: float = 3.0
const PLACED_WALL_MAX_COUNT: int = 12
# Destroyed towers/walls drop this share of their build cost (as lanterns do).
const STRUCTURE_SALVAGE_RATIO: float = 0.5
# Player-initiated demolition of own towers/walls/lanterns/traps refunds this
# share of the structure's total spent cost directly as coin (no pickup).
const STRUCTURE_DEMOLISH_REFUND_RATIO: float = 0.25

# ─── PIGEON SCOUT ───
# Flying scouts trained from sentry towers. They provide vision but are fragile
# and only vulnerable to anti-air attackers (archers, wizards, dragons, towers).
const PIGEON_MAX_COUNT: int = 2
const PIGEON_LINGER_ENEMY_TIME: float = 12.0
const PIGEON_LINGER_HOME_TIME: float = 5.0

# ─── ENGINEER (support unit) ───
# Engineers repair friendly STRUCTURES only (walls, towers, lanterns, and the
# team's main building) — never units (units regen out of combat via
# UNIT_REGEN_*). The channel restores ENGINEER_REPAIR_HP_PER_SEC and charges
# ENGINEER_REPAIR_TIMBER_PER_HP from the team's timber as each point lands;
# repair pauses (idle in place) when the team cannot afford the next point.
# A structure damaged within the last ENGINEER_REPAIR_LOCKOUT_SEC cannot be
# repaired, so a live siege can never be out-repaired.
const ENGINEER_REPAIR_HP_PER_SEC: float = 15.0
const ENGINEER_REPAIR_TIMBER_PER_HP: float = 0.5
const ENGINEER_REPAIR_LOCKOUT_SEC: float = 3.0

# ─── DYNAMIC TERRAIN & EVENTS (Revamp Phase 4) ───
# Lava rising: every LAVA_MIN/MAX_INTERVAL seconds of match time (random,
# uniform) a warning sounds, then a random span of bottom layers floods.
# The flood top is picked between LAVA_TOP_LAYER_MIN and MAX (layer 1 is the
# shallowest; layer 7 is the deepest). Before LAVA_TOP_LAYER_UNLOCK_TIME the
# minimum top is LAVA_TOP_LAYER_EARLY_MIN, so the most severe floods (top
# layer 3) cannot happen in the first 7 minutes. Units caught in the zone
# die instantly (no cargo drop), underground lanterns are destroyed, and
# every non-wall cell becomes indestructible LAVA. After LAVA_DURATION the
# lava recedes into diggable MAGMA_ROCK (0 gold), with MAGMA_ORE_CHANCE per
# cell of high-value FRESH_ORE instead — on layers 5, 6, and 7.
const LAVA_MIN_INTERVAL: float = 70.0
const LAVA_MAX_INTERVAL: float = 125.0
const LAVA_WARNING_TIME: float = 5.0
# Creeping tide: lava rises from the bottom to the wave peak over this many
# seconds, then recedes back down. There is no fixed "active" hold at the top;
# the tide flows in and out continuously.
const LAVA_CREEP_UP_TIME: float = 8.0
const LAVA_CREEP_DOWN_TIME: float = 8.0
const LAVA_TOP_LAYER_MIN: int = 3
const LAVA_TOP_LAYER_MAX: int = 7
const LAVA_TOP_LAYER_EARLY_MIN: int = 5
const LAVA_TOP_LAYER_UNLOCK_TIME: float = 420.0
const MAGMA_ROCK_HP: int = 150
const MAGMA_ORE_CHANCE: float = 0.4
const MAGMA_ORE_MIN: int = 100
const MAGMA_ORE_MAX: int = 200
# While the tide is creeping up, units standing in a newly flooded lava cell are
# re-checked this often (in-flight paths can carry stragglers into the zone).
const LAVA_SWEEP_INTERVAL: float = 0.5
# Non-linear lava wave (Revamp Phase 4+): each rise follows a cosine profile so
# the flood height varies by column. Amplitude is in rows (not layers); cycles
# are full waves across the underground width. A secondary, faster wave is added
# so the surface looks uneven rather than a single clean curve.
const LAVA_WAVE_AMPLITUDE_MIN: int = 1    # rows
const LAVA_WAVE_AMPLITUDE_MAX: int = 3    # rows
const LAVA_WAVE_CYCLES_MIN: float = 1.5
const LAVA_WAVE_CYCLES_MAX: float = 3.0
const LAVA_WAVE_SECONDARY_AMP: float = 0.6   # rows
const LAVA_WAVE_SECONDARY_CYCLES: float = 5.0
# Cave-ins: sudden 3×3 collapses underground. Diggable tiles become
# indestructible SOLID_ROCK for CAVEIN_ROCK_DURATION seconds, units in the
# area take CAVEIN_DAMAGE and are pushed to the nearest walkable cell, and
# underground lanterns in the area are destroyed.
const CAVEIN_MIN_INTERVAL: float = 45.0
const CAVEIN_MAX_INTERVAL: float = 75.0
const CAVEIN_AREA_SIZE: int = 3  # 3x3
const CAVEIN_DAMAGE: int = 50
const CAVEIN_ROCK_DURATION: float = 10.0
# Always-on settling tremor before an unwarned cave-in: a brief rumble and
# camera shiver with no location (the Weather Alert research still gives the
# full located warning).
const CAVEIN_TREMOR_SEC: float = 1.2

# ─── Treasure caves (GridCaves) ───
# 2-3 sealed caverns per side, mirrored, from the map seed. Depth bands are
# row ranges for the cave's center row: one shallow, one deep, plus a mid
# cave on 3-cave maps.
const CAVE_COUNT_MIN: int = 3
const CAVE_COUNT_MAX: int = 4
const CAVE_BAND_SHALLOW := Vector2i(4, 8)
const CAVE_BAND_MID := Vector2i(9, 12)
const CAVE_BAND_DEEP := Vector2i(14, 18)
const CAVE_WALL_CLEARANCE: int = 6      # min |x| of a cave's inner edge
const CAVE_SHAFT_CLEARANCE: int = 6     # columns kept plain around the shaft
const CAVE_SHAFT_CLEAR_DEPTH: int = 9   # ...down to this row
const CAVE_GEM_MIN_LAYER: int = 5       # deeper caves hold gems, not caches
const CAVE_CACHE_COIN_MULT: float = 2.0  # x the layer's max ore coin
const CAVE_GEM_COIN_MULT: float = 3.0
const CAVE_TREASURE_HP_MULT: float = 1.5
# Ore depletion: once an ore tile has yielded ORE_DEPLETION_RATIO of its
# gold, per-swing trickle drops to ORE_DEPLETED_YIELD_MULT of normal (the
# destruction payout still pays the remainder, so totals stay exact).
const ORE_DEPLETION_RATIO: float = 0.8
const ORE_DEPLETED_YIELD_MULT: float = 0.1
# Vein respawn: if the total ore count falls below ORE_RESPAWN_THRESHOLD,
# up to ORE_RESPAWN_COUNT fresh veins appear in layers 3+ every interval.
const ORE_RESPAWN_INTERVAL: float = 60.0
const ORE_RESPAWN_THRESHOLD: int = 40
const ORE_RESPAWN_COUNT: int = 8
const ORE_RESPAWN_MIN_LAYER: int = 3

# ─── WEATHER (Revamp Phase 5) ───
# Snowstorms: every SNOWSTORM_MIN/MAX_INTERVAL seconds of match time (random,
# uniform, independent of the lava timer) a warning sounds, then a storm
# sweeps the surface for SNOWSTORM_DURATION seconds. While it rages: all unit
# and lantern vision radii are halved, surface units move at the difficulty
# scaled snowstorm speed multiplier (see GameManager.DIFFICULTY_MODIFIERS),
# and any surface unit outside a friendly lantern's radius takes
# SNOWSTORM_DAMAGE_PER_SEC (buildings are immune). The Arctic Training
# research raises the storm movement multiplier for the owning team.
# Both the scheduling interval and the exposure damage are further scaled by
# difficulty (more frequent and deadlier storms on higher difficulties).
# Intervals overlap with lava/volcano so no single event always comes first.
const SNOWSTORM_MIN_INTERVAL: float = 50.0
const SNOWSTORM_MAX_INTERVAL: float = 105.0
const SNOWSTORM_DURATION: float = 15.0
const SNOWSTORM_WARNING_TIME: float = 5.0
const SNOWSTORM_VISION_MULT: float = 0.25
const SNOWSTORM_DAMAGE_PER_SEC: float = 2.0

# ─── VOLCANO ───
# Volcano eruptions: independent random surface event. A warning sounds, then
# meteors rain down across the whole surface for VOLCANO_DURATION seconds.
# Each meteor deals impact damage in a small radius and leaves burning ground
# that damages units and structures over time. If a snowstorm is active, meteors
# still fall but do not leave fire; any existing volcano fires are extinguished
# when the snowstorm begins. HQ buildings and mine entries are protected.
# Intervals overlap with snowstorm/lava so the three events can arrive in any
# order after the shuffled first-occurrence deck is dealt.
const VOLCANO_MIN_INTERVAL: float = 90.0
const VOLCANO_MAX_INTERVAL: float = 145.0
const VOLCANO_WARNING_TIME: float = 7.0
const VOLCANO_DURATION: float = 18.0
const VOLCANO_METEOR_INTERVAL_BASE: float = 0.9
const VOLCANO_METEOR_IMPACT_DAMAGE_BASE: int = 35
const VOLCANO_METEOR_RADIUS_CELLS: float = 1.5
# Each meteor rolls its blast size: the base radius times a random factor in
# [MIN, MAX], so impacts (and their fire patches, scaled alike) vary.
const VOLCANO_METEOR_RADIUS_MULT_MIN: float = 2.0
const VOLCANO_METEOR_RADIUS_MULT_MAX: float = 3.0
const VOLCANO_BURN_DPS_BASE: float = 6.0
const VOLCANO_BURN_DURATION_BASE: float = 9.0
const VOLCANO_BURN_RADIUS_CELLS: float = 1.0
# Structures (towers, walls, lanterns) take extra volcano damage so an
# eruption visibly batters a defensive line, and a share of each eruption's
# meteors aims at a random built surface structure (either team) instead of
# a random cell. HQs and mine entries stay protected.
const VOLCANO_STRUCTURE_IMPACT_MULT: float = 3.0
const VOLCANO_STRUCTURE_BURN_MULT: float = 2.0
const VOLCANO_STRUCTURE_AIM_CHANCE: float = 0.4

# ─── RESEARCH TREE (Revamp Phase 6+) ───
# Timed research bought through ResearchManager (one active research per team,
# up to RESEARCH_QUEUE_MAX queued behind it, 100% refund on cancel). The tree
# has multiple independent discipline roots; within each discipline, tier-2
# techs can both be researched, but tier-3 capstones are mutually exclusive.
# Cross-path capstones at tier 4 require tier-3 techs from two disciplines.
# Completing a tech with a "locks" field permanently locks that alternative for
# the team (branch_locked signal); a one-time respec (BRANCH_RESPEC_COST) resets
# the team's choices. These coexist with the instant miner/fighter upgrades.
# Each tech: name, optional unit branch, tree_pos (column = tier, row =
# branch) for the research overlay, "locks" (alternative tech id — or Array of
# ids, for 3-way capstone groups — locked on
# completion), optional requires (ALL prerequisite tech ids → level) or
# requires_any (AT LEAST ONE listed tech id at level ≥ 1), and per-level
# cost/time/effects/desc (desc feeds the hover tooltip).
# Effect keys are read through ResearchManager.get_stat_bonus():
#   miner_carry              → flat carry-capacity bonus
#   miner_hp                 → flat max-HP bonus for miners
#   archer_range             → flat attack-range bonus
#   fighter_cdr              → attack-cooldown reduction for all fighters (0.2 = 20% faster)
#   swordsman_speed          → swordsman move-speed multiplier bonus (0.1 = +10%)
#   wizard_damage_mult       → wizard damage multiplier bonus (0.4 = +40%)
#   unit_hp_mult             → max-HP multiplier bonus for all units (0.15 = +15%)
#   building_hp              → flat max-HP added to the team's building (heals the delta)
#   building_hp_mult         → max-HP multiplier bonus for the team's building
#   structure_hp_mult        → max-HP multiplier bonus for towers/walls
#   structure_build_time_mult→ build-time reduction multiplier for structures
#   wall_hp_mult             → wall max-HP multiplier bonus
#   wall_cost_mult           → wall cost reduction multiplier
#   wall_max_count_bonus     → flat bonus to max placed-wall count
#   tower_range_mult         → tower attack-range multiplier bonus
#   tower_max_count_bonus    → flat bonus to max tower count
#   tower_target_acquisition_mult → target-acquisition/cooldown reduction multiplier
#   tower_damage_mult        → tower damage multiplier bonus
#   tower_splash_radius_cells→ splash radius added to tower shots (cells)
#   tower_splash_damage_pct  → splash damage fraction dealt by tower shots
#   dragon_hp_mult           → dragon max-HP multiplier bonus
#   dragon_dmg_mult          → dragon damage multiplier bonus
#   dragon_train_time_mult   → dragon train-time reduction multiplier
#   dragon_cost_mult         → dragon cost reduction multiplier
#   snowstorm_speed          → added to the difficulty-scaled snowstorm movement multiplier
#   weather_warning_bonus    → seconds added to snowstorm/lava warning timers
#   vision_in_storm_mult     → vision multiplier bonus during snowstorms
#   storm_exposure_enemy_mult→ enemy snowstorm exposure damage multiplier bonus
#   storm_duration_bonus     → seconds added to snowstorm duration
#   building_regen_hp_per_sec→ building HP regenerated per second out of combat
#   environmental_damage_reduction → flat reduction to all snowstorm/volcano damage (0.2 = -20%)
#   snowstorm_damage_reduction → additional reduction to snowstorm exposure damage only
#   volcano_damage_reduction  → additional reduction to volcano meteor/burn damage only
# Techs without effect keys are read through ResearchManager.has_branch() by
# the systems that implement their hard-coded effects.
const RESEARCH_QUEUE_MAX: int = 3
const RESEARCH_TECHS: Dictionary = {
	# ═══════════════════════════════════════════════════════════════════════
	# Tier 1 roots
	# ═══════════════════════════════════════════════════════════════════════

	# ── Deep Delve discipline (rows 0-4) ──
	"deep_delve": {
		"name": "Deep Delve",
		"unit": "miner",
		"tree_pos": Vector2i(0, 0),
		"locks": "surface_war",
		"levels": {
			1: { "cost": 400, "time": 20.0, "desc": "Miners reach layers 5-7 immediately; miners +10% underground move speed" },
		},
	},
	# ── Surface War discipline (rows 6-10) ──
	"surface_war": {
		"name": "Surface War",
		"unit": "fighter",
		"tree_pos": Vector2i(0, 6),
		"locks": "deep_delve",
		"levels": {
			1: { "cost": 400, "time": 20.0, "desc": "Fighters +15% speed & damage on the surface; miners capped at layer 4; towers +20% range" },
		},
	},
	# ── Fortification discipline (rows 11-15) ──
	"fortification": {
		"name": "Fortification",
		"unit": "",
		"tree_pos": Vector2i(0, 11),
		"levels": {
			1: { "cost": 500, "time": 25.0, "building_hp_mult": 0.1, "structure_hp_mult": 0.15, "structure_build_time_mult": 0.2, "desc": "Buildings +10% max HP; towers/walls +15% max HP; structures build 20% faster" },
		},
	},
	# ── Dragon Mastery discipline (rows 16-20) ──
	"dragon_mastery": {
		"name": "Dragon Mastery",
		"unit": "dragon",
		"tree_pos": Vector2i(0, 16),
		"levels": {
			1: { "cost": 600, "time": 30.0, "dragon_hp_mult": 0.2, "dragon_dmg_mult": 0.2, "dragon_train_time_mult": 0.2, "desc": "Dragons +20% HP and damage; dragon train time -20%" },
		},
	},
	# ── Weather discipline (rows 21-25) ──
	"arctic_training": {
		"name": "Arctic Training",
		"unit": "",
		"tree_pos": Vector2i(0, 21),
		"levels": {
			1: { "cost": 400, "time": 20.0, "snowstorm_speed": 0.2, "desc": "Units move 20% faster during snowstorms" },
		},
	},
	# ── Survival discipline (rows 26-30) ──
	"survival_instinct": {
		"name": "Survival Instinct",
		"unit": "",
		"tree_pos": Vector2i(0, 26),
		"levels": {
			1: { "cost": 400, "time": 20.0, "environmental_damage_reduction": 0.2, "desc": "All units take 20% less damage from snowstorms and volcano events" },
		},
	},

	# ═══════════════════════════════════════════════════════════════════════
	# Tier 2 branches (both purchasable within the same discipline)
	# ═══════════════════════════════════════════════════════════════════════

	# ── Deep Delve tier 2 (rows 1-2) ──
	"ore_sonar": {
		"name": "Ore Sonar",
		"unit": "",
		"tree_pos": Vector2i(1, 1),
		"requires": { "deep_delve": 1 },
		"levels": {
			1: { "cost": 700, "time": 25.0, "desc": "Unlock Scan: reveal buried ore (incl. Fresh Ore) within 12 cells of the mine (40s cooldown)" },
		},
	},
	"reinforced_pack": {
		"name": "Reinforced Pack",
		"unit": "miner",
		"tree_pos": Vector2i(1, 2),
		"requires": { "deep_delve": 1 },
		"levels": {
			1: { "cost": 800, "time": 25.0, "miner_carry": 20, "miner_hp": 10, "desc": "Miners +20 carry capacity, +10 HP, immune to cave-in push" },
		},
	},
	# ── Surface War tier 2 (rows 7-8) ──
	"longbow": {
		"name": "Longbow",
		"unit": "archer",
		"tree_pos": Vector2i(1, 7),
		"requires": { "surface_war": 1 },
		"levels": {
			1: { "cost": 800, "time": 25.0, "archer_range": 25, "desc": "Archers +25 attack range and can blind-fire into the fog" },
		},
	},
	"rapid_fire": {
		"name": "Rapid Fire",
		"unit": "fighter",
		"tree_pos": Vector2i(1, 8),
		"requires": { "surface_war": 1 },
		"levels": {
			1: { "cost": 900, "time": 25.0, "fighter_cdr": 0.2, "swordsman_speed": 0.1, "desc": "All fighters attack 20% faster; swordsmen +10% move speed" },
		},
	},
	# ── Fortification tier 2 (rows 12-13) ──
	"stone_masonry": {
		"name": "Stone Masonry",
		"unit": "",
		"tree_pos": Vector2i(1, 12),
		"requires": { "fortification": 1 },
		"levels": {
			1: { "cost": 700, "time": 25.0, "wall_hp_mult": 0.3, "wall_cost_mult": 0.2, "wall_max_count_bonus": 1, "desc": "Walls +30% HP, -20% cost, +1 max wall count" },
		},
	},
	"sentry_network": {
		"name": "Sentry Network",
		"unit": "",
		"tree_pos": Vector2i(1, 13),
		"requires": { "fortification": 1 },
		"levels": {
			1: { "cost": 800, "time": 25.0, "tower_range_mult": 0.25, "tower_max_count_bonus": 1, "tower_target_acquisition_mult": 0.25, "desc": "Towers +25% range, +1 max tower count, acquire targets 25% faster" },
		},
	},
	# ── Dragon Mastery tier 2 (rows 17-18) ──
	"broodmother": {
		"name": "Broodmother",
		"unit": "dragon",
		"tree_pos": Vector2i(1, 17),
		"requires": { "dragon_mastery": 1 },
		"levels": {
			1: { "cost": 900, "time": 30.0, "dragon_train_time_mult": 0.3, "dragon_cost_mult": 0.15, "desc": "Dragons train 30% faster and cost 15% less" },
		},
	},
	"sky_raiders": {
		"name": "Sky Raiders",
		"unit": "dragon",
		"tree_pos": Vector2i(1, 18),
		"requires": { "dragon_mastery": 1 },
		"levels": {
			1: { "cost": 1000, "time": 30.0, "dragon_hp_mult": 0.25, "desc": "Dragons +25% HP; breath applies faction debuffs consistently" },
		},
	},
	# ── Weather tier 2 (rows 22-23) ──
	"weather_alert": {
		"name": "Weather Alert",
		"unit": "",
		"tree_pos": Vector2i(1, 22),
		"requires": { "arctic_training": 1 },
		"levels": {
			1: { "cost": 600, "time": 25.0, "weather_warning_bonus": 7.0, "desc": "Snowstorm/lava warnings last 12s; cave-ins give a 3s heads-up" },
		},
	},
	"storm_scout": {
		"name": "Storm Scout",
		"unit": "",
		"tree_pos": Vector2i(1, 23),
		"requires": { "arctic_training": 1 },
		"levels": {
			1: { "cost": 700, "time": 25.0, "vision_in_storm_mult": 0.25, "desc": "+25% vision radius during snowstorms; faction identification range +50%" },
		},
	},

	# ═══════════════════════════════════════════════════════════════════════
	# Tier 3 capstones (mutually exclusive within each discipline; Deep Delve
	# has a three-way choice)
	# ═══════════════════════════════════════════════════════════════════════

	# ── Deep Delve tier 3 (rows 3-5) ──
	"crystal_forge": {
		"name": "Crystal Forge",
		"unit": "wizard",
		"tree_pos": Vector2i(2, 3),
		"requires_any": ["ore_sonar", "reinforced_pack"],
		"locks": ["earth_shield", "necromancy"],
		"levels": {
			1: { "cost": 1500, "time": 35.0, "wizard_damage_mult": 0.4, "desc": "Wizards +40% damage; fireballs leave burning ground (5 DPS for 3s)" },
		},
	},
	"earth_shield": {
		"name": "Earth Shield",
		"unit": "",
		"tree_pos": Vector2i(2, 4),
		"requires_any": ["ore_sonar", "reinforced_pack"],
		"locks": ["crystal_forge", "necromancy"],
		"levels": {
			1: { "cost": 1400, "time": 35.0, "unit_hp_mult": 0.15, "building_hp": 1000, "desc": "All units +15% max HP; building +1000 max HP (heals the difference)" },
		},
	},
	"necromancy": {
		"name": "Necromancy",
		"unit": "wizard",
		"tree_pos": Vector2i(2, 5),
		"requires_any": ["ore_sonar", "reinforced_pack"],
		"locks": ["crystal_forge", "earth_shield"],
		"levels": {
			1: { "cost": 1500, "time": 35.0, "desc": "Wizards raise the dead: channel on a corpse to summon an undead swordsman/archer (up to 5) or an undead dragon (1, needs a dragon corpse). Undead cost no population but die with their necromancer" },
		},
	},
	# ── Surface War tier 3 (rows 9-10) ──
	"siege_master": {
		"name": "Siege Master",
		"unit": "swordsman",
		"tree_pos": Vector2i(2, 9),
		"requires_any": ["longbow", "rapid_fire"],
		"locks": "guerrilla",
		"levels": {
			1: { "cost": 1600, "time": 35.0, "desc": "Swordsmen +30% damage vs buildings; towers cost 50% less" },
		},
	},
	"guerrilla": {
		"name": "Guerrilla",
		"unit": "",
		"tree_pos": Vector2i(2, 10),
		"requires_any": ["longbow", "rapid_fire"],
		"locks": "siege_master",
		"levels": {
			1: { "cost": 1300, "time": 35.0, "desc": "Units +20% speed with no ally within 6 cells; miners can place traps (50 damage)" },
		},
	},
	# ── Fortification tier 3 (rows 14-15) ──
	"citadel": {
		"name": "Citadel",
		"unit": "",
		"tree_pos": Vector2i(2, 14),
		"requires_any": ["stone_masonry", "sentry_network"],
		"locks": "artillery",
		"levels": {
			1: { "cost": 1600, "time": 40.0, "building_hp": 1500, "building_regen_hp_per_sec": 5.0, "desc": "Building +1500 max HP; slowly repairs itself out of combat" },
		},
	},
	"artillery": {
		"name": "Artillery",
		"unit": "",
		"tree_pos": Vector2i(2, 15),
		"requires_any": ["stone_masonry", "sentry_network"],
		"locks": "citadel",
		"levels": {
			1: { "cost": 1500, "time": 40.0, "tower_damage_mult": 0.25, "tower_splash_radius_cells": 1.5, "tower_splash_damage_pct": 0.4, "desc": "Towers deal +25% damage and 40% splash in 1.5 cells" },
		},
	},
	# ── Dragon Mastery tier 3 (rows 19-20) ──
	"inferno": {
		"name": "Inferno",
		"unit": "dragon",
		"tree_pos": Vector2i(2, 19),
		"requires_any": ["broodmother", "sky_raiders"],
		"locks": "tempest_wings",
		"levels": {
			1: { "cost": 1700, "time": 40.0, "desc": "Dragon breath leaves burning ground (8 DPS for 4s)" },
		},
	},
	"tempest_wings": {
		"name": "Tempest Wings",
		"unit": "dragon",
		"tree_pos": Vector2i(2, 20),
		"requires_any": ["broodmother", "sky_raiders"],
		"locks": "inferno",
		"levels": {
			1: { "cost": 1500, "time": 40.0, "desc": "Dragons ignore snowstorm penalties and move 15% faster" },
		},
	},
	# ── Weather tier 3 (rows 24-25) ──
	"stormcaller": {
		"name": "Stormcaller",
		"unit": "",
		"tree_pos": Vector2i(2, 24),
		"requires_any": ["weather_alert", "storm_scout"],
		"locks": "pathfinder",
		"levels": {
			1: { "cost": 1400, "time": 35.0, "storm_exposure_enemy_mult": 0.5, "storm_duration_bonus": 5.0, "desc": "Enemy units take +50% snowstorm exposure damage; storms last +5s" },
		},
	},
	"pathfinder": {
		"name": "Pathfinder",
		"unit": "",
		"tree_pos": Vector2i(2, 25),
		"requires_any": ["weather_alert", "storm_scout"],
		"locks": "stormcaller",
		"levels": {
			1: { "cost": 1200, "time": 35.0, "vision_in_storm_mult": 0.3, "desc": "Friendly units +30% vision during storms; miners auto-recall on storm warning" },
		},
	},
	# ── Survival tier 2 (rows 26-27) ──
	"arctic_gear": {
		"name": "Arctic Gear",
		"unit": "",
		"tree_pos": Vector2i(1, 26),
		"requires": { "survival_instinct": 1 },
		"levels": {
			1: { "cost": 700, "time": 25.0, "snowstorm_damage_reduction": 0.2, "desc": "Units take an additional 20% less snowstorm exposure damage" },
		},
	},
	"volcano_wards": {
		"name": "Volcano Wards",
		"unit": "",
		"tree_pos": Vector2i(1, 27),
		"requires": { "survival_instinct": 1 },
		"levels": {
			1: { "cost": 700, "time": 25.0, "volcano_damage_reduction": 0.2, "desc": "Units take an additional 20% less volcano meteor and burn damage" },
		},
	},
	# ── Survival tier 3 (rows 28-29) ──
	"storm_refuge": {
		"name": "Storm Refuge",
		"unit": "",
		"tree_pos": Vector2i(2, 28),
		"requires_any": ["arctic_gear", "volcano_wards"],
		"locks": "eruption_drills",
		"levels": {
			1: { "cost": 1200, "time": 35.0, "snowstorm_damage_reduction": 0.3, "desc": "Units take 30% less snowstorm exposure damage" },
		},
	},
	"eruption_drills": {
		"name": "Eruption Drills",
		"unit": "",
		"tree_pos": Vector2i(2, 29),
		"requires_any": ["arctic_gear", "volcano_wards"],
		"locks": "storm_refuge",
		"levels": {
			1: { "cost": 1200, "time": 35.0, "volcano_damage_reduction": 0.35, "weather_warning_bonus": 5.0, "desc": "Volcano warnings last 5s longer; units take 35% less volcano damage" },
		},
	},

	# ═══════════════════════════════════════════════════════════════════════
	# Tier 4 cross-path capstones
	# ═══════════════════════════════════════════════════════════════════════
	"deep_fortress": {
		"name": "Deep Fortress",
		"unit": "",
		"tree_pos": Vector2i(3, 9),
		"requires": { "earth_shield": 1, "citadel": 1 },
		"levels": {
			1: { "cost": 2800, "time": 50.0, "building_hp": 1000, "building_regen_hp_per_sec": 5.0, "desc": "Buildings +1000 HP; walls/towers self-repair 5 HP/s; underground lanterns +3 vision" },
		},
	},
	"total_war": {
		"name": "Total War",
		"unit": "",
		"tree_pos": Vector2i(3, 12),
		"requires": { "siege_master": 1, "artillery": 1 },
		"levels": {
			1: { "cost": 3000, "time": 50.0, "fighter_dmg_mult": 0.1, "tower_max_count_bonus": 1, "wall_max_count_bonus": 1, "desc": "All fighters +10% damage; towers +1 max count, walls +1 max count" },
		},
	},
	"storm_dragon": {
		"name": "Storm Dragon",
		"unit": "dragon",
		"tree_pos": Vector2i(3, 22),
		"requires_any": ["tempest_wings", "stormcaller"],
		"levels": {
			1: { "cost": 3200, "time": 55.0, "desc": "Dragons ignore all weather penalties; breath extinguishes enemy lanterns" },
		},
	},
}

# Ore Sonar scan ability: reveals buried ore around the team's mine so miners
# path straight to it. Radius is in grid cells, cooldown in seconds. The
# effective sonar level equals the ore_sonar research level.
const SONAR_RADIUS: Dictionary = { 1: 12 }
const SONAR_COOLDOWN: Dictionary = { 1: 40.0 }

# ─── RESEARCH BRANCH EFFECTS (Revamp Phase 6+) ───
# Hard-coded branch effects read through ResearchManager.has_branch() or
# ResearchManager.get_stat_bonus(). One-time respec cost resets branches/locks.
const BRANCH_RESPEC_COST: int = 500
# deep_delve: underground miner speed multiplier.
const DEEP_DELVE_UG_SPEED_MULT: float = 1.1
# surface_war: surface fighter speed/damage multipliers and tower range.
const SURFACE_WAR_SPEED_MULT: float = 1.15
const SURFACE_WAR_DMG_MULT: float = 1.15
const SURFACE_WAR_TOWER_RANGE_MULT: float = 1.2
# crystal_forge: burning ground left by fireballs.
const BURNING_GROUND_DPS: float = 5.0
const BURNING_GROUND_DURATION: float = 3.0
# necromancy: corpses, the wizard raise channel, and the undead it summons.
# Any surface swordsman/archer/dragon death leaves a raisable corpse for
# NECRO_CORPSE_DURATION seconds (undead deaths and underground deaths leave
# none). A wizard with the raise toggle set channels NECRO_RAISE_CHANNEL_TIME
# seconds within NECRO_RAISE_RANGE of a matching corpse (searched out to
# NECRO_SEEK_RADIUS) to summon an undead copy at NECRO_UNDEAD_* of the
# original's stats: no faction abilities, no fighter upgrades, no kiting, and
# population 0 — but bound to the raising wizard (they die when it dies).
const NECRO_CORPSE_DURATION: float = 20.0
const NECRO_RAISE_CHANNEL_TIME: float = 3.0
const NECRO_RAISE_RANGE: float = 48.0
const NECRO_SEEK_RADIUS: float = 600.0
const NECRO_UNDEAD_HP_MULT: float = 0.5
const NECRO_UNDEAD_DAMAGE_MULT: float = 0.5
const NECRO_MAX_GROUND_UNDEAD: int = 5
const NECRO_MAX_DRAGON_UNDEAD: int = 1
# Ignite: a unit that takes a burning-ground tick stays lit for
# BURN_LINGER_DURATION after leaving the patch, taking BURN_TICK_INTERVAL
# ticks at BURN_LINGER_DPS_RATIO of the patch's dps — standing in the fire
# damages faster (full dps), walking through still stings.
const BURN_TICK_INTERVAL: float = 0.5
const BURN_LINGER_DURATION: float = 3.0
const BURN_LINGER_DPS_RATIO: float = 0.5
# guerrilla: miner-placed traps.
const TRAP_COST: int = 50
const TRAP_DAMAGE: float = 50.0
const TRAP_MAX_COUNT: int = 7
# guerrilla: speed multiplier while no ally is within this radius (cells).
const GUERRILLA_SPEED_MULT: float = 1.2
const GUERRILLA_ALLY_RADIUS_CELLS: int = 6
# siege_master: swordsman damage vs buildings and tower cost discount.
const SIEGE_MASTER_BUILDING_DMG_MULT: float = 1.3
const SIEGE_MASTER_TOWER_COST_MULT: float = 0.5

# fortification root: building and structure HP multipliers / build-time reduction.
const FORTIFICATION_BUILDING_HP_MULT: float = 0.1
const FORTIFICATION_STRUCTURE_HP_MULT: float = 0.15
const FORTIFICATION_BUILD_TIME_MULT: float = 0.2
# stone_masonry: wall upgrades.
const STONE_MASONRY_WALL_HP_MULT: float = 0.3
const STONE_MASONRY_WALL_COST_MULT: float = 0.2
const STONE_MASONRY_WALL_MAX_BONUS: int = 1
# sentry_network: tower upgrades.
const SENTRY_NETWORK_TOWER_RANGE_MULT: float = 0.25
const SENTRY_NETWORK_TOWER_MAX_BONUS: int = 1
const SENTRY_NETWORK_TARGET_ACQUISITION_MULT: float = 0.25
# citadel: building regen and HP.
const CITADEL_BUILDING_HP_BONUS: int = 1500
const CITADEL_REGEN_HP_PER_SEC: float = 5.0
# artillery: tower splash damage.
const ARTILLERY_TOWER_DAMAGE_MULT: float = 0.25
const ARTILLERY_SPLASH_RADIUS_CELLS: float = 1.5
const ARTILLERY_SPLASH_DAMAGE_PCT: float = 0.4

# dragon_mastery root: dragon stat/train-time bonuses.
const DRAGON_MASTERY_HP_MULT: float = 0.2
const DRAGON_MASTERY_DMG_MULT: float = 0.2
const DRAGON_MASTERY_TRAIN_TIME_MULT: float = 0.2
# broodmother: dragon production bonuses.
const BROODMOTHER_TRAIN_TIME_MULT: float = 0.3
const BROODMOTHER_COST_MULT: float = 0.15
# sky_raiders: dragon HP bonus.
const SKY_RAIDER_HP_MULT: float = 0.25
# inferno: dragon breath burning ground.
const INFERNO_BURNING_GROUND_DPS: float = 8.0
const INFERNO_BURNING_GROUND_DURATION: float = 4.0
# tempest_wings: dragon weather immunity and speed.
const TEMPEST_WINGS_SPEED_MULT: float = 0.15

# weather_alert: warning extension (added to base 5s) and cave-in heads-up.
const WEATHER_ALERT_WARNING_BONUS: float = 7.0
const WEATHER_ALERT_CAVEIN_WARNING: float = 3.0
# storm_scout: vision and identification range during storms.
const STORM_SCOUT_VISION_MULT: float = 0.25
const STORM_SCOUT_IDENTIFY_RANGE_MULT: float = 0.5
# stormcaller: enemy exposure damage and storm duration.
const STORMCALLER_EXPOSURE_MULT: float = 0.5
const STORMCALLER_DURATION_BONUS: float = 5.0
# pathfinder: friendly vision during storms.
const PATHFINDER_VISION_MULT: float = 0.3

# survival_instinct: base reduction to all environmental damage.
const SURVIVAL_INSTINCT_DAMAGE_REDUCTION: float = 0.2
# arctic_gear: additional snowstorm exposure damage reduction.
const ARCTIC_GEAR_SNOWSTORM_REDUCTION: float = 0.2
# volcano_wards: additional volcano meteor/burn damage reduction.
const VOLCANO_WARDS_VOLCANO_REDUCTION: float = 0.2
# storm_refuge: snowstorm exposure damage reduction.
const STORM_REFUGE_SNOWSTORM_REDUCTION: float = 0.3
# eruption_drills: volcano damage reduction and warning extension.
const ERUPTION_DRILLS_VOLCANO_REDUCTION: float = 0.35
const ERUPTION_DRILLS_WARNING_BONUS: float = 5.0

# Cross-path capstones.
const DEEP_FORTRESS_BUILDING_HP_BONUS: int = 1000
const DEEP_FORTRESS_REGEN_HP_PER_SEC: float = 5.0
const DEEP_FORTRESS_LANTERN_VISION_BONUS: int = 3
const TOTAL_WAR_FIGHTER_DMG_MULT: float = 0.1
const TOTAL_WAR_TOWER_MAX_BONUS: int = 1
const TOTAL_WAR_WALL_MAX_BONUS: int = 1
const STORM_DRAGON_LANTERN_EXTINGUISH_RADIUS_CELLS: int = 2

# ─── OUT-OF-COMBAT REGEN ───
# Units that avoid damage for this long slowly recover HP. Slow on purpose:
# it rewards retreating wounded units without erasing combat outcomes.
const UNIT_REGEN_DELAY: float = 5.0
const UNIT_REGEN_PER_SEC: float = 2.0

# ─── WALL ───
const WALL_HP: float = 5000.0
const WALL_DAMAGE_PER_MINER: float = 5.0

# ─── MAP PROFILE (per-seed map knobs) ───
# Every match rolls a map profile from the map seed (see GridMapGeneration):
# a central-wall HP multiplier and an ore richness curve. Weighted pick from
# MAP_WALL_HP_MULTS; ore probability per cell is curve.base + layer *
# curve.slope, plus curve.center_bonus for |x| <= MAP_RICH_CENTER_HALF_WIDTH
# (the midfield contest zone in front of the central wall).
const MAP_WALL_HP_MULTS: Array[float] = [0.6, 1.0, 1.0, 1.5]  # fractured / standard×2 / fortress
const MAP_ORE_CURVES: Dictionary = {
	"standard": {"base": 0.10, "slope": 0.05, "center_bonus": 0.0},
	"shallow_rich": {"base": 0.17, "slope": 0.03, "center_bonus": 0.0},
	"deep_rich": {"base": 0.06, "slope": 0.08, "center_bonus": 0.0},
	"rich_center": {"base": 0.10, "slope": 0.05, "center_bonus": 0.10},
}
const MAP_RICH_CENTER_HALF_WIDTH: int = 8

# ─── UNDERGROUND ───
const LAYERS: int = 7
const LAYER_HEIGHT: int = 100
const TILE_SIZE: int = 32

# Layer coin ranges [min, max]. Every swing on an ore tile extracts a share of
# its gold (destruction pays the remainder), so these are per-tile totals.
# Sized so each side's layers comfortably fund the miner upgrades (500 / 1500)
# before the next tier unlocks.
const LAYER_COIN_RANGES: Dictionary = {
	1: Vector2i(25, 40),
	2: Vector2i(30, 50),
	3: Vector2i(45, 70),
	4: Vector2i(55, 90),
	5: Vector2i(75, 120),
	6: Vector2i(95, 160),
	7: Vector2i(120, 200)
}

# Layer tile HP
const LAYER_TILE_HP: Dictionary = {
	1: 50, 2: 50,
	3: 75, 4: 75,
	5: 100, 6: 100, 7: 100
}

# ─── AI: WHICH RIVAL TO FIGHT (three sides, AIRival) ───
const RIVAL_COMMIT_SEC: float = 60.0       # a choice stands at least this long
const RIVAL_SWITCH_MARGIN: float = 0.15    # the other one must score this much higher
const RIVAL_WEIGHT_STRENGTH: float = 1.0   # share of the fighters seen
const RIVAL_WEIGHT_WEAK_KEEP: float = 0.8  # share of the keep's hit points gone
const RIVAL_WEIGHT_REVENGE: float = 0.5    # share of the damage we took lately
const RIVAL_WEIGHT_FAR: float = 0.4        # per extra length of march, next to the nearest rival's
const RIVAL_WEIGHT_DOGPILE: float = 0.6    # share of the other rival's army at its gates
const RIVAL_LEADER_LEAD: float = 1.3       # this many times an even share: no mercy, dogpile or not
const RIVAL_STRENGTH_FADE: float = 0.99    # per second without a look at the army
const RIVAL_SIEGE_MIN_UNITS: int = 3
const RIVAL_GRUDGE_SEC: float = 60.0       # damage counts for revenge about this long

# Crater gold: part of the crew goes for it once the mine is manned, and comes
# home when enemy fighters were seen near it.
const ENEMY_CRATER_CREW_SHARE: float = 0.34
const ENEMY_CRATER_MIN_CREW: int = 4
const ENEMY_CRATER_DANGER_CELLS: float = 14.0

# ─── MAP / GRID ───
const GRID_X_MIN: int = -70
const GRID_X_MAX: int = 70
const GRID_Y_MIN: int = 0
const GRID_Y_MAX: int = 21

# ─── ROUND MAP (three or four sides, RoundMap) ───
# A round valley with the keeps in a triangle or a square around a crater.
# Distances are in cells; walks are measured along the path a unit really takes.
## By number of sides. The board spans -x_max..x_max and `rows` of surface, `rim`
## is the valley's radius, `keep_walk` the way to a neighbour's keep. The longest
## walk may exceed the shortest by `max_spread`: every gate faces the same way, so
## in a square a march north is up to three cells shorter than the one back.
const ROUND_BOARDS: Dictionary = {
	3: { "x_max": 66, "rows": 104, "middle": Vector2i(0, -53), "rim": 46.0, "keep_walk": 66.0, "max_spread": 0.04 },
	4: { "x_max": 73, "rows": 116, "middle": Vector2i(0, -59), "rim": 52.0, "keep_walk": 62.0, "max_spread": 0.055 },
}
const ROUND_BOTTOM: int = 24           # mines down to row 21, then rock, then the ring tunnel
const ROUND_RIM_WOBBLE: float = 2.4    # how far the mountains push in or out
const ROUND_MINE_WALK := Vector2(8.0, 13.0)  # keep to own mine, rolled per map
const ROUND_GROVE_WALK: float = 8.0    # keep to the first tree of the home grove
const ROUND_HOME_TREES: int = 14
const ROUND_BORDER_TREES: int = 40     # one forest between two neighbours
const ROUND_CRATER_TREES: int = 3      # per side
## Gold rocks in the crater, per side. They run out. The gold lies loose, so a
## bag holds several times what it does in the mine: that is what makes the
## long walk pay.
const ROUND_CRATER_GOLD: int = 3
const ROUND_CRATER_GOLD_COIN: int = 180
const ROUND_CRATER_GOLD_HP: int = 240
const ROUND_CRATER_GOLD_BAGS: int = 3
## Matches with three sides or more: gold delivered at the keep, times this. They last
## long enough for Brute's thin economy to lose them.
const ROUND_FACTION_INCOME: Dictionary = { "brute": 1.2 }
const ROUND_CRATER_RADIUS: float = 7.0
const ROUND_WALL_THICKNESS: int = 3
const ROUND_TUNNEL_WIDTH: int = 2

# Walkable surface battlefield: SURFACE_ROWS rows of open ground stacked above
# row 0 (y in [GRID_Y_MIN - SURFACE_ROWS + 1, GRID_Y_MIN]). Underground stays
# at y >= 1.
const SURFACE_ROWS: int = 32

# Rows per underground layer in GridWorld (3 rows => 7 layers).
const ROWS_PER_LAYER: int = 3

# ─── ENEMY AI ───
const ENEMY_DECISION_INTERVAL: float = 2.0
const ENEMY_AGGRESSION_INTERVAL: float = 10.0
# The effective wave tick is this base interval scaled by the difficulty's
# "wave" attack-tempo multiplier (see GameManager.DIFFICULTY_MODIFIERS).
const ENEMY_ATTACK_WAVE_INTERVAL: float = 18.0

# ─── Endless mode (EndlessDirector) ───
# Grace period (sim seconds) with no enemy aggression, weather or terrain
# events; afterwards waves spawn at the enemy base and march on the player's.
const ENDLESS_GRACE_SEC: float = 300.0
const ENDLESS_FIRST_WAVE_DELAY: float = 4.0
# Gap between waves: shrinks by STEP per wave down to MIN.
const ENDLESS_WAVE_INTERVAL: float = 45.0
const ENDLESS_WAVE_INTERVAL_STEP: float = 1.5
const ENDLESS_WAVE_INTERVAL_MIN: float = 18.0
# Wave size: BASE + wave * GROWTH units, capped; live raiders are capped too
# so a stalled defense can't flood the sim.
const ENDLESS_WAVE_BASE: int = 3
const ENDLESS_WAVE_GROWTH: float = 1.2
const ENDLESS_WAVE_MAX: int = 22
const ENDLESS_MAX_LIVE: int = 60
# Per-wave stat scaling for HP and damage (wave 10 = +60%).
const ENDLESS_STAT_SCALE_PER_WAVE: float = 0.06
# Smart-behavior tuning (gated by the difficulty "smarts" tier — see
# GameManager.DIFFICULTY_MODIFIERS).
const ENEMY_HARASS_INTERVAL: float = 20.0  # seconds between miner-raid formations (tier 2+)
const ENEMY_WOUNDED_HP_RATIO: float = 0.3  # fighters below this HP fraction retreat to heal
const ENEMY_COUNTERATTACK_DROP: int = 3  # player fighter losses per sample that open a counter-attack window
# Predictive retreat: also retreat when predicted time-to-death beats the trip
# home by less than this slack (seconds).
const ENEMY_RETREAT_PREDICT_BUFFER: float = 3.0
# Bait-and-switch (tier 2+): seconds between bait attempts.
const ENEMY_BAIT_INTERVAL: float = 45.0
# Economic lookahead (tier 2+): a timing attack fires when the enemy's income
# rate beats ours by this ratio and we have at least this many free fighters.
const ENEMY_ECON_PRESSURE_RATIO: float = 1.2
const ENEMY_TIMING_ATTACK_ARMY: int = 4
## AI base defense split (AIBaseDefense): enemy fighters inside the radius
## draw ceil(count * RATIO) defenders (at least MIN), recalled only from
## fighters within RECALL_RADIUS of the HQ on the own half; defenders drop a
## chase once the target is past LEASH from the HQ.
const ENEMY_DEFENSE_RADIUS: float = 650.0
const ENEMY_DEFENSE_RECALL_RADIUS: float = 1100.0
const ENEMY_DEFENSE_LEASH: float = 900.0
const ENEMY_DEFENSE_RATIO: float = 1.5
const ENEMY_DEFENSE_MIN: int = 2

# ─── AI wave tactics (spread lanes, cohesion, structure sweeps) ───
# Smarts tier from which waves fan out over lanes on the way to the front.
const ENEMY_WAVE_LANES_MIN_TIER: int = 2
const ENEMY_WAVE_LANES_MIN_MARCHERS: int = 4
# Muster line: columns short of the midfield line, on the AI's own side.
const ENEMY_WAVE_STAGING_COLS: int = 4
# Cohesion: a marcher this far (px, along the march axis) ahead of the
# wave's rear body slows to ENEMY_WAVE_LEADER_PACE until the rest catch up.
const ENEMY_WAVE_REGROUP_GAP: float = 220.0
const ENEMY_WAVE_LEADER_PACE: float = 0.25
# Structure sweep: wave members on the enemy half break off onto an enemy
# tower within this radius (px), or a wall within ENEMY_WAVE_WALL_RADIUS.
const ENEMY_WAVE_TOWER_RADIUS: float = 360.0
const ENEMY_WAVE_WALL_RADIUS: float = 160.0
# Peel share of a launching wave sent at remembered structures.
const ENEMY_WAVE_PEEL_FRACTION: float = 0.6

# ─── AI pickets (spread-out sentries for vision) ───
# Pickets per smarts tier (index = tier 0..5).
const ENEMY_PICKET_COUNT: Array[int] = [0, 1, 2, 3, 3, 4]
# Fighters kept at home before any picket is posted.
# Wild looks this far around a post for trees to hide its sentry in.
const ENEMY_AMBUSH_SEARCH_CELLS: int = 9
const ENEMY_PICKET_HOME_GUARD: int = 2
# Post line as a fraction of the base->midfield distance.
const ENEMY_PICKET_DEPTH: float = 0.55
# Combat predictor: seconds of abstract focus-fire exchange simulated per call.
const ENEMY_COMBAT_SIM_DURATION: float = 2.0
# Wave veto (tier 2+): organic launches below this simulated outcome ratio hold
# and keep massing instead of marching into a decisive loss.
const ENEMY_WAVE_VETO_SIM_RATIO: float = 0.5
# Anti-stall: the combat-predictor veto (smarts tier 2+) is ignored once no
# wave has marched for this many seconds — scaled by the difficulty "wave"
# attack-tempo multiplier, so harder difficulties get desperate sooner. A wave
# sent into a losing fight still deals damage; sitting at home forever does not.
# Desperation also drops the launch threshold to ENEMY_DESPERATE_WAVE_SIZE so an
# out-produced AI still raids with whatever it has instead of never attacking.
const ENEMY_WAVE_DESPERATION_DELAY: float = 90.0
const ENEMY_DESPERATE_WAVE_SIZE: int = 3
# Wave hunting (tier 2+): at launch, each fighter engages a visible enemy
# field unit within this range instead of beelining the enemy base — waves
# fight the army they meet on the way instead of marching past it.
const ENEMY_WAVE_HUNT_RANGE: float = 1000.0
# Wave retreat (tier 2+): an active wave (launched within the active window,
# older than the minimum age) that the combat predictor says is being wiped
# pulls back home to heal and remass instead of fighting to zero. Desperate
# waves and all-ins against a nearly-dead enemy base never retreat.
const ENEMY_WAVE_RETREAT_SIM_RATIO: float = 0.35
const ENEMY_WAVE_RETREAT_MIN_AGE: float = 4.0
# Mountain-valley retune (bases 92-120 cells apart, depending on the rolled
# layout): a march takes ~45-65s, so the active window covers arrival plus
# the first exchange.
const ENEMY_WAVE_ACTIVE_WINDOW: float = 80.0
# Miner raids (tier 2+): a small squad camps the enemy mine entry to ambush
# deposit trips (fighters cannot enter the enemy mine, so the raid lives on
# the surface). The squad retreats home when outnumbered at the camp or when
# the raid outstays its welcome, and joins the next wave naturally.
const ENEMY_RAID_SIZE: int = 3
# Counted from launch: the ~100-cell walk to the enemy mine entry alone takes
# ~40s on the valley board, so the camp needs time left once it arrives.
const ENEMY_RAID_MAX_DURATION: float = 65.0
const ENEMY_RAID_RETREAT_RADIUS: float = 550.0
const ENEMY_RAID_RETREAT_ODDS: int = 2  # retreat when local defenders exceed raiders by this many
# AI-team miners re-scan for diggable cells this often while waiting at an
# exhausted mine (player miners keep the shared 5s retry in unit.gd).
const ENEMY_MINER_RESCAN_INTERVAL: float = 2.0
# Scouting (Revamp Phase 8): the first swordsman scout marches on the enemy
# base at the 1:00 mark to identify the hidden faction; a replacement goes
# out this long after the previous scout dies.
# 48s: on the wide board the scout still reaches the enemy base (and the
# faction reveal lands) around the old ~1:20 mark.
const ENEMY_SCOUT_TIME: float = 48.0
const ENEMY_SCOUT_RETRY_DELAY: float = 30.0
# AI lantern placement (Phase 8): decision cadence, plus timber left over
# after second-and-later lanterns and upgrades. The first lantern and the
# first tower are bought at cost, before any second lantern.
const ENEMY_LANTERN_INTERVAL: float = 5.0
const ENEMY_LANTERN_BUFFER: int = 50
const ENEMY_LANTERN_UPGRADE_BUFFER: int = 100
# AI tower placement: first tower at cost, later ones leave this much timber
# for repairs. Turtle openers build towers first; the others want a lantern
# before that. Towers also unlock AI pigeon scouts (autonomous patrol).
const ENEMY_TOWER_BUFFER: int = 100
# The same three on a board without forests, where structures and units are
# paid from one gold wallet: more has to stay behind for the army.
const ENEMY_GOLD_LANTERN_BUFFER: int = 150
const ENEMY_GOLD_LANTERN_UPGRADE_BUFFER: int = 400
const ENEMY_GOLD_TOWER_BUFFER: int = 400
# Share of the next miner upgrade that is also kept back there before a second
# lantern or tower.
const ENEMY_GOLD_BANK_SHARE: float = 0.6
# Timber economy (AILumber): the first camp goes up once this many miners are
# at work; another when the wood in reach drops below LOW_WOOD.
const ENEMY_CAMP_MIN_MINERS: int = 4
const ENEMY_CAMP_LOW_WOOD: int = 300
# Camp site score: wood in range (capped) minus walking and raid risk.
const ENEMY_CAMP_WOOD_CAP: int = 1500
const ENEMY_CAMP_DISTANCE_COST: float = 25.0
const ENEMY_CAMP_EXPOSURE_COST: float = 12.0
# Above this stock everyone digs gold (the crew share is per opener, see
# GameManager.AI_OPENERS).
const ENEMY_TIMBER_PLENTY: int = 900
# Miner upgrades are only bought once this many miners are alive: upgrading a
# skeleton crew is a trap (the old AI blew its 500g starting wallet on the L2
# upgrade at 0:00 with 2 miners and stayed broke for minutes). Matches the
# miner-cull floor — a "full crew" is 5.
const ENEMY_MINER_UPGRADE_MIN_CREW: int = 5
# Re-scouting (tier 2+): after the enemy faction is identified, a swordsman
# periodically re-visits the enemy base to refresh tower/army intel — skipped
# while an own pigeon is out (pigeons auto-patrol) or while defending.
const ENEMY_RESCOUT_INTERVAL: float = 75.0

# Elite tactics (AIEliteTactics): the behaviors that separate HARD (tier 3),
# NIGHTMARE (tier 4) and GODLY (tier 5) beyond their rate multipliers.
#   Tier 3: bigger, more frequent miner raids; weather strikes wait for the
#           snowstorm to END (its own army is spared the frost march).
const ELITE_TIER_TACTICAL: int = 3
const ELITE_RAID_SIZE_BONUS: int = 1
const ELITE_HARASS_INTERVAL_MULT: float = 0.7
#   Tier 4: threat-priority focus fire (casters/archers/engineers/dragons
#           first) and pincer waves that split over the band's top and bottom
#           lanes before converging on the base.
const ELITE_TIER_COORDINATED: int = 4
const ELITE_FOCUS_PRIORITY: Dictionary = { "wizard": 3.0, "engineer": 2.5, "archer": 2.0, "dragon": 2.0, "swordsman": 1.0,
	"oracle": 3.0, "steambot": 3.0, "yeti": 1.5, "treant": 1.5 }
const ELITE_PINCER_MIN_MARCHERS: int = 6
const ELITE_PINCER_LANE_ROWS: int = 7  # flank waypoint offset from the base's row
const ELITE_PINCER_STANDOFF_COLS: int = 9  # flank waypoints sit this far in front of the base
#   Tier 5: reinforcements stream into a live wave instead of idling at home,
#           and the scout re-visits twice as often.
const ELITE_TIER_RELENTLESS: int = 5
const ELITE_REINFORCE_HOME_GUARD: int = 2  # idle fighters kept home
const ELITE_REINFORCE_MIN_FRONT: int = 3  # wave fighters still fighting forward
const ELITE_RESCOUT_INTERVAL_MULT: float = 0.5
# Engineer maintenance (support unit): the AI hires an engineer from surplus
# (never a save goal, so fighter production and the skeleton standing army are
# untouched) when one of its structures sits below
# ENEMY_ENGINEER_DAMAGE_FRACTION of max HP past the repair lockout. Gated on
# the difficulty "smarts" tier: tier 0 (Easy) never bothers; tier 3 (Hard+)
# keeps a second engineer once it fields ENEMY_ENGINEER_SECOND_MIN_STRUCTURES
# placeables. The cushion keeps the 75g hire from eating the fighter budget.
const ENEMY_ENGINEER_DAMAGE_FRACTION: float = 0.8
const ENEMY_ENGINEER_MAX_COUNT: int = 1
const ENEMY_ENGINEER_SECOND_MIN_STRUCTURES: int = 3
const ENEMY_ENGINEER_SURPLUS: int = 250
# Adaptive difficulty smoothing (opt-in main-menu checkbox): the AI evaluates
# how the match is going this often and nudges GameManager's difficulty offset
# toward keeping the match close. No evals before the grace time so the opener
# plays out on the chosen tier.
const SMOOTHING_EVAL_INTERVAL: float = 30.0
const SMOOTHING_GRACE_TIME: float = 90.0
# One verdict moves the offset by this many tier steps; the full ±1 range spans
# several evals so difficulty ramps instead of lurching.
const SMOOTHING_STEP: float = 0.25
# A verdict direction must win this many consecutive evals before the offset
# moves that way (hysteresis against single-sample noise).
const SMOOTHING_HYSTERESIS: int = 2
# Verdict signals: army (own live fighters vs the believed enemy army),
# economy (own vs enemy coin-mined rates), base (own building HP fraction).
# The verdict needs at least this many of the 3 signals pointing the same way.
const SMOOTHING_SIGNAL_MIN: int = 2
# Army signal: the AI is "ahead" when its live fighters outnumber the believed
# enemy fighters by this ratio, "behind" when they fall short of it.
const SMOOTHING_ARMY_AHEAD_RATIO: float = 1.5
const SMOOTHING_ARMY_BEHIND_RATIO: float = 0.67
# Economy signal: "ahead" above / "behind" below this income-rate ratio
# (enemy rate over own rate, same shape as ENEMY_ECON_PRESSURE_RATIO).
const SMOOTHING_INCOME_AHEAD_RATIO: float = 0.8
const SMOOTHING_INCOME_BEHIND_RATIO: float = 1.25
# Base signal: own building below this HP fraction reads as "behind". There is
# no symmetric "ahead" — army + economy signals cover winning.
const SMOOTHING_BASE_HP_FRACTION: float = 0.5

# ─── CRAWLER (underground raider) ───
# Crawlers are underground-only melee attackers: they descend via the own mine
# entry at spawn, can never climb back out, and cannot dig (wall breaching
# stays miner-only). Their auto-acquire is the deliberate exception to the
# midfield rule — underground they engage enemy units on EITHER side of the
# central wall, so once the wall is breached they hunt enemy miners in their
# own tunnels. Idle crawlers return to a post near the own mine entry
# (guard-the-mine default); explicit orders and the Attack stance drive raids.
# AI usage (gated by the difficulty "smarts" tier, like the engineer): tier 0
# (Easy) never trains crawlers; tier 1 keeps a single mine guard; tier 2+
# keeps two and sends raiding crawlers through the breached central wall,
# pulling them home when visibly outnumbered underground. Training is an
# organic surplus spend (never a save goal, never while one is active) and
# waits for a real mining crew — a guard for an economy that doesn't exist
# yet is a waste. Brute fields one extra crawler (melee-flavored faction).
const ENEMY_CRAWLER_MIN_MINERS: int = 3
const ENEMY_CRAWLER_SURPLUS: int = 200
const ENEMY_CRAWLER_RAID_INTERVAL: float = 25.0
const ENEMY_CRAWLER_RAID_MIN_COUNT: int = 2

# ─── UNIT MICRO ───
# Ranged fighters kite (step back while firing) when an enemy melee threat
# closes inside this fraction of their attack range.
const UNIT_KITE_RANGE_FRACTION: float = 0.6
# Defend leash: a fighter holding its post (stop/garrison orders) may only
# chase auto-acquired targets this far from the standing point before
# dropping the target and walking home. Explicit player orders are never
# leashed.
const UNIT_DEFEND_LEASH_RANGE: float = 400.0
# While the team's own building is under attack the leash pulls in tight:
# defenders must finish the fight at the base instead of being lured away
# one chase at a time.
const UNIT_DEFEND_LEASH_UNDER_ATTACK: float = 150.0
# How long after the last hit the building counts as "under attack".
const BUILDING_UNDER_ATTACK_SEC: float = 4.0

# ─── AI DIFFICULTY ───
# The DIFFICULTY_MODIFIERS table lives in game_manager.gd (keyed by
# GameManager.Difficulty; Constants loads before GameManager so it cannot
# reference the enum here).

# ─── INPUT ACTIONS ───
const INPUT_SELECT: StringName = &"lmb"
const INPUT_COMMAND: StringName = &"rmb"
const INPUT_SELECT_ALL: StringName = &"select_all"
const INPUT_SELECT_MINERS: StringName = &"select_miners"
const INPUT_SELECT_IDLE_MINERS: StringName = &"select_idle_miners"
const INPUT_SELECT_FIGHTERS: StringName = &"select_fighters"
const INPUT_SELECT_DRAGONS: StringName = &"select_dragons"
const INPUT_TRAIN_MINER: StringName = &"train_miner"
const INPUT_TRAIN_SWORDSMAN: StringName = &"train_swordsman"
const INPUT_TRAIN_ARCHER: StringName = &"train_archer"
const INPUT_TRAIN_WIZARD: StringName = &"train_wizard"
const INPUT_TRAIN_DRAGON: StringName = &"train_dragon"
const INPUT_TRAIN_PIGEON: StringName = &"train_pigeon"
const INPUT_TRAIN_ENGINEER: StringName = &"train_engineer"
const INPUT_TRAIN_CRAWLER: StringName = &"train_crawler"
const INPUT_TRAIN_SIGNATURE: StringName = &"train_signature"
const INPUT_TOGGLE_VIEW: StringName = &"toggle_view"
const INPUT_TOGGLE_RESEARCH: StringName = &"toggle_research"
const INPUT_KILL_UNITS: StringName = &"kill_units"
const INPUT_PAUSE: StringName = &"pause"
const INPUT_ATTACK_MOVE: StringName = &"attack_move"
const INPUT_CYCLE_FORMATION: StringName = &"cycle_formation"
const INPUT_POSSESS_UNIT: StringName = &"possess_unit"

const INPUT_CAMERA_UP: StringName = &"camera_up"
const INPUT_CAMERA_DOWN: StringName = &"camera_down"
const INPUT_CAMERA_LEFT: StringName = &"camera_left"
const INPUT_CAMERA_RIGHT: StringName = &"camera_right"
const INPUT_CAMERA_ZOOM_IN: StringName = &"camera_zoom_in"
const INPUT_CAMERA_ZOOM_OUT: StringName = &"camera_zoom_out"

## Hotkey-remapping entries for the settings panel: action → human label.
## Control groups (Ctrl/Alt+1-9), F3 (debug overlay), camera keys, and the
## mouse buttons (lmb/rmb) are intentionally not remappable.
const REMAPPABLE_ACTIONS: Array[Dictionary] = [
	{"action": "train_miner", "label": "Train Miner"},
	{"action": "train_swordsman", "label": "Train Swordsman"},
	{"action": "train_archer", "label": "Train Archer"},
	{"action": "train_wizard", "label": "Train Wizard"},
	{"action": "train_dragon", "label": "Train Dragon"},
	{"action": "train_pigeon", "label": "Train Pigeon"},
	{"action": "train_engineer", "label": "Train Engineer"},
	{"action": "train_crawler", "label": "Train Crawler"},
	{"action": "train_signature", "label": "Train Faction Unit"},
	{"action": "select_all", "label": "Select All"},
	{"action": "select_miners", "label": "Select Miners"},
	{"action": "select_idle_miners", "label": "Select Idle Miners"},
	{"action": "select_fighters", "label": "Select Fighters"},
	{"action": "select_dragons", "label": "Select Dragons"},
	{"action": "toggle_view", "label": "Toggle View"},
	{"action": "toggle_research", "label": "Toggle Research"},
	{"action": "kill_units", "label": "Disband Selection"},
	{"action": "pause", "label": "Pause"},
	{"action": "attack_move", "label": "Attack Move"},
	{"action": "cycle_formation", "label": "Cycle Formation"},
	{"action": "possess_unit", "label": "Take Control of Unit"},
]

# ─── First-person mode (roadmap/first-person) ───
# War clock: the shared escalation that keeps two AI commanders from parking
# the bus. FP_WAR_PHASES[level].at is the match second the level starts; the
# arrays below are indexed by GameManager.war_level. Level 0 is neutral, and
# every other mode stays on level 0.
const FP_WAR_PHASES: Array[Dictionary] = [
	{ "name": "Mustering", "at": 0.0, "blurb": "Both sides are digging in." },
	{ "name": "Skirmish", "at": 240.0, "blurb": "First blades are crossing the snow." },
	{ "name": "Open War", "at": 600.0, "blurb": "No more waiting. Every wave marches." },
	{ "name": "Total War", "at": 960.0, "blurb": "No repairs, no retreat. Break their keep." },
	{ "name": "Last Stand", "at": 1260.0, "blurb": "The mountain is tearing both keeps down." },
]
# From this level waves ignore the combat-predictor veto, never retreat, and
# the "defend" posture stops recalling the army.
const FP_WAR_COMMIT_LEVEL: int = 2
# From this level keeps cannot be repaired or regenerate, and armies no longer
# turn around to save their own.
const FP_WAR_NO_REPAIR_LEVEL: int = 3
const FP_WAR_WAVE_MULT: Array[float] = [1.0, 0.8, 0.75, 0.75, 0.6]
const FP_WAR_INCOME_MULT: Array[float] = [1.0, 1.1, 1.35, 1.7, 2.0]
# Damage keeps take, by level. Below 1 the wards hold: nobody wins the match
# before open war, however lopsided the opening was. (Level 0 also applies to
# other modes, where first_person_mode is off: see GameManager.get_siege_multiplier.)
const FP_WAR_SIEGE_MULT: Array[float] = [0.1, 0.2, 0.4, 0.9, 2.0]
# Share of its health a keep cannot be beaten below, by level. An army that
# breaks the other one early camps at the keep and would grind it down through
# any multiplier: this is what gives the losing side time to come back.
const FP_WAR_KEEP_FLOOR: Array[float] = [0.7, 0.4, 0.0, 0.0, 0.0]
# Coins per second paid into BOTH commanders' treasuries, by level. Mining
# alone fields armies of 3-5; this is what makes it look like a war.
const FP_WAR_CHEST_PER_SEC: Array[float] = [4.0, 6.0, 9.0, 12.0, 15.0]
# Last Stand: both keeps lose this share of max HP per second, rising every
# minute, so a match always ends.
const FP_LAST_STAND_DECAY: float = 0.002
const FP_LAST_STAND_DECAY_GROWTH: float = 0.002
# The enemy commander's income edge over the friendly one, by difficulty.
const FP_ENEMY_INCOME_EDGE: Array[float] = [0.85, 1.0, 1.12, 1.25, 1.45]

# The player's classes. Prices are personal coin (the purse), not the RTS
# training costs in COSTS. "hp"/"damage"/"speed" are the avatar's own numbers:
# one human aiming by hand is worth more than one trained unit.
# range/cooldown are the reach (px) and seconds between strikes; alt_* is the
# right-mouse ability.
const FP_CLASS_ORDER: Array[String] = ["miner", "swordsman", "archer", "wizard", "dragon"]
const FP_CLASSES: Dictionary = {
	"miner": {
		"name": "Miner", "price": 0, "hp": 90, "speed": 84.0, "damage": 8, "range": 40.0,
		"cooldown": 0.5, "aoe": 0.0, "eye": 0.40,
		"role": "Dig gold. The only class that can enter the mine.",
		"alt": "Prospect", "alt_text": "ping nearby gold", "alt_cooldown": 14.0,
	},
	"swordsman": {
		"name": "Soldier", "price": 120, "hp": 260, "speed": 96.0, "damage": 20, "range": 46.0,
		"cooldown": 0.45, "aoe": 0.0, "eye": 0.42,
		"role": "Tough and cheap. Strong against walls and keeps.",
		"alt": "Block", "alt_text": "hold to soak most of every hit", "alt_cooldown": 0.0,
	},
	"archer": {
		"name": "Archer", "price": 240, "hp": 180, "speed": 92.0, "damage": 40, "range": 260.0,
		"cooldown": 0.8, "aoe": 0.0, "eye": 0.42,
		"role": "Long reach. Can shoot dragons out of the sky.",
		"alt": "Steady aim", "alt_text": "hold to zoom and hit harder", "alt_cooldown": 0.0,
	},
	"wizard": {
		"name": "Wizard", "price": 420, "hp": 150, "speed": 84.0, "damage": 70, "range": 190.0,
		"cooldown": 1.2, "aoe": 48.0, "eye": 0.44,
		"role": "Fireballs that burn whole groups.",
		"alt": "Blink", "alt_text": "teleport forward", "alt_cooldown": 6.0,
	},
	"dragon": {
		"name": "Dragon", "price": 800, "hp": 420, "speed": 104.0, "damage": 90, "range": 200.0,
		"cooldown": 1.3, "aoe": 60.0, "eye": 0.40,
		"role": "Flies over the battle. Soldiers cannot reach you.",
		"alt": "Dive", "alt_text": "burst of speed", "alt_cooldown": 5.0,
	},
}
const FP_SPRINT_MULT: float = 1.45
const FP_STAMINA_SEC: float = 4.0
const FP_STAMINA_REGEN: float = 0.8  # stamina seconds regained per second
const FP_BODY_RADIUS: float = 7.0  # px; kept small so one-cell tunnels fit
const FP_BLOCK_DAMAGE_MULT: float = 0.3
const FP_BLOCK_SPEED_MULT: float = 0.5
const FP_AIM_DAMAGE_MULT: float = 1.6
const FP_AIM_SPEED_MULT: float = 0.45
const FP_BLINK_PX: float = 128.0
const FP_DIVE_SEC: float = 0.7
const FP_DIVE_SPEED_MULT: float = 2.6
# Structures shrug off part of a hit, except from soldiers.
const FP_STRUCTURE_DAMAGE_MULT: float = 0.6

# Mining by hand. Index = pick level (1-3); the level also sets the depth the
# player may dig, like miner levels do for the armies.
const FP_PICK_DAMAGE: Array[int] = [0, 7, 13, 22]
const FP_PICK_CARRY: Array[int] = [0, 30, 60, 100]
const FP_PICK_PRICE: Array[int] = [0, 0, 90, 250]
# Gold in the layers a level 1 pick digs never grows back, and the armies'
# miners dig there too. Once the player's likely share of what is left cannot
# pay for the level 2 pick, the commander pays the rest (next_pick_price).
const FP_PICK_DRY_SHARE: float = 0.5
const FP_MINE_REACH_PX: float = 42.0
# Weapon and armor the player buys at the armory, per class, levels 1-3.
# price[level] buys that level. The miner's weapon is the pick above.
const FP_GEAR_MULT: Array[float] = [0.0, 1.0, 1.25, 1.5]  # damage, or health
const FP_GEAR: Dictionary = {
	"miner": { "armor": "padded coat", "price": [0, 0, 50, 120] },
	"swordsman": { "weapon": "sword", "armor": "plate armor", "price": [0, 0, 80, 180] },
	"archer": { "weapon": "bow", "armor": "leather armor", "price": [0, 0, 130, 280] },
	"wizard": { "weapon": "staff", "armor": "robes", "price": [0, 0, 200, 420] },
	"dragon": { "weapon": "fire", "armor": "scales", "price": [0, 0, 350, 700] },
}
const FP_SWINGS_PER_SEC: float = 2.4
const FP_PROSPECT_RADIUS: int = 6
# Chopping by hand: wood per swing by pick level, and the coins the player is
# paid per piece. Easier than mining, so it pays less; the commander gets the
# timber (FP_DEPOSIT_TITHE of it).
const FP_CHOP_WOOD: Array[int] = [0, 2, 3, 4]
const FP_TIMBER_PAY: float = 0.6
# Share of every deposit that the friendly commander gets on top (the player
# keeps the full amount).
const FP_DEPOSIT_TITHE: float = 0.75
const FP_DEPOSIT_RADIUS: float = 96.0
const FP_ARMORY_RADIUS: float = 150.0
const FP_LADDER_RADIUS: float = 56.0
# No class changes for this long after taking a hit.
const FP_SWAP_COMBAT_LOCK: float = 4.0

# Fighting pays too: bounties per kill, and coin per point of keep damage. An
# average life as a soldier should earn back about half its price, so a lost
# class always means another trip down the mine (measured: tools/war_sim).
const FP_BOUNTY: Dictionary = {
	"miner": 3, "engineer": 4, "pigeon": 2, "crawler": 6,
	"swordsman": 5, "archer": 7, "wizard": 12, "dragon": 25,
	"oracle": 13, "yeti": 18, "steambot": 14, "treant": 15,
}
const FP_STRUCTURE_BOUNTY: int = 20
const FP_SIEGE_COIN_PER_DAMAGE: float = 0.05

# Dying in a bought class loses that class; the player is back as a miner
# almost at once. Dying as a miner is the real timeout, and it grows.
const FP_RESPAWN_FIGHTER_SEC: float = 5.0
const FP_RESPAWN_MINER_SEC: float = 12.0
const FP_RESPAWN_MINER_STEP: float = 4.0
const FP_RESPAWN_MINER_MAX: float = 28.0

# 3D look: tunnels are waist-high for the RTS camera, so first person raises
# the rock and closes it with a ceiling.
const FP_ROCK_HEIGHT: float = 0.62
