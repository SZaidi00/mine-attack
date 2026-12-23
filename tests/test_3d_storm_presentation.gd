extends GutTest

# Stage 3 storm presentation (roadmap/ux-overhaul): screen-edge frost/whiteout
# overlay + focal storm readout, both driven by WeatherManager.

var _shell: Node


func before_all() -> void:
	seed(12345)
	GameManager.set_map_seed(7)
	WeatherManager.set_weather_events_enabled(false)
	WeatherManager.set_volcano_events_enabled(false)
	_shell = load("res://scenes/main_3d.tscn").instantiate()
	get_tree().root.add_child(_shell)
	for i in range(60):
		await get_tree().process_frame
		if get_node_or_null("/root/Main") != null:
			break
	get_tree().current_scene = get_node_or_null("/root/Main")
	await get_tree().process_frame


func after_all() -> void:
	WeatherManager.force_snowstorm_end()
	_shell.free()
	var sim: Node = get_node_or_null("/root/Main")
	if sim != null:
		sim.free()
	GameManager.clear_map_seed()


func test_target_is_zero_with_no_weather() -> void:
	assert_eq(StormOverlay.target_for(0.0, 0.0, 0.0), 0.0)


func test_warning_ramps_up_to_the_warning_peak() -> void:
	assert_almost_eq(StormOverlay.target_for(5.0, 5.0, 0.0), 0.0, 0.001)
	assert_almost_eq(StormOverlay.target_for(0.5, 5.0, 0.0), StormOverlay.WARNING_PEAK * 0.9, 0.001)


func test_storm_is_full_then_fades_over_its_last_seconds() -> void:
	assert_eq(StormOverlay.target_for(0.0, 0.0, 12.0), 1.0)
	assert_almost_eq(StormOverlay.target_for(0.0, 0.0, 1.5), 0.5, 0.001)
	assert_almost_eq(StormOverlay.target_for(0.0, 0.0, 0.1), 0.1 / StormOverlay.FADE_OUT_SECONDS, 0.001)


func test_readout_text_for_warning_storm_and_clear() -> void:
	# No snowstorm countdown: the mist streams carry the warning.
	assert_false(StormReadout.describe(3.2, 0.0).show, "the warning shows no countdown")
	var storm: Dictionary = StormReadout.describe(0.0, 12.0)
	assert_true(storm.show)
	assert_false(storm.warning)
	assert_eq(storm.title, "12")
	assert_eq(storm.sub, "SNOWSTORM")
	assert_false(StormReadout.describe(0.0, 0.0).show)


func test_overlay_and_readout_follow_a_forced_storm() -> void:
	var overlay: StormOverlay = _shell.get("_storm_overlay")
	var readout: StormReadout = _shell.get("_storm_readout")
	assert_not_null(overlay)
	assert_not_null(readout)
	assert_eq(overlay.get_intensity(), 0.0, "clear sky at start")
	assert_false(readout.is_showing())
	WeatherManager.force_snowstorm_start()
	await get_tree().create_timer(1.2).timeout
	assert_gt(overlay.get_intensity(), 0.5, "storm frost fades in")
	assert_true(readout.is_showing(), "readout appears")
	assert_ne(readout.get_title_text(), "")
	# Underground: the storm does not reach the mines, so neither does the overlay.
	_shell.get("_storm_overlay").set_underground_view(true)
	_shell.get("_storm_readout").set_underground_view(true)
	await get_tree().create_timer(1.2).timeout
	assert_lt(overlay.get_intensity(), 0.05, "no frost underground")
	assert_false(readout.is_showing(), "no readout underground")
	_shell.get("_storm_overlay").set_underground_view(false)
	_shell.get("_storm_readout").set_underground_view(false)
	WeatherManager.force_snowstorm_end()
	await get_tree().create_timer(1.5).timeout
	assert_lt(overlay.get_intensity(), 0.05, "frost clears after the storm")
	assert_false(readout.is_showing())


func test_volcano_owns_the_screen_over_a_storm() -> void:
	assert_false(StormOverlay.volcano_owns_screen(0.0, 0.0))
	assert_true(StormOverlay.volcano_owns_screen(3.0, 0.0), "warning counts")
	assert_true(StormOverlay.volcano_owns_screen(0.0, 9.0), "eruption counts")
	var both: Dictionary = StormReadout.describe_weather(2.0, 8.0, 0.0, 6.0)
	assert_eq(both.sub, "ERUPTION", "eruption beats storm in the readout")
	assert_true(both.volcano)


func test_volcano_readout_text() -> void:
	var warn: Dictionary = StormReadout.describe_weather(0.0, 0.0, 4.2, 0.0)
	assert_eq(warn.sub, "ERUPTION INCOMING")
	assert_eq(warn.title, "5")
	assert_true(warn.warning)
	var clear: Dictionary = StormReadout.describe_weather(0.0, 0.0, 0.0, 0.0)
	assert_false(clear.show)
	assert_false(clear.volcano)


func test_overlay_switches_to_the_ash_palette_during_an_eruption() -> void:
	var overlay: StormOverlay = _shell.get("_storm_overlay")
	var readout: StormReadout = _shell.get("_storm_readout")
	assert_false(overlay.is_volcano_mode())
	WeatherManager.force_volcano_start()
	await get_tree().create_timer(1.2).timeout
	assert_true(overlay.is_volcano_mode(), "volcano palette active")
	assert_gt(overlay.get_intensity(), 0.5)
	assert_true(readout.is_showing())
	WeatherManager.force_volcano_end()
	await get_tree().create_timer(1.8).timeout
	assert_false(overlay.is_volcano_mode())
	assert_lt(overlay.get_intensity(), 0.05)
