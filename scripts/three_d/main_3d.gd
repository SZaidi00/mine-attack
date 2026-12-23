## Phase 1 shell (roadmap/3d-conversion/phase-1-25d-port.md).
##
## Launched as the main scene; hosts the untouched 2D simulation — mounted
## at "/root/Main" so every hard-coded path resolves exactly as shipped — and
## the 3D presentation (World3D: terrain, entity proxies, effects container)
## on top of it. The sim's CanvasItem layers are hidden; the simulation runs
## untouched (presentation reads sim state, never writes it).
##
## The camera rig replaces player_camera.gd's visible role: PlayerController
## stays the single input authority (its Tab handling emits view_mode_changed,
## which this rig follows), while pan/zoom are applied to the 3D camera. The
## 2D Camera2D keeps receiving the same input invisibly — harmless, and it
## keeps player_camera.gd's bookmarks/logic exercised for the GUT suite.
## Because the two cameras diverge (edge pan and zoom-to-cursor exist only on
## this rig), sim-side screen→world mapping routes through this rig's camera
## ray instead (player_commands._screen_to_world via Presentation3D.shell).
extends Node3D

const SIM_SCENE: PackedScene = preload("res://scenes/main.tscn")
const EFFECTS_3D_SCRIPT: GDScript = preload("res://scripts/three_d/effects_3d.gd")

## 3D units per 2D pixel. The map is ~3232x1000 px, i.e. ~32x10 units.
const WORLD_SCALE: float = 0.01
## view_footprint(): how far (3D units) a corner ray may reach before it is
## clamped — well past the board, so only a sky-facing corner is affected.
const FOOTPRINT_MAX_DEPTH: float = 60.0
const SURFACE_PITCH_DEGREES: float = 55.0
## Steep enough to read the mine as a plan, shallow enough to show tunnel walls.
const UNDERGROUND_PITCH_DEGREES: float = 68.0
## 3D rework Phase 2: narrow vertical FOV (Godot's default is 75). The SC2/
## TAB trick — apparent size at the same dolly jumps ~1.6x and the board
## stops reading like a tilted diorama. Same for every quality preset;
## main_3d.gd re-asserts it in _ready so scene edits can't silently revert.
const CAMERA_FOV: float = 45.0
## Dolly retuned for the narrow FOV: DOLLY_START puts a 1.4x-scaled humanoid
## at ~31 px on a 1080p frame, DOLLY_MAX still covers a player's half
## (~16.3 units of ground width need dolly ~6.4; 16 shows a wide overview).
const DOLLY_MIN: float = 3.0
const DOLLY_MAX: float = 16.0
const UNDERGROUND_DOLLY_MAX: float = 10.0
const DOLLY_WHEEL_STEP: float = 1.1
const DOLLY_START: float = 12.0
## Each layer keeps its own zoom; the mine opens closer than the battlefield.
const UNDERGROUND_DOLLY_START: float = 7.0
const VIEW_TWEEN_DURATION: float = 0.25
const PAN_SPEED: float = 10.0
## Edge pan: the hot zone is at least EDGE_PAN_MARGIN px and grows with the
## viewport width (ultrawide), and pan speed ramps from EDGE_PAN_MIN_STRENGTH
## at the zone's inner edge to full speed at the screen border.
const EDGE_PAN_MARGIN: float = 24.0
const EDGE_PAN_MARGIN_FRACTION: float = 0.012
const EDGE_PAN_MIN_STRENGTH: float = 0.35
## Wheel/keyboard zoom eases toward its target at this exponential rate (1/s).
const ZOOM_SMOOTH_RATE: float = 14.0
## Home / End jump glides.
const GLIDE_DURATION: float = 0.35
## Endgame cinematic: on game_over the rig swoops to the collapsing base and
## pushes in while GameManager's win slow-mo owns the time scale. The swoop
## runs on wall-clock time (the slow-mo must not stretch it) and is skipped
## under the reduced-motion accessibility setting.
const ENDGAME_CINE_DURATION: float = 2.4
const ENDGAME_CINE_DOLLY: float = 5.0

