extends GutTest

# Timber economy on a live match: camps, loggers, the player's orders and job
# panel, and the commander's lumber plan. The forest itself is covered by
# test_forest.gd.

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY

var _main: Node
var _grid: GridWorld
var _pc: PlayerController
var _ai: AIController
var _forest: GridForest


func before_all() -> void:
	GameManager.set_map_seed(4242)
	WeatherManager.set_weather_events_enabled(false)
	WeatherManager.set_volcano_events_enabled(false)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_grid = _main.get_node("World/GridWorld")
	_grid.set_dynamic_events_enabled(false)
	_pc = _main.get_node("PlayerController")
	_ai = _main.get_node("AIController")
	_ai.set_process(false)
	_forest = _grid.forest
	await wait_physics_frames(2)


func after_all() -> void:
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)
	GameManager.clear_map_seed()
	_main.free()


func before_each() -> void:
	for unit in _main.get_node("Units").get_children():
		unit.free()
	MatchFixture.free_structures(get_tree())
	EconomyManager.reset()
	_forest.generate()
	_base(PLAYER).clear_miner_rally()
	_pc._selection._select_units([])


func _base(team: int) -> Node2D:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.team == team:
			return b
	return null


func _miner(team: int, pos: Vector2) -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/miner.tres").duplicate(true)
	unit.team = team as GameManager.Team
	unit.position = pos
	_main.get_node("Units").add_child(unit)
	unit.job = Unit.Job.NONE
	return unit


## A standing camp beside the biggest cluster of a side, found by the AI's own
## site search.
func _camp(team: int) -> LumberCamp:
	var cell: Vector2i = _site(team)
	var camp: LumberCamp = load("res://scenes/lumber_camp.tscn").instantiate()
	camp.team = team as GameManager.Team
	camp.position = _grid.grid_to_world(cell)
	_main.get_node("Structures").add_child(camp)
	camp._is_built = true
	return camp


func _site(team: int) -> Vector2i:
	if team == ENEMY:
		return _ai._lumber._pick_camp_cell()
	for tree: Vector2i in _forest.trees:
		for dx in [-2, 2]:
			var cell: Vector2i = tree + Vector2i(dx, 0)
			if tree.x < 0 and _pc._build_placement._placement_error("lumber_camp", cell) == "":
				return cell
	return Vector2i(-9999, -9999)


func _exposed_tree(camp: LumberCamp) -> Vector2i:
	for cell in camp.trees():
		if _forest.is_exposed(cell):
			return cell
	return GridForest.NO_CELL


func _run(unit: Unit, seconds: float, until: Callable) -> bool:
	var left: float = seconds
	while left > 0.0:
		unit._process(0.05)
		left -= 0.05
		if until.call():
			return true
	return false


# ─── Wallet and camp ───

func test_wallets_are_separate() -> void:
	assert_eq(EconomyManager.get_timber(PLAYER), Constants.STARTING_TIMBER)
	assert_false(EconomyManager.spend_timber(PLAYER, Constants.STARTING_TIMBER + 1), "no debt")
	assert_true(EconomyManager.spend_timber(PLAYER, 50))
	assert_eq(EconomyManager.get_timber(PLAYER), Constants.STARTING_TIMBER - 50)
	assert_eq(EconomyManager.get_coin(PLAYER), Constants.STARTING_COIN, "gold is untouched")
	assert_eq(EconomyManager.get_timber(ENEMY), Constants.STARTING_TIMBER, "so is the other team")


func test_camp_costs_gold_only() -> void:
	EconomyManager.spend_timber(PLAYER, Constants.STARTING_TIMBER)
	var at: Vector2 = _grid.grid_to_world(_site(PLAYER))
	assert_true(_pc.try_place_structure("lumber_camp", at), "an empty timber store never locks a side out of wood")
	assert_eq(EconomyManager.get_coin(PLAYER), Constants.STARTING_COIN - Constants.LUMBER_CAMP_COST)


