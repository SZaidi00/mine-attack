extends GutTest

# AI base defense split (AIBaseDefense): only enough nearby fighters answer an
# attack on the HQ; the rest of the army keeps its job, scouts never trigger
# a defense, and defenders let go once the fight leaves the base.

const PLAYER: int = 0
const ENEMY: int = 1
const _C = preload("res://scripts/autoload/constants.gd")

var _main: Node
var _units: Node
var _ai: AIController
var _bx: float
var _home: Vector2


func before_all() -> void:
	seed(12345)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_units = _main.get_node("Units")
	_ai = _main.get_node("AIController")
	_home = _ai._combat._get_building().global_position
	_bx = _home.x


func after_all() -> void:
	_main.free()


func before_each() -> void:
	# Start from an empty field so the starting crew can't be recruited.
	for u in _units.get_children():
		u.free()
	_ai._defense.defenders.clear()


func _spawn(tres: String, team: int, pos: Vector2) -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/%s.tres" % tres).duplicate(true)
	unit.team = team
	unit.position = pos
	_units.add_child(unit)
	return unit


## Backyard posts behind the HQ: out of sight of an intruder at _front().
func _post(i: int) -> Vector2:
	return Vector2(_bx + 100, (-18 + i * 2) * 32 + 16)


## An intruder inside the defense radius but beyond the posts' sight range.
func _front(i: int = 0) -> Vector2:
	return Vector2(_bx - 450 - i * 30, _home.y)


func _nearest_to_home(units: Array, n: int) -> Array:
	var sorted := units.duplicate()
	sorted.sort_custom(func(a, b): return a.global_position.distance_to(_home) < b.global_position.distance_to(_home))
	return sorted.slice(0, n)


func test_defenders_needed_scales_with_the_threat() -> void:
	assert_eq(AIBaseDefense.defenders_needed(0), 0)
	assert_eq(AIBaseDefense.defenders_needed(1), _C.ENEMY_DEFENSE_MIN)
	assert_eq(AIBaseDefense.defenders_needed(4), 6)


func test_only_a_split_of_the_army_answers_one_intruder() -> void:
	var intruder := _spawn("swordsman", PLAYER, _front())
	var near: Array = []
	for i in range(6):
		near.append(_spawn("swordsman", ENEMY, _post(i)))
	await get_tree().process_frame
	_ai._defense.run()
	var engaged: Array = near.filter(func(u): return u._target_unit == intruder)
	assert_eq(engaged.size(), _C.ENEMY_DEFENSE_MIN, "one intruder draws two defenders")
	var expect: Array = _nearest_to_home(near, 2)
	assert_true(engaged.has(expect[0]) and engaged.has(expect[1]), "the fighters nearest the HQ respond")
	for u in near:
		if not engaged.has(u):
			assert_eq(u._target_unit, null, "the rest of the army keeps its job")


func test_far_fighters_are_never_recalled() -> void:
	_spawn("swordsman", PLAYER, _front())
	var marching := _spawn("swordsman", ENEMY, Vector2(-400, 16))  # across midfield
	var distant := _spawn("swordsman", ENEMY, Vector2(_bx - _C.ENEMY_DEFENSE_RECALL_RADIUS - 200, 16))
	await get_tree().process_frame
	_ai._defense.run()
	assert_eq(marching._target_unit, null, "a wave on the enemy half keeps marching")
	assert_eq(distant._target_unit, null, "fighters far from home are left alone")


func test_scouts_do_not_trigger_a_defense() -> void:
	_spawn("pigeon", PLAYER, _front())
	var guard := _spawn("swordsman", ENEMY, _post(4))
	await get_tree().process_frame
	_ai._defense.run()
	assert_eq(guard._target_unit, null, "a scouting pigeon doesn't pull the army")
	assert_eq(_ai._defense.defenders.size(), 0)


func test_defenders_let_go_when_the_fight_leaves_the_base() -> void:
	var intruder := _spawn("swordsman", PLAYER, _front())
	var a := _spawn("swordsman", ENEMY, _post(4))
	var b := _spawn("swordsman", ENEMY, _post(5))
	await get_tree().process_frame
	_ai._defense.run()
	assert_eq(a._target_unit, intruder)
	intruder.global_position = Vector2(_bx - _C.ENEMY_DEFENSE_LEASH - 100, 16)
	_ai._defense.run()
	assert_eq(a._target_unit, null, "the chase ends at the base leash")
	assert_eq(b._target_unit, null)
	assert_eq(_ai._defense.defenders.size(), 0, "defenders stand down")


func test_bigger_attacks_draw_more_defenders() -> void:
	for i in range(3):
		_spawn("swordsman", PLAYER, _front(i))
	var army: Array = []
	for i in range(8):
		army.append(_spawn("swordsman", ENEMY, _post(i)))
	await get_tree().process_frame
	_ai._defense.run()
	var engaged: int = army.filter(func(u): return u._target_unit != null).size()
	assert_eq(engaged, AIBaseDefense.defenders_needed(3), "three intruders draw five defenders")