var _sim: Node2D
var _pc: Node
var _camera: Camera3D
var _terrain: Node3D
var _proxies: Node3D
var _effects: Node3D
var _lighting: Lighting3D
var _listener: AudioListener3D
var _selection_rings: SelectionRings3D
var _projectile_proxies: ProjectileProxies3D
var _event_proxies: EventProxies3D
var _fog: Fog3D
var _backdrop: Backdrop3D
var _ghost: GhostLayer3D
var _focus: Vector3 = Vector3.ZERO
var _surface_focus: Vector3
var _underground_focus: Vector3
var _dolly: float = DOLLY_START
## Zoom remembered for the layer that is not on screen.
var _other_view_dolly: float = UNDERGROUND_DOLLY_START
var _pitch_degrees: float = SURFACE_PITCH_DEGREES
var _underground_view: bool = false
var _view_tween: Tween
## Smooth-zoom state: target dolly (-1 = idle) and the cursor the zoom anchors on.
var _zoom_target: float = -1.0
var _zoom_screen: Variant = null
var _glide_tween: Tween
var _mine_lights: MineLights3D
var _cave_ambience: CaveAmbience3D
var _depth_ruler: DepthRuler
var _vignette: ZoomVignette
var _storm_overlay: StormOverlay
var _storm_readout: StormReadout
var _shake: float = 0.0
## Stable for the frame so multi-step camera corrections do not chase new jitter.
var _frame_shake_offset := Vector3.ZERO
var _breach_played: bool = false
## FirstPersonView while that mode runs, else null. It drives the camera
## itself whenever drives_camera() says so.
var first_person: Node = null
## Endgame cinematic state: the ground point of the first base collapse
## (captured from the building's destroyed signal, since the building leaves
## its group before game_over fires), then the wall-clock swoop anchors.
var _collapse_point: Variant = null
var _cine_active := false
var _cine_start_msec := 0
var _cine_from_focus := Vector3.ZERO
var _cine_to_focus := Vector3.ZERO
var _cine_from_dolly := 0.0


## Cosmetic map theme: resolved before any World3D child builds meshes.
## "random" follows a pinned map seed (Play Again replays the same look) and
## rolls fresh otherwise.
func _enter_tree() -> void:
	Presentation3D.set_first_person(GameManager.first_person_mode)
	var roll: int = GameManager.map_seed if GameManager.map_seed_locked else randi()
	MapTheme3D.apply(MapTheme3D.resolve(GameManager.map_theme_request, roll))


