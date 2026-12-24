extends Node
## Capture pilot: survives the menu→game scene swap (parented to the root
## window by capture_driver.gd) and steers the match to a deterministic set
## of screenshots. See capture_driver.gd for the argument contract.
##
## Drives a throwaway match through deterministic camera and event poses.
## Forced weather uses WeatherManager's own start/end routines and is ended
## again after the shot. Underground/breach poses finish real lantern
## placements for readable light pools; breach uses GridWorld's public damage
## API and restores its temporary reveal-all override after capture. R7 unit
## galleries freeze real Unit scenes after _ready and carve a lantern-lit tunnel
## through the same public APIs, so every sim-wide unit scan sees a real Unit.

const WEATHER_LEAD_SEC := 3.0
const ZOOMOUT_FACTOR := 0.5
const BATTLE_HP: int = 1000000
const WALK_RADIUS: float = 7.0 * GridWorld.CELL_SIZE  # --walk: around the crater
const BATTLE_DEPTH: int = 6  # cells past the middle each army marches to
const UNIT_IDS: Array[String] = [
	"miner", "pigeon", "archer", "wizard", "engineer", "dragon", "swordsman", "crawler",
]

var _config: Dictionary = {}
var _elapsed := 0.0
var _shot_idx := 0
var _pending_captures := 0
var _pc: Node = null
var _shell: Node = null
var _weather_active := ""
var _breach_revealed := false
var _dunes_revealed := false
var _fortress_revealed := false
var _survey_revealed := false
var _ui_prepared := false
var _lineup_units: Array[Node2D] = []
var _lineup_revealed := false
var _lineup_focus := Vector2.ZERO
var _stress_spawned := false
var _battle_units: Array[Unit] = []
var _battle_orders_in: float = 0.0
var _player_placed: bool = false
# BENCH whole-frame stats (wall clock between pilot frames + engine monitors).
var _frame_last_usec := 0
var _frame_ms: PackedFloat32Array = PackedFloat32Array()
var _process_ms_total := 0.0
var _physics_ms_total := 0.0
var _gpu_ms_total := 0.0
var _cpu_render_ms_total := 0.0
var _draw_calls_total := 0.0
var _primitives_total := 0.0
var _frame_samples := 0
## Script time per frame: from the first _process to the start of drawing. A
## display that caps the frame rate hides what is left to spare; this does not.
var _logic_ms: PackedFloat32Array = PackedFloat32Array()
var _logic_started: int = 0
var _bench_frames := 0
const WARMUP_FRAMES := 300
# BENCH load time: wall clock from the driver's scene change to the first
# frame where the shell is set up and the terrain's first full build is done.
var _load_start_usec := 0
var _load_reported := false


## Surface-band camera focus, computed at runtime from the live GridWorld
## statics (no longer compile-time constants) — the sim has applied its wide
## profile long before any pose runs, but the value must not be baked into a
## const.
func _surface_cam_pos() -> Vector2:
	return Vector2(0.0, (GridWorld.SURFACE_TOP + GridWorld.SURFACE_ROWS * 0.5) * GridWorld.CELL_SIZE)


func setup(config: Dictionary) -> void:
	_config = config


func mark_load_start() -> void:
	_load_start_usec = Time.get_ticks_usec()


func _check_load_done() -> void:
	if _load_reported or _load_start_usec == 0 or _shell == null or _shell.get("_pc") == null:
		return
	var terrain: Node = _shell.get("_terrain")
	if terrain != null and bool(terrain.get("_dirty_all")):
		return
	_load_reported = true
	if not Probe3D.enabled:
		return
	var parts: Array[String] = []
	var avgs := Probe3D.averages()
	var labels: Array = avgs.keys()
	labels.sort()
	for label: String in labels:
		if label.begins_with("load_") or label == "terrain_full_rebuild":
			parts.append("%s %.1f" % [label.trim_prefix("load_"), avgs[label]])
	print("BENCH load: %.0f ms | %s" % [(Time.get_ticks_usec() - _load_start_usec) / 1000.0, " | ".join(parts)])


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(_config.out)