func test_camp_placement_rules() -> void:
	EconomyManager.add_coin(PLAYER, 5000)
	var place: PlayerBuildPlacement = _pc._build_placement
	var site: Vector2i = _site(PLAYER)
	assert_eq(place._placement_error("lumber_camp", Vector2i(4, -2)), "own half of the map only")
	assert_eq(place._placement_error("lumber_camp", Vector2i(-20, 5)), "must be placed on the surface")
	var tree: Vector2i = _forest.trees.keys()[0]
	assert_eq(place._placement_error("lumber_camp", tree), "trees in the way")
	assert_eq(place._placement_error("tower", tree), "trees in the way", "nothing is built on top of a tree")
	assert_true(_pc.try_place_structure("lumber_camp", _grid.grid_to_world(site)))
	assert_eq(place._placement_error("lumber_camp", site + Vector2i(0, 1)), "too close to another camp") \
		if not _forest.has_tree(site + Vector2i(0, 1)) else pass_test("neighbor is a tree")
	for cell: Vector2i in _forest.trees.keys():
		_forest.chop(cell, 1000)
	_forest.stumps.clear()
	assert_eq(place._placement_error("lumber_camp", site + Vector2i(20, 0)), "no trees in range")


# ─── Loggers ───

func test_logger_chops_and_delivers() -> void:
	var camp: LumberCamp = _camp(PLAYER)
	var tree: Vector2i = _exposed_tree(camp)
	var logger: Unit = _miner(PLAYER, camp.global_position)
	assert_true(logger.chop_tree(tree))
	assert_eq(logger.job, Unit.Job.TIMBER)
	assert_true(_run(logger, 40.0, func() -> bool: return logger.carried_timber >= logger._lumber.capacity()), "the pack fills up")
	assert_true(_run(logger, 40.0, func() -> bool: return EconomyManager.get_timber(PLAYER) > Constants.STARTING_TIMBER), "and is delivered")
	assert_eq(EconomyManager.get_timber(PLAYER), Constants.STARTING_TIMBER + logger._lumber.capacity())
	assert_eq(logger.carried_timber, 0)
	assert_true(_run(logger, 30.0, func() -> bool: return logger._state == Unit.State.CHOP), "then it goes back to work by itself")


func test_no_camp_no_chopping() -> void:
	var logger: Unit = _miner(PLAYER, _base(PLAYER).global_position)
	assert_false(logger.chop_tree(_forest.trees.keys()[0]))
	assert_eq(logger.job, Unit.Job.NONE)


func test_loggers_stop_when_the_camp_falls() -> void:
	var camp: LumberCamp = _camp(PLAYER)
	var logger: Unit = _miner(PLAYER, camp.global_position)
	logger.chop_tree(_exposed_tree(camp))
	_base(PLAYER).set_miner_rally_timber(_exposed_tree(camp))
	camp.take_damage(camp.max_hp)
	assert_eq(_base(PLAYER).get_miner_rally(), 0, "new miners are no longer sent there")
	assert_true(_run(logger, 60.0, func() -> bool: return logger.job == Unit.Job.NONE), "the logger ends up waiting for orders")


func test_logger_moves_on_when_its_tree_burns() -> void:
	var camp: LumberCamp = _camp(PLAYER)
	var logger: Unit = _miner(PLAYER, camp.global_position)
	var tree: Vector2i = _exposed_tree(camp)
	logger.chop_tree(tree)
	_forest.ignite(tree)
	assert_true(_run(logger, 5.0, func() -> bool: return logger._state == Unit.State.CHOP and logger._target_cell != tree),
		"it picks another tree instead of standing in the fire")


# ─── Player orders and the job panel ───

func test_right_click_on_a_tree_sends_miners_to_chop() -> void:
	var camp: LumberCamp = _camp(PLAYER)
	var tree: Vector2i = _exposed_tree(camp)
	assert_eq(_pc.workers.tree_target(_grid.grid_to_world(tree)), tree)
	assert_eq(_pc.workers.tree_target(camp.global_position), PlayerWorkers.nearest_tree(camp), "a click on the camp works too")
	assert_true(_pc.workers.has_camp_for(tree))
	assert_eq(_pc.workers.tree_target(_base(PLAYER).global_position), GridForest.NO_CELL)


func test_new_miners_follow_a_timber_rally() -> void:
	var camp: LumberCamp = _camp(PLAYER)
	_pc._selected_base = _base(PLAYER)
	_pc._commands.set_rally_at(_grid.grid_to_world(_exposed_tree(camp)))
	assert_eq(_base(PLAYER).get_miner_rally(), 3, "TIMBER")
	var miner: Unit = _miner(PLAYER, _base(PLAYER).global_position + Vector2(0, 40))
	_base(PLAYER)._dispatch_new_miner(miner)
	assert_eq(miner.job, Unit.Job.TIMBER)
	_pc._selected_base = null


