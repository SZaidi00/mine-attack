extends GutTest

# Minimap: presence under the HUD, grid/world -> map transforms, and
# click-to-move camera jumping.

const PLAYER: int = 0

var _main: Node
var _minimap: Control


func before_all() -> void:
	seed(12345)
	GameManager.set_map_seed(12345)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	await wait_seconds(0.6)
	_minimap = _main.get_node("UI/HUD/Minimap")


func after_all() -> void:
	_main.free()
	GameManager.clear_map_seed()


func test_minimap_exists_under_hud_with_expected_size() -> void:
	assert_not_null(_minimap, "Minimap must be a child of the HUD")
	assert_true(_minimap is Control)
	assert_almost_eq(_minimap.size.x, 220.0, 1.0)
	assert_almost_eq(_minimap.size.y, 64.0, 1.0)


func test_grid_to_map_maps_known_cells() -> void:
	var y_top: int = Constants.GRID_Y_MIN - Constants.SURFACE_ROWS + 1
	var origin: Vector2 = _minimap.grid_to_map(Vector2i(Constants.GRID_X_MIN, y_top))
	assert_almost_eq(origin.x, 0.0, 0.01)
	assert_almost_eq(origin.y, 0.0, 0.01)
	var cols: int = Constants.GRID_X_MAX - Constants.GRID_X_MIN + 1
	var rows: int = Constants.GRID_Y_MAX - y_top + 1
	var cell_zero: Vector2 = _minimap.grid_to_map(Vector2i(0, 1))
	assert_almost_eq(cell_zero.x, -Constants.GRID_X_MIN * _minimap.size.x / cols, 0.5)
	assert_almost_eq(cell_zero.y, (1 - y_top) * _minimap.size.y / rows, 0.01)
	# The last cell's top-left corner sits one cell-size short of the edge.
	var far: Vector2 = _minimap.grid_to_map(Vector2i(Constants.GRID_X_MAX, Constants.GRID_Y_MAX))
	assert_almost_eq(far.x, (cols - 1) * _minimap.size.x / cols, 0.5)
	assert_almost_eq(far.y, (rows - 1) * _minimap.size.y / rows, 0.5)


func test_world_to_map_matches_grid_origin() -> void:
	# World (0, 0) is the top-left corner of cell (0, 0).
	var at_world_origin: Vector2 = _minimap.world_to_map(Vector2(0.0, 0.0))
	var cell_origin: Vector2 = _minimap.grid_to_map(Vector2i(0, 0))
	assert_almost_eq(at_world_origin.x, cell_origin.x, 0.5)
	assert_almost_eq(at_world_origin.y, cell_origin.y, 0.5)


func test_map_to_world_jumps_camera_inside_grid() -> void:
	var camera: Camera2D = _main.get_node("Camera2D")
	# Click the top-left corner of the minimap.
	camera.global_position = _minimap.map_to_world(Vector2(0.1, 0.1))
	var cam_cell: Vector2i = _main.get_node("World/GridWorld").world_to_grid(camera.global_position)
	assert_eq(cam_cell, Vector2i(Constants.GRID_X_MIN, Constants.GRID_Y_MIN - Constants.SURFACE_ROWS + 1))
	# Clicking far outside the control still clamps into the grid.
	camera.global_position = _minimap.map_to_world(Vector2(99999.0, 99999.0))
	var clamped: Vector2 = camera.global_position
	assert_true(clamped.x <= (Constants.GRID_X_MAX + 1) * Constants.TILE_SIZE)
	assert_true(clamped.y <= (Constants.GRID_Y_MAX + 1) * Constants.TILE_SIZE)
	assert_true(clamped.x >= Constants.GRID_X_MIN * Constants.TILE_SIZE)
	assert_true(clamped.y >= (Constants.GRID_Y_MIN - Constants.SURFACE_ROWS + 1) * Constants.TILE_SIZE)


func _fake_entity(team: int, world_pos: Vector2) -> Node2D:
	var script := GDScript.new()
	script.source_code = "extends Node2D\nvar team: int = 0\n"
	script.reload()
	var node := Node2D.new()
	node.set_script(script)
	node.set("team", team)
	node.global_position = world_pos
	return node


