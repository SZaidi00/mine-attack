extends GutTest

# Multi-row surface battlefield: the walkable surface is a SURFACE_ROWS-deep
# band (y in [SURFACE_TOP, 0]) instead of a single row. Covers map generation,
# band pathfinding, off-row movement, band placement rules, and full-column
# wall sealing.

const PLAYER: int = 0
const ENEMY: int = 1

var _main: Node
var _grid: Node
var _pc: Node


func before_all() -> void:
	seed(12345)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_grid = _main.get_node("World/GridWorld")
	_pc = _main.get_node("PlayerController")
	await wait_seconds(0.1)


func after_all() -> void:
	_main.free()


func before_each() -> void:
	EconomyManager.add_coin(PLAYER, 5000)
	ResearchManager.reset()
	for tower in get_tree().get_nodes_in_group("towers"):
		tower.free()
	for lantern in get_tree().get_nodes_in_group("lanterns"):
		lantern.free()
	for wall in get_tree().get_nodes_in_group("walls"):
		wall.free()
	for trap in get_tree().get_nodes_in_group("traps"):
		trap.free()
	for pos in _grid._wall_sealed_cells.keys():
		if _grid._astar.is_in_boundsv(pos):
			_grid._astar.set_point_solid(pos, false)
	_grid._wall_sealed_cells.clear()


func _spawn_unit(tres_path: String, team: int, pos: Vector2) -> Node2D:
	var unit: Node2D = load("res://scenes/unit.tscn").instantiate()
	unit.set("data", load(tres_path).duplicate(true))
	unit.set("team", team)
	unit.position = pos
	_main.get_node("Units").add_child(unit)
	autofree(unit)
	return unit


func _finish_construction(structure: Node2D) -> void:
	structure.set("_build_progress", structure.get("build_time"))
	await wait_seconds(0.2)


# ─── Map generation ───

func test_surface_band_is_generated_and_walkable() -> void:
	assert_eq(GridWorld.SURFACE_ROWS, 32, "the valley band is thirty-two rows")
	assert_eq(GridWorld.SURFACE_TOP, -31, "thirty-two rows end at y=-31 above row 0")
	assert_eq(GridWorld.X_MIN, -70, "the valley spans seventy columns left")
	assert_eq(GridWorld.X_MAX, 70, "the valley spans seventy columns right")
	var surface_cells := 0
	for pos: Vector2i in _grid._cells:
		if _grid.is_surface_row(pos.y) and pos.x >= GridWorld.X_MIN and pos.x <= GridWorld.X_MAX:
			surface_cells += 1
	assert_eq(surface_cells, 141 * GridWorld.SURFACE_ROWS, "the full grid width exists on every surface row")
	# The mountain outline eats into the edges; inside it everything walks.
	for pos: Vector2i in _grid._cells:
		if _grid.is_surface_row(pos.y) and pos.x >= GridWorld.X_MIN and pos.x <= GridWorld.X_MAX:
			if _grid.is_mountain(pos):
				assert_false(_grid.is_walkable(pos), "mountain %s blocks" % pos)
	for x in [-40, 0, 40]:
		assert_true(_grid.is_walkable(Vector2i(x, _top_lane(x))), "the valley's top lane is open at x=%d" % x)
	for x in [GridWorld.X_MIN - 1, GridWorld.X_MAX + 1]:
		assert_true(_grid.is_wall(Vector2i(x, 0)), "border wall sits outside playable column x=%d" % x)
	assert_false(_grid.has_cell(Vector2i(-20, GridWorld.SURFACE_TOP - 1)), "no cells generate above the band")
	assert_false(_grid.is_surface_row(1), "y=1 is the mine, not the surface")
	assert_true(_grid.is_surface_row(GridWorld.SURFACE_TOP), "band top row counts as surface")


