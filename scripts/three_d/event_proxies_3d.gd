## 3D rework Phase 5 (roadmap/3d-rework/phase-5-effects-and-telegraphs--k3.md).
##
## Mirrors the sim's surface/underground hazard events into the 3D world —
## none of these are visible in 3D mode otherwise (the 2D effects live on
## hidden canvas layers). Pure sim -> render: every proxy reads sim state
## (meteor fall phase, burn-patch lifetime, the GridEvents lava schedule) and
## nothing is tracked separately, so e.g. a snowstorm extinguishing the sim's
## burn patches clears the 3D decals on the next reconcile.
##
##   - Meteors: per-frame reconcile against Meteor nodes (they parent to
##     current_scene). A fireball (core, halo, light, fire + smoke trail)
##     dives in from the volcano side over the sim's fall time while a
##     contracting reticle marks the exact impact_radius; the impact spawns a
##     detached explosion and an expanding ring. The sky event shows through
##     fog; only the reticle is fog-gated.
##   - Burning ground: per-frame reconcile against the "burning_grounds"
##     group. Each patch becomes a molten scar (magma shader disc whose ember
##     rim marks the sim's damage radius, flames, embers, smoke, a light),
##     fading with the patch's remaining lifetime. Visibility mirrors the
##     sim's own fog gate.
##   - Lava-rise warning: while GridEvents is in its warning phase, an
##     emissive orange shimmer covers exactly the cells the wave profile will
##     flood (visible-to-player cells only). Rebuilt on a slow interval as
##     vision changes; hidden the moment the tide starts rising (the
##     terrain's own lava glow pass takes over).
##   - Cave-in warning: a shadow-darkened 3x3 zone decal plus a dust trickle
##     over the target cells for the warning window, hidden on the drop.
##
## Emission hierarchy (phase 5 retune, brightest wins bloom):
##   telegraph lines 3.2 > meteor/impact 2.8-3.0 ~ event-zone warnings
##   2.4-3.0 > combat tracers 2.2-2.6 > burn rings 2.0 > ambient
##   lava/lanterns 0.7-1.8 > decorative embers 0.9.
##
## Quality presets: Potato keeps the gameplay telegraphs (burn ring, zone
## decals) but drops the decorative shimmer pulse and the cave-in dust
## trickle; attack telegraph lines live in telegraph_3d.gd.
extends Node3D
class_name EventProxies3D

const WORLD_SCALE: float = Presentation3D.WORLD_SCALE

const MAX_METEORS: int = 12
const MAX_IMPACTS: int = 14
const MAX_BURN_LIGHTS: int = 6
## Meteors dive in from the volcano side: high, from the north (−z), with a
## slight sideways drift; METEOR_START_DISTANCE is the path length in world units.
const METEOR_APPROACH := Vector3(0.2939, 0.8165, -0.6369)  # normalized (0.36, 1, -0.78)
const METEOR_START_DISTANCE: float = 6.5
const METEOR_LIGHT_ENERGY: float = 2.4
const IMPACT_LIGHT_ENERGY: float = 9.0
const IMPACT_FX_LIFETIME: float = 2.7
const DECOR_INTERVAL: float = 0.42
const MAX_DECOR_METEORS: int = 6
const BURN_LIGHT_ENERGY: float = 1.6
const IMPACT_RING_ENERGY: float = 3.0
const LAVA_SHIMMER_MIN_ENERGY: float = 2.4
const LAVA_SHIMMER_MAX_ENERGY: float = 3.0
const LAVA_SHIMMER_PERIOD: float = 0.7
const LAVA_REBUILD_INTERVAL: float = 0.5
const CAVEIN_DUST_AMOUNT: int = 24

const IMPACT_COLOR := Color(1.0, 0.62, 0.15)
const LAVA_SHIMMER_COLOR := Color(1.0, 0.5, 0.1, 0.5)
const CAVEIN_SHADOW_COLOR := Color(0.02, 0.015, 0.01, 0.5)

var _grid: GridWorld
var _underground_view := false
## Reused release buffer: Dictionary erasure during iteration is unsafe
## (ordered-hash reorder), so dead proxy ids collect here first.
var _pending: Array = []

# Meteor proxies (per-frame reconcile; a fall lasts only ~0.4s).
var _meteor_proxies: Dictionary = {}  # meteor instance id -> Node3D
var _meteor_pool: Array[Node3D] = []
## Child refs fetched once per acquire (get_node string lookups used to run
## per meteor per frame).
var _meteor_parts: Dictionary = {}  # proxy instance id -> parts Dictionary
# Detached impact explosions (outlive the sim meteor).
var _impact_pool: Array[Node3D] = []
var _impact_parts: Dictionary = {}  # fx instance id -> parts Dictionary
# Decorative sky meteors (no sim counterpart, no damage): they strike the
# scenery just off the board around the camera so an eruption reads as a
# bombardment even when no gameplay meteor is in view.
var _decor: Array[Dictionary] = []
var _decor_timer := 0.0
var _decor_rng := RandomNumberGenerator.new()

