extends GutTest

# Placement smoothness rules: walls/traps/lanterns can't claim a base's sealed
# footprint or the mine entry's mouth, the ghost shows red before the click
# when the player can't afford the structure, and Shift-click keeps the
# placement ghost armed for runs of walls.

const PLAYER: int = 0
const PlayerBuildPlacement := preload("res://scripts/controllers/player_build_placement.gd")

var _main: Node
var _pc: PlayerController


func before_all() -> void:
	seed(12345)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_pc = _main.get_node("PlayerController")


func after_all() -> void:
	_main.free()


func before_each() -> void:
	EconomyManager.reset()
	GameManager.game_active = true
	EconomyManager.add_coin(PLAYER, 5000)
	EconomyManager.add_timber(PLAYER, 5000)
	_pc.cancel_build_mode()


func after_each() -> void:
	_pc.cancel_build_mode()
	for wall in get_tree().get_nodes_in_group("walls"):
		wall.free()


func _player_building() -> Node:
	return _main.get_node("World/PlayerBuilding")


func _player_entry_cell() -> Vector2i:
	var grid: GridWorld = _main.get_node("World/GridWorld")
	return grid.world_to_grid(_main.get_node("World/PlayerMineEntry").global_position)


func test_wall_rejects_building_footprint() -> void:
	var rect: Rect2i = _player_building().get_footprint_cell_rect()
	var cell: Vector2i = rect.position + rect.size / 2
	assert_eq(_pc._build_placement._placement_error("wall", cell), "blocked by a building")
	assert_eq(_pc._build_placement._placement_error("lantern", cell), "blocked by a building")


func test_wall_rejects_mine_entry_mouth() -> void:
	var entry: Vector2i = _player_entry_cell()
	assert_eq(_pc._build_placement._placement_error("wall", entry), "blocked by the mine entry")
	assert_eq(_pc._build_placement._placement_error("wall", entry + Vector2i(0, -1)),
		"blocked by the mine entry")
	# A neighbouring column is still fine.
	assert_eq(_pc._build_placement._placement_error("wall", entry + Vector2i(2, -1)), "")


func test_ghost_affordability_follows_coin() -> void:
	assert_true(_pc._build_placement._can_afford("wall"))
	EconomyManager.spend_timber(PLAYER, EconomyManager.get_timber(PLAYER))
	assert_false(_pc._build_placement._can_afford("wall"))
	assert_false(_pc._build_placement._can_afford("lantern"))
	EconomyManager.add_timber(PLAYER, Lantern.cost_for(false, 1))
	assert_true(_pc._build_placement._can_afford("lantern"))


func test_shift_click_keeps_build_mode() -> void:
	var grid: GridWorld = _main.get_node("World/GridWorld")
	var entry: Vector2i = _player_entry_cell()
	var cell := Vector2i(entry.x + 3, entry.y - 3)
	assert_eq(_pc._build_placement._placement_error("wall", cell), "", "precondition: valid cell")
	_pc.start_build_placement("wall")
	var placed: bool = _pc._build_placement.try_place_structure("wall", grid.grid_to_world(cell))
	assert_true(placed)
	assert_true(_pc.is_build_mode_active(), "try_place_structure itself never cancels")
	var shift_click := InputEventMouseButton.new()
	shift_click.shift_pressed = true
	assert_true(PlayerBuildPlacement.keeps_build_mode(shift_click))
	assert_false(PlayerBuildPlacement.keeps_build_mode(InputEventMouseButton.new()))


func _mouse(button: MouseButton, pressed: bool) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	return e


func test_wall_mode_stays_armed_until_cancelled() -> void:
	_pc.start_build_placement("wall")
	_pc._build_placement._handle_input(_mouse(MOUSE_BUTTON_LEFT, true))
	_pc._build_placement._handle_input(_mouse(MOUSE_BUTTON_LEFT, false))
	assert_true(_pc.is_build_mode_active(), "a plain click/drag keeps wall mode armed for more walls")
	_pc._build_placement._handle_input(_mouse(MOUSE_BUTTON_RIGHT, true))
	assert_false(_pc.is_build_mode_active(), "right-click exits wall mode")


func test_wall_line_cells_follow_dominant_axis() -> void:
	assert_eq(PlayerWallDrag.line_cells(Vector2i(-12, -5), Vector2i(-9, -6)),
		[Vector2i(-12, -5), Vector2i(-11, -5), Vector2i(-10, -5), Vector2i(-9, -5)] as Array[Vector2i])
	assert_eq(PlayerWallDrag.line_cells(Vector2i(-12, -5), Vector2i(-12, -7)),
		[Vector2i(-12, -5), Vector2i(-12, -6), Vector2i(-12, -7)] as Array[Vector2i])
	assert_eq(PlayerWallDrag.line_cells(Vector2i(-3, -3), Vector2i(-3, -3)).size(), 1)


