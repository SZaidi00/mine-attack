extends GutTest

# The 2D legacy mode: the original one-row board. The wide 3D map brought
# forests and timber, fog-aware models and new faction units; these checks keep
# the old board complete without them.

const PLAYER := GameManager.Team.PLAYER
const ENEMY := GameManager.Team.ENEMY
const DEFAULT_MAP: MapDefinition = preload("res://scripts/resources/maps/default.tres")
const Building = preload("res://scripts/world/building.gd")

var _main: Node
var _grid: GridWorld
var _ai: AIController
var _pc: PlayerController
var _hud: Node


func before_all() -> void:
	seed(12345)
	GameManager.set_map_seed(12345)
	GameManager.set_world_profile_request("legacy")
	GameManager.reset()
	EconomyManager.reset()
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	await get_tree().process_frame
	_grid = _main.get_node("World/GridWorld")
	_ai = _main.get_node("AIController")
	_pc = _main.get_node("PlayerController")
	_hud = _main.get_node("UI/HUD")
	_ai.set_process(false)
	WeatherManager.set_weather_events_enabled(false)
	WeatherManager.set_volcano_events_enabled(false)
	_grid.set_dynamic_events_enabled(false)


func after_all() -> void:
	_grid.set_dynamic_events_enabled(true)
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)
	_main.free()
	GameManager.set_world_profile_request("wide")
	GridWorld.apply_world_profile(DEFAULT_MAP)
	GameManager.clear_map_seed()
	GameManager.reset()
	EconomyManager.reset()
	FactionManager.reset()


func before_each() -> void:
	EconomyManager.reset()
	ResearchManager.reset()
	GameManager.game_active = true
	GameManager.ai_opener = "balanced"


func after_each() -> void:
	GameManager.ai_opener = "balanced"
	MatchFixture.free_structures(get_tree())


func _keep(team: int) -> Node2D:
	return _main.get_node("World/PlayerBuilding" if team == PLAYER else "World/EnemyBuilding")


func _set_gold(team: GameManager.Team, amount: int) -> void:
	EconomyManager.add_coin(team, amount - EconomyManager.get_coin(team))


func _place(scene: String, team: int, cell: Vector2i) -> Structure:
	var structure: Structure = load("res://scenes/%s.tscn" % scene).instantiate()
	structure.team = team
	structure.position = _grid.grid_to_world(cell)
	_main.get_node("Structures").add_child(structure)
	return structure


# ─── No forest, no timber ───

func test_wood_is_paid_in_gold() -> void:
	assert_false(EconomyManager.has_timber())
	_set_gold(PLAYER, 300)
	assert_true(EconomyManager.can_afford_timber(PLAYER, 300))
	assert_false(EconomyManager.can_afford_timber(PLAYER, 301))
	assert_true(EconomyManager.spend_timber(PLAYER, 120))
	assert_eq(EconomyManager.get_coin(PLAYER), 180, "from the one wallet there is")
	EconomyManager.add_timber(PLAYER, 20)
	assert_eq(EconomyManager.get_coin(PLAYER), 200)
	for kind: String in ["tower", "wall", "lantern", "trap"]:
		assert_eq(PlayerBuildPlacement.currency_name(kind), "gold", kind)


func test_maps_with_forests_keep_timber() -> void:
	GridWorld.apply_world_profile(DEFAULT_MAP)
	assert_true(EconomyManager.has_timber())
	assert_eq(PlayerBuildPlacement.currency_name("tower"), "timber")
	GridWorld.apply_world_profile(load("res://scripts/resources/maps/legacy.tres"))


func test_demolishing_pays_gold_back() -> void:
	var tower := _place("tower", PLAYER, Vector2i(-20, 0))
	tower.total_cost = 200
	_set_gold(PLAYER, 0)
	tower.demolish()
	assert_eq(EconomyManager.get_coin(PLAYER), roundi(200 * Constants.STRUCTURE_DEMOLISH_REFUND_RATIO))


func test_hud_offers_nothing_that_needs_a_forest() -> void:
	assert_false((_hud._timber_label as Label).visible)
	assert_null(_hud._timber_label.get_parent().get_node_or_null("TimberLabelIcon"))
	for card in _hud._menus._build_cards:
		assert_ne(card.kind, "lumber_camp")
	assert_eq(_hud._job_panel.count_buttons.keys(), [Unit.Job.MINE], "one crew: gold")


func test_new_miners_switch_skips_timber() -> void:
	var base := _keep(PLAYER)
	base.call("clear_miner_rally")
	assert_eq(_pc.workers.cycle_new_miners(), "")
	assert_eq(base.call("get_miner_rally"), Building.MinerRally.MINE)
	assert_eq(_pc.workers.cycle_new_miners(), "", "no complaint about a missing camp")
	assert_eq(base.call("get_miner_rally"), Building.MinerRally.NONE)


# ─── The enemy commander builds from its gold ───