# Burning-ground decals, keyed by the sim patch.
var _burn_decals: Dictionary = {}  # patch instance id -> Node3D
var _burn_pool: Array[Node3D] = []
## The "burning_grounds" group query used to run every frame; 4Hz refresh is
## invisible at patch lifetimes of several seconds.
const BURN_GROUP_REFRESH: float = 0.25
var _burn_group_cache: Array = []
var _burn_group_accum := BURN_GROUP_REFRESH  # refresh on the first tick
## Child/material refs + static ground cache per decal (burn patches never
## move, so the dune sample happens once, not per frame per patch).
var _burn_parts: Dictionary = {}  # decal instance id -> parts Dictionary
var _burn_time := 0.0

# Lava-rise warning shimmer (single MultiMesh covering the flood zone).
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
	set_process(true)
	_grid = grid
	_build_lava_shimmer()
	_build_cavein_zone()
	if not _grid.cave_in_warning.is_connected(_on_cave_in_warning):
		_grid.cave_in_warning.connect(_on_cave_in_warning)
	if not _grid.cave_in_occurred.is_connected(_on_cave_in_occurred):
		_grid.cave_in_occurred.connect(_on_cave_in_occurred)


func set_underground_view(underground: bool) -> void:
	_underground_view = underground


func _process(delta: float) -> void:
	if _grid == null:
		return
	_reconcile_meteors()
	_update_decor_meteors(delta)
	_update_impacts(delta)
	_reconcile_burn_patches(delta)
	_update_lava_shimmer(delta)
	_update_cavein_zone(delta)


# ─── Meteors ───
#
# A meteor reads as a real fireball: a white-hot core with a bloom halo and a
# point light, diving in from the volcano side (north, high) with a world-space
# fire + smoke trail. While it falls, a contracting reticle marks the exact
# blast radius on the ground — the sim's 0.95s fall gives units a beat to get
# clear. The impact spawns a detached explosion (flash, fireball, ember and
# rock debris, a kicked-up snow-dust ring, a lingering smoke puff and a light
# burst) that outlives the sim meteor, plus a distance-gated camera kick.

func _reconcile_meteors() -> void:
	var seen := {}
	var scene: Node = get_tree().current_scene
	if scene != null and not _underground_view:
		for node in scene.get_children():
			var meteor := node as Meteor
			if meteor == null:
				continue
			seen[meteor.get_instance_id()] = true
			var proxy: Node3D = _meteor_proxies.get(meteor.get_instance_id())
			if proxy == null:
				if _meteor_proxies.size() >= MAX_METEORS:
					continue
				proxy = _acquire_meteor_proxy()
				_meteor_proxies[meteor.get_instance_id()] = proxy
			_sync_meteor(proxy, meteor)
	for id in _meteor_proxies:
		if not seen.has(id):
			_pending.append(id)
	for id in _pending:
		_release_meteor_proxy(_meteor_proxies[id])
		_meteor_proxies.erase(id)
	_pending.clear()


