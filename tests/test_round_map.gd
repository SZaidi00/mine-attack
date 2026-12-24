extends GutTest

# The three-sided map: fair walks on every seed, three equal mines, walls that
# fall one at a time, and nothing that leads from one layer to the other
# except the ladders. (Rolling a map takes about a tenth of a second; the full
# 200-seed check is tools/round_map_check.tscn.)

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY
const THIRD := GameManager.Team.THIRD
const FAIR := 0.05
const Check := preload("res://tools/round_map_check.gd")

var _map: RoundMap
var _grid: GridWorld


func before_all() -> void:
	_map = RoundMap.roll(11)
	_grid = Check.build_grid(_map, 11)


func after_all() -> void:
	_grid.free()
	GridWorld.apply_world_profile(null)


func test_every_side_walks_the_same_distances() -> void:
	for map_seed in range(100, 112):
		var map: RoundMap = RoundMap.roll(map_seed)
		var grid: GridWorld = Check.build_grid(map, map_seed)
		var marches: Array[float] = []
		var to_mine: Array[float] = []
		for a in map.sides():
			for b in map.sides():
				if a != b:
					marches.append(Check.walk(grid, map.gate_cell(a), map._nearest_wall(b, map.gate_cell(a))))
			to_mine.append(Check.walk(grid, map.gate_cell(a), map.mine_cell(a)))
		assert_lt(marches.max(), INF, "seed %d: every keep reaches both others" % map_seed)
		assert_lt(Check.spread_of(marches), FAIR, "seed %d: keep to keep" % map_seed)
		assert_lt(Check.spread_of(to_mine), FAIR, "seed %d: keep to mine" % map_seed)
		assert_lt(map.spread.trees, FAIR, "seed %d: keep to trees" % map_seed)
		grid.free()
	GridWorld.apply_world_profile(_map)


func test_a_seed_always_gives_the_same_map() -> void:
	var again: RoundMap = RoundMap.roll(11)
	assert_eq(again.keeps, _map.keeps)
	assert_eq(again.mines, _map.mines)
	assert_eq(again.mine_slots, _map.mine_slots)
	assert_eq(again.planted_trees(), _map.planted_trees())
	assert_ne(RoundMap.roll(12).keeps, _map.keeps)


func test_every_side_gets_the_same_trees() -> void:
	for kind: String in _map.groves:
		var sizes: Array = _map.groves[kind].map(func(cells: Array) -> int: return cells.size())
		assert_eq(sizes.size(), 3, kind)
		assert_eq(sizes.min(), sizes.max(), kind)
		assert_gt(sizes.min(), 0, kind)
	assert_eq(_grid.forest.trees.size(), _map.planted_trees().size(), "all of them stand")
	for team in _map.sides():
		for cell: Vector2i in _map.groves.home[team]:
			assert_eq(_map.ground_owner(cell), team, "a home grove stands at home")


func test_the_mines_hold_the_same_gold() -> void:
	var gold: Dictionary = {}
	var tiles: Dictionary = {}
	for pos: Vector2i in _grid._cells:
		var owner: int = _map.mine_owner(pos)
		if owner != MapDefinition.NOBODY:
			gold[owner] = gold.get(owner, 0) + _grid._cells[pos].coin_value
			tiles[owner] = tiles.get(owner, 0) + 1
	assert_eq(gold.size(), 3)
	assert_gt(gold[PLAYER], 0)
	assert_eq(gold.values().min(), gold.values().max(), "gold")
	assert_eq(tiles.values().min(), tiles.values().max(), "tiles to dig")
	for team in _map.sides():
		assert_gt(_grid._caves.cave_count(team), 0, "treasure caves")


func test_the_crater_holds_gold_for_everyone() -> void:
	var gold: Array[Vector2i] = _map.surface_gold()
	assert_eq(gold.size(), 3 * Constants.ROUND_CRATER_GOLD)
	for rock in gold:
		assert_lt((rock - _map.crater).length(), Constants.ROUND_CRATER_RADIUS + 1.0)
		assert_eq(_grid.get_cell(rock).coin_value, Constants.ROUND_CRATER_GOLD_COIN)
		assert_true(_grid.is_solid(rock))
		for team in _map.sides():
			assert_true(_grid.is_ore_revealed(rock, team), "lies in the open")
	assert_lt(Check.spread_of(Check.to_gold(_grid, _map)), FAIR, "on average equally far from every keep")