func _process(delta: float) -> void:
	if _pc == null:
		_pc = get_node_or_null("/root/Main/PlayerController")
		if _pc == null or _pc.camera == null:
			return
		# 3D branch: the camera rig lives on the main_3d shell. PlayerController
		# set_view() still drives it (view_mode_changed), but dolly/focus are
		# rig state — reach the shell node once it exists.
		_shell = get_node_or_null("/root/Main3D")
		# --quality: force a preset for this run only (BENCH comparisons).
		var forced := str(_config.get("quality", ""))
		if _shell != null and forced in ["potato", "standard", "fancy"]:
			_shell.call("_apply_quality_live", ArtStyle3D.quality_from_string(forced))
	_check_load_done()
	if not _ui_prepared:
		var hints := get_node_or_null("/root/Main/UI/HUD/TutorialHints")
		if hints != null:
			hints.visible = false
			hints.set_process(false)
			_ui_prepared = true
	for unit in _lineup_units:
		if is_instance_valid(unit):
			unit.position = unit.get_meta("lineup_position")
			unit.is_underground = bool(unit.get_meta("lineup_underground"))
			var action: StringName = unit.get_meta("lineup_action", &"")
			unit.set("_state", _lineup_state(action))
			var action_time := _elapsed + delta - float(unit.get_meta("lineup_started", _elapsed))
			if action == &"attack":
				var cooldown := maxf(unit.data.attack_cooldown, 0.05)
				unit.set("_attack_timer", cooldown - fposmod(action_time, cooldown))
			elif action == &"mine":
				var period := 1.0 / maxf(unit.data.mining_swings_per_sec, 0.1)
				unit.set("_mine_timer", period - fposmod(action_time, period))
	if int(_config.get("stress_units", 0)) > 0 and not _stress_spawned:
		_spawn_stress_units()
	if _config.has("first_person"):
		_drive_player(delta)
	_battle_orders_in -= delta
	if not _battle_units.is_empty() and _battle_orders_in <= 0.0:
		_battle_orders_in = 0.5
		_drive_battle()
	_elapsed += delta
	if Probe3D.enabled:
		_sample_frame()
	var shots: Array = _config.shots
	if _shot_idx >= shots.size():
		# The last shot's capture coroutine may still be awaiting its frames —
		# only wrap up once every save has landed. A bench window keeps the
		# match running past the shots so Probe3D accumulates real load.
		if _pending_captures == 0:
			var bench: float = float(_config.get("bench", 0.0))
			if bench > 0.0 and _elapsed < bench:
				return
			_end_forced_weather()
			if Probe3D.enabled:
				print("BENCH script-time report (avg ms per sample):")
				print(Probe3D.report())
				print(_frame_report())
				if not _battle_units.is_empty():
					print("BENCH battle: %d of %d fighters in combat at the end" % [_battle_units.filter(
						func(u: Unit) -> bool: return is_instance_valid(u) and u._state == Unit.State.ATTACK).size(), _battle_units.size()])
			print("Capture: done (%d shots in %s)" % [shots.size(), _config.out])
			get_tree().quit()
		return
	var shot: Dictionary = shots[_shot_idx]
	# Weather shots need a head start so particles/overlay are visible.
	if (shot.pose == "storm" or shot.pose == "volcano") \
			and _weather_active != shot.pose \
			and _elapsed >= shot.t - WEATHER_LEAD_SEC:
		_begin_forced_weather(shot.pose)
	if _elapsed < shot.t:
		return
	_apply_pose(shot)
	_shot_idx += 1


