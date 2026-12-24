extends GutTest

# The crowd shortcuts (UnitCrowd, Unit.foes/allies, skipped stat updates, crowd
# posing) must give the answers the plain "ask every unit" loops gave.

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY
const SPOT := Vector2(-900, -300)

var _main: Node
var _units: Node


func before_all() -> void:
	seed(4242)
	GameManager.set_map_seed(12345)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_units = _main.get_node("Units")


func after_all() -> void:
	ResearchManager.reset()
	GameManager.clear_map_seed()
	_main.free()


func after_each() -> void:
	ResearchManager.reset()
	for unit: Node in _units.get_children():
		unit.free()


func _spawn(team: int, pos: Vector2, id := "swordsman") -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/%s.tres" % id).duplicate(true)
	unit.team = team
	unit.position = pos
	_units.add_child(unit)
	unit.set_process(false)
	return unit


func test_unit_type_key_follows_the_name() -> void:
	var data := UnitData.new()
	assert_eq(data.id, "unit")
	data.unit_name = "Swordsman"
	assert_eq(data.id, "swordsman")
	assert_eq((data.duplicate(true) as UnitData).id, "swordsman", "copies keep it")
	assert_eq((load("res://scripts/resources/units/dragon.tres") as UnitData).id, "dragon")


func test_near_finds_everyone_a_full_scan_finds() -> void:
	for i in range(80):
		_spawn(i % 2, SPOT + Vector2(randf_range(-400, 400), randf_range(-300, 200)))
	for radius: float in [10.0, 28.0, 60.0, 150.0]:
		for i in range(20):
			var at := SPOT + Vector2(randf_range(-400, 400), randf_range(-300, 200))
			var found: Array = UnitCrowd.near(get_tree(), at, radius)
			for u: Unit in Unit.roster(get_tree()):
				if u.global_position.distance_to(at) <= radius:
					assert_true(found.has(u), "someone inside the circle was missed")


func test_near_notices_births_and_deaths_within_a_frame() -> void:
	var first := _spawn(PLAYER, SPOT)
	assert_eq(UnitCrowd.near(get_tree(), SPOT, 20.0), [first])
	var second := _spawn(ENEMY, SPOT + Vector2(4, 0))
	assert_eq(UnitCrowd.near(get_tree(), SPOT, 20.0).size(), 2)
	second.free()
	assert_eq(UnitCrowd.near(get_tree(), SPOT, 20.0), [first])


func test_foes_and_allies_split_the_roster() -> void:
	var mine := _spawn(PLAYER, SPOT)
	var theirs := _spawn(ENEMY, SPOT + Vector2(50, 0))
	assert_eq(Unit.foes(get_tree(), PLAYER), [theirs])
	assert_eq(Unit.allies(get_tree(), PLAYER), [mine])
	assert_eq(Unit.foes(get_tree(), ENEMY), [mine])
	theirs.take_damage(99999, null)
	assert_eq(Unit.foes(get_tree(), PLAYER), [], "the dead are nobody's target")


func test_only_team_mates_push_each_other_apart() -> void:
	var a := _spawn(PLAYER, SPOT)
	_spawn(ENEMY, SPOT + Vector2(8, 0))
	assert_eq(a._navigation._compute_separation(), Vector2.ZERO)
	_spawn(PLAYER, SPOT + Vector2(8, 0))
	var push: Vector2 = a._navigation._compute_separation()
	assert_almost_eq(push.x, -14.0, 0.01)
	assert_almost_eq(push.y, 0.0, 0.01)


func test_stats_follow_research_and_upgrades() -> void:
	var archer := _spawn(PLAYER, SPOT, "archer")
	archer._apply_research_bonuses()
	var hp: int = archer.data.max_hp
	var damage: float = archer.data.damage_per_hit
	archer._apply_research_bonuses()
	assert_eq(archer.data.max_hp, hp, "asking twice changes nothing")
	for tech: String in Constants.RESEARCH_TECHS:
		ResearchManager._levels[PLAYER][tech] = 1
	archer._apply_research_bonuses()
	assert_gt(archer.data.max_hp, hp, "research counts at once")
	assert_gt(archer.data.damage_per_hit, damage)
	ResearchManager.reset()
	archer._apply_research_bonuses()
	assert_eq(archer.data.max_hp, hp, "and goes when the research goes")
	assert_almost_eq(archer.data.damage_per_hit, damage, 0.001)
	EconomyManager._fighter_levels[PLAYER]["archer"] = 2
	archer._apply_fighter_upgrade()
	archer._apply_research_bonuses()
	assert_gt(archer.data.damage_per_hit, damage, "an upgrade counts too")
	EconomyManager._fighter_levels[PLAYER]["archer"] = 1


func test_skipped_poses_still_move_the_body_and_health_bar() -> void:
	var unit := _spawn(PLAYER, SPOT)
	var proxy := UnitProxy3D.create(unit, false)
	add_child_autofree(proxy)
	proxy.sync_from_entity(false, 0.0, 0.016)
	unit.global_position += Vector2(100, 0)
	unit.hp = 1
	proxy.sync_from_entity(false, 0.0, 0.016, false)
	assert_almost_eq(proxy.global_position.x, unit.global_position.x * UnitProxy3D.WORLD_SCALE, 0.001)
	assert_true(proxy._hp_bar.visible)
	assert_almost_eq(proxy._unposed_time, 0.016, 0.0001, "the skipped time is owed to the next pose")
	proxy.sync_from_entity(false, 0.0, 0.016)
	assert_eq(proxy._unposed_time, 0.0)


