class_name AILumber
extends RefCounted

## The commander's timber economy: raise a lumber camp by a good grove, keep a
## share of the miners chopping, and move on when the wood runs out or the
## camp falls. Run on the mining tick.

const _Constants = preload("res://scripts/autoload/constants.gd")
const NO_CELL := Vector2i(-9999, -9999)

var ai: AIController


func _init(a: AIController) -> void:
	ai = a


func _run_lumber() -> void:
	if _wants_camp() and EconomyManager.can_afford(ai.team, _Constants.LUMBER_CAMP_COST):
		_build_camp()
	_assign_loggers()


## True when the commander should put up (or replace) a camp now. The economy's
## save order reads this too.
func _wants_camp() -> bool:
	if ai._economy._count_miners() < _Constants.ENEMY_CAMP_MIN_MINERS:
		return false
	var camps: Array[LumberCamp] = LumberCamp.of_team(ai.get_tree(), ai.team)
	if camps.size() >= _Constants.LUMBER_CAMP_MAX_COUNT:
		return false
	if _wood_in_reach(camps) >= _Constants.ENEMY_CAMP_LOW_WOOD:
		return false
	return ai._grid.forest.wood_on_side(_side()) > _wood_in_reach(camps)


func _side() -> int:
	return 1 if ai.team == GameManager.Team.ENEMY else -1


func _wood_in_reach(camps: Array[LumberCamp]) -> int:
	var seen: Dictionary = {}
	var total: int = 0
	for camp in camps:
		for cell in camp.trees():
			if not seen.has(cell):
				seen[cell] = true
				total += ai._grid.forest.wood_at(cell)
	return total


func _build_camp() -> void:
	var cell: Vector2i = _pick_camp_cell()
	if cell == NO_CELL or not EconomyManager.spend_coin(ai.team, _Constants.LUMBER_CAMP_COST):
		return
	var camp: LumberCamp = preload("res://scenes/lumber_camp.tscn").instantiate()
	camp.team = ai.team
	camp.total_cost = _Constants.LUMBER_CAMP_COST
	camp.global_position = ai._grid.grid_to_world(cell)
	ai.get_node("/root/Main/Structures").add_child(camp)
	DebugLog.log_command("AIController", "build", "lumber camp at %s" % str(cell))


## The spot with the most wood in range for the shortest and safest walk home.
func _pick_camp_cell() -> Vector2i:
	var building: Node2D = ai._combat._get_building()
	if building == null:
		return NO_CELL
	var home: Vector2i = ai._grid.world_to_grid(building.global_position)
	var forest: GridForest = ai._grid.forest
	var camps: Array[LumberCamp] = LumberCamp.of_team(ai.get_tree(), ai.team)
	var best: Vector2i = NO_CELL
	var best_score: float = 0.0
	var tried: Dictionary = {}
	for tree: Vector2i in forest.trees:
		if signi(tree.x) != _side() or not forest.is_exposed(tree):
			continue
		for offset: Vector2i in [Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, -2), Vector2i(0, 2)]:
			var cell: Vector2i = tree + offset
			# Every other cell is plenty, and keeps the search short.
			if tried.has(cell) or (cell.x + cell.y) % 2 != 0:
				continue
			tried[cell] = true
			if not _camp_cell_valid(cell, camps):
				continue
			var wood: int = 0
			for near in forest.trees_in_range(cell, _Constants.LUMBER_CAMP_RANGE_CELLS):
				var taken: bool = false
				for camp in camps:
					taken = taken or camp.reaches(near)
				if not taken:
					wood += forest.wood_at(near)
			var score: float = minf(wood, _Constants.ENEMY_CAMP_WOOD_CAP) \
				- Vector2(cell - home).length() * _Constants.ENEMY_CAMP_DISTANCE_COST
			# Closer to midfield than home: easy prey for raiders.
			score -= maxf(0.0, absf(home.x) - absf(cell.x)) * _Constants.ENEMY_CAMP_EXPOSURE_COST
			if wood > 0 and (best == NO_CELL or score > best_score):
				best_score = score
				best = cell
	return best


func _camp_cell_valid(cell: Vector2i, camps: Array[LumberCamp]) -> bool:
	if not ai._awareness._tower_cell_valid(cell):
		return false
	for camp in camps:
		if Vector2(camp.get_cell() - cell).length() < _Constants.LUMBER_CAMP_MIN_DISTANCE:
			return false
	return true


## How many miners should be chopping right now.
func _logger_target(miners: int) -> int:
	var stock: int = EconomyManager.get_timber(ai.team)
	if stock >= _Constants.ENEMY_TIMBER_PLENTY:
		return 0
	var wanted: int = maxi(1, roundi(miners * float(GameManager.get_ai_opener_data(ai.team).logger_share)))
	return mini(wanted, 1) if stock >= _Constants.ENEMY_TIMBER_PLENTY / 2 else wanted


func _assign_loggers() -> void:
	var miners: Array[Unit] = []
	var loggers: Array[Unit] = []
	for unit: Unit in ai.get_tree().get_nodes_in_group(ai._combat.team_name()):
		if not unit.data.is_miner or unit._state == Unit.State.DEAD:
			continue
		if unit.job == Unit.Job.TIMBER:
			loggers.append(unit)
		elif not unit.shelter_in_place:
			miners.append(unit)
	var target: int = _logger_target(miners.size() + loggers.size())
	while loggers.size() > target:
		# Back underground once the current load is handed in.
		var spare: Unit = loggers.pop_back()
		spare.job = Unit.Job.MINE
	if loggers.size() >= target or miners.size() <= 1:
		return
	# Emptiest gold bag first, surface before mine: the least work is lost.
	miners.sort_custom(func(a: Unit, b: Unit) -> bool:
		return _switch_cost(a) < _switch_cost(b))
	for unit in miners:
		var tree: Vector2i = unit._lumber.find_tree()
		if tree == NO_CELL:
			return
		if unit.chop_tree(tree):
			return  # one switch per tick keeps the gold flowing


func _switch_cost(unit: Unit) -> int:
	return unit.carried_coin + (30 if unit.is_underground else 0)