func test_minimap_hides_enemy_activity_in_fog() -> void:
	var grid: Node2D = _main.get_node("World/GridWorld")
	var player_base: Node2D = _main.get_node("World/PlayerBuilding")
	var enemy_base: Node2D = _main.get_node("World/EnemyBuilding")
	assert_true(_minimap.is_entity_shown(player_base, false), "own base always shows")
	# The far enemy base starts unscouted: no dot until the player has seen it.
	var enemy_cell: Vector2i = grid.world_to_grid(enemy_base.global_position)
	assert_eq(grid.fog_state_at(GameManager.Team.PLAYER, enemy_cell), 0)
	assert_false(_minimap.is_entity_shown(enemy_base, false), "unscouted enemy base hidden")
	# An enemy unit deep in the enemy half is hidden; one standing in the
	# player's lit base area is visible.
	var hidden := _fake_entity(GameManager.Team.ENEMY, enemy_base.global_position)
	var seen := _fake_entity(GameManager.Team.ENEMY, player_base.global_position + Vector2(96, 0))
	add_child_autofree(hidden)
	add_child_autofree(seen)
	assert_false(_minimap.is_entity_shown(hidden, true), "enemy unit in fog must not show")
	var seen_cell: Vector2i = grid.world_to_grid(seen.global_position)
	assert_eq(grid.fog_state_at(GameManager.Team.PLAYER, seen_cell), 2)
	assert_true(_minimap.is_entity_shown(seen, true), "visible enemy unit shows")


func test_clip_to_layer_trims_the_trapezoid_to_the_viewed_band() -> void:
	var ts := float(GridWorld.CELL_SIZE)
	# A trapezoid spanning row -40 (beyond the mountains) to row 10 (the mine).
	var fp := PackedVector2Array([
		Vector2(-1000.0, -40.0 * ts), Vector2(1000.0, -40.0 * ts),
		Vector2(500.0, 10.0 * ts), Vector2(-500.0, 10.0 * ts)])
	var surface: PackedVector2Array = _minimap.clip_to_layer(fp, false)
	assert_almost_eq(surface[0].y, GridWorld.SURFACE_TOP * ts, 0.01, "top trimmed to the band")
	assert_almost_eq(surface[2].y, ts, 0.01, "bottom trimmed to row 0's lower edge")
	# The sides keep their slope: x is interpolated along each side.
	var t := (ts - fp[0].y) / (fp[3].y - fp[0].y)
	assert_almost_eq(surface[3].x, lerpf(-1000.0, -500.0, t), 0.01)
	var mine: PackedVector2Array = _minimap.clip_to_layer(fp, true)
	assert_almost_eq(mine[0].y, ts, 0.01, "underground view starts at row 1")
	assert_almost_eq(mine[0].x, lerpf(-1000.0, -500.0, t), 0.01)
	assert_almost_eq(mine[2].y, 10.0 * ts, 0.01, "inside the mine nothing is trimmed")


func test_repainting_only_changes_gives_the_same_picture_as_a_full_repaint() -> void:
	var grid: GridWorld = _main.get_node("World/GridWorld")
	_minimap.set_process(false)
	grid.set_process(false)
	_minimap._pixels.clear()
	_minimap._bake_everything()
	var before: PackedByteArray = _minimap._pixels.duplicate()
	grid.set_reveal_all(PLAYER, true)
	grid.cell_destroyed.emit(Vector2i(0, 5))
	_minimap._on_redraw_timer()
	assert_eq(_minimap._pixels, before, "the work is left to the next frames")
	for _frame in range(500):
		_minimap._process(0.0)
	assert_true(_minimap._pending_rows.is_empty())
	var painted: PackedByteArray = _minimap._pixels.duplicate()
	assert_ne(painted, before)
	_minimap._pixels.clear()
	_minimap._bake_everything()
	assert_eq(painted, _minimap._pixels)
	grid.set_reveal_all(PLAYER, false)
	grid.set_process(true)
	_minimap.set_process(true)