func _ready() -> void:
	# §2.7: the quality preset gates shadows/post/particles globally. The
	# Settings panel can override the platform auto-detect (persisted as
	# [video] graphics_quality); changes apply live via _on_setting_changed.
	ArtStyle3D.apply_quality(ArtStyle3D.quality_from_string(SettingsManager.get_graphics_quality()))
	_camera = $CameraRig/Camera3D
	_camera.fov = CAMERA_FOV
	# The vignette and the depth ruler frame an overhead view: none in first
	# person (every use is null-guarded).
	if not GameManager.first_person_mode:
		_vignette = ZoomVignette.new()
		_vignette.name = "ZoomVignette"
		add_child(_vignette)
	_storm_overlay = StormOverlay.new()
	_storm_overlay.name = "StormOverlay"
	add_child(_storm_overlay)
	_storm_readout = StormReadout.new()
	_storm_readout.name = "StormReadout"
	add_child(_storm_readout)
	_terrain = $World3D/Terrain3D
	_proxies = $World3D/EntityProxies

	# §2.6: positional audio pans against the live 2D Camera2D, which mirrors
	# this rig (it still receives the same input invisibly), so a 3D listener
	# parented to the rig keeps world-attached sounds positioned correctly.
	_listener = AudioListener3D.new()
	_listener.name = "AudioListener3D"
	$CameraRig.add_child(_listener)
	_listener.make_current()

	# §2.4: weather-reactive mood driver, live next to the light rig it owns.
	_lighting = Lighting3D.new()
	_lighting.name = "Lighting3D"
	$World3D.add_child(_lighting)
	_lighting.setup(_camera)

	# Mount the untouched 2D game at "/root/Main" (deferred so the whole
	# scene enters the tree normally), then hide its CanvasItem layers: the
	# sim keeps running, only its 2D drawing is suppressed. The HUD
	# (CanvasLayer) intentionally stays visible — Controls overlay a 3D
	# viewport unchanged. current_scene stays this shell: Play Again
	# (reload_current_scene) and Quit to Menu reload/free the shell, and
	# _exit_tree takes the root-mounted sim down with it.
	_sim = SIM_SCENE.instantiate()
	get_tree().root.add_child.call_deferred(_sim)
	await _sim.ready
	if not is_inside_tree():
		return
	_sim.get_node("World").visible = false
	_sim.get_node("Units").visible = false
	_sim.get_node("Projectiles").visible = false
	_sim.get_node("Structures").visible = false
	# The HUD stays for controls, but its 2D weather renderer clips snow and
	# eruption effects to a screen band. The 3D weather volume replaces it.
	var weather_overlay := _sim.get_node_or_null("UI/HUD/WeatherOverlay") as Control
	if weather_overlay != null:
		weather_overlay.hide()
		weather_overlay.set_process(false)

	# View bookmarks mirror the 2D camera defaults: surface start position
	# and the own mine entry's underground position.
	var cam2d: Camera2D = _sim.get_node("Camera2D")
	_surface_focus = _to_ground(cam2d.position)
	var entry: Node2D = _sim.get_node("World/PlayerMineEntry")
	_underground_focus = _to_ground(entry.call("get_underground_position"))
	_focus = _surface_focus

	var grid: GridWorld = _sim.get_node("World/GridWorld") as GridWorld
	_backdrop = $World3D/Backdrop3D
	var load_t := Time.get_ticks_usec()
	_backdrop.setup(grid)
	load_t = Probe3D.lap("load_backdrop", load_t)
	_terrain.setup(grid, _sim.get("map_definition") as MapDefinition)
	load_t = Probe3D.lap("load_terrain_setup", load_t)
	# Structure proxies arriving/leaving re-stamp the dune clearances.
	_proxies.structure_set_changed.connect(_terrain.notify_structures_changed)
	# §2.5: art-directed effects attach the stub script onto the existing
	# Effects3D container (node paths stay stable for tests/proxies); wire it
	# after terrain, before the proxies reconcile.
	_effects = $World3D/Effects3D
	_effects.set_script(EFFECTS_3D_SCRIPT)
	(_effects as Effects3D).setup(grid, _camera)
	_proxies.setup($World3D/Units3D, $World3D/Structures3D, grid, $World3D/Effects3D, _camera)
	# 3D rework Phase 1: selection rings and projectile tracers (read-only
	# mirrors of sim state, like the entity proxies).
	_selection_rings = $World3D/SelectionRings3D
	_projectile_proxies = $World3D/ProjectileProxies3D
	_projectile_proxies.setup(grid)
	# Dragon breath sets the board's trees alight (presentation only).
	var detail: TerrainDetail3D = _terrain.get("detail")
	if detail != null and detail.fire != null:
		_projectile_proxies.flame_landed.connect(detail.fire.ignite_at)
	# 3D rework Phase 5: meteors/burning-ground decals/event-zone warnings.
	_event_proxies = $World3D/EventProxies3D
	_event_proxies.setup(grid)
	# Fog-of-war mist overlay (scene-stubbed like the other subsystems).
	_fog = $World3D/Fog3D
	load_t = Time.get_ticks_usec()
	_fog.setup(grid)
	Probe3D.lap("load_fog_setup", load_t)
	# Ghost-surface x-ray: the frozen "world above" hologram for the
	# underground view (snapshots on the Tab switch, hidden on the surface).
	_ghost = $World3D/GhostLayer3D
	_ghost.setup(grid)
	_mine_lights = MineLights3D.new()
	_mine_lights.name = "MineLights3D"
	$World3D.add_child(_mine_lights)
	_mine_lights.setup(entry)
	_cave_ambience = CaveAmbience3D.new()
	_cave_ambience.name = "CaveAmbience3D"
	$World3D.add_child(_cave_ambience)
	_cave_ambience.setup(grid, _camera)
	if not GameManager.first_person_mode:
		_depth_ruler = DepthRuler.new()
		_depth_ruler.name = "DepthRuler"
		add_child(_depth_ruler)
		_depth_ruler.setup(_camera)

	# Endgame cinematic wiring: the losing building leaves the "buildings"
	# group before GameManager.game_over fires, so the collapse site comes
	# from its own destroyed signal; the swoop itself starts on game_over.
	# (GameManager is an autoload that outlives the shell — see _exit_tree.)
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.has_signal("destroyed") and not b.is_connected("destroyed", _on_building_destroyed):
			b.connect("destroyed", _on_building_destroyed.bind(b))
	GameManager.game_over.connect(_on_game_over)

	# §2.5 juice: world events shake the rig (max-wins, reduced-motion aware).
	grid.cave_in_occurred.connect(_on_cave_in_occurred)
	grid.cave_in_tremor.connect(_on_cave_in_tremor)
	grid.lava_risen.connect(_on_lava_risen)
	grid.cell_destroyed.connect(_on_cell_destroyed)
	# Phase 5 volcano presence: a low rumble on the eruption warning, a hard
	# jolt when the meteors start falling (the same signals the HUD banners
	# use; add_shake honors the reduced-motion setting). WeatherManager
	# outlives the shell — disconnected in _exit_tree.
	WeatherManager.volcano_warning_started.connect(_on_volcano_warning_started)
	WeatherManager.volcano_started.connect(_on_volcano_started)

	# PlayerController is the single input authority for view switching.
	_pc = _sim.get_node("PlayerController")
	_pc.view_mode_changed.connect(_on_view_mode_changed)
	_selection_rings.setup(_pc)
	_apply_view(_pc.get_current_view_mode() == PlayerController.ViewMode.UNDERGROUND, true)
	if GameManager.first_person_mode:
		_strip_overview_layers()

	# 3D rework phase 4: colorblind toggle re-skins the board live — team
	# colors are baked into proxy materials at build time, so rebuild them.
	SettingsManager.setting_changed.connect(_on_setting_changed)


