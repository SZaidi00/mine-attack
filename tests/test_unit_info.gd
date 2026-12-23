extends GutTest

# Unit facts shown to the player: train buttons, their hover card and the unit
# guide in the pause menu. The numbers must be those of a unit in the field.

const PLAYER := GameManager.Team.PLAYER

var _main: Node


func before_all() -> void:
	GameManager.set_map_seed(4242)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_main.get_node("AIController").set_process(false)
	await wait_physics_frames(2)


func after_all() -> void:
	GameManager.clear_map_seed()
	_main.free()


func after_each() -> void:
	get_tree().paused = false
	FactionManager.reset()
	ResearchManager.reset()
	EconomyManager.reset()


func _button(id: String) -> UnitButton:
	return _main.get_node("UI/HUD/BottomBar/MarginContainer/VBoxContainer/TrainRow/%sButton" % id.capitalize())


func _assert_card_matches_unit(id: String, context: String) -> void:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = UnitCard.data_for(id).duplicate(true)
	unit.team = PLAYER
	unit.position = Vector2(-1500, 16)
	_main.get_node("Units").add_child(unit)
	unit.set_process(false)
	for i in range(3):
		unit._process(0.01)
	var s: Dictionary = UnitCard.stats(id)
	assert_eq(s.hp, unit.data.max_hp, "%s health, %s" % [id, context])
	assert_almost_eq(float(s.damage), unit.data.damage_per_hit, 0.01, "%s damage, %s" % [id, context])
	assert_almost_eq(float(s.cooldown), unit.data.attack_cooldown, 0.001, "%s cooldown, %s" % [id, context])
	assert_almost_eq(float(s.speed), unit.data.speed, 0.01, "%s speed, %s" % [id, context])
	unit.free()


func test_card_numbers_match_the_unit_in_the_field() -> void:
	for faction: String in [""] + FactionManager.FACTIONS.keys():
		FactionManager.player_faction_id = faction
		for level in [1, 3]:
			EconomyManager.reset()
			EconomyManager._miner_level[PLAYER] = level
			for id: String in Constants.FIGHTER_UPGRADES:
				EconomyManager._fighter_levels[PLAYER][id] = level
			for id: String in UnitGuide.units():
				_assert_card_matches_unit(id, "%s level %d" % [faction, level])


func test_flyer_tips_match_the_damage_rules() -> void:
	var dragon: Unit = load("res://scenes/unit.tscn").instantiate()
	dragon.data = UnitCard.data_for("dragon").duplicate(true)
	dragon.team = GameManager.Team.ENEMY
	_main.get_node("Units").add_child(dragon)
	var can_hit: Array[String] = []
	for id: String in UnitGuide.units():
		var unit: Unit = load("res://scenes/unit.tscn").instantiate()
		unit.data = UnitCard.data_for(id).duplicate(true)
		unit.team = PLAYER
		_main.get_node("Units").add_child(unit)
		if dragon.can_be_damaged_by(unit):
			can_hit.append(id)
		unit.free()
	dragon.free()
	assert_eq(can_hit, ["archer", "wizard", "oracle"] as Array[String], "the dragon card names exactly these three")


func test_button_shows_name_price_and_count() -> void:
	var button: UnitButton = _button("crawler")
	assert_eq(button._name_label.text, "Crawler")
	assert_eq(button.get_node("CostLabel").text, str(Constants.COSTS["crawler"]))
	EconomyManager.add_coin(PLAYER, 1000)
	button._get_player_building().queue_unit("crawler")
	assert_eq(button._count_label.text.strip_edges(), "+1", "one in training")
	button._get_player_building().clear_queue()
	assert_eq(button._count_label.text, "")


func test_button_explains_why_it_is_disabled() -> void:
	var button: UnitButton = _button("dragon")
	EconomyManager.spend_coin(PLAYER, EconomyManager.get_coin(PLAYER))
	assert_true(button.disabled)
	assert_string_contains(button._problem, "Not enough gold")
	EconomyManager.add_coin(PLAYER, 5000)
	assert_false(button.disabled)
	assert_eq(button._problem, "")


func test_hover_card_and_guide_describe_every_unit() -> void:
	for id: String in UnitGuide.units():
		assert_true(UnitCard.ROLES.has(id), "%s has a purpose line" % id)
	var card: Control = _button("crawler")._make_custom_tooltip("")
	assert_string_contains(_all_text(card), UnitCard.ROLES["crawler"])
	card.free()
	get_tree().paused = true
	await wait_process_frames(3)
	var hud: Node = _main.get_node("UI/HUD")
	var guide: Control = hud._menus._unit_guide
	guide.visible = true
	assert_eq(guide.find_child("Units", true, false).get_child_count(), UnitGuide.UNITS.size() + Constants.SIGNATURE_UNITS.size())
	assert_true(guide.is_visible_in_tree())
	get_tree().paused = false
	await wait_process_frames(3)
	assert_false(guide.visible, "resuming closes the guide")


func _all_text(node: Node) -> String:
	var out: String = node.text + "\n" if node is Label else ""
	for child in node.get_children():
		out += _all_text(child)
	return out
