## 3D rework Phase 1 (roadmap/3d-rework/phase-1-selection-and-combat-feedback--k3.md §3),
## combat-feedback pass 2 (attack visuals).
##
## Mirrors the live 2D projectiles (scripts/units/projectile.gd, hidden with
## the rest of the sim's canvas layers) as 3D shots:
##   - Arrows: a modeled arrow (shaft, head, fletching) flying a shallow
##     ballistic arc, pitched along the arc, with a faint wind streak.
##   - Orbs (wizard fireballs, tinted Arcane tower missiles): a hot core in a
##     bloom halo trailing fire/sparks in the shot's color, with a point light.
##   - Flames (dragon breath): a bigger roiling fireball with a thick flame and
##     smoke trail.
## When a shot ends it bursts where it landed (arrow: snow/splinter puff;
## orb: tinted flash + sparks; flame: fire burst). Ranged units also get a
## cast flash at the muzzle, and melee hits get a slash arc + sparks
## (CombatFx entry points below, called from unit_combat.gd when the 3D shell
## is up). Same reconcile pattern as EntityProxies3D, per frame; nodes come
## from pools; everything honors fog (no feedback for combat the player
## cannot see).
extends Node3D
class_name ProjectileProxies3D

const PROJECTILE_SCRIPT: GDScript = preload("res://scripts/units/projectile.gd")

const ARROW_HEIGHT: float = 0.3
const ORB_HEIGHT: float = 0.35
const FLAME_HEIGHT: float = 0.55
const MAX_TRACERS: int = 64
const MAX_HIT_FX: int = 24
const HIT_FX_LIFETIME: float = 0.9
## Arrow arc apex as a fraction of the shot's ground length (capped).
const ARROW_ARC: float = 0.22
const ARROW_ARC_MAX: float = 0.55

const ORB_COLOR := Color(1.0, 0.6, 0.2)
const FLAME_COLOR := Color(1.0, 0.45, 0.1)
const POISON_COLOR := Color(0.45, 0.85, 0.15)
const SHELL_COLOR := Color(1.0, 0.62, 0.3)
## Steambot shells climb high.
const SHELL_ARC: float = 0.5
const SHELL_ARC_MAX: float = 1.8

## A dragon flame burst at a 3D point (radius in world units); TreeFire3D
## sets nearby trees alight (presentation only).
signal flame_landed(at: Vector3, radius: float)

enum _Kind { ARROW, ORB, FLAME, POISON, SHELL }
enum HitStyle { ARROW, ORB, FLAME, MELEE, CAST }

var _grid: GridWorld
var _underground_view := false
## Cached /root/Main/Projectiles container (resolved once; the shell-mounted
## sim lives for the whole match). Re-resolved if it ever goes away.
var _container: Node = null
var _active: Dictionary = {}  # projectile instance id -> MeshInstance3D
var _pending_release: Array = []  # reused buffer; no per-frame allocs
var _pools: Dictionary = {
	_Kind.ARROW: [],
	_Kind.ORB: [],
	_Kind.FLAME: [],
	_Kind.POISON: [],
	_Kind.SHELL: [],
}
var _hit_pool: Array[Node3D] = []
var _hit_parts: Dictionary = {}  # fx instance id -> parts Dictionary


func setup(grid: GridWorld) -> void:
	_grid = grid


func set_underground_view(underground: bool) -> void:
	_underground_view = underground


func _process(delta: float) -> void:
	if _container == null or not is_instance_valid(_container):
		_container = get_node_or_null("/root/Main/Projectiles")
	var seen := {}
	if _container != null and not _underground_view:
		for node in _container.get_children():
			# Burning-ground patches share the container; only real projectiles
			# (identified by their script) get tracers.
			if node.get_script() != PROJECTILE_SCRIPT:
				continue
			seen[node.get_instance_id()] = true
			var tracer: MeshInstance3D = _active.get(node.get_instance_id())
			if tracer == null:
				if _active.size() >= MAX_TRACERS:
					continue
				tracer = _acquire(_kind_of(node))
				_active[node.get_instance_id()] = tracer
			_sync_tracer(tracer, node)
	# Release tracers whose projectile died (or while the underground view is
	# up — surface combat is not visible from the mine). Collected first:
	# erasing during Dictionary iteration is unsafe (ordered-hash reorder).
	for id in _active:
		if not seen.has(id):
			_pending_release.append(id)
	for id in _pending_release:
		var tracer: MeshInstance3D = _active[id]
		# The shot landed (or fizzled): burst where it was last seen.
		if tracer.visible and not _underground_view:
			_spawn_landing(tracer)
		_release(tracer)
		_active.erase(id)
	_pending_release.clear()
	_update_hits(delta)