func _sync_meteor(proxy: Node3D, meteor: Meteor) -> void:
	var target: Vector2 = meteor._target_pos
	var parts: Dictionary = _meteor_parts[proxy.get_instance_id()]
	var streak: MeshInstance3D = parts.streak
	var ring: MeshInstance3D = parts.ring
	var reticle: Node3D = parts.reticle
	var visible_to_player: bool = _grid.is_visible_to(GameManager.Team.PLAYER, target)
	if parts.target != target:
		parts.target = target
		parts.ground = Presentation3D.ground_height(get_tree(), target.x * WORLD_SCALE, target.y * WORLD_SCALE)
		var volcano := _volcano()
		if volcano != null and not meteor._impacted:
			volcano.launch_flash()
	proxy.position = Presentation3D.to_3d(target, parts.ground)
	var radius: float = meteor.impact_radius * WORLD_SCALE
	if meteor._impacted:
		streak.visible = false
		reticle.visible = false
		if parts.trail != null:
			parts.trail.emitting = false
			parts.smoke.emitting = false
		ring.visible = true
		var t: float = clampf(meteor._impact_elapsed / Meteor.IMPACT_FLASH_DURATION, 0.0, 1.0)
		var r: float = radius * (0.15 + 0.85 * t)
		ring.scale = Vector3(r, 1.0, r)
		(parts.ring_mat as StandardMaterial3D).albedo_color.a = 0.9 * (1.0 - t)
		if not parts.exploded:
			parts.exploded = true
			_spawn_impact(proxy.position, radius, visible_to_player)
	else:
		ring.visible = false
		streak.visible = true
		var t: float = clampf(meteor._elapsed / Meteor.FALL_DURATION, 0.0, 1.0)
		var crater: Variant = _crater_point()
		if crater != null:
			# Lava bomb lobbed out of the backdrop volcano's crater.
			streak.position = _arc_point(crater, proxy.position + Vector3(0.0, 0.06, 0.0), t) - proxy.position
		else:
			var eased: float = t * t
			streak.position = METEOR_APPROACH * METEOR_START_DISTANCE * (1.0 - eased) + Vector3(0.0, 0.06, 0.0)
		# Reticle: contracts from 1.6x onto the exact blast radius, pulsing
		# faster as the strike nears.
		reticle.visible = true
		var rr: float = radius * lerpf(1.6, 1.0, t)
		reticle.scale = Vector3(rr, 1.0, rr)
		var pulse: float = 0.6 + 0.4 * sin(meteor._elapsed * lerpf(10.0, 28.0, t))
		(parts.reticle_mat as StandardMaterial3D).albedo_color.a = (0.35 + 0.5 * t) * pulse
		(parts.fill_mat as StandardMaterial3D).albedo_color.a = 0.08 + 0.2 * t
		if parts.light != null:
			parts.light.light_energy = METEOR_LIGHT_ENERGY * (0.7 + 0.3 * sin(meteor._flicker))
	# Meteors are a sky event that strikes both teams, so the fireball shows
	# everywhere (it carries no enemy intel); only the ground reticle is
	# fog-gated, and the sim keeps burn patches fog-gated as before.
	proxy.visible = true
	reticle.visible = reticle.visible and visible_to_player


func _acquire_meteor_proxy() -> Node3D:
	while not _meteor_pool.is_empty():
		var reused: Node3D = _meteor_pool.pop_back()
		if is_instance_valid(reused):
			reused.visible = true
			var parts: Dictionary = _meteor_parts[reused.get_instance_id()]
			parts.exploded = false
			parts.target = Vector2.INF
			if parts.trail != null:
				parts.trail.restart()
				parts.trail.emitting = true
				parts.smoke.restart()
				parts.smoke.emitting = true
			return reused
	var proxy := Node3D.new()
	proxy.name = "MeteorProxy"
	# Core: white-hot rock, well above the bloom threshold.
	var streak := MeshInstance3D.new()
	streak.name = "Streak"
	var core := SphereMesh.new()
	core.radius = 0.12
	core.height = 0.24
	core.radial_segments = 10
	core.rings = 6
	streak.mesh = core
	streak.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var core_mat := StandardMaterial3D.new()
	core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	core_mat.albedo_color = Color(4.0, 3.2, 1.8)
	streak.set_material_override(core_mat)
	proxy.add_child(streak)
	var halo := FxKit3D.glow_sprite(1.1, Color(1.0, 0.5, 0.12, 0.9), 2.4)
	halo.name = "Halo"
	streak.add_child(halo)
	var halo_inner := FxKit3D.glow_sprite(0.45, Color(1.0, 0.85, 0.5, 1.0), 3.0)
	halo_inner.name = "HaloInner"
	streak.add_child(halo_inner)
	var trail: GPUParticles3D = null
	var smoke: GPUParticles3D = null
	if ArtStyle3D.detail_enabled():
		trail = FxKit3D.make_trail(120, 0.42, 0.42, FxKit3D.fire_ramp(), true, FxKit3D.soft_texture(), 1.8)
		trail.name = "FireTrail"
		streak.add_child(trail)
		smoke = FxKit3D.make_trail(60, 1.5, 0.55, FxKit3D.smoke_ramp(0.09, 0.6), false, FxKit3D.smoke_texture())
		smoke.name = "SmokeTrail"
		streak.add_child(smoke)
		trail.emitting = true
		smoke.emitting = true
	var light := FxKit3D.make_light(Color(1.0, 0.55, 0.2), METEOR_LIGHT_ENERGY, 2.6)
	if light != null:
		streak.add_child(light)
	# Ground reticle: a fill + a crisp ring at the blast radius.
	var reticle := Node3D.new()
	reticle.name = "Reticle"
	var fill := FlatGeo3D.make_disc(1.0, IMPACT_COLOR, Presentation3D.GROUND_LIFT)
	fill.scale = Vector3.ONE
	var fill_mat := ArtStyle3D.get_material(Color(1.0, 0.3, 0.06), Color(1.0, 0.3, 0.06), 1.4, 0.15).duplicate()
	fill.set_material_override(fill_mat)
	fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	reticle.add_child(fill)
	var reticle_ring := FlatGeo3D.make_ring(1.0, IMPACT_COLOR, Presentation3D.GROUND_LIFT + 0.003, 0.88)
	reticle_ring.scale = Vector3.ONE
	var reticle_mat := ArtStyle3D.get_material(Color(1.0, 0.42, 0.1), Color(1.0, 0.42, 0.1), IMPACT_RING_ENERGY, 0.8).duplicate()
	reticle_ring.set_material_override(reticle_mat)
	reticle_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	reticle.add_child(reticle_ring)
	proxy.add_child(reticle)
	var ring := FlatGeo3D.make_ring(1.0, IMPACT_COLOR, Presentation3D.GROUND_LIFT, 0.8)
	ring.name = "ImpactRing"
	ring.visible = false
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var ring_mat := ArtStyle3D.get_material(IMPACT_COLOR, IMPACT_COLOR, IMPACT_RING_ENERGY, 0.85).duplicate()
	ring.set_material_override(ring_mat)
	proxy.add_child(ring)
	add_child(proxy)
	_meteor_parts[proxy.get_instance_id()] = {
		"streak": streak, "ring": ring, "ring_mat": ring_mat, "reticle": reticle,
		"reticle_mat": reticle_mat, "fill_mat": fill_mat, "trail": trail, "smoke": smoke,
		"light": light, "exploded": false, "target": Vector2.INF, "ground": 0.0,
	}
	return proxy