## The highest open (non-mountain) row of a column — the valley's top lane.
func _top_lane(x: int) -> int:
	var y := GridWorld.SURFACE_TOP
	while _grid.is_mountain(Vector2i(x, y)):
		y += 1
	return y


func test_building_footprint_seals_band_rows() -> void:
	# The base keeps its five-row footprint; the added rows stay open above it.
	var rect := Rect2i()
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.team == PLAYER:
			rect = b.get_footprint_cell_rect()
	assert_gt(rect.size.x, 0, "player building found")
	var solid_count: int = 0
	for x in range(rect.position.x, rect.end.x):
		for y in range(rect.position.y, rect.end.y):
			if _grid._astar.is_point_solid(Vector2i(x, y)):
				solid_count += 1
	assert_gt(solid_count, 0, "footprint cells are A*-solid")
	assert_false(_grid._astar.is_point_solid(Vector2i(rect.position.x, 0)), "row 0 in front of the base stays walkable")


func test_surface_camera_bookmark_is_band_centered() -> void:
	# The bookmark opens on the map's camera start, between the player's HQ
	# and its mine, inside the valley.
	var layout: MapDefinition = _main.get("map_definition")
	assert_almost_eq(_pc._last_surface_cam_pos.y, layout.camera_start.y, 0.001, "surface bookmark starts at the map's camera start")
	var top := GridWorld.SURFACE_TOP * GridWorld.CELL_SIZE
	assert_between(layout.camera_start.y, float(top), 0.0, "the camera start sits inside the surface band")


func test_mine_entries_use_centered_surface_cells() -> void:
	var layout: MapDefinition = _main.get("map_definition")
	assert_not_null(layout, "the main scene owns a map definition")
	var center_row: int = floori((GridWorld.SURFACE_TOP + GridWorld.Y_MIN) * 0.5)
	for entry in get_tree().get_nodes_in_group("mine_entries"):
		var expected: Vector2i = layout.player_mine_cell if entry.team == PLAYER else layout.enemy_mine_cell
		var actual: Vector2i = _grid.world_to_grid(entry.global_position)
		assert_eq(actual, expected, "map-definition cell places the %s mine" % entry.name)
		assert_eq(actual.y, center_row, "mine sits in the middle of the expanded surface band")
		assert_eq(entry.global_position, _grid.grid_to_world(actual), "entry and ladder top use the exact cell center")
		assert_eq(entry.get_ladder_top(), entry.global_position, "ladder starts at the centered entrance")
		assert_almost_eq(entry.get_ladder_bottom().x, entry.global_position.x, 0.001, "shaft stays vertically aligned")
		assert_true(_grid.is_walkable(actual), "centered surface cell remains walkable")


func test_generation_carves_only_layout_shafts() -> void:
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	var grid: GridWorld = scene.get_node("World/GridWorld")
	grid.map_seed = 7
	grid._map_gen._generate_map()
	var layout: MapDefinition = scene.get("map_definition")
	for y in range(1, 7):
		for x in range(GridWorld.X_MIN, GridWorld.X_MAX + 1):
			var is_shaft: bool = x == layout.player_mine_cell.x or x == layout.enemy_mine_cell.x
			assert_eq(not grid.has_cell(Vector2i(x, y)), is_shaft, "only layout shafts are carved at %s" % Vector2i(x, y))
	scene.free()


func test_miner_climbs_down_and_up_from_centered_entry() -> void:
	var layout: MapDefinition = _main.get("map_definition")
	var miner: Node2D = _spawn_unit("res://scripts/resources/units/miner.tres", PLAYER, _grid.grid_to_world(layout.player_mine_cell + Vector2i(0, 2)))
	var entry: Node2D = _main.get_node("World/PlayerMineEntry")
	miner.climb_down_ladder()
	var reached_mine := false
	for i in range(400):
		await wait_seconds(0.05)
		if miner.is_underground:
			reached_mine = true
			break
	assert_true(reached_mine, "miner paths to the centered entrance and descends")
	if not reached_mine:
		return
	miner.climb_up_ladder()
	var reached_surface := false
	for i in range(500):
		await wait_seconds(0.05)
		if not miner.is_underground:
			reached_surface = true
			break
	assert_true(reached_surface, "miner climbs back out through the centered entrance")
	assert_lt(miner.global_position.distance_to(entry.global_position), GridWorld.CELL_SIZE, "round trip returns to the entrance cell")