func _kind_of(proj: Node2D) -> int:
	if proj.get("is_dragon_flame") == true:
		return _Kind.POISON if proj.get("is_poison_breath") == true else _Kind.FLAME
	if proj.get("is_shell") == true:
		return _Kind.SHELL
	if proj.get("is_fireball") == true:
		return _Kind.ORB
	# Tinted arrows (Arcane tower magic missiles) read as colored orbs.
	if proj.get("tint") != Color.WHITE:
		return _Kind.ORB
	return _Kind.ARROW


func _acquire(kind: int) -> MeshInstance3D:
	var pool: Array = _pools[kind]
	var tracer: MeshInstance3D
	if not pool.is_empty():
		tracer = pool.pop_back()
		tracer.visible = true
	else:
		tracer = _build_tracer(kind)
		add_child(tracer)
	tracer.set_meta("fresh", true)
	return tracer


func _release(tracer: MeshInstance3D) -> void:
	tracer.visible = false
	var trail: GPUParticles3D = tracer.get_meta("trail") if tracer.has_meta("trail") else null
	if trail != null:
		trail.emitting = false
	_pools[int(tracer.get_meta("kind"))].append(tracer)


func _sync_tracer(tracer: MeshInstance3D, proj: Node2D) -> void:
	var kind := int(tracer.get_meta("kind"))
	var height := ARROW_HEIGHT
	if kind == _Kind.ORB:
		height = ORB_HEIGHT
	elif kind == _Kind.FLAME or kind == _Kind.POISON:
		height = FLAME_HEIGHT
	var pos2: Vector2 = proj.global_position
	var target: Vector2 = proj.get("target_position")
	if tracer.get_meta("fresh", false):
		tracer.set_meta("fresh", false)
		tracer.set_meta("start", pos2)
	var start: Vector2 = tracer.get_meta("start", pos2)
	var total: float = maxf(start.distance_to(target), 1.0)
	var progress: float = clampf(1.0 - pos2.distance_to(target) / total, 0.0, 1.0)
	var lift := 0.0
	var lift_next := 0.0
	if kind == _Kind.ARROW or kind == _Kind.SHELL:
		var shell: bool = kind == _Kind.SHELL
		var apex: float = minf(total * Presentation3D.WORLD_SCALE * (SHELL_ARC if shell else ARROW_ARC), SHELL_ARC_MAX if shell else ARROW_ARC_MAX)
		lift = apex * 4.0 * progress * (1.0 - progress)
		var p2: float = minf(progress + 0.04, 1.0)
		lift_next = apex * 4.0 * p2 * (1.0 - p2)
	var here := Presentation3D.to_3d(pos2, height + lift)
	tracer.global_position = here
	# Aim along the flight (arrows pitch with the arc). The bolt mesh is
	# elongated along -Z so look_at aims it tip-first.
	var dir2: Vector2 = (target - pos2)
	var ahead := Presentation3D.to_3d(pos2 + dir2.normalized() * total * 0.04, height + lift_next) \
		if dir2.length() > 0.5 else Presentation3D.to_3d(target, height)
	if not here.is_equal_approx(ahead) and absf((ahead - here).normalized().dot(Vector3.UP)) < 0.999:
		tracer.look_at(ahead, Vector3.UP)
	var trail: GPUParticles3D = tracer.get_meta("trail") if tracer.has_meta("trail") else null
	if trail != null and not trail.emitting:
		trail.restart()
		trail.emitting = true
	if kind == _Kind.FLAME or kind == _Kind.POISON:
		var s: float = 1.0 + 0.18 * sin(Time.get_ticks_msec() / 40.0 + float(proj.get_instance_id() % 100))
		tracer.scale = Vector3.ONE * s
	elif kind == _Kind.ORB:
		# Tint variants (Arcane missiles) recolor core, halo and trail from a
		# per-color cache; change-guarded so pooled shots only swap on change.
		var tint: Color = proj.get("tint")
		var color: Color = tint if tint != Color.WHITE else ORB_COLOR
		if tracer.get_meta("color", Color.BLACK) != color:
			tracer.set_meta("color", color)
			tracer.set_material_override(_tracer_material(_Kind.ORB, color, 2.2))
			var halo: MeshInstance3D = tracer.get_meta("halo")
			(halo.material_override as StandardMaterial3D).albedo_color = Color(color.r * 2.2, color.g * 2.2, color.b * 2.2, 0.85)
			if trail != null:
				((trail.process_material as ParticleProcessMaterial)).color_ramp = _orb_ramp(color)
			var light: OmniLight3D = tracer.get_meta("light") if tracer.has_meta("light") else null
			if light != null:
				light.light_color = color
	tracer.set_meta("last_target", target)
	tracer.set_meta("aoe", float(proj.get("aoe_radius")) if proj.get("aoe_radius") != null else 0.0)
	# Fog honesty: no tracers for combat the player cannot see.
	if _grid != null:
		tracer.visible = _grid.is_visible_to(GameManager.Team.PLAYER, pos2)


