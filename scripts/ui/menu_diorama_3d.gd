## Title-screen backdrop: a live 3D diorama rendered with the game's own
## models — the player's keep and squad holding a snowy ridge at dusk, a
## lantern-lit tower, the enemy keep across the valley, a smoking volcano
## glowing on the horizon, a dragon and a courier pigeon circling overhead,
## and drifting snow. The camera breathes slowly. Self-contained (own World3D
## inside a SubViewport) so it never touches gameplay state; purely
## decorative and mouse-transparent.
class_name MenuDiorama3D
extends SubViewportContainer

const CAMERA_FOCUS := Vector3(1.5, 0.85, -2.6)
const CAMERA_BASE := Vector3(0.2, 1.55, 4.6)

var _viewport: SubViewport
var _root: Node3D
var _camera: Camera3D
var _time: float = 0.0
var _flyers: Array[Dictionary] = []
var _animators: Array[AnimationPlayer] = []
var _lantern_lights: Array[OmniLight3D] = []
var _volcano_light: OmniLight3D
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	stretch = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rng.seed = 4242
	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.msaa_3d = Viewport.MSAA_2X if not PlatformInfo.is_low_power() else Viewport.MSAA_DISABLED
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_viewport)
	_root = Node3D.new()
	_root.name = "Diorama"
	_viewport.add_child(_root)
	_build_environment()
	_build_terrain()
	_build_mountains()
	_build_volcano()
	_build_forest()
	_build_bases()
	_build_squad()
	_build_flyers()
	_build_snow()
	_camera = Camera3D.new()
	_camera.fov = 42.0
	_camera.far = 120.0
	_root.add_child(_camera)
	_update_camera()


func _process(delta: float) -> void:
	_time += delta
	_update_camera()
	for f in _flyers:
		var node: Node3D = f.node
		var a: float = f.phase + _time * f.speed
		var pos: Vector3 = f.center + Vector3(cos(a) * f.radius.x, sin(a * 2.0) * 0.12, sin(a) * f.radius.y)
		var ahead: Vector3 = f.center + Vector3(cos(a + 0.05) * f.radius.x, sin((a + 0.05) * 2.0) * 0.12, sin(a + 0.05) * f.radius.y)
		node.position = pos
		if not pos.is_equal_approx(ahead):
			node.look_at(ahead, Vector3.UP)
			node.rotate_object_local(Vector3.UP, PI)  # models face -Z forward
		for wing in f.wings:
			var w: Node3D = wing[0]
			w.rotation.z = sin(_time * f.flap) * f.flap_amp * wing[1]
	for anim in _animators:
		if is_instance_valid(anim) and anim.callback_mode_process == AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL:
			anim.advance(delta)
	for i in range(_lantern_lights.size()):
		var light := _lantern_lights[i]
		light.light_energy = 1.6 + 0.18 * sin(_time * 7.0 + i * 2.1) + 0.1 * sin(_time * 17.0 + i)
	if _volcano_light != null:
		_volcano_light.light_energy = 5.0 + 1.2 * sin(_time * 1.3) + 0.6 * sin(_time * 4.7)


func _update_camera() -> void:
	if _camera == null:
		return
	var reduced: bool = SettingsManager.get_reduced_motion()
	var t: float = 0.0 if reduced else _time
	var sway := Vector3(sin(t * 0.11) * 0.35, sin(t * 0.17) * 0.06, cos(t * 0.09) * 0.18)
	_camera.position = CAMERA_BASE + sway
	_camera.look_at(CAMERA_FOCUS + Vector3(sin(t * 0.07) * 0.2, 0.0, 0.0), Vector3.UP)


# ─── Environment ───

