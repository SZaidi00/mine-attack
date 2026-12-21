extends GutTest

# Elite AI tactics (AIEliteTactics): HARD, NIGHTMARE and GODLY each add
# behaviors on top of the tier below, beyond their rate multipliers.

const PLAYER: int = 0
const ENEMY: int = 1
const _Constants = preload("res://scripts/autoload/constants.gd")

var _main: Node
var _units: Node
var _ai: AIController


func before_all() -> void:
	seed(12345)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_units = _main.get_node("Units")
	_ai = _main.get_node("AIController") as AIController


func after_all() -> void:
	_main.free()


func after_each() -> void:
	GameManager.set_difficulty(GameManager.Difficulty.NORMAL)
	_ai._aggression_level = "balanced"
	_ai._base_threatened = false


func _spawn(tres: String, team: int, pos: Vector2) -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/%s.tres" % tres).duplicate(true)
	unit.team = team
	unit.position = pos
	_units.add_child(unit)
	autofree(unit)
	return unit


func _building(team: int) -> Node2D:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.get("team") == team:
			return b
	return null


func test_each_hard_tier_has_its_own_behavior_tier() -> void:
	var tiers: Array = []
	for d in [GameManager.Difficulty.HARD, GameManager.Difficulty.NIGHTMARE, GameManager.Difficulty.GODLY]:
		GameManager.set_difficulty(d)
		tiers.append(GameManager.get_ai_smarts())
	assert_eq(tiers, [3, 4, 5], "Hard, Nightmare and Godly no longer share one tier")


func test_hard_raids_bigger_and_more_often() -> void:
	GameManager.set_difficulty(GameManager.Difficulty.NORMAL)
	var normal_size := AIEliteTactics.raid_size()
	var normal_interval := AIEliteTactics.harass_interval()
	GameManager.set_difficulty(GameManager.Difficulty.HARD)
	assert_gt(AIEliteTactics.raid_size(), normal_size)
	assert_lt(AIEliteTactics.harass_interval(), normal_interval)


func test_hard_times_storm_strikes_for_the_storm_end() -> void:
	GameManager.set_difficulty(GameManager.Difficulty.NORMAL)
	assert_false(AIEliteTactics.strikes_at_storm_end(), "Normal strikes as the storm hits")
	GameManager.set_difficulty(GameManager.Difficulty.HARD)
	assert_true(AIEliteTactics.strikes_at_storm_end(), "Hard waits out its own frost march")


func test_nightmare_focus_fire_prefers_the_dangerous_target() -> void:
	var wizard := _spawn("wizard", PLAYER, Vector2(-200, -64))
	var swordsman := _spawn("swordsman", PLAYER, Vector2(-240, -64))
	swordsman.hp = swordsman.data.max_hp * 0.8
	GameManager.set_difficulty(GameManager.Difficulty.NORMAL)
	assert_gt(AIEliteTactics.focus_score(swordsman, 1), AIEliteTactics.focus_score(wizard, 1),
		"below tier 4 an even tally falls to the wounded target")
	GameManager.set_difficulty(GameManager.Difficulty.NIGHTMARE)
	assert_gt(AIEliteTactics.focus_score(wizard, 1), AIEliteTactics.focus_score(swordsman, 1),
		"Nightmare focuses the caster first")
	assert_gt(AIEliteTactics.focus_score(swordsman, 3), AIEliteTactics.focus_score(wizard, 1),
		"but a brawl the army already committed to still wins")


func test_nightmare_waves_split_into_a_pincer() -> void:
	var target := _building(PLAYER)
	GameManager.set_difficulty(GameManager.Difficulty.HARD)
	assert_eq(_ai._elite.pincer_waypoint(0, 8, target), Vector2.INF, "Hard marches straight")
	GameManager.set_difficulty(GameManager.Difficulty.NIGHTMARE)
	assert_eq(_ai._elite.pincer_waypoint(0, 3, target), Vector2.INF, "too few marchers to split")
	var grid: GridWorld = _main.get_node("World/GridWorld")
	var upper: Vector2 = _ai._elite.pincer_waypoint(0, 8, target)
	var lower: Vector2 = _ai._elite.pincer_waypoint(1, 8, target)
	assert_ne(upper, Vector2.INF)
	assert_ne(lower, Vector2.INF)
	assert_lt(upper.y, target.global_position.y, "one prong swings over the top lane")
	assert_gt(lower.y, target.global_position.y - 1.0, "the other takes the bottom lane")
	assert_true(grid.is_walkable(grid.world_to_grid(upper)) and grid.is_walkable(grid.world_to_grid(lower)))
	# A marcher routed through a flank keeps the base attack queued behind it.
	var marcher := _spawn("swordsman", ENEMY, _building(ENEMY).global_position + Vector2(-200, 0))
	await get_tree().process_frame
	_ai._elite.send_marcher(marcher, 0, 8, target)
	assert_eq(marcher._order_queue.size(), 1, "the base attack waits behind the flank move")


func test_godly_streams_reinforcements_into_a_live_wave() -> void:
	var home := _building(ENEMY)
	var target := _building(PLAYER)
	GameManager.set_difficulty(GameManager.Difficulty.GODLY)
	_ai._last_wave_launched_at = GameManager.match_time
	var front: Array = []
	for i in range(3):
		var u := _spawn("swordsman", ENEMY, target.global_position + Vector2(120, i * 32))
		front.append(u)
	var idle: Array = []
	for i in range(4):
		idle.append(_spawn("swordsman", ENEMY, home.global_position + Vector2(-160, i * 32 - 48)))
	await get_tree().process_frame
	for u in front:
		u.attack_building(target)
	for u in idle:
		u.stop()
	assert_eq(_ai._elite.stream_reinforcements(), idle.size() - _Constants.ELITE_REINFORCE_HOME_GUARD,
		"all but the home guard join the wave")
	GameManager.set_difficulty(GameManager.Difficulty.NIGHTMARE)
	assert_eq(_ai._elite.stream_reinforcements(), 0, "Nightmare waits for the next wave")
	for u in front + idle:
		u.stop()


func test_godly_rescouts_twice_as_often() -> void:
	GameManager.set_difficulty(GameManager.Difficulty.NIGHTMARE)
	var nightmare := AIEliteTactics.rescout_interval()
	GameManager.set_difficulty(GameManager.Difficulty.GODLY)
	assert_almost_eq(AIEliteTactics.rescout_interval(), nightmare * 0.5, 0.001)
