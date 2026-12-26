extends GutTest

# First-person mode: two AI commanders, the war clock that forces an ending,
# and the player's career (one body, a purse, bought classes, death rules).
# The camera/HUD half needs the 3D shell and is covered by the last tests.

const STEP: float = 1.0 / 30.0

var _main: Node
var _director: FirstPersonDirector
var _grid: GridWorld
var _notices: Array[String] = []


func before_all() -> void:
	seed(12345)
	GameManager.set_map_seed(12345)
	GameManager.reset()
	EconomyManager.reset()
	GameManager.set_first_person_mode(true)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	await get_tree().process_frame
	await get_tree().process_frame
	_director = _main.get_node_or_null("FirstPersonDirector")
	_grid = _main.get_node("World/GridWorld")
	_director.notice.connect(func(text: String) -> void: _notices.append(text))
	WeatherManager.set_weather_events_enabled(false)
	WeatherManager.set_volcano_events_enabled(false)
	# The commanders would interfere with staged fights.
	_director.commander.set_process(false)
	_main.get_node("AIController").set_process(false)


func after_all() -> void:
	_main.free()
	GameManager.set_first_person_mode(false)
	GameManager.reset()
	EconomyManager.reset()
	FactionManager.reset()  # the staged fights at the keep give factions away
	GameManager.clear_map_seed()
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)


func before_each() -> void:
	_notices.clear()
	_director.purse = 0
	_director.pick_level = 1
	_director.owned = { "miner": true }
	_director.gear = {}
	_director.respawn_left = 0.0
	_director._miner_deaths_in_a_row = 0
	GameManager.war_level = 0
	_wear("miner", _director.keep_spawn_point())


## Put on a class directly, skipping the armory.
func _wear(id: String, at: Vector2) -> AvatarController:
	if _director.avatar != null and is_instance_valid(_director.avatar.unit) and _director.avatar.is_alive():
		_director._retire(_director.avatar.unit)
	_director.owned[id] = true
	_director.spawn_avatar(id, at)
	return _director.avatar


func _foe(id: String, at: Vector2) -> Unit:
	var foe: Unit = load("res://scenes/unit.tscn").instantiate()
	foe.data = (load("res://scripts/resources/units/%s.tres" % id) as UnitData).duplicate(true)
	foe.team = GameManager.Team.ENEMY
	foe.position = at
	_main.get_node("Units").add_child(foe)
	foe.set_process(false)
	foe.set_physics_process(false)
	return foe


func _open_ground() -> Vector2:
	return _grid.grid_to_world(_grid.nearest_walkable_cell(Vector2i(-20, -10), 10))


# ---------- Setup ----------

func test_mode_builds_two_commanders_and_one_miner() -> void:
	assert_not_null(_director, "main.gd adds Main/FirstPersonDirector")
	assert_eq(_director.commander.team, GameManager.Team.PLAYER, "the player's side has its own AI")
	assert_true(GameManager.is_ai_team(GameManager.Team.PLAYER) and GameManager.is_ai_team(GameManager.Team.ENEMY))
	assert_true(_director.avatar.is_miner(), "everyone starts as a miner")
	assert_eq(_director.purse, 0)
	assert_false(_main.get_node("PlayerController").is_processing(), "RTS orders are off")


func test_no_commander_can_order_or_count_the_player() -> void:
	var unit := _director.avatar.unit
	assert_false(unit.is_in_group("player"), "not in the friendly commander's roster")
	assert_true(unit.is_in_group("units"), "enemies can still see and fight it")
	assert_eq(unit.data.population, 0, "takes no population")


func test_avatar_stands_still_on_its_own() -> void:
	var at: Vector2 = _director.avatar.unit.global_position
	for i in range(20):
		await get_tree().process_frame
	assert_lt(_director.avatar.unit.global_position.distance_to(at), 24.0, "no idle AI walks the player around")


# ---------- War clock ----------

func test_phases_escalate_in_order() -> void:
	assert_eq(WarClock.level_at(0.0), 0)
	for i in range(1, Constants.FP_WAR_PHASES.size()):
		var at: float = float(Constants.FP_WAR_PHASES[i].at)
		assert_eq(WarClock.level_at(at - 0.1), i - 1)
		assert_eq(WarClock.level_at(at), i)
		assert_gt(Constants.FP_WAR_SIEGE_MULT[i], Constants.FP_WAR_SIEGE_MULT[i - 1], "keeps crack faster")
		assert_gte(Constants.FP_WAR_INCOME_MULT[i], Constants.FP_WAR_INCOME_MULT[i - 1], "income never drops")


