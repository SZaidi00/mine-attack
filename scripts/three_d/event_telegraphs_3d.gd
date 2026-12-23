## Terrain-event telegraphs for the 3D shell, split out of EventProxies3D
## (which owns this node and ticks it): the lava-rise warning shimmer — an
## emissive MultiMesh over exactly the fog-visible cells the wave profile will
## flood, underground view only — and the cave-in warning's 3x3 shadow zone
## with its dust trickle. Presentation only: reads GridWorld/GridEvents.
class_name EventTelegraphs3D
extends Node3D

const WORLD_SCALE: float = Presentation3D.WORLD_SCALE
const LAVA_SHIMMER_MIN_ENERGY: float = 2.4
const LAVA_SHIMMER_MAX_ENERGY: float = 3.0
const LAVA_SHIMMER_PERIOD: float = 0.7
const LAVA_REBUILD_INTERVAL: float = 0.5
const CAVEIN_DUST_AMOUNT: int = 24
const LAVA_SHIMMER_COLOR := Color(1.0, 0.5, 0.1, 0.5)
const CAVEIN_SHADOW_COLOR := Color(0.02, 0.015, 0.01, 0.5)

var underground_view := false
var _grid: GridWorld
var _lava_shimmer: MultiMeshInstance3D
var _lava_shimmer_mesh: MultiMesh
var _lava_shimmer_mat: StandardMaterial3D
var _lava_rebuild_accum := 0.0
var _shimmer_time := 0.0

# Cave-in warning zone.
var _cavein_zone: Node3D
var _cavein_zone_mat: StandardMaterial3D
var _cavein_dust: GPUParticles3D
var _cavein_warning_left := 0.0


func setup(grid: GridWorld) -> void:
	_grid = grid
	if _lava_shimmer == null:
		_build_lava_shimmer()
		_build_cavein_zone()
	if not _grid.cave_in_warning.is_connected(_on_cave_in_warning):
		_grid.cave_in_warning.connect(_on_cave_in_warning)
	if not _grid.cave_in_occurred.is_connected(_on_cave_in_occurred):
		_grid.cave_in_occurred.connect(_on_cave_in_occurred)


func update(delta: float) -> void:
	_update_lava_shimmer(delta)
	_update_cavein_zone(delta)


# ─── Lava-rise warning shimmer ───

func _build_lava_shimmer() -> void:
	_lava_shimmer_mat = StandardMaterial3D.new()
	_lava_shimmer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lava_shimmer_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_lava_shimmer_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_lava_shimmer_mat.vertex_color_use_as_albedo = true
	_lava_shimmer_mat.albedo_color = LAVA_SHIMMER_COLOR
	ArtStyle3D.apply_emission(_lava_shimmer_mat, Color(1.0, 0.45, 0.08), LAVA_SHIMMER_MIN_ENERGY)
	_lava_shimmer_mesh = MultiMesh.new()
	_lava_shimmer_mesh.transform_format = MultiMesh.TRANSFORM_3D
	_lava_shimmer_mesh.use_colors = true
	_lava_shimmer_mesh.mesh = _cell_quad_mesh()
	_lava_shimmer = MultiMeshInstance3D.new()
	_lava_shimmer.name = "LavaShimmer"
	_lava_shimmer.multimesh = _lava_shimmer_mesh
	_lava_shimmer.set_material_override(_lava_shimmer_mat)
	_lava_shimmer.visible = false
	add_child(_lava_shimmer)


## Flat 1x1 quad in the XZ plane; instance transforms scale it to a cell.
static var _cell_quad: ArrayMesh


static func _cell_quad_mesh() -> ArrayMesh:
	if _cell_quad != null:
		return _cell_quad
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for v in [Vector3(-0.5, 0, -0.5), Vector3(0.5, 0, -0.5), Vector3(0.5, 0, 0.5),
			Vector3(-0.5, 0, -0.5), Vector3(0.5, 0, 0.5), Vector3(-0.5, 0, 0.5)]:
		st.set_color(Color.WHITE)
		st.add_vertex(v)
	_cell_quad = st.commit()
	return _cell_quad


func _update_lava_shimmer(delta: float) -> void:
	var warning: bool = _grid.is_lava_warning() and underground_view
	if not warning:
		if _lava_shimmer.visible:
			_lava_shimmer.visible = false
			_lava_shimmer_mesh.instance_count = 0
		return
	_lava_rebuild_accum += delta
	if not _lava_shimmer.visible or _lava_rebuild_accum >= LAVA_REBUILD_INTERVAL:
		_lava_rebuild_accum = 0.0
		_rebuild_lava_shimmer()
	# The shimmer pulse is the decorative layer — Potato holds a static glow.
	if ArtStyle3D.detail_enabled():
		_shimmer_time += delta
		var pulse: float = 0.5 + 0.5 * sin(_shimmer_time * TAU / LAVA_SHIMMER_PERIOD)
		_lava_shimmer_mat.emission_energy_multiplier = lerpf(LAVA_SHIMMER_MIN_ENERGY, LAVA_SHIMMER_MAX_ENERGY, pulse)