func test_ai_saves_gold_for_vision_then_miners_then_a_tower() -> void:
	var crew: int = Constants.ENEMY_MINER_UPGRADE_MIN_CREW
	assert_eq(_ai._economy._current_save_goal(crew, 1), Lantern.cost_for(false, 1), "vision first")
	_place("lantern", ENEMY, Vector2i(24, 0))
	assert_eq(_ai._economy._current_save_goal(crew, 1), int(Constants.MINER_UPGRADE_COSTS[2]))
	assert_eq(_ai._economy._current_save_goal(crew, 2), FactionManager.get_structure_cost(ENEMY, "tower"))
	_place("tower", ENEMY, Vector2i(20, 0))
	assert_eq(_ai._economy._current_save_goal(crew, 2), 0, "then everything goes to the army")
	assert_eq(_ai._economy._current_save_goal(1, 1), 0, "a wiped crew never saves")


func test_turtle_saves_for_its_tower_first() -> void:
	GameManager.ai_opener = "turtle"
	var tower: int = FactionManager.get_structure_cost(ENEMY, "tower")
	assert_eq(_ai._economy._current_save_goal(6, 1), tower)
	_set_gold(ENEMY, tower)
	assert_true(_ai._awareness._run_tower_placement())
	assert_eq(EconomyManager.get_coin(ENEMY), 0, "paid in gold")


func test_ai_keeps_building_with_gold() -> void:
	_set_gold(ENEMY, Lantern.cost_for(false, 1))
	assert_true(_ai._awareness._run_lantern_placement())
	assert_eq(EconomyManager.get_coin(ENEMY), 0)
	var tower: int = FactionManager.get_structure_cost(ENEMY, "tower")
	_set_gold(ENEMY, tower)
	assert_false(_ai._awareness._run_tower_placement(), "level 2 miners come before the tower")
	EconomyManager._miner_level[ENEMY] = 2
	assert_true(_ai._awareness._run_tower_placement())
	_set_gold(ENEMY, tower + Constants.ENEMY_GOLD_TOWER_BUFFER)
	assert_false(_ai._awareness._run_tower_placement(), "a second one only from a full treasury")
	_set_gold(ENEMY, 5000)
	assert_true(_ai._awareness._run_tower_placement())


# ─── View ───

func test_camera_reaches_the_sky_over_the_keeps() -> void:
	var camera: Camera2D = _pc.camera
	var before := camera.position
	camera.position = Vector2(0, -5000)
	_pc._view_slide_target = Vector2.INF
	_pc._camera_helper._process_camera(0.0)
	var top: float = camera.position.y - _pc.get_viewport().get_visible_rect().size.y / (2.0 * camera.zoom.y)
	assert_lt(top, _keep(PLAYER).position.y - 250.0, "the hit point bar clears the top bar")
	camera.position = before


func test_minimap_view_frame_stays_on_the_minimap() -> void:
	var minimap: Control = _hud.get_node("Minimap")
	var camera: Camera2D = _pc.camera
	var before := camera.position
	for at: Vector2 in [Vector2(0, -150), Vector2(-1280, -400), Vector2(1280, 900)]:
		camera.position = at
		assert_true(Rect2(Vector2.ZERO, minimap.size).grow(0.01).encloses(minimap.view_frame()), str(at))
	camera.position = before


func test_fog_hides_enemy_structures() -> void:
	var cell := Vector2i(20, 0)
	var built: Array[Structure] = [_place("tower", ENEMY, cell), _place("lantern", ENEMY, cell + Vector2i(2, 0)),
		_place("wall_segment", ENEMY, cell + Vector2i(4, 0))]
	for structure in built:
		structure._process(0.0)
		assert_false(structure.visible, "%s is not given away" % structure.name)
	_grid.set_reveal_all(PLAYER, true)
	for structure in built:
		structure._process(0.0)
		assert_true(structure.visible)
		assert_eq(structure.modulate, Color.WHITE)
	_grid.set_reveal_all(PLAYER, false)
	var own := _place("tower", PLAYER, Vector2i(-20, 0))
	own._process(0.0)
	assert_true(own.visible, "own structures always show")


func test_faction_units_have_their_own_sprite_per_team() -> void:
	for id: String in ["oracle", "yeti", "steambot", "treant"]:
		var data: UnitData = load("res://scripts/resources/units/%s.tres" % id)
		assert_ne(data.player_textures[0], data.enemy_textures[0], "%s: friend and foe differ" % id)
		assert_eq(data.player_textures[0].get_height(), 48, "%s is as tall as the other units" % id)
		assert_eq(data.enemy_textures[0].get_height(), 48)


# ─── Volcano ───

func test_meteors_keep_their_size_on_the_one_row_board() -> void:
	var meteor: Meteor = load("res://scenes/effects/meteor.tscn").instantiate()
	meteor.setup(Vector2.ZERO)
	assert_eq(meteor.impact_radius, Constants.VOLCANO_METEOR_RADIUS_CELLS * GridWorld.CELL_SIZE)
	assert_eq(meteor.burn_radius, Constants.VOLCANO_BURN_RADIUS_CELLS * GridWorld.CELL_SIZE)
	meteor.free()
	var scatter := MeteorScatter.new()
	for i in range(20):
		assert_eq(scatter.next_cell(_grid).y, 0)