func test_no_keep_falls_before_open_war() -> void:
	assert_gte(float(Constants.FP_WAR_PHASES[Constants.FP_WAR_COMMIT_LEVEL].at), 600.0, "ten minutes to get going")
	var keep := _director.keep(GameManager.Team.ENEMY)
	var before: int = keep._hp
	keep._hp = keep.max_hp
	for level in range(Constants.FP_WAR_COMMIT_LEVEL):
		GameManager.war_level = level
		for i in range(5):
			keep.take_damage(1000000)
		assert_eq(keep._hp, ceili(keep.max_hp * Constants.FP_WAR_KEEP_FLOOR[level]), "the wards hold at level %d" % level)
		assert_true(keep.is_under_attack(), "but it is a siege all the same")
	GameManager.war_level = Constants.FP_WAR_COMMIT_LEVEL
	keep.take_damage(100)
	assert_lt(keep._hp, ceili(keep.max_hp * Constants.FP_WAR_KEEP_FLOOR[1]), "open war lifts them")
	GameManager.war_level = 0
	keep._hp = before


func test_no_wards_outside_the_mode() -> void:
	GameManager.set_first_person_mode(false)
	assert_eq(GameManager.get_keep_floor(), 0.0)
	GameManager.set_first_person_mode(true)


func test_last_stand_must_end_the_match() -> void:
	var share: float = 1.0
	var seconds: float = 0.0
	while share > 0.0 and seconds < 3600.0:
		share -= WarClock.decay_rate(seconds)
		seconds += 1.0
	assert_lt(seconds, 300.0, "two untouched keeps still fall within five minutes of the last stand")


func test_clock_survives_a_restart() -> void:
	var before: float = _director.war._start_time
	_director.war._start_time = GameManager.match_time + 600.0  # the old match's time
	_director.war._process(0.0)
	assert_almost_eq(_director.war.elapsed(), 0.0, 0.01, "a restarted match starts its clock at zero")
	_director.war._start_time = before


func test_crumble_wears_both_keeps_equally() -> void:
	var a := _director.keep(GameManager.Team.PLAYER)
	var b := _director.keep(GameManager.Team.ENEMY)
	var before := [a._hp, b._hp]
	_director.war._crumble(10.0)
	assert_lt(a._hp, before[0])
	assert_eq(before[0] - a._hp, before[1] - b._hp, "the clock takes no side")


func test_siege_multiplier_is_neutral_outside_the_mode() -> void:
	GameManager.war_level = 4
	assert_eq(GameManager.get_siege_multiplier(), Constants.FP_WAR_SIEGE_MULT[4])
	GameManager.set_first_person_mode(false)
	assert_eq(GameManager.get_siege_multiplier(), 1.0, "standard and endless are untouched")
	assert_false(GameManager.is_ai_team(GameManager.Team.PLAYER))
	GameManager.set_first_person_mode(true)


# ---------- Movement ----------

func test_walls_stop_the_avatar() -> void:
	var b := _director.avatar
	b.unit.global_position = _director.mine_entry().get_ladder_top()
	assert_true(_director.use_ladder(), "a miner takes the ladder")
	assert_true(b.unit.is_underground)
	for i in range(240):
		b.move(Vector2.DOWN, true, STEP)
	assert_true(b._fits(b.unit.global_position), "still inside a dug cell after running at the rock")
	b.unit.global_position = _director.mine_entry().get_ladder_bottom()
	assert_true(_director.use_ladder())
	assert_false(b.unit.is_underground, "and climbs back out")


func test_sprint_is_faster_and_runs_out() -> void:
	var b := _director.avatar
	b.unit.global_position = _open_ground()
	b.move(Vector2.RIGHT, true, STEP)
	assert_true(b.sprinting)
	for i in range(int(Constants.FP_STAMINA_SEC / STEP) + 5):
		b.move(Vector2.RIGHT if i % 2 == 0 else Vector2.LEFT, true, STEP)
	assert_false(b.sprinting, "winded")


