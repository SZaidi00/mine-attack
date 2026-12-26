extends GutTest

# The third side on the screen: menu, top bar, end screen, match graph, and
# the first-person player on the round map.

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY
const THIRD := GameManager.Team.THIRD

var _main: Node2D
var _hud: Node
var _grid: GridWorld
var _director: FirstPersonDirector
## Faction picks before this script: FactionManager.reset() keeps picks, so
## restore them by hand or every later script inherits these factions.
var _saved_factions: Array[String] = []


func before_all() -> void:
	_saved_factions = [FactionManager.player_faction_id, FactionManager.enemy_faction_id,
		FactionManager.third_faction_id, FactionManager.fourth_faction_id]
	GameManager.set_world_profile_request("round")
	GameManager.set_map_seed(12)
	GameManager.set_first_person_mode(true)
	FactionManager.set_player_faction("industrial")
	FactionManager.pick_random_enemy_faction()
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	await wait_physics_frames(2)
	_hud = _main.get_node("UI/HUD")
	_grid = _main.get_node("World/GridWorld")
	_director = _main.get_node("FirstPersonDirector")
	WeatherManager.events_enabled = false
	_director.commander.set_process(false)
	for commander: String in ["AIController", "ThirdCommander"]:
		_main.get_node(commander).set_process(false)


func after_all() -> void:
	_main.free()
	WeatherManager.events_enabled = true
	GameManager.set_first_person_mode(false)
	GameManager.set_world_profile_request("wide")
	GameManager.clear_map_seed()
	GridWorld.apply_world_profile(null)
	FactionManager.reset()
	FactionManager.player_faction_id = _saved_factions[0]
	FactionManager.enemy_faction_id = _saved_factions[1]
	FactionManager.third_faction_id = _saved_factions[2]
	FactionManager.fourth_faction_id = _saved_factions[3]


func _keep(team: GameManager.Team) -> Node2D:
	return _director.keep(team)


func _texts(node: Node) -> Array:
	return node.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)


func test_top_bar_shows_both_rivals() -> void:
	var row: Node = _hud._enemy_hp_label.get_parent()
	var name_label: Label = row.get_node("ThirdFactionLabel")
	var hp: Label = row.get_node("ThirdHPLabel")
	assert_eq(_hud._enemy_faction_label.text, "Red")
	assert_eq(name_label.text, "Purple", "not scouted yet: known by its color")
	assert_eq(hp.text, str(_keep(THIRD).get("_hp")))
	_keep(THIRD).hp_changed.emit(321, 5000)
	assert_eq(hp.text, "321")
	assert_ne(_hud._enemy_hp_label.text, "321", "each keep has its own number")
	_keep(THIRD).hp_changed.emit(0, 5000)
	assert_eq(hp.text, "fallen")
	FactionManager.identify_faction(THIRD, PLAYER)
	assert_eq(name_label.text, FactionManager.get_faction(THIRD).faction_name)
	assert_eq(_hud._enemy_faction_label.text, "Red", "the other one is still unknown")


func test_end_screen_has_a_column_per_side() -> void:
	MatchStats.last_summary = MatchStats.build_summary(THIRD)
	var stats: Control = autofree(_hud._build_game_over_stats())
	var grid: GridContainer = stats.find_children("*", "GridContainer", true, false)[0]
	assert_eq(grid.columns, 4)
	assert_eq(grid.get_child_count(), 4 * 5)
	assert_has(_texts(grid), UIThemeTokens.rival_name(ENEMY))
	assert_has(_texts(grid), UIThemeTokens.rival_name(THIRD))


func test_first_person_bars_and_markers_know_both_keeps() -> void:
	var hud: FirstPersonHud = autofree(FirstPersonHud.new())
	hud.view = autofree(FirstPersonView.new())
	hud.director = _director
	hud.view.director = _director
	add_child(hud)
	assert_eq(hud._more_keeps.keys(), [THIRD])
	hud._update_war()
	assert_eq(hud._more_keeps[THIRD].value, 1.0)


func test_radio_names_the_fallen() -> void:
	watch_signals(_director)
	GameManager.fallen_teams = [ENEMY]
	_director._run_radio()
	GameManager.fallen_teams = []
	assert_signal_emitted_with_parameters(_director, "radio",
		["The %s keep has fallen" % UIThemeTokens.rival_name(ENEMY), false])


func test_the_player_digs_crater_gold_with_a_bigger_pack() -> void:
	var rock: Vector2i = GridWorld.layout.surface_gold()[0]
	var beside := UnitMining.NO_CELL
	for step: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if _grid.is_walkable(rock + step):
			beside = rock + step
	_director.spawn_avatar("miner", _grid.grid_to_world(beside))
	var body: AvatarController = _director.avatar
	body.facing = Vector2(rock - beside)
	assert_eq(body.aim_cell(), rock)
	var pack: int = body.pack_size()
	for _swing in range(400):
		body.cooldown = 0.0
		body._dig()
	assert_eq(body.pack_size(), pack * Constants.ROUND_CRATER_GOLD_BAGS)
	assert_gt(body.unit.carried_coin, pack, "more than a mine load")
	assert_lte(body.unit.carried_coin, body.pack_size())
	_director._deposit()
	assert_eq(body.pack_size(), pack, "back to the normal pack")


func test_menu_offers_more_sides_except_in_endless() -> void:
	var menu: Control = load("res://scenes/ui/main_menu.tscn").instantiate()
	add_child_autofree(menu)
	menu._choose_mode(false)
	assert_true(menu._sides_picker.visible)
	assert_eq(menu._side_count(), 2)
	assert_eq(menu._play_world_profile(), "wide")
	menu._sides_picker.select(menu._sides_picker.get_item_index(3))
	menu._update_faction_hint()
	assert_eq(menu._play_world_profile(), "round")
	assert_string_contains(menu._faction_hint.text, "last keep")
	menu._choose_mode(false, true)
	assert_eq(menu._play_world_profile(), "round", "first person too")
	assert_string_starts_with(menu._faction_hint.text, "Three")
	menu._sides_picker.select(menu._sides_picker.get_item_index(4))
	menu._update_faction_hint()
	assert_eq(menu._side_count(), 4)
	assert_eq(menu._play_world_profile(), "round")
	assert_string_starts_with(menu._faction_hint.text, "Four")
	menu._choose_mode(true)
	assert_eq(menu._side_count(), 2)
	assert_eq(menu._play_world_profile(), "wide", "endless is a duel")
