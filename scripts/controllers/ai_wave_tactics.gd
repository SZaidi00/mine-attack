class_name AIWaveTactics
extends RefCounted
## How a launched AI wave moves and fights on the way to the enemy base
## (smarts-tier gated; below ENEMY_WAVE_LANES_MIN_TIER waves march straight):
##
## - Lanes: marchers fan out over the surface band to a muster line short of
##   midfield, then their base attack runs from there (queued). A spread wave
##   sees more of the field and can't be funneled into one choke.
## - Cohesion: a marcher running ENEMY_WAVE_REGROUP_GAP ahead of the wave's
##   rear body slows to ENEMY_WAVE_LEADER_PACE until the body catches up, so
##   the wave arrives together instead of one fighter at a time.
## - Structure sweep: members on the enemy half break off onto an enemy tower
##   within ENEMY_WAVE_TOWER_RADIUS (ranged units first) or a wall within
##   ENEMY_WAVE_WALL_RADIUS — towers and walls get hit on the way, not only
##   when they block the path.
## - Re-tasking: a member left idle on the enemy half (its structure fell,
##   its target died) takes the next structure or rejoins the base push
##   instead of walking home.

const _Constants = preload("res://scripts/autoload/constants.gd")

var ai: AIController
## Fighters of the current wave (pruned as they die or leave the push).
var members: Array = []


func _init(a: AIController) -> void:
	ai = a


static func lanes_enabled(marchers: int) -> bool:
	return GameManager.get_ai_smarts() >= _Constants.ENEMY_WAVE_LANES_MIN_TIER \
		and marchers >= _Constants.ENEMY_WAVE_LANES_MIN_MARCHERS \
		and GridWorld.SURFACE_ROWS >= 3


## Called by AICombat on launch with every fighter that joined the wave.
func register(units: Array) -> void:
	members = units.duplicate()


## Sends marcher i of n on the base attack: through its lane's muster point
## when lanes apply, straight otherwise. Returns true when a lane was used.
func send_on_lane(unit: Unit, i: int, n: int, target: Node2D) -> bool:
	if not lanes_enabled(n):
		return false
	var point: Vector2 = lane_point(i, n)
	if point == Vector2.INF:
		return false
	unit.move_to(point)
	if unit._state != Unit.State.MOVE:
		return false
	unit.queue_order({ "type": "attack_building", "target": target })
	return true


## Muster point for marcher i of n: a column ENEMY_WAVE_STAGING_COLS short of
## midfield on the AI's side, rows spread evenly over the band (2 rows of
## margin top and bottom).
func lane_point(i: int, n: int) -> Vector2:
	if ai._grid == null:
		return Vector2.INF
	var own_dir: int = _own_dir()
	var top: int = GridWorld.SURFACE_TOP + 2
	var bottom: int = GridWorld.Y_MIN - 2
	var t: float = 0.5 if n <= 1 else float(i) / float(n - 1)
	var cell := Vector2i(own_dir * _Constants.ENEMY_WAVE_STAGING_COLS, roundi(lerpf(top, bottom, t)))
	cell = ai._grid.nearest_walkable_cell(cell, 3)
	if not ai._grid.is_walkable(cell):
		return Vector2.INF
	return ai._grid.grid_to_world(cell)


## 1s tactics tick.
func run() -> void:
	# Members leave the push when they die, are sent home (garrison/retreat
	# sets _hold_post), or get picked for a raid or a scouting run.
	members = members.filter(func(u): return is_instance_valid(u) and u._state != Unit.State.DEAD \
		and not u._hold_post and u != ai._scout and not ai._raiders.has(u) \
		and not (u._state == Unit.State.IDLE and u._order_queue.is_empty() \
			and not u._vision._is_enemy_half(u.global_position)))
	if members.is_empty() or GameManager.get_ai_smarts() < _Constants.ENEMY_WAVE_LANES_MIN_TIER:
		return
	_apply_cohesion()
	for unit: Unit in members:
		if unit.is_underground or not unit._vision._is_enemy_half(unit.global_position):
			continue
		if _sweep_structure(unit):
			continue
		if unit._state == Unit.State.IDLE and unit._order_queue.is_empty():
			_retask(unit)