func test_only_miners_enter_the_mine() -> void:
	_wear("swordsman", _director.mine_entry().get_ladder_top())
	assert_false(_director.use_ladder())
	assert_false(_director.avatar.unit.is_underground)
	assert_string_contains(_notices[0], "Only miners")


func test_steer_maps_keys_to_the_camera() -> void:
	assert_almost_eq(FirstPersonView.steer(Vector2(0, -1), Vector2.UP), Vector2.UP, Vector2(0.001, 0.001), "W walks ahead")
	assert_almost_eq(FirstPersonView.steer(Vector2(1, 0), Vector2.UP), Vector2.RIGHT, Vector2(0.001, 0.001), "D steps right")
	assert_almost_eq(FirstPersonView.steer(Vector2(1, 0), Vector2.RIGHT), Vector2.DOWN, Vector2(0.001, 0.001), "facing east, right is south")


# ---------- Mining and money ----------

func test_digging_fills_the_pack_and_the_keep_pays() -> void:
	var b := _director.avatar
	b.unit.global_position = _director.mine_entry().get_ladder_top()
	_director.use_ladder()
	var bot := PlayerBot.new()
	bot.setup(_director)
	_main.add_child(bot)
	bot.set_process(false)
	for i in range(3000):
		if b.unit.carried_coin >= b.unit.data.carry_capacity:
			break
		bot._dig_for_gold(b, STEP)
		b.tick(STEP)
		bot._think -= STEP
	bot.free()
	assert_eq(b.unit.carried_coin, Constants.FP_PICK_CARRY[1], "the pack fills and stops at its size")
	var treasury: int = EconomyManager.get_coin(GameManager.Team.PLAYER)
	b.unit.global_position = _director.mine_entry().get_ladder_bottom()
	_director.use_ladder()
	b.unit.global_position = _director.keep_spawn_point()
	_director._process(STEP)
	assert_eq(_director.purse, Constants.FP_PICK_CARRY[1], "the player keeps the full pack")
	assert_eq(b.unit.carried_coin, 0)
	assert_gte(EconomyManager.get_coin(GameManager.Team.PLAYER) - treasury,
		roundi(Constants.FP_PICK_CARRY[1] * Constants.FP_DEPOSIT_TITHE), "the commander gets the tithe on top")


func test_prices_differ_from_the_normal_game_and_soldier_is_cheapest() -> void:
	var soldier: int = FirstPersonDirector.class_price("swordsman")
	for id: String in Constants.FP_CLASS_ORDER:
		if id == "miner":
			assert_eq(FirstPersonDirector.class_price(id), 0, "miner is always free")
			continue
		var data: UnitData = load("res://scripts/resources/units/%s.tres" % id)
		assert_ne(FirstPersonDirector.class_price(id), data.cost, "%s has its own price" % id)
		assert_gte(FirstPersonDirector.class_price(id), soldier)


func test_buying_a_class() -> void:
	assert_false(_director.choose_class("swordsman"), "broke")
	assert_string_contains(_notices[0], "more coins needed")
	_director.earn(FirstPersonDirector.class_price("swordsman") + 5)
	assert_true(_director.choose_class("swordsman"))
	assert_eq(_director.purse, 5)
	assert_eq(_director.avatar.class_id, "swordsman")
	assert_eq(_director.avatar.unit.hp, int(Constants.FP_CLASSES.swordsman.hp))


func test_switching_back_to_miner_and_again_is_free() -> void:
	_director.earn(FirstPersonDirector.class_price("swordsman"))
	_director.choose_class("swordsman")
	_director.avatar.unit.hp = _director.avatar.unit.data.max_hp / 2
	assert_true(_director.choose_class("miner"), "back to the mine")
	assert_almost_eq(_director.avatar.unit.hp, 45, 1, "wounds carry over, so switching is not a heal")
	assert_true(_director.choose_class("swordsman"), "still owned")
	assert_eq(_director.purse, 0, "no second payment")


func test_armory_needs_the_keep_and_peace() -> void:
	_director.earn(1000)
	_director.avatar.unit.global_position = _open_ground()
	assert_false(_director.choose_class("swordsman"), "too far away")
	_director.avatar.unit.global_position = _director.keep_spawn_point()
	_director.avatar.unit.take_damage(1)
	assert_false(_director.choose_class("swordsman"), "not under fire")


