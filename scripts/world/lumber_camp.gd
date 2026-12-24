class_name LumberCamp
extends Structure

## Lumber camp: the drop-off that opens a forest to loggers. Miners may only
## chop trees within RANGE cells of a built camp of their team, and hand their
## wood in here (or at the keep, whichever is closer). Costs gold and never
## timber, so a side that ran out of wood can always start again.

const _Constants = preload("res://scripts/autoload/constants.gd")

var vision_radius: int = _Constants.LUMBER_CAMP_VISION

func _ready() -> void:
	max_hp = _Constants.LUMBER_CAMP_HP
	build_time = _Constants.LUMBER_CAMP_BUILD_TIME
	super()


func _group() -> StringName:
	return &"lumber_camps"


func pays_in_timber() -> bool:
	return false


func _on_removed() -> void:
	for building in get_tree().get_nodes_in_group("buildings"):
		if building.get("team") == team:
			building.call("on_camp_lost")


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


func _draw() -> void:
	var alpha: float = 1.0 if _is_built else 0.55
	var wood := Color(0.45, 0.3, 0.17, alpha)
	var roof: Color = _team_color()
	roof.a = alpha
	draw_rect(Rect2(-13, -8, 26, 22), wood, true)
	draw_colored_polygon(PackedVector2Array([Vector2(-17, -7), Vector2(0, -22), Vector2(17, -7)]), roof)
	for i in range(3):
		draw_circle(Vector2(-7 + i * 7, 13), 4.0, Color(0.68, 0.5, 0.3, alpha))
	if selected:
		draw_arc(Vector2.ZERO, (_Constants.LUMBER_CAMP_RANGE_CELLS + 0.5) * GridWorld.CELL_SIZE, 0, TAU, 48, Color(1.0, 0.9, 0.25, 0.6), 2.0)
	_draw_status_bar(-32.0)