## First person: the flat fog sheet, the hologram of the other layer and the
## order rings are all made for a camera high above the board.
func _strip_overview_layers() -> void:
	for layer: Node3D in [_fog, _ghost, _selection_rings]:
		layer.process_mode = Node.PROCESS_MODE_DISABLED
		layer.hide()
		layer.visibility_changed.connect(_keep_hidden.bind(layer))


func _keep_hidden(layer: Node3D) -> void:
	if layer.visible:
		layer.hide.call_deferred()


## Live settings reactions (phase 4 + perf pass): colorblind re-skins the
## board, graphics_quality re-lands the whole preset.
func _on_setting_changed(what: StringName) -> void:
	if what == &"colorblind" and _proxies != null:
		_proxies.rebuild_all()
	elif what == &"graphics_quality":
		_apply_quality_live(ArtStyle3D.quality_from_string(SettingsManager.get_graphics_quality()))


## Live quality switch (Settings panel): re-land shadows/post/render-scale,
## drop every entity proxy so model fidelity and lantern light tiers rebuild
## against the new preset (the proven colorblind-swap path), and force the
## terrain/fog to repaint (snow cover, detail density, drift shader).
func _apply_quality_live(q: ArtStyle3D.Quality) -> void:
	if q == ArtStyle3D.quality:
		return
	ArtStyle3D.apply_quality(q)
	_lighting.apply_quality_settings()
	if _proxies != null:
		_proxies.rebuild_all()
	if _terrain != null:
		_terrain.apply_quality()
		_terrain.force_full_rebuild()
	if _fog != null:
		_fog.apply_quality()
	if _backdrop != null:
		_backdrop.apply_quality()


func _to_ground(pos2d: Vector2) -> Vector3:
	return Vector3(pos2d.x * WORLD_SCALE, 0.0, pos2d.y * WORLD_SCALE)


func _process(delta: float) -> void:
	if first_person != null and is_instance_valid(first_person) and first_person.call("drives_camera"):
		_shake = maxf(0.0, _shake - 4.0 * delta)
		_frame_shake_offset = _shake_offset()
		return
	if _cine_active:
		_zoom_target = -1.0
		_step_cinematic()
	else:
		var possessed: Unit = _pc.get_possessed_unit() if _pc != null and is_instance_valid(_pc) else null
		if possessed != null:
			_follow_unit(possessed, delta)
		else:
			_pan(delta)
		_step_zoom(delta)
	if _shake > 0.0:
		_shake = maxf(0.0, _shake - 4.0 * delta)
	_frame_shake_offset = _shake_offset()
	_sync_camera()


func _sync_camera() -> void:
	# Dolly is the horizontal distance at the surface pitch. The slant distance
	# it implies is kept at every pitch, so a steeper view looks down more
	# without also backing away from the board.
	var distance: float = _dolly / cos(deg_to_rad(SURFACE_PITCH_DEGREES))
	var pitch: float = deg_to_rad(_pitch_degrees)
	$CameraRig.position = _focus + _frame_shake_offset
	_camera.position = Vector3(0.0, sin(pitch), cos(pitch)) * distance
	_camera.rotation_degrees = Vector3(-_pitch_degrees, 0.0, 0.0)
	if _vignette != null:
		_vignette.set_dolly(_dolly)


## §2.5 juice: register a world-event rumble. Max-wins like the 2D
## PlayerController shake; a no-op under the reduced-motion accessibility
## setting (which also silences the invisible 2D shake). R5 halves ordinary
## event shake; cave-ins pass 1.0 to retain their original 0.5 impulse.
func add_shake(strength: float) -> void:
	if SettingsManager.get_reduced_motion():
		return
	_shake = maxf(_shake, strength * 0.5)


func _shake_offset() -> Vector3:
	if _shake <= 0.0:
		return Vector3.ZERO
	var amplitude: float = _shake * 0.05
	return Vector3(randf() - 0.5, (randf() - 0.5) * 0.5, randf() - 0.5) * amplitude * 2.0


func _on_cave_in_occurred(_center: Vector2i) -> void:
	add_shake(1.0)


## The short settling tremor before every cave-in: a shiver, no location.
func _on_cave_in_tremor(_seconds: float) -> void:
	add_shake(0.3)


func _on_cell_destroyed(center: Vector2i) -> void:
	if _breach_played:
		return
	var grid := _sim.get_node("World/GridWorld") as GridWorld
	if grid.get_wall_hp() > 0:
		return
	_breach_played = true
	(_effects as Effects3D).play_wall_breach(center)
	add_shake(0.45)


func _on_lava_risen(_layers: int) -> void:
	add_shake(0.3)


func _on_volcano_warning_started(_seconds: float) -> void:
	add_shake(0.35)


func _on_volcano_started() -> void:
	add_shake(1.0)


