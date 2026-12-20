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
	EconomyManager.spend_coin(PLAYER, EconomyManager.get_coin(PLAYER))
	assert_false(_pc._build_placement._can_afford("wall"))
	assert_true(_pc._build_placement._can_afford("lantern"), "lantern pricing is checked on click")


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
