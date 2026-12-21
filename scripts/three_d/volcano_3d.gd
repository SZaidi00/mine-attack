## The backdrop volcano's living parts: crater glow + light, a steam/ash
## plume, the eruption's lava fountain, and lava channels that pour down the
## cone into a lava field on the foothills behind the board.
##
## Timeline (WeatherManager-driven, presentation only):
##  * quiet   — a dull crater glow and a thin steam wisp.
##  * warning — the crater brightens and pulses, the plume thickens.
##  * erupting — fountain + ash column; the lava front runs down the channels
##    (FLOW_FILL_TIME) and the lava field spreads at their feet. A later
##    eruption refills the already-cut channels with fresh hot lava.
##  * after   — the flows cool over COOL_TIME into dark crust with a faint
##    residual glow; they stay as scars on the mountain.
## Event meteors launch from crater_global() (EventProxies3D).
class_name Volcano3D
extends Node3D

const FLOW_FILL_TIME: float = 22.0
const COOL_TIME: float = 45.0
const RESIDUAL_HEAT: float = 0.07
const FLOW_STEP: float = 0.1
## Flow launch angles (radians in the x/z plane; +z faces the board).
const FLOW_ANGLES: Array[float] = [0.95, 1.85, 2.7, 0.3]
const FLOW_HEAT_ENERGY: float = 1.7

var flow_progress: float = 0.0
var heat: float = 0.0
var heat_front: float = 0.0
## One entry per flow: {points: PackedVector3Array, length: float, end: Vector3}.
var flow_log: Array[Dictionary] = []

var _backdrop: Backdrop3D
var _crater: Vector3
var _flows: Array[MeshInstance3D] = []
var _pools: Array[MeshInstance3D] = []
var _flow_materials: Array[ShaderMaterial] = []
var _pool_materials: Array[ShaderMaterial] = []
var _crater_mat: StandardMaterial3D
var _crater_glow: MeshInstance3D
var _crater_light: OmniLight3D
var _pool_lights: Array[OmniLight3D] = []
var _steam: GPUParticles3D
var _ash: GPUParticles3D
var _fountain: GPUParticles3D
var _launch_burst: GPUParticles3D
var _pool_steam: Array[GPUParticles3D] = []
var _crater_level: float = 0.18
var _pulse_t: float = 0.0
var _was_active: bool = false


func build(backdrop: Backdrop3D) -> void:
	_backdrop = backdrop
	add_to_group("volcano_3d")
	for child in get_children():
		child.free()
	_flows.clear()
	_pools.clear()
	_flow_materials.clear()
	_pool_materials.clear()
	_pool_lights.clear()
	_pool_steam.clear()
	flow_log.clear()
	_crater = backdrop.volcano_crater()
	_build_crater()
	_build_plume()
	for i in range(FLOW_ANGLES.size()):
		_build_flow(i, FLOW_ANGLES[i])
	_apply_uniforms()


## Crater floor in world space (the eruption's meteors launch from here).
func crater_global() -> Vector3:
	return to_global(_crater)


func apply_quality() -> void:
	var detail := ArtStyle3D.detail_enabled()
	for p in [_steam, _ash, _fountain, _launch_burst]:
		if p != null:
			p.visible = detail
	for p in _pool_steam:
		p.visible = detail


## A flash + spray of lava bombs at the crater: one per event meteor launch.
func launch_flash() -> void:
	_pulse_t = 0.35
	if _launch_burst != null and _launch_burst.visible:
		FxKit3D.fire_burst(_launch_burst)


func _process(delta: float) -> void:
	advance(delta, WeatherManager.is_volcano_active(), WeatherManager.is_volcano_warning())


