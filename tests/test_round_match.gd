extends GutTest

# A live match on the round map: three keeps, three commanders, and miners who
# get to their own mine and back although it lies somewhere else.

const TEAMS: Array[GameManager.Team] = [
	GameManager.Team.PLAYER, GameManager.Team.ENEMY, GameManager.Team.THIRD]

var _main: Node2D
var _grid: GridWorld


func before_all() -> void:
	GameManager.set_world_profile_request("round")
	GameManager.set_map_seed(11)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	await wait_physics_frames(2)
	_grid = _main.get_node("World/GridWorld")
	WeatherManager.events_enabled = false


func after_all() -> void:
	_main.free()
	WeatherManager.events_enabled = true
	GameManager.set_world_profile_request("wide")
	GameManager.clear_map_seed()
	GridWorld.apply_world_profile(null)


func test_three_sides_take_the_field() -> void:
	assert_eq(GameManager.teams, TEAMS)
	var keeps: Array = get_tree().get_nodes_in_group("buildings").map(func(b: Node) -> int: return b.team)
	keeps.sort()
	assert_eq(keeps, [0, 1, 2])
	assert_eq(get_tree().get_nodes_in_group("mine_entries").size(), 3)
	assert_eq(_main.get_node("ThirdCommander").team, GameManager.Team.THIRD)
	for team in TEAMS:
		assert_gt(Unit.allies(get_tree(), team).size(), 0, "starting miners")


func test_miners_reach_their_own_mine_and_come_back() -> void:
	for team in TEAMS:
		var entry: Node2D = _entry(team)
		var miner: Unit = Unit.allies(get_tree(), team)[0]
		miner.is_underground = false
		miner.global_position = entry.get_surface_position()
		miner.climb_down_ladder()
		await wait_until(func() -> bool: return miner.is_underground and miner._state != Unit.State.CLIMB_DOWN, 8.0)
		assert_true(miner.is_underground)
		assert_eq(GridWorld.layout.mine_owner(_grid.world_to_grid(miner.global_position)), team, "its own mine")
		miner.carried_coin = 10
		miner.climb_up_ladder()
		await wait_until(func() -> bool: return not miner.is_underground, 8.0)
		assert_false(miner.is_underground)
		assert_lt(miner.global_position.distance_to(entry.get_surface_position()), 64.0, "back at its entrance")


func test_the_climb_is_equally_long_for_all() -> void:
	var climbs: Array = TEAMS.map(func(team: int) -> float:
		var entry: Node2D = _entry(team)
		return entry.get_climb_top().distance_to(entry.get_ladder_bottom()))
	assert_eq(climbs.min(), climbs.max())


func test_a_wall_segment_closes_only_its_own_cell() -> void:
	var gate: Vector2i = GridWorld.layout.gate_cell(GameManager.Team.PLAYER)
	assert_eq(GridWorld.layout.cells_barred_by_wall(gate), [gate] as Array[Vector2i])


func test_the_minimap_and_camera_cover_the_whole_board() -> void:
	var minimap: Control = _main.get_node("UI/HUD/Minimap")
	assert_eq(minimap._cols, 133)
	assert_eq(minimap._rows, 128)
	for team in TEAMS:
		var world: Vector2 = _grid.grid_to_world(GridWorld.layout.keep_cell(team))
		var spot: Vector2 = minimap.world_to_map(world)
		assert_true(Rect2(Vector2.ZERO, minimap.size).has_point(spot))
		assert_lt(minimap.map_to_world(spot).distance_to(world), 64.0)


func _entry(team: int) -> Node2D:
	for entry in get_tree().get_nodes_in_group("mine_entries"):
		if entry.team == team:
			return entry
	return null


func test_scouts_and_pincers_come_from_their_own_side() -> void:
	var layout: MapDefinition = GridWorld.layout
	for team in TEAMS:
		for rival in TEAMS:
			if rival == team:
				continue
			var keep: Vector2 = _grid.grid_to_world(layout.keep_cell(rival))
			var home: Vector2 = _grid.grid_to_world(layout.keep_cell(team))
			for along: float in [0.0, 0.5, 1.0]:
				var spot: Vector2 = layout.lookout(team, keep, along)
				assert_lt(spot.distance_to(home), keep.distance_to(home), "never behind the rival's keep")


func test_the_minimap_keeps_the_boards_shape() -> void:
	var minimap: Control = _main.get_node("UI/HUD/Minimap")
	assert_almost_eq(minimap.size.x / minimap.size.y, 133.0 / 128.0, 0.05)


func test_a_miner_sent_to_the_crater_works_it_until_it_is_empty() -> void:
	var gold: Array[Vector2i] = GridWorld.layout.surface_gold()
	var miner: Unit = Unit.allies(get_tree(), GameManager.Team.PLAYER)[0]
	miner.carried_coin = 0
	miner.is_underground = false
	miner.global_position = _grid.grid_to_world(GridWorld.layout.gate_cell(GameManager.Team.PLAYER))
	miner.mine_cell(gold[0])
	assert_eq(miner._state, Unit.State.MINE, "no detour through the mine")
	miner.global_position = _grid.grid_to_world(_grid.nearest_walkable_cell(gold[0] + Vector2i(0, 1), 2))
	await wait_until(func() -> bool: return miner.carried_coin > miner.data.carry_capacity, 12.0)
	assert_gt(miner.carried_coin, miner.data.carry_capacity, "loose gold: a bigger load than in the mine")
	for rock in gold:
		_grid.damage_cell(rock, 100000, 1)
		assert_eq(_grid.get_cell(rock).type, GridWorld.CellType.SURFACE_GROUND, "leaves open ground")
		assert_true(_grid.is_walkable(rock))
	miner.carried_coin = 0
	miner._mining._handle_idle_miner()
	assert_eq(miner._state, Unit.State.CLIMB_DOWN, "back to the mine")
	assert_eq(miner.bag_size(), miner.data.carry_capacity)


func test_the_training_queue_stays_clear_of_the_minimap() -> void:
	var hud: Control = _main.get_node("UI/HUD")
	assert_gte(hud.get_node("QueuePanel").offset_top, hud.get_node("Minimap").offset_bottom)


func test_brute_earns_more_only_in_a_three_way_match() -> void:
	var side: GameManager.Team = GameManager.Team.THIRD
	var was: String = FactionManager.third_faction_id
	var enemy_was: String = FactionManager.enemy_faction_id
	FactionManager.third_faction_id = "brute"
	var more: float = Constants.ROUND_FACTION_INCOME["brute"]
	assert_eq(FactionManager.get_income_multiplier(side), more)
	var miner: Unit = Unit.allies(get_tree(), side)[0]
	miner.carried_coin = 50
	var before: int = EconomyManager.get_coin(side)
	for keep in get_tree().get_nodes_in_group("buildings"):
		if keep.team == side:
			keep.deposit(miner)
	assert_eq(EconomyManager.get_coin(side) - before, roundi(50 * more * GameManager.get_ai_coin_multiplier(side)))
	var sides: Array[GameManager.Team] = GameManager.teams
	GameManager.teams = [GameManager.Team.PLAYER, GameManager.Team.ENEMY]
	FactionManager.enemy_faction_id = "brute"
	assert_eq(FactionManager.get_income_multiplier(GameManager.Team.ENEMY), 1.0, "a duel keeps its balance")
	GameManager.teams = sides
	FactionManager.enemy_faction_id = enemy_was
	FactionManager.third_faction_id = "industrial"
	assert_eq(FactionManager.get_income_multiplier(side), 1.0)
	FactionManager.third_faction_id = was