## Base collapse hook (fires before game_over, while the building node is
## still positionable): remembers the collapse site for the endgame swoop.
func _on_building_destroyed(_team: int, building: Node2D) -> void:
	if _collapse_point == null:
		_collapse_point = _to_ground(building.global_position)


## Game over: swoop to the collapsing base and push in while the sim's win
## slow-mo plays. Reduced-motion players keep the slow-mo but not the yank.
func _on_game_over(_winner: GameManager.Team) -> void:
	if SettingsManager.get_reduced_motion():
		return
	add_shake(1.0)
	if _collapse_point == null:
		return
	# The collapse reads on the surface; if the player is underground, bring
	# the whole presentation up through the same path a Tab switch takes.
	if _underground_view:
		_apply_view(false, false)
	if is_instance_valid(_view_tween):
		_view_tween.kill()
	_cine_active = true
	_cine_start_msec = Time.get_ticks_msec()
	_cine_from_focus = _focus
	_cine_to_focus = _collapse_point
	_cine_from_dolly = _dolly


## Wall-clock ease-out swoop (see ENDGAME_CINE_DURATION); while it runs, pan
## input is suspended so the shot can't be fought. Focus/dolly clamping stays
## off — the collapse point is in-bounds by construction.
func _step_cinematic() -> void:
	var t := clampf(float(Time.get_ticks_msec() - _cine_start_msec) / (ENDGAME_CINE_DURATION * 1000.0), 0.0, 1.0)
	var e := 1.0 - pow(1.0 - t, 3.0)
	_focus = _cine_from_focus.lerp(_cine_to_focus, e)
	_dolly = lerpf(_cine_from_dolly, ENDGAME_CINE_DOLLY, e)
	if t >= 1.0:
		_cine_active = false


func _pan(delta: float) -> void:
	var dir := Vector2.ZERO
	if Input.is_action_pressed(Constants.INPUT_CAMERA_RIGHT):
		dir.x += 1.0
	if Input.is_action_pressed(Constants.INPUT_CAMERA_LEFT):
		dir.x -= 1.0
	if Input.is_action_pressed(Constants.INPUT_CAMERA_DOWN):
		dir.y += 1.0
	if Input.is_action_pressed(Constants.INPUT_CAMERA_UP):
		dir.y -= 1.0
	if dir == Vector2.ZERO:
		dir = _edge_pan_dir()
	if dir == Vector2.ZERO:
		return
	# Manual panning takes over from any Home/End glide in flight.
	if is_instance_valid(_glide_tween):
		_glide_tween.kill()
	# Pan speed scales with dolly so zoomed-out traversal isn't tedious.
	var speed: float = PAN_SPEED * (_dolly / DOLLY_START)
	_focus.x += dir.x * speed * delta
	_focus.z += dir.y * speed * delta
	_clamp_focus()


## Direct control: the rig glides after the possessed unit.
func _follow_unit(unit: Unit, delta: float) -> void:
	if is_instance_valid(_glide_tween):
		_glide_tween.kill()
	var target := Vector3(unit.global_position.x * WORLD_SCALE, _focus.y, unit.global_position.y * WORLD_SCALE)
	_focus = _focus.lerp(target, minf(1.0, delta * 5.0))
	_clamp_focus()


## Same clamp rect player_camera.gd uses for the 2D camera, in 3D units —
## shared by edge/arrow panning and zoom-to-cursor.
func _clamp_focus() -> void:
	var x_range := Vector2(
		(GridWorld.X_MIN - 2) * GridWorld.CELL_SIZE,
		(GridWorld.X_MAX + 3) * GridWorld.CELL_SIZE) * WORLD_SCALE
	var z_range := Vector2(
		(GridWorld.SURFACE_TOP - 4) * GridWorld.CELL_SIZE,
		(GridWorld.Y_MAX + 4) * GridWorld.CELL_SIZE) * WORLD_SCALE
	_focus.x = clampf(_focus.x, x_range.x, x_range.y)
	_focus.z = clampf(_focus.z, z_range.x, z_range.y)


func _edge_pan_dir() -> Vector2:
	# Touch: the emulated mouse rests wherever the last finger lifted, so a tap
	# near the edge would otherwise pan forever. Fingers pan via touch_pan.
	if PlatformInfo.touch_controls_enabled():
		return Vector2.ZERO
	# Hovering an interactive HUD control (buttons, menus) must not pan.
	if get_viewport().gui_get_hovered_control() != null:
		return Vector2.ZERO
	# Viewport coordinates (mouse and visible rect share a space, unlike the
	# physical window size under canvas_items stretch).
	var view: Vector2 = get_viewport().get_visible_rect().size
	if view.x <= 0.0:
		return Vector2.ZERO
	var mouse: Vector2 = get_viewport().get_mouse_position()
	return edge_pan_vector(mouse, view)