## Steps the eruption timeline. Public so tests can drive it without waiting.
func advance(delta: float, active: bool, warning: bool) -> void:
	if active and not _was_active:
		# A new eruption refills the channels from the crater if they cooled.
		if heat < 0.35:
			heat_front = 0.0
	_was_active = active
	var target_level := 0.18
	if active:
		target_level = 1.0
		flow_progress = minf(1.0, flow_progress + delta / FLOW_FILL_TIME)
		heat_front = minf(1.0, heat_front + delta / FLOW_FILL_TIME)
		heat = move_toward(heat, 1.0, delta * 0.8)
	else:
		if warning:
			target_level = 0.65
		heat = move_toward(heat, RESIDUAL_HEAT if flow_progress > 0.0 else 0.0, delta / COOL_TIME)
	_crater_level = move_toward(_crater_level, target_level, delta * 0.5)
	_pulse_t = maxf(0.0, _pulse_t - delta)
	var pulse := 0.85 + 0.15 * sin(Time.get_ticks_msec() * 0.006)
	if warning and not active:
		pulse = 0.7 + 0.3 * sin(Time.get_ticks_msec() * 0.012)
	var flash := _pulse_t / 0.35
	if _crater_mat != null:
		_crater_mat.emission_energy_multiplier = (0.6 + 3.4 * _crater_level) * pulse + flash * 3.0
	if _crater_light != null:
		_crater_light.light_energy = (0.3 + 3.2 * _crater_level) * pulse + flash * 4.0
	if _steam != null:
		_steam.emitting = not active
	if _ash != null:
		_ash.emitting = active or warning
	if _fountain != null:
		_fountain.emitting = active
	for i in range(_pool_lights.size()):
		var light := _pool_lights[i]
		if light != null:
			light.light_energy = 2.2 * heat * _pool_reveal() * pulse
	for p in _pool_steam:
		p.emitting = heat > 0.2 and _pool_reveal() > 0.3
	_apply_uniforms()


func is_erupting_flow() -> bool:
	return heat > 0.5 and flow_progress > 0.0


func _pool_reveal() -> float:
	return clampf((flow_progress - 0.78) / 0.22, 0.0, 1.0)


func _apply_uniforms() -> void:
	for mat in _flow_materials:
		mat.set_shader_parameter("progress", flow_progress)
		mat.set_shader_parameter("heat_front", heat_front)
		mat.set_shader_parameter("heat", heat)
	var pool_heat := heat * smoothstep(0.85, 1.0, heat_front)
	for mat in _pool_materials:
		mat.set_shader_parameter("progress", _pool_reveal())
		mat.set_shader_parameter("heat_front", 1.0)
		mat.set_shader_parameter("heat", pool_heat)
	for i in range(_flows.size()):
		_flows[i].visible = flow_progress > 0.0
	for pool in _pools:
		pool.visible = _pool_reveal() > 0.0


# ─── Crater + plume ───

func _build_crater() -> void:
	_crater_glow = MeshInstance3D.new()
	_crater_glow.name = "CraterGlow"
	var disc := CylinderMesh.new()
	disc.top_radius = Backdrop3D.CRATER_RADIUS * 0.95
	disc.bottom_radius = Backdrop3D.CRATER_RADIUS * 0.7
	disc.height = 0.08
	disc.radial_segments = 18
	disc.rings = 1
	_crater_glow.mesh = disc
	_crater_glow.position = _crater + Vector3(0.0, 0.03, 0.0)
	_crater_mat = StandardMaterial3D.new()
	_crater_mat.albedo_color = Color(0.5, 0.12, 0.03)
	_crater_mat.emission_enabled = true
	_crater_mat.emission = Color(1.0, 0.38, 0.08)
	_crater_mat.emission_energy_multiplier = 1.0
	_crater_glow.set_material_override(_crater_mat)
	_crater_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_crater_glow)
	var halo := FxKit3D.glow_sprite(2.2, Color(1.0, 0.42, 0.1, 0.55), 1.6)
	halo.name = "CraterHalo"
	halo.position = _crater + Vector3(0.0, 0.35, 0.0)
	add_child(halo)
	_crater_light = FxKit3D.make_light(Color(1.0, 0.45, 0.15), 1.0, 7.0)
	if _crater_light != null:
		_crater_light.name = "CraterLight"
		_crater_light.position = _crater + Vector3(0.0, 0.7, 0.4)
		add_child(_crater_light)


