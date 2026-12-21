## Sim-driven 3D atmosphere and event particles. Overlapping camera-local
## volumes begin behind the camera and carry snow, meteors, cinders, and ash
## continuously into the distance without a clipped screen-space weather band.
## Underground motes and cave-in bursts remain world-space effects. All counts
## scale with ArtStyle3D.particle_mult(); weather never writes sim state.
extends Node3D
class_name Effects3D

const WORLD_SCALE: float = 0.01

const STORM_SNOW_BASE_AMOUNT: int = 960
const STORM_NEAR_BASE_AMOUNT: int = 700
## Soft wind-blown snow sheets that sweep across the view in a blizzard.
const STORM_GUST_BASE_AMOUNT: int = 40
const EMBERS_BASE_AMOUNT: int = 500
const ASH_BASE_AMOUNT: int = 600
const ASH_NEAR_BASE_AMOUNT: int = 900
const METEOR_SHOWER_BASE_AMOUNT: int = 400
const MOTES_BASE_AMOUNT: int = 130
const BURST_POOL_SIZE: int = 4
const BURST_BASE_AMOUNT: int = 26
const BREACH_CRACK_LIFETIME: float = 1.8
## Plan 13: minimum seconds between ordinary-mining dust bursts — several
## miners finishing cells in one frame must not exhaust the shared pool.
const MINE_BURST_THROTTLE_SEC: float = 0.12

const MOTES_NAME: StringName = &"DustMotes"
const STORM_NAME: StringName = &"StormSnow"
const STORM_NEAR_NAME: StringName = &"StormSnowNear"
const STORM_GUST_NAME: StringName = &"StormGusts"
const EMBERS_NAME: StringName = &"VolcanoEmbers"
const ASH_NAME: StringName = &"VolcanoAsh"
const ASH_NEAR_NAME: StringName = &"VolcanoAshNear"
const METEOR_SHOWER_NAME: StringName = &"VolcanoMeteorShower"

const STORM_VOLUME_CENTER := Vector3(0.0, 0.0, -14.0)
const STORM_VOLUME_EXTENTS := Vector3(20.0, 12.0, 20.0)
const ERUPTION_VOLUME_CENTER := Vector3(0.0, 0.0, -14.0)
const ERUPTION_VOLUME_EXTENTS := Vector3(20.0, 12.0, 20.0)
const NEAR_VOLUME_CENTER := Vector3(0.0, 0.0, -3.0)
const NEAR_VOLUME_EXTENTS := Vector3(4.5, 3.5, 4.5)

var _grid: GridWorld
var _camera: Camera3D
var _built := false
var _pc_connected := false
## Cached once-per-frame WeatherManager polls (see _process); both the
## emission-state refresh and the ember ramp read these instead of re-calling
## the autoload.
var _storm_active := false
var _volcano_active := false
var _volcano_warning := false
var _underground_view := false

var _motes: GPUParticles3D
var _storm: GPUParticles3D
var _storm_near: GPUParticles3D
var _storm_gusts: GPUParticles3D
var _embers: GPUParticles3D
var _ash: GPUParticles3D
var _ash_near: GPUParticles3D
var _meteor_shower: GPUParticles3D
var _ambience: GPUParticles3D
var _bursts: Array[GPUParticles3D] = []
var _burst_index := 0
var _mine_burst_cooldown := 0.0
var _breach_crack: MeshInstance3D
var _breach_crack_material: StandardMaterial3D
var _breach_crack_left := 0.0

var _dot: Texture2D
var _particle_materials: Dictionary = {}


func setup(grid: GridWorld, camera: Camera3D) -> void:
	# The shell attaches this script at runtime (set_script on the in-tree
	# Effects3D container); a runtime-attached script's _process callback is
	# not wired automatically, so re-register it explicitly.
	set_process(true)
	_grid = grid
	_camera = camera
	if not _built:
		_build_emitters()
	if not _grid.cave_in_occurred.is_connected(_on_cave_in):
		_grid.cave_in_occurred.connect(_on_cave_in)
	if not _grid.cell_mined.is_connected(_on_cell_mined):
		_grid.cell_mined.connect(_on_cell_mined)
	_refresh_emitters()


## Layer (Tab) view switch. Called by the shell/tests directly, or via the
## PlayerController signal once the lazy connect lands.
func set_underground_view(underground: bool) -> void:
	_underground_view = underground
	_refresh_emitters()