func test_snow_emitters_cover_the_surface_band() -> void:
	for node_name in ["SnowParticles", "StormSnowParticles"]:
		var emitter: GPUParticles2D = _grid.get_node_or_null(node_name)
		assert_not_null(emitter, "%s exists" % node_name)
		if emitter == null:
			continue
		assert_lt(emitter.position.y, GridWorld.SURFACE_TOP * GridWorld.CELL_SIZE, "%s emits above the top row" % node_name)
		assert_gte(emitter.position.y + emitter.visibility_rect.end.y, GridWorld.CELL_SIZE, "%s visibility reaches the front lane" % node_name)


# ─── Pathfinding ───

func test_find_path_uses_the_band() -> void:
	# The base footprint blocks the direct line; either the front lane or the
	# added lanes above the base are valid detours.
	var base_x: int = _main.get("map_definition").player_building_cell.x
	var from: Vector2 = _grid.grid_to_world(Vector2i(base_x - 8, -3))
	var to: Vector2 = _grid.grid_to_world(Vector2i(base_x + 8, -3))
	var path: PackedVector2Array = _grid.find_path(from, to, PLAYER)
	assert_gt(path.size(), 0, "a path exists around the base")
	if path.is_empty():
		return
	assert_eq(_grid.world_to_grid(path[path.size() - 1]), Vector2i(base_x + 8, -3), "path reaches the far side of the base")
	var footprint: Rect2i = _main.get_node("World/PlayerBuilding").get_footprint_cell_rect()
	for p in path:
		assert_false(footprint.has_point(_grid.world_to_grid(p)), "path never crosses the solid base footprint")


func test_find_path_above_the_base() -> void:
	var layout: MapDefinition = _main.get("map_definition")
	var base_x: int = layout.player_building_cell.x
	# A lane two rows above the keep's roof.
	var lane: int = layout.player_building_cell.y - 7
	var path: PackedVector2Array = _grid.find_path(_grid.grid_to_world(Vector2i(base_x - 5, lane)), _grid.grid_to_world(Vector2i(base_x + 8, lane)), PLAYER)
	assert_gt(path.size(), 0, "the lane above the base connects across it")
	for p in path:
		assert_lt(_grid.world_to_grid(p).y, layout.player_building_cell.y - 5, "above-base route stays above the keep")


func test_find_path_off_row_destination() -> void:
	var path: PackedVector2Array = _grid.find_path(_grid.grid_to_world(Vector2i(-20, 0)), _grid.grid_to_world(Vector2i(-14, -4)), PLAYER)
	assert_gt(path.size(), 0, "paths reach band rows above row 0")
	assert_eq(_grid.world_to_grid(path[path.size() - 1]), Vector2i(-14, -4), "path ends at the band cell")


func test_underground_path_cannot_cross_the_band() -> void:
	# The only route between the two mine shafts would be up and across the
	# surface band (the central wall blocks underground). Band sealing must
	# keep that impossible for crawlers.
	var layout: MapDefinition = _main.get("map_definition")
	var from: Vector2 = _grid.grid_to_world(layout.player_mine_cell + Vector2i(0, 8))
	var to: Vector2 = _grid.grid_to_world(layout.enemy_mine_cell + Vector2i(0, 8))
	var path: PackedVector2Array = _grid.find_path_underground(from, to, ENEMY)
	assert_eq(path.size(), 0, "no underground route crosses the surface band")


# ─── Movement ───

