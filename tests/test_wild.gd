extends GutTest

# The Wild faction: ambush, poison, mending, breath without fire, and a timber
# economy that grows back. Both sides play Wild on a live match.

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY

var _main: Node
var _grid: GridWorld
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
	_grid.set_reveal_all(PLAYER, true)
	_grid.set_reveal_all(ENEMY, true)
	_ai = _main.get_node("AIController")
	_ai.set_process(false)
	_forest = _grid.forest
	await wait_physics_frames(2)


func after_all() -> void:
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)
	GameManager.clear_map_seed()
	FactionManager.set_player_faction("")
	FactionManager.enemy_faction_id = ""
	FactionManager.reset()
	EconomyManager.reset()
	_main.free()


func before_each() -> void:
	FactionManager.set_player_faction("wild")
	FactionManager.enemy_faction_id = "wild"
	for unit in _main.get_node("Units").get_children():
		unit.free()
	for shot in _main.get_node("Projectiles").get_children():
		shot.free()
	MatchFixture.free_structures(get_tree())
	EconomyManager.reset()
	_forest.generate()
	_forest.burning.clear()
	_forest.stumps.clear()


func _unit(id: String, team: int, pos: Vector2) -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/%s.tres" % id).duplicate(true)
	unit.team = team as GameManager.Team
	unit.position = pos
	_main.get_node("Units").add_child(unit)
	unit.set_process(false)
	return unit


## A free cell on the player's half that trees hide.
func _cover() -> Vector2:
	for tree: Vector2i in _forest.trees:
		for dx: int in [-1, 1]:
			var cell := tree + Vector2i(dx, 0)
			if tree.x < 0 and _forest.gives_cover(cell):
				return _grid.grid_to_world(cell)
	return Vector2.INF


## A cell on the player's half with no tree near.
func _open_ground() -> Vector2:
	for y in range(-3, -1):
		for x in range(-14, -4):
			if _grid.is_walkable(Vector2i(x, y)) and _forest.trees_in_range(Vector2i(x, y), 4).is_empty():
				return _grid.grid_to_world(Vector2i(x, y))
	return Vector2.INF


func _wait(unit: Unit, seconds: float) -> void:
	for i in range(ceili(seconds / 0.1)):
		unit._process(0.1)


func _shoot(id: String, team: int, at: Vector2) -> void:
	var shooter: Unit = _unit(id, team, at + Vector2(-150, 0))
	shooter._combat._spawn_projectile(at)
	var shot: Node2D = _main.get_node("Projectiles").get_child(-1)
	shot.position = at
	shot._process(0.1)


func _camp(team: int, near: Vector2i) -> LumberCamp:
	var camp: LumberCamp = load("res://scenes/lumber_camp.tscn").instantiate()
	camp.team = team as GameManager.Team
	camp.position = _grid.grid_to_world(near)
	_main.get_node("Structures").add_child(camp)
	camp._is_built = true
	return camp


# ─── Ambush ───

func test_a_still_swordsman_among_trees_is_hidden() -> void:
	var hider: Unit = _unit("swordsman", ENEMY, _cover())
	assert_true(hider.is_seen_by(PLAYER), "seen on arrival")
	_wait(hider, Constants.AMBUSH_STILL_SEC + 0.5)
	assert_true(hider.concealed)
	assert_false(hider.is_seen_by(PLAYER), "even in full view")
	assert_true(hider.is_seen_by(ENEMY), "its own side always knows")
	assert_false(hider.visible, "and it is not drawn")
	var guard: Unit = _unit("swordsman", PLAYER, hider.position + Vector2(Constants.AMBUSH_REVEAL_PX + 40.0, 0))
	assert_ne(guard._vision._find_auto_attack_target(), hider, "nobody attacks what they cannot see")
	guard.position = hider.position + Vector2(Constants.AMBUSH_REVEAL_PX - 20.0, 0)
	_wait(hider, 0.4)
	assert_true(hider.is_seen_by(PLAYER), "up close the trees do not help")


func test_open_ground_other_units_and_other_factions_do_not_hide() -> void:
	assert_ne(_open_ground(), Vector2.INF)
	var in_the_open: Unit = _unit("swordsman", ENEMY, _open_ground())
	_wait(in_the_open, 3.0)
	assert_false(in_the_open.concealed)
	in_the_open.free()
	var archer: Unit = _unit("archer", ENEMY, _cover())
	_wait(archer, 3.0)
	assert_false(archer.concealed, "only swordsmen hide")
	archer.free()
	FactionManager.enemy_faction_id = "brute"
	var brute: Unit = _unit("swordsman", ENEMY, _cover())
	_wait(brute, 3.0)
	assert_false(brute.concealed)


