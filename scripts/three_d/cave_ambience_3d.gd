## Underground atmosphere that is not tied to terrain chunks (presentation
## only, underground view only):
##   - a soft colored glow over every opened treasure cave the player's fog
##     knows about (amber caches, violet gem veins), breathing slowly;
##   - water drips falling from the rock tops around the camera focus;
##   - a dust fall while GridWorld's cave_in_tremor rumbles (no location —
##     the located warning stays the Weather Alert research perk);
##   - the depth hum: AudioManager.set_cave_depth() follows the row under the
##     camera focus, deeper = lower and louder, silent on the surface.
class_name CaveAmbience3D
extends Node3D

const GLOW_HEIGHT: float = 0.4
const GLOW_RANGE: float = 1.5
const GLOW_ENERGY: float = 0.55
const CACHE_GLOW := Color(1.0, 0.7, 0.3)
const GEM_GLOW := Color(0.65, 0.4, 1.0)
const DRIPS_BASE_AMOUNT: int = 28
const DUST_BASE_AMOUNT: int = 90

var _grid: GridWorld
var _camera: Camera3D
var _underground_view := false
var _glows: Array[OmniLight3D] = []
var _drips: GPUParticles3D
var _dust: GPUParticles3D
var _tremor_left := 0.0
var _clock := 0.0


static func glow_budget() -> int:
	return 0 if ArtStyle3D.quality == ArtStyle3D.Quality.POTATO else 6


func setup(grid: GridWorld, camera: Camera3D) -> void:
	_grid = grid
	_camera = camera
	_drips = _make_drips()
	add_child(_drips)
	_dust = _make_dust()
	add_child(_dust)
	if not grid.cave_in_tremor.is_connected(_on_tremor):
		grid.cave_in_tremor.connect(_on_tremor)
	set_underground_view(false)


func set_underground_view(underground: bool) -> void:
	_underground_view = underground
	visible = underground
	if _drips != null:
		_drips.emitting = underground and ArtStyle3D.detail_enabled()
	if not underground:
		AudioManager.set_cave_depth(-1.0)


func _exit_tree() -> void:
	AudioManager.set_cave_depth(-1.0)


func lit_glows() -> int:
	var n := 0
	for g in _glows:
		if g.visible:
			n += 1
	return n


func _on_tremor(seconds: float) -> void:
	_tremor_left = maxf(_tremor_left, seconds)


func _process(delta: float) -> void:
	if _grid == null or not _underground_view:
		return
	_clock += delta
	var focus := _focus_point()
	_drips.position = Vector3(focus.x, 0.0, focus.z)
	_dust.position = Vector3(focus.x, 0.0, focus.z)
	_tremor_left = maxf(0.0, _tremor_left - delta)
	_dust.emitting = _tremor_left > 0.0 and ArtStyle3D.detail_enabled()
	var row: float = focus.z / TerrainDetail3D.WORLD_SCALE / GridWorld.CELL_SIZE
	AudioManager.set_cave_depth(clampf(row / float(GridWorld.Y_MAX), 0.0, 1.0))
	_update_glows()


## Ground point under the screen center (the camera ray meets y = 0).
func _focus_point() -> Vector3:
	if _camera == null or not is_instance_valid(_camera):
		return Vector3.ZERO
	var origin := _camera.global_position
	var dir := -_camera.global_transform.basis.z
	if dir.y > -0.01:
		return Vector3(origin.x, 0.0, origin.z)
	return origin + dir * (-origin.y / dir.y)


func _update_glows() -> void:
	var spots: Array = []
	var budget := glow_budget()
	for cave in _grid._caves.open_caves():
		if spots.size() >= budget:
			break
		# Fog-honest: only caves the player has seen (visible or remembered).
		if _grid.fog_state_at(GameManager.Team.PLAYER, cave.center) < 1:
			continue
		spots.append(cave)
	while _glows.size() < spots.size():
		var light := OmniLight3D.new()
		light.omni_range = GLOW_RANGE
		light.omni_attenuation = 1.4
		light.shadow_enabled = false
		add_child(light)
		_glows.append(light)
	for i in range(_glows.size()):
		var light := _glows[i]
		light.visible = i < spots.size()
		if not light.visible:
			continue
		var cave: Dictionary = spots[i]
		light.position = Presentation3D.to_3d(_grid.grid_to_world(cave.center), GLOW_HEIGHT)
		light.light_color = GEM_GLOW if cave.kind == GridCaves.Treasure.GEM else CACHE_GLOW
		light.light_energy = GLOW_ENERGY * (0.85 + 0.15 * sin(_clock * 1.3 + cave.id))


func _make_drips() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "CaveDrips"
	p.amount = maxi(4, int(DRIPS_BASE_AMOUNT * ArtStyle3D.particle_mult()))
	p.lifetime = 0.9
	p.emitting = false
	p.visibility_aabb = AABB(Vector3(-9, -1, -7), Vector3(18, 3, 14))
	var quad := QuadMesh.new()
	quad.size = Vector2(0.012, 0.06)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	mat.vertex_color_use_as_albedo = true
	quad.material = mat
	p.draw_pass_1 = quad
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(6.0, 0.02, 4.0)
	pm.emission_shape_offset = Vector3(0.0, Presentation3D.rock_height + 0.25, 0.0)
	pm.direction = Vector3.DOWN
	pm.spread = 0.0
	pm.gravity = Vector3(0.0, -2.2, 0.0)
	pm.initial_velocity_min = 0.0
	pm.initial_velocity_max = 0.1
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.7, 0.85, 1.0, 0.0))
	ramp.set_color(1, Color(0.7, 0.85, 1.0, 0.0))
	ramp.add_point(0.2, Color(0.75, 0.88, 1.0, 0.55))
	ramp.add_point(0.85, Color(0.75, 0.88, 1.0, 0.45))
	var tex := GradientTexture1D.new()
	tex.gradient = ramp
	pm.color_ramp = tex
	p.process_material = pm
	return p


func _make_dust() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "TremorDust"
	p.amount = maxi(8, int(DUST_BASE_AMOUNT * ArtStyle3D.particle_mult()))
	p.lifetime = 1.4
	p.emitting = false
	p.visibility_aabb = AABB(Vector3(-9, -1, -7), Vector3(18, 3, 14))
	var quad := QuadMesh.new()
	quad.size = Vector2(0.05, 0.05)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.vertex_color_use_as_albedo = true
	quad.material = mat
	p.draw_pass_1 = quad
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(6.0, 0.05, 4.0)
	pm.emission_shape_offset = Vector3(0.0, Presentation3D.rock_height + 0.3, 0.0)
	pm.direction = Vector3.DOWN
	pm.spread = 25.0
	pm.gravity = Vector3(0.0, -0.6, 0.0)
	pm.initial_velocity_min = 0.05
	pm.initial_velocity_max = 0.2
	pm.scale_min = 0.4
	pm.scale_max = 1.0
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.68, 0.6, 0.5, 0.0))
	ramp.set_color(1, Color(0.6, 0.53, 0.45, 0.0))
	ramp.add_point(0.25, Color(0.68, 0.6, 0.5, 0.5))
	var tex := GradientTexture1D.new()
	tex.gradient = ramp
	pm.color_ramp = tex
	p.process_material = pm
	return p