func test_each_wall_joins_only_its_two_mines() -> void:
	var grid: GridWorld = Check.build_grid(_map, 11)
	assert_eq(grid.mine_walls.size(), 3)
	for team in _map.sides():
		assert_true(grid.is_mine_sealed(team))
		assert_eq(grid.mine_walls.filter(func(w: MineWall) -> bool: return team in w.teams).size(), 2,
			"every mine has two ways in")
	var wall: MineWall = grid.mine_walls[2]
	assert_eq(wall.cells.size(), 2 * 3 * GridWorld.Y_MAX, "the ring tunnel has a plug at both ends")
	var a: int = wall.teams[0]
	var b: int = wall.teams[1]
	var c: int = [PLAYER, ENEMY, THIRD].filter(func(t: int) -> bool: return not t in wall.teams)[0]
	watch_signals(grid)
	grid.damage_cell(wall.cells[0], wall.max_hp, 1)
	assert_signal_emit_count(grid, "wall_breached", 1)
	assert_true(grid.are_mines_joined(a, b))
	assert_false(grid.are_mines_joined(a, c))
	assert_true(grid.is_mine_sealed(c))
	grid.damage_cell(grid.mine_walls[0].cells[0], grid.mine_walls[0].max_hp, 1)
	assert_true(grid.are_mines_joined(b, c), "by way of the third mine")
	assert_true(grid.are_mines_joined(c, a))
	grid.free()


func test_the_ring_tunnel_joins_the_outer_mines() -> void:
	var grid: GridWorld = Check.build_grid(_map, 11)
	var west := Vector2i(RoundMap.mine_span(0).x, 10)
	var east := Vector2i(RoundMap.mine_span(2).y, 10)
	for cell: Vector2i in [west, east]:
		grid._cells.erase(cell)
		grid._astar.set_point_solid(cell, false)
	assert_eq(Check.walk(grid, west, east), INF, "plugged at the start")
	grid.damage_cell(grid.mine_walls[2].cells[0], 1000000, 1)
	assert_lt(Check.walk(grid, west, east), 200.0, "open once the plugs fall")
	grid.free()


func test_only_ladders_join_the_layers() -> void:
	for team in _map.sides():
		var foot := Vector2i(_map.shaft_column(team), 5)
		assert_eq(_map.mine_owner(foot), team, "each entrance leads to its own mine")
		assert_true(_grid.is_walkable(foot))
		assert_eq(Check.walk(_grid, _map.mine_cell(team), foot), INF)


func test_ground_belongs_to_the_nearest_keep() -> void:
	for team in _map.sides():
		assert_eq(_map.ground_owner(_map.gate_cell(team)), team)
		assert_eq(_map.ground_owner(_map.mine_cell(team)), team)
		assert_true(_map.may_build_at(team, _map.gate_cell(team)))
		for rival in _map.sides():
			if rival != team:
				assert_false(_map.may_build_at(rival, _map.gate_cell(team)))
				assert_gt(_map.march_direction(team, rival).dot(-_map.home_direction(team)), 0.5, "marches lead inward")
	assert_false(_map.may_build_at(PLAYER, _map.crater), "nobody builds in the crater")


func test_front_lines_stand_on_open_ground() -> void:
	for team in _map.sides():
		for along: float in [0.0, 0.5, 1.0]:
			var post: Vector2i = _grid.nearest_walkable_cell(_map.front_line(team, 0.55, along), 6)
			assert_true(_grid.is_walkable(post))
			assert_eq(_map.ground_owner(post), team, "pickets stay at home")
			for rival in _map.sides():
				if rival != team:
					var muster: Vector2i = _grid.nearest_walkable_cell(_map.muster_line(team, rival, 8, along), 6)
					assert_true(_grid.is_walkable(muster))
					assert_ne(_map.ground_owner(muster), rival, "waves gather short of the border")


func test_meteors_fall_inside_the_valley() -> void:
	for _i in range(50):
		assert_false(_map.mountains.has(_map.random_surface_cell()))