func test_moving_damage_and_fire_break_cover() -> void:
	var hider: Unit = _unit("swordsman", PLAYER, _cover())
	_wait(hider, 2.0)
	assert_true(hider.concealed)
	hider.take_damage(5, null, true)
	assert_false(hider.concealed, "hurt: seen")
	_wait(hider, 2.0)
	assert_true(hider.concealed, "and hidden again after standing still")
	for tree in _forest.trees_in_range(_grid.world_to_grid(hider.position), Constants.AMBUSH_COVER_CELLS):
		_forest.ignite(tree)
	_wait(hider, 0.5)
	assert_false(hider.concealed, "burning trees hide nobody")
	_forest.burning.clear()
	_wait(hider, 2.0)
	assert_true(hider.concealed)
	hider.position += Vector2(8, 0)
	_wait(hider, 0.1)
	assert_false(hider.concealed, "on the move: seen")


func test_only_the_first_strike_from_hiding_is_stronger() -> void:
	var hider: Unit = _unit("swordsman", PLAYER, _cover())
	assert_eq(hider._abilities.apply_ambush(10), 10, "not hidden: no bonus")
	_wait(hider, 2.0)
	assert_eq(hider._abilities.apply_ambush(10), roundi(10 * Constants.AMBUSH_DAMAGE_MULT))
	assert_eq(hider._abilities.apply_ambush(10), 10, "one strike only")
	_wait(hider, 1.0)
	hider.position = _open_ground()
	_wait(hider, Constants.AMBUSH_STRIKE_SEC + 0.3)
	assert_eq(hider._abilities.apply_ambush(10), 10, "too late after leaving cover")


func test_wild_sentries_wait_among_trees() -> void:
	var near: Vector2i = _grid.world_to_grid(_cover())
	var post: Vector2i = _ai._pickets._cover_near(near + Vector2i(0, 3))
	assert_true(_forest.gives_cover(post))
	_forest.trees.clear()
	assert_eq(_ai._pickets._cover_near(near), near, "no trees: the open post")


# ─── Poison and mending ───

func test_poison_arrows_hurt_over_time_and_stop_healing() -> void:
	var at: Vector2 = _open_ground()
	var victim: Unit = _unit("swordsman", ENEMY, at)
	_shoot("archer", PLAYER, at)
	assert_true(victim.is_poisoned())
	var after_hit: int = victim.hp
	_wait(victim, Constants.POISON_ARROW_SEC + 0.5)
	assert_eq(victim.hp, after_hit - roundi(Constants.POISON_ARROW_DPS * Constants.POISON_ARROW_SEC))
	assert_false(victim.is_poisoned())


func test_a_second_dose_does_not_add_up() -> void:
	var victim: Unit = _unit("swordsman", ENEMY, _open_ground())
	victim._combat.apply_poison(5.0, 4.0, null)
	victim._combat.apply_poison(2.0, 3.0, null)
	assert_almost_eq(victim._combat.poison_left, 4.0, 0.01, "the longer one stays")
	var before: int = victim.hp
	_wait(victim, 1.05)
	assert_eq(victim.hp, before - 5, "the stronger one stays")


func test_archer_poison_works_on_a_dragon_until_the_archer_is_gone() -> void:
	var dragon: Unit = _unit("dragon", ENEMY, _open_ground())
	var archer: Unit = _unit("archer", PLAYER, _open_ground())
	dragon._combat.apply_poison(4.0, 10.0, archer)
	var before: int = dragon.hp
	_wait(dragon, 1.05)
	assert_eq(dragon.hp, before - 4)
	archer.free()
	_wait(dragon, 1.05)
	assert_eq(dragon.hp, before - 4)
	assert_false(dragon.is_poisoned())