func _release_meteor_proxy(proxy: Node3D) -> void:
	proxy.visible = false
	var parts: Dictionary = _meteor_parts[proxy.get_instance_id()]
	if parts.trail != null:
		parts.trail.emitting = false
		parts.smoke.emitting = false
	_meteor_pool.append(proxy)


# ─── Decorative meteors ───

func _update_decor_meteors(delta: float) -> void:
	var active: bool = WeatherManager.is_volcano_active() and not _underground_view
	if active:
		_decor_timer -= delta
		if _decor_timer <= 0.0:
			_decor_timer = _decor_rng.randf_range(DECOR_INTERVAL * 0.5, DECOR_INTERVAL * 1.5) \
				* (2.0 if ArtStyle3D.quality == ArtStyle3D.Quality.POTATO else 1.0)
			_launch_decor_meteor()
	var i := 0
	while i < _decor.size():
		var d: Dictionary = _decor[i]
		d.t += delta
		var proxy: Node3D = d.proxy
		var parts: Dictionary = _meteor_parts[proxy.get_instance_id()]
		var u: float = clampf(d.t / d.dur, 0.0, 1.0)
		if u >= 1.0 or _underground_view:
			if u >= 1.0 and not _underground_view:
				_spawn_impact(proxy.position, d.radius, false)
			_release_meteor_proxy(proxy)
			_decor.remove_at(i)
			continue
		if d.has("from"):
			(parts.streak as Node3D).position = _arc_point(d.from, proxy.position + Vector3(0.0, 0.06, 0.0), u) - proxy.position
		else:
			(parts.streak as Node3D).position = METEOR_APPROACH * d.dist * (1.0 - u * u) + Vector3(0.0, 0.06, 0.0)
		i += 1


func _launch_decor_meteor() -> void:
	if _decor.size() >= MAX_DECOR_METEORS:
		return
	var cam: Camera3D = Presentation3D.rig_camera(get_tree())
	var cx: float = cam.global_position.x if cam != null else 0.0
	var cell: float = GridWorld.CELL_SIZE * WORLD_SCALE
	var top: float = GridWorld.SURFACE_TOP * cell
	var bottom: float = (GridWorld.Y_MIN + 1) * cell
	var z: float
	if _decor_rng.randf() < 0.6:
		z = _decor_rng.randf_range(top - 4.2, top - 0.5)  # the snowfield behind the board
	else:
		z = _decor_rng.randf_range(bottom + 0.5, bottom + 3.5)  # in front of it
	var x: float = cx + _decor_rng.randf_range(-7.5, 7.5)
	var crater: Variant = _crater_point()
	var y: float = Backdrop3D.GROUND_Y + 0.02
	var volcano := _volcano()
	if volcano != null:
		var backdrop := volcano.get_parent() as Backdrop3D
		var base: Vector3 = backdrop.to_global(backdrop.volcano_center())
		if _decor_rng.randf() < 0.55:
			# Bombs raining on the volcano's own apron.
			var ang := _decor_rng.randf_range(0.0, TAU)
			var r := _decor_rng.randf_range(1.2, Backdrop3D.VOLCANO_RADIUS * 1.1)
			x = base.x + cos(ang) * r
			z = minf(base.z + sin(ang) * r, top - 0.6)
		elif z < top:
			x = base.x + _decor_rng.randf_range(-8.0, 8.0) if _decor_rng.randf() < 0.5 else x
		var local := backdrop.to_local(Vector3(x, 0.0, z))
		y = backdrop.to_global(Vector3(local.x, backdrop.height_at(local.x, local.z), local.z)).y + 0.02
	var proxy := _acquire_meteor_proxy()
	proxy.position = Vector3(x, y, z)
	var parts: Dictionary = _meteor_parts[proxy.get_instance_id()]
	(parts.reticle as Node3D).visible = false
	(parts.ring as Node3D).visible = false
	(parts.streak as Node3D).visible = true
	var entry := {"proxy": proxy, "t": 0.0, "dur": _decor_rng.randf_range(0.8, 1.2),
		"dist": _decor_rng.randf_range(5.0, 8.0), "radius": _decor_rng.randf_range(0.35, 0.6)}
	if crater != null:
		entry["from"] = crater
		entry["dur"] = _decor_rng.randf_range(1.4, 2.3)
		if volcano != null and _decor_rng.randf() < 0.35:
			volcano.launch_flash()
	_decor.append(entry)