func test_unit_moves_off_row_zero() -> void:
	var unit: Node2D = _spawn_unit("res://scripts/resources/units/swordsman.tres", PLAYER, _grid.grid_to_world(Vector2i(-20, 0)))
	await wait_seconds(0.1)
	unit.move_to(_grid.grid_to_world(Vector2i(-14, -4)))
	await wait_seconds(4.0)
	assert_lt(unit.global_position.y, -32.0, "the unit left row 0 for the upper band")
	assert_lt(unit.global_position.distance_to(_grid.grid_to_world(Vector2i(-14, -4))), GridWorld.CELL_SIZE, "reached the band destination")


func test_unit_moves_to_the_top_row() -> void:
	var unit: Node2D = _spawn_unit("res://scripts/resources/units/swordsman.tres", PLAYER, _grid.grid_to_world(Vector2i(-20, 0)))
	await wait_seconds(0.1)
	var destination: Vector2 = _grid.grid_to_world(Vector2i(-14, _top_lane(-14)))
	unit.move_to(destination)
	for i in range(80):
		await wait_seconds(0.25)
		if unit.global_position.distance_to(destination) < GridWorld.CELL_SIZE:
			break
	assert_lt(unit.global_position.distance_to(destination), GridWorld.CELL_SIZE, "the unit reaches the new top lane")


func test_units_fight_on_the_top_row() -> void:
	for unit in get_tree().get_nodes_in_group("units"):
		unit.free()
	_grid.set_reveal_all(PLAYER, true)
	_grid.set_reveal_all(ENEMY, true)
	var attacker: Node2D = _spawn_unit("res://scripts/resources/units/swordsman.tres", PLAYER, _grid.grid_to_world(Vector2i(-19, _top_lane(-19))))
	var target: Node2D = _spawn_unit("res://scripts/resources/units/swordsman.tres", ENEMY, attacker.position + Vector2(16.0, 0.0))
	target.stop()
	target.set_process(false)
	attacker.attack_unit(target)
	assert_eq(attacker._target_unit, target, "explicit attack order is accepted on the top row")
	await wait_seconds(1.5)
	assert_lt(target.hp, target.data.max_hp, "surface combat reaches the added top lane")
	_grid.set_reveal_all(PLAYER, false)
	_grid.set_reveal_all(ENEMY, false)


func test_walkable_point_covers_the_band() -> void:
	var unit: Node2D = _spawn_unit("res://scripts/resources/units/swordsman.tres", PLAYER, _grid.grid_to_world(Vector2i(-20, 0)))
	assert_true(unit._is_walkable_point(_grid.grid_to_world(Vector2i(-18, _top_lane(-18)))), "band top row is walkable for steering")
	assert_false(unit._is_walkable_point(_grid.grid_to_world(Vector2i(-18, GridWorld.SURFACE_TOP - 1))), "above the band is not walkable")
	assert_false(unit._is_walkable_point(_grid.grid_to_world(Vector2i(-18, 3))), "undug dirt is not walkable")


# ─── Placement ───

func test_tower_places_on_band_rows() -> void:
	assert_true(_pc.try_place_structure("tower", _grid.grid_to_world(Vector2i(-12, _top_lane(-12)))), "tower on the top row")
	assert_false(_pc.try_place_structure("tower", _grid.grid_to_world(Vector2i(-12, 1))), "not underground")
	assert_false(_pc.try_place_structure("tower", _grid.grid_to_world(Vector2i(-12, GridWorld.SURFACE_TOP - 1))), "not above the band")


func test_wall_places_on_band_rows() -> void:
	assert_true(_pc.try_place_structure("wall", _grid.grid_to_world(Vector2i(-20, _top_lane(-20)))), "wall on the top row")
	assert_false(_pc.try_place_structure("wall", _grid.grid_to_world(Vector2i(-20, 2))), "not underground")