func _apply_pose(shot: Dictionary) -> void:
	if _config.has("mist_surge") and _shell != null:
		var backdrop := _shell.find_child("Backdrop3D", true, false) as Backdrop3D
		if backdrop != null:
			backdrop.set_process(false)
			backdrop.set_storm_surge(float(_config.mist_surge))
	match shot.pose:
		"start":
			pass  # camera untouched since match start
		"surface", "storm", "volcano":
			# Weather shots read best from the surface bookmark. The rig
			# follows PlayerController's view_mode_changed signal.
			_pc.set_view(false)
			if _shell != null:
				if shot.pose == "surface":
					_shell.pose_camera(Presentation3D.to_3d(_surface_cam_pos()), 12.0, _shell.SURFACE_PITCH_DEGREES)
				else:
					_shell.pose_camera(Presentation3D.to_3d(_surface_cam_pos() + Vector2(-1000.0, 0.0)), 10.5, _shell.SURFACE_PITCH_DEGREES)
		"zoomout":
			_pc.set_view(false)
			if _shell != null:
				_shell.pose_camera(Vector3.ZERO, 16.0, _shell.SURFACE_PITCH_DEGREES)
		"overview":
			# The whole surface at once, fog off: closer to a map than to a view
			# the player can have.
			_pc.set_view(false)
			var board := get_node("/root/Main/World/GridWorld") as GridWorld
			board.set_reveal_all(GameManager.Team.PLAYER, true)
			_survey_revealed = true
			if _shell != null:
				_shell.get_node("World3D/Terrain3D").force_full_rebuild()
				_shell.pose_camera(Presentation3D.to_3d(board.grid_to_world(
					Vector2i(0, GridWorld.SURFACE_TOP / 2))), 16.0, 75.0)
				_shell._dolly = maxf(16.0, -GridWorld.SURFACE_TOP * 0.36)
				_shell._zoom_target = _shell._dolly
		"underground":
			_pc.set_view(true)
			var lantern_cell := Vector2i(get_node("/root/Main").get("map_definition").player_mine_cell.x, 3)
			_ensure_underground_lantern(lantern_cell)
			var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
			if grid != null and _shell != null:
				_shell.pose_camera(Presentation3D.to_3d(grid.grid_to_world(lantern_cell)),
					4.0, _shell.UNDERGROUND_PITCH_DEGREES)
		"breach":
			_pc.set_view(true)
			var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
			if grid != null:
				var wall_cells: Array = grid.get_wall_cells()
				if not wall_cells.is_empty():
					var center: Vector2i = wall_cells[int(wall_cells.size() / 2)]
					grid.set_reveal_all(GameManager.Team.PLAYER, true)
					_breach_revealed = true
					grid.damage_cell(center, 100000, 3)
					_ensure_underground_lantern(center)
					if _shell != null:
						_shell.pose_camera(Presentation3D.to_3d(grid.grid_to_world(center)),
							4.5, _shell.UNDERGROUND_PITCH_DEGREES)
		"caves":
			# Open the player's first treasure cave and frame it underground.
			_pc.set_view(true)
			var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
			if grid != null and not grid._caves.caves.is_empty():
				var cave: Dictionary = grid._caves.caves[0]
				grid.set_reveal_all(GameManager.Team.PLAYER, true)
				_breach_revealed = true
				grid._caves.open_cave(cave.id, GameManager.Team.PLAYER)
				if _shell != null:
					_shell.pose_camera(Presentation3D.to_3d(grid.grid_to_world(cave.center)),
						3.5, _shell.UNDERGROUND_PITCH_DEGREES)
		"base":
			_pc.set_view(false)
			var building := _find_building(GameManager.Team.PLAYER)
			if building != null:
				building.call("queue_unit", "dragon")
				if _shell != null:
					_shell.pose_camera(Presentation3D.to_3d(building.global_position) + Vector3(2.0, 0.0, 0.0),
						8.0, _shell.SURFACE_PITCH_DEGREES)
		"dunes":
			_pc.set_view(false)
			var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
			if grid != null:
				grid.set_reveal_all(GameManager.Team.PLAYER, true)
				_dunes_revealed = true
			if _shell != null:
				_shell.pose_camera(Presentation3D.to_3d(_surface_cam_pos()), 10.5, _shell.SURFACE_PITCH_DEGREES)
		"fortress":
			_pc.set_view(false)
			var building := _find_building(GameManager.Team.ENEMY)
			var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
			if grid != null:
				grid.set_reveal_all(GameManager.Team.PLAYER, true)
				_fortress_revealed = true
			FactionManager.identify_faction(GameManager.Team.ENEMY)
			var hud := get_node_or_null("/root/Main/UI/HUD")
			if hud != null and hud.get("_faction_popup") != null:
				hud.get("_faction_popup").visible = false
			if building != null and _shell != null:
				_shell.pose_camera(Presentation3D.to_3d(building.global_position), 7.0, _shell.SURFACE_PITCH_DEGREES)
		"units", "units_underground", "unit_actions", "unit_actions_underground":
			var underground: bool = shot.pose.ends_with("_underground")
			var actions: bool = shot.pose.begins_with("unit_actions")
			_pc.set_view(underground)
			var focus := _spawn_unit_lineup(underground, actions)
			if _shell != null:
				var pitch: float = _shell.UNDERGROUND_PITCH_DEGREES if underground else _shell.SURFACE_PITCH_DEGREES
				var dolly := 3.5 if underground or actions else 6.0
				_shell.pose_camera(Presentation3D.to_3d(focus), dolly, pitch)
		"custom", "survey":
			# 3D branch: custom/survey:X:Y:Z = focus (X, Y world units) + dolly Z.
			if shot.pose == "survey":
				var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
				if grid != null:
					grid.set_reveal_all(GameManager.Team.PLAYER, true)
					_survey_revealed = true
				if _shell != null:
					_shell.get_node("World3D/Terrain3D").force_full_rebuild()
					_shell.get_node("World3D/Fog3D")._rebuild()
			if _shell != null:
				var pitch: float = _shell.UNDERGROUND_PITCH_DEGREES \
					if _pc.get_current_view_mode() == PlayerController.ViewMode.UNDERGROUND \
					else _shell.SURFACE_PITCH_DEGREES
				_shell.pose_camera(Vector3(shot.pos.x * 0.01, 0.0, shot.pos.y * 0.01), shot.zoom, pitch)
	_capture(shot)