func _volcano() -> Volcano3D:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group("volcano_3d") as Volcano3D


## World position of the backdrop volcano's crater, or null without one.
func _crater_point() -> Variant:
	var volcano := _volcano()
	if volcano == null or not volcano.is_inside_tree():
		return null
	return volcano.crater_global() + Vector3(0.0, 0.15, 0.0)


## Ballistic lob from `from` to `to`: linear in the ground plane, parabolic
## height peaking above the higher end.
static func _arc_point(from: Vector3, to: Vector3, u: float) -> Vector3:
	var flat := Vector2(to.x - from.x, to.z - from.z).length()
	var apex := maxf(from.y, to.y) + 1.6 + flat * 0.14
	var base := from.lerp(to, u)
	var lift := 4.0 * u * (1.0 - u) * (apex - lerpf(from.y, to.y, 0.5))
	return Vector3(base.x, base.y + lift, base.z)


# ─── Meteor impact explosions (detached, pooled) ───

func _spawn_impact(at: Vector3, radius: float, kick_camera: bool = true) -> void:
	var fx: Node3D = null
	for candidate in _impact_pool:
		if not candidate.visible:
			fx = candidate
			break
	if fx == null:
		if _impact_pool.size() >= MAX_IMPACTS:
			fx = _impact_pool[0]  # recycle the oldest
			_impact_pool.remove_at(0)
			_impact_pool.append(fx)
		else:
			fx = _build_impact()
			_impact_pool.append(fx)
	fx.position = at
	fx.visible = true
	var parts: Dictionary = _impact_parts[fx.get_instance_id()]
	parts.age = 0.0
	parts.radius = radius
	for burst in parts.bursts:
		FxKit3D.fire_burst(burst)
	if kick_camera:
		_kick_camera(at)


func _build_impact() -> Node3D:
	var fx := Node3D.new()
	fx.name = "MeteorImpact"
	var flash := FxKit3D.glow_sprite(1.0, Color(1.0, 0.82, 0.5, 1.0), 3.2)
	flash.name = "Flash"
	flash.position.y = 0.12
	fx.add_child(flash)
	var fireball := MeshInstance3D.new()
	fireball.name = "Fireball"
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 14
	sphere.rings = 8
	fireball.mesh = sphere
	var fb_mat := StandardMaterial3D.new()
	fb_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fb_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fb_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	fb_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	fb_mat.albedo_color = Color(2.4, 0.9, 0.2, 0.9)
	fireball.set_material_override(fb_mat)
	fireball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.add_child(fireball)
	var bursts: Array[GPUParticles3D] = []
	var embers := FxKit3D.make_burst("Embers", 40, 1.1, 0.06, 3.0, 5.5,
		FxKit3D.gradient([[0.0, Color(1.0, 0.92, 0.6, 1.0)], [0.5, Color(1.0, 0.5, 0.1, 1.0)], [1.0, Color(0.5, 0.08, 0.02, 0.0)]]),
		true, null, 65.0, 2.2)
	bursts.append(embers)
	var rocks := FxKit3D.make_burst("Rocks", 16, 1.0, 0.07, 2.4, 7.0,
		FxKit3D.gradient([[0.0, Color(0.16, 0.11, 0.09, 1.0)], [0.85, Color(0.12, 0.09, 0.08, 1.0)], [1.0, Color(0.12, 0.09, 0.08, 0.0)]]),
		false, FxKit3D.smoke_texture(), 55.0)
	bursts.append(rocks)
	var dust := FxKit3D.make_burst("SnowDust", 26, 1.3, 0.34, 1.9, 0.4,
		FxKit3D.gradient([[0.0, Color(0.85, 0.88, 0.95, 0.0)], [0.12, Color(0.85, 0.88, 0.95, 0.55)], [1.0, Color(0.7, 0.74, 0.82, 0.0)]]),
		false, FxKit3D.smoke_texture(), 88.0)
	bursts.append(dust)
	var puff := FxKit3D.make_burst("SmokePuff", 16, 2.6, 0.55, 0.8, -0.25,
		FxKit3D.smoke_ramp(0.1, 0.7), false, FxKit3D.smoke_texture(), 50.0)
	bursts.append(puff)
	for b in bursts:
		fx.add_child(b)
	var light := FxKit3D.make_light(Color(1.0, 0.55, 0.22), 0.0, 3.8)
	if light != null:
		light.position.y = 0.4
		fx.add_child(light)
	add_child(fx)
	_impact_parts[fx.get_instance_id()] = {
		"flash": flash, "flash_mat": flash.material_override,
		"fireball": fireball, "fb_mat": fb_mat, "light": light, "bursts": bursts,
		"age": 0.0, "radius": 0.5,
	}
	fx.visible = false
	return fx