func _build_tracer(kind: int) -> MeshInstance3D:
	var tracer := MeshInstance3D.new()
	tracer.name = "ProjectileTracer"
	tracer.set_meta("kind", kind)
	tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	match kind:
		_Kind.ARROW:
			tracer.mesh = _arrow_mesh()
			var mat := StandardMaterial3D.new()
			mat.vertex_color_use_as_albedo = true
			mat.roughness = 0.8
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			tracer.set_material_override(mat)
			if ArtStyle3D.detail_enabled():
				var trail := FxKit3D.make_trail(14, 0.18, 0.05,
					FxKit3D.gradient([[0.0, Color(0.9, 0.95, 1.0, 0.55)], [1.0, Color(0.8, 0.88, 1.0, 0.0)]]),
					true, FxKit3D.soft_texture(), 1.0)
				tracer.add_child(trail)
				tracer.set_meta("trail", trail)
		_Kind.ORB:
			var orb := SphereMesh.new()
			orb.radius = 0.06
			orb.height = 0.12
			orb.radial_segments = 10
			orb.rings = 6
			tracer.mesh = orb
			tracer.set_material_override(_tracer_material(kind, ORB_COLOR, 2.2))
			tracer.set_meta("color", ORB_COLOR)
			var halo := FxKit3D.glow_sprite(0.34, Color(ORB_COLOR, 0.85), 2.2)
			tracer.add_child(halo)
			tracer.set_meta("halo", halo)
			if ArtStyle3D.detail_enabled():
				var trail := FxKit3D.make_trail(40, 0.32, 0.13, _orb_ramp(ORB_COLOR), true, FxKit3D.soft_texture(), 1.6)
				tracer.add_child(trail)
				tracer.set_meta("trail", trail)
			var light := FxKit3D.make_light(ORB_COLOR, 1.2, 1.4)
			if light != null:
				tracer.add_child(light)
				tracer.set_meta("light", light)
		_Kind.SHELL:
			var ball := SphereMesh.new()
			ball.radius = 0.06
			ball.height = 0.12
			ball.radial_segments = 10
			ball.rings = 6
			tracer.mesh = ball
			var iron := StandardMaterial3D.new()
			iron.albedo_color = Color("#2b3038")
			tracer.set_material_override(iron)
			if ArtStyle3D.detail_enabled():
				var trail := FxKit3D.make_trail(30, 0.5, 0.12,
					FxKit3D.gradient([[0.0, Color(0.75, 0.74, 0.72, 0.6)], [1.0, Color(0.6, 0.6, 0.62, 0.0)]]),
					false, FxKit3D.soft_texture(), 1.0)
				tracer.add_child(trail)
				tracer.set_meta("trail", trail)
		_:
			var flame := SphereMesh.new()
			flame.radius = 0.09
			flame.height = 0.18
			flame.radial_segments = 10
			flame.rings = 6
			tracer.mesh = flame
			var poison: bool = kind == _Kind.POISON
			var color: Color = POISON_COLOR if poison else FLAME_COLOR
			tracer.set_material_override(_tracer_material(kind, color, 1.6 if poison else 2.6))
			var halo := FxKit3D.glow_sprite(0.55, Color(POISON_COLOR if poison else Color(1.0, 0.5, 0.12), 0.9), 1.4 if poison else 2.4)
			tracer.add_child(halo)
			tracer.set_meta("halo", halo)
			if ArtStyle3D.detail_enabled():
				var trail := FxKit3D.make_trail(60, 0.45, 0.24, _orb_ramp(POISON_COLOR) if poison else FxKit3D.fire_ramp(), true,
					FxKit3D.soft_texture() if poison else FxKit3D.flame_texture(), 1.2 if poison else 1.8)
				tracer.add_child(trail)
				tracer.set_meta("trail", trail)
			var light := FxKit3D.make_light(color, 1.8, 1.8)
			if light != null:
				tracer.add_child(light)
				tracer.set_meta("light", light)
	return tracer