func test_wall_drag_places_a_run_and_skips_occupied_cells() -> void:
	_pc.start_build_placement("wall")
	var bp: PlayerBuildPlacement = _pc._build_placement
	var grid: GridWorld = _main.get_node("World/GridWorld")
	assert_true(bp.try_place_structure("wall", grid.grid_to_world(Vector2i(-14, -4))))
	bp.wall_drag.begin(Vector2i(-16, -4))
	var hint: String = bp.wall_drag.update(Vector2i(-12, -4))
	assert_eq(bp.wall_drag.preview_count, 4, "occupied cell left out of the preview")
	assert_string_contains(hint, "4 walls")
	assert_eq(bp.wall_drag.finish(Vector2i(-12, -4)), 4)
	assert_false(bp.wall_drag.is_active())
	var cells := {}
	for wall in get_tree().get_nodes_in_group("walls"):
		cells[grid.world_to_grid(wall.global_position)] = true
	for x in range(-16, -11):
		assert_true(cells.has(Vector2i(x, -4)), "wall at x=%d" % x)


func test_hover_hint_names_the_invalid_reason() -> void:
	_pc.start_build_placement("wall")
	var bp: PlayerBuildPlacement = _pc._build_placement
	assert_not_null(bp._hint, "placement mode arms a cursor hint")
	bp._hint.show_at(bp._placement_error("wall", Vector2i(5, -4)), Vector2.ZERO, true)
	assert_eq(bp._hint.get_text(), "own half of the map only")
	bp._hint.show_at("", Vector2.ZERO, true)
	assert_eq(bp._hint.get_text(), "", "valid cells hide the hint")


# ─── One rule set for both sides ───

func test_a_lantern_does_not_go_on_top_of_a_tower() -> void:
	var grid: GridWorld = _pc._grid
	var cell: Vector2i = _player_entry_cell() + Vector2i(3, -3)
	assert_eq(PlacementRules.error(grid, GameManager.Team.PLAYER, "lantern", cell), "", "precondition: free cell")
	var tower: Tower = load("res://scenes/tower.tscn").instantiate()
	tower.team = GameManager.Team.PLAYER
	tower.global_position = grid.grid_to_world(cell)
	_main.get_node("Structures").add_child(tower)
	assert_eq(PlacementRules.error(grid, GameManager.Team.PLAYER, "lantern", cell), "cell is occupied")
	tower.free()


func test_the_ai_never_builds_into_its_keep_or_over_the_shaft() -> void:
	var awareness: AIAwareness = _main.get_node("AIController")._awareness
	for kind: String in ["lantern", "tower"]:
		var checked: int = 0
		for building in get_tree().get_nodes_in_group("buildings"):
			if building.team != GameManager.Team.ENEMY:
				continue
			var keep: Rect2i = building.get_footprint_cell_rect()
			for x in range(keep.position.x, keep.end.x):
				for y in range(keep.position.y, keep.end.y):
					checked += 1
					assert_false(awareness.may_build(kind, Vector2i(x, y)), "%s in the keep at %d,%d" % [kind, x, y])
			var spot: Vector2i = awareness._pick_lantern_cell(building) if kind == "lantern" else awareness._pick_tower_cell(building)
			assert_true(awareness.may_build(kind, spot), "%s: the picked spot is legal" % kind)
		assert_gt(checked, 10)


func test_the_ai_guards_the_side_the_enemy_comes_from() -> void:
	assert_eq(GridWorld.layout.guard_direction(GameManager.Team.PLAYER), Vector2.RIGHT)
	assert_eq(GridWorld.layout.guard_direction(GameManager.Team.ENEMY), Vector2.LEFT)
	var awareness: AIAwareness = _main.get_node("AIController")._awareness
	var keep: Node2D = null
	for building in get_tree().get_nodes_in_group("buildings"):
		if building.team == GameManager.Team.ENEMY:
			keep = building
	var base: Vector2i = _pc._grid.world_to_grid(keep.global_position)
	var mine: Vector2i = _pc._grid.world_to_grid(awareness._get_mine_entry().get_surface_position())
	var reach := func(cell: Vector2i) -> float: return maxf(cell.distance_to(base), cell.distance_to(mine))
	var spot: Vector2i = awareness._pick_lantern_cell(keep)
	for x in range(GridWorld.X_MIN, spot.x):
		for y in range(GridWorld.SURFACE_TOP, GridWorld.Y_MIN + 1):
			var other := Vector2i(x, y)
			if reach.call(other) <= reach.call(spot) and awareness.may_build("lantern", other):
				fail_test("%s covers as much as %s and is further forward" % [other, spot])
				return
	pass_test("nothing as good is further forward")
