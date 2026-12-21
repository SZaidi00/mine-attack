extends GutTest

# AI wave tactics (AIWaveTactics) and pickets (AIPickets): waves fan out over
# lanes and keep together, members break off onto enemy towers/walls near
# them and keep pushing when idle on the enemy half, and idle home fighters
# are spread across the band as sentries for vision.

const PLAYER: int = 0
const ENEMY: int = 1
const _C = preload("res://scripts/autoload/constants.gd")

var _main: Node
var _units: Node
var _ai: AIController
var _grid: GridWorld
var _pc: Node
var _home: Vector2


func before_all() -> void:
	seed(12345)
	GameManager.set_difficulty(GameManager.Difficulty.NORMAL)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_units = _main.get_node("Units")
	_ai = _main.get_node("AIController")
	_grid = _main.get_node("World/GridWorld")
	_pc = _main.get_node("PlayerController")
	_home = _ai._combat._get_building().global_position
	_grid.set_reveal_all(ENEMY, true)  # stand-in for scouted intel


func after_all() -> void:
	_grid.set_reveal_all(ENEMY, false)
	_main.free()


func before_each() -> void:
	for u in _units.get_children():
		u.free()
	for group in ["towers", "walls"]:
		for s in get_tree().get_nodes_in_group(group):
			s.free()
	_ai._waves.members.clear()
	_ai._pickets.posts.clear()
	_ai._defense.defenders.clear()
	_ai._raiders.clear()
	_ai._base_threatened = false
	EconomyManager.add_coin(PLAYER, 5000)


func _spawn(tres: String, team: int, pos: Vector2) -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/%s.tres" % tres).duplicate(true)
	unit.team = team
	unit.position = pos
	_units.add_child(unit)
	return unit


func _player_structure(kind: String, cell: Vector2i) -> Node2D:
	assert_true(_pc.try_place_structure(kind, _grid.grid_to_world(cell)), "setup: %s placed" % kind)
	var group: String = "towers" if kind == "tower" else "walls"
	for s in get_tree().get_nodes_in_group(group):
		if _grid.world_to_grid(s.global_position) == cell:
			s.set("_is_built", true)
			return s
	return null


func test_lanes_fan_the_wave_out_over_the_band() -> void:
	assert_true(AIWaveTactics.lanes_enabled(6), "Normal (tier 2) waves use lanes")
	var rows: Dictionary = {}
	for i in range(6):
		var p: Vector2 = _ai._waves.lane_point(i, 6)
		assert_ne(p, Vector2.INF)
		assert_true(p.x > 0.0, "muster line is on the AI's own side")
		rows[_grid.world_to_grid(p).y] = true
	assert_gte(rows.size(), 5, "marchers spread over distinct rows")


func test_launch_sends_marchers_through_lanes_then_at_the_base() -> void:
	var target: Node2D = _ai._combat._get_enemy_building()
	var fighters: Array = []
	for i in range(6):
		fighters.append(_spawn("swordsman", ENEMY, _home + Vector2(-60 - i * 20, 0)))
	await get_tree().process_frame
	_ai._combat._launch_wave_if_ready(1)
	for f in fighters:
		assert_eq(f._state, Unit.State.MOVE, "marching to its lane first")
		assert_true(WaveHelpers.marching_on(f, target), "with the base attack queued behind")
	assert_eq(_ai._waves.members.size(), 6, "every launched fighter is a wave member")


func test_cohesion_slows_leaders_until_the_body_catches_up() -> void:
	# The AI marches toward -x: lower x is further ahead.
	var rear: Array = []
	for i in range(4):
		var u := _spawn("swordsman", ENEMY, Vector2(600 + i * 10, -100))
		u.move_to(Vector2(-900, -100))
		rear.append(u)
	var leader := _spawn("swordsman", ENEMY, Vector2(100, -100))
	leader.move_to(Vector2(-900, -100))
	_ai._waves.register(rear + [leader])
	_ai._waves._apply_cohesion()
	assert_eq(leader.march_pace, _C.ENEMY_WAVE_LEADER_PACE, "the leader waits for the wave")
	for u in rear:
		assert_eq(u.march_pace, 1.0, "the body keeps walking")
	leader.move_to(Vector2(-200, -100))  # any new order resets the pace
	assert_eq(leader.march_pace, 1.0)


func test_members_break_off_onto_a_nearby_tower_then_resume() -> void:
	var tower := _player_structure("tower", Vector2i(-14, -4))
	var target: Node2D = _ai._combat._get_enemy_building()
	var archer := _spawn("archer", ENEMY, tower.global_position + Vector2(250, 0))
	archer.attack_building(target)
	_ai._waves.register([archer])
	_ai._waves.run()
	assert_eq(archer._target_building, tower, "a tower near the wave gets hit on the way")
	assert_true(WaveHelpers.marching_on(archer, target), "and the base push resumes after")


func test_melee_members_hit_walls_they_pass() -> void:
	var wall := _player_structure("wall", Vector2i(-14, -8))
	var target: Node2D = _ai._combat._get_enemy_building()
	var sword := _spawn("swordsman", ENEMY, wall.global_position + Vector2(100, 0))
	sword.attack_building(target)
	_ai._waves.register([sword])
	_ai._waves.run()
	assert_eq(sword._target_building, wall, "melee members knock down walls they pass")


func test_idle_member_on_enemy_half_keeps_pushing() -> void:
	var target: Node2D = _ai._combat._get_enemy_building()
	var sword := _spawn("swordsman", ENEMY, Vector2(-500, -300))
	_ai._waves.register([sword])
	_ai._waves.run()
	assert_eq(sword._target_building, target, "no walking home: rejoin the push")


func test_retreating_members_leave_the_wave() -> void:
	var sword := _spawn("swordsman", ENEMY, Vector2(-500, -300))
	_ai._waves.register([sword])
	sword.garrison_home()
	_ai._waves.run()
	assert_false(_ai._waves.members.has(sword), "a garrisoned fighter is no longer pushed")


func test_pickets_spread_idle_home_fighters_across_lanes() -> void:
	var n: int = AIPickets.wanted()
	assert_eq(n, _C.ENEMY_PICKET_COUNT[GameManager.get_ai_smarts()])
	assert_gt(n, 1, "setup: Normal posts several pickets")
	for i in range(n + _C.ENEMY_PICKET_HOME_GUARD + 1):
		_spawn("swordsman", ENEMY, _home + Vector2(-80, -64 + i * 16))
	await get_tree().process_frame
	_ai._pickets.run()
	var rows: Dictionary = {}
	for u in _ai._pickets.posts:
		assert_not_null(u, "every post is filled")
		assert_true(u._hold_post, "a picket holds its post")
		assert_eq(u._state, Unit.State.MOVE, "and walks out to it")
		rows[_grid.world_to_grid(u._post_point).y] = true
	assert_eq(rows.size(), n, "one picket per lane")


func test_pickets_keep_a_home_guard() -> void:
	for i in range(_C.ENEMY_PICKET_HOME_GUARD):
		_spawn("swordsman", ENEMY, _home + Vector2(-80, -32 + i * 16))
	await get_tree().process_frame
	_ai._pickets.run()
	assert_true(_ai._pickets.posts.all(func(u): return u == null), "the home guard never leaves")