## Pure edge-pan math (testable): per-axis ramped pan input in [-1, 1] for a
## mouse position inside a viewport, or zero outside it / in the interior.
static func edge_pan_vector(mouse: Vector2, view: Vector2) -> Vector2:
	if mouse.x < 0.0 or mouse.y < 0.0 or mouse.x > view.x or mouse.y > view.y:
		return Vector2.ZERO
	var margin: float = maxf(EDGE_PAN_MARGIN, view.x * EDGE_PAN_MARGIN_FRACTION)
	return Vector2(
		_edge_axis(mouse.x, view.x, margin),
		_edge_axis(mouse.y, view.y, margin))


static func _edge_axis(pos: float, size: float, margin: float) -> float:
	var depth: float
	var sign_: float
	if pos < margin:
		depth = (margin - pos) / margin
		sign_ = -1.0
	elif pos > size - margin:
		depth = (pos - (size - margin)) / margin
		sign_ = 1.0
	else:
		return 0.0
	return sign_ * lerpf(EDGE_PAN_MIN_STRENGTH, 1.0, clampf(depth, 0.0, 1.0))


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		# Wheel events double as the camera_zoom_in/out actions in the input
		# map; handling the raw button covers both bindings in one branch and
		# hands us the cursor position for zoom-to-cursor.
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_request_zoom(event.position, 1.0 / DOLLY_WHEEL_STEP)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_request_zoom(event.position, DOLLY_WHEEL_STEP)
	elif event.is_action_pressed(Constants.INPUT_CAMERA_ZOOM_IN):
		_request_zoom(null, 1.0 / DOLLY_WHEEL_STEP)
	elif event.is_action_pressed(Constants.INPUT_CAMERA_ZOOM_OUT):
		_request_zoom(null, DOLLY_WHEEL_STEP)
	elif event is InputEventKey and event.pressed and not event.echo and not _cine_active:
		# Fixed camera keys (not remappable): Home = back to base, End = last alert.
		if event.keycode == KEY_HOME:
			jump_to_base()
		elif event.keycode == KEY_END:
			jump_to_last_alert()


## Queue a smooth zoom: the target dolly accumulates across wheel ticks and
## _step_zoom eases toward it, anchored on the cursor. Reduced motion applies
## the step instantly (the old behavior).
func _request_zoom(screen_pos: Variant, factor: float) -> void:
	if SettingsManager.get_reduced_motion():
		_zoom_toward(screen_pos, factor)
		return
	var base: float = _zoom_target if _zoom_target > 0.0 else _dolly
	_zoom_target = clampf(base * factor, DOLLY_MIN, _dolly_max_for_view())
	_zoom_screen = screen_pos


func _step_zoom(delta: float) -> void:
	if _zoom_target < 0.0:
		return
	_zoom_target = clampf(_zoom_target, DOLLY_MIN, _dolly_max_for_view())
	var next: float = lerpf(_dolly, _zoom_target, 1.0 - exp(-ZOOM_SMOOTH_RATE * delta))
	if absf(next - _zoom_target) < 0.01:
		next = _zoom_target
	if next > 0.0 and not is_equal_approx(next, _dolly):
		_zoom_toward(_zoom_screen, next / _dolly)
	if absf(_dolly - _zoom_target) < 0.005:
		_zoom_target = -1.0


## Glide the focus to a ground point (a Vector2 in sim/world pixels).
func _glide_to(world_pos: Vector2) -> void:
	_zoom_target = -1.0
	var target := _to_ground(world_pos)
	target.y = 0.0
	if is_instance_valid(_glide_tween):
		_glide_tween.kill()
	if SettingsManager.get_reduced_motion():
		_focus = target
		_clamp_focus()
		return
	_glide_tween = create_tween()
	_glide_tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_glide_tween.tween_property(self, "_focus", target, GLIDE_DURATION)


## Minimap click/drag: centre the view on a sim/world point. A click glides
## like the other jumps; a drag moves the focus directly so the view tracks
## the pointer without a tween lag.
func focus_on_world(world_pos: Vector2, immediate: bool = false) -> void:
	if not immediate:
		_glide_to(world_pos)
		return
	_zoom_target = -1.0
	if is_instance_valid(_glide_tween):
		_glide_tween.kill()
	_focus = _to_ground(world_pos)
	_clamp_focus()


## The ground area the camera sees, for the minimap: the four viewport
## corners cast onto the y = 0 plane (surface ground / tunnel floor) and
## returned in sim/world pixels, clockwise from the top-left. A perspective
## view sees a trapezoid, wider at the top. A corner ray that would not meet
## the ground within FOOTPRINT_MAX_DEPTH is clamped there. Empty until the
## rig is up.
func view_footprint() -> PackedVector2Array:
	var out := PackedVector2Array()
	if _camera == null or not _camera.is_inside_tree():
		return out
	var vp: Viewport = get_viewport()
	if vp == null:
		return out
	var s: Vector2 = vp.get_visible_rect().size
	for corner in [Vector2.ZERO, Vector2(s.x, 0.0), s, Vector2(0.0, s.y)]:
		var origin := _camera.project_ray_origin(corner)
		var dir := _camera.project_ray_normal(corner)
		var t := FOOTPRINT_MAX_DEPTH
		if dir.y < -0.001:
			t = minf(-origin.y / dir.y, FOOTPRINT_MAX_DEPTH)
		var hit := origin + dir * t
		out.append(Vector2(hit.x, hit.z) / WORLD_SCALE)
	return out


