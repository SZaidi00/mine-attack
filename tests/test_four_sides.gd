extends GutTest

# Four sides on one map: keeps in a square, four equal mines in a row, and a
# live first-person match with four commanders. (Map fairness on many seeds:
# tools/round_map_check.tscn -- 0 200 4.)

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY
const THIRD := GameManager.Team.THIRD
const FOURTH := GameManager.Team.FOURTH
const Check := preload("res://tools/round_map_check.gd")

var _main: Node2D
var _grid: GridWorld
var _map: RoundMap
var _director: FirstPersonDirector
## Faction picks before this script: FactionManager.reset() keeps picks, so
## restore them by hand or every later script inherits these factions.
var _saved_factions: Array[String] = []


func before_all() -> void:
	_saved_factions = [FactionManager.player_faction_id, FactionManager.enemy_faction_id,
		FactionManager.third_faction_id, FactionManager.fourth_faction_id]
	GameManager.set_world_profile_request("round", 4)
	GameManager.set_map_seed(21)
	GameManager.set_first_person_mode(true)
	FactionManager.set_player_faction("industrial")
	FactionManager.pick_random_enemy_faction()
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	await wait_physics_frames(2)
	_grid = _main.get_node("World/GridWorld")
	_map = GridWorld.layout
	_director = _main.get_node("FirstPersonDirector")
	WeatherManager.events_enabled = false
	_director.commander.set_process(false)
	for commander: String in ["AIController", "ThirdCommander", "FourthCommander"]:
		_main.get_node(commander).set_process(false)


func after_all() -> void:
	_main.free()
	WeatherManager.events_enabled = true
	GameManager.set_first_person_mode(false)
	GameManager.set_world_profile_request("wide")
	GameManager.clear_map_seed()
	GridWorld.apply_world_profile(null)
	FactionManager.reset()
	FactionManager.player_faction_id = _saved_factions[0]
	FactionManager.enemy_faction_id = _saved_factions[1]
	FactionManager.third_faction_id = _saved_factions[2]
	FactionManager.fourth_faction_id = _saved_factions[3]


func test_four_sides_take_the_field() -> void:
	assert_eq(GameManager.teams, [PLAYER, ENEMY, THIRD, FOURTH] as Array[GameManager.Team])
	assert_eq(get_tree().get_nodes_in_group("mine_entries").size(), 4)
	assert_eq(_main.get_node("FourthCommander").team, FOURTH)
	var colors := {}
	for team in GameManager.teams:
		assert_not_null(_director.keep(team))
		assert_gt(Unit.allies(get_tree(), team).size(), 0, "starting miners")
		assert_not_null(FactionManager.get_faction(team))
		colors[GameManager.team_color(team)] = true
		colors[ArtStyle3D.team_color(team)] = true
	assert_eq(colors.size(), 8, "every side has its own color, in 2D and in 3D")


func test_every_march_is_fair() -> void:
	for map_seed in [21, 58, 79]:
		var map: RoundMap = RoundMap.roll(map_seed, 4)
		var grid: GridWorld = Check.build_grid(map, map_seed)
		var near: Array[float] = []
		var across: Array[float] = []
		for a in map.sides():
			for b in map.sides():
				if a != b:
					var walk: float = Check.walk(grid, map.gate_cell(a), map._nearest_wall(b, map.gate_cell(a)))
					(across if absi(a - b) == 2 else near).append(walk)
		assert_eq([near.size(), across.size()], [8, 4])
		assert_lt(Check.spread_of(near), 0.065, "seed %d: to both neighbours" % map_seed)
		assert_lt(Check.spread_of(across), 0.065, "seed %d: across the crater" % map_seed)
		assert_gt(across.min(), near.max())
		grid.free()
	GridWorld.apply_world_profile(_map)