func _build_environment() -> void:
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("#0B1220")
	sky_mat.sky_horizon_color = Color("#5B4A5C")
	sky_mat.sky_curve = 0.12
	sky_mat.ground_bottom_color = Color("#141A24")
	sky_mat.ground_horizon_color = Color("#4A3C4C")
	sky_mat.sun_angle_max = 8.0
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#56607A")
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.95
	env.fog_enabled = true
	env.fog_light_color = Color("#3A3F55")
	env.fog_density = 0.028
	env.fog_sky_affect = 0.35
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_strength = 0.9
	env.glow_bloom = 0.08
	env.glow_hdr_threshold = 1.1
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.08
	env.adjustment_contrast = 1.06
	var we := WorldEnvironment.new()
	we.environment = env
	_root.add_child(we)
	var moon := DirectionalLight3D.new()
	moon.light_color = Color("#B8C8E6")
	moon.light_energy = 0.9
	moon.rotation_degrees = Vector3(-34.0, -38.0, 0.0)
	moon.shadow_enabled = not PlatformInfo.is_low_power()
	moon.directional_shadow_max_distance = 14.0
	_root.add_child(moon)
	# Warm rim from the volcano side.
	var rim := DirectionalLight3D.new()
	rim.light_color = Color("#FF7A3C")
	rim.light_energy = 0.35
	rim.rotation_degrees = Vector3(-8.0, 160.0, 0.0)
	_root.add_child(rim)


func _snow_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.92
	return mat


func _height(x: float, z: float, noise: FastNoiseLite) -> float:
	var h: float = noise.get_noise_2d(x, z) * 0.22
	# A gentle rise behind the keep, a valley toward the enemy.
	h += smoothstep(-1.0, -6.0, z) * 0.25
	h -= smoothstep(1.5, 4.5, x) * smoothstep(-0.5, -4.0, z) * 0.18
	return h


func _build_terrain() -> void:
	var noise := FastNoiseLite.new()
	noise.seed = 17
	noise.frequency = 0.22
	noise.fractal_octaves = 3
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var step := 0.35
	var snow_hi := Color("#E3ECF5")
	var snow_lo := Color("#8E9EB8")
	for ix in range(-40, 40):
		for iz in range(-60, 14):
			var x0 := ix * step
			var z0 := iz * step
			var quad := [Vector3(x0, 0, z0), Vector3(x0 + step, 0, z0), Vector3(x0 + step, 0, z0 + step), Vector3(x0, 0, z0 + step)]
			for i in range(4):
				var p: Vector3 = quad[i]
				p.y = _height(p.x, p.z, noise)
				quad[i] = p
			for tri in [[0, 1, 2], [0, 2, 3]]:
				for k in tri:
					var p: Vector3 = quad[k]
					var shade: float = clampf(0.55 + noise.get_noise_2d(p.x * 2.0, p.z * 2.0) * 0.6 + p.y, 0.0, 1.0)
					st.set_color(snow_lo.lerp(snow_hi, shade))
					st.add_vertex(p)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _snow_material()
	_root.add_child(mi)
	_terrain_noise = noise


var _terrain_noise: FastNoiseLite


func _ground(x: float, z: float) -> float:
	return _height(x, z, _terrain_noise)


const VOLCANO_CENTER := Vector3(6.5, -0.3, -27.0)
const VOLCANO_HEIGHT: float = 8.6
const VOLCANO_RADIUS: float = 12.0
const VOLCANO_CRATER: float = 1.25
const RANGE_NEAR_Z: float = -13.0
const RANGE_FAR_Z: float = -60.0

var _range_noise: FastNoiseLite
var _range_warp: FastNoiseLite


func _volcano_h(x: float, z: float) -> float:
	var d := Vector2(x - VOLCANO_CENTER.x, z - VOLCANO_CENTER.z).length()
	if d >= VOLCANO_RADIUS:
		return 0.0
	var t := 1.0 - d / VOLCANO_RADIUS
	var h := VOLCANO_HEIGHT * pow(t, 1.7)
	var ang := atan2(z - VOLCANO_CENTER.z, x - VOLCANO_CENTER.x)
	h *= 1.0 + 0.045 * sin(ang * 13.0 + _range_warp.get_noise_2d(x, z) * 2.0) * (1.0 - t)
	var rim := VOLCANO_CRATER * 1.3
	if d < rim:
		var k := d / rim
		h -= 0.7 * (1.0 - k * k)
	return h


