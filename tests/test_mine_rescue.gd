extends GutTest

# Miners cut off from their ladder (a cave-in or cooled lava closed the tunnel
# behind them): the distress call, digging out, and other miners digging in.

const PLAYER := GameManager.Team.PLAYER

var _main: Node
var _grid: GridWorld
var _ladder: Vector2i


func before_all() -> void:
	GameManager.set_map_seed(4242)
	WeatherManager.set_weather_events_enabled(false)
	WeatherManager.set_volcano_events_enabled(false)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_main.get_node("AIController").set_process(false)
	_grid = _main.get_node("World/GridWorld")
	_grid.set_dynamic_events_enabled(false)
	await wait_physics_frames(2)
	for entry in get_tree().get_nodes_in_group("mine_entries"):
		if entry.team == PLAYER:
			_ladder = _grid.world_to_grid(entry.get_ladder_bottom())


func after_all() -> void:
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)
	GameManager.clear_map_seed()
	_main.free()


func before_each() -> void:
	for unit in _main.get_node("Units").get_children():
		unit.free()
	EconomyManager.reset()


func _dig(cell: Vector2i) -> void:
	_grid.damage_cell(cell, 99999, 99)


func _miner(cell: Vector2i, coin: int = 0) -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/miner.tres").duplicate(true)
	unit.team = PLAYER
	unit.position = _grid.grid_to_world(cell)
	_main.get_node("Units").add_child(unit)
	unit.is_underground = true
	unit.job = Unit.Job.MINE
	unit.carried_coin = coin
	unit.set_process(false)
	return unit


func _run(units: Array, seconds: float, until: Callable) -> float:
	var t: float = 0.0
	while t < seconds:
		for unit: Unit in units:
			unit._process(0.05)
		t += 0.05
		if until.call():
			return t
	return -1.0


## A pocket `distance` cells from the shaft bottom on the miners' own level.
func _pocket(distance: int) -> Vector2i:
	for side in [-1, 1]:
		var at := _ladder + Vector2i(side * distance, 0)
		var sealed: bool = true
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				sealed = sealed and _grid.is_solid(at + Vector2i(dx, dy))
		if sealed:
			_dig(at)
			return at
	return Vector2i(-9999, -9999)


func test_far_miner_still_finds_its_shaft() -> void:
	var unit: Unit = _miner(_ladder)
	unit.global_position += Vector2(45 * GridWorld.CELL_SIZE, 0)
	assert_not_null(unit._nearest_friendly_mine_entry(), "any distance: 31 cells used to be the limit")


func test_trapped_full_miner_calls_and_digs_out() -> void:
	watch_signals(_grid)
	var unit: Unit = _miner(_pocket(5), 20)
	assert_gt(_run([unit], 3.0, func() -> bool: return unit.trapped), 0.0, "it calls for help")
	assert_signal_emitted(_grid, "miner_trapped")
	var ghosted := false
	var t: float = 0.0
	while t < 90.0 and unit.trapped:
		unit._process(0.05)
		t += 0.05
		ghosted = ghosted or _grid.is_solid(_grid.world_to_grid(unit.global_position))
	assert_false(ghosted, "never walks through rock")
	assert_false(unit.trapped, "it digs its way to the ladder")
	assert_signal_emitted(_grid, "miner_freed")
	assert_gt(_run([unit], 30.0, func() -> bool: return not unit.is_underground), 0.0, "then it goes home")
	assert_eq(unit.carried_coin, 20, "with its gold")


func test_free_miner_digs_in_from_the_other_side() -> void:
	var trapped: Unit = _miner(_pocket(9), 20)
	_run([trapped], 3.0, func() -> bool: return trapped.trapped)
	var helper: Unit = _miner(_ladder)
	var full: Unit = _miner(_ladder, 20)
	for unit in [helper, full]:
		unit._process(0.05)
	assert_eq(helper.rescuing, trapped)
	assert_eq(helper._state, Unit.State.MINE)
	assert_null(full.rescuing, "a full miner brings its gold home first")
	trapped.shelter_in_place = true  # only the helper digs
	assert_gt(_run([helper], 200.0, func() -> bool: return not trapped.trapped), 0.0, "the helper alone opens the way")


func test_two_helpers_are_enough() -> void:
	var trapped: Unit = _miner(_pocket(12), 20)
	_run([trapped], 3.0, func() -> bool: return trapped.trapped)
	var helping: int = 0
	for i in range(5):
		var unit: Unit = _miner(_ladder)
		unit._process(0.05)
		helping += int(unit.rescuing == trapped)
	assert_eq(helping, MineRescue.MAX_HELPERS, "the rest keep digging gold")


