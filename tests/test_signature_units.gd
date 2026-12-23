extends GutTest

# One signature unit per faction: who may train it, what it does, how the AI,
# the HUD and the raiders of endless mode use it.

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY

var _main: Node
var _grid: GridWorld
var _ai: AIController


func before_all() -> void:
	GameManager.set_map_seed(4242)
	WeatherManager.set_weather_events_enabled(false)
	WeatherManager.set_volcano_events_enabled(false)
	FactionManager.set_player_faction("brute")
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_grid = _main.get_node("World/GridWorld")
	_grid.set_dynamic_events_enabled(false)
	_grid.set_reveal_all(PLAYER, true)
	_grid.set_reveal_all(ENEMY, true)
	_ai = _main.get_node("AIController")
	_ai.set_process(false)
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
	FactionManager.set_player_faction("brute")
	FactionManager.enemy_faction_id = "arcane"
	for unit in _main.get_node("Units").get_children():
		unit.free()
	for shot in _main.get_node("Projectiles").get_children():
		shot.free()
	MatchFixture.free_structures(get_tree())
	EconomyManager.reset()


func _unit(id: String, team: int, pos: Vector2) -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/%s.tres" % id).duplicate(true)
	unit.team = team as GameManager.Team
	unit.position = pos
	_main.get_node("Units").add_child(unit)
	unit.set_process(false)
	return unit


## Open ground on the player's half: every cell within `radius` is walkable.
func _field(radius: int = 4) -> Vector2:
	for y in range(-6 - radius, GridWorld.SURFACE_TOP + radius, -1):
		for x in range(-20, -4 - radius):
			var free := true
			for dy in range(-radius, radius + 1):
				for dx in range(-radius, radius + 1):
					free = free and _grid.is_walkable(Vector2i(x + dx, y + dy))
			if free:
				return _grid.grid_to_world(Vector2i(x, y))
	return Vector2.INF


func _run(unit: Unit, seconds: float, step: float = 0.05) -> void:
	for i in range(ceili(seconds / step)):
		unit._process(step)


func _shots() -> Array:
	return _main.get_node("Projectiles").get_children()


func _building(team: int) -> Node2D:
	for building in get_tree().get_nodes_in_group("buildings"):
		if building.team == team:
			return building
	return null


# ─── Who has it ───

func test_every_faction_has_its_own_unit() -> void:
	var seen: Array[String] = []
	for id: String in FactionManager.FACTIONS:
		FactionManager.set_player_faction(id)
		var unit_id: String = FactionManager.get_signature_unit(PLAYER)
		assert_eq(Constants.SIGNATURE_UNITS[unit_id], id, "%s names its unit and the table agrees" % id)
		assert_false(unit_id in seen, "nobody shares it")
		seen.append(unit_id)
		var data: UnitData = UnitCard.data_for(unit_id)
		assert_eq(data.id, unit_id)
		assert_eq(data.cost, Constants.COSTS[unit_id], "%s price" % unit_id)
		assert_eq(data.train_time, Constants.TRAIN_TIMES[unit_id], "%s training time" % unit_id)
		assert_eq(float(data.max_hp), float(Constants.FIGHTER_UPGRADES[unit_id][1].hp), "%s level 1 health" % unit_id)
		assert_eq(data.damage_per_hit, float(Constants.FIGHTER_UPGRADES[unit_id][1].damage), "%s level 1 damage" % unit_id)
	assert_eq(seen.size(), Constants.SIGNATURE_UNITS.size())
	FactionManager.set_player_faction("")
	assert_eq(FactionManager.get_signature_unit(PLAYER), "", "no faction, no signature unit")


func test_only_its_faction_can_train_it() -> void:
	var building: Node2D = _building(PLAYER)
	EconomyManager.add_coin(PLAYER, 5000)
	var coin: int = EconomyManager.get_coin(PLAYER)
	assert_false(building.queue_unit("treant"), "Brute cannot train Wild's treant")
	assert_eq(EconomyManager.get_coin(PLAYER), coin, "and pays nothing")
	assert_true(building.queue_unit("mammoth"))
	assert_eq(EconomyManager.get_coin(PLAYER), coin - Constants.COSTS["mammoth"])
	building.clear_queue()