## One continuous range: ridged peaks that grow with distance, kept low in
## front of the volcano so its cone reads cleanly, plus the volcano itself.
func _range_h(x: float, z: float) -> float:
	var depth := RANGE_NEAR_Z - z
	if depth < 0.0:
		return -0.3
	var wx := x + _range_warp.get_noise_2d(x, z) * 2.5
	var ridged := _range_noise.get_noise_2d(wx, z) * 0.5 + 0.5
	var base := smoothstep(0.0, 6.0, depth) * (1.2 + ridged * (2.6 + depth * 0.16))
	# Open a saddle in front of / around the volcano.
	var vd := Vector2(x - VOLCANO_CENTER.x, z - VOLCANO_CENTER.z).length()
	var near_volcano := 1.0 - smoothstep(VOLCANO_RADIUS * 0.6, VOLCANO_RADIUS * 1.5, vd)
	if z > VOLCANO_CENTER.z:
		base *= lerpf(1.0, 0.25, near_volcano)
	else:
		base *= lerpf(1.0, 0.6, near_volcano)
	return -0.3 + maxf(base, _volcano_h(x, z))


func _range_color(p: Vector3, n: Vector3) -> Color:
	var h := p.y + 0.3
	var rock := Color("#3A3F4E").lerp(Color("#4B4A58"), 0.5 + 0.5 * sin(p.y * 2.3 + _range_warp.get_noise_2d(p.x, p.z) * 3.0))
	var snow := Color("#C4D2E6").lerp(Color("#E6EEF8"), smoothstep(3.0, 8.0, h))
	var line := 2.3 + _range_warp.get_noise_2d(p.x * 0.7, p.z * 0.7) * 0.9
	var cover := smoothstep(line - 0.4, line + 0.6, h + (n.y - 0.6) * 2.5)
	var color := rock.lerp(snow, cover)
	color = Color("#9AA9C2").lerp(color, smoothstep(0.1, 1.2, h))
	var vd := Vector2(p.x - VOLCANO_CENTER.x, p.z - VOLCANO_CENTER.z).length()
	var vol := 1.0 - smoothstep(VOLCANO_RADIUS * 0.55, VOLCANO_RADIUS * 1.0, vd)
	if vol > 0.0:
		var basalt := Color("#262126").lerp(Color("#3A2E30"), 0.5 + 0.5 * sin(p.y * 3.1))
		basalt = basalt.lerp(Color("#5A2A1C"), smoothstep(VOLCANO_RADIUS * 0.25, VOLCANO_CRATER, vd) * 0.8)
		var gully := 0.5 + 0.5 * sin(atan2(p.z - VOLCANO_CENTER.z, p.x - VOLCANO_CENTER.x) * 13.0)
		var low_snow := smoothstep(0.6, 0.95, gully) * (1.0 - smoothstep(1.5, 4.0, h))
		basalt = basalt.lerp(Color("#AFBCD2"), low_snow * 0.8)
		color = color.lerp(basalt, vol)
	# Aerial perspective: far rows fade toward the dusk horizon.
	var haze := smoothstep(20.0, 58.0, -p.z) * 0.55
	return color.lerp(Color("#5B4A5C").lerp(Color("#3A3F55"), 0.5), haze)


func _build_mountains() -> void:
	_range_noise = FastNoiseLite.new()
	_range_noise.seed = 99
	_range_noise.frequency = 0.085
	_range_noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_range_noise.fractal_octaves = 4
	_range_warp = FastNoiseLite.new()
	_range_warp.seed = 31
	_range_warp.frequency = 0.07
	var step := 0.5
	var x0 := -42.0
	var cols := int(84.0 / step)
	var rows := int((RANGE_NEAR_Z - RANGE_FAR_Z + 2.0) / step)
	var pts: Array[PackedVector3Array] = []
	for r in range(rows + 1):
		var line := PackedVector3Array()
		line.resize(cols + 1)
		var z := RANGE_NEAR_Z + 1.0 - r * step
		for c in range(cols + 1):
			var x := x0 + c * step
			line[c] = Vector3(x, _range_h(x, z), z)
		pts.append(line)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r in range(rows):
		for c in range(cols):
			var a := pts[r][c]
			var b := pts[r][c + 1]
			var cc := pts[r + 1][c + 1]
			var d := pts[r + 1][c]
			for tri in [[a, d, cc], [a, cc, b]]:
				var n: Vector3 = (tri[1] - tri[0]).cross(tri[2] - tri[0]).normalized()
				if n.y < 0.0:
					n = -n
				for p: Vector3 in tri:
					st.set_color(_range_color(p, n))
					st.add_vertex(p)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = "MountainRange"
	mi.mesh = st.commit()
	mi.material_override = _snow_material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(mi)