func _update_impacts(delta: float) -> void:
	for fx in _impact_pool:
		if not fx.visible:
			continue
		var parts: Dictionary = _impact_parts[fx.get_instance_id()]
		parts.age += delta
		var age: float = parts.age
		var radius: float = parts.radius
		if age >= IMPACT_FX_LIFETIME or _underground_view:
			fx.visible = false
			for b in parts.bursts:
				b.emitting = false
			continue
		# Flash: snaps open in 0.08s, gone by 0.45s.
		var flash_t: float = clampf(age / 0.45, 0.0, 1.0)
		var flash_size: float = radius * lerpf(2.2, 4.2, clampf(age / 0.08, 0.0, 1.0))
		(parts.flash as MeshInstance3D).scale = Vector3.ONE * flash_size
		(parts.flash_mat as StandardMaterial3D).albedo_color.a = pow(1.0 - flash_t, 2.0)
		# Fireball: swells to ~0.8 radius and cools from orange to nothing.
		var fb_t: float = clampf(age / 0.55, 0.0, 1.0)
		var fireball: MeshInstance3D = parts.fireball
		fireball.visible = fb_t < 1.0
		fireball.scale = Vector3.ONE * radius * lerpf(0.2, 0.6, sqrt(fb_t))
		fireball.position.y = radius * 0.2 * fb_t
		(parts.fb_mat as StandardMaterial3D).albedo_color = Color(2.4, lerpf(1.1, 0.35, fb_t), 0.2, 0.55 * (1.0 - fb_t))
		if parts.light != null:
			parts.light.light_energy = IMPACT_LIGHT_ENERGY * pow(clampf(1.0 - age / 0.7, 0.0, 1.0), 1.5)


## Small camera kick for strikes on screen; reduced motion is honored by the
## shell's add_shake.
func _kick_camera(at: Vector3) -> void:
	var cam: Camera3D = Presentation3D.rig_camera(get_tree())
	if cam == null or not cam.is_position_in_frustum(at):
		return
	var shell: Node3D = Presentation3D.shell(get_tree())
	if shell != null and shell.has_method("add_shake"):
		shell.call("add_shake", 0.32)


# ─── Burning ground ───
#
# Each burn patch is a molten scar: a shader disc of cracked, glowing magma
# whose ragged ember rim sits at exactly the sim's damage radius, with flame
# licks, rising embers and a smoke column (Standard+), and a flickering light
# on the first few patches. Everything fades with the sim's remaining burn
# time, and a snowstorm extinguishing the sim patch clears it on the next
# reconcile.

func _reconcile_burn_patches(delta: float) -> void:
	var seen := {}
	_burn_group_accum += delta
	_burn_time += delta
	if not _underground_view:
		if _burn_group_accum >= BURN_GROUP_REFRESH:
			_burn_group_accum = 0.0
			_burn_group_cache = get_tree().get_nodes_in_group("burning_grounds")
		for node in _burn_group_cache:
			# The cache can outlive a patch that burned out between refreshes.
			if not is_instance_valid(node):
				continue
			var patch := node as BurningGround
			if patch == null:
				continue
			seen[patch.get_instance_id()] = true
			var decal: Node3D = _burn_decals.get(patch.get_instance_id())
			if decal == null:
				decal = _acquire_burn_decal()
				_burn_decals[patch.get_instance_id()] = decal
			_sync_burn_decal(decal, patch)
	for id in _burn_decals:
		if not seen.has(id):
			_pending.append(id)
	for id in _pending:
		_release_burn_decal(_burn_decals[id])
		_burn_decals.erase(id)
	_pending.clear()
	# Lights: only the first few live patches get one (forward_plus handles
	# many, but gl_compatibility caps per-object lights).
	var lit := 0
	for id in _burn_decals:
		var parts: Dictionary = _burn_parts[_burn_decals[id].get_instance_id()]
		if parts.light == null:
			continue
		var on: bool = lit < MAX_BURN_LIGHTS and _burn_decals[id].visible
		parts.light.visible = on
		if on:
			lit += 1
			var flicker: float = 0.75 + 0.15 * sin(_burn_time * 13.0 + parts.seed * 7.0) \
				+ 0.1 * sin(_burn_time * 31.0 + parts.seed * 3.0)
			parts.light.light_energy = BURN_LIGHT_ENERGY * flicker * parts.life