static var _arrow: ArrayMesh

## A small modeled arrow along -Z (tip first): dark wood shaft, steel head,
## pale fletching. Vertex-colored so one material serves every arrow.
static func _arrow_mesh() -> ArrayMesh:
	if _arrow != null:
		return _arrow
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shaft := Color(0.55, 0.42, 0.28)
	var head := Color(0.85, 0.88, 0.92)
	var fletch := Color(0.95, 0.95, 0.98)
	_box(st, Vector3(0.0, 0.0, 0.0), Vector3(0.012, 0.012, 0.2), shaft)
	# Head: a 4-sided point.
	var tip := Vector3(0.0, 0.0, -0.15)
	var hb := -0.1
	var w := 0.022
	var corners := [Vector3(w, 0, hb), Vector3(0, w, hb), Vector3(-w, 0, hb), Vector3(0, -w, hb)]
	for i in range(4):
		var a: Vector3 = corners[i]
		var b: Vector3 = corners[(i + 1) % 4]
		st.set_color(head)
		st.add_vertex(tip)
		st.add_vertex(a)
		st.add_vertex(b)
	# Fletching: two crossed vanes at the tail.
	for vane in [Vector3(1, 0, 0), Vector3(0, 1, 0)]:
		var v: Vector3 = vane * 0.026
		var z0 := 0.07
		var z1 := 0.11
		st.set_color(fletch)
		for quad in [[Vector3(0, 0, z0), v + Vector3(0, 0, z0 + 0.01), v + Vector3(0, 0, z1), Vector3(0, 0, z1)],
				[Vector3(0, 0, z0), -v + Vector3(0, 0, z0 + 0.01), -v + Vector3(0, 0, z1), Vector3(0, 0, z1)]]:
			st.add_vertex(quad[0]); st.add_vertex(quad[1]); st.add_vertex(quad[2])
			st.add_vertex(quad[0]); st.add_vertex(quad[2]); st.add_vertex(quad[3])
	_arrow = st.commit()
	return _arrow


static func _box(st: SurfaceTool, center: Vector3, size: Vector3, color: Color) -> void:
	var h := size * 0.5
	var c := [
		Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(-h.x, h.y, -h.z),
		Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z),
	]
	var faces := [[0, 1, 2, 3], [5, 4, 7, 6], [4, 0, 3, 7], [1, 5, 6, 2], [3, 2, 6, 7], [4, 5, 1, 0]]
	st.set_color(color)
	for f in faces:
		st.add_vertex(center + c[f[0]]); st.add_vertex(center + c[f[1]]); st.add_vertex(center + c[f[2]])
		st.add_vertex(center + c[f[0]]); st.add_vertex(center + c[f[2]]); st.add_vertex(center + c[f[3]])


static var _orb_ramps: Dictionary = {}


static func _orb_ramp(color: Color) -> GradientTexture1D:
	if _orb_ramps.has(color):
		return _orb_ramps[color]
	var hot := color.lerp(Color.WHITE, 0.55)
	var ramp := FxKit3D.gradient([
		[0.0, Color(hot, 0.0)], [0.1, Color(hot, 1.0)], [0.5, Color(color, 0.8)],
		[1.0, Color(color.darkened(0.5), 0.0)],
	])
	_orb_ramps[color] = ramp
	return ramp


