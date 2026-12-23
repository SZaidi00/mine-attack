extends Node

## AI belief system (Revamp Phase 8): tracks what each team *thinks* the map
## looks like, as opposed to what is true. Cells and enemy units are only
## recorded while actually visible to that team (fog of war); intel that is
## not re-seen decays in confidence until it stops counting. The maps are
## infrastructure for belief-driven decisions — current consumers are AI
## scouting (stop once the enemy faction is known) and faction inference from
## observed army composition.

## Seconds between full vision sweeps (per team).
const UPDATE_INTERVAL: float = 0.5
## Confidence lost per second while a unit stays out of sight (~10s to zero).
const CONFIDENCE_DECAY_PER_SEC: float = 0.1
## Beliefs below this confidence no longer count as enemy army strength.
const ARMY_CONFIDENCE_FLOOR: float = 0.3
## fog_state_at value for "currently visible" (grid_fog_of_war.gd has no enum).
const _FOG_VISIBLE: int = 2

## What the AI remembers about one enemy unit.
class UnitBelief:
	var unit_id: String = ""
	var team: int = 0
	var fights: bool = false
	var last_seen_position: Vector2 = Vector2.ZERO
	var last_seen_time: float = 0.0
	var estimated_hp: int = 0
	var confidence: float = 1.0

var _believed_cells: Dictionary = {}  # team -> {Vector2i -> CellType int}
var _believed_units: Dictionary = {}  # team -> {unit instance_id -> UnitBelief}
var _believed_faction: Dictionary = {}  # team -> String ("unknown" until scouted)
var _grudges: Dictionary = {}  # team -> {rival -> damage taken from it lately}
var _tick: float = 0.0
var _due: Array = []  # sides whose sweep is still to come


func _ready() -> void:
	reset()


## Per-match state: beliefs reference unit instance ids and a grid that only
## live for one scene, so everything clears between matches.
func reset() -> void:
	_believed_cells = GameManager.per_team({})
	_believed_units = GameManager.per_team({})
	_believed_faction = GameManager.per_team("unknown")
	_grudges = GameManager.per_team({})
	_tick = 0.0
	_due = []


func _process(delta: float) -> void:
	if not GameManager.game_active:
		return
	# One side per frame: all sweeps together were a visible hitch.
	if not _due.is_empty():
		update_belief_from_vision(_due.pop_back())
	_tick += delta
	if _tick < UPDATE_INTERVAL:
		return
	# Intel fades whether or not anyone looks.
	var fade: float = exp(-_tick / Constants.RIVAL_GRUDGE_SEC)
	for team in _believed_units:
		for belief: UnitBelief in _believed_units[team].values():
			belief.confidence = maxf(0.0, belief.confidence - CONFIDENCE_DECAY_PER_SEC * _tick)
		for rival in _grudges[team]:
			_grudges[team][rival] *= fade
	_tick = 0.0
	_due = GameManager.teams.filter(GameManager.is_ai_team)


## Refresh one team's beliefs from its live vision: visible cells are copied
## verbatim (carved-out cells are forgotten), visible enemy units create or
## refresh a UnitBelief at full confidence. Cells and units out of sight keep
## their stale belief unchanged.
func update_belief_from_vision(team: GameManager.Team) -> void:
	var grid: GridWorld = get_node_or_null("/root/Main/World/GridWorld")
	if grid == null:
		return
	var cells: Dictionary = _believed_cells[team]
	# One bulk read: asking per cell stalled a frame on every sweep.
	var origin := Vector2i(GridWorld.X_MIN, GridWorld.SURFACE_TOP)
	var size := Vector2i(GridWorld.X_MAX, GridWorld.LAST_ROW) - origin + Vector2i.ONE
	var fog: PackedByteArray = grid.fog_states_rect(team, origin, size)
	for y in range(size.y):
		for x in range(size.x):
			if fog[y * size.x + x] != _FOG_VISIBLE:
				continue
			var pos := origin + Vector2i(x, y)
			var cell: GridWorld.Cell = grid.get_cell(pos)
			if cell == null:
				cells.erase(pos)  # dug out since we last looked
			else:
				cells[pos] = cell.type
	var units: Dictionary = _believed_units[team]
	for unit in get_tree().get_nodes_in_group("units"):
		if unit.team == team or unit._state == Unit.State.DEAD:
			continue
		if not grid.is_visible_to(team, unit.global_position):
			continue
		var belief: UnitBelief = units.get(unit.get_instance_id())
		if belief == null:
			belief = UnitBelief.new()
			units[unit.get_instance_id()] = belief
		belief.unit_id = unit.data.id
		belief.team = unit.team
		belief.fights = unit.data.is_fighter
		belief.last_seen_position = unit.global_position
		belief.last_seen_time = GameManager.match_time
		belief.estimated_hp = unit.hp
		belief.confidence = 1.0