## One flat quad per cell the current wave profile will flood and the player
## can currently see (fog honesty, same as the terrain glow pass).
func _rebuild_lava_shimmer() -> void:
	var events: GridEvents = _grid._events
	var cell_size: float = GridWorld.CELL_SIZE * WORLD_SCALE
	var xforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	for x in range(GridWorld.X_MIN, GridWorld.X_MAX + 1):
		var top: int = events._lava_top_at_x(x)
		for y in range(top, GridWorld.Y_MAX + 1):
			var pos := Vector2i(x, y)
			if _grid.fog_state_at(GameManager.Team.PLAYER, pos) != 2:
				continue
			var cell: GridWorld.Cell = _grid.get_cell(pos)
			if cell == null or cell.type == GridWorld.CellType.EMPTY or cell.is_wall:
				continue
			var center: Vector2 = _grid.grid_to_world(pos, true)
			var origin := Vector3(center.x * WORLD_SCALE, Presentation3D.rock_height + Presentation3D.GROUND_LIFT, center.y * WORLD_SCALE)
			xforms.append(Transform3D(Basis.from_scale(Vector3(cell_size, 1.0, cell_size)), origin))
			colors.append(Color.WHITE)
	_lava_shimmer_mesh.instance_count = xforms.size()
	for i in range(xforms.size()):
		_lava_shimmer_mesh.set_instance_transform(i, xforms[i])
		_lava_shimmer_mesh.set_instance_color(i, colors[i])
	_lava_shimmer.visible = not xforms.is_empty()


# ─── Cave-in warning zone ───

func _build_cavein_zone() -> void:
	_cavein_zone_mat = StandardMaterial3D.new()
	_cavein_zone_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_cavein_zone_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_cavein_zone_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_cavein_zone_mat.albedo_color = CAVEIN_SHADOW_COLOR
	_cavein_zone = Node3D.new()
	_cavein_zone.name = "CaveInWarning"
	_cavein_zone.visible = false
	var cell_size: float = GridWorld.CELL_SIZE * WORLD_SCALE
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var quad := MeshInstance3D.new()
			quad.name = "Shadow_%d_%d" % [dx, dy]
			quad.mesh = _cell_quad_mesh()
			quad.scale = Vector3(cell_size, 1.0, cell_size)
			quad.position = Vector3(dx * cell_size, Presentation3D.rock_height + Presentation3D.GROUND_LIFT, dy * cell_size)
			quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			quad.set_material_override(_cavein_zone_mat)
			_cavein_zone.add_child(quad)
	# Dust trickle over the zone (decorative — skipped on Potato).
	_cavein_dust = GPUParticles3D.new()
	_cavein_dust.name = "DustTrickle"
	_cavein_dust.amount = CAVEIN_DUST_AMOUNT
	_cavein_dust.lifetime = 1.2
	_cavein_dust.emitting = false
	var quad_mesh := QuadMesh.new()
	quad_mesh.size = Vector2(0.05, 0.05)
	var dust_mat := StandardMaterial3D.new()
	dust_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dust_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	dust_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dust_mat.albedo_color = Color(0.5, 0.44, 0.36, 0.7)
	quad_mesh.material = dust_mat
	_cavein_dust.draw_pass_1 = quad_mesh
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(cell_size, 0.6, cell_size)
	pm.direction = Vector3(0.0, -1.0, 0.0)
	pm.spread = 12.0
	pm.gravity = Vector3(0.0, -0.5, 0.0)
	pm.initial_velocity_min = 0.15
	pm.initial_velocity_max = 0.4
	pm.scale_min = 0.4
	pm.scale_max = 1.0
	_cavein_dust.process_material = pm
	_cavein_zone.add_child(_cavein_dust)
	add_child(_cavein_zone)


func _on_cave_in_warning(seconds: float, center: Vector2i) -> void:
	_cavein_warning_left = seconds
	var ground: Vector2 = _grid.grid_to_world(center) * WORLD_SCALE
	_cavein_zone.position = Vector3(ground.x, 0.0, ground.y)


func _on_cave_in_occurred(_center: Vector2i) -> void:
	_cavein_warning_left = 0.0
	_cavein_zone.visible = false
	_cavein_dust.emitting = false


func _update_cavein_zone(delta: float) -> void:
	if _cavein_warning_left <= 0.0:
		if _cavein_zone.visible:
			_cavein_zone.visible = false
			_cavein_dust.emitting = false
		return
	_cavein_warning_left -= delta
	var show: bool = underground_view
	_cavein_zone.visible = show
	# The dust trickle is decoration; the shadow decal is the telegraph.
	_cavein_dust.emitting = show and ArtStyle3D.detail_enabled()
	# The darkening pulses gently as the drop nears (alpha on the shared mat).
	var urgency: float = 1.0 - clampf(_cavein_warning_left / Constants.WEATHER_ALERT_CAVEIN_WARNING, 0.0, 1.0)
	_cavein_zone_mat.albedo_color.a = CAVEIN_SHADOW_COLOR.a * (0.5 + 0.5 * urgency)
