extends GutTest

# GridForest: the choppable, burnable trees on the surface. Generation is
# checked over many seeds and random layouts on a detached grid; behavior on a
# live match.

const PLAYER := GameManager.Team.PLAYER
const DEFAULT_MAP: MapDefinition = preload("res://scripts/resources/maps/default.tres")
const PROJECTILE_SCENE: PackedScene = preload("res://scenes/projectile.tscn")

var _main: Node
var _grid: GridWorld
var _forest: GridForest


func before_all() -> void:
	WeatherManager.set_weather_events_enabled(false)
	WeatherManager.set_volcano_events_enabled(false)
	GameManager.set_map_seed(4242)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	await get_tree().process_frame
	_grid = _main.get_node("World/GridWorld")
	_grid.set_dynamic_events_enabled(false)
	_forest = _grid.forest


func before_each() -> void:
	_forest.generate()


func after_all() -> void:
	GameManager.endless_mode = false
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)
	GameManager.clear_map_seed()
	_main.free()


func _expected_per_side() -> int:
	var total: int = 0
	for grove: Dictionary in Constants.FOREST_GROVES:
		total += int(grove.trees)
	return total


func _outer_tree() -> Vector2i:
	for cell: Vector2i in _forest.trees:
		if _forest.is_exposed(cell):
			return cell
	return GridForest.NO_CELL


func test_every_seed_gives_both_sides_the_same_wood_and_an_open_map() -> void:
	var short_maps: int = 0
	for seed_value in range(1, 41):
		var layout: MapDefinition = DEFAULT_MAP.randomized(seed_value)
		var grid := GridWorld.new()
		grid.map_seed = seed_value
		grid._map_gen._generate_map()
		grid._map_gen._init_astar()
		grid.forest._reserve(layout)
		var open_before: int = grid.forest._count_reachable()
		grid.forest.generate(layout)
		var west: int = grid.forest.wood_on_side(GameManager.Team.PLAYER)
		assert_eq(west, grid.forest.wood_on_side(GameManager.Team.ENEMY), "seed %d: equal wood" % seed_value)
		if west < _expected_per_side() * Constants.FOREST_TREE_WOOD:
			short_maps += 1
		for cell: Vector2i in grid.forest.trees:
			if cell.y > -Constants.FOREST_OPEN_FRONT_ROWS or grid.is_mountain(cell):
				fail_test("seed %d: tree on a bad cell %s" % [seed_value, cell])
		grid.forest._reserve(layout)
		assert_eq(grid.forest._count_reachable(), open_before - grid.forest.trees.size(),
			"seed %d: no ground is cut off" % seed_value)
		grid.free()
	assert_eq(short_maps, 0, "every layout has room for all groves")


func test_same_seed_same_forest() -> void:
	var first: Dictionary = _forest.trees.duplicate()
	_forest.generate()
	assert_eq(_forest.trees, first)


func test_no_forest_on_the_legacy_row() -> void:
	GridWorld.apply_world_profile(load("res://scripts/resources/maps/legacy.tres"))
	var grid := GridWorld.new()
	grid.map_seed = 5
	grid.forest.generate()
	assert_true(grid.forest.trees.is_empty())
	grid.free()
	GridWorld.apply_world_profile(DEFAULT_MAP)


func test_trees_block_walkers_but_not_flyers() -> void:
	var cell := _outer_tree()
	assert_false(_grid.is_walkable(cell))
	var from: Vector2 = _grid.grid_to_world(Vector2i(cell.x, 0))
	var there: Vector2 = _grid.grid_to_world(cell)
	var walk: PackedVector2Array = _grid.find_path(from, there, PLAYER)
	var fly: PackedVector2Array = _grid.find_path(from, there, PLAYER, true)
	assert_ne(_grid.world_to_grid(walk[walk.size() - 1]), cell, "on foot you stop beside the tree")
	assert_eq(_grid.world_to_grid(fly[fly.size() - 1]), cell, "a dragon flies right over it")
	assert_false(_grid.is_walkable(cell), "the query leaves the tree solid")


func test_chopping_empties_and_then_clears_the_tree() -> void:
	var cell := _outer_tree()
	watch_signals(_forest)
	assert_eq(_forest.chop(cell, 30), 30)
	assert_eq(_forest.wood_at(cell), Constants.FOREST_TREE_WOOD - 30)
	assert_eq(_forest.chop(cell, 1000), Constants.FOREST_TREE_WOOD - 30, "never more than it holds")
	assert_false(_forest.has_tree(cell))
	assert_true(_grid.is_walkable(cell), "the cell opens up")
	assert_true(_forest.stumps.has(cell))
	assert_signal_emitted_with_parameters(_forest, "tree_felled", [cell])


func test_fire_costs_wood_and_stops_chopping_meanwhile() -> void:
	var cell := _outer_tree()
	assert_true(_forest.ignite(cell))
	assert_eq(_forest.chop(cell, 10), 0, "nobody chops a burning tree")
	_forest.process(Constants.FOREST_BURN_TIME + 0.1)
	assert_false(_forest.is_burning(cell))
	assert_eq(_forest.wood_at(cell), Constants.FOREST_TREE_WOOD / 2, "half the wood is gone")
	_forest.ignite(cell)
	_forest.process(Constants.FOREST_BURN_TIME + 0.1)
	assert_false(_forest.has_tree(cell), "a second fire takes the rest")


func test_fire_spreads_but_dies_out() -> void:
	_forest._fire_rng.seed = 3
	var cell := GridForest.NO_CELL
	for tree: Vector2i in _forest.trees:
		if not _forest.is_exposed(tree):
			cell = tree  # deep in a grove: neighbours on all sides
			break
	_forest.ignite(cell)
	var most: int = 1
	for i in range(120):
		_forest.process(0.5)
		most = maxi(most, _forest.burning.size())
	assert_gt(most, 1, "it jumps to a neighbour")
	assert_true(_forest.burning.is_empty(), "and burns out")
	assert_gt(_forest.trees.size(), _expected_per_side(), "one flame never takes the whole forest")


func test_a_dragon_flame_lights_the_trees_it_lands_on() -> void:
	var cell := _outer_tree()
	for is_flame: bool in [false, true]:
		var shot: Node2D = PROJECTILE_SCENE.instantiate()
		shot.set("is_fireball", true)
		shot.set("is_dragon_flame", is_flame)
		shot.set("team", PLAYER)
		_main.get_node("Projectiles").add_child(shot)
		shot.global_position = _grid.grid_to_world(cell)
		shot.call("_impact")
		shot.free()
		assert_eq(_forest.is_burning(cell), is_flame, "dragon breath burns wood, a wizard's fireball does not")


func test_only_endless_mode_regrows() -> void:
	var cell := _outer_tree()
	_forest.chop(cell, 1000)
	_forest.process(Constants.FOREST_REGROW_SEC + 1.0)
	assert_false(_forest.has_tree(cell), "a normal match runs out of wood")
	GameManager.endless_mode = true
	_forest.process(Constants.FOREST_REGROW_SEC + 1.0)
	GameManager.endless_mode = false
	assert_eq(_forest.wood_at(cell), Constants.FOREST_TREE_WOOD)
	assert_false(_grid.is_walkable(cell))
