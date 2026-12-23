extends GutTest

# Three sides: whom a commander fights (AIRival), and who works the crater.

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY
const THIRD := GameManager.Team.THIRD

var _main: Node2D
var _grid: GridWorld
var _ai: AIController
var _rival: AIRival


func before_all() -> void:
	GameManager.set_world_profile_request("round")
	GameManager.set_map_seed(12)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	await wait_physics_frames(2)
	_grid = _main.get_node("World/GridWorld")
	WeatherManager.events_enabled = false
	for commander: String in ["AIController", "ThirdCommander"]:
		_main.get_node(commander).set_process(false)
	AIBeliefSystem.set_process(false)
	_ai = _main.get_node("ThirdCommander")


func after_all() -> void:
	_main.free()
	AIBeliefSystem.set_process(true)
	WeatherManager.events_enabled = true
	GameManager.set_world_profile_request("wide")
	GameManager.clear_map_seed()
	GridWorld.apply_world_profile(null)


func before_each() -> void:
	AIBeliefSystem.reset()
	GameManager._rivals.clear()
	GameManager.fallen_teams.clear()
	GameManager.match_time = 100.0
	_ai._waves.members = []
	_rival = AIRival.new(_ai)


func _see(rival: GameManager.Team, count: int, at: Vector2 = Vector2.ZERO) -> void:
	for i in range(count):
		var belief := AIBeliefSystem.UnitBelief.new()
		belief.unit_id = "swordsman"
		belief.team = rival
		belief.fights = true
		belief.last_seen_position = at
		AIBeliefSystem._believed_units[THIRD][rival * 1000 + i] = belief


func test_everyone_starts_with_one_attacker() -> void:
	for map_seed in [12, 13]:
		GameManager.map_seed = map_seed
		var attacked: Array = []
		for team: GameManager.Team in [PLAYER, ENEMY, THIRD]:
			_ai.team = team
			attacked.append(_rival._neighbor(GameManager.enemies_of(team)))
		_ai.team = THIRD
		attacked.sort()
		assert_eq(attacked, [PLAYER, ENEMY, THIRD])
	GameManager.map_seed = 12


func test_turns_on_the_stronger_rival_but_not_at_once() -> void:
	_rival.run()
	var first: GameManager.Team = GameManager.rival_of(THIRD)
	var other: GameManager.Team = ENEMY if first == PLAYER else PLAYER
	_see(first, 2)
	_see(other, 10)
	GameManager.match_time += Constants.RIVAL_COMMIT_SEC - 1.0
	_rival.run()
	assert_eq(GameManager.rival_of(THIRD), first, "a choice stands for a while")
	GameManager.match_time += 2.0
	_ai._waves.members = [Unit.allies(get_tree(), THIRD)[0]]
	_rival.run()
	assert_eq(GameManager.rival_of(THIRD), first, "and until the wave is over")
	_ai._waves.members = []
	_rival.run()
	assert_eq(GameManager.rival_of(THIRD), other)
	assert_eq(_ai._combat._get_enemy_building().team, other, "the army marches on that keep")


func test_revenge_and_a_weak_keep_count() -> void:
	assert_almost_eq(_rival.score(PLAYER), _rival.score(ENEMY), 0.001, "nothing known: no preference")
	AIBeliefSystem.note_damage(THIRD, PLAYER, 80)
	assert_gt(_rival.score(PLAYER), _rival.score(ENEMY))
	AIBeliefSystem.reset()
	var keep: Node2D = _rival._keep(ENEMY)
	keep._hp = 500
	_grid.set_reveal_all(THIRD, true)
	assert_gt(_rival.score(ENEMY), _rival.score(PLAYER))
	_grid.set_reveal_all(THIRD, false)
	keep._hp = keep.max_hp


func test_does_not_pile_onto_a_besieged_rival_unless_it_leads() -> void:
	var gate: Vector2 = _rival._keep(PLAYER).global_position
	_see(PLAYER, 5)
	_see(ENEMY, 5, gate)
	_rival._watch([PLAYER, ENEMY])
	assert_lt(_rival.score(PLAYER), _rival.score(ENEMY))
	_see(PLAYER, 20)
	_rival._watch([PLAYER, ENEMY])
	assert_gt(_rival.score(PLAYER), _rival.score(ENEMY), "the leader gets no mercy")


func test_the_army_estimate_counts_only_the_rival() -> void:
	_see(PLAYER, 4)
	_see(ENEMY, 7)
	GameManager.set_rival(THIRD, PLAYER)
	assert_eq(AIBeliefSystem.get_believed_enemy_army(THIRD), { "swordsman": 4 })
	GameManager.set_rival(THIRD, ENEMY)
	assert_eq(AIBeliefSystem.get_believed_enemy_army(THIRD), { "swordsman": 7 })


func test_a_fallen_rival_is_replaced() -> void:
	GameManager.set_rival(THIRD, PLAYER)
	GameManager.fallen_teams = [PLAYER]
	assert_eq(GameManager.rival_of(THIRD), ENEMY)


func test_raids_camp_between_mine_and_keep_of_the_same_rival() -> void:
	for rival: GameManager.Team in [PLAYER, ENEMY]:
		GameManager.set_rival(THIRD, rival)
		var camp: Vector2i = _grid.world_to_grid(_ai._smart._raid_camp_point())
		assert_lt((camp - GridWorld.layout.mine_cell(rival)).length(), 16.0)


func test_part_of_the_crew_works_the_crater_while_it_is_safe() -> void:
	var crew: Array[Unit] = []
	for i in range(6):
		var miner: Unit = load("res://scenes/unit.tscn").instantiate()
		miner.data = load("res://scripts/resources/units/miner.tres").duplicate()
		miner.team = THIRD
		miner.global_position = _grid.grid_to_world(GridWorld.layout.gate_cell(THIRD))
		_main.get_node("Units").add_child(miner)
		crew.append(miner)
	for _tick in range(8):
		_ai._mining._run_crater()
	var there: Array = Unit.allies(get_tree(), THIRD).filter(func(u: Unit) -> bool: return u.works_surface_gold)
	assert_gt(there.size(), 0)
	assert_lte(there.size(), 3, "the mine stays manned")
	_see(PLAYER, 3, _grid.grid_to_world(GridWorld.layout.surface_gold()[0]))
	_ai._mining._run_crater()
	for miner: Unit in there:
		assert_false(miner.works_surface_gold, "called home")
	for miner in crew:
		miner.free()


func test_every_commander_draws_the_war_stipend() -> void:
	var clock := WarClock.new()
	add_child_autofree(clock)
	clock.set_process(false)
	var before: Array = GameManager.teams.map(EconomyManager.get_coin)
	for _second in range(10):
		clock._pay_war_chests(1.0)
	var paid: Array = []
	for i in range(3):
		paid.append(EconomyManager.get_coin(GameManager.teams[i]) - before[i])
	assert_gt(paid[0], 0)
	assert_eq(paid[1], paid[2], "both enemies alike")