func _process(delta: float) -> void:
	_update_breach_crack(delta)
	_mine_burst_cooldown = maxf(0.0, _mine_burst_cooldown - delta)
	if _grid == null or _camera == null or not is_instance_valid(_camera):
		_try_lazy_setup()
		return
	_ensure_pc_connected()
	# One WeatherManager poll per frame, shared by the emission state and the
	# ember ramp (they used to re-query the autoload independently).
	_storm_active = WeatherManager.is_snowstorm_active()
	_volcano_active = WeatherManager.is_volcano_active()
	_volcano_warning = WeatherManager.is_volcano_warning()
	_apply_quality_amounts()
	_refresh_emitters()
	var focus: Vector3 = _camera.global_position
	_motes.position = Vector3(focus.x, 0.15, focus.z)
	_track_camera_volume(_storm, STORM_VOLUME_CENTER)
	_track_camera_volume(_storm_near, NEAR_VOLUME_CENTER)
	_track_camera_volume(_storm_gusts, STORM_VOLUME_CENTER)
	_track_camera_volume(_embers, ERUPTION_VOLUME_CENTER)
	_track_camera_volume(_ash, ERUPTION_VOLUME_CENTER)
	_track_camera_volume(_ash_near, NEAR_VOLUME_CENTER)
	_track_camera_volume(_meteor_shower, ERUPTION_VOLUME_CENTER)
	_track_camera_volume(_ambience, ThemeAmbience3D.VOLUME_CENTER)


func _track_camera_volume(p: GPUParticles3D, center: Vector3) -> void:
	p.global_transform = _camera.global_transform * Transform3D(Basis.IDENTITY, center)


## The shell mounts the sim deferred; until /root/Main exists we retry the
## hookup every frame instead of requiring main_3d.gd ordering guarantees.
func _try_lazy_setup() -> void:
	var grid: GridWorld = get_node_or_null("/root/Main/World/GridWorld") as GridWorld
	var cam: Camera3D = get_viewport().get_camera_3d()
	if grid != null and cam != null:
		setup(grid, cam)


func _ensure_pc_connected() -> void:
	if _pc_connected:
		return
	var pc: Node = get_node_or_null("/root/Main/PlayerController")
	if pc == null:
		return
	if not pc.view_mode_changed.is_connected(_on_view_mode_changed):
		pc.view_mode_changed.connect(_on_view_mode_changed)
	_pc_connected = true
	set_underground_view(pc.get_current_view_mode() == PlayerController.ViewMode.UNDERGROUND)


func _on_view_mode_changed(mode: PlayerController.ViewMode) -> void:
	set_underground_view(mode == PlayerController.ViewMode.UNDERGROUND)


func _on_cave_in(center: Vector2i) -> void:
	_spawn_dust_burst(center)


## Plan 13: ordinary mining destruction. Restrained dust only while the
## underground view is up, the mined cell is a real underground position the
## player currently sees, and the quality preset runs details; a short global
## throttle keeps several miners finishing cells in one frame from spamming
## the shared pool. Cave-ins and the emphasized first breach stay distinct —
## they bypass this handler entirely.
func _on_cell_mined(grid_pos: Vector2i) -> void:
	if not _underground_view or not ArtStyle3D.detail_enabled():
		return
	if _grid == null or grid_pos.y <= GridWorld.Y_MIN:
		return
	if _grid.fog_state_at(GameManager.Team.PLAYER, grid_pos) != 2:
		return
	if _mine_burst_cooldown > 0.0:
		return
	_mine_burst_cooldown = MINE_BURST_THROTTLE_SEC
	_spawn_dust_burst(grid_pos)


func _spawn_dust_burst(center: Vector2i, emphasis: bool = false) -> void:
	if _bursts.is_empty() or _grid == null:
		return
	var burst: GPUParticles3D = _bursts[_burst_index]
	_burst_index = (_burst_index + 1) % _bursts.size()
	var ground: Vector2 = _grid.grid_to_world(center) * WORLD_SCALE
	burst.position = Vector3(ground.x, 0.05, ground.y)
	burst.scale = Vector3.ONE * (1.35 if emphasis else 1.0)
	burst.restart()


func play_wall_breach(center: Vector2i) -> void:
	if _grid == null:
		return
	_spawn_dust_burst(center, true)
	if _breach_crack == null:
		return
	_breach_crack.position = Presentation3D.to_3d(
		_grid.grid_to_world(center), Presentation3D.ROCK_HEIGHT + Presentation3D.GROUND_LIFT)
	_breach_crack_left = BREACH_CRACK_LIFETIME
	_breach_crack_material.albedo_color.a = 0.92
	_breach_crack.visible = true