func _find_building(team: GameManager.Team) -> Node2D:
	for building in get_tree().get_nodes_in_group("buildings"):
		if building is Node2D and building.get("team") == team:
			return building
	return null


func _lineup_action(unit: Unit, actions: bool) -> StringName:
	if not actions:
		return &""
	if unit.data.is_miner:
		return &"mine"
	if unit.data.is_engineer:
		return &"repair"
	if unit.data.is_fighter:
		return &"attack"
	return &""


func _lineup_state(action: StringName) -> int:
	match action:
		&"mine":
			return Unit.State.MINE
		&"repair":
			return Unit.State.REPAIR
		&"attack":
			return Unit.State.ATTACK
	return Unit.State.IDLE


func _spawn_unit_lineup(underground: bool, actions := false) -> Vector2:
	if not _lineup_units.is_empty():
		return _lineup_focus
	_clear_unit_lineup()
	var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
	var container := get_node_or_null("/root/Main/Units")
	if grid == null or container == null:
		return Vector2.ZERO
	grid.set_reveal_all(GameManager.Team.PLAYER, true)
	_lineup_revealed = true
	var row := 3 if underground else (-3 if actions else -2)
	for i in range(UNIT_IDS.size()):
		var cell := Vector2i(-9 + (i % 4) * 2, row + floori(i / 4.0) * 2) if underground \
			else Vector2i(-7 + i * 2, row)
		if underground:
			grid.damage_cell(cell, 100000, 3)
		var unit: Unit = load("res://scenes/unit.tscn").instantiate()
		unit.data = load("res://scripts/resources/units/%s.tres" % UNIT_IDS[i]).duplicate(true)
		unit.is_underground = underground
		unit.position = grid.grid_to_world(cell)
		container.add_child(unit)
		unit.set_process(false)
		var action := _lineup_action(unit, actions)
		unit.set("_state", _lineup_state(action))
		unit.set("_mine_target_angle", -PI * 0.5 if actions else 0.0)
		var aim_offset := Vector2(0.0, -32.0) if actions else Vector2(32.0, 0.0)
		unit.set("_target_position", unit.position + aim_offset)
		unit.set_meta("lineup_position", unit.position)
		unit.set_meta("lineup_underground", underground)
		unit.set_meta("lineup_action", action)
		unit.set_meta("lineup_started", _elapsed)
		_lineup_units.append(unit)
	_lineup_focus = grid.grid_to_world(Vector2i(-6, row + 1)) if underground else grid.grid_to_world(Vector2i(0, row))
	if underground:
		grid.damage_cell(Vector2i(-6, row + 1), 100000, 3)
		_ensure_underground_lantern(Vector2i(-6, row + 1))
	return _lineup_focus


