extends GutTest

# Miner, swordsman, wizard and dragon look different in every faction, and
# seeing one of them gives the faction away.

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY
const KINDS := ["miner", "swordsman", "wizard", "dragon"]

var _main: Node
var _grid: GridWorld


func before_all() -> void:
	GameManager.set_map_seed(4242)
	WeatherManager.set_weather_events_enabled(false)
	WeatherManager.set_volcano_events_enabled(false)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_grid = _main.get_node("World/GridWorld")
	_main.get_node("AIController").set_process(false)
	await wait_physics_frames(2)


func after_all() -> void:
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)
	GameManager.clear_map_seed()
	FactionManager.set_player_faction("")
	FactionManager.enemy_faction_id = ""
	FactionManager.reset()
	_main.free()


func before_each() -> void:
	ArtStyle3D.apply_quality(ArtStyle3D.Quality.FANCY)
	FactionManager.set_player_faction("brute")
	FactionManager.enemy_faction_id = "wild"
	FactionManager.reset()
	for unit in _main.get_node("Units").get_children():
		unit.free()


func after_each() -> void:
	_grid.set_reveal_all(PLAYER, false)
	_grid.set_reveal_all(ENEMY, false)


func _unit(id: String, team: int, pos: Vector2 = Vector2(400, 200)) -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/%s.tres" % id).duplicate(true)
	unit.team = team as GameManager.Team
	unit.position = pos
	_main.get_node("Units").add_child(unit)
	unit.set_process(false)
	return unit


func _model(unit: Unit) -> UnitModel3D:
	var model := UnitModel3D.create(unit)
	autofree(model)
	return model


func _meshes(model: Node) -> Array[Node]:
	return model.find_children("*", "MeshInstance3D", true, false)


func _keep(team: int) -> Node2D:
	for building in get_tree().get_nodes_in_group("buildings"):
		if building.get("team") == team:
			return building
	return null


func test_every_faction_has_a_model_name_and_icon_for_each_of_the_four() -> void:
	var names: Dictionary = {}
	for faction_id: String in FactionManager.FACTIONS:
		FactionManager.set_player_faction(faction_id)
		var faction: FactionData = FactionManager.get_faction(PLAYER)
		for kind: String in KINDS:
			assert_eq(UnitModelLoader.key_for(kind, PLAYER), "unit_%s_%s" % [faction_id, kind])
			assert_false(names.has(faction.unit_names.get(kind)), "%s %s has a name of its own" % [faction_id, kind])
			names[faction.unit_names.get(kind)] = true
			assert_ne(UnitCard.icon(kind), UnitCard.ICONS[kind])
	assert_eq(names.size(), 16)


func test_other_units_and_sides_without_a_faction_keep_the_common_look() -> void:
	assert_eq(UnitModelLoader.key_for("archer", PLAYER), "unit_archer")
	FactionManager.set_player_faction("")
	assert_eq(UnitModelLoader.key_for("miner", PLAYER), "unit_miner")
	assert_eq(UnitCard.icon("miner"), UnitCard.ICONS["miner"])


func test_models_have_the_parts_that_move_and_one_surface_each() -> void:
	for faction_id: String in FactionManager.FACTIONS:
		FactionManager.set_player_faction(faction_id)
		for kind: String in KINDS:
			var model := _model(_unit(kind, PLAYER))
			assert_true(model._using_imported)
			for part: Variant in ([model._wing_l, model._wing_r] if kind == "dragon" else [model._arm_l, model._arm_r, model._leg_l, model._leg_r, model._tool]):
				assert_not_null(part, "%s %s" % [faction_id, kind])
			var surfaces: int = 0
			for mi: MeshInstance3D in model._meshes:
				surfaces += mi.mesh.get_surface_count()
			assert_lte(surfaces, 7, "%s %s is cheap to draw" % [faction_id, kind])


func test_units_of_a_side_share_materials_and_sides_do_not() -> void:
	FactionManager.enemy_faction_id = "brute"
	var first: Material = _model(_unit("swordsman", PLAYER))._meshes[0].get_active_material(0)
	var second: Material = _model(_unit("swordsman", PLAYER))._meshes[0].get_active_material(0)
	var enemy: Material = _model(_unit("swordsman", ENEMY))._meshes[0].get_active_material(0)
	assert_same(first, second)
	assert_not_same(first, enemy)


func test_raising_one_dead_unit_leaves_the_living_as_they_are() -> void:
	var living := _model(_unit("swordsman", PLAYER))
	var risen: Unit = _unit("swordsman", PLAYER)
	risen.data.is_undead = true
	var undead: ShaderMaterial = _model(risen)._meshes[0].get_active_material(0)
	assert_eq(undead.get_shader_parameter("tint_weight"), 0.55)
	assert_null((living._meshes[0].get_active_material(0) as ShaderMaterial).get_shader_parameter("tint_weight"), "not tinted")


func test_a_logger_swaps_the_pick_for_an_axe() -> void:
	var model := _model(_unit("miner", PLAYER))
	var pick: Node3D = model._tool.get_node("Pick")
	assert_true(pick.visible)
	model._logger_kit.show_axe(true)
	assert_false(pick.visible)
	assert_true(model._logger_kit._axe.visible)


func test_the_card_calls_the_unit_by_its_faction_name() -> void:
	var card: Control = autofree(UnitCard.facts("miner"))
	assert_string_starts_with((card.get_child(0) as Label).text, "Yeti Cub (Miner)")


func test_seeing_a_unit_gives_the_faction_away() -> void:
	var home: Vector2 = _keep(ENEMY).global_position + Vector2(-60, 0)
	_unit("swordsman", ENEMY, home)
	_keep(ENEMY)._check_faction_identified()
	assert_false(FactionManager.is_faction_identified(ENEMY, PLAYER), "unseen in the fog")
	_grid.set_reveal_all(PLAYER, true)
	_keep(ENEMY)._check_faction_identified()
	assert_true(FactionManager.is_faction_identified(ENEMY, PLAYER))
	assert_false(FactionManager.is_faction_identified(PLAYER, ENEMY), "only the side that saw it learns something")


func test_the_dead_and_the_hidden_tell_nothing() -> void:
	_grid.set_reveal_all(PLAYER, true)
	var unit: Unit = _unit("swordsman", ENEMY)
	unit.concealed = true
	_keep(ENEMY)._check_faction_identified()
	assert_false(FactionManager.is_faction_identified(ENEMY, PLAYER))
	unit.concealed = false
	unit._state = Unit.State.DEAD
	_keep(ENEMY)._check_faction_identified()
	assert_false(FactionManager.is_faction_identified(ENEMY, PLAYER))