func _sync_burn_decal(decal: Node3D, patch: BurningGround) -> void:
	var parts: Dictionary = _burn_parts[decal.get_instance_id()]
	# R3: scorch marks sit on the dune surface; burn patches never move, so
	# the ground sample happens once per placement.
	var pos: Vector2 = patch.global_position
	if pos != parts.pos:
		parts.pos = pos
		parts.ground = Presentation3D.ground_height(get_tree(),
			pos.x * WORLD_SCALE, pos.y * WORLD_SCALE)
		decal.position = Presentation3D.to_3d(pos, parts.ground)
	var radius: float = patch.radius * WORLD_SCALE
	if parts.radius != radius:
		parts.radius = radius
		# The disc overhangs the radius for the soot halo; the shader's ember
		# rim sits at r = 1/1.15 of the mesh, i.e. exactly the damage radius.
		(parts.scorch as Node3D).scale = Vector3(radius * 1.15, 1.0, radius * 1.15)
		if parts.flames != null:
			var pm: ParticleProcessMaterial = parts.flames.process_material
			pm.emission_ring_radius = radius * 0.72
			(parts.embers.process_material as ParticleProcessMaterial).emission_sphere_radius = radius * 0.6
			(parts.smoke.process_material as ParticleProcessMaterial).emission_sphere_radius = radius * 0.4
	var life_left: float = clampf(1.0 - patch._elapsed / maxf(patch.duration, 0.01), 0.0, 1.0)
	# Ease in over the first 0.3s so the scar "ignites" after the impact.
	var ignite: float = clampf(patch._elapsed / 0.3, 0.0, 1.0)
	var life: float = minf(ignite, pow(life_left, 0.6))
	parts.life = life
	var mat: ShaderMaterial = parts.mat
	mat.set_shader_parameter("life", life)
	mat.set_shader_parameter("heat", pow(life_left, 0.8))
	if parts.flames != null:
		var ratio: float = clampf(life * 1.1, 0.0, 1.0)
		parts.flames.amount_ratio = ratio
		parts.embers.amount_ratio = ratio
		parts.smoke.amount_ratio = clampf(0.4 + life, 0.0, 1.0)
	# The sim already fog-gates the 2D patch's visibility; mirror it.
	decal.visible = patch.visible


func _acquire_burn_decal() -> Node3D:
	while not _burn_pool.is_empty():
		var reused: Node3D = _burn_pool.pop_back()
		if is_instance_valid(reused):
			reused.visible = true
			var parts: Dictionary = _burn_parts[reused.get_instance_id()]
			parts.pos = Vector2(1e9, 1e9)
			parts.seed = randf() * 100.0
			(parts.mat as ShaderMaterial).set_shader_parameter("seed", parts.seed)
			for key in ["flames", "embers", "smoke"]:
				if parts[key] != null:
					parts[key].restart()
					parts[key].emitting = true
			return reused
	var decal := Node3D.new()
	decal.name = "BurnDecal"
	var scorch := MeshInstance3D.new()
	scorch.name = "Scorch"
	scorch.mesh = FlatGeo3D.disc_mesh()
	scorch.position.y = Presentation3D.GROUND_LIFT
	scorch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = _magma_shader()
	var seed_value: float = randf() * 100.0
	mat.set_shader_parameter("seed", seed_value)
	mat.set_shader_parameter("life", 0.0)
	mat.set_shader_parameter("heat", 1.0)
	mat.set_shader_parameter("animate", 1.0 if ArtStyle3D.detail_enabled() else 0.0)
	scorch.set_material_override(mat)
	decal.add_child(scorch)
	var flames: GPUParticles3D = null
	var embers: GPUParticles3D = null
	var smoke: GPUParticles3D = null
	var light: OmniLight3D = null
	if ArtStyle3D.detail_enabled():
		flames = FxKit3D.make_flames(0.25, 26, 0.2)
		embers = FxKit3D.make_embers(0.2, 12, 0.045)
		smoke = FxKit3D.make_smoke(0.15, 9, 0.42, 0.09, 2.8)
		for p in [flames, embers, smoke]:
			decal.add_child(p)
			p.emitting = true
		light = FxKit3D.make_light(Color(1.0, 0.5, 0.18), BURN_LIGHT_ENERGY, 1.9)
		if light != null:
			light.position.y = 0.3
			decal.add_child(light)
	add_child(decal)
	_burn_parts[decal.get_instance_id()] = {
		"scorch": scorch, "mat": mat, "flames": flames, "embers": embers, "smoke": smoke,
		"light": light, "pos": Vector2(1e9, 1e9), "ground": 0.0, "radius": -1.0,
		"life": 0.0, "seed": seed_value,
	}
	return decal