func _build_plume() -> void:
	var big_aabb := AABB(Vector3(-6, -3, -6), Vector3(12, 16, 12))
	_steam = FxKit3D.make_smoke(0.35, 14, 1.1, 0.55, 5.0)
	_steam.name = "Steam"
	_steam.position = _crater + Vector3(0.0, 0.2, 0.0)
	_steam.visibility_aabb = big_aabb
	(_steam.process_material as ParticleProcessMaterial).initial_velocity_min = 0.35
	(_steam.process_material as ParticleProcessMaterial).initial_velocity_max = 0.7
	_steam.emitting = true
	add_child(_steam)
	_ash = FxKit3D.make_smoke(0.55, 34, 2.4, 0.07, 7.0)
	_ash.name = "AshColumn"
	_ash.position = _crater + Vector3(0.0, 0.3, 0.0)
	_ash.visibility_aabb = big_aabb
	var ash_pm := _ash.process_material as ParticleProcessMaterial
	ash_pm.initial_velocity_min = 1.1
	ash_pm.initial_velocity_max = 1.9
	ash_pm.gravity = Vector3(0.35, 0.12, 0.0)
	ash_pm.scale_curve = FxKit3D.curve([[0.0, 0.3], [1.0, 2.4]])
	add_child(_ash)
	# Lava fountain: bright bombs thrown up and raining back on the cone.
	_fountain = FxKit3D._particles("Fountain", 70, 2.0, FxKit3D.soft_texture(), true, 0.16, 3.0)
	_fountain.local_coords = false
	_fountain.visibility_aabb = big_aabb
	var fpm := ParticleProcessMaterial.new()
	fpm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	fpm.emission_sphere_radius = Backdrop3D.CRATER_RADIUS * 0.6
	fpm.direction = Vector3.UP
	fpm.spread = 24.0
	fpm.gravity = Vector3(0.0, -3.2, 0.0)
	fpm.initial_velocity_min = 2.4
	fpm.initial_velocity_max = 4.4
	fpm.scale_min = 0.5
	fpm.scale_max = 1.4
	fpm.scale_curve = FxKit3D.curve([[0.0, 1.0], [1.0, 0.4]])
	fpm.color_ramp = FxKit3D.gradient([
		[0.0, Color(1.0, 0.95, 0.6, 1.0)],
		[0.35, Color(1.0, 0.5, 0.12, 1.0)],
		[1.0, Color(0.5, 0.08, 0.02, 0.0)],
	])
	_fountain.process_material = fpm
	_fountain.position = _crater + Vector3(0.0, 0.1, 0.0)
	add_child(_fountain)
	_launch_burst = FxKit3D.make_burst("LaunchBurst", 40, 1.6, 0.22, 5.0, 3.0,
		FxKit3D.fire_ramp(), true, FxKit3D.soft_texture(), 35.0, 3.0)
	_launch_burst.visibility_aabb = big_aabb
	_launch_burst.position = _crater + Vector3(0.0, 0.15, 0.0)
	add_child(_launch_burst)


# ─── Lava channels + field ───