func _update_breach_crack(delta: float) -> void:
	if _breach_crack == null or _breach_crack_left <= 0.0:
		return
	_breach_crack_left = maxf(0.0, _breach_crack_left - delta)
	_breach_crack_material.albedo_color.a = 0.92 * clampf(_breach_crack_left / 0.45, 0.0, 1.0)
	if _breach_crack_left <= 0.0:
		_breach_crack.hide()


func _build_breach_crack() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for branch in range(6):
		var angle := TAU * float(branch) / 6.0 + 0.17
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var perpendicular := Vector3(-direction.z, 0.0, direction.x)
		var previous := Vector3.ZERO
		for segment in range(1, 4):
			var next := direction * (0.16 * float(segment))
			next += perpendicular * sin(float(branch * 7 + segment * 13)) * 0.035
			_add_crack_segment(st, previous, next, 0.029 - 0.005 * float(segment))
			previous = next
	_breach_crack = MeshInstance3D.new()
	_breach_crack.name = "WallBreachCrack"
	_breach_crack.mesh = st.commit()
	_breach_crack.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_breach_crack_material = StandardMaterial3D.new()
	_breach_crack_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_breach_crack_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_breach_crack_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_breach_crack_material.albedo_color = Color(0.61, 0.55, 0.48, 0.92)
	_breach_crack.set_material_override(_breach_crack_material)
	_breach_crack.visible = false
	add_child(_breach_crack)


func _add_crack_segment(st: SurfaceTool, from: Vector3, to: Vector3, width: float) -> void:
	var direction := (to - from).normalized()
	var side := Vector3(-direction.z, 0.0, direction.x) * width
	st.add_vertex(from - side)
	st.add_vertex(from + side)
	st.add_vertex(to + side)
	st.add_vertex(from - side)
	st.add_vertex(to + side)
	st.add_vertex(to - side)


## Emission state per emitter. Weather state is polled (not just signal-
## driven) because WeatherManager.reset() on scene reload emits nothing and
## the autoload outlives this node.
func _refresh_emitters() -> void:
	if not _built:
		return
	_motes.emitting = _underground_view and ArtStyle3D.detail_enabled()
	var surface_view := not _underground_view
	_storm.emitting = surface_view and _storm_active
	_storm_near.emitting = _storm.emitting
	_storm_gusts.emitting = _storm.emitting
	_embers.emitting = surface_view and (_volcano_active or _volcano_warning)
	_ash.emitting = surface_view and _volcano_active
	_ash_near.emitting = _ash.emitting
	# Theme air drifts only in calm surface weather (storms/eruptions own the sky).
	_ambience.emitting = surface_view and ArtStyle3D.detail_enabled() \
		and not _storm_active and not _volcano_active
	_meteor_shower.emitting = _ash.emitting


## Ember density relative to the full eruption: ramps from a sparse trickle
## to near-full over the warning window. Quantized to steps — changing
## .amount restarts the emitter, so a smoothly varying amount would restart
## it every frame.
func _ember_intensity() -> float:
	if _volcano_active:
		return 1.0
	if _volcano_warning:
		var total: float = maxf(Constants.VOLCANO_WARNING_TIME, 0.01)
		var progress: float = 1.0 - clampf(WeatherManager.get_volcano_warning_remaining() / total, 0.0, 1.0)
		return lerpf(0.3, 0.9, floor(progress * 6.0) / 6.0)
	return 0.0


## particle_mult() can change at runtime (quality presets) — adjust amounts
## on the fly (setting .amount restarts that emitter, so only on change).
func _apply_quality_amounts() -> void:
	var mult := ArtStyle3D.particle_mult()
	_set_amount(_motes, int(MOTES_BASE_AMOUNT * mult))
	_set_amount(_storm, int(STORM_SNOW_BASE_AMOUNT * mult))
	_set_amount(_storm_near, int(STORM_NEAR_BASE_AMOUNT * mult))
	_set_amount(_storm_gusts, int(STORM_GUST_BASE_AMOUNT * mult))
	_set_amount(_embers, int(EMBERS_BASE_AMOUNT * mult * _ember_intensity()))
	_set_amount(_ash, int(ASH_BASE_AMOUNT * mult))
	_set_amount(_ash_near, int(ASH_NEAR_BASE_AMOUNT * mult))
	_set_amount(_meteor_shower, int(METEOR_SHOWER_BASE_AMOUNT * mult))
	for b in _bursts:
		_set_amount(b, int(BURST_BASE_AMOUNT * mult))