func test_better_pick() -> void:
	_director.earn(Constants.FP_PICK_PRICE[2])
	assert_true(_director.buy_pick())
	assert_eq(_director.avatar.unit.data.carry_capacity, Constants.FP_PICK_CARRY[2])
	assert_eq(_director.avatar.unit.data.miner_level, 2, "digs the next layer")
	assert_false(_director.buy_pick(), "level 3 costs more")


## Set the gold left in the layers a level 1 pick digs, in one rock.
func _leave_gold(amount: int) -> void:
	var left: int = amount
	for pos: Vector2i in _grid._cells:
		var cell: GridWorld.Cell = _grid._cells[pos]
		if cell.coin_remaining > 0 and cell.miner_level_required <= 1 and GridWorld.layout.mine_owner(pos) == GameManager.Team.PLAYER:
			cell.coin_remaining = left if GridMining._is_diggable_type(cell.type) else 0
			if cell.coin_remaining > 0:
				left = 0
	_director._reach_counted_at = -999.0


func test_a_dug_out_upper_mine_never_strands_the_player() -> void:
	var saved: Dictionary = {}
	for pos: Vector2i in _grid._cells:
		saved[pos] = _grid._cells[pos].coin_remaining
	var price: int = Constants.FP_PICK_PRICE[2]
	_director.earn(price - 30)
	assert_false(_director.commander_pays_pick(), "there is still plenty to dig")
	assert_eq(_director.next_pick_price(), price)
	assert_false(_director.buy_pick(), "so the price stands")
	_leave_gold(70)
	assert_false(_director.commander_pays_pick(), "half of what is left still covers it")
	_leave_gold(40)
	assert_true(_director.commander_pays_pick(), "the armies' miners will take their share of this")
	assert_eq(_director.next_pick_price(), price - 30, "whatever the player has is enough")
	assert_true(_director.buy_pick())
	assert_eq(_director.purse, 0)
	assert_eq(_director.pick_level, 2)
	assert_false(_director.commander_pays_pick(), "deeper gold grows back: level 3 has to be earned")
	assert_eq(_director.next_pick_price(), Constants.FP_PICK_PRICE[3])
	_director.pick_level = 1
	_leave_gold(0)
	assert_eq(_director.next_pick_price(), 0)
	assert_true(_director.buy_pick(), "even with empty pockets")
	_director.pick_level = 3
	assert_true(_director.has_best_pick())
	assert_false(_director.buy_pick())
	for pos: Vector2i in saved:
		_grid._cells[pos].coin_remaining = saved[pos]
	_director._reach_counted_at = -999.0


func test_the_commander_says_when_the_pick_is_on_the_house() -> void:
	var said: Array[String] = []
	var listen := func(text: String, _urgent: bool) -> void: said.append(text)
	_director.radio.connect(listen)
	_director._pick_offer_said = false
	_director._reach_level = 1
	_director._reach_counted_at = GameManager.match_time
	_director._reach_gold = 0
	_director._run_radio()
	_director._run_radio()
	_director.radio.disconnect(listen)
	_director._reach_counted_at = -999.0
	assert_eq(said.filter(func(t: String) -> bool: return t.contains("better pick")).size(), 1, "once")


func test_the_mode_starts_at_normal_speed() -> void:
	GameManager.set_game_speed(5.0)
	GameManager.set_first_person_mode(true)
	assert_eq(GameManager.game_speed, 1.0, "the speed buttons are hidden here")
	assert_eq(Engine.time_scale, 1.0)
	GameManager.set_game_speed(2.0)
	GameManager.set_first_person_mode(false)
	assert_eq(GameManager.game_speed, 2.0, "other modes keep the chosen speed")
	GameManager.set_game_speed(1.0)
	GameManager.set_first_person_mode(true)