func test_four_equal_mines_in_a_ring_of_walls() -> void:
	var untouched: GridWorld = Check.build_grid(_map, 21)
	var gold: Dictionary = {}
	for pos: Vector2i in untouched._cells:
		var owner: int = _map.mine_owner(pos)
		if owner != MapDefinition.NOBODY:
			gold[owner] = gold.get(owner, 0) + untouched._cells[pos].coin_value
	untouched.free()
	assert_eq(gold.size(), 4)
	assert_eq(gold.values().min(), gold.values().max(), "gold")
	assert_eq(_grid.mine_walls.size(), 4)
	for team in _map.sides():
		assert_eq(_grid.mine_walls.filter(func(w: MineWall) -> bool: return team in w.teams).size(), 2)
	assert_eq(_map.groves.border.size(), 4, "a forest between every two neighbours")
	assert_eq(_map.surface_gold().size(), 4 * Constants.ROUND_CRATER_GOLD)


func test_a_side_fills_up_to_its_limit() -> void:
	assert_eq(GameManager.unit_limit(), Constants.MAX_UNITS_FOUR_SIDES)
	var free: int = GameManager.unit_limit() - EconomyManager.get_population(FOURTH)
	assert_true(EconomyManager.can_add_population(FOURTH, free))
	assert_false(EconomyManager.can_add_population(FOURTH, free + 1))


func test_commanders_start_against_a_neighbour_and_prefer_near_ones() -> void:
	AIBeliefSystem.reset()
	GameManager._rivals.clear()
	var attacked := {}
	for team in GameManager.teams:
		var ai: AIController = _director.commander if team == PLAYER else \
			_main.get_node(["", "AIController", "ThirdCommander", "FourthCommander"][team])
		var rival := AIRival.new(ai)
		rival.run()
		var chosen: GameManager.Team = GameManager.rival_of(team)
		attacked[chosen] = true
		assert_ne(absi(chosen - team), 2, "not the one across the crater")
		var opposite := (team + 2) % 4 as GameManager.Team
		assert_gt(rival.score(chosen), rival.score(opposite))
	assert_eq(attacked.size(), 4, "everyone starts with one attacker")
	GameManager._rivals.clear()


func test_every_rival_is_on_the_screen() -> void:
	var row: Node = _main.get_node("UI/HUD")._enemy_hp_label.get_parent()
	assert_eq(row.get_node("ThirdFactionLabel").text, "Purple")
	assert_eq(row.get_node("FourthFactionLabel").text, "Green")
	assert_gt(row.get_node("FourthHPLabel").get_index(), row.get_node("ThirdHPLabel").get_index())
	_director.keep(FOURTH).hp_changed.emit(123, 5000)
	assert_eq(row.get_node("FourthHPLabel").text, "123")
	var hud: FirstPersonHud = autofree(FirstPersonHud.new())
	hud.view = autofree(FirstPersonView.new())
	hud.director = _director
	hud.view.director = _director
	add_child(hud)
	hud._update_war()
	assert_eq(hud._more_keeps.keys(), [THIRD, FOURTH])
	assert_eq(hud._more_keeps[FOURTH].value, 1.0)


func test_the_last_of_four_keeps_wins() -> void:
	watch_signals(GameManager)
	for team in [ENEMY, THIRD]:
		GameManager.eliminate(team)
	assert_signal_not_emitted(GameManager, "game_over")
	assert_eq(GameManager.enemies_of(PLAYER), [FOURTH] as Array[GameManager.Team])
	GameManager.eliminate(PLAYER)
	assert_signal_emitted_with_parameters(GameManager, "game_over", [FOURTH])
	GameManager.fallen_teams.clear()
	GameManager.game_active = true


func test_meteors_visit_all_four_sides() -> void:
	var scatter := MeteorScatter.new()
	var grid: GridWorld = get_tree().root.get_node("Main/World/GridWorld")
	var share: Dictionary = {}
	for i in range(20):
		var side: int = GridWorld.layout.ground_owner(scatter.next_cell(grid))
		share[side] = share.get(side, 0) + 1
	assert_eq(share.size(), 4)
	for side: int in share:
		assert_eq(share[side], 5)