func test_job_panel_moves_workers() -> void:
	var a: Unit = _miner(PLAYER, _base(PLAYER).global_position + Vector2(0, 40))
	var b: Unit = _miner(PLAYER, _base(PLAYER).global_position + Vector2(20, 40))
	assert_ne(_pc.workers.add_to(Unit.Job.TIMBER), "", "no camp: the button says why")
	var camp: LumberCamp = _camp(PLAYER)
	assert_eq(_pc.workers.add_to(Unit.Job.TIMBER), "")
	assert_eq(_pc.workers.on_job(Unit.Job.TIMBER).size(), 1)
	assert_eq(_pc.workers.add_to(Unit.Job.MINE), "")
	assert_eq(_pc.workers.on_job(Unit.Job.MINE).size(), 1, "the waiting miner goes before the logger is pulled off")
	assert_eq(_pc.workers.add_to(Unit.Job.TIMBER), "")
	assert_eq(_pc.workers.on_job(Unit.Job.TIMBER).size(), 2, "with nobody waiting it takes one from gold")
	_pc.workers.remove_from(Unit.Job.TIMBER)
	assert_eq(_pc.workers.on_job(Unit.Job.NONE).size(), 1)
	assert_ne(a.job, b.job)
	assert_not_null(camp)


func test_new_miner_switch_cycles() -> void:
	var base: Node2D = _base(PLAYER)
	_pc.workers.cycle_new_miners()
	assert_eq(base.get_miner_rally(), 1, "gold")
	assert_ne(_pc.workers.cycle_new_miners(), "", "without a camp it skips timber and says why")
	assert_eq(base.get_miner_rally(), 0)
	_camp(PLAYER)
	_pc.workers.cycle_new_miners()
	assert_eq(_pc.workers.cycle_new_miners(), "")
	assert_eq(base.get_miner_rally(), 3, "timber")


# ─── The commander ───

func test_commander_builds_a_camp_and_staffs_it() -> void:
	for i in range(6):
		var unit: Unit = _miner(ENEMY, _base(ENEMY).global_position + Vector2(i * 10, 40))
		unit.job = Unit.Job.MINE
	_ai._lumber._run_lumber()
	var camps: Array[LumberCamp] = LumberCamp.of_team(get_tree(), ENEMY)
	assert_eq(camps.size(), 1)
	assert_gt(camps[0].get_cell().x, 0, "on its own half")
	assert_gt(camps[0].trees().size(), 5, "beside a real grove")
	camps[0]._is_built = true
	for i in range(8):
		_ai._lumber._run_lumber()
	assert_eq(_loggers(), _ai._lumber._logger_target(6), "its share of the crew chops")
	assert_between(_loggers(), 1, 3)
	EconomyManager.add_timber(ENEMY, Constants.ENEMY_TIMBER_PLENTY)
	_ai._lumber._run_lumber()
	assert_eq(_loggers(), 0, "with a full store everyone digs gold")


func _loggers() -> int:
	return get_tree().get_nodes_in_group("enemy").filter(func(u: Unit) -> bool: return u.job == Unit.Job.TIMBER).size()


func test_commander_waits_for_a_crew() -> void:
	_miner(ENEMY, _base(ENEMY).global_position)
	_ai._lumber._run_lumber()
	assert_eq(LumberCamp.of_team(get_tree(), ENEMY).size(), 0, "two miners dig gold first")


# ─── Research refund loop (froze a match) ───

func test_picking_a_pending_technology_costs_nothing() -> void:
	ResearchManager.reset()
	EconomyManager.add_coin(ENEMY, 5000)
	watch_signals(EconomyManager)
	assert_true(ResearchManager.start_research(ENEMY, "surface_war"))
	var coin: int = EconomyManager.get_coin(ENEMY)
	assert_false(ResearchManager.start_research(ENEMY, "surface_war"))
	assert_eq(EconomyManager.get_coin(ENEMY), coin)
	assert_signal_emit_count(EconomyManager, "coin_changed", 1, "no spend-and-refund that would wake the AI again")
	ResearchManager.reset()