func _set_amount(p: GPUParticles3D, n: int) -> void:
	n = maxi(n, 1)  # GPUParticles3D rejects amount < 1 (idle emitters sit at 1).
	if p.amount != n:
		p.amount = n


# ─── Emitter construction ───

func _build_emitters() -> void:
	_built = true
	_dot = _make_dot_texture()

	_motes = _make_continuous(
		MOTES_NAME, MOTES_BASE_AMOUNT,
		_motes_material(), _fade_ramp(Color(0.85, 0.78, 0.6, 0.28)),
		_motes_process())
	add_child(_motes)

	# Map themes tint the storm (grey ash in the barrens) and turn it to thin,
	# fast rain streaks on the thawed tundra.
	var storm_tint := ThemeAmbience3D.storm_tint(MapTheme3D.current)
	var rain := ThemeAmbience3D.storm_is_rain(MapTheme3D.current)
	# Snow falls as soft round flakes blown sideways; only rain is a streak.
	var streak := Vector2(0.014, 0.5) if rain else Vector2(0.085, 0.085)
	_storm = _make_continuous(
		STORM_NAME, STORM_SNOW_BASE_AMOUNT,
		_particle_material(Color(1, 1, 1), 0.9), _fade_ramp(storm_tint),
		_storm_process())
	_configure_camera_volume(_storm, STORM_VOLUME_EXTENTS)
	(_storm.draw_pass_1 as QuadMesh).size = streak
	add_child(_storm)

	_storm_near = _make_continuous(
		STORM_NEAR_NAME, STORM_NEAR_BASE_AMOUNT,
		_particle_material(Color(1, 1, 1), 0.6), _fade_ramp(storm_tint),
		_storm_near_process())
	_storm_near.lifetime = 2.2
	_configure_camera_volume(_storm_near, NEAR_VOLUME_EXTENTS)
	(_storm_near.draw_pass_1 as QuadMesh).size = Vector2(0.014, 0.5) if rain else Vector2(0.035, 0.035)
	add_child(_storm_near)

	_storm_gusts = _make_continuous(
		STORM_GUST_NAME, STORM_GUST_BASE_AMOUNT,
		_particle_material(Color(1, 1, 1), 1.0),
		_fade_ramp(Color(storm_tint.r, storm_tint.g, storm_tint.b, 0.13)),
		_storm_gust_process())
	_storm_gusts.lifetime = 3.0
	_configure_camera_volume(_storm_gusts, STORM_VOLUME_EXTENTS)
	(_storm_gusts.draw_pass_1 as QuadMesh).size = Vector2(3.2, 0.9)
	add_child(_storm_gusts)
	if rain:
		for p: GPUParticles3D in [_storm, _storm_near]:
			var pm := p.process_material as ParticleProcessMaterial
			pm.direction = Vector3(0.3, -1.0, 0.1)
			pm.gravity = Vector3(0.8, -4.5, 0.2)
			pm.turbulence_enabled = false
			pm.initial_velocity_min *= 1.8
			pm.initial_velocity_max *= 1.8
			pm.gravity *= 1.6

	var amb: Color = ThemeAmbience3D.spec(MapTheme3D.current).color
	_ambience = ThemeAmbience3D.build(_particle_material(Color(1, 1, 1), 1.0), _fade_ramp(amb))
	add_child(_ambience)

	_embers = _make_continuous(
		EMBERS_NAME, EMBERS_BASE_AMOUNT,
		_particle_material(Color(1, 1, 1), 0.9), _fade_ramp(Color(0.98, 0.42, 0.1, 0.95)),
		_embers_process())
	_configure_camera_volume(_embers, ERUPTION_VOLUME_EXTENTS)
	(_embers.draw_pass_1 as QuadMesh).size = Vector2(0.09, 0.09)
	add_child(_embers)

	_ash = _make_continuous(
		ASH_NAME, ASH_BASE_AMOUNT,
		_particle_material(Color(0.62, 0.65, 0.7), 0.58), _fade_ramp(Color(0.58, 0.61, 0.67, 0.68)),
		_ash_process())
	_configure_camera_volume(_ash, ERUPTION_VOLUME_EXTENTS)
	(_ash.draw_pass_1 as QuadMesh).size = Vector2(0.05, 0.05)
	add_child(_ash)

	_ash_near = _make_continuous(
		ASH_NEAR_NAME, ASH_NEAR_BASE_AMOUNT,
		_particle_material(Color(0.68, 0.7, 0.74), 0.62), _fade_ramp(Color(0.62, 0.65, 0.7, 0.72)),
		_ash_near_process())
	_ash_near.lifetime = 3.0
	_configure_camera_volume(_ash_near, NEAR_VOLUME_EXTENTS)
	(_ash_near.draw_pass_1 as QuadMesh).size = Vector2(0.04, 0.04)
	add_child(_ash_near)

	var meteor_mat := _particle_material(Color(1.0, 0.72, 0.3), 0.95).duplicate()
	ArtStyle3D.apply_emission(meteor_mat, Color(1.0, 0.45, 0.08), 2.2)
	_meteor_shower = _make_continuous(
		METEOR_SHOWER_NAME, METEOR_SHOWER_BASE_AMOUNT,
		meteor_mat, _fade_ramp(Color(1.0, 0.72, 0.3, 0.95)),
		_meteor_shower_process())
	_configure_camera_volume(_meteor_shower, ERUPTION_VOLUME_EXTENTS)
	(_meteor_shower.draw_pass_1 as QuadMesh).size = Vector2(0.025, 0.45)
	add_child(_meteor_shower)

	for i in range(BURST_POOL_SIZE):
		var burst := _make_burst(i)
		_bursts.append(burst)
		add_child(burst)
	_build_breach_crack()


