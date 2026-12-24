extends GutTest

# Mountain valley: the wide board is a 141x32 surface band whose back and
# sides are cut by a seeded, irregular mountain outline (ValleyMask), and each
# side's HQ + mine entrance can be rolled at random from the map seed
# (MapDefinition.randomized, on for real matches via the main menu).

const DEFAULT_MAP: MapDefinition = preload("res://scripts/resources/maps/default.tres")
const MAIN_SCENE: PackedScene = preload("res://scenes/main.tscn")

var _main: Node = null


func after_each() -> void:
	if _main != null and is_instance_valid(_main):
		_main.free()
	_main = null
	GameManager.set_random_layout_request(false)
	GameManager.clear_map_seed()
	GridWorld.apply_world_profile(DEFAULT_MAP)


func _boot(seed_value: int, random_layout: bool) -> GridWorld:
	GameManager.set_map_seed(seed_value)
	GameManager.set_random_layout_request(random_layout)
	_main = MAIN_SCENE.instantiate()
	get_tree().root.add_child(_main)
	return _main.get_node("World/GridWorld") as GridWorld


# ─── ValleyMask ───

func test_mask_is_irregular_and_deterministic() -> void:
	var a := ValleyMask.build(1234, -70, 70, -31)
	var b := ValleyMask.build(1234, -70, 70, -31)
	assert_eq(a, b, "same seed, same outline")
	assert_ne(a, ValleyMask.build(99, -70, 70, -31), "another seed, another outline")
	var depths := {}
	for x in range(-63, 64):
		var depth := 0
		while a.has(Vector2i(x, -31 + depth)):
			depth += 1
		assert_between(depth, ValleyMask.REAR_MIN, ValleyMask.CORNER_ROWS, "every column has back mountains")
		depths[depth] = true
	assert_gt(depths.size(), 2, "the back edge is not a straight line")
	for y in range(-31, 1):
		assert_true(a.has(Vector2i(-70, y)) and a.has(Vector2i(70, y)), "both sides are mountain at row %d" % y)
	for x in range(-63, 64):
		assert_false(a.has(Vector2i(x, 0)), "the front row stays open at x=%d" % x)


func test_mask_skips_the_legacy_band() -> void:
	assert_true(ValleyMask.build(5, -40, 40, 0).is_empty())


# ─── Grid ───

func test_wide_board_bounds_and_mountain_cells() -> void:
	var grid := _boot(4242, false)
	assert_eq(GridWorld.X_MIN, -70)
	assert_eq(GridWorld.X_MAX, 70)
	assert_eq(GridWorld.SURFACE_TOP, -31)
	assert_false(grid.mountain_cells.is_empty(), "the valley has a mountain outline")
	for pos: Vector2i in grid.mountain_cells:
		assert_false(grid.is_walkable(pos), "mountain %s is not walkable" % pos)
		var cell: GridWorld.Cell = grid.get_cell(pos)
		assert_true(cell != null and cell.is_wall, "mountain %s is a wall cell" % pos)


func test_fixed_layout_stays_clear_of_mountains() -> void:
	var grid := _boot(4242, false)
	var map: MapDefinition = _main.get("map_definition")
	assert_eq(map.player_building_cell, Vector2i(-60, -13))
	_assert_layout_clear(grid, map)


func test_random_layout_varies_and_stays_in_the_valley() -> void:
	var seen := {}
	var mine_sides := {}
	for seed_value in [11, 222, 3333, 44444, 555555, 6, 77, 888]:
		var grid := _boot(seed_value, true)
		var map: MapDefinition = _main.get("map_definition")
		seen[map.player_building_cell] = true
		mine_sides[signi(map.player_mine_cell.x - map.player_building_cell.x)] = true
		assert_lt(map.player_building_cell.x, 0, "player HQ on the west side")
		assert_gt(map.enemy_building_cell.x, 0, "enemy HQ on the east side")
		assert_lt(map.player_mine_cell.x, 0, "player mine on the west side")
		assert_gt(map.enemy_mine_cell.x, 0, "enemy mine on the east side")
		var mine_dist := Vector2(map.player_mine_cell).distance_to(Vector2(map.player_building_cell) + Vector2(0, -3))
		assert_between(mine_dist, MapDefinition.MINE_DIST_MIN - 1.0, MapDefinition.MINE_DIST_MAX + 1.0, "mine near its HQ")
		_assert_layout_clear(grid, map)
		var path := grid.find_path(grid.grid_to_world(map.player_mine_cell), grid.grid_to_world(map.enemy_mine_cell))
		assert_false(path.is_empty(), "seed %d: the two mines connect across the valley" % seed_value)
		_main.free()
		_main = null
	assert_gt(seen.size(), 2, "HQ placement changes between seeds")
	assert_eq(mine_sides.size(), 2, "the mine is not always in front of the HQ")


func test_random_layout_replays_for_a_pinned_seed() -> void:
	var a := DEFAULT_MAP.randomized(77)
	var b := DEFAULT_MAP.randomized(77)
	assert_eq(a.player_building_cell, b.player_building_cell)
	assert_eq(a.enemy_mine_cell, b.enemy_mine_cell)
	assert_eq(DEFAULT_MAP.player_building_cell, Vector2i(-60, -13), "the authored resource is untouched")