## BENCH stress load: spawn n units per team across the surface band — real,
## live units (process on) so the sim, proxies, fog, and combat feedback all
## see genuine load. Reveal-all keeps every proxy on the expensive visible
## path; half the player army stays selected so HP bars render too.
func _spawn_stress_units() -> void:
	var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
	var container := get_node_or_null("/root/Main/Units")
	if grid == null or container == null:
		return  # Scene still mounting; retry next frame.
	_stress_spawned = true
	grid.set_reveal_all(GameManager.Team.PLAYER, true)
	var n: int = int(_config.get("stress_units", 0))
	var scene: PackedScene = load("res://scenes/unit.tscn")
	# Each team spawns on its own half so the bench load persists for the
	# whole window instead of brawling to death at the midfield line.
	# --round or --four with --battle: every army, around the crater.
	var around_crater: bool = GameManager.teams.size() > 2 and _config.get("battle", false)
	var sides: Array[GameManager.Team] = [GameManager.Team.PLAYER, GameManager.Team.ENEMY]
	if around_crater:
		sides = GameManager.teams
	var cells := {}
	for side in sides:
		cells[side] = crater_cells(grid, side, n) if around_crater else stress_cells(grid, side, n)
	# Fill every side up to n, its starting miners included.
	n -= Unit.allies(get_tree(), GameManager.Team.PLAYER).size() if around_crater else 0
	var spawned := 0
	var type_idx := 0
	while spawned < n * sides.size():
		var team: GameManager.Team = sides[spawned / n]
		var i := spawned % n
		var team_cells: Array[Vector2i] = cells[team]
		if team_cells.is_empty():
			break
		var cell: Vector2i = team_cells[i % team_cells.size()]
		var unit: Unit = scene.instantiate()
		var id: String = UNIT_IDS[type_idx % UNIT_IDS.size()]
		# Crawlers live underground; around the crater the faction's own unit takes their place.
		if around_crater and id == "crawler":
			id = FactionManager.get_signature_unit(team)
		unit.data = load("res://scripts/resources/units/%s.tres" % id).duplicate(true)
		type_idx += 1
		unit.team = team
		unit.is_underground = false
		unit.position = grid.grid_to_world(cell)
		container.add_child(unit)
		if team == GameManager.Team.PLAYER and i % 2 == 0 and not _config.has("first_person"):
			unit.selected = true
		if _config.get("battle", false):
			unit.hp = BATTLE_HP
			if unit.data.is_fighter:
				_battle_units.append(unit)
		spawned += 1