func test_wizards_mend_the_worst_wounded_but_not_the_poisoned() -> void:
	var at: Vector2 = _open_ground()
	var wizard: Unit = _unit("wizard", PLAYER, at)
	var hurt: Array[Unit] = []
	for i in range(Constants.MEND_TARGETS + 1):
		var ally: Unit = _unit("swordsman", PLAYER, at + Vector2(10 * i, 10))
		ally.hp = 20 + i * 10
		hurt.append(ally)
	var sick: Unit = _unit("swordsman", PLAYER, at)
	sick.hp = 5
	sick._combat.apply_poison(1.0, 5.0, null)
	var rival: Unit = _unit("swordsman", ENEMY, at)
	rival.hp = 5
	wizard._abilities.mend()
	for i in range(Constants.MEND_TARGETS):
		assert_eq(hurt[i].hp, 20 + i * 10 + Constants.MEND_HP)
	assert_eq(hurt[-1].hp, 20 + Constants.MEND_TARGETS * 10, "the least wounded waits")
	assert_eq(sick.hp, 5)
	assert_eq(rival.hp, 5)
	assert_eq(wizard._mend_timer, Constants.MEND_INTERVAL_SEC)


func test_the_first_person_wizard_mends_too() -> void:
	var player: Unit = _unit("wizard", PLAYER, _open_ground())
	player.avatar = true
	var ally: Unit = _unit("swordsman", PLAYER, _open_ground())
	ally.hp = 50
	_wait(player, 0.2)
	assert_eq(ally.hp, 50 + Constants.MEND_HP)


func test_mending_never_overheals() -> void:
	var wizard: Unit = _unit("wizard", PLAYER, _open_ground())
	wizard.hp = wizard.data.max_hp - 1
	wizard._abilities.mend()
	assert_eq(wizard.hp, wizard.data.max_hp)


func test_wild_dragons_poison_and_leave_the_forest_standing() -> void:
	var at: Vector2 = _cover()
	var victim: Unit = _unit("swordsman", ENEMY, at)
	_shoot("dragon", PLAYER, at)
	assert_true(victim.is_poisoned())
	assert_true(_forest.burning.is_empty())
	victim.free()
	FactionManager.set_player_faction("brute")
	_shoot("dragon", PLAYER, at)
	assert_false(_forest.burning.is_empty(), "any other dragon burns it down")


# ─── Timber ───

func test_stumps_grow_back_around_wild_camps_only() -> void:
	var tree: Vector2i = _grid.world_to_grid(_cover()) + Vector2i(1, 0)
	if not _forest.has_tree(tree):
		tree -= Vector2i(2, 0)
	_forest.chop(tree, 1000)
	var camp: LumberCamp = _camp(PLAYER, tree + Vector2i(0, 4))
	assert_true(camp.reaches(tree))
	FactionManager.set_player_faction("brute")
	_forest.process(Constants.CAMP_REPLANT_SEC + 1.0)
	assert_false(_forest.has_tree(tree), "other factions' forests stay felled")
	FactionManager.set_player_faction("wild")
	_forest.process(Constants.CAMP_REPLANT_SEC * 0.5)
	assert_false(_forest.has_tree(tree))
	_forest.process(Constants.CAMP_REPLANT_SEC * 0.5 + 1.0)
	assert_eq(_forest.wood_at(tree), Constants.FOREST_TREE_WOOD)


func test_wild_miners_chop_faster_and_carry_more() -> void:
	var tree: Vector2i = _grid.world_to_grid(_cover()) + Vector2i(1, 0)
	if not _forest.has_tree(tree):
		tree -= Vector2i(2, 0)
	_camp(PLAYER, tree + Vector2i(0, 4))
	var chopped := {}
	for faction: String in ["", "wild"]:
		FactionManager.set_player_faction(faction)
		_forest.trees[tree] = Constants.FOREST_TREE_WOOD
		var miner: Unit = _unit("miner", PLAYER, _cover())
		chopped[faction + "_carry"] = miner._lumber.capacity()
		assert_true(miner.chop_tree(tree))
		for i in range(100):
			miner._lumber.process_chop(0.1)
		chopped[faction] = miner.carried_timber
		miner._release_claim()
		miner.free()
	var wild: FactionData = FactionManager.FACTIONS["wild"]
	assert_eq(chopped["wild_carry"], chopped["_carry"] + wild.miner_timber_bonus)
	assert_almost_eq(float(chopped["wild"]), chopped[""] * wild.miner_chop_mult, 1.5)


func test_the_camp_costs_what_the_card_says() -> void:
	assert_eq(FactionManager.get_structure_cost(PLAYER, "lumber_camp"), FactionManager.FACTIONS["wild"].lumber_camp_cost)
	assert_eq(_ai._lumber.camp_cost(), FactionManager.FACTIONS["wild"].lumber_camp_cost)
	FactionManager.enemy_faction_id = "brute"
	assert_eq(_ai._lumber.camp_cost(), Constants.LUMBER_CAMP_COST)
