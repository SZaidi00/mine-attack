## Shared 3D effect building blocks: soft billboard textures, additive fire /
## smoke / spark particle systems, and glow sprites. Used by the volcano event
## proxies (meteors, impacts, burning ground) and the combat feedback layer
## (muzzle flashes, hit sparks, spell bursts). Presentation only; every
## builder returns a fresh node the caller owns.
##
## All particle systems are GPUParticles3D with billboard quads — supported by
## both forward_plus and gl_compatibility — and scale their counts through
## ArtStyle3D.particle_mult() so Potato stays cheap.
class_name FxKit3D
extends RefCounted

static var _soft_tex: Texture2D
static var _flame_tex: Texture2D
static var _smoke_tex: Texture2D
static var _materials: Dictionary = {}


## Radial soft dot (white, alpha falloff) for sparks/glows.
static func soft_texture() -> Texture2D:
	if _soft_tex != null:
		return _soft_tex
	_soft_tex = _radial_texture(64, 2.2)
	return _soft_tex


## Teardrop-ish flame lick: brighter base, tapering top.
static func flame_texture() -> Texture2D:
	if _flame_tex != null:
		return _flame_tex
	var n := 64
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in range(n):
		for x in range(n):
			var u: float = (x + 0.5) / n * 2.0 - 1.0
			var v: float = (y + 0.5) / n  # 0 top .. 1 bottom
			# Width narrows toward the top.
			var width: float = lerpf(0.18, 0.85, pow(v, 0.7))
			var dx: float = absf(u) / maxf(width, 0.01)
			var dy: float = absf(v - 0.62) / 0.62
			var d: float = sqrt(dx * dx + dy * dy * 0.8)
			var a: float = clampf(1.0 - d, 0.0, 1.0)
			a = a * a * (3.0 - 2.0 * a)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	_flame_tex = ImageTexture.create_from_image(img)
	return _flame_tex


## Lumpy puff for smoke/ash/dust: soft dot with low-frequency noise.
static func smoke_texture() -> Texture2D:
	if _smoke_tex != null:
		return _smoke_tex
	var n := 64
	var noise := FastNoiseLite.new()
	noise.seed = 913
	noise.frequency = 0.09
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in range(n):
		for x in range(n):
			var d: float = Vector2((x + 0.5) / n - 0.5, (y + 0.5) / n - 0.5).length() * 2.0
			var falloff: float = clampf(1.0 - d, 0.0, 1.0)
			var nz: float = noise.get_noise_2d(x, y) * 0.5 + 0.5
			var a: float = clampf(falloff * (0.55 + 0.9 * nz) - 0.08, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a * a * 1.2))
	_smoke_tex = ImageTexture.create_from_image(img)
	return _smoke_tex


static func _radial_texture(n: int, power: float) -> Texture2D:
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in range(n):
		for x in range(n):
			var d: float = Vector2((x + 0.5) / n - 0.5, (y + 0.5) / n - 0.5).length() * 2.0
			var a: float = pow(clampf(1.0 - d, 0.0, 1.0), power)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)


## Billboard particle material. additive = glowing fire/sparks; otherwise
## alpha-blended (smoke, dust). Vertex color carries the particle color ramp.
static func particle_material(tex: Texture2D, additive: bool, emission_energy: float = 0.0) -> StandardMaterial3D:
	var key := "%d|%s|%f" % [tex.get_instance_id(), additive, emission_energy]
	if _materials.has(key):
		return _materials[key]
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = tex
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.disable_receive_shadows = true
	if emission_energy > 0.0:
		# Push additive fire above the bloom threshold on Standard+.
		mat.albedo_color = Color(emission_energy, emission_energy, emission_energy, 1.0)
	_materials[key] = mat
	return mat