func _build_flow(index: int, angle: float) -> void:
	var center := _backdrop.volcano_center()
	var rear_z := _backdrop.volcano_center().z + Backdrop3D.VOLCANO_BACK
	var rng := RandomNumberGenerator.new()
	rng.seed = 9011 + index * 131
	var p := Vector2(center.x, center.z) + Vector2(cos(angle), sin(angle)) * Backdrop3D.CRATER_RADIUS * 1.1
	var dir := Vector2(cos(angle), sin(angle))
	var pts: Array[Vector2] = [p]
	var e := 0.06
	for step in range(260):
		var gx := _backdrop.height_at(p.x + e, p.y) - _backdrop.height_at(p.x - e, p.y)
		var gz := _backdrop.height_at(p.x, p.y + e) - _backdrop.height_at(p.x, p.y - e)
		var down := -Vector2(gx, gz)
		if down.length() > 0.0001:
			dir = dir.lerp(down.normalized(), 0.3)
		# Meander: lava snakes around the gullies instead of running straight.
		dir = dir.rotated(sin(step * 0.21 + index * 1.7) * 0.22 + rng.randf_range(-0.1, 0.1))
		dir += Vector2(0.0, 0.08)
		dir = dir.normalized()
		p += dir * FLOW_STEP
		pts.append(p)
		if p.y > rear_z - 0.9:
			break
		if _backdrop.height_at(p.x, p.y) - Backdrop3D.GROUND_Y < 0.04 and step > 12:
			break
	if pts.size() < 6:
		return
	# Ribbon mesh conforming to the slope.
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var norms := PackedVector3Array()
	var total := 0.0
	for i in range(pts.size() - 1):
		total += pts[i].distance_to(pts[i + 1])
	var acc := 0.0
	var line := PackedVector3Array()
	for i in range(pts.size()):
		if i > 0:
			acc += pts[i].distance_to(pts[i - 1])
		var a := pts[maxi(i - 1, 0)]
		var b := pts[mini(i + 1, pts.size() - 1)]
		var d := (b - a).normalized()
		var perp := Vector2(-d.y, d.x)
		var u := acc / total
		var width := lerpf(0.2, 0.62, smoothstep(0.0, 1.0, u)) * (0.8 + 0.35 * sin(acc * 2.3 + index))
		var l := pts[i] + perp * width * 0.5
		var r := pts[i] - perp * width * 0.5
		var lv := Vector3(l.x, _backdrop.height_at(l.x, l.y) + 0.035, l.y)
		var rv := Vector3(r.x, _backdrop.height_at(r.x, r.y) + 0.035, r.y)
		line.append(Vector3(pts[i].x, _backdrop.height_at(pts[i].x, pts[i].y), pts[i].y))
		verts.append(lv)
		uvs.append(Vector2(0.0, acc))
		verts.append(rv)
		uvs.append(Vector2(1.0, acc))
	var tri_verts := PackedVector3Array()
	var tri_uvs := PackedVector2Array()
	for i in range(pts.size() - 1):
		var i0 := i * 2
		for k in [i0, i0 + 2, i0 + 1, i0 + 1, i0 + 2, i0 + 3]:
			tri_verts.append(verts[k])
			tri_uvs.append(uvs[k])
	for k in range(tri_verts.size()):
		norms.append(Vector3.UP)
	var mat := _make_lava_material(false, total)
	_flow_materials.append(mat)
	var flow := _mesh_from(tri_verts, tri_uvs, norms, mat, "LavaFlow_%d" % index)
	_flows.append(flow)
	var end := pts[pts.size() - 1]
	var end3 := Vector3(end.x, _backdrop.height_at(end.x, end.y), end.y)
	flow_log.append({"points": line, "length": total, "end": end3})
	_build_pool(index, end, rng)


func _build_pool(index: int, at: Vector2, rng: RandomNumberGenerator) -> void:
	var radius := rng.randf_range(0.8, 1.25)
	var segs := 28
	var rings := 4
	var shape: Array[float] = []
	for s in range(segs):
		shape.append(radius * (0.75 + 0.45 * (0.5 + 0.5 * sin(s * 0.9 + index * 2.1)) * rng.randf_range(0.8, 1.1)))
	var tri_verts := PackedVector3Array()
	var tri_uvs := PackedVector2Array()
	var norms := PackedVector3Array()
	# Pools spread mostly sideways and forward from the channel mouth.
	var squash := Vector2(1.35, 0.8)
	var rim := func(s: int, ring: int) -> Array:
		var k := float(ring) / float(rings)
		var ang := TAU * float(s % segs) / float(segs)
		var r := shape[s % segs] * k
		var q := at + Vector2(cos(ang) * squash.x, sin(ang) * squash.y) * r + Vector2(0.0, 0.25 * k)
		return [Vector3(q.x, _backdrop.height_at(q.x, q.y) + 0.04, q.y), Vector2(float(s) / segs, k)]
	for ring in range(rings):
		for s in range(segs):
			var a: Array = rim.call(s, ring)
			var b: Array = rim.call(s + 1, ring)
			var c: Array = rim.call(s + 1, ring + 1)
			var d: Array = rim.call(s, ring + 1)
			for v: Array in [a, c, b, a, d, c]:
				tri_verts.append(v[0])
				tri_uvs.append(v[1])
				norms.append(Vector3.UP)
	var mat := _make_lava_material(true, 1.0)
	_pool_materials.append(mat)
	var pool := _mesh_from(tri_verts, tri_uvs, norms, mat, "LavaField_%d" % index)
	_pools.append(pool)
	var center := Vector3(at.x, _backdrop.height_at(at.x, at.y) + 0.3, at.y + 0.2)
	var light := FxKit3D.make_light(Color(1.0, 0.42, 0.12), 0.0, 3.2)
	if light != null:
		light.name = "LavaFieldLight_%d" % index
		light.position = center
		add_child(light)
	_pool_lights.append(light)
	var steam := FxKit3D.make_smoke(radius * 0.7, 10, 0.9, 0.35, 4.0)
	steam.name = "LavaSteam_%d" % index
	steam.position = center
	steam.visibility_aabb = AABB(Vector3(-4, -2, -4), Vector3(8, 10, 8))
	add_child(steam)
	_pool_steam.append(steam)