## First-person load test: one player on foot in the middle of the battle.
## --walk circles through it and strikes on its own; --play leaves the controls
## to whoever sits at the keyboard. Nobody dies, so the load stays the same.
func _drive_player(delta: float) -> void:
	var director := get_node_or_null("/root/Main/FirstPersonDirector") as FirstPersonDirector
	if director == null or director.avatar == null or not _stress_spawned:
		return
	var view := director.get_node_or_null("FirstPersonView") as FirstPersonView
	if view == null:
		return
	var middle: Vector2 = Vector2.ZERO
	if GridWorld.layout is RoundMap:
		middle = (GridWorld.layout as RoundMap).crater * GridWorld.CELL_SIZE
	if not _player_placed:
		_player_placed = true
		view.autopilot = _config.first_person == "walk"
		director._retire(director.avatar.unit)
		director.owned["swordsman"] = true
		var grid: GridWorld = get_node("/root/Main/World/GridWorld")
		director.spawn_avatar("swordsman", grid.grid_to_world(grid.nearest_walkable_cell(
			grid.world_to_grid(middle + Vector2(WALK_RADIUS, 0.0)), 6)))
		director.avatar.unit.hp = BATTLE_HP
	if not view.autopilot or not director.avatar.is_alive():
		return
	var me: Vector2 = director.avatar.unit.global_position
	var ahead: Vector2 = middle + Vector2.from_angle((me - middle).angle() + 0.5) * WALK_RADIUS - me
	view._yaw = atan2(-ahead.x, -ahead.y)
	director.avatar.move(ahead.normalized(), true, delta)
	director.avatar.primary()


## Keeps the --battle armies fighting: whoever stands idle is sent back in.
func _drive_battle() -> void:
	for unit in _battle_units:
		if is_instance_valid(unit) and unit._state == Unit.State.IDLE:
			if GameManager.teams.size() > 2:
				unit.attack_move_to((GridWorld.layout as RoundMap).crater * GridWorld.CELL_SIZE)
				continue
			var across: float = GridWorld.layout.gate_direction(unit.team) * BATTLE_DEPTH * GridWorld.CELL_SIZE
			unit.attack_move_to(Vector2(across, unit.global_position.y))


## Spawn cells for one team's stress units: the 20 columns on its side of
## midfield (player -19..0, enemy 1..20), surface rows from the back of the
## band forward, skipping mountain and blocked cells. On the mountain valley
## the back rows are mountains; spawning there buried units in rock and made
## the stress rows incomparable with the open 101x20 board. Up to n cells.
static func stress_cells(grid: GridWorld, team: int, n: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var first_col := -19 if team == GameManager.Team.PLAYER else 1
	for row in range(GridWorld.SURFACE_TOP, GridWorld.Y_MIN + 1):
		for col in range(first_col, first_col + 20):
			var cell := Vector2i(col, row)
			if grid.is_mountain(cell) or not grid.is_walkable(cell):
				continue
			out.append(cell)
			if out.size() >= n:
				return out
	return out


## Spawn cells for the three-way battle: this side's ground nearest to the
## crater, with a gap in the middle.
static func crater_cells(grid: GridWorld, team: GameManager.Team, n: int) -> Array[Vector2i]:
	var middle: Vector2 = (GridWorld.layout as RoundMap).crater
	var out: Array[Vector2i] = []
	for row in range(GridWorld.SURFACE_TOP, GridWorld.Y_MIN + 1):
		for col in range(GridWorld.X_MIN, GridWorld.X_MAX + 1):
			var cell := Vector2i(col, row)
			if GridWorld.layout.ground_owner(cell) == team and middle.distance_to(cell) > 5.0 and grid.is_walkable(cell):
				out.append(cell)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return middle.distance_squared_to(a) < middle.distance_squared_to(b))
	return out.slice(0, n)


func _clear_unit_lineup() -> void:
	for unit in _lineup_units:
		if is_instance_valid(unit):
			unit.free()
	_lineup_units.clear()
	if _lineup_revealed:
		var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
		if grid != null:
			grid.set_reveal_all(GameManager.Team.PLAYER, false)
		_lineup_revealed = false