## Glow sprite (always faces the camera), e.g. a fireball halo or muzzle flash.
static func glow_sprite(size: float, color: Color, energy: float = 2.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	mi.mesh = quad
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.albedo_texture = soft_texture()
	mat.albedo_color = Color(color.r * energy, color.g * energy, color.b * energy, color.a)
	mat.disable_receive_shadows = true
	mi.set_material_override(mat)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


static func gradient(stops: Array) -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array()
	g.colors = PackedColorArray()
	for s in stops:
		g.add_point(s[0], s[1])
	var tex := GradientTexture1D.new()
	tex.gradient = g
	return tex


static func curve(points: Array) -> CurveTexture:
	var c := Curve.new()
	for p in points:
		c.add_point(Vector2(p[0], p[1]))
	var tex := CurveTexture.new()
	tex.curve = c
	return tex


## White-hot -> orange -> deep red -> transparent: the fire ramp.
static func fire_ramp(alpha: float = 1.0) -> GradientTexture1D:
	return gradient([
		[0.0, Color(1.0, 0.95, 0.75, 0.0)],
		[0.08, Color(1.0, 0.86, 0.45, alpha)],
		[0.35, Color(1.0, 0.48, 0.1, alpha * 0.9)],
		[0.7, Color(0.75, 0.16, 0.04, alpha * 0.55)],
		[1.0, Color(0.2, 0.05, 0.02, 0.0)],
	])


static func smoke_ramp(tone: float = 0.12, alpha: float = 0.6) -> GradientTexture1D:
	return gradient([
		[0.0, Color(tone * 1.6, tone * 1.2, tone, 0.0)],
		[0.15, Color(tone * 1.4, tone * 1.1, tone, alpha)],
		[0.7, Color(tone, tone, tone * 1.05, alpha * 0.6)],
		[1.0, Color(tone, tone, tone * 1.1, 0.0)],
	])


static func _counted(base: int) -> int:
	return maxi(2, int(round(base * ArtStyle3D.particle_mult())))


static func _particles(name_: String, amount: int, lifetime: float, tex: Texture2D, additive: bool,
		quad_size: float, energy: float = 0.0) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = name_
	p.amount = _counted(amount)
	p.lifetime = lifetime
	p.emitting = false
	var quad := QuadMesh.new()
	quad.size = Vector2(quad_size, quad_size)
	quad.material = particle_material(tex, additive, energy)
	p.draw_pass_1 = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-4, -2, -4), Vector3(8, 8, 8))
	return p


## Continuous flame column: licks rising from a disc of `radius`.
static func make_flames(radius: float, amount: int = 26, size: float = 0.22) -> GPUParticles3D:
	var p := _particles("Flames", amount, 0.85, flame_texture(), true, size, 1.6)
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_radius = radius
	pm.emission_ring_inner_radius = 0.0
	pm.emission_ring_height = 0.02
	pm.direction = Vector3.UP
	pm.spread = 12.0
	pm.gravity = Vector3(0.0, 0.9, 0.0)
	pm.initial_velocity_min = 0.25
	pm.initial_velocity_max = 0.6
	pm.scale_min = 0.6
	pm.scale_max = 1.3
	pm.scale_curve = curve([[0.0, 0.5], [0.3, 1.0], [1.0, 0.15]])
	pm.color_ramp = fire_ramp()
	pm.angle_min = -12.0
	pm.angle_max = 12.0
	p.process_material = pm
	return p


## Continuous rising smoke column (alpha-blended).
static func make_smoke(radius: float, amount: int = 10, size: float = 0.45, tone: float = 0.1,
		lifetime: float = 2.6) -> GPUParticles3D:
	var p := _particles("Smoke", amount, lifetime, smoke_texture(), false, size)
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = radius
	pm.direction = Vector3(0.15, 1.0, -0.1)
	pm.spread = 18.0
	pm.gravity = Vector3(0.12, 0.25, 0.0)
	pm.initial_velocity_min = 0.25
	pm.initial_velocity_max = 0.5
	pm.scale_min = 0.6
	pm.scale_max = 1.1
	pm.scale_curve = curve([[0.0, 0.35], [1.0, 1.6]])
	pm.angle_min = 0.0
	pm.angle_max = 360.0
	pm.angular_velocity_min = -20.0
	pm.angular_velocity_max = 20.0
	pm.color_ramp = smoke_ramp(tone)
	p.process_material = pm
	return p