func test_levels_raise_its_numbers() -> void:
	var mammoth: Unit = _unit("mammoth", PLAYER, _field())
	EconomyManager.add_coin(PLAYER, 10000)
	assert_true(EconomyManager.upgrade_fighter(PLAYER, "mammoth"))
	mammoth._process(0.01)
	assert_eq(mammoth.data.max_hp, int(Constants.FIGHTER_UPGRADES["mammoth"][2].hp))
	assert_almost_eq(mammoth.data.damage_per_hit, float(Constants.FIGHTER_UPGRADES["mammoth"][2].damage), 0.01)


# ─── Prism ───

func test_prism_beam_heats_up_and_starts_over_on_a_new_target() -> void:
	var at: Vector2 = _field()
	var prism: Unit = _unit("prism", ENEMY, at)
	var first: Unit = _unit("mammoth", PLAYER, at + Vector2(100, 0))
	var second: Unit = _unit("mammoth", PLAYER, at + Vector2(100, 32))
	prism.attack_unit(first)
	var losses: Array[int] = []
	for i in range(12):
		var before: int = first.hp
		prism._attack_timer = 0.0
		prism._process(0.01)
		losses.append(before - first.hp)
	var cold: int = int(Constants.FIGHTER_UPGRADES["prism"][1].damage)
	assert_eq(losses[0], cold, "a cold beam does its plain damage")
	assert_eq(losses[4], 2 * cold, "double after four beats")
	assert_eq(losses[11], 3 * cold, "never more than triple")
	assert_eq(_shots().size(), 0, "a beam is no projectile")
	assert_gt(prism.signature.beam_left, 0.0, "the 3D model has a beam to draw")
	var full: int = second.hp
	prism.attack_unit(second)
	prism._attack_timer = 0.0
	prism._process(0.01)
	assert_eq(full - second.hp, cold, "a new target starts cold")


func test_prism_reaches_dragons_and_the_ground_units_do_not() -> void:
	var dragon: Unit = _unit("dragon", PLAYER, _field())
	for id: String in Constants.SIGNATURE_UNITS:
		var unit: Unit = _unit(id, ENEMY, _field())
		assert_eq(dragon.can_be_damaged_by(unit), id == "prism", id)


# ─── Mammoth ───

func test_mammoth_charges_and_slams_everyone_around() -> void:
	var at: Vector2 = _field()
	var mammoth: Unit = _unit("mammoth", PLAYER, at + Vector2(-90, 0))
	var target: Unit = _unit("swordsman", ENEMY, at + Vector2(32, 0))
	var beside: Unit = _unit("archer", ENEMY, at + Vector2(32, 28))
	var far: Unit = _unit("archer", ENEMY, at + Vector2(32, 128))
	var walk: float = mammoth.data.speed
	mammoth.attack_unit(target)
	mammoth._process(0.05)
	assert_gt(mammoth.data.speed, walk * 2.0, "it runs")
	for i in range(60):
		mammoth._process(0.05)
		if mammoth.signature.charge_left <= 0.0:
			break
	assert_eq(mammoth.data.speed, walk, "and walks again after the slam")
	assert_lt(target.hp, target.data.max_hp)
	assert_lt(beside.hp, beside.data.max_hp, "the slam hits its neighbour too")
	assert_eq(far.hp, far.data.max_hp, "but not the one further off")
	assert_gt(target._stun_timer, 0.0)
	assert_gt(target.global_position.distance_to(at + Vector2(32, 0)), 16.0, "it is thrown back")


func test_mammoth_waits_between_charges_and_breaks_structures() -> void:
	var at: Vector2 = _field()
	var mammoth: Unit = _unit("mammoth", PLAYER, at)
	mammoth.signature._charge_wait = 5.0
	mammoth.attack_unit(_unit("swordsman", ENEMY, at + Vector2(110, 0)))
	mammoth._process(0.05)
	assert_eq(mammoth.signature.charge_left, 0.0, "still catching its breath")
	var keep: Node2D = _building(ENEMY)
	var rect: Rect2 = keep.get_bounds_rect()
	mammoth.global_position = Vector2(rect.position.x - 10.0, rect.get_center().y)
	mammoth.attack_building(keep)
	mammoth._attack_timer = 0.0
	var before: float = keep._hp
	mammoth._process(0.01)
	assert_almost_eq(before - float(keep._hp), 24.0 * 2.5, 1.0, "walls and keeps take more")