func test_lantern_places_on_band_rows() -> void:
	assert_true(_pc.try_place_structure("lantern", _grid.grid_to_world(Vector2i(-25, _top_lane(-25)))), "lantern on the top row")
	var lantern: Node2D = get_tree().get_nodes_in_group("lanterns")[0]
	assert_false(lantern.is_underground_lantern)


func test_nothing_builds_on_the_mountains() -> void:
	var peak := Vector2i(-12, GridWorld.SURFACE_TOP)
	assert_true(_grid.is_mountain(peak))
	assert_false(_pc.try_place_structure("tower", _grid.grid_to_world(peak)), "no tower on a mountain")
	assert_false(_pc.try_place_structure("wall", _grid.grid_to_world(peak)), "no wall on a mountain")
	assert_false(_pc.try_place_structure("lantern", _grid.grid_to_world(peak)), "no lantern on a mountain")


func test_trap_places_on_the_top_row() -> void:
	ResearchManager._levels[PLAYER]["guerrilla"] = 1
	assert_true(_pc.try_place_structure("trap", _grid.grid_to_world(Vector2i(-20, _top_lane(-20)))), "trap on the top row")
	assert_false(_pc.try_place_structure("trap", _grid.grid_to_world(Vector2i(-20, GridWorld.SURFACE_TOP - 1))), "not above the band")


func test_surface_lanterns_light_the_band_edges() -> void:
	_pc.try_place_structure("lantern", _grid.grid_to_world(Vector2i(-25, _top_lane(-25))))
	var top_lantern: Node2D = get_tree().get_nodes_in_group("lanterns")[0]
	await _finish_construction(top_lantern)
	_pc.try_place_structure("lantern", _grid.grid_to_world(Vector2i(-25, 0)))
	var bottom_lantern: Node2D = get_tree().get_nodes_in_group("lanterns")[1]
	await _finish_construction(bottom_lantern)
	await wait_seconds(0.6)
	assert_true(_grid.is_visible_to(PLAYER, top_lantern.position), "top lantern lights its own top-row cell")
	assert_true(_grid.is_visible_to(PLAYER, bottom_lantern.position), "front lantern lights its own row-0 cell")


# ─── Wall column sealing ───

func test_wall_seals_the_whole_band_column() -> void:
	_pc.try_place_structure("wall", _grid.grid_to_world(Vector2i(-20, -2)))
	var wall: Node2D = get_tree().get_nodes_in_group("walls")[0]
	await _finish_construction(wall)
	for y in range(GridWorld.SURFACE_TOP, 1):
		assert_true(_grid._astar.is_point_solid(Vector2i(-20, y)), "band row y=%d sealed" % y)
	wall.take_damage(9999)
	for y in range(GridWorld.SURFACE_TOP, 1):
		assert_false(_grid._astar.is_point_solid(Vector2i(-20, y)), "destroyed wall frees band row y=%d" % y)


func test_enemy_cannot_path_through_wall_column_anywhere_in_band() -> void:
	_pc.try_place_structure("wall", _grid.grid_to_world(Vector2i(-20, -1)))
	var wall: Node2D = get_tree().get_nodes_in_group("walls")[0]
	await _finish_construction(wall)
	# An enemy pathing past the column on any band row must detour (or fail);
	# the column itself must never appear on the path.
	var path: PackedVector2Array = _grid.find_path(_grid.grid_to_world(Vector2i(-30, -4)), _grid.grid_to_world(Vector2i(-10, -1)), ENEMY)
	for p in path:
		assert_ne(_grid.world_to_grid(p).x, -20, "path never enters the sealed column")
	# The owning team's seals lift for the query: the player paths straight
	# through the column.
	var own_path: PackedVector2Array = _grid.find_path(_grid.grid_to_world(Vector2i(-30, -4)), _grid.grid_to_world(Vector2i(-10, -1)), PLAYER)
	assert_gt(own_path.size(), 0, "the wall never blocks its owning team")
