extends GutTest

# Who is in the match, who fights whom, and when it ends. Runs the shared
# state with three sides; nothing here needs a map.

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY
const THIRD := GameManager.Team.THIRD

var _winner: int = -1


func before_each() -> void:
	_winner = -1
	GameManager.game_over.connect(_on_game_over)
	_play_with([PLAYER, ENEMY, THIRD])


func after_each() -> void:
	GameManager.game_over.disconnect(_on_game_over)
	FactionManager.third_faction_id = ""
	_play_with([PLAYER, ENEMY])


func _on_game_over(winner: GameManager.Team) -> void:
	_winner = winner


func _play_with(sides: Array[GameManager.Team]) -> void:
	GameManager.teams = sides
	GameManager.reset()
	FactionManager.reset()
	EconomyManager.reset()
	ResearchManager.reset()
	AIBeliefSystem.reset()


func test_two_sides_are_the_default() -> void:
	_play_with([PLAYER, ENEMY])
	assert_eq(GameManager.enemies_of(PLAYER), [ENEMY] as Array[GameManager.Team])
	assert_eq(GameManager.enemies_of(ENEMY), [PLAYER] as Array[GameManager.Team])
	assert_eq(GameManager.rival_of(PLAYER), ENEMY)
	GameManager.eliminate(ENEMY)
	assert_eq(_winner, PLAYER, "one keep falls and the other side wins")


func test_the_last_of_three_keeps_wins() -> void:
	assert_eq(GameManager.enemies_of(THIRD), [PLAYER, ENEMY] as Array[GameManager.Team])
	GameManager.eliminate(PLAYER)
	assert_eq(_winner, -1, "two sides still stand")
	assert_true(GameManager.game_active)
	assert_eq(GameManager.enemies_of(THIRD), [ENEMY] as Array[GameManager.Team], "a fallen side is no longer an enemy")
	assert_eq(GameManager.rival_of(ENEMY), THIRD)
	GameManager.eliminate(PLAYER)
	assert_eq(_winner, -1, "falling twice counts once")
	GameManager.eliminate(ENEMY)
	assert_eq(_winner, THIRD)
	assert_false(GameManager.game_active)


func test_a_new_match_brings_everyone_back() -> void:
	GameManager.eliminate(PLAYER)
	GameManager.reset()
	assert_eq(GameManager.enemies_of(ENEMY).size(), 2)


func test_every_side_has_its_own_money_research_and_faction() -> void:
	FactionManager.third_faction_id = "industrial"
	EconomyManager.reset()
	assert_eq(EconomyManager.get_coin(THIRD), Constants.STARTING_COIN + FactionManager.get_faction(THIRD).starting_gold_bonus)
	var before: Array = [EconomyManager.get_coin(PLAYER), EconomyManager.get_coin(ENEMY)]
	EconomyManager.add_coin(THIRD, 1000)
	assert_eq([EconomyManager.get_coin(PLAYER), EconomyManager.get_coin(ENEMY)], before, "nobody else gets it")
	assert_true(EconomyManager.upgrade_miner(THIRD))
	assert_eq(EconomyManager.get_miner_level(THIRD), 2)
	assert_eq(EconomyManager.get_miner_level(ENEMY), 1)
	assert_true(ResearchManager.start_research(THIRD, "deep_delve"))
	assert_true(ResearchManager.is_researching(THIRD))
	assert_false(ResearchManager.is_researching(PLAYER))
	FactionManager.identify_faction(THIRD)
	assert_false(FactionManager.is_faction_identified(ENEMY))


func test_per_team_copies_containers() -> void:
	var state: Dictionary = GameManager.per_team([])
	state[PLAYER].append(1)
	assert_eq(state[THIRD], [], "sides never share one array")