func _release_burn_decal(decal: Node3D) -> void:
	decal.visible = false
	var parts: Dictionary = _burn_parts[decal.get_instance_id()]
	for key in ["flames", "embers", "smoke"]:
		if parts[key] != null:
			parts[key].emitting = false
	if parts.light != null:
		parts.light.visible = false
	_burn_pool.append(decal)


static var _magma: Shader

## Cracked molten-rock disc in the decal's local XZ plane (unit radius): dark
## crust, glowing magma veins from ridged noise, a hot core, and a ragged ember
## rim at r = 0.87 (the damage radius; the mesh overhangs it by 1.15x for a
## soot halo). Unshaded HDR values feed bloom.
static func _magma_shader() -> Shader:
	if _magma != null:
		return _magma
	_magma = Shader.new()
	_magma.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform float life = 1.0;
uniform float heat = 1.0;
uniform float seed = 0.0;
uniform float animate = 1.0;

varying vec2 lp;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
float fbm(vec2 p) {
	float v = 0.0; float a = 0.5;
	for (int i = 0; i < 4; i++) { v += a * vnoise(p); p = p * 2.03 + 7.1; a *= 0.5; }
	return v;
}

void vertex() {
	lp = VERTEX.xz;
}

void fragment() {
	float t = TIME * animate;
	vec2 p = lp + vec2(seed, seed * 1.7);
	float r = length(lp);
	float ang = atan(lp.y, lp.x);
	// Ragged outline.
	float edge_noise = vnoise(vec2(ang * 2.4 + seed, seed)) * 0.16;
	float rr = r + edge_noise - 0.08;
	// Cracks: ridged noise lines, slowly flowing.
	float n = fbm(p * 3.2 + vec2(t * 0.05, -t * 0.04));
	float crack = 1.0 - abs(n - 0.5) * 2.0;
	crack = pow(clamp(crack, 0.0, 1.0), 6.0);
	float n2 = fbm(p * 7.0 - t * 0.08);
	float core = smoothstep(0.65, 0.0, r);
	float glow = clamp(crack * (0.55 + 0.6 * core) + core * core * 0.35 * n2, 0.0, 1.0);
	glow *= heat;
	float pulse = 0.85 + 0.15 * sin(t * 3.0 + n2 * 6.0);
	vec3 crust = mix(vec3(0.035, 0.025, 0.022), vec3(0.09, 0.06, 0.05), n2);
	vec3 magma = mix(vec3(1.0, 0.28, 0.04), vec3(1.0, 0.78, 0.32), glow * glow) * 3.2 * pulse;
	vec3 col = mix(crust, magma, glow);
	// Ember rim: the readable damage edge.
	float rim = smoothstep(0.05, 0.0, abs(r - 0.87)) * (0.55 + 0.45 * vnoise(vec2(ang * 9.0 + t * 1.5, seed)));
	col = mix(col, vec3(1.0, 0.42, 0.08) * 2.6, rim * 0.85 * heat);
	// Soot halo fading past the rim into the snow.
	float body = smoothstep(0.87, 0.71, rr);
	float soot = smoothstep(1.0, 0.78, r) * 0.5;
	float a = max(body * 0.95, soot);
	a = max(a, rim * 0.9 * heat);
	ALBEDO = col;
	ALPHA = clamp(a * life, 0.0, 1.0);
}
"""
	return _magma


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
	var warning: bool = _grid.is_lava_warning() and _underground_view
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
			var origin := Vector3(center.x * WORLD_SCALE, Presentation3D.ROCK_HEIGHT + Presentation3D.GROUND_LIFT, center.y * WORLD_SCALE)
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
			quad.position = Vector3(dx * cell_size, Presentation3D.ROCK_HEIGHT + Presentation3D.GROUND_LIFT, dy * cell_size)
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
	var show: bool = _underground_view
	_cavein_zone.visible = show
	# The dust trickle is decoration; the shadow decal is the telegraph.
	_cavein_dust.emitting = show and ArtStyle3D.detail_enabled()
	# The darkening pulses gently as the drop nears (alpha on the shared mat).
	var urgency: float = 1.0 - clampf(_cavein_warning_left / Constants.WEATHER_ALERT_CAVEIN_WARNING, 0.0, 1.0)
	_cavein_zone_mat.albedo_color.a = CAVEIN_SHADOW_COLOR.a * (0.5 + 0.5 * urgency)