## Unshaded + emissive so tracers pop against any lighting and bloom picks
## them up on Fancy. Cached per kind; orb tint variants (Arcane missiles) get
## their own per-color cache slots so pooled tracers only swap materials.
static var _tracer_mats: Dictionary = {}


static func _tracer_material(kind: int, color: Color, energy: float) -> StandardMaterial3D:
	var by_kind: Dictionary = _tracer_mats.get(kind, {})
	var by_color: Dictionary = by_kind.get(color, {})
	var cached: Variant = by_color.get(energy)
	if cached != null:
		return cached
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color.lerp(Color.WHITE, 0.45) * 1.6
	ArtStyle3D.apply_emission(mat, color, energy)
	by_color[energy] = mat
	by_kind[color] = by_color
	_tracer_mats[kind] = by_kind
	return mat


static func _tinted_orb_material(tint: Color) -> StandardMaterial3D:
	return _tracer_material(_Kind.ORB, tint, 2.2)


# ─── Hit / cast effects ───

## Landing burst for a finished shot at its last 3D position.
func _spawn_landing(tracer: MeshInstance3D) -> void:
	var kind := int(tracer.get_meta("kind"))
	var at := tracer.global_position
	match kind:
		_Kind.ARROW:
			spawn_hit(at, HitStyle.ARROW, Color(0.92, 0.95, 1.0))
		_Kind.ORB:
			spawn_hit(at, HitStyle.ORB, tracer.get_meta("color", ORB_COLOR),
				maxf(float(tracer.get_meta("aoe", 0.0)) * Presentation3D.WORLD_SCALE, 0.18))
		_Kind.SHELL:
			spawn_hit(at, HitStyle.ORB, SHELL_COLOR, maxf(float(tracer.get_meta("aoe", 0.0)) * Presentation3D.WORLD_SCALE, 0.25))
		_:
			var blast := maxf(float(tracer.get_meta("aoe", 0.0)) * Presentation3D.WORLD_SCALE, 0.25)
			spawn_hit(at, HitStyle.FLAME, POISON_COLOR if kind == _Kind.POISON else FLAME_COLOR, blast)
			if kind == _Kind.FLAME:
				flame_landed.emit(at, blast)


## Spawn a pooled hit/cast effect at a 3D point. size ~ blast radius (world).
func spawn_hit(at: Vector3, style: int, color: Color, size: float = 0.18, facing: Vector3 = Vector3.ZERO) -> void:
	var fx: Node3D = null
	for candidate in _hit_pool:
		if not candidate.visible:
			fx = candidate
			break
	if fx == null:
		if _hit_pool.size() >= MAX_HIT_FX:
			fx = _hit_pool.pop_front()
			_hit_pool.append(fx)
		else:
			fx = _build_hit()
			_hit_pool.append(fx)
	var parts: Dictionary = _hit_parts[fx.get_instance_id()]
	parts.age = 0.0
	parts.style = style
	parts.size = size
	parts.color = color
	fx.global_position = at
	fx.visible = true
	var flash: MeshInstance3D = parts.flash
	var flash_mat: StandardMaterial3D = flash.material_override
	var slash: MeshInstance3D = parts.slash
	slash.visible = style == HitStyle.MELEE
	if style == HitStyle.MELEE and facing.length() > 0.001:
		var flat := Vector3(facing.x, 0.0, facing.z)
		if flat.length() > 0.001:
			slash.look_at(at + flat.normalized(), Vector3.UP)
			slash.rotate_object_local(Vector3.FORWARD, deg_to_rad(randf_range(-35.0, 35.0)))
	var spark_ramp: GradientTexture1D
	match style:
		HitStyle.ARROW:
			parts.flash_scale = 0.18
			flash_mat.albedo_color = Color(1.6, 1.6, 1.7, 0.6)
			spark_ramp = _spark_ramp(Color(0.95, 0.97, 1.0))
		HitStyle.MELEE:
			parts.flash_scale = 0.28
			flash_mat.albedo_color = Color(2.2, 2.1, 1.9, 0.7)
			spark_ramp = _spark_ramp(Color(1.0, 0.85, 0.55))
		HitStyle.CAST:
			parts.flash_scale = 0.3
			flash_mat.albedo_color = Color(color.r * 2.6, color.g * 2.6, color.b * 2.6, 0.9)
			spark_ramp = _spark_ramp(color)
		_:
			parts.flash_scale = size * 3.0
			flash_mat.albedo_color = Color(color.r * 3.0, color.g * 3.0, color.b * 3.0, 1.0)
			spark_ramp = _spark_ramp(color)
	var sparks: GPUParticles3D = parts.sparks
	(sparks.process_material as ParticleProcessMaterial).color_ramp = spark_ramp
	var big: bool = style == HitStyle.ORB or style == HitStyle.FLAME
	(sparks.process_material as ParticleProcessMaterial).initial_velocity_max = 2.4 if big else 1.4
	sparks.amount_ratio = 1.0 if big or style == HitStyle.MELEE else 0.5
	FxKit3D.fire_burst(sparks)
	var puff: GPUParticles3D = parts.puff
	if puff != null:
		puff.amount_ratio = 1.0 if big else 0.45
		FxKit3D.fire_burst(puff)
	var light: OmniLight3D = parts.light
	if light != null:
		light.visible = big or style == HitStyle.CAST
		light.light_color = color
		light.light_energy = 0.0