func test_targets_around_counts_what_a_blast_would_hit() -> void:
	var first: Unit = _spawn(ENEMY, SPOT)
	_spawn(ENEMY, SPOT + Vector2(20, 0))
	_spawn(ENEMY, SPOT + Vector2(200, 0))
	_spawn(PLAYER, SPOT + Vector2(0, 10))
	UnitCrowd._counts.clear()
	assert_eq(UnitCrowd.targets_around(first, PLAYER, 50.0), 2, "not the far one, not the shooter's own")
	assert_eq(UnitCrowd.targets_around(first, PLAYER, 300.0), 3, "another radius is another answer")


func test_melee_threat_is_the_one_a_full_scan_finds() -> void:
	var grid: GridWorld = _main.get_node("World/GridWorld")
	for team: int in [PLAYER, ENEMY]:
		grid.set_reveal_all(team, true)
	var kinds: Array[String] = ["swordsman", "archer", "yeti", "miner", "treant", "dragon"]
	for i in range(90):
		_spawn(randi() % 2, SPOT + Vector2(randf_range(-250, 250), randf_range(-200, 200)), kinds[i % kinds.size()])
	var found: int = 0
	for shooter: Unit in Unit.roster(get_tree()):
		for reach: float in [54.0, 90.0, 96.0]:
			var best_d2: float = INF
			for u: Unit in Unit.foes(get_tree(), shooter.team):
				if u.data.is_fighter and u.data.attack_range <= 35.0 and u.is_seen_by(shooter.team):
					best_d2 = minf(best_d2, shooter.combat_distance_squared_to(u))
			var threat: Unit = shooter._vision._nearest_melee_threat(reach)
			if best_d2 > reach * reach:
				assert_null(threat, "nobody is that close")
			else:
				found += 1
				assert_almost_eq(shooter.combat_distance_squared_to(threat), best_d2, 0.01)
	assert_gt(found, 20, "the crowd was close enough to test anything")
	for team: int in [PLAYER, ENEMY]:
		grid.set_reveal_all(team, false)


## A crowd around the line between both sides, lit up for both of them.
func _spawn_front(count: int, kinds: Array[String]) -> void:
	var grid: GridWorld = _main.get_node("World/GridWorld")
	for team: int in [PLAYER, ENEMY]:
		grid.set_reveal_all(team, true)
	for i in range(count):
		_spawn(i % 2, Vector2(randf_range(-420, 420), randf_range(-500, -60)), kinds[randi() % kinds.size()])


func _end_front() -> void:
	var grid: GridWorld = _main.get_node("World/GridWorld")
	for team: int in [PLAYER, ENEMY]:
		grid.set_reveal_all(team, false)


func test_auto_target_is_the_one_a_full_scan_finds() -> void:
	_spawn_front(120, ["swordsman", "archer", "dragon", "miner", "engineer"])
	var found: int = 0
	for shooter: Unit in Unit.roster(get_tree()):
		if shooter.data.id not in ["swordsman", "archer"]:
			continue
		var reach: float = maxf(shooter.data.attack_range, shooter.data.sight_range)
		var best_d2: float = INF
		for u: Unit in Unit.foes(get_tree(), shooter.team):
			if not u.data.is_miner and shooter._combat.can_damage_unit(u) and u.is_seen_by(shooter.team) \
					and not shooter._vision._is_enemy_half(u.global_position):
				best_d2 = minf(best_d2, shooter.combat_distance_squared_to(u))
		var target: Variant = shooter._vision._find_auto_attack_target()
		if best_d2 > reach * reach:
			assert_false(target is Unit, "nobody to pick")
		else:
			found += 1
			assert_almost_eq(shooter.combat_distance_squared_to(target), best_d2, 0.01)
	assert_gt(found, 20)
	_end_front()


func test_splash_target_is_the_one_a_full_scan_finds() -> void:
	_spawn_front(120, ["swordsman", "archer", "wizard", "miner"])
	var found: int = 0
	for shooter: Unit in Unit.roster(get_tree()):
		if shooter.data.id != "wizard":
			continue
		var best: Unit = null
		var best_score: int = 0
		var best_d2: float = INF
		for u: Unit in Unit.foes(get_tree(), shooter.team):
			var d2: float = shooter.combat_distance_squared_to(u)
			if not u.data.is_fighter or d2 > shooter.data.sight_range * shooter.data.sight_range \
					or shooter._vision._is_enemy_half(u.global_position):
				continue
			var score: int = UnitCrowd.targets_around(u, shooter.team, shooter.data.aoe_radius)
			if score > best_score or (score == best_score and d2 < best_d2):
				best_score = score
				best_d2 = d2
				best = u
		assert_eq(shooter._vision._pick_splash_target(shooter.data.sight_range), best)
		found += int(best != null)
	assert_gt(found, 10)
	_end_front()


func test_an_old_list_never_gives_a_target_that_got_away() -> void:
	_spawn_front(120, ["swordsman"])
	var shooter: Unit = Unit.allies(get_tree(), PLAYER)[0]
	var shared: Array = UnitCrowd.exposed(get_tree(), PLAYER).duplicate()
	assert_gt(shared.size(), 0)
	for u: Unit in shared:
		u.concealed = true
	assert_eq(UnitCrowd.exposed(get_tree(), PLAYER).size(), shared.size(), "still the old list")
	assert_false(shooter._vision._find_auto_attack_target() is Unit, "but nobody on it can be picked")
	assert_null(shooter._vision._pick_splash_target(9999.0))
	UnitCrowd._exposed_at[PLAYER] = GameManager.match_time - UnitCrowd.EXPOSED_SEC - 0.01
	assert_eq(UnitCrowd.exposed(get_tree(), PLAYER).size(), 0, "a moment later the list knows too")
	_end_front()