func _ensure_underground_lantern(cell: Vector2i) -> void:
	var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
	if grid == null:
		return
	var world_pos := grid.grid_to_world(cell)
	for lantern in get_tree().get_nodes_in_group("lanterns"):
		if lantern.team == GameManager.Team.PLAYER and lantern.is_underground_lantern \
				and grid.world_to_grid(lantern.global_position) == cell:
			return
	if not _pc.try_place_lantern("underground_lantern", world_pos):
		return
	for lantern in get_tree().get_nodes_in_group("lanterns"):
		if lantern.team == GameManager.Team.PLAYER and lantern.is_underground_lantern \
				and grid.world_to_grid(lantern.global_position) == cell:
			lantern._build_progress = 999.0
			lantern._process(0.1)
			return


## Wheel-style zoom relative to the resolution-adaptive base zoom the
## PlayerCamera helper would apply (PlayerCamera._base_zoom()).
func _set_zoom(factor: float) -> void:
	var win_size: Vector2i = get_window().size
	if win_size.x <= 0:
		return
	var logical: Vector2 = get_viewport().get_visible_rect().size
	_pc.camera.zoom = Vector2.ONE * (logical.x / win_size.x) * factor


func _begin_forced_weather(pose: String) -> void:
	_weather_active = pose
	_pc.set_view(false)
	if pose == "storm" and WeatherManager.has_method("_start_snowstorm"):
		WeatherManager.call("_start_snowstorm")
	elif pose == "volcano" and WeatherManager.has_method("_start_volcano"):
		WeatherManager.call("_start_volcano")


func _end_forced_weather() -> void:
	if _weather_active == "storm" and WeatherManager.has_method("_end_snowstorm"):
		WeatherManager.call("_end_snowstorm")
	elif _weather_active == "volcano" and WeatherManager.has_method("_end_volcano"):
		WeatherManager.call("_end_volcano")
	_weather_active = ""


func _capture(shot: Dictionary) -> void:
	# Filename before the awaits: _shot_idx advances as soon as this coroutine
	# yields, which would otherwise offset every name by one.
	_pending_captures += 1
	var name: String = "%03d_%s.png" % [_shot_idx + 1, shot.pose]
	if _shell != null and ["underground", "breach", "caves", "storm", "volcano", "units_underground", "unit_actions_underground"].has(shot.pose):
		await get_tree().create_timer(_shell.VIEW_TWEEN_DURATION).timeout
	if ["underground", "breach", "caves", "units_underground", "unit_actions_underground", "dunes", "fortress", "survey", "overview"].has(shot.pose):
		# Real seconds: Fog3D refreshes on real time (any --speed).
		await get_tree().create_timer(Fog3D.REFRESH_INTERVAL, true, false, true).timeout
	if ["units", "unit_actions"].has(shot.pose):
		await get_tree().create_timer(0.3).timeout
	# Two frames: one for the pose/weather to take effect, one to draw.
	await get_tree().process_frame
	await get_tree().process_frame
	# BENCH mode: shots only pose the camera (Tab/view toggles under load);
	# the GPU readback + PNG encode would otherwise show up as a ~0.4s hitch.
	var err := OK
	if float(_config.get("bench", 0.0)) <= 0.0:
		err = get_viewport().get_texture().get_image().save_png(_config.out.path_join(name))
	if err != OK:
		push_error("Capture: save_png failed (%d) for %s" % [err, name])
	else:
		print("Capture: %s at t=%.2fs" % [name, _elapsed])
	if shot.pose == "storm" or shot.pose == "volcano":
		_end_forced_weather()
	elif (shot.pose in ["breach", "caves"] and _breach_revealed) or (shot.pose == "dunes" and _dunes_revealed) or (shot.pose == "fortress" and _fortress_revealed) or (shot.pose in ["survey", "overview"] and _survey_revealed):
		var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
		if grid != null:
			grid.set_reveal_all(GameManager.Team.PLAYER, false)
		_breach_revealed = false
		_dunes_revealed = false
		_fortress_revealed = false
		_survey_revealed = false
	elif shot.pose in ["units", "units_underground", "unit_actions", "unit_actions_underground"]:
		var next_same: bool = _shot_idx < _config.shots.size() and _config.shots[_shot_idx].pose == shot.pose
		if not next_same:
			_clear_unit_lineup()
	_pending_captures -= 1