func _assert_layout_clear(grid: GridWorld, map: MapDefinition) -> void:
	for base in [map.player_building_cell, map.enemy_building_cell]:
		for x in range(base.x - 4, base.x + 4):
			for y in range(base.y - 6, base.y + 1):
				assert_false(grid.is_mountain(Vector2i(x, y)), "HQ area %s clear of mountains" % Vector2i(x, y))
	for mine in [map.player_mine_cell, map.enemy_mine_cell]:
		assert_false(grid.is_mountain(mine), "mine %s clear of mountains" % mine)
		assert_true(grid.is_walkable(mine), "mine %s walkable" % mine)


# ─── Backdrop ───

func test_backdrop_rises_from_the_valley_edge() -> void:
	var grid := _boot(4242, false)
	var backdrop := Backdrop3D.new()
	add_child_autofree(backdrop)
	backdrop.setup(grid)
	var cw := Backdrop3D.CELL_WORLD
	# Over a valley cell: tucked under the board (terrain y = 0).
	var inside := backdrop.height_at(0.5 * cw, -10.5 * cw)
	assert_lt(inside, 0.0, "under the board inside the valley")
	assert_lt(backdrop.valley_distance(0.5 * cw, -10.5 * cw), 0.0)
	# Two cells out past the west edge: above the fog layer.
	var west := backdrop.height_at(-72.5 * cw, -10.5 * cw)
	assert_gt(west, 0.3, "the west range climbs out of the valley")
	# Far behind the board: tall mountains, but finite.
	var back := backdrop.height_at(20.0, -25.0)
	assert_between(back, 0.3, 6.0, "back range height is sane (%f)" % back)
	# In front of row 0 the ridge stays low.
	var front := backdrop.height_at(0.0, 2.0)
	assert_between(front, -0.1, 0.6, "front ridge stays low (%f)" % front)
	for z in range(-30, 9, 3):
		for x in range(-40, 41, 5):
			var h := backdrop.height_at(float(x), float(z))
			assert_true(is_finite(h) and h > -1.0 and h < 8.0, "height at (%d, %d) = %f" % [x, z, h])


# ─── Mist streams: the snowstorm warning ───

func test_mist_surges_ahead_of_a_storm() -> void:
	assert_eq(Backdrop3D.surge_target(-1.0), 0.0, "no storm scheduled: calm wisps")
	assert_eq(Backdrop3D.surge_target(Backdrop3D.STREAM_LEAD_SEC + 10.0), 0.0, "far off: calm")
	var mid := Backdrop3D.surge_target(Backdrop3D.STREAM_LEAD_SEC * 0.5)
	assert_between(mid, 0.2, 0.8, "halfway through the lead the mist is building")
	assert_eq(Backdrop3D.surge_target(0.0), 1.0, "storm breaking: full surge")
	assert_eq(Backdrop3D.advance_surge(0.2, 0.9, 0.016), 0.9, "rises with the schedule, never late")
	var settled := Backdrop3D.advance_surge(1.0, 0.0, 1.0)
	assert_almost_eq(settled, 1.0 - 1.0 / Backdrop3D.STREAM_SETTLE_SEC, 0.001, "settles slowly after the storm")


func test_eta_counts_down_to_the_storm() -> void:
	WeatherManager.set_weather_events_enabled(false)
	assert_eq(WeatherManager.get_snowstorm_eta(), -1.0, "random weather off: nothing scheduled")
	WeatherManager.set_weather_events_enabled(true)
	assert_gte(WeatherManager.get_snowstorm_eta(), Constants.SNOWSTORM_WARNING_TIME, "a scheduled storm is at least a warning away")


func test_streams_get_the_surge() -> void:
	var grid := _boot(4242, false)
	var backdrop := Backdrop3D.new()
	add_child_autofree(backdrop)
	backdrop.setup(grid)
	assert_gt(backdrop.stream_log.size(), 0)
	backdrop.set_storm_surge(0.7)
	for child in backdrop.get_children():
		if child.name.begins_with("MistStream"):
			assert_almost_eq(float((child as MeshInstance3D).material_override.get_shader_parameter("surge")), 0.7, 0.001)


## Miners' walking time decides the income, so the layout roll must not hand
## one side a mine twice as far away or a longer way down.
func test_random_layouts_give_both_sides_the_same_walk_and_ladder() -> void:
	for layout_seed in range(200):
		var map := DEFAULT_MAP.randomized(layout_seed)
		var player: float = (Vector2(map.player_building_cell) + Vector2(0, -3)).distance_to(Vector2(map.player_mine_cell))
		var enemy: float = (Vector2(map.enemy_building_cell) + Vector2(0, -3)).distance_to(Vector2(map.enemy_mine_cell))
		assert_almost_eq(player, enemy, 1.5, "seed %d" % layout_seed)
		assert_eq(map.player_mine_cell.y, map.enemy_mine_cell.y, "seed %d: same row, same ladder" % layout_seed)
		assert_between(map.enemy_mine_cell.y, map.surface_top() + 1, -1)