func test_better_sword_hits_harder() -> void:
	var b := _wear("swordsman", _director.keep_spawn_point())
	var before: int = b._hit_damage()
	_director.earn(Constants.FP_GEAR.swordsman.price[2] + 3)
	assert_true(_director.buy_gear("weapon"))
	assert_eq(_director.purse, 3)
	assert_eq(b._hit_damage(), roundi(before * Constants.FP_GEAR_MULT[2]))
	assert_false(_director.buy_gear("weapon"), "level 3 costs more")
	assert_string_contains(_notices[0], "more coins needed")
	_director.earn(Constants.FP_GEAR.swordsman.price[3])
	assert_true(_director.buy_gear("weapon"))
	assert_eq(_director.next_gear_price("weapon"), 0, "three levels")
	assert_false(_director.buy_gear("weapon"))
	var foe := _foe("swordsman", b.unit.global_position + Vector2(20, 0))
	b.facing = Vector2.RIGHT
	var hp: int = foe.hp
	b._strike(foe)
	assert_eq(hp - foe.hp, roundi(before * Constants.FP_GEAR_MULT[3]), "and the enemy feels it")
	foe.free()


func test_better_armor_adds_health_but_does_not_heal() -> void:
	var b := _wear("swordsman", _director.keep_spawn_point())
	var full: int = b.unit.data.max_hp
	b.unit.hp = 100
	_director.earn(Constants.FP_GEAR.swordsman.price[2])
	assert_true(_director.buy_gear("armor"))
	var better: int = roundi(full * Constants.FP_GEAR_MULT[2])
	assert_eq(b.unit.data.max_hp, better)
	assert_eq(b.unit.hp, 100 + better - full, "only what the armor brings")


func test_gear_belongs_to_a_class_and_outlives_it() -> void:
	_director.earn(5000)
	_director.choose_class("swordsman")
	_director.buy_gear("weapon")
	_director.buy_gear("armor")
	_director.choose_class("archer")
	assert_eq(_director.avatar.weapon_level, 1, "a sword does not help an archer")
	assert_eq(_director.avatar.unit.data.max_hp, int(Constants.FP_CLASSES.archer.hp))
	_director.owned.erase("swordsman")  # died as a soldier
	assert_true(_director.choose_class("swordsman"))
	assert_eq(_director.avatar.weapon_level, 2, "bought back with its gear")
	assert_eq(_director.avatar.unit.data.max_hp, roundi(Constants.FP_CLASSES.swordsman.hp * Constants.FP_GEAR_MULT[2]))


func test_miner_buys_armor_and_uses_the_pick_as_weapon() -> void:
	_director.earn(1000)
	assert_eq(_director.next_gear_price("weapon"), 0)
	assert_false(_director.buy_gear("weapon"))
	assert_true(_director.buy_gear("armor"))
	assert_gt(_director.avatar.unit.data.max_hp, int(Constants.FP_CLASSES.miner.hp))
	assert_true(_director.buy_pick())
	assert_gt(_director.avatar.unit.data.max_hp, int(Constants.FP_CLASSES.miner.hp), "a new pick keeps the coat")


func test_gear_needs_the_keep() -> void:
	var b := _wear("swordsman", _open_ground())
	_director.earn(1000)
	assert_false(_director.buy_gear("armor"))
	assert_eq(_director.purse, 1000)
	assert_eq(b.unit.data.max_hp, int(Constants.FP_CLASSES.swordsman.hp))


# ---------- Fighting ----------

func test_sword_kill_pays_a_bounty() -> void:
	var at := _open_ground()
	var b := _wear("swordsman", at)
	_grid._fog._update_vision(GameManager.Team.PLAYER)
	var foe := _foe("archer", at + Vector2(30, 0))
	b.facing = Vector2.RIGHT
	for i in range(30):
		if foe._state == Unit.State.DEAD:
			break
		b.cooldown = 0.0
		b.primary()
	assert_eq(foe._state, Unit.State.DEAD, "the player can attack whenever they want")
	assert_eq(_director.purse, int(Constants.FP_BOUNTY.archer))
	assert_eq(b.kills, 1)


func test_no_hit_behind_your_back_or_on_friends() -> void:
	var at := _open_ground()
	var b := _wear("swordsman", at)
	_grid._fog._update_vision(GameManager.Team.PLAYER)
	var foe := _foe("archer", at + Vector2(30, 0))
	b.facing = Vector2.LEFT
	assert_null(b.find_target(float(b.stats.range), AvatarController.MELEE_CONE))
	foe.team = GameManager.Team.PLAYER
	b.facing = Vector2.RIGHT
	assert_null(b.find_target(float(b.stats.range), AvatarController.MELEE_CONE), "no friendly fire")
	foe.queue_free()


