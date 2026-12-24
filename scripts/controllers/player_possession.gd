class_name PlayerPossession
extends RefCounted

## "Play as a unit": the player takes direct control of one of their own
## units (miner, swordsman, archer, wizard, dragon, pigeon, engineer, ...).
##
## While possessed the unit ignores its idle AI and is steered with the
## camera keys (WASD / arrows); the camera follows it.
##  * Move: WASD / arrows. A miner walking into rock digs it instead.
##  * Left-click: the unit's context action at the cursor (move, attack,
##    mine, repair) — the same resolution a right-click order uses.
##  * Space: strike the nearest visible enemy in reach (miners swing at the
##    rock in front of them).
##  * V or Esc: release control (also released if the unit dies).
## Everything goes through the unit's normal command API, so the sim rules
## (pathing, layer locks, attack cooldowns, fog) are unchanged.

signal possession_changed(unit: Unit)

## How often a held direction re-issues its short move order (seconds).
const STEER_INTERVAL: float = 0.12
## How far ahead of the unit each steering order points (in cells).
const STEER_LOOKAHEAD_CELLS: float = 1.3
## Space-strike reach beyond the unit's own attack range (pixels).
const STRIKE_SLACK: float = 48.0

var unit: Unit = null
var _pc: Node = null
var _steer_timer: float = 0.0
var _last_dir: Vector2 = Vector2.ZERO
var _facing: Vector2 = Vector2.RIGHT


func _init(pc: Node) -> void:
	_pc = pc


func is_active() -> bool:
	return unit != null and is_instance_valid(unit)


static func can_possess(candidate: Variant) -> bool:
	if not is_instance_valid(candidate) or not (candidate is Unit):
		return false
	var u := candidate as Unit
	return u.team == GameManager.Team.PLAYER and u._state != Unit.State.DEAD and u.data != null


## Takes control of `target` (or releases when it is already possessed).
func possess(target: Unit) -> bool:
	if not can_possess(target):
		return false
	if is_active():
		release()
	unit = target
	unit.possessed = true
	unit.stop()
	_last_dir = Vector2.ZERO
	_steer_timer = 0.0
	if not unit.died.is_connected(_on_unit_died):
		unit.died.connect(_on_unit_died)
	possession_changed.emit(unit)
	AudioManager.play("click")
	return true


func release() -> void:
	if unit != null and is_instance_valid(unit):
		unit.possessed = false
		unit.possess_dir = Vector2.ZERO
		if unit.died.is_connected(_on_unit_died):
			unit.died.disconnect(_on_unit_died)
		if unit._state == Unit.State.MOVE and unit._order_queue.is_empty():
			unit.stop()
	unit = null
	_last_dir = Vector2.ZERO
	possession_changed.emit(null)


## Toggle from the hotkey/button: possess the (first) selected unit.
func toggle(selection: Array) -> bool:
	if is_active():
		release()
		return false
	for candidate in selection:
		if can_possess(candidate):
			return possess(candidate)
	return false


func _on_unit_died(_u) -> void:
	release()


## Per-frame steering from the held movement keys.
func process(delta: float) -> void:
	if unit != null and (not is_instance_valid(unit) or unit._state == Unit.State.DEAD):
		release()
		return
	if not is_active() or not GameManager.game_active:
		return
	var dir := read_move_input()
	steer(dir, delta)


static func read_move_input() -> Vector2:
	var dir := Vector2.ZERO
	if Input.is_action_pressed(Constants.INPUT_CAMERA_RIGHT):
		dir.x += 1.0
	if Input.is_action_pressed(Constants.INPUT_CAMERA_LEFT):
		dir.x -= 1.0
	if Input.is_action_pressed(Constants.INPUT_CAMERA_DOWN):
		dir.y += 1.0
	if Input.is_action_pressed(Constants.INPUT_CAMERA_UP):
		dir.y -= 1.0
	return dir.normalized()


## Applies a steering direction (public so tests can drive it without keys).
func steer(dir: Vector2, delta: float) -> void:
	if not is_active():
		return
	unit.possess_dir = dir
	if dir != Vector2.ZERO:
		_facing = dir
	_steer_timer -= delta
	if dir == Vector2.ZERO:
		if _last_dir != Vector2.ZERO and not unit.data.is_scout:
			# Keys released: stop where we are (unless a click order runs).
			if unit._state == Unit.State.MOVE:
				unit.stop()
		_last_dir = Vector2.ZERO
		return
	if unit.data.is_scout:
		# Pigeons fly freely: UnitPigeon reads possess_dir directly.
		_last_dir = dir
		return
	if dir == _last_dir and _steer_timer > 0.0:
		return
	_steer_timer = STEER_INTERVAL
	_last_dir = dir
	var cell := GridWorld.CELL_SIZE
	var target: Vector2 = unit.global_position + dir * cell * STEER_LOOKAHEAD_CELLS
	var grid: GridWorld = unit._grid
	if unit.data.is_miner and unit.is_underground and grid != null:
		var ahead: Vector2i = grid.world_to_grid(unit.global_position + dir * cell * 0.75)
		if grid.has_cell(ahead) and grid.is_solid(ahead):
			# Walking into rock digs it.
			if unit._state != Unit.State.MINE or unit._target_cell != ahead:
				unit.mine_cell(ahead)
			return
	unit.move_to(target)


## Space: hit the nearest visible enemy in reach; a miner swings at the rock
## it faces instead.
func strike() -> bool:
	if not is_active():
		return false
	var grid: GridWorld = unit._grid
	if unit.data.is_miner and grid != null:
		var ahead: Vector2i = grid.world_to_grid(unit.global_position + _facing * GridWorld.CELL_SIZE * 0.75)
		if grid.has_cell(ahead) and grid.is_solid(ahead):
			unit.mine_cell(ahead)
			return true
	if unit.data.damage_per_hit <= 0.0:
		return false
	var target := nearest_enemy(unit.data.attack_range + STRIKE_SLACK)
	if target == null:
		return false
	if target is Unit:
		unit.attack_unit(target)
	else:
		unit.attack_building(target)
	return true


## Nearest enemy unit or structure the player can see within `reach` pixels.
func nearest_enemy(reach: float) -> Node2D:
	var best: Node2D = null
	var best_d := reach
	var grid: GridWorld = unit._grid
	for group in [&"units", &"buildings"] + Structure.GROUPS:
		for node in unit.get_tree().get_nodes_in_group(group):
			if not (node is Node2D) or not is_instance_valid(node) or node == unit:
				continue
			if node.get("team") == null or GameManager.are_allied(node.get("team"), unit.team):
				continue
			if node is Unit:
				if (node as Unit)._state == Unit.State.DEAD or (node as Unit).is_underground != unit.is_underground:
					continue
				if node.concealed or not unit.can_damage_unit(node):
					continue
			if grid != null and not grid.is_visible_to(GameManager.Team.PLAYER, (node as Node2D).global_position):
				continue
			var d: float = unit.global_position.distance_to((node as Node2D).global_position)
			if d < best_d:
				best_d = d
				best = node
	return best
