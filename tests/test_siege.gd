extends GutTest

# Every fighter must be able to hurt what the AI and the player send it to
# attack: the keep, towers, walls, lanterns and lumber camps.

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY

var _main: Node
var _grid: GridWorld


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
	_grid.set_reveal_all(PLAYER, true)
	await wait_physics_frames(2)


func after_all() -> void:
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)
	GameManager.clear_map_seed()
	_main.free()


func after_each() -> void:
	for node in _main.get_node("Units").get_children() + _main.get_node("Projectiles").get_children() + _main.get_node("Structures").get_children():
		node.free()


## Eight seconds of attacks by one fighter on `target`; returns the damage done.
func _siege(unit_id: String, target: Node2D, hp_of: Callable) -> int:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/%s.tres" % unit_id).duplicate(true)
	unit.team = PLAYER
	unit.set_process(false)
	_main.get_node("Units").add_child(unit)
	var rect: Rect2 = target.get_bounds_rect()
	unit.global_position = Vector2(rect.position.x - 20.0, rect.end.y - 8.0)
	var before: int = hp_of.call()
	unit.attack_building(target)
	for i in range(160):
		unit._process(0.05)
		for shot in _main.get_node("Projectiles").get_children():
			if not shot.is_queued_for_deletion():
				shot._process(0.05)
	return before - int(hp_of.call())


func _enemy_keep() -> Node2D:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.team == ENEMY:
			return b
	return null


func test_every_fighter_hurts_the_keep() -> void:
	var keep: Node2D = _enemy_keep()
	for id: String in ["swordsman", "archer", "wizard", "dragon"]:
		var dealt: int = _siege(id, keep, func() -> int: return keep._hp)
		assert_gt(dealt, 0, id)


func test_every_fighter_hurts_every_structure() -> void:
	var cell: Vector2i = _grid.world_to_grid(_enemy_keep().global_position) + Vector2i(-9, 3)
	for kind: String in ["tower", "wall_segment", "lantern", "lumber_camp"]:
		for id: String in ["swordsman", "archer", "wizard", "dragon"]:
			var target: Structure = load("res://scenes/%s.tscn" % kind).instantiate()
			target.team = ENEMY
			target.global_position = _grid.grid_to_world(cell)
			_main.get_node("Structures").add_child(target)
			target.set_process(false)
			target._construct(9999.0)
			var dealt: int = _siege(id, target, func() -> int: return target.hp)
			assert_gt(dealt, 0, "%s against %s" % [id, kind])
			target.free()
			for shot in _main.get_node("Projectiles").get_children():
				shot.free()