func test_shared_effects_take_the_best_bonus() -> void:
	ResearchManager._levels[THIRD]["weather_alert"] = 1
	var all: float = ResearchManager.best_stat_bonus(GameManager.teams, "weather_warning_bonus")
	assert_gt(all, 0.0)
	assert_eq(all, ResearchManager.get_stat_bonus(THIRD, "weather_warning_bonus"))
	assert_eq(ResearchManager.best_stat_bonus(GameManager.enemies_of(THIRD), "weather_warning_bonus"), 0.0)


func test_the_two_halves_of_the_map() -> void:
	var map: MapDefinition = GridWorld.layout
	assert_eq(map.home_direction(PLAYER), Vector2.LEFT)
	assert_eq(map.home_direction(ENEMY), Vector2.RIGHT)
	assert_eq(map.ground_owner(Vector2i(-1, -5)), PLAYER)
	assert_eq(map.ground_owner(Vector2i(1, -5)), ENEMY)
	assert_eq(map.mine_owner(Vector2i(1, 5)), MapDefinition.NOBODY, "the wall between the mines")
	assert_true(PlacementRules.on_own_half(PLAYER, Vector2i(-2, 0)))
	assert_false(PlacementRules.on_own_half(PLAYER, Vector2i(-1, 0)), "the middle belongs to nobody")
	assert_false(PlacementRules.on_own_half(ENEMY, Vector2i(1, 0)))
	assert_true(PlacementRules.on_own_half(ENEMY, Vector2i(2, 0)))


func test_every_side_looks_different() -> void:
	var colors := {}
	for team in GameManager.teams:
		colors[GameManager.team_color(team)] = true
	assert_eq(colors.size(), 3)


func test_scouting_tells_only_the_scouts_side() -> void:
	FactionManager.third_faction_id = "brute"
	watch_signals(FactionManager)
	FactionManager.identify_faction(THIRD, ENEMY)
	assert_true(FactionManager.is_faction_identified(THIRD, ENEMY))
	assert_false(FactionManager.is_faction_identified(THIRD), "red scouting purple tells the player nothing")
	assert_signal_not_emitted(FactionManager, "faction_identified")
	FactionManager.identify_faction(THIRD, PLAYER)
	assert_true(FactionManager.is_faction_identified(THIRD))
	assert_signal_emit_count(FactionManager, "faction_identified", 1)
	FactionManager.reset()
	assert_false(FactionManager.is_faction_identified(THIRD, ENEMY), "forgotten in the next match")


func test_three_sides_play_three_different_factions() -> void:
	var saved := [FactionManager.player_faction_id, FactionManager.enemy_faction_id]
	FactionManager.player_faction_id = "brute"
	for i in range(10):
		FactionManager.pick_random_enemy_faction()
		var picks: Array = ["brute", FactionManager.enemy_faction_id, FactionManager.third_faction_id]
		picks.sort()
		assert_eq(picks, ["arcane", "brute", "industrial"])
	FactionManager.player_faction_id = saved[0]
	FactionManager.enemy_faction_id = saved[1]


func test_the_third_side_is_a_full_ai_side() -> void:
	assert_true(GameManager.is_ai_team(THIRD))
	assert_false(GameManager.is_ai_team(PLAYER), "the human's side, outside first person")
	GameManager.openers[THIRD] = "rush"
	assert_eq(GameManager.get_ai_opener(THIRD), "rush")
	assert_eq(GameManager.ai_opener, "balanced", "each side has its own opener")
	GameManager.openers[THIRD] = "balanced"
	assert_eq(GameManager.art_side(THIRD), ENEMY, "2D art: anyone but the player looks hostile")


func test_each_side_has_its_own_color() -> void:
	var colorblind: bool = SettingsManager.get_colorblind()
	for mode: bool in [false, true]:
		SettingsManager.set_colorblind(mode)
		for pair: Array in [[PLAYER, ENEMY], [PLAYER, THIRD], [ENEMY, THIRD]]:
			for color_of: Callable in [ArtStyle3D.team_color, UIThemeTokens.team_color]:
				var a: Color = color_of.call(pair[0])
				var b: Color = color_of.call(pair[1])
				assert_gt(Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length(), 0.3)
	SettingsManager.set_colorblind(colorblind)