func test_arrow_reports_back_and_pays() -> void:
	var at := _open_ground()
	var b := _wear("archer", at)
	_grid._fog._update_vision(GameManager.Team.PLAYER)
	var foe := _foe("archer", at + Vector2(120, 0))
	foe.hp = 1
	b.facing = Vector2.RIGHT
	assert_true(b.primary())
	for i in range(120):
		await get_tree().process_frame
		if b.kills > 0:
			break
	assert_eq(b.kills, 1, "projectile.landed credits the kill")
	assert_eq(_director.purse, int(Constants.FP_BOUNTY.archer))


func test_blocking_soaks_damage() -> void:
	var b := _wear("swordsman", _open_ground())
	b.alt_held = true
	b.tick(STEP)
	var before: int = b.unit.hp
	b.unit.take_damage(100)
	assert_eq(before - b.unit.hp, roundi(100 * Constants.FP_BLOCK_DAMAGE_MULT))
	assert_false(b.primary(), "no swinging behind the shield")


func test_hitting_the_enemy_keep_pays() -> void:
	var foe_keep := _director.keep(GameManager.Team.ENEMY)
	var before: int = foe_keep._hp
	GameManager.war_level = 3
	_director.avatar.hit_structure(foe_keep, 200)
	assert_lt(foe_keep._hp, before)
	assert_gt(_director.purse, 0, "siege coin")


# ---------- Death ----------

func test_dying_as_a_fighter_loses_the_class() -> void:
	_wear("swordsman", _open_ground())
	_director.earn(30)
	_director.avatar.unit.take_damage(99999)
	assert_false(_director.owns("swordsman"), "must be bought again")
	assert_eq(_director.purse, 30, "banked coin is safe")
	assert_eq(_director.respawn_left, Constants.FP_RESPAWN_FIGHTER_SEC)
	_director._process(Constants.FP_RESPAWN_FIGHTER_SEC + 0.1)
	assert_true(_director.avatar.is_alive() and _director.avatar.is_miner(), "back as a miner")


func test_other_owned_classes_survive_a_death() -> void:
	_director.owned["archer"] = true
	_wear("swordsman", _open_ground())
	_director.avatar.unit.take_damage(99999)
	assert_true(_director.owns("archer"), "only the class you died in is lost")


func test_dying_as_a_miner_is_a_timeout() -> void:
	_director.avatar.unit.take_damage(99999)
	assert_eq(_director.respawn_left, Constants.FP_RESPAWN_MINER_SEC)
	_director._process(Constants.FP_RESPAWN_MINER_SEC * 0.5)
	assert_false(_director.avatar.is_alive(), "still waiting")
	assert_false(_director.choose_class("miner"))
	_director._process(Constants.FP_RESPAWN_MINER_SEC)
	assert_true(_director.avatar.is_alive())


func test_repeated_miner_deaths_wait_longer_up_to_a_cap() -> void:
	assert_gt(FirstPersonDirector.miner_wait(2), FirstPersonDirector.miner_wait(1))
	assert_eq(FirstPersonDirector.miner_wait(50), Constants.FP_RESPAWN_MINER_MAX)


# ---------- HUD helpers ----------

func test_compass_reads_like_a_compass() -> void:
	assert_almost_eq(FirstPersonReticle.compass_x(Vector2.UP, Vector2.UP), 0.0, 0.001)
	assert_gt(FirstPersonReticle.compass_x(Vector2.UP, Vector2.RIGHT), 0.0, "east is to the right when facing north")


# ---------- Menu ----------

func test_menu_offers_the_mode_and_picks_the_3d_world() -> void:
	var menu: Control = load("res://scenes/ui/main_menu.tscn").instantiate()
	add_child_autofree(menu)
	await get_tree().process_frame
	menu._choose_mode(false, true)
	assert_eq(menu._play_world_profile(), "wide", "always the 3D-sized map")
	assert_eq(menu._play_scene_path(), "res://scenes/main_3d.tscn", "even when the 2D view is picked in settings")
	menu._choose_mode(true)
	assert_false(menu._first_person_pick, "picking another mode clears it")
