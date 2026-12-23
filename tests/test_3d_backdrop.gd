extends GutTest

var _shell: Node
var _main: Node
var _saved_quality: int


func before_all() -> void:
	_saved_quality = ArtStyle3D.quality
	seed(12345)
	GameManager.set_map_seed(7)
	WeatherManager.set_weather_events_enabled(false)
	WeatherManager.set_volcano_events_enabled(false)
	WeatherManager.force_snowstorm_end()
	WeatherManager.force_volcano_end()
	_shell = load("res://scenes/main_3d.tscn").instantiate()
	get_tree().root.add_child(_shell)
	for index in range(60):
		await get_tree().process_frame
		_main = get_node_or_null("/root/Main")
		if _main != null:
			break
	get_tree().current_scene = _main
	(_main.get_node("World/GridWorld") as GridWorld).set_dynamic_events_enabled(false)
	await _frames(30)


func after_all() -> void:
	ArtStyle3D.apply_quality(_saved_quality)
	WeatherManager.force_snowstorm_end()
	WeatherManager.force_volcano_end()
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)
	var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
	if grid != null:
		grid.set_dynamic_events_enabled(true)
	if _shell != null:
		_shell.free()
	_main = get_node_or_null("/root/Main")
	if _main != null:
		_main.free()
	GameManager.clear_map_seed()


func _frames(count: int) -> void:
	for index in range(count):
		await get_tree().process_frame


func _backdrop() -> Backdrop3D:
	return _shell.get_node("World3D/Backdrop3D") as Backdrop3D


func test_seeded_layout_replays_and_stays_outside_playable_cells() -> void:
	var backdrop := _backdrop()
	assert_gt(backdrop.layout_log.size(), 20, "three populated ridge layers exist")
	assert_gt(backdrop.detail_log.size(), 20, "distant silhouette dressing exists")
	var first := backdrop.layout_signature()
	# The range rings the valley: every peak and pine stands outside the
	# playable cells (positive valley distance), none in front of row 0.
	var front_z := (GridWorld.Y_MIN + 1) * Backdrop3D.CELL_WORLD
	for mountain in backdrop.layout_log:
		assert_gt(backdrop.valley_distance(float(mountain["x"]), float(mountain["z"])), 0.0, "peaks stand outside the valley")
		assert_lt(float(mountain["z"]), front_z, "no peaks in front of the board")
	for pine in backdrop.detail_log:
		assert_gt(backdrop.valley_distance(float(pine["x"]), float(pine["z"])), 0.0, "distant pines stay off the playable cells")
	assert_between(backdrop.stream_log.size(), 1, Backdrop3D.STREAM_COUNT, "a few mist streams roll off the ridges")
	assert_gt(backdrop.foreground_log.size(), 100, "the snowfield in front of the board is dressed")
	for prop in backdrop.foreground_log:
		assert_gt(float(prop["z"]), front_z, "foreground scenery stays off the playable rows")
		if str(prop["key"]).begins_with("foliage_pine"):
			assert_gt(float(prop["z"]), front_z + Backdrop3D.FOREST_GAP, "tall trees never cover the front lane")
	backdrop.setup(_main.get_node("World/GridWorld") as GridWorld)
	assert_eq(backdrop.layout_signature(), first, "the same map seed rebuilds identical backdrop geometry")


func test_tab_hides_and_restores_the_backdrop() -> void:
	var backdrop := _backdrop()
	assert_true(backdrop.visible, "surface view shows the backdrop")
	_main.get_node("PlayerController").set_view(true)
	await _frames(5)
	assert_false(backdrop.visible, "underground view hides all surface scenery")
	_main.get_node("PlayerController").set_view(false)
	await _frames(5)
	assert_true(backdrop.visible, "returning to the surface restores the backdrop")