func test_rubble_is_waited_out() -> void:
	var at: Vector2i = _pocket(15)
	for dir: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		_grid.get_cell(at + dir).type = GridWorld.CellType.SOLID_ROCK
	var unit: Unit = _miner(at, 20)
	_run([unit], 5.0, func() -> bool: return false)
	assert_true(unit.trapped)
	assert_eq(unit._state, Unit.State.IDLE, "nothing to dig yet")
	_grid.get_cell(at + Vector2i.RIGHT).type = GridWorld.CellType.DIRT
	assert_gt(_run([unit], 3.0, func() -> bool: return unit._state == Unit.State.MINE), 0.0, "digs as soon as the rubble settles")


func test_a_helper_that_fills_up_makes_room_for_another() -> void:
	var trapped: Unit = _miner(_pocket(9), 20)
	_run([trapped], 3.0, func() -> bool: return trapped.trapped)
	var helper: Unit = _miner(_ladder)
	helper._process(0.05)
	assert_eq(helper.rescuing, trapped, "precondition")
	helper.carried_coin = helper.data.carry_capacity
	_run([helper], 5.0, func() -> bool: return helper.rescuing == null)
	assert_null(helper.rescuing)


func test_the_ai_commander_leaves_trapped_miners_and_helpers_alone() -> void:
	var trapped: Unit = _miner(_pocket(9), 20)
	_run([trapped], 3.0, func() -> bool: return trapped.trapped)
	var helper: Unit = _miner(_ladder)
	helper.rescuing = trapped
	var ai: AIController = _main.get_node("AIController")
	var team := ai.team
	ai.team = PLAYER
	ai._run_mining()
	ai.team = team
	assert_eq(trapped._state, Unit.State.IDLE, "no order to walk home through rock")
	assert_eq(helper._state, Unit.State.IDLE, "no order to dig gold instead")


## The enemy's shaft leads to the surface, but a miner down there may not walk
## home over it: it would still count as underground, out of everyone's reach.
func test_no_route_from_tunnel_to_tunnel_over_the_surface() -> void:
	var enemy_shaft := Vector2.INF
	for entry in get_tree().get_nodes_in_group("mine_entries"):
		if entry.team != PLAYER:
			enemy_shaft = entry.get_ladder_bottom()
	var unit: Unit = _miner(_grid.world_to_grid(enemy_shaft))
	var home: Vector2 = _grid.grid_to_world(_ladder)
	assert_gt(_grid.find_path(unit.global_position, home, PLAYER).size(), 0, "precondition: the open map does connect the shafts")
	assert_eq(unit._navigation.route_to(home).size(), 0)
	assert_false(unit._mining.rescue.can_reach_ladder())


# ─── Looking for the next cell ───

## The outward search must find what checking every cell of the side finds.
func test_the_survey_matches_a_full_search() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in range(60):
		_dig(Vector2i(rng.randi_range(GridWorld.X_MIN + 1, -3), rng.randi_range(1, 14)))
	var ores: Array = _grid._cells.keys().filter(func(at: Vector2i) -> bool:
		return at.x < -2 and _grid.get_cell(at).type == GridWorld.CellType.ORE)
	for round_no in range(12):
		var unit: Unit = _miner(Vector2i(rng.randi_range(GridWorld.X_MIN + 1, -3), rng.randi_range(1, 14)))
		unit.data.miner_level = 1 + round_no % 3
		if round_no >= 4:  # the first rounds know of no ore at all
			_grid.get_cell(ores[rng.randi() % ores.size()]).sonar_revealed[PLAYER] = true
		var here: Vector2i = _grid.world_to_grid(unit.global_position)
		var gold: float = INF
		var faces: Array[float] = []
		for x in range(GridWorld.X_MIN, -1):
			for y in range(1, GridWorld.Y_MAX + 1):
				var at := Vector2i(x, y)
				var cell: GridWorld.Cell = _grid.get_cell(at)
				if cell == null or not GridMining._is_diggable_type(cell.type) \
						or not unit._mining._can_dig(at, cell, unit.get_effective_miner_level(), unit.get_instance_id()):
					continue
				if cell.type != GridWorld.CellType.DIRT and (cell.hp < cell.max_hp or cell.sonar_revealed.get(PLAYER, false)) and not GridMining.is_depleted(cell):
					gold = minf(gold, here.distance_to(at))
				else:
					faces.append(here.distance_to(at))
		faces.sort()
		var found: Dictionary = unit._mining._survey()
		assert_eq(here.distance_to(found.gold) if found.gold != UnitMining.NO_CELL else INF, gold, "round %d: nearest known ore" % round_no)
		assert_eq(found.blind.map(func(at: Vector2i) -> float: return here.distance_to(at)), faces.slice(0, found.blind.size()), "round %d: nearest faces" % round_no)
		assert_eq(found.blind.size(), mini(UnitMining._BLIND_CHOICES, faces.size()))
