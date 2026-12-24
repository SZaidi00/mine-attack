class_name PlayerBot
extends Node
## A scripted player for first-person mode: walks, climbs, digs, delivers,
## shops and fights through the same AvatarController calls the keyboard uses.
## It reacts slowly and never sprints, so the numbers it produces are those of
## an average player, not a perfect one. Used by war_sim.gd (--player) and by
## the tests.

const SWING_REACTION: float = 0.12

## What to save for: the first class it does not own in this list.
var plan: Array[String] = ["swordsman", "archer", "wizard"]
var fights: bool = true
var log_events: Array = []

var _director: FirstPersonDirector
var _path: PackedVector2Array = []
var _path_goal: Vector2 = Vector2.INF
var _repath: float = 0.0
var _think: float = 0.0
var _dig_cell: Vector2i = AvatarController.NO_CELL


func setup(director: FirstPersonDirector) -> void:
	_director = director
	director.purse_changed.connect(func(coin: int, delta: int, why: String) -> void: _note("%+d=%d %s" % [delta, coin, why]))
	director.avatar_changed.connect(func(b: AvatarController) -> void: _note("as " + b.class_id))
	director.avatar_died.connect(func(id: String, _wait: float) -> void: _note("died as " + id))


func _note(text: String) -> void:
	log_events.append([int(GameManager.match_time), text])


func _process(delta: float) -> void:
	var b := _director.avatar
	if b == null or not b.is_alive() or not GameManager.game_active:
		_path = []
		return
	_repath -= delta
	_think -= delta
	if b.is_miner():
		_mine(b, delta)
	else:
		_fight(b, delta)


func _goal_class() -> String:
	for id in plan:
		if not _director.owns(id):
			return id
	return plan.back()


func _mine(b: AvatarController, delta: float) -> void:
	var unit := b.unit
	var entry := _director.mine_entry()
	var full: bool = unit.carried_coin >= unit.data.carry_capacity
	if unit.is_underground:
		if full:
			if _director.ladder_action() == &"up":
				_director.use_ladder()
				_path_goal = Vector2.INF
			else:
				_walk(b, entry.call("get_ladder_bottom"), delta)
			return
		_dig_for_gold(b, delta)
		return
	if unit.carried_coin > 0:
		_walk(b, _director.keep().call("get_deposit_point"), delta)
		return
	var want := _goal_class()
	if fights and (_director.owns(want) or _director.purse >= FirstPersonDirector.class_price(want)):
		if _director.near_keep(Constants.FP_ARMORY_RADIUS):
			_director.choose_class(want)
		else:
			_walk(b, _director.keep_spawn_point(), delta)
		return
	if _director.ladder_action() == &"down":
		_director.use_ladder()
		_path_goal = Vector2.INF
		return
	_walk(b, entry.call("get_ladder_top"), delta)


func _dig_for_gold(b: AvatarController, delta: float) -> void:
	var unit := b.unit
	var grid: GridWorld = unit._grid
	if _think <= 0.0 or _dig_cell == AvatarController.NO_CELL or not grid.is_solid(_dig_cell):
		_think = 1.0
		_dig_cell = _pick_cell(b)
		if b.alt_cooldown <= 0.0:
			b.secondary()
	if _dig_cell == AvatarController.NO_CELL:
		return
	var at: Vector2 = grid.grid_to_world(_dig_cell)
	b.facing = unit.global_position.direction_to(at)
	var aimed: Vector2i = b.aim_cell()
	if aimed == AvatarController.NO_CELL or (aimed == _dig_cell and unit.global_position.distance_to(at) > 34.0):
		b.move(b.facing, false, delta)
	if aimed != AvatarController.NO_CELL and b.dig_problem(aimed) == "":
		_swing(b)
	elif aimed != AvatarController.NO_CELL:
		_dig_cell = AvatarController.NO_CELL


## Nearest gold the player can see, else straight down for new ground.
func _pick_cell(b: AvatarController) -> Vector2i:
	var grid: GridWorld = b.unit._grid
	var here: Vector2i = grid.world_to_grid(b.unit.global_position)
	var best := AvatarController.NO_CELL
	var best_d: float = INF
	for dx in range(-9, 10):
		for dy in range(-9, 10):
			var pos := here + Vector2i(dx, dy)
			var cell: GridWorld.Cell = grid.get_cell(pos)
			if cell == null or not grid.is_solid(pos) or b.dig_problem(pos) != "":
				continue
			var seen: bool = grid.is_ore_revealed(pos, b.unit.team) or grid.is_visible_to(b.unit.team, grid.grid_to_world(pos))
			var d: float = Vector2(dx, dy).length()
			if cell.coin_remaining <= 0 or not seen:
				d += 40.0 - (4.0 if dy > 0 else 0.0)
			if d < best_d:
				best_d = d
				best = pos
	return best


func _fight(b: AvatarController, delta: float) -> void:
	var unit := b.unit
	var foe := _nearest_foe(unit, 420.0)
	var goal: Vector2 = _director.keep(GameManager.Team.ENEMY).global_position
	if foe != null:
		goal = foe.global_position
	elif GameManager.war_level < 2 and _director.front_point() != Vector2.INF:
		goal = _director.front_point()
	elif not _army_out() and GameManager.war_level < 3:
		goal = _director.keep_spawn_point().lerp(goal, 0.25)
	b.facing = unit.global_position.direction_to(goal)
	b.pitch = 0.0
	if foe != null and foe.get_flight_altitude() > 0.0:
		b.pitch = 0.25
	var target := b.find_target(float(b.stats.range) * 0.95, AvatarController.MELEE_CONE if not b.is_ranged() else AvatarController.RANGED_CONE)
	if target != null:
		_swing(b)
	elif unit.global_position.distance_to(goal) > 40.0:
		_walk(b, goal, delta)


func _army_out() -> bool:
	return _director.commander.get("_attack_in_progress") == true or GameManager.war_level >= 2


func _nearest_foe(unit: Unit, reach: float) -> Unit:
	var best: Unit = null
	for other: Unit in Unit.roster(get_tree()):
		if other.team == unit.team or other._state == Unit.State.DEAD or other.is_underground != unit.is_underground \
				or not other.can_be_damaged_by(unit) or not unit._grid.is_visible_to(unit.team, other.global_position):
			continue
		var d: float = other.global_position.distance_to(unit.global_position)
		if d < reach:
			reach = d
			best = other
	return best


func _swing(b: AvatarController) -> void:
	# A person does not click on the very first possible frame.
	if b.cooldown <= 0.0 and b.primary():
		b.cooldown += SWING_REACTION if not b.is_miner() else 0.0


func _walk(b: AvatarController, goal: Vector2, delta: float) -> void:
	var unit := b.unit
	if _repath <= 0.0 or _path_goal.distance_to(goal) > 48.0:
		_repath = 1.0
		_path_goal = goal
		_path = unit._grid.find_path_underground(unit.global_position, goal, unit.team) if unit.is_underground \
			else unit._grid.find_path(unit.global_position, goal, unit.team)
	while not _path.is_empty() and unit.global_position.distance_to(_path[0]) < 10.0:
		_path.remove_at(0)
	var next: Vector2 = goal if _path.is_empty() else _path[0]
	var dir: Vector2 = unit.global_position.direction_to(next)
	if b.find_target(float(b.stats.range), 0.0) == null:
		b.facing = dir
	b.move(dir, false, delta)