## Estimated count of each unit type (miners included) of the rival this side is
## fighting, based on last seen positions — beliefs under the confidence floor no longer count.
func get_believed_enemy_army(team: GameManager.Team) -> Dictionary:
	var counts: Dictionary = {}
	var rival: GameManager.Team = GameManager.rival_of(team)
	for id in _believed_units[team]:
		var belief: UnitBelief = _believed_units[team][id]
		if belief.team != rival or belief.confidence < ARMY_CONFIDENCE_FLOOR:
			continue
		counts[belief.unit_id] = int(counts.get(belief.unit_id, 0)) + 1
	return counts


## One rival's fighters as far as known: seen lately enough to count.
func believed_fighters(team: GameManager.Team, rival: GameManager.Team) -> Array[UnitBelief]:
	var out: Array[UnitBelief] = []
	for belief: UnitBelief in _believed_units[team].values():
		if belief.team == rival and belief.fights and belief.confidence >= ARMY_CONFIDENCE_FLOOR:
			out.append(belief)
	return out


## Rival -> damage it did to this side, fading over RIVAL_GRUDGE_SEC.
func grudges(team: GameManager.Team) -> Dictionary:
	return _grudges[team]


func note_damage(victim: GameManager.Team, attacker: GameManager.Team, amount: int) -> void:
	_grudges[victim][attacker] = _grudges[victim].get(attacker, 0.0) + amount


## Believed type of a grid cell, or -1 when the team has never seen it.
func get_believed_cell(team: GameManager.Team, grid_pos: Vector2i) -> int:
	return int(_believed_cells[team].get(grid_pos, -1))


## The team's current best guess at the enemy faction ("unknown" until
## scouted or inferred with confidence).
func get_believed_faction(team: GameManager.Team) -> String:
	return _believed_faction[team]


## Infer the enemy faction from observed unit composition (revamp.md 9.1):
## wizard-heavy → arcane, miner swarms → industrial, swordsman mass → brute.
## Hard intel beats inference: once a scout identifies the faction for real,
## the truth is returned. Needs 3+ fresh sightings for any guess.
func infer_enemy_faction(team: GameManager.Team) -> String:
	var their_team: GameManager.Team = GameManager.rival_of(team)
	if FactionManager.is_faction_identified(their_team, team):
		var faction: FactionData = FactionManager.get_faction(their_team)
		if faction != null:
			_believed_faction[team] = faction.faction_id
			return faction.faction_id
	var counts: Dictionary = get_believed_enemy_army(team)
	var total: int = 0
	for unit_id in counts:
		total += counts[unit_id]
	if total < 3:
		return "unknown"
	var result: String = "unknown"
	if float(int(counts.get("wizard", 0))) / total >= 0.34:
		result = "arcane"
	elif int(counts.get("miner", 0)) >= 6 or float(int(counts.get("miner", 0))) / total >= 0.6:
		result = "industrial"
	elif float(int(counts.get("swordsman", 0))) / total >= 0.5:
		result = "brute"
	if result != "unknown":
		_believed_faction[team] = result
	return result