func _make_continuous(name_: StringName, amount: int, mesh_mat: StandardMaterial3D, ramp: GradientTexture1D, pm: ParticleProcessMaterial) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = name_
	p.amount = amount
	p.lifetime = 4.0
	p.emitting = false
	var quad := QuadMesh.new()
	quad.size = Vector2(0.06, 0.06)
	quad.material = mesh_mat
	p.draw_pass_1 = quad
	pm.color_ramp = ramp
	p.process_material = pm
	return p


func _configure_camera_volume(p: GPUParticles3D, extents: Vector3) -> void:
	p.local_coords = true
	p.visibility_aabb = AABB(-extents - Vector3.ONE * 5.0, extents * 2.0 + Vector3.ONE * 10.0)


func _make_burst(i: int) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "CaveInBurst%d" % i
	p.amount = BURST_BASE_AMOUNT
	p.lifetime = 1.6
	p.one_shot = true
	p.explosiveness = 0.85
	p.emitting = false
	var quad := QuadMesh.new()
	quad.size = Vector2(0.12, 0.12)
	quad.material = _particle_material(Color(1, 1, 1), 0.55)
	p.draw_pass_1 = quad
	# Pale rock dust stays readable against the near-black underground mood.
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.72, 0.64, 0.54, 0.0))
	ramp.set_color(1, Color(0.72, 0.64, 0.54, 0.7))
	ramp.add_point(0.25, Color(0.72, 0.64, 0.54, 0.68))
	ramp.add_point(0.75, Color(0.62, 0.55, 0.47, 0.5))
	var ramp_tex := GradientTexture1D.new()
	ramp_tex.gradient = ramp
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.35
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 55.0
	pm.gravity = Vector3(0.0, -0.7, 0.0)
	pm.initial_velocity_min = 0.4
	pm.initial_velocity_max = 1.1
	pm.scale_min = 0.4
	pm.scale_max = 1.0
	pm.color_ramp = ramp_tex
	p.process_material = pm
	return p


func _motes_process() -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(7.0, 2.2, 5.0)
	pm.direction = Vector3(1.0, 0.12, 0.3)
	pm.spread = 180.0
	pm.gravity = Vector3.ZERO
	pm.initial_velocity_min = 0.06
	pm.initial_velocity_max = 0.22
	pm.scale_min = 0.3
	pm.scale_max = 0.8
	return pm


func _storm_process() -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = STORM_VOLUME_EXTENTS
	# Blizzard: flakes driven hard sideways, slowly settling, with a flutter.
	pm.direction = Vector3(1.0, -0.5, 0.18)
	pm.spread = 14.0
	pm.gravity = Vector3(3.0, -1.8, 0.35)
	pm.initial_velocity_min = 3.5
	pm.initial_velocity_max = 6.0
	pm.scale_min = 0.45
	pm.scale_max = 1.0
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 1.0
	pm.turbulence_noise_scale = 4.0
	pm.turbulence_influence_min = 0.04
	pm.turbulence_influence_max = 0.12
	return pm