func test_potato_drops_only_decorative_backdrop_details() -> void:
	_shell._apply_quality_live(ArtStyle3D.Quality.FANCY)
	var backdrop := _backdrop()
	assert_true(backdrop.get_node("Details").visible, "Fancy shows distant pines")
	_shell._apply_quality_live(ArtStyle3D.Quality.POTATO)
	assert_false(backdrop.get_node("Details").visible, "Potato hides distant pines")
	assert_true(backdrop.get_node("LargeForms").visible, "Potato retains cheap ground and ridge forms")
	assert_true(backdrop.visible, "Potato does not hide the whole backdrop")
	_shell._apply_quality_live(_saved_quality)


func test_volcano_erupts_lava_down_its_channels_and_cools() -> void:
	var backdrop := _backdrop()
	var volcano := backdrop.get_volcano()
	assert_not_null(volcano, "the backdrop builds a volcano")
	var crater := backdrop.volcano_crater()
	assert_gt(crater.y - Backdrop3D.GROUND_Y, 2.5, "the cone towers over the snowfield")
	var rear_z := (GridWorld.SURFACE_TOP - 1) * Backdrop3D.CELL_WORLD - 0.6
	assert_lt(backdrop.volcano_center().z + Backdrop3D.VOLCANO_RADIUS, rear_z, "the cone stays behind the board")
	assert_gte(volcano.flow_log.size(), 3, "several lava channels are carved")
	for flow in volcano.flow_log:
		var end: Vector3 = flow["end"]
		assert_lt(end.z, rear_z, "lava never reaches the playable rows")
		assert_lt(end.y, crater.y - 1.5, "the lava runs down to the foothills")
	for pine in backdrop.detail_log:
		var d := Vector2(float(pine["x"]) - Backdrop3D.VOLCANO_X, float(pine["z"]) - backdrop.volcano_center().z).length()
		assert_gt(d, Backdrop3D.VOLCANO_RADIUS, "no trees grow on the volcano")
	assert_eq(volcano.flow_progress, 0.0, "quiet volcano: no lava yet")
	volcano.advance(Volcano3D.FLOW_FILL_TIME * 0.5, true, false)
	assert_almost_eq(volcano.flow_progress, 0.5, 0.01, "the lava front runs down over the eruption")
	volcano.advance(Volcano3D.FLOW_FILL_TIME, true, false)
	assert_eq(volcano.flow_progress, 1.0, "the channels fill all the way to the lava field")
	assert_gt(volcano.heat, 0.9, "erupting lava is hot")
	volcano.advance(Volcano3D.COOL_TIME * 1.2, false, false)
	assert_almost_eq(volcano.heat, Volcano3D.RESIDUAL_HEAT, 0.01, "after the eruption the flows cool to crust")
	assert_eq(volcano.flow_progress, 1.0, "cooled flows stay as scars")
	volcano.flow_progress = 0.0
	volcano.heat = 0.0
	volcano.heat_front = 0.0


# Perf pass (mountain valley): the massif's split colouring (per-point inputs
# + per-corner finish) must reproduce the reference _ground_color() exactly.
func test_split_massif_colors_match_reference() -> void:
	var backdrop := _backdrop()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	backdrop._begin_point_colors(1)
	var checked := 0
	for i in range(400):
		var x := rng.randf_range(GridWorld.X_MIN * 0.32 - 10.0, (GridWorld.X_MAX + 1) * 0.32 + 10.0)
		var z := rng.randf_range(GridWorld.SURFACE_TOP * 0.32 - 20.0, 6.0)
		var point := Vector3(x, backdrop.height_at(x, z), z)
		var normal_y := rng.randf_range(0.2, 1.0)
		var shade := rng.randf()
		backdrop._store_point_color(0, point, backdrop.valley_distance(point.x, point.z))
		var fast: Color = backdrop._point_color(0, normal_y, shade)
		var reference: Color = backdrop._ground_color(point, Vector3(0.0, normal_y, 0.0), shade)
		assert_true(fast.is_equal_approx(reference), "split colour matches at %s" % point)
		checked += 1
	backdrop._end_point_colors()
	assert_eq(checked, 400)
