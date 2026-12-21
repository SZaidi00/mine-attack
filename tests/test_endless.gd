extends GutTest

# Endless mode (EndlessDirector): a grace period with no enemy aggression or
# random events, then escalating waves march on the player's base; the enemy
# base can't fall and the survival time is tracked.

var _main: Node
var _director: EndlessDirector
var _prev_endless: bool


func before_all() -> void:
	seed(12345)
	GameManager.set_map_seed(12345)
	_prev_endless = GameManager.endless_mode
	GameManager.reset()
	GameManager.set_endless_mode(true)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	await get_tree().process_frame
	_director = _main.get_node_or_null("EndlessDirector")


func after_all() -> void:
	_main.free()
	GameManager.set_endless_mode(_prev_endless)
	GameManager.reset()
	GameManager.clear_map_seed()
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)


func test_main_adds_the_director_and_starts_in_grace() -> void:
	assert_not_null(_director, "main.gd adds Main/EndlessDirector in endless mode")
	assert_true(GameManager.endless_grace_active, "the match opens in the grace period")
	assert_almost_eq(_director.grace_left(), Constants.ENDLESS_GRACE_SEC, 2.0, "five quiet minutes")
	assert_false(WeatherManager.events_enabled, "no snowstorms during the grace")
	assert_false(WeatherManager.volcano_events_enabled, "no eruptions during the grace")
	assert_false(_main.get_node("World/GridWorld")._events.events_enabled, "no lava/cave-ins during the grace")


func test_enemy_base_is_invulnerable() -> void:
	var enemy: Node = _main.get_node("World/EnemyBuilding")
	var before: int = enemy._hp
	enemy.take_damage(1000)
	assert_eq(enemy._hp, before, "the enemy base can't be destroyed in endless mode")


func test_ai_holds_its_waves_during_the_grace() -> void:
	var ai: AIController = _main.get_node("AIController")
	ai._attack_tick = 0.0
	for i in range(10):
		ai._process(5.0)
	assert_eq(ai._attack_tick, 0.0, "the wave tick never advances during the grace")


func test_wave_scaling_escalates() -> void:
	assert_lt(EndlessDirector.wave_size(1), EndlessDirector.wave_size(10), "waves grow")
	assert_eq(EndlessDirector.wave_size(500), Constants.ENDLESS_WAVE_MAX, "wave size is capped")
	assert_gt(EndlessDirector.wave_interval(1), EndlessDirector.wave_interval(15), "waves come faster")
	assert_eq(EndlessDirector.wave_interval(500), Constants.ENDLESS_WAVE_INTERVAL_MIN, "interval floor")
	assert_false(EndlessDirector.wave_composition(1).has("archer"), "wave 1 is swordsmen")
	assert_true(EndlessDirector.wave_composition(8).has("dragon"), "late waves bring dragons")


func test_grace_end_releases_events_and_spawns_waves_at_the_player_base() -> void:
	_director.end_grace()
	assert_false(GameManager.endless_grace_active, "the horde phase begins")
	assert_true(WeatherManager.events_enabled, "weather resumes after the grace")
	var spawned := _director.spawn_wave()
	assert_eq(spawned, EndlessDirector.wave_size(1), "the whole first wave spawns")
	assert_eq(GameManager.endless_wave, 1, "wave counter advances")
	var raiders := get_tree().get_nodes_in_group(EndlessDirector.RAIDER_GROUP)
	assert_eq(raiders.size(), spawned, "raiders are tagged")
	var player_building: Node = _main.get_node("World/PlayerBuilding")
	for u in raiders:
		assert_eq(u.team, GameManager.Team.ENEMY, "raiders fight for the enemy")
		assert_eq(u._target_building, player_building, "every raider marches on the player's base")


func test_survival_time_counts_after_the_grace() -> void:
	_director.end_grace()
	var t0 := GameManager.endless_survived
	GameManager.match_time += 12.0
	_director._process(0.0)
	assert_almost_eq(GameManager.endless_survived, t0 + 12.0, 0.5, "survival time tracks match time")