## BENCH: one whole-frame sample. Skips the first WARMUP_FRAMES (scene load,
## shader compiles, stress spawn) so averages reflect steady-state play.
func _sample_frame() -> void:
	var now := Time.get_ticks_usec()
	var vp_rid := get_viewport().get_viewport_rid()
	if _frame_last_usec == 0:
		RenderingServer.viewport_set_measure_render_time(vp_rid, true)
		get_tree().process_frame.connect(func() -> void: _logic_started = Time.get_ticks_usec())
		RenderingServer.frame_pre_draw.connect(_sample_logic)
	_bench_frames += 1
	# Warm-up skip in FRAMES (--fixed-fps: 300 frames = 5 s at 1x): at high
	# game speed 5 sim-seconds pass in a few frames and would still include
	# the load/spawn burst; wall-clock time is no good either (fast idle runs
	# finish in under 5 real seconds).
	if _frame_last_usec != 0 and _bench_frames > WARMUP_FRAMES:
		var frame_ms := (now - _frame_last_usec) / 1000.0
		_frame_ms.append(frame_ms)
		if frame_ms > 50.0:
			print("BENCH hitch: %.1f ms at sim %.2fs" % [frame_ms, _elapsed])
		_process_ms_total += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		_physics_ms_total += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
		_gpu_ms_total += RenderingServer.viewport_get_measured_render_time_gpu(vp_rid)
		_cpu_render_ms_total += RenderingServer.viewport_get_measured_render_time_cpu(vp_rid)
		_draw_calls_total += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		_primitives_total += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
		_frame_samples += 1
	_frame_last_usec = now


func _sample_logic() -> void:
	if _logic_started > 0 and _frame_samples > 0:
		_logic_ms.append((Time.get_ticks_usec() - _logic_started) / 1000.0)


func _frame_report() -> String:
	if _frame_samples == 0:
		return "BENCH frames: no samples"
	var sorted := _frame_ms.duplicate()
	sorted.sort()
	var n := sorted.size()
	var total := 0.0
	for v in sorted:
		total += v
	var logic := _logic_ms.duplicate()
	logic.sort()
	var logic_total := 0.0
	for v in logic:
		logic_total += v
	var logic_text := "logic avg %.2f slow5 %.2f ms" % [logic_total / logic.size(), logic[int(logic.size() * 0.95)]] \
		if not logic.is_empty() else "logic avg - slow5 - ms"
	var over_33 := 0
	for v in sorted:
		if v > 33.3:
			over_33 += 1
	return ("BENCH frames [%s, %dx%d, 3D scale %.2f]: %d samples | wall avg %.2f ms p50 %.2f p95 %.2f p99 %.2f max %.2f | >33ms %d"
		+ " | " + logic_text + " | process %.2f ms physics %.2f ms | render cpu %.2f gpu %.2f ms | draw calls %.0f | tris %.0fk | nodes %d") % [
		["potato", "standard", "fancy"][ArtStyle3D.quality], get_viewport().size.x, get_viewport().size.y,
		get_viewport().scaling_3d_scale, n, total / n, sorted[n / 2], sorted[int(n * 0.95)], sorted[int(n * 0.99)], sorted[n - 1], over_33,
		_process_ms_total / _frame_samples, _physics_ms_total / _frame_samples,
		_cpu_render_ms_total / _frame_samples, _gpu_ms_total / _frame_samples,
		_draw_calls_total / _frame_samples, _primitives_total / _frame_samples / 1000.0, int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
	]
