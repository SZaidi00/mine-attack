class_name UnitPigeon
extends RefCounted

## Autonomous patrol behavior for the Pigeon scout. The pigeon flies directly
## above terrain and walls, lingering on the enemy side before returning home.

enum State { FLY_TO_ENEMY, LINGER_ENEMY, FLY_HOME, LINGER_HOME }

const _Constants = preload("res://scripts/autoload/constants.gd")

var unit: Unit

var _state: State = State.FLY_TO_ENEMY
var _timer: float = 0.0
var _enemy_target: Vector2 = Vector2.ZERO
var _home_target: Vector2 = Vector2.ZERO


func _init(u: Unit) -> void:
	unit = u


func _process(delta: float) -> void:
	if not GameManager.game_active:
		return

	_timer -= delta
	match _state:
		State.FLY_TO_ENEMY:
			if _enemy_target == Vector2.ZERO:
				_enemy_target = _pick_enemy_target()
			if unit.global_position.distance_to(_enemy_target) <= 8.0:
				_state = State.LINGER_ENEMY
				_timer = _Constants.PIGEON_LINGER_ENEMY_TIME
			else:
				_move_toward(_enemy_target, delta)
		State.LINGER_ENEMY:
			if _timer <= 0.0:
				_state = State.FLY_HOME
				_home_target = Vector2.ZERO
		State.FLY_HOME:
			if _home_target == Vector2.ZERO:
				_home_target = _pick_home_target()
			if unit.global_position.distance_to(_home_target) <= 8.0:
				_state = State.LINGER_HOME
				_timer = _Constants.PIGEON_LINGER_HOME_TIME
			else:
				_move_toward(_home_target, delta)
		State.LINGER_HOME:
			if _timer <= 0.0:
				_state = State.FLY_TO_ENEMY
				_enemy_target = Vector2.ZERO


## Direct control: fly along `dir` (zero = hover in place). The patrol
## resumes from a fresh outbound leg when control is released.
func steer(dir: Vector2, delta: float) -> void:
	_state = State.FLY_TO_ENEMY
	_enemy_target = Vector2.ZERO
	if dir == Vector2.ZERO:
		return
	_move_toward(unit.global_position + dir * 200.0, delta)
	# Stay over the surface band.
	var cell := GridWorld.CELL_SIZE
	unit.global_position = Vector2(
		clampf(unit.global_position.x, GridWorld.X_MIN * cell, (GridWorld.X_MAX + 1) * cell),
		clampf(unit.global_position.y, GridWorld.SURFACE_TOP * cell, (GridWorld.Y_MIN + 1) * cell))


func _move_toward(target: Vector2, delta: float) -> void:
	var dir: Vector2 = target - unit.global_position
	var step: float = unit.data.speed * delta
	if dir.length() <= step:
		unit.global_position = target
	else:
		unit.global_position += dir.normalized() * step


## In front of a rival's keep, a different one each trip when there are two.
func _pick_enemy_target() -> Vector2:
	var keeps: Array = unit.get_tree().get_nodes_in_group("buildings").filter(
		func(b: Node) -> bool: return not GameManager.are_allied(b.team, unit.team))
	if keeps.is_empty():
		return _pick_home_target()
	var spot: Vector2 = GridWorld.layout.lookout(unit.team, keeps.pick_random().global_position, randf())
	spot.x = clampf(spot.x + randf_range(-40.0, 40.0),
		(GridWorld.X_MIN + 2) * GridWorld.CELL_SIZE, (GridWorld.X_MAX - 2) * GridWorld.CELL_SIZE)
	return spot


func _pick_home_target() -> Vector2:
	var tower: Node2D = _nearest_friendly_tower()
	if tower != null:
		return tower.global_position + Vector2(randf_range(-30.0, 30.0), randf_range(-10.0, 10.0))
	var building: Node2D = unit._friendly_building()
	if building != null:
		return building.global_position + GridWorld.layout.home_direction(unit.team) * 80.0
	return unit.global_position


func _nearest_friendly_tower() -> Node2D:
	var best: Node2D = null
	var best_dist: float = INF
	for tower in unit.get_tree().get_nodes_in_group("towers"):
		if tower.team == unit.team:
			var d: float = unit.global_position.distance_squared_to(tower.global_position)
			if d < best_dist:
				best_dist = d
				best = tower
	return best
