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
		fog._stamped.clear()  # the circles below bypass the unchanged-sources check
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


# Merging overlapping vision circles must light exactly the cells that drawing
# them one by one lights, and leave the same memories behind.
func test_merged_vision_matches_circle_by_circle() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(main)
	var grid: GridWorld = main.get_node("World/GridWorld")
	var fog: GridFogOfWar = grid._fog
	var team := GameManager.Team.PLAYER
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	fog._init_vision_maps()
	var circles: Array = []
	var before: Dictionary = {}
	var wrong_cells := 0
	var wrong_memories := 0
	for step in range(40):
		# A few circles move, the rest stay: columns are both kept and redrawn.
		for k in range(4):
			var circle := [Vector2i(rng.randi_range(GridWorld.X_MIN - 3, GridWorld.X_MAX + 3),
				rng.randi_range(GridWorld.SURFACE_TOP - 3, GridWorld.Y_MAX + 3)), rng.randi_range(1, 11),
				[GridWorld.VISION_LAYER_BOTH, GridWorld.VISION_LAYER_SURFACE, GridWorld.VISION_LAYER_UNDERGROUND][k % 3]]
			if circles.size() < 40:
				circles.append(circle)
			else:
				circles[rng.randi_range(0, 39)] = circle
		var now := float(step)
		fog._restamp(team, grid._vision_maps[team], grid._memory_maps[team], circles, now)
		fog._stamped[team] = {}
		var expected: Dictionary = {}
		for circle: Array in circles:
			var center: Vector2i = circle[0]
			var radius: int = circle[1]
			for x in range(center.x - radius, center.x + radius + 1):
				for y in range(center.y - radius, center.y + radius + 1):
					var surface: bool = y <= GridWorld.Y_MIN
					if (Vector2i(x, y) - center).length_squared() <= radius * radius \
							and x >= GridWorld.X_MIN and x <= GridWorld.X_MAX and y >= GridWorld.SURFACE_TOP and y <= GridWorld.Y_MAX \
							and not (circle[2] == GridWorld.VISION_LAYER_SURFACE and not surface) \
							and not (circle[2] == GridWorld.VISION_LAYER_UNDERGROUND and surface):
						expected[Vector2i(x, y)] = true
		for x in range(GridWorld.X_MIN, GridWorld.X_MAX + 1):
			for y in range(GridWorld.SURFACE_TOP, GridWorld.Y_MAX + 1):
				var cell := Vector2i(x, y)
				if fog._is_cell_visible(team, cell) != expected.has(cell):
					wrong_cells += 1
				if before.has(cell) and not expected.has(cell) \
						and grid._memory_maps[team][x - GridWorld.X_MIN][y - GridWorld.SURFACE_TOP] != now:
					wrong_memories += 1
		before = expected
	assert_eq(wrong_cells, 0)
	assert_eq(wrong_memories, 0, "a cell that just went dark is remembered from now")
	main.free()


## The BENCH stress spawn must land on open valley ground on each team's own
## side: the back rows of the valley board are mountains, and units spawned
## there were buried in rock.
func test_stress_spawn_cells_are_open_ground_on_each_side() -> void:
	var pilot: GDScript = load("res://tools/capture/capture_pilot.gd")
	var main: Node = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(main)
	var grid: GridWorld = main.get_node("World/GridWorld")
	for team in [GameManager.Team.PLAYER, GameManager.Team.ENEMY]:
		var cells: Array[Vector2i] = pilot.stress_cells(grid, team, 100)
		assert_eq(cells.size(), 100, "a full stress army fits on open ground")
		var bad := 0
		for cell in cells:
			var own_side: bool = cell.x <= 0 if team == GameManager.Team.PLAYER else cell.x >= 1
			if grid.is_mountain(cell) or not grid.is_walkable(cell) \
					or not grid.is_surface_row(cell.y) or not own_side:
				bad += 1
		assert_eq(bad, 0, "every stress cell is walkable valley ground on its own side")
	main.free()