func _build_volcano() -> void:
	var crater := Vector3(VOLCANO_CENTER.x, _range_h(VOLCANO_CENTER.x, VOLCANO_CENTER.z), VOLCANO_CENTER.z)
	# Glowing crater floor.
	var floor_mesh := MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = VOLCANO_CRATER * 0.75
	disc.bottom_radius = VOLCANO_CRATER * 0.6
	disc.height = 0.1
	floor_mesh.mesh = disc
	var lava := StandardMaterial3D.new()
	lava.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lava.albedo_color = Color(3.2, 1.0, 0.25)
	floor_mesh.material_override = lava
	floor_mesh.position = crater + Vector3(0, -0.35, 0)
	_root.add_child(floor_mesh)
	var glow := FxKit3D.glow_sprite(7.0, Color(1.0, 0.42, 0.12, 0.75), 1.6)
	glow.position = crater + Vector3(0, 0.9, 0)
	_root.add_child(glow)
	_volcano_light = OmniLight3D.new()
	_volcano_light.light_color = Color("#FF6A2A")
	_volcano_light.omni_range = 20.0
	_volcano_light.light_energy = 5.0
	_volcano_light.position = crater + Vector3(0, 1.6, 2.5)
	_root.add_child(_volcano_light)
	# Lava channels down the camera-facing flank, using the game's lava shader.
	for i in range(4):
		_build_lava_channel(crater, [0.75, 1.3, 1.9, 2.45][i], i)
	# Ash plume rising and drifting, with embers.
	var plume := FxKit3D.make_smoke(1.0, 46, 3.6, 0.07, 10.0)
	var pm: ParticleProcessMaterial = plume.process_material
	pm.direction = Vector3(-0.35, 1.0, 0.1)
	pm.gravity = Vector3(-0.4, 0.25, 0.0)
	pm.initial_velocity_min = 0.7
	pm.initial_velocity_max = 1.2
	pm.scale_curve = FxKit3D.curve([[0.0, 0.4], [1.0, 2.8]])
	plume.visibility_aabb = AABB(Vector3(-25, -2, -12), Vector3(50, 45, 24))
	plume.preprocess = 10.0
	plume.position = crater + Vector3(0, 0.4, 0)
	plume.emitting = true
	_root.add_child(plume)
	var embers := FxKit3D.make_embers(0.9, 36, 0.2)
	var epm := embers.process_material as ParticleProcessMaterial
	epm.initial_velocity_min = 1.6
	epm.initial_velocity_max = 3.6
	epm.gravity = Vector3(0.0, -1.2, 0.0)
	embers.lifetime = 3.0
	embers.preprocess = 3.0
	embers.visibility_aabb = AABB(Vector3(-12, -4, -12), Vector3(24, 24, 24))
	embers.position = crater + Vector3(0, 0.3, 0)
	embers.emitting = true
	_root.add_child(embers)