func _build_hit() -> Node3D:
	var fx := Node3D.new()
	fx.name = "HitFx"
	var flash := FxKit3D.glow_sprite(1.0, Color(1, 1, 1, 1), 2.0)
	fx.add_child(flash)
	var slash := MeshInstance3D.new()
	slash.name = "Slash"
	slash.mesh = _slash_mesh()
	var slash_mat := StandardMaterial3D.new()
	slash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	slash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	slash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	slash_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	slash_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	slash_mat.vertex_color_use_as_albedo = true
	slash_mat.albedo_color = Color(2.0, 2.0, 2.2, 1.0)
	slash.set_material_override(slash_mat)
	slash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.add_child(slash)
	var sparks := FxKit3D.make_burst("Sparks", 14, 0.45, 0.04, 1.6, 3.5, _spark_ramp(Color.WHITE), true,
		FxKit3D.soft_texture(), 70.0, 2.0)
	fx.add_child(sparks)
	var puff: GPUParticles3D = null
	if ArtStyle3D.detail_enabled():
		puff = FxKit3D.make_burst("Puff", 8, 0.7, 0.16, 0.6, -0.2, FxKit3D.smoke_ramp(0.55, 0.35), false,
			FxKit3D.smoke_texture(), 80.0)
		fx.add_child(puff)
	var light := FxKit3D.make_light(Color.WHITE, 0.0, 1.6)
	if light != null:
		fx.add_child(light)
	add_child(fx)
	fx.visible = false
	_hit_parts[fx.get_instance_id()] = {
		"flash": flash, "slash": slash, "slash_mat": slash_mat, "sparks": sparks, "puff": puff,
		"light": light, "age": 0.0, "style": HitStyle.ARROW, "size": 0.2, "color": Color.WHITE,
		"flash_scale": 0.3,
	}
	return fx


func _update_hits(delta: float) -> void:
	for fx in _hit_pool:
		if not fx.visible:
			continue
		var parts: Dictionary = _hit_parts[fx.get_instance_id()]
		parts.age += delta
		var age: float = parts.age
		if age >= HIT_FX_LIFETIME or _underground_view:
			fx.visible = false
			continue
		var t: float = clampf(age / 0.22, 0.0, 1.0)
		var flash: MeshInstance3D = parts.flash
		flash.visible = t < 1.0
		flash.scale = Vector3.ONE * parts.flash_scale * lerpf(0.6, 1.25, sqrt(t))
		var fm: StandardMaterial3D = flash.material_override
		fm.albedo_color.a = (1.0 - t) * (1.0 - t)
		var slash: MeshInstance3D = parts.slash
		if slash.visible:
			var st: float = clampf(age / 0.18, 0.0, 1.0)
			slash.scale = Vector3.ONE * lerpf(0.7, 1.15, st)
			(parts.slash_mat as StandardMaterial3D).albedo_color.a = 1.0 - st
			if st >= 1.0:
				slash.visible = false
		if parts.light != null and parts.light.visible:
			parts.light.light_energy = 3.0 * pow(clampf(1.0 - age / 0.3, 0.0, 1.0), 1.5)