## Home: glide back to the player's base (surface) or mine entry (underground).
func jump_to_base() -> void:
	if _sim == null:
		return
	if _underground_view:
		_glide_to(_sim.get_node("World/PlayerMineEntry").call("get_underground_position"))
		return
	var base: Node2D = _sim.get_node_or_null("World/PlayerBuilding") as Node2D
	if base != null:
		_glide_to(base.global_position)


## End: glide to where the player was last hit (miners or base), if anywhere.
func jump_to_last_alert() -> void:
	var hud: Node = _sim.get_node_or_null("UI/HUD") if _sim != null else null
	if hud == null:
		return
	var pos: Variant = hud.get("last_threat_pos")
	if pos is Vector2:
		_glide_to(pos)


func _dolly_max_for_view() -> float:
	return UNDERGROUND_DOLLY_MAX if _underground_view else DOLLY_MAX


## Wheel zoom dolls toward the cursor's terrain point (the SC2/TAB
## convention) instead of the screen center: the focus glides along the line
## to the anchor in proportion to the dolly change, so the ground point under
## the cursor keeps its screen position across the zoom. Keyboard zoom (the
## camera_zoom actions) passes a null screen pos and anchors on the viewport
## center instead.
func _zoom_toward(screen_pos: Variant, factor: float) -> void:
	var new_dolly := clampf(_dolly * factor, DOLLY_MIN, _dolly_max_for_view())
	if is_equal_approx(new_dolly, _dolly):
		return
	_sync_camera()
	var anchor_before: Variant = _terrain_point_at(screen_pos)
	_dolly = new_dolly
	_sync_camera()
	if anchor_before != null:
		for i in range(8):
			var anchor_after: Variant = _terrain_point_at(screen_pos)
			if anchor_after == null:
				break
			var correction := Vector2(anchor_before.x - anchor_after.x, anchor_before.z - anchor_after.z)
			if correction.length_squared() < 0.000001:
				break
			_focus.x += correction.x
			_focus.z += correction.y
			_clamp_focus()
			_sync_camera()


## Touch drag (PlayerTouch via PlayerController.touch_pan): the ground point
## under `from_screen` follows the finger to `to_screen`.
func touch_pan(from_screen: Vector2, to_screen: Vector2) -> void:
	if _cine_active:
		return
	var a: Variant = _terrain_point_at(from_screen)
	var b: Variant = _terrain_point_at(to_screen)
	if a == null or b == null:
		return
	if is_instance_valid(_glide_tween):
		_glide_tween.kill()
	_focus.x += a.x - b.x
	_focus.z += a.z - b.z
	_clamp_focus()


## Pinch zoom anchored between the fingers; factor > 1 = spreading = zoom in.
func touch_zoom(screen_pos: Vector2, factor: float) -> void:
	if _cine_active or factor <= 0.0:
		return
	_zoom_target = -1.0
	_zoom_toward(screen_pos, 1.0 / factor)


## World-space ground point under a screen position (null = viewport
## center): the camera ray is iterated a few times against the dune-field
## heights, which vary gently (dunes to ~0.13, wall ridges to 0.2) so the
## fixed-point loop converges almost immediately. Null when the
## ray never meets the ground (looking at the sky) or the rig isn't up yet.
func _terrain_point_at(screen_pos: Variant) -> Variant:
	if _camera == null or _terrain == null:
		return null
	var vp: Viewport = get_viewport()
	if vp == null:
		return null
	var pos: Vector2 = vp.get_visible_rect().size * 0.5 if screen_pos == null else screen_pos
	var origin := _camera.project_ray_origin(pos)
	var dir := _camera.project_ray_normal(pos)
	if dir.y > -0.001:
		return null
	if _underground_view:
		# Two-level ground: the rock top if the ray lands on undug rock there,
		# else the tunnel floor behind it.
		var top := origin + dir * ((Presentation3D.rock_height - origin.y) / dir.y)
		if float(_terrain.call("world_height_at", top.x, top.z)) > 0.0:
			return top
		return origin + dir * (-origin.y / dir.y)
	var ground_y := 0.0
	var hit := Vector3.ZERO
	for i in range(3):
		var t := (ground_y - origin.y) / dir.y
		if t <= 0.0:
			return null
		hit = origin + dir * t
		ground_y = float(_terrain.call("world_height_at", hit.x, hit.z))
	return hit