func _build_lava_channel(crater: Vector3, angle: float, index: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 77 + index * 13
	var p := Vector2(crater.x, crater.z) + Vector2(cos(angle), sin(angle)) * VOLCANO_CRATER * 1.15
	var dir := Vector2(cos(angle), sin(angle))
	var pts: Array[Vector2] = [p]
	for step in range(200):
		var e := 0.15
		var g := Vector2(_range_h(p.x + e, p.y) - _range_h(p.x - e, p.y), _range_h(p.x, p.y + e) - _range_h(p.x, p.y - e))
		if g.length() > 0.0001:
			dir = dir.lerp(-g.normalized(), 0.25)
		dir = dir.rotated(sin(step * 0.22 + index * 1.9) * 0.09 + rng.randf_range(-0.05, 0.05)).normalized()
		p += dir * 0.25
		pts.append(p)
		if _range_h(p.x, p.y) < 0.4 or p.y > RANGE_NEAR_Z:
			break
	if pts.size() < 4:
		return
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var total := 0.0
	for i in range(pts.size() - 1):
		total += pts[i].distance_to(pts[i + 1])
	var acc := 0.0
	var rows: Array = []
	for i in range(pts.size()):
		if i > 0:
			acc += pts[i].distance_to(pts[i - 1])
		var d := (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
		var perp := Vector2(-d.y, d.x)
		var w := lerpf(0.22, 0.75, acc / total) * (0.8 + 0.3 * sin(acc * 1.3 + index))
		var l := pts[i] + perp * w * 0.5
		var r := pts[i] - perp * w * 0.5
		rows.append([Vector3(l.x, _range_h(l.x, l.y) + 0.06, l.y), Vector3(r.x, _range_h(r.x, r.y) + 0.06, r.y), acc])
	for i in range(rows.size() - 1):
		var a: Array = rows[i]
		var b: Array = rows[i + 1]
		for v: Array in [[a[0], 0.0, a[2]], [b[0], 0.0, b[2]], [a[1], 1.0, a[2]], [a[1], 1.0, a[2]], [b[0], 0.0, b[2]], [b[1], 1.0, b[2]]]:
			verts.append(v[0])
			uvs.append(Vector2(v[1], v[2]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := ShaderMaterial.new()
	mat.shader = Volcano3D.lava_shader()
	mat.set_shader_parameter("flow_length", total)
	mat.set_shader_parameter("progress", 1.0)
	mat.set_shader_parameter("heat_front", 1.0)
	mat.set_shader_parameter("heat", 1.0)
	mat.set_shader_parameter("energy", 2.0)
	var mi := MeshInstance3D.new()
	mi.name = "LavaChannel_%d" % index
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(mi)


func _build_forest() -> void:
	var xforms: Array[Transform3D] = []
	var broad: Array[Transform3D] = []
	for i in range(420):
		var x := _rng.randf_range(-12.0, 13.0)
		var z := _rng.randf_range(-15.0, 1.5)
		# Keep the stage clear: the keep, the squad, and the sight line.
		if x > -2.4 and x < 3.6 and z > -3.4:
			continue
		if absf(x - 1.0) < 1.6 and z > -9.0 and z < -3.4 and _rng.randf() < 0.7:
			continue
		var s := _rng.randf_range(0.8, 1.5) * (1.0 + maxf(0.0, -z - 6.0) * 0.04)
		var xf := Transform3D(Basis.from_euler(Vector3(0, _rng.randf() * TAU, 0)).scaled(Vector3.ONE * s),
			Vector3(x, _ground(x, z) - 0.02, z))
		if _rng.randf() < 0.6:
			xforms.append(xf)
		else:
			broad.append(xf)
	if Foliage3D.has_mesh("foliage_pine_tall"):
		_root.add_child(Foliage3D.multimesh(Foliage3D.mesh("foliage_pine_tall"), xforms))
	if Foliage3D.has_mesh("foliage_pine_broad"):
		_root.add_child(Foliage3D.multimesh(Foliage3D.mesh("foliage_pine_broad"), broad))


func _place(node: Node3D, x: float, z: float, yaw_deg: float, scale_mult: float = 1.0) -> void:
	node.position = Vector3(x, _ground(x, z), z)
	node.rotation_degrees.y = yaw_deg
	node.scale = Vector3.ONE * scale_mult


func _structure(key: String, team: int, x: float, z: float, yaw: float, s: float = 1.0) -> Node3D:
	var made := StructureModelLoader.instantiate(key, team)
	if made.is_empty():
		return null
	var root: Node3D = made["root"]
	_root.add_child(root)
	_place(root, x, z, yaw, s)
	return root


func _build_bases() -> void:
	_structure("building_player", GameManager.Team.PLAYER, -1.25, -1.2, 18.0, 1.1)
	_structure("tower", GameManager.Team.PLAYER, 1.9, -1.9, -10.0, 1.15)
	_structure("building_enemy", GameManager.Team.ENEMY, 2.4, -9.0, -160.0, 1.1)
	_structure("tower", GameManager.Team.ENEMY, 0.4, -8.0, 0.0, 1.0)
	for spot in [Vector2(0.55, -0.35), Vector2(2.7, -0.9), Vector2(-2.3, 0.2)]:
		var lantern := _structure("lantern_surface", GameManager.Team.PLAYER, spot.x, spot.y, 0.0, 1.0)
		if lantern == null:
			continue
		var light := OmniLight3D.new()
		light.light_color = Color("#FFB45C")
		light.light_energy = 1.6
		light.omni_range = 2.4
		light.position = Vector3(spot.x, _ground(spot.x, spot.y) + 0.38, spot.y)
		_root.add_child(light)
		_lantern_lights.append(light)
	var mine := _structure("mine_entry", GameManager.Team.PLAYER, -2.6, -2.4, 30.0, 1.0)
	if mine != null:
		var light := OmniLight3D.new()
		light.light_color = Color("#FFB45C")
		light.light_energy = 1.2
		light.omni_range = 1.6
		light.position = mine.position + Vector3(0.2, 0.3, 0.3)
		_root.add_child(light)
		_lantern_lights.append(light)


func _unit(kind: String, team: int, x: float, z: float, yaw: float) -> Node3D:
	var made := UnitModelLoader.instantiate("unit_" + kind, team)
	if made.is_empty():
		return null
	var root: Node3D = made["root"]
	_root.add_child(root)
	_place(root, x, z, yaw, 1.45)
	# No faction is picked on the title screen: hide the faction badges.
	for badge in root.find_children("Faction*", "Node3D", true, false):
		(badge as Node3D).visible = false
	var anim: AnimationPlayer = made.get("animation_player")
	if anim != null and anim.has_animation(UnitAnimationClips.IDLE):
		anim.play(UnitAnimationClips.IDLE)
		anim.seek(_rng.randf() * 1.0, true)
		_animators.append(anim)
	return root


func _build_squad() -> void:
	var P := GameManager.Team.PLAYER
	_unit("swordsman", P, 0.55, 0.55, -20.0)
	_unit("swordsman", P, 1.05, 0.3, -35.0)
	_unit("archer", P, 0.1, 0.15, -10.0)
	_unit("wizard", P, 1.55, 0.7, -40.0)
	_unit("miner", P, -0.55, 0.65, 25.0)
	_unit("engineer", P, 2.25, -0.35, -60.0)
	var E := GameManager.Team.ENEMY
	_unit("swordsman", E, 1.6, -6.6, 170.0)
	_unit("archer", E, 2.2, -6.9, 160.0)


func _build_flyers() -> void:
	# The dragon circles the volcano's plume, well clear of the title column.
	_add_flyer("dragon", GameManager.Team.PLAYER, VOLCANO_CENTER + Vector3(3.2, VOLCANO_HEIGHT * 0.7, 2.0),
		Vector2(3.6, 2.6), 0.2, 0.9, 4.5, 0.5, 3.3)
	_add_flyer("pigeon", GameManager.Team.PLAYER, Vector3(0.6, 1.25, -0.8), Vector2(1.6, 1.0), 0.55, 2.0, 14.0, 0.8, 1.9)


func _add_flyer(kind: String, team: int, center: Vector3, radius: Vector2, speed: float, phase: float,
		flap: float, flap_amp: float, s: float) -> void:
	var made := UnitModelLoader.instantiate("unit_" + kind, team, false)
	if made.is_empty():
		return
	var node: Node3D = made["root"]
	node.scale = Vector3.ONE * s
	_root.add_child(node)
	var wings: Array = []
	var pivots: Dictionary = made["pivots"]
	if pivots.has(&"WingL"):
		wings.append([pivots[&"WingL"], 1.0])
	if pivots.has(&"WingR"):
		wings.append([pivots[&"WingR"], -1.0])
	_flyers.append({"node": node, "center": center, "radius": radius, "speed": speed, "phase": phase,
		"flap": flap, "flap_amp": flap_amp, "wings": wings})


func _build_snow() -> void:
	var snow := GPUParticles3D.new()
	snow.amount = 900 if not PlatformInfo.is_low_power() else 450
	snow.lifetime = 7.0
	snow.preprocess = 7.0
	var quad := QuadMesh.new()
	quad.size = Vector2(0.03, 0.03)
	quad.material = FxKit3D.particle_material(FxKit3D.soft_texture(), false)
	snow.draw_pass_1 = quad
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(7.0, 0.5, 6.0)
	pm.direction = Vector3(0.3, -1.0, 0.1)
	pm.spread = 15.0
	pm.gravity = Vector3(0.15, -0.35, 0.0)
	pm.initial_velocity_min = 0.25
	pm.initial_velocity_max = 0.6
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.35
	pm.scale_min = 0.6
	pm.scale_max = 1.6
	pm.color = Color(0.92, 0.95, 1.0, 0.85)
	snow.process_material = pm
	snow.position = Vector3(0.6, 3.6, -1.5)
	snow.visibility_aabb = AABB(Vector3(-10, -6, -10), Vector3(20, 12, 20))
	snow.emitting = true
	_root.add_child(snow)
