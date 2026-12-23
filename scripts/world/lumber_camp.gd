class_name LumberCamp
extends Node2D

## Lumber camp: the drop-off that opens a forest to loggers. Miners may only
## chop trees within RANGE cells of a built camp of their team, and hand their
## wood in here (or at the keep, whichever is closer). Costs gold and never
## timber, so a side that ran out of wood can always start again. Same life
## cycle as the other placeables: invulnerable while building, repairable,
## half its price drops as gold when destroyed.

signal hp_changed(current: int, maximum: int)
signal destroyed(camp: LumberCamp)
signal construction_complete(camp: LumberCamp)

const _Constants = preload("res://scripts/autoload/constants.gd")

var team: GameManager.Team = GameManager.Team.PLAYER
var max_hp: int = _Constants.LUMBER_CAMP_HP
var hp: int = _Constants.LUMBER_CAMP_HP
var build_time: float = _Constants.LUMBER_CAMP_BUILD_TIME
var total_cost: int = 0
var vision_radius: int = _Constants.LUMBER_CAMP_VISION
var selected: bool = false:
	set(value):
		selected = value
		queue_redraw()

var _last_damage_time: float = -999.0
var _build_progress: float = 0.0
var _is_built: bool = false

@onready var _grid: GridWorld = get_node("/root/Main/World/GridWorld")


func _ready() -> void:
	add_to_group("lumber_camps")
	queue_redraw()


func _process(delta: float) -> void:
	if _is_built or not GameManager.game_active:
		return
	_build_progress += delta
	if _build_progress >= build_time:
		_is_built = true
		construction_complete.emit(self)
	queue_redraw()


func is_built() -> bool:
	return _is_built


func get_cell() -> Vector2i:
	return _grid.world_to_grid(global_position)


## True when loggers of this camp may work the tree on `cell`.
func reaches(cell: Vector2i) -> bool:
	return GridForest.in_range(get_cell(), cell, _Constants.LUMBER_CAMP_RANGE_CELLS)


func trees() -> Array[Vector2i]:
	return _grid.forest.trees_in_range(get_cell(), _Constants.LUMBER_CAMP_RANGE_CELLS)


## The built camp of `for_team` that covers a tree (closest one), or null.
static func covering(tree: SceneTree, for_team: GameManager.Team, cell: Vector2i) -> LumberCamp:
	var best: LumberCamp = null
	var best_d: float = INF
	for camp: LumberCamp in tree.get_nodes_in_group("lumber_camps"):
		if camp.team != for_team or not camp.is_built() or not camp.reaches(cell):
			continue
		var d: float = Vector2(camp.get_cell() - cell).length()
		if d < best_d:
			best_d = d
			best = camp
	return best


## Every camp of a team, finished or not.
static func of_team(tree: SceneTree, for_team: GameManager.Team) -> Array[LumberCamp]:
	var camps: Array[LumberCamp] = []
	for camp: LumberCamp in tree.get_nodes_in_group("lumber_camps"):
		if camp.team == for_team:
			camps.append(camp)
	return camps


## Loggers walk to the camp's own cell; it does not block movement.
func get_deposit_point() -> Vector2:
	return global_position


func deposit(unit: Node2D) -> void:
	bank_timber(unit, team, global_position)


## Hands a miner's wood to the team's stock. Shared by camps and the keep.
static func bank_timber(unit: Node2D, for_team: GameManager.Team, at: Vector2) -> void:
	var carried: int = unit.get("carried_timber")
	if carried <= 0:
		return
	# AI difficulty scales income (rates, never rules), exactly like gold.
	var amount: int = carried
	if GameManager.is_ai_team(for_team):
		amount = roundi(carried * GameManager.get_ai_coin_multiplier(for_team))
	unit.set("carried_timber", 0)
	EconomyManager.add_timber(for_team, amount)
	EconomyManager.record_timber_cut(for_team, amount)
	DebugLog.log_command("LumberCamp", "deposit_timber", "team=%d amount=%d" % [for_team, amount])
	var popup: CoinPopup = preload("res://scenes/effects/coin_popup.tscn").instantiate()
	popup.setup_timber(amount)
	popup.global_position = at + Vector2(0, -30)
	unit.get_tree().current_scene.add_child(popup)
	AudioManager.play("coin", at, -10.0)


func take_damage(amount: int) -> void:
	if not _is_built:
		return
	hp -= amount
	_last_damage_time = GameManager.match_time
	hp_changed.emit(hp, max_hp)
	queue_redraw()
	if hp <= 0:
		_remove()
		var salvage: int = roundi(total_cost * _Constants.STRUCTURE_SALVAGE_RATIO)
		if salvage > 0:
			var pickup: Node2D = preload("res://scenes/effects/coin_pickup.tscn").instantiate()
			pickup.global_position = global_position
			pickup.set("coin_value", salvage)
			get_tree().current_scene.add_child(pickup)


func needs_repair() -> bool:
	return _is_built and hp < max_hp


func can_be_repaired() -> bool:
	return needs_repair() and GameManager.match_time - _last_damage_time >= _Constants.ENGINEER_REPAIR_LOCKOUT_SEC


func repair(amount: int) -> int:
	var applied: int = mini(amount, max_hp - hp)
	if applied <= 0:
		return 0
	hp += applied
	hp_changed.emit(hp, max_hp)
	queue_redraw()
	return applied


## Player-initiated demolition: refunds 25% of the gold.
func demolish() -> void:
	_remove()
	var refund: int = roundi(total_cost * _Constants.STRUCTURE_DEMOLISH_REFUND_RATIO)
	if refund > 0 and team == GameManager.Team.PLAYER:
		EconomyManager.add_coin(team, refund)


func _remove() -> void:
	remove_from_group("lumber_camps")
	for building in get_tree().get_nodes_in_group("buildings"):
		if building.get("team") == team:
			building.call("on_camp_lost")
	destroyed.emit(self)
	AudioManager.play("blast", global_position, -6.0)
	queue_free()


func get_bounds_rect() -> Rect2:
	var top: float = floorf(global_position.y / GridWorld.CELL_SIZE) * GridWorld.CELL_SIZE
	return Rect2(global_position.x - 16.0, top, 32.0, 0.0)


func _draw() -> void:
	var alpha: float = 1.0 if _is_built else 0.55
	var wood := Color(0.45, 0.3, 0.17, alpha)
	var roof := (GameManager.COLOR_PLAYER if team == GameManager.Team.PLAYER else GameManager.COLOR_ENEMY)
	roof.a = alpha
	draw_rect(Rect2(-13, -8, 26, 22), wood, true)
	draw_colored_polygon(PackedVector2Array([Vector2(-17, -7), Vector2(0, -22), Vector2(17, -7)]), roof)
	for i in range(3):
		draw_circle(Vector2(-7 + i * 7, 13), 4.0, Color(0.68, 0.5, 0.3, alpha))
	if selected:
		draw_arc(Vector2.ZERO, (_Constants.LUMBER_CAMP_RANGE_CELLS + 0.5) * GridWorld.CELL_SIZE, 0, TAU, 48, Color(1.0, 0.9, 0.25, 0.6), 2.0)
	if _is_built and hp >= max_hp:
		return
	var pct: float = clampf(float(hp) / max_hp if _is_built else _build_progress / build_time, 0.0, 1.0)
	var color: Color = Color(0.5, 0.8, 1.0) if not _is_built else (Color.GREEN if pct >= 0.5 else Color.ORANGE)
	draw_rect(Rect2(-12, -32, 24, 4), Color(0, 0, 0, 0.7), true)
	draw_rect(Rect2(-12, -32, 24 * pct, 4), color, true)