## Leaders slow down until the rear of the wave closes the gap. Progress is
## measured along the march axis (toward the enemy base); only units still
## travelling are paced — anyone fighting walks at full speed.
func _apply_cohesion() -> void:
	var enemy_dir: int = -_own_dir()
	var progress: Array[float] = []
	var marching: Array = []
	for unit: Unit in members:
		if unit.is_underground:
			continue
		var travelling: bool = unit._state == Unit.State.MOVE \
			or (unit._state == Unit.State.ATTACK and unit._target_unit == null and not unit._path.is_empty())
		if not travelling:
			unit.march_pace = 1.0
			continue
		marching.append(unit)
		progress.append(unit.global_position.x * enemy_dir)
	if marching.size() < 3:
		for unit: Unit in marching:
			unit.march_pace = 1.0
		return
	var sorted: Array[float] = progress.duplicate()
	sorted.sort()
	# The rear body: the 25th percentile of progress.
	var rear: float = sorted[int(floor((sorted.size() - 1) * 0.25))]
	for k in range(marching.size()):
		var ahead: bool = progress[k] - rear > _Constants.ENEMY_WAVE_REGROUP_GAP
		marching[k].march_pace = _Constants.ENEMY_WAVE_LEADER_PACE if ahead else 1.0


## Breaks a member off onto a nearby enemy tower (or a wall) it knows about.
## Units already fighting a unit or a structure keep their fight.
func _sweep_structure(unit: Unit) -> bool:
	if unit._state == Unit.State.ATTACK and unit._target_unit != null:
		return false
	var current: Node2D = unit._target_building
	if current != null and is_instance_valid(current) and not current.is_in_group("buildings"):
		return false  # already on a structure
	var pick: Node2D = _nearest_structure(unit, "towers", _Constants.ENEMY_WAVE_TOWER_RADIUS)
	if pick == null and not _is_ranged(unit):
		pick = _nearest_structure(unit, "walls", _Constants.ENEMY_WAVE_WALL_RADIUS)
	if pick == null:
		return false
	var base: Node2D = ai._combat._get_enemy_building()
	unit.attack_building(pick)
	if unit._state == Unit.State.ATTACK and base != null:
		# Resume the push once the structure falls.
		unit.queue_order({ "type": "attack_building", "target": base })
	return unit._state == Unit.State.ATTACK


func _retask(unit: Unit) -> void:
	var pick: Node2D = _nearest_structure(unit, "towers", INF)
	if pick == null:
		pick = _nearest_structure(unit, "lanterns", _Constants.ENEMY_WAVE_TOWER_RADIUS * 2.0)
	if pick == null:
		pick = ai._combat._get_enemy_building()
	if pick != null:
		unit.attack_building(pick)


## Nearest built enemy structure of a group the AI can see or remembers,
## within radius of the unit.
func _nearest_structure(unit: Unit, group: String, radius: float) -> Node2D:
	var best: Node2D = null
	var best_d2: float = radius * radius if radius < INF else INF
	for s in ai.get_tree().get_nodes_in_group(group):
		if s.get("team") == ai.team or not s.has_method("is_built") or not s.is_built():
			continue
		if not ai._grid.is_remembered_by(ai.team, s.global_position):
			continue
		var d2: float = unit.global_position.distance_squared_to(s.global_position)
		if d2 < best_d2:
			best_d2 = d2
			best = s
	return best


static func _is_ranged(unit: Unit) -> bool:
	return unit.data.attack_range > GridWorld.CELL_SIZE * 2.0


## +1 when the AI's side is +x, else -1.
func _own_dir() -> int:
	var home: Node2D = ai._combat._get_building()
	if home == null:
		return 1 if ai.team == GameManager.Team.ENEMY else -1
	return 1 if home.global_position.x >= 0.0 else -1