# ─── Mortar ───

func test_mortar_outranges_towers_but_not_what_is_close() -> void:
	FactionManager.set_player_faction("industrial")
	var at: Vector2 = _field()
	var mortar: Unit = _unit("mortar", PLAYER, at)
	assert_gt(mortar.data.attack_range, Constants.TOWER_RANGE_CELLS * GridWorld.CELL_SIZE)
	var foe: Unit = _unit("swordsman", ENEMY, at + Vector2(200, 0))
	mortar.attack_unit(foe)
	mortar._attack_timer = 0.0
	mortar._process(0.01)
	assert_eq(_shots().size(), 1, "fires from afar")
	assert_true(_shots()[0].is_shell)
	foe.global_position = at + Vector2(50, 0)
	mortar._attack_timer = 0.0
	mortar._process(0.05)
	assert_eq(_shots().size(), 1, "holds fire when somebody is close")
	assert_lt(mortar.global_position.x, at.x, "and backs away")


func test_mortar_leads_walkers_and_shells_past_whoever_is_close() -> void:
	FactionManager.set_player_faction("industrial")
	var at: Vector2 = _field()
	var mortar: Unit = _unit("mortar", PLAYER, at)
	var walker: Unit = _unit("swordsman", ENEMY, at + Vector2(220, -60))
	assert_eq(mortar.signature.lead(walker), walker.global_position, "standing still")
	walker.move_to(at + Vector2(220, 60))
	var ahead: Vector2 = mortar.signature.lead(walker)
	assert_gt(ahead.y, walker.global_position.y + 40.0, "ahead of a walking one")
	assert_lte(ahead.y, at.y + 76.0, "but not past where it is going")
	var close: Unit = _unit("swordsman", ENEMY, at + Vector2(40, 0))
	mortar.attack_unit(close)
	mortar._attack_timer = 0.0
	mortar._process(0.01)
	assert_eq(_shots().size(), 1, "somebody close does not silence it")
	assert_eq(mortar._target_unit, walker)


func test_mortar_shell_lands_where_it_was_aimed_and_splashes() -> void:
	FactionManager.set_player_faction("industrial")
	var at: Vector2 = _field()
	var mortar: Unit = _unit("mortar", PLAYER, at)
	var runner: Unit = _unit("swordsman", ENEMY, at + Vector2(180, 0))
	var bystander: Unit = _unit("swordsman", ENEMY, at + Vector2(200, 20))
	mortar.attack_unit(runner)
	mortar._attack_timer = 0.0
	mortar._process(0.01)
	runner.global_position += Vector2(0, 120)
	var shell: Node2D = _shots()[0]
	for i in range(60):
		if is_instance_valid(shell) and not shell.is_queued_for_deletion():
			shell._process(0.05)
	assert_eq(runner.hp, runner.data.max_hp, "whoever moves away is safe")
	assert_eq(bystander.data.max_hp - bystander.hp, int(Constants.FIGHTER_UPGRADES["mortar"][1].damage), "whoever stays is not")


# ─── Treant ───

func test_treant_roots_the_closest_and_a_weaker_slow_does_not_free_them() -> void:
	var at: Vector2 = _field()
	var treant: Unit = _unit("treant", PLAYER, at)
	var foes: Array[Unit] = []
	for i in range(Constants.TREANT_ROOT_TARGETS + 1):
		foes.append(_unit("swordsman", ENEMY, at + Vector2(24 + 14 * i, 0)))
	treant.attack_unit(foes[0])
	treant._process(0.05)
	for i in range(Constants.TREANT_ROOT_TARGETS):
		assert_eq(foes[i]._slow_mult, 0.0, "held in place")
	assert_eq(foes[-1]._slow_mult, 1.0, "one too many")
	foes[0].apply_slow(0.7, 2.0)
	assert_eq(foes[0]._slow_mult, 0.0)
	var held: Vector2 = foes[0].global_position
	foes[0].move_to(at + Vector2(0, 100))
	_run(foes[0], 1.0)
	assert_eq(foes[0].global_position, held, "it cannot walk")
	_run(foes[0], 3.0)
	assert_ne(foes[0].global_position, held, "until the roots let go")


