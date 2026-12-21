extends GutTest

# Treasure caves (GridCaves) + the underground atmosphere hooks: mirrored
# seeded placement, sealed-until-breached interiors, treasure reveal to the
# breaking team, the cave_opened signal, the presentation dressing
# (CaveDetail3D), the cave-in tremor, and the depth-hum volume curve.

const PLAYER: int = 0
const ENEMY: int = 1
const SEED: int = 4242

var _main: Node
var _grid: GridWorld


func before_all() -> void:
	GameManager.set_map_seed(SEED)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_grid = _main.get_node("World/GridWorld")
	_grid.set_dynamic_events_enabled(false)
	await wait_seconds(0.3)


func after_all() -> void:
	_main.free()
	GameManager.clear_map_seed()
	AudioManager.set_cave_depth(-1.0)


func _caves(team: int) -> Array:
	return _grid._caves.caves.filter(func(c: Dictionary) -> bool: return c.team == team)


func _sealed_cave(team: int) -> Dictionary:
	for c in _caves(team):
		if not c.opened:
			return c
	return {}


func test_two_or_three_caves_per_side_mirrored() -> void:
	var mine: Array = _caves(PLAYER)
	var theirs: Array = _caves(ENEMY)
	assert_between(mine.size(), Constants.CAVE_COUNT_MIN, Constants.CAVE_COUNT_MAX, "2-3 caves per side")
	assert_eq(mine.size(), theirs.size(), "both sides get the same number")
	for i in range(mine.size()):
		var a: Dictionary = mine[i]
		var b: Dictionary = theirs[i]
		assert_lt(a.center.x, 0, "player caves sit on the player half")
		assert_eq(b.center, Vector2i(-a.center.x, a.center.y), "enemy cave mirrors the player's")
		assert_eq(a.kind, b.kind, "mirrored caves hold the same treasure kind")
		assert_eq(a.treasure.size(), b.treasure.size(), "same treasure count")
		for j in range(a.treasure.size()):
			var ca: GridWorld.Cell = _grid.get_cell(a.treasure[j])
			var cb: GridWorld.Cell = _grid.get_cell(b.treasure[j])
			assert_eq(ca.coin_value, cb.coin_value, "mirrored treasure is worth the same")


func test_caves_keep_clear_of_the_wall_and_shaft() -> void:
	var mine_x: int = (_main.get("map_definition") as MapDefinition).player_mine_cell.x
	for cave in _grid._caves.caves:
		for pos: Vector2i in cave.cells + cave.treasure:
			assert_gte(absi(pos.x), Constants.CAVE_WALL_CLEARANCE, "cave cells stay off the central wall")
			if pos.y <= Constants.CAVE_SHAFT_CLEAR_DEPTH:
				assert_gt(absi(absi(pos.x) - absi(mine_x)), 0, "caves never cut the shaft column")


func test_sealed_caves_look_like_plain_rock() -> void:
	var cave := _sealed_cave(PLAYER)
	assert_false(cave.is_empty())
	for pos: Vector2i in cave.cells:
		var cell: GridWorld.Cell = _grid.get_cell(pos)
		assert_not_null(cell, "sealed interior is solid")
		assert_eq(cell.type, GridWorld.CellType.DIRT, "sealed interior is ordinary dirt")
		assert_true(_grid.is_solid(pos))
	for pos: Vector2i in cave.treasure:
		var cell: GridWorld.Cell = _grid.get_cell(pos)
		assert_eq(cell.type, GridWorld.CellType.ORE)
		assert_ne(cell.treasure, GridCaves.Treasure.NONE, "treasure tiles are flagged")
		assert_false(cell.sonar_revealed.get(PLAYER, false), "treasure starts unknown")
		assert_false(CaveDetail3D.is_shown_treasure(_grid, pos), "sealed treasure never renders as gems")
		var deep: bool = cell.layer >= Constants.CAVE_GEM_MIN_LAYER
		assert_eq(cell.treasure, GridCaves.Treasure.GEM if deep else GridCaves.Treasure.CACHE)