## PlayerController (input authority) says the Tab view changed; the rig
## glides to the bookmark of the requested layer, remembering where the view
## being left was parked (mirrors player_camera.set_view).
func _on_view_mode_changed(mode: PlayerController.ViewMode) -> void:
	_apply_view(mode == PlayerController.ViewMode.UNDERGROUND, false)


## Immediate deterministic posing for the capture harness. An active view
## tween must not overwrite the requested shot on its next process frame.
func pose_camera(focus: Vector3, dolly: float, pitch: float = SURFACE_PITCH_DEGREES) -> void:
	if is_instance_valid(_view_tween):
		_view_tween.kill()
	_cine_active = false
	_zoom_target = -1.0
	if is_instance_valid(_glide_tween):
		_glide_tween.kill()
	_focus = focus
	_dolly = clampf(dolly, DOLLY_MIN, _dolly_max_for_view())
	_pitch_degrees = pitch
	_clamp_focus()
	_sync_camera()


func _apply_view(underground: bool, initial: bool) -> void:
	_underground_view = underground
	var target_focus := _underground_focus if underground else _surface_focus
	var target_dolly := _dolly
	if not initial:
		if underground:
			_surface_focus = _focus
		else:
			_underground_focus = _focus
		target_dolly = _other_view_dolly
		_other_view_dolly = _dolly
	var target_pitch := UNDERGROUND_PITCH_DEGREES if underground else SURFACE_PITCH_DEGREES
	target_dolly = clampf(target_dolly, DOLLY_MIN, _dolly_max_for_view())
	if is_instance_valid(_view_tween):
		_view_tween.kill()
	if is_instance_valid(_glide_tween):
		_glide_tween.kill()
	_zoom_target = -1.0
	if initial:
		_focus = target_focus
		_dolly = target_dolly
		_pitch_degrees = target_pitch
	else:
		_view_tween = create_tween().set_parallel(true)
		_view_tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_view_tween.tween_property(self, "_focus", target_focus, VIEW_TWEEN_DURATION)
		_view_tween.tween_property(self, "_dolly", target_dolly, VIEW_TWEEN_DURATION)
		_view_tween.tween_property(self, "_pitch_degrees", target_pitch, VIEW_TWEEN_DURATION)
	_terrain.set_underground_view(underground)
	if _storm_overlay != null:
		_storm_overlay.set_underground_view(underground)
	if _storm_readout != null:
		_storm_readout.set_underground_view(underground)
	if _backdrop != null:
		_backdrop.set_underground_view(underground)
	_proxies.set_underground_view(underground)
	_selection_rings.set_underground_view(underground)
	_projectile_proxies.set_underground_view(underground)
	_event_proxies.set_underground_view(underground)
	if _fog != null:
		_fog.set_underground_view(underground)
	if _mine_lights != null:
		_mine_lights.set_underground_view(underground)
	if _cave_ambience != null:
		_cave_ambience.set_underground_view(underground)
	if _depth_ruler != null:
		_depth_ruler.set_underground_view(underground)
	if _ghost != null:
		_ghost.set_underground_view(underground)
	if _lighting != null:
		_lighting.set_underground_view(underground)


func _exit_tree() -> void:
	Presentation3D.set_first_person(false)
	# WeatherManager is an autoload and outlives the shell; drop the volcano
	# shake hooks or the next match's signals would call into a freed shell.
	if WeatherManager.volcano_warning_started.is_connected(_on_volcano_warning_started):
		WeatherManager.volcano_warning_started.disconnect(_on_volcano_warning_started)
	if WeatherManager.volcano_started.is_connected(_on_volcano_started):
		WeatherManager.volcano_started.disconnect(_on_volcano_started)
	# Same for GameManager (autoload): the endgame-cinematic hook must not
	# outlive the shell either.
	if GameManager.game_over.is_connected(_on_game_over):
		GameManager.game_over.disconnect(_on_game_over)
	# Same for the settings listener (SettingsManager outlives the shell).
	if SettingsManager.setting_changed.is_connected(_on_setting_changed):
		SettingsManager.setting_changed.disconnect(_on_setting_changed)
	# The sim is a child of the window root (so /root/Main resolves), not of
	# this shell — free it or scene switches would leak it and leave a stale
	# sim running under the next scene. Deferred: the root is busy propagating
	# the tree exit right now, and the weakref makes a double-free (tests
	# freeing Main themselves) a no-op. Runs before the next shell's deferred
	# sim mount, so /root/Main is free by then.
	if _sim == null or not is_instance_valid(_sim):
		return
	var sim_ref: WeakRef = weakref(_sim)
	(func() -> void:
		var s: Node = sim_ref.get_ref()
		if s != null:
			s.free()).call_deferred()