func test_treant_heals_among_trees_and_burns_well() -> void:
	var treant: Unit = _unit("treant", PLAYER, _field())
	treant.hp = 100
	treant._regen_delay = 100.0
	_run(treant, 3.0)
	assert_eq(treant.hp, 100, "open ground does nothing")
	for tree: Vector2i in _grid.forest.trees:
		if _grid.forest.gives_cover(tree + Vector2i(1, 0)):
			treant.global_position = _grid.grid_to_world(tree + Vector2i(1, 0))
			treant._post_point = treant.global_position
			break
	_run(treant, 3.1)
	assert_eq(treant.hp, 100 + 3 * Constants.TREANT_HEAL_PER_SEC)
	treant.hp = 300
	treant.take_damage(40, _unit("archer", ENEMY, _field()))
	assert_eq(treant.hp, 260, "arrows do their plain damage")
	treant.take_damage(40, _unit("wizard", ENEMY, _field()))
	assert_eq(treant.hp, 200, "fireballs half as much again")


func test_a_fallen_treant_leaves_trees_but_never_shuts_anyone_in() -> void:
	var at: Vector2 = _field()
	var before: int = _grid.forest.trees.size()
	var open: int = _grid.forest._count_reachable()
	var treant: Unit = _unit("treant", PLAYER, at)
	watch_signals(_grid.forest)
	treant.take_damage(9999)
	var grown: int = _grid.forest.trees.size() - before
	assert_eq(grown, Constants.TREANT_SPROUTS)
	assert_signal_emit_count(_grid.forest, "tree_regrown", grown, "the 3D forest hears of each")
	assert_eq(_grid.forest._count_reachable(), open - grown, "only the trees' own cells are closed")


# ─── AI, HUD, endless ───

func test_ai_trains_and_levels_its_own_unit_only() -> void:
	for id: String in FactionManager.FACTIONS:
		FactionManager.enemy_faction_id = id
		var mix: Dictionary = _ai._economy._faction_army_mix()
		var total: float = 0.0
		for unit_id: String in mix:
			total += mix[unit_id]
			if Constants.SIGNATURE_UNITS.has(unit_id):
				assert_eq(Constants.SIGNATURE_UNITS[unit_id], id)
		assert_true(mix.has(FactionManager.get_signature_unit(ENEMY)), "%s fields its unit" % id)
		assert_almost_eq(total, 1.0, 0.001, "%s shares add up" % id)


func test_seeing_a_signature_unit_gives_the_faction_away() -> void:
	AIBeliefSystem.reset()
	assert_eq(AIBeliefSystem.infer_enemy_faction(ENEMY), "unknown")
	_unit("mammoth", PLAYER, _field())
	AIBeliefSystem.update_belief_from_vision(ENEMY)
	assert_eq(AIBeliefSystem.infer_enemy_faction(ENEMY), "brute", "one mammoth is enough")


func test_hud_offers_the_players_unit() -> void:
	var hud: HUD = _main.get_node("UI/HUD")
	assert_true(hud._signature_button.visible)
	assert_eq(hud._signature_button.unit_id, "mammoth")
	assert_eq(hud._signature_button._name_label.text, "Mammoth")
	assert_true(hud._fighter_upgrade_buttons.has("mammoth"))
	_unit("mammoth", PLAYER, _field())
	hud._updates._update_unit_breakdown()
	assert_eq(hud._signature_count_label.text, "1")
	assert_eq(UnitCard.hotkey("mammoth"), UnitCard.hotkey("treant"), "one key, whatever the faction")


func test_endless_raiders_bring_theirs_later_on() -> void:
	assert_false(EndlessDirector.wave_composition(4, "prism").has("prism"))
	assert_true(EndlessDirector.wave_composition(8, "prism").has("prism"))
	assert_eq(EndlessDirector.wave_composition(8), EndlessDirector.wave_composition(8, ""), "none without a faction")