func test_same_seed_rebuilds_the_same_caves() -> void:
	var before: Array = []
	for c in _grid._caves.caves:
		before.append([c.center, c.cells.size(), c.treasure.size()])
	var other := GridCaves.new(_grid)
	var saved_cells: Dictionary = _grid._cells.duplicate()
	other.generate((_main.get("map_definition") as MapDefinition).player_mine_cell.x)
	var after: Array = []
	for c in other.caves:
		after.append([c.center, c.cells.size(), c.treasure.size()])
	_grid._cells = saved_cells
	assert_eq(after, before, "cave layout is a pure function of the map seed")


func test_digging_beside_a_cave_opens_it_for_that_team() -> void:
	var cave := _sealed_cave(ENEMY)
	assert_false(cave.is_empty())
	watch_signals(_grid)
	var breach: Vector2i = cave.cells[0]
	# No units nearby: the side that owns the cave is credited.
	_grid._cells.erase(breach)
	_grid.cell_mined.emit(breach)
	assert_true(cave.opened, "mining an interior cell opens the cave")
	assert_eq(cave.opened_by, ENEMY)
	assert_signal_emitted(_grid, "cave_opened")
	for pos: Vector2i in cave.cells:
		assert_false(_grid.has_cell(pos), "the interior hollows out")
		assert_false(_grid.is_solid(pos))
	for pos: Vector2i in cave.treasure:
		var cell: GridWorld.Cell = _grid.get_cell(pos)
		assert_true(cell.sonar_revealed.get(ENEMY, false), "treasure is known to the breaker")
		assert_false(cell.sonar_revealed.get(PLAYER, false), "...and only to the breaker")
		assert_true(CaveDetail3D.is_shown_treasure(_grid, pos))


func test_cave_dressing_draws_gems_fungus_and_dripstones() -> void:
	var cave := _sealed_cave(PLAYER)
	assert_false(cave.is_empty())
	_grid._caves.open_cave(cave.id, PLAYER)
	var detail := CaveDetail3D.new(_grid, 0)
	for pos: Vector2i in cave.treasure:
		detail.add_cell(pos, _grid.get_cell(pos), 0.0, 0.0)
	var gems: int = detail.gem_xf.size() + detail.cache_xf.size()
	assert_gte(gems, cave.treasure.size() * 4, "every treasure tile sprouts a gem cluster")
	# Rock walls around an opened cave are thick with fungus and stalactites.
	var walls := 0
	for pos: Vector2i in cave.cells:
		for off in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var n: Vector2i = pos + off
			var cell: GridWorld.Cell = _grid.get_cell(n)
			if cell != null and cell.type == GridWorld.CellType.DIRT:
				detail.add_cell(n, cell, 0.0, 0.0)
				walls += 1
		detail.add_cave_floor(pos, 0.0, 0.0)
	assert_gt(walls, 0)
	assert_gt(detail.fungus_xf.size(), 0, "opened caves glow with fungus")
	assert_gt(detail.drip_xf.size(), 0, "opened caves grow dripstones")


func test_unwarned_cave_in_rumbles_first() -> void:
	var events: GridEvents = _grid._events
	watch_signals(_grid)
	events._start_cavein_tremor()
	assert_signal_emitted(_grid, "cave_in_tremor")
	assert_signal_not_emitted(_grid, "cave_in_occurred", "the rock waits out the tremor")
	assert_almost_eq(events._cavein_tremor_left, Constants.CAVEIN_TREMOR_SEC, 0.001)
	events._process_events(Constants.CAVEIN_TREMOR_SEC + 0.05)
	assert_signal_emitted(_grid, "cave_in_occurred", "then the cave-in drops")
	events._cavein_restore_left = 0.0
	events._restore_cave_in()


func test_depth_hum_swells_with_depth_and_stays_silent_above() -> void:
	AudioManager.set_cave_depth(-1.0)
	assert_eq(AudioManager.get_hum_target_db(), -60.0, "no hum on the surface")
	AudioManager.set_cave_depth(0.0)
	var shallow: float = AudioManager.get_hum_target_db()
	AudioManager.set_cave_depth(1.0)
	var deep: float = AudioManager.get_hum_target_db()
	assert_gt(shallow, -60.0, "the hum starts underground")
	assert_gt(deep, shallow, "deeper is louder")
	AudioManager.set_cave_depth(-1.0)