## Rising embers/sparks (continuous).
static func make_embers(radius: float, amount: int = 14, size: float = 0.05) -> GPUParticles3D:
	var p := _particles("Embers", amount, 1.4, soft_texture(), true, size, 2.4)
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = radius
	pm.direction = Vector3.UP
	pm.spread = 30.0
	pm.gravity = Vector3(0.0, 0.4, 0.0)
	pm.initial_velocity_min = 0.4
	pm.initial_velocity_max = 1.0
	pm.turbulence_enabled = ArtStyle3D.detail_enabled()
	pm.turbulence_noise_strength = 0.6
	pm.turbulence_noise_scale = 2.0
	pm.scale_min = 0.5
	pm.scale_max = 1.2
	pm.color_ramp = gradient([
		[0.0, Color(1.0, 0.9, 0.5, 1.0)],
		[0.6, Color(1.0, 0.45, 0.1, 0.9)],
		[1.0, Color(0.6, 0.1, 0.02, 0.0)],
	])
	p.process_material = pm
	return p


## One-shot radial burst. Used for explosions and hit sparks: `speed` world
## units/s, `gravity` pulls debris down, `color_ramp` decides the look.
static func make_burst(name_: String, amount: int, lifetime: float, size: float, speed: float,
		gravity: float, ramp: GradientTexture1D, additive: bool, tex: Texture2D = null,
		spread: float = 180.0, energy: float = 0.0) -> GPUParticles3D:
	var p := _particles(name_, amount, lifetime, tex if tex != null else soft_texture(), additive, size, energy)
	p.one_shot = true
	p.explosiveness = 0.92
	p.local_coords = false
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = size * 0.5
	pm.direction = Vector3.UP
	pm.spread = spread
	pm.gravity = Vector3(0.0, -gravity, 0.0)
	pm.initial_velocity_min = speed * 0.45
	pm.initial_velocity_max = speed
	pm.damping_min = speed * 0.4
	pm.damping_max = speed * 0.9
	pm.scale_min = 0.5
	pm.scale_max = 1.2
	pm.scale_curve = curve([[0.0, 1.0], [1.0, 0.25]]) if additive else curve([[0.0, 0.5], [1.0, 1.5]])
	pm.angle_min = 0.0
	pm.angle_max = 360.0
	pm.color_ramp = ramp
	p.process_material = pm
	return p


## Fire+smoke trail emitted in world space behind a moving parent.
static func make_trail(amount: int, lifetime: float, size: float, ramp: GradientTexture1D,
		additive: bool, tex: Texture2D = null, energy: float = 0.0) -> GPUParticles3D:
	var p := _particles("Trail", amount, lifetime, tex if tex != null else soft_texture(), additive, size, energy)
	p.local_coords = false
	p.fixed_fps = 0
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = size * 0.25
	pm.direction = Vector3.UP
	pm.spread = 180.0
	pm.gravity = Vector3(0.0, 0.15, 0.0)
	pm.initial_velocity_min = 0.0
	pm.initial_velocity_max = 0.12
	pm.scale_min = 0.7
	pm.scale_max = 1.1
	pm.scale_curve = curve([[0.0, 1.0], [1.0, 0.2]]) if additive else curve([[0.0, 0.6], [1.0, 1.8]])
	pm.angle_min = 0.0
	pm.angle_max = 360.0
	pm.color_ramp = ramp
	p.process_material = pm
	return p


## Point light for warm event sources; null on Potato (no dynamic lights).
static func make_light(color: Color, energy: float, range_: float) -> OmniLight3D:
	if ArtStyle3D.quality == ArtStyle3D.Quality.POTATO:
		return null
	var light := OmniLight3D.new()
	light.light_color = color
	light.light_energy = energy
	light.omni_range = range_
	light.omni_attenuation = 1.6
	light.shadow_enabled = false
	return light


## Restart a one-shot burst from the start (pooled emitters).
static func fire_burst(p: GPUParticles3D) -> void:
	if p == null:
		return
	p.emitting = false
	p.restart()
	p.emitting = true
