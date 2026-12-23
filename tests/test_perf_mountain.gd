extends GutTest

# Mountain-valley perf pass: the load-time probes and the caches/fast paths
# added to keep the bigger valley board cheap must stay correct.


func after_each() -> void:
	Probe3D.enabled = false
	Probe3D.reset()


func test_probe_lap_records_only_when_enabled() -> void:
	Probe3D.reset()
	Probe3D.enabled = false
	var t := Time.get_ticks_usec()
	var after := Probe3D.lap("load_test", t)
	assert_gte(after, t, "lap returns the current tick")
	assert_false(Probe3D.averages().has("load_test"), "disabled probes record nothing")
	Probe3D.enabled = true
	Probe3D.lap("load_test", after - 2000)
	assert_true(Probe3D.averages().has("load_test"), "enabled probes record the lap")
	assert_gte(float(Probe3D.averages()["load_test"]), 2.0, "lap measures from since_usec")


# Bounded fog diff: after every pass the recorded per-cell player states must
# equal the brute-force fog_state_at() everywhere, through moving vision,
# demotion to memory, memory expiry and reveal-all toggles.
func test_bounded_fog_diff_matches_brute_force() -> void:
	seed(12345)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(main)
	var grid: GridWorld = main.get_node("World/GridWorld")
	var fog: GridFogOfWar = grid._fog
	var saved_time: float = GameManager.match_time
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var mismatches := 0
	for step in range(60):
		fog._update_vision(GameManager.Team.PLAYER)
		for k in range(rng.randi_range(0, 4)):
			var center := Vector2i(rng.randi_range(GridWorld.X_MIN, GridWorld.X_MAX),
				rng.randi_range(GridWorld.SURFACE_TOP, GridWorld.Y_MAX))
			fog._reveal_circle(GameManager.Team.PLAYER, center, rng.randi_range(1, 9),
				[GridWorld.VISION_LAYER_BOTH, GridWorld.VISION_LAYER_SURFACE, GridWorld.VISION_LAYER_UNDERGROUND][k % 3])
		if step == 30:
			grid.set_reveal_all(GameManager.Team.PLAYER, true)
		elif step == 34:
			grid.set_reveal_all(GameManager.Team.PLAYER, false)
		GameManager.match_time += rng.randf_range(0.0, 4.0)
		fog._detect_player_fog_changes()
		for ix in range(fog._prev_player_states.size()):
			var states: Array = fog._prev_player_states[ix]
			for iy in range(states.size()):
				var cell := Vector2i(ix + GridWorld.X_MIN, iy + GridWorld.SURFACE_TOP)
				if states[iy] != grid.fog_state_at(GameManager.Team.PLAYER, cell):
					mismatches += 1
	assert_eq(mismatches, 0, "bounded diff tracks every cell's fog state")
	GameManager.match_time = saved_time
	main.free()