## Gust sheets: big, faint, wide smudges racing horizontally — the whiteout
## that comes and goes in waves between the flakes.
func _storm_gust_process() -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = STORM_VOLUME_EXTENTS
	pm.direction = Vector3(1.0, -0.08, 0.05)
	pm.spread = 6.0
	pm.gravity = Vector3(1.5, 0.0, 0.0)
	pm.initial_velocity_min = 6.0
	pm.initial_velocity_max = 9.5
	pm.scale_min = 0.7
	pm.scale_max = 1.5
	return pm


func _embers_process() -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = ERUPTION_VOLUME_EXTENTS
	pm.direction = Vector3(0.18, 0.8, 0.25)
	pm.spread = 35.0
	pm.gravity = Vector3(0.08, 0.35, 0.08)
	pm.initial_velocity_min = 0.5
	pm.initial_velocity_max = 1.2
	pm.scale_min = 0.15
	pm.scale_max = 0.55
	return pm


func _ash_process() -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = ERUPTION_VOLUME_EXTENTS
	pm.direction = Vector3(-0.15, -0.65, 0.1)
	pm.spread = 45.0
	pm.gravity = Vector3(0.3, -0.45, 0.08)
	pm.initial_velocity_min = 0.25
	pm.initial_velocity_max = 0.7
	pm.scale_min = 0.25
	pm.scale_max = 0.65
	return pm


func _storm_near_process() -> ParticleProcessMaterial:
	var pm := _storm_process()
	pm.emission_box_extents = NEAR_VOLUME_EXTENTS
	pm.initial_velocity_min = 2.0
	pm.initial_velocity_max = 4.0
	return pm


func _ash_near_process() -> ParticleProcessMaterial:
	var pm := _ash_process()
	pm.emission_box_extents = NEAR_VOLUME_EXTENTS
	return pm


func _meteor_shower_process() -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = ERUPTION_VOLUME_EXTENTS
	pm.direction = Vector3(-0.35, -1.0, 0.1)
	pm.spread = 8.0
	pm.gravity = Vector3(-1.2, -4.0, 0.2)
	pm.initial_velocity_min = 5.0
	pm.initial_velocity_max = 8.0
	pm.scale_min = 0.35
	pm.scale_max = 0.85
	return pm


## Unshaded billboard material cache. ArtStyle3D.get_material can't be used
## directly: its cache is shared with lit world geometry, and particles need
## SHADING_MODE_UNSHADED + BILLBOARD_PARTICLES + vertex-color albedo.
func _particle_material(color: Color, alpha: float) -> StandardMaterial3D:
	var key := "%s|%f" % [color.to_html(), alpha]
	if _particle_materials.has(key):
		return _particle_materials[key]
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.disable_fog = true
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = _dot
	mat.albedo_color = Color(color.r, color.g, color.b, alpha)
	mat.roughness = 1.0
	mat.metallic = 0.0
	_particle_materials[key] = mat
	return mat


## Warm ore-tinted motes get a whisper of self-illumination underground.
func _motes_material() -> StandardMaterial3D:
	var mat := _particle_material(Color(0.85, 0.78, 0.6), 1.0).duplicate()
	ArtStyle3D.apply_emission(mat, Color(0.85, 0.72, 0.45), 0.4)
	return mat


## Fade-in/hold/fade-out ramp: particles dissolve instead of popping.
func _fade_ramp(tint: Color) -> GradientTexture1D:
	var ramp := Gradient.new()
	ramp.set_color(0, Color(tint.r, tint.g, tint.b, 0.0))
	ramp.set_color(1, Color(tint.r, tint.g, tint.b, 0.0))
	ramp.add_point(0.15, tint)
	ramp.add_point(0.8, tint)
	var tex := GradientTexture1D.new()
	tex.gradient = ramp
	return tex


## Small soft radial dot (mirrors GridAmbience's 2D dot; no art dependency).
func _make_dot_texture() -> Texture2D:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	for x in range(16):
		for y in range(16):
			var d: float = Vector2(x - 7.5, y - 7.5).length()
			img.set_pixel(x, y, Color(1, 1, 1, clampf(1.0 - d / 8.0, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)