func _mesh_from(verts: PackedVector3Array, uvs: PackedVector2Array, norms: PackedVector3Array,
		mat: Material, label: String) -> MeshInstance3D:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.name = label
	node.mesh = mesh
	node.set_material_override(mat)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visible = false
	add_child(node)
	return node


static var _shader: Shader


static func lava_shader() -> Shader:
	if _shader != null:
		return _shader
	_shader = Shader.new()
	_shader.code = """
shader_type spatial;
render_mode cull_disabled;

uniform float progress = 0.0;
uniform float heat_front = 0.0;
uniform float heat = 0.0;
uniform float flow_length = 1.0;
uniform bool pool = false;
uniform float energy = 3.2;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}
float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) { v += a * vnoise(p); p = p * 2.03 + 11.7; a *= 0.5; }
	return v;
}

void fragment() {
	float along = pool ? UV.y : UV.y / flow_length;
	float wobble = vnoise(vec2(UV.x * 4.0, UV.y * 5.0)) * 0.08;
	if (along > progress + wobble - 0.04) { discard; }
	vec2 fp = pool
		? vec2(UV.x * 9.0 + TIME * 0.02, UV.y * 2.5 - TIME * 0.06)
		: vec2(UV.x * 1.6, UV.y * 2.4 - TIME * 0.45);
	float n = fbm(fp * 1.6);
	float veins = fbm(fp * 3.7 + 7.3);
	float crust = smoothstep(0.4, 0.6, n);
	float cracks = 1.0 - smoothstep(0.0, 0.07, abs(veins - 0.5));
	float side = pool ? smoothstep(0.7, 1.0, UV.y) : abs(UV.x - 0.5) * 2.0;
	float cool_edge = smoothstep(0.55, 1.0, side);
	float hot_here = heat * (pool ? 1.0 : 1.0 - smoothstep(heat_front - 0.06, heat_front + 0.02, along));
	float front = pool ? 0.0 : (1.0 - smoothstep(0.0, 0.08, abs(along - min(progress, heat_front))));
	float molten = (1.0 - crust) * (1.0 - cool_edge * 0.85);
	float glow = clamp(molten + cracks * 0.7 * (1.0 - cool_edge) + front * 0.6, 0.0, 1.0) * hot_here;
	vec3 lava = mix(vec3(0.95, 0.2, 0.03), vec3(1.0, 0.6, 0.16), pow(1.0 - crust, 4.0));
	vec3 rock = vec3(0.06, 0.048, 0.045) + vec3(0.05, 0.035, 0.03) * veins;
	ALBEDO = mix(rock, lava * 0.45, glow);
	EMISSION = lava * glow * energy;
	ROUGHNESS = mix(0.92, 0.45, glow);
}
"""
	return _shader


func _make_lava_material(is_pool: bool, length: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = lava_shader()
	mat.set_shader_parameter("pool", is_pool)
	mat.set_shader_parameter("flow_length", maxf(length, 0.01))
	mat.set_shader_parameter("energy", FLOW_HEAT_ENERGY)
	return mat
