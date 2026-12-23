extends GutTest

# Underground overhaul: extruded rock relief that stays fog-honest, the
# two-level ground query, crew lamps, the depth ruler and ladder visibility.

const SHAFT_CELL := Vector2i(-50, 3)

var _shell: Node
var _main: Node
var _saved_quality: int


func before_all() -> void:
	_saved_quality = ArtStyle3D.quality


func after_all() -> void:
	ArtStyle3D.apply_quality(_saved_quality)


func before_each() -> void:
	GameManager.set_map_seed(7)
	WeatherManager.set_weather_events_enabled(false)
	WeatherManager.set_volcano_events_enabled(false)
	_shell = load("res://scenes/main_3d.tscn").instantiate()
	get_tree().root.add_child(_shell)
	await _frames(5)
	_main = get_node("/root/Main")
	(_main.get_node("World/GridWorld") as GridWorld).set_dynamic_events_enabled(false)
	_main.get_node("PlayerController").set_view(true)
	await _frames(5)


func after_each() -> void:
	_shell.free()
	if is_instance_valid(_main):
		_main.free()
	EconomyManager.reset()
	ResearchManager.reset()
	GameManager.clear_map_seed()
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)


func _frames(count: int) -> void:
	for i in range(count):
		await get_tree().process_frame


func _terrain() -> Node3D:
	return _shell.get_node("World3D/Terrain3D")


func _height_at(cell: Vector2i) -> float:
	var size: float = HeightField3D.CELL_WORLD
	return _terrain().world_height_at((cell.x + 0.5) * size, (cell.y + 0.5) * size)


func test_tunnels_are_low_and_rock_is_high() -> void:
	var grid: GridWorld = _main.get_node("World/GridWorld")
	assert_null(grid.get_cell(SHAFT_CELL), "fixture: the shaft is dug")
	grid.set_reveal_all(GameManager.Team.PLAYER, true)
	assert_almost_eq(_height_at(SHAFT_CELL), 0.0, 0.001, "tunnel floor stays at unit height")
	assert_almost_eq(_height_at(SHAFT_CELL + Vector2i(1, 0)), Presentation3D.ROCK_HEIGHT, 0.001,
		"undug rock stands above the floor")
	grid.set_reveal_all(GameManager.Team.PLAYER, false)


func test_unseen_tunnels_look_like_solid_rock() -> void:
	var grid: GridWorld = _main.get_node("World/GridWorld")
	var enemy_shaft := Vector2i(50, 3)
	assert_null(grid.get_cell(enemy_shaft), "fixture: the enemy shaft is dug")
	assert_eq(grid.fog_state_at(GameManager.Team.PLAYER, enemy_shaft), 0, "fixture: never seen")
	assert_almost_eq(_height_at(enemy_shaft), Presentation3D.ROCK_HEIGHT, 0.001,
		"relief never reveals an unexplored tunnel")


func test_crew_lamps_follow_the_quality_budget() -> void:
	ArtStyle3D.quality = ArtStyle3D.Quality.POTATO
	assert_eq(MineLights3D.lamp_budget(), 0, "Potato carries no headlamps")
	ArtStyle3D.quality = ArtStyle3D.Quality.STANDARD
	assert_eq(MineLights3D.lamp_budget(), 5)
	var lights: MineLights3D = _shell.get_node("World3D/MineLights3D")
	assert_true(lights.visible, "lamps show with the underground view")
	assert_lte(lights.lit_count(), 12, "lamp pool stays bounded")
	_main.get_node("PlayerController").set_view(false)
	assert_false(lights.visible, "no mine light leaks onto the surface")


func test_depth_ruler_explains_locked_layers() -> void:
	assert_eq(LayerIndicator.max_layer(), int(Constants.MINER_STATS[1].max_layer))
	assert_eq(DepthRuler.lock_text(1, 2), "")
	assert_eq(DepthRuler.lock_text(3, 2), "Needs Miner Lv 2")
	assert_eq(DepthRuler.lock_text(7, 2), "Needs Miner Lv 3")
	assert_true((_shell.get_node("DepthRuler") as DepthRuler).visible)
	_main.get_node("PlayerController").set_view(false)
	assert_false((_shell.get_node("DepthRuler") as DepthRuler).visible)


func test_surface_warfare_caps_reach_without_granting_it() -> void:
	ResearchManager._levels[GameManager.Team.PLAYER]["surface_war"] = 1
	assert_eq(LayerIndicator.max_layer(), int(Constants.MINER_STATS[1].max_layer),
		"a level 1 crew gains no depth from Surface Warfare")
	EconomyManager._miner_level[GameManager.Team.PLAYER] = 3
	assert_eq(LayerIndicator.max_layer(), 4, "a level 3 crew is capped at layer 4")
	assert_eq(DepthRuler.lock_text(5, 4), "Sealed by Surface Warfare")


func test_climbers_switch_layers_at_the_crust() -> void:
	var entry: Node2D = _main.get_node("World/PlayerMineEntry")
	var unit: Node2D = null
	for u in get_tree().get_nodes_in_group("units"):
		if u.get("team") == GameManager.Team.PLAYER:
			unit = u
			break
	assert_not_null(unit, "fixture: the match starts with miners")
	if unit == null:
		return
	unit.set_process(false)
	var proxy := UnitProxy3D.create(unit)
	add_child_autofree(proxy)
	var top: Vector2 = entry.call("get_ladder_top")
	unit.set("_state", Unit.State.CLIMB_DOWN)
	unit.set("is_underground", false)
	unit.global_position = top
	assert_true(proxy._on_layer(false), "a climber at the portal is on the surface")
	unit.global_position = Vector2(top.x, GridWorld.CELL_SIZE * 3.0)
	assert_false(proxy._on_layer(false), "deep in the shaft it left the surface")
	assert_true(proxy._on_layer(true), "and shows in the mine")


func test_bulk_fog_read_matches_the_per_cell_query() -> void:
	var grid: GridWorld = _main.get_node("World/GridWorld")
	var team := GameManager.Team.PLAYER
	# A remembered cell and an expired one join the live vision.
	grid._memory_maps[team][40][20] = GameManager.match_time
	grid._memory_maps[team][41][20] = GameManager.match_time - Constants.FOG_MEMORY_DURATION - 1.0
	var origin := Vector2i(GridWorld.X_MIN - 2, GridWorld.SURFACE_TOP - 2)
	var size := Vector2i(GridWorld.X_MAX - GridWorld.X_MIN + 5, GridWorld.Y_MAX - GridWorld.SURFACE_TOP + 5)
	var bulk := grid.fog_states_rect(team, origin, size)
	var mismatches := 0
	for y in range(size.y):
		for x in range(size.x):
			if bulk[y * size.x + x] != grid.fog_state_at(team, origin + Vector2i(x, y)):
				mismatches += 1
	assert_eq(mismatches, 0, "bulk and per-cell fog agree everywhere, off-map skirt included")
	assert_true(bulk.has(1) and bulk.has(2), "fixture covers remembered and visible cells")


func test_queued_terrain_rebuilds_are_spread_over_frames() -> void:
	var terrain := _terrain()
	terrain._queue_all()
	var queued: int = terrain._dirty.size()
	terrain._process(0.0)
	assert_lt(terrain._dirty.size(), queued, "every frame makes progress")
	await _frames(queued + 2)
	assert_lt(terrain._dirty.size(), queued, "the queue drains")