static var _spark_ramps: Dictionary = {}


static func _spark_ramp(color: Color) -> GradientTexture1D:
	if _spark_ramps.has(color):
		return _spark_ramps[color]
	var ramp := FxKit3D.gradient([
		[0.0, Color(color.lerp(Color.WHITE, 0.6), 1.0)], [0.5, Color(color, 0.9)], [1.0, Color(color.darkened(0.4), 0.0)],
	])
	_spark_ramps[color] = ramp
	return ramp


static var _slash: ArrayMesh

## Crescent sweep in the local XY plane facing -Z: thick in the middle,
## tapering to points, brightest along the leading edge.
static func _slash_mesh() -> ArrayMesh:
	if _slash != null:
		return _slash
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs := 14
	var r_out := 0.24
	for i in range(segs):
		var a0 := lerpf(-1.1, 1.1, float(i) / segs)
		var a1 := lerpf(-1.1, 1.1, float(i + 1) / segs)
		var w0 := sin(PI * float(i) / segs) * 0.09
		var w1 := sin(PI * float(i + 1) / segs) * 0.09
		var o0 := Vector3(sin(a0) * r_out, cos(a0) * r_out * 0.55, -0.1)
		var o1 := Vector3(sin(a1) * r_out, cos(a1) * r_out * 0.55, -0.1)
		var i0 := o0 * (1.0 - w0 / r_out * 2.0)
		var i1 := o1 * (1.0 - w1 / r_out * 2.0)
		i0.z = -0.1
		i1.z = -0.1
		var edge := Color(1.0, 0.95, 0.85, 1.0)
		var inner := Color(0.7, 0.8, 1.0, 0.0)
		st.set_color(edge); st.add_vertex(o0)
		st.set_color(edge); st.add_vertex(o1)
		st.set_color(inner); st.add_vertex(i1)
		st.set_color(edge); st.add_vertex(o0)
		st.set_color(inner); st.add_vertex(i1)
		st.set_color(inner); st.add_vertex(i0)
	_slash = st.commit()
	return _slash


# ─── Entry points for the sim (no-ops without the 3D shell) ───

static func _proxies(tree: SceneTree) -> ProjectileProxies3D:
	var shell: Node3D = Presentation3D.shell(tree)
	if shell == null:
		return null
	return shell.get_node_or_null("World3D/ProjectileProxies3D") as ProjectileProxies3D


## Melee strike feedback: slash arc + sparks at the target, facing the swing.
static func melee_hit(tree: SceneTree, attacker_pos: Vector2, target_pos: Vector2, height_2d: float = 0.0) -> void:
	var p := _proxies(tree)
	if p == null or p._underground_view or p._grid == null:
		return
	if not p._grid.is_visible_to(GameManager.Team.PLAYER, target_pos):
		return
	var ground: float = Presentation3D.ground_height(tree, target_pos.x * Presentation3D.WORLD_SCALE, target_pos.y * Presentation3D.WORLD_SCALE)
	var at := Presentation3D.to_3d(target_pos, ground + 0.22 + height_2d * Presentation3D.WORLD_SCALE)
	var facing := Presentation3D.to_3d(target_pos - attacker_pos)
	p.spawn_hit(at, HitStyle.MELEE, Color(1.0, 0.9, 0.7), 0.2, facing)


## Ranged release flash at the shooter (bow snap / spell cast).
static func cast_flash(tree: SceneTree, at2d: Vector2, color: Color, height_2d: float = 0.0) -> void:
	var p := _proxies(tree)
	if p == null or p._underground_view or p._grid == null:
		return
	if not p._grid.is_visible_to(GameManager.Team.PLAYER, at2d):
		return
	var ground: float = Presentation3D.ground_height(tree, at2d.x * Presentation3D.WORLD_SCALE, at2d.y * Presentation3D.WORLD_SCALE)
	p.spawn_hit(Presentation3D.to_3d(at2d, ground + 0.3 + height_2d * Presentation3D.WORLD_SCALE), HitStyle.CAST, color, 0.15)
