extends GutTest

# "Play as a unit" (PlayerPossession, V): the player takes direct control of
# one of their units. Idle AI is suspended, the movement keys steer it (miners
# dig into rock they walk into), Space strikes the nearest visible enemy, and
# control is released on V/Esc or when the unit dies.

const PLAYER: int = 0
const ENEMY: int = 1

var _main: Node
var _units: Node
var _grid: GridWorld
var _pc: PlayerController


func before_all() -> void:
	seed(12345)
	GameManager.set_map_seed(12345)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_units = _main.get_node("Units")
	_grid = _main.get_node("World/GridWorld")
	_pc = _main.get_node("PlayerController")
	WeatherManager.set_weather_events_enabled(false)
	_grid.set_dynamic_events_enabled(false)


func after_all() -> void:
	WeatherManager.set_weather_events_enabled(true)
	_grid.set_dynamic_events_enabled(true)
	_main.free()
	GameManager.clear_map_seed()


func before_each() -> void:
	GameManager.game_active = true


func after_each() -> void:
	if _pc.possession.is_active():
		_pc.possession.release()
	_pc._select_units([])


func _spawn_unit(kind: String, team: int, pos: Vector2) -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.set("data", load("res://scripts/resources/units/%s.tres" % kind).duplicate(true))
	unit.set("team", team)
	unit.position = pos
	_units.add_child(unit)
	autofree(unit)
	return unit


func _surface_point(cell_x: int) -> Vector2:
	return _grid.grid_to_world(Vector2i(cell_x, 0))


func test_possess_action_is_registered_and_remappable() -> void:
	assert_true(InputMap.has_action(Constants.INPUT_POSSESS_UNIT), "the V action exists")
	var found := false
	for entry in Constants.REMAPPABLE_ACTIONS:
		found = found or entry["action"] == "possess_unit"
	assert_true(found, "it shows up in Settings > Controls")


func test_toggle_possesses_the_selected_unit_and_releases() -> void:
	var sword := _spawn_unit("swordsman", PLAYER, _surface_point(-10))
	_pc._select_units([sword])
	assert_true(_pc.toggle_possession(), "V takes control of the selection")
	assert_eq(_pc.get_possessed_unit(), sword, "the swordsman is possessed")
	assert_true(sword.possessed, "the unit knows it is driven by the player")
	_pc.toggle_possession()
	assert_null(_pc.get_possessed_unit(), "V again hands control back")
	assert_false(sword.possessed, "the unit's AI resumes")


func test_enemy_units_cannot_be_possessed() -> void:
	var enemy := _spawn_unit("swordsman", ENEMY, _surface_point(10))
	assert_false(PlayerPossession.can_possess(enemy), "only the player's own units")
	assert_false(_pc.possession.possess(enemy), "possess() refuses enemies")


func test_steering_moves_the_unit_and_releasing_keys_stops_it() -> void:
	var archer := _spawn_unit("archer", PLAYER, _surface_point(-12))
	_pc.possession.possess(archer)
	var start := archer.global_position
	_pc.possession.steer(Vector2.RIGHT, 0.2)
	assert_eq(archer._state, Unit.State.MOVE, "a held direction issues a move")
	for i in range(30):
		await get_tree().process_frame
		_pc.possession.steer(Vector2.RIGHT, 1.0 / 60.0)
	assert_gt(archer.global_position.x, start.x + 4.0, "the archer walks right")
	_pc.possession.steer(Vector2.ZERO, 0.016)
	assert_ne(archer._state, Unit.State.MOVE, "letting go of the keys stops the unit")


func test_space_strike_attacks_the_nearest_visible_enemy() -> void:
	var sword := _spawn_unit("swordsman", PLAYER, _surface_point(-8))
	var enemy := _spawn_unit("swordsman", ENEMY, _surface_point(-8) + Vector2(24, 0))
	await get_tree().process_frame
	_grid.set_reveal_all(GameManager.Team.PLAYER, true)
	_pc.possession.possess(sword)
	assert_true(_pc.possession.strike(), "Space finds a target in reach")
	assert_eq(sword._target_unit, enemy, "the possessed swordsman attacks the enemy")
	_grid.set_reveal_all(GameManager.Team.PLAYER, false)


func test_possessed_miner_skips_idle_ai_and_digs_into_rock() -> void:
	# Carve an open pocket in the player's half with solid rock to its right.
	var spot := Vector2i(-9999, -9999)
	for x in range(-30, -5):
		var here := Vector2i(x, 2)
		if _grid.has_cell(here) and _grid.is_solid(here + Vector2i.RIGHT):
			_grid.get_cell(here).type = GridWorld.CellType.EMPTY
			_grid.get_cell(here).hp = 0
			_grid._astar.set_point_solid(here, false)
			spot = here
			break
	assert_ne(spot.x, -9999, "found rock to dig beside an open pocket")
	var miner := _spawn_unit("miner", PLAYER, _grid.grid_to_world(spot))
	miner.is_underground = true
	_pc.possession.possess(miner)
	for i in range(20):
		await get_tree().process_frame
	assert_eq(miner._state, Unit.State.IDLE, "a possessed miner does not wander off to mine on its own")
	_pc.possession.steer(Vector2.RIGHT, 0.2)
	assert_eq(miner._state, Unit.State.MINE, "walking into rock digs it")
	assert_eq(miner._target_cell, spot + Vector2i.RIGHT, "the rock in front is the dig target")


func test_possessed_pigeon_flies_where_steered() -> void:
	var pigeon := _spawn_unit("pigeon", PLAYER, _surface_point(-5))
	await get_tree().process_frame
	_pc.possession.possess(pigeon)
	var start := pigeon.global_position
	for i in range(30):
		_pc.possession.steer(Vector2.LEFT, 1.0 / 60.0)
		await get_tree().process_frame
	assert_lt(pigeon.global_position.x, start.x - 4.0, "the pigeon flies left on command instead of patrolling")


func test_death_releases_control() -> void:
	var sword := _spawn_unit("swordsman", PLAYER, _surface_point(-6))
	_pc.possession.possess(sword)
	sword.take_damage(99999)
	await get_tree().process_frame
	_pc.possession.process(0.016)
	assert_false(_pc.possession.is_active(), "a dead unit hands control back")


func test_can_possess_tolerates_freed_and_non_units() -> void:
	var gone := _spawn_unit("swordsman", PLAYER, _surface_point(-4))
	gone.free()
	assert_false(PlayerPossession.can_possess(gone), "a freed unit still in a selection is not possessable")
	assert_false(PlayerPossession.can_possess(null), "null")
	assert_false(PlayerPossession.can_possess(3), "non-objects")
