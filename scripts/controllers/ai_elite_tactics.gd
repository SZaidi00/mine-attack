## Elite AI tactics: what HARD, NIGHTMARE and GODLY do differently, beyond
## their rate multipliers. Each tier keeps everything below it.
##   Tier 3 (HARD)      — tactical: bigger, more frequent miner raids, and
##                        snowstorm strikes timed for the storm's end.
##   Tier 4 (NIGHTMARE) — coordinated: threat-priority focus fire and pincer
##                        waves over the band's top and bottom lanes.
##   Tier 5 (GODLY)     — relentless: reinforcements stream into a live wave,
##                        and intel is refreshed twice as often.
## Rates, never rules: every behavior issues ordinary unit commands.
class_name AIEliteTactics
extends RefCounted

const _Constants = preload("res://scripts/autoload/constants.gd")

var ai: AIController


func _init(a: AIController) -> void:
	ai = a


static func tier(team: int = GameManager.Team.ENEMY) -> int:
	return GameManager.get_ai_smarts(team)


# --- Tier 3: tactical ---------------------------------------------------------

static func raid_size(team: int = GameManager.Team.ENEMY) -> int:
	var size: int = _Constants.ENEMY_RAID_SIZE
	if tier(team) >= _Constants.ELITE_TIER_TACTICAL:
		size += _Constants.ELITE_RAID_SIZE_BONUS
	return size


static func harass_interval(team: int = GameManager.Team.ENEMY) -> float:
	var interval: float = _Constants.ENEMY_HARASS_INTERVAL
	if tier(team) >= _Constants.ELITE_TIER_TACTICAL:
		interval *= _Constants.ELITE_HARASS_INTERVAL_MULT
	return interval


## Tier 3+ waits out the storm (its own march would eat the frost damage at
## half speed) and strikes the moment it clears; lower tiers strike at onset.
static func strikes_at_storm_end(team: int = GameManager.Team.ENEMY) -> bool:
	return tier(team) >= _Constants.ELITE_TIER_TACTICAL


# --- Tier 4: coordinated ------------------------------------------------------

## Focus-fire score for a contested target: how many of ours already hit it,
## weighted from tier 4 by how dangerous the unit is, and by how close it is
## to dying. Below tier 4 the count alone decides (ties fall to HP).
static func focus_score(target: Unit, attackers: int, team: int = GameManager.Team.ENEMY) -> float:
	var hp_fraction: float = float(target.hp) / maxf(1.0, float(target.data.max_hp))
	if tier(team) < _Constants.ELITE_TIER_COORDINATED:
		return float(attackers) * 10.0 - hp_fraction
	var priority: float = float(_Constants.ELITE_FOCUS_PRIORITY.get(unit_kind(target), 1.0))
	return float(attackers) * priority * (1.5 - 0.5 * hp_fraction)


static func unit_kind(u: Unit) -> String:
	if u.data.is_engineer:
		return "engineer"
	return String(u.data.unit_name).to_lower()


## Pincer: from tier 4, a large enough marching group splits — alternate
## fighters detour through a flank waypoint above or below the target before
## attacking, so the defense is hit from two lanes at once. Returns the
## waypoint for marcher i, or Vector2.INF to march straight.
func pincer_waypoint(i: int, marchers: int, target: Node2D) -> Vector2:
	if tier(ai.team) < _Constants.ELITE_TIER_COORDINATED or marchers < _Constants.ELITE_PINCER_MIN_MARCHERS:
		return Vector2.INF
	if ai._grid == null or GridWorld.SURFACE_ROWS < 3:
		return Vector2.INF  # single-row legacy board: no lanes to split over
	var home: Node2D = ai._combat._get_building()
	if home == null:
		return Vector2.INF
	var t_cell: Vector2i = ai._grid.world_to_grid(target.global_position)
	var way: Vector2 = GridWorld.layout.march_direction(ai.team, target.team)
	var flank: Vector2 = -way.orthogonal() if way.x > 0.0 else way.orthogonal()
	var lane: int = -1 if i % 2 == 0 else 1
	var cell := t_cell + Vector2i((flank * lane * _Constants.ELITE_PINCER_LANE_ROWS
		- way * _Constants.ELITE_PINCER_STANDOFF_COLS).round())
	cell.y = clampi(cell.y, GridWorld.SURFACE_TOP, 0)
	cell = ai._grid.nearest_walkable_cell(cell, 4)
	if not ai._grid.is_walkable(cell):
		return Vector2.INF
	return ai._grid.grid_to_world(cell)


## Sends one marcher on its wave order, through a pincer waypoint when one
## applies (move first, the base attack queued behind it).
func send_marcher(unit: Unit, i: int, marchers: int, target: Node2D) -> void:
	var waypoint: Vector2 = pincer_waypoint(i, marchers, target)
	if waypoint == Vector2.INF:
		unit.attack_building(target)
		return
	unit.move_to(waypoint)
	unit.queue_order({ "type": "attack_building", "target": target })


# --- Tier 5: relentless -------------------------------------------------------

static func rescout_interval(team: int = GameManager.Team.ENEMY) -> float:
	var interval: float = _Constants.ENEMY_RESCOUT_INTERVAL
	if tier(team) >= _Constants.ELITE_TIER_RELENTLESS:
		interval *= _Constants.ELITE_RESCOUT_INTERVAL_MULT
	return interval


## 1s tactics tick, tier 5: while a wave is live and still pressing forward,
## fresh fighters idling at home stream out to join it instead of waiting for
## the next wave. A small home guard stays, and nothing leaves while the base
## is threatened or the army is in defend mode.
func stream_reinforcements() -> int:
	if tier(ai.team) < _Constants.ELITE_TIER_RELENTLESS:
		return 0
	if ai._aggression_level == "defend" or ai._base_threatened:
		return 0
	var wave_age: float = GameManager.match_time - ai._last_wave_launched_at
	if wave_age > _Constants.ENEMY_WAVE_ACTIVE_WINDOW:
		return 0
	var home: Node2D = ai._combat._get_building()
	var target: Node2D = ai._combat._get_enemy_building()
	if home == null or target == null:
		return 0
	var front: int = 0
	var idle_home: Array = []
	for unit in ai.get_tree().get_nodes_in_group(ai._combat.team_name()):
		if not unit.data.is_fighter or unit._state == Unit.State.DEAD or unit.is_underground:
			continue
		if unit == ai._scout or ai._raiders.has(unit):
			continue
		var away: float = unit.global_position.distance_to(home.global_position)
		if unit._state == Unit.State.ATTACK and away > 700.0:
			front += 1
		elif unit._state == Unit.State.IDLE and away <= 700.0:
			idle_home.append(unit)
	if front < _Constants.ELITE_REINFORCE_MIN_FRONT:
		return 0
	var sent: int = 0
	for i in range(_Constants.ELITE_REINFORCE_HOME_GUARD, idle_home.size()):
		(idle_home[i] as Unit).attack_building(target)
		sent += 1
	return sent
