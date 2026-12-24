## Batch-2 tree fire: dragon breath sets the board's trees alight.
##
## Forest trees burn in the sim (GridForest: half the wood is lost, the fire may
## jump); this layer only shows it. on_forest_ignited follows the sim's
## signal, and a tree that survived its fire stays charred until it is felled.
##
## Shrubs are plain decoration, so their fire lives here alone:
## ProjectileProxies3D emits `flame_landed` where a dragon flame bursts, the
## brush within the blast burns, may pass it on to more brush, and greens back
## after REGROW_START seconds.
##
## Trees are MultiMesh instances owned by TerrainDetail3D; burn state is keyed
## by cell (scatter is deterministic per cell), so a chunk rebuild — fog
## change, storm, Tab — re-applies the char/regrow look through
## reapply_chunk() instead of losing it.
class_name TreeFire3D
extends Node3D

const BURN_TIME: float = 8.0
const SMOKE_TIME: float = 16.0
const REGROW_START: float = 60.0
const REGROW_END: float = 80.0
## The blaze can jump to an adjacent grove once, early in the burn.
const SPREAD_AT: float = 2.5
const SPREAD_CHANCE: float = 0.32
const MAX_GENERATION: int = 2
const MAX_FX: int = 16
const MIN_IGNITE_RADIUS: float = 0.4
const CHAR_COLOR := Color(0.2, 0.16, 0.13)
const EMBER_COLOR := Color(0.55, 0.16, 0.05)

var detail: TerrainDetail3D
## Vector2i cell -> {"age": float, "gen": int, "spread": bool, "fx": Node3D,
## "forest": bool, "scar": already charred by an earlier fire}
var burns: Dictionary = {}
var _fx_pool: Array[Node3D] = []
var _surface_view := true
static var _flame_tex: GradientTexture2D


func set_underground_view(underground: bool) -> void:
	_surface_view = not underground


func on_forest_ignited(cell: Vector2i) -> void:
	var scar: bool = burns.has(cell)
	if scar:
		_release_fx(burns[cell])
	burns[cell] = {"age": 0.0, "gen": 0, "spread": true, "fx": null, "forest": true, "scar": scar}
	_apply_cell(cell, 0.0)


func on_forest_felled(cell: Vector2i) -> void:
	if burns.has(cell):
		_release_fx(burns[cell])
		burns.erase(cell)


func _is_forest(cell: Vector2i) -> bool:
	return detail._grid != null and detail._grid.forest.has_tree(cell)


## Set all brush within radius of a world point alight. Returns how many
## cells caught fire (already-burning or still-regrowing groves don't).
func ignite_at(at: Vector3, radius: float) -> int:
	if detail == null:
		return 0
	var r := maxf(radius, MIN_IGNITE_RADIUS)
	var cell_world := HeightField3D.CELL_WORLD
	var c0 := Vector2i(floori((at.x - r) / cell_world), floori((at.z - r) / cell_world))
	var c1 := Vector2i(floori((at.x + r) / cell_world), floori((at.z + r) / cell_world))
	var lit := 0
	for cy in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var cell := Vector2i(cx, cy)
			if not detail.tree_slots.has(cell):
				continue
			var near := false
			for slot: Array in detail.tree_slots[cell]:
				var base := detail.slot_base(slot)
				if Vector2(base.origin.x - at.x, base.origin.z - at.z).length() <= r:
					near = true
					break
			if near and ignite_cell(cell, 0):
				lit += 1
	return lit


func ignite_cell(cell: Vector2i, generation: int) -> bool:
	if detail == null or not detail.tree_slots.has(cell) or _is_forest(cell):
		return false
	if burns.has(cell):
		return false
	burns[cell] = {"age": 0.0, "gen": generation, "spread": false, "fx": null, "forest": false, "scar": false}
	_apply_cell(cell, 0.0)
	return true


## "burning", "charred", "regrowing" or "" — for tests and the debug overlay.
func state_of(cell: Vector2i) -> String:
	if not burns.has(cell):
		return ""
	var age: float = burns[cell]["age"]
	if age < BURN_TIME:
		return "burning"
	if age < REGROW_START or burns[cell]["forest"]:
		return "charred"
	return "regrowing"


func _process(delta: float) -> void:
	if burns.is_empty():
		return
	advance(delta)


## Advance every burn by delta seconds (split out so tests can fast-forward).
func advance(delta: float) -> void:
	var done: Array[Vector2i] = []
	var spread_to: Array = []
	for cell: Vector2i in burns:
		var burn: Dictionary = burns[cell]
		var age: float = burn["age"] + delta
		if burn["forest"]:
			# Settled husks need no more updates; reapply_chunk redraws them.
			if burn["age"] >= SMOKE_TIME:
				continue
			age = minf(age, SMOKE_TIME)
		burn["age"] = age
		if not burn["spread"] and age >= SPREAD_AT:
			burn["spread"] = true
			if int(burn["gen"]) < MAX_GENERATION:
				for dir: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
					var n: Vector2i = cell + dir
					if ArtStyle3D.cell_hash(n, 9137 + int(burn["gen"])) < SPREAD_CHANCE:
						spread_to.append([n, int(burn["gen"]) + 1])
		_update_fx(cell, burn)
		if age >= REGROW_END:
			done.append(cell)
		else:
			_apply_cell(cell, age)
	for entry: Array in spread_to:
		ignite_cell(entry[0], entry[1])
	for cell in done:
		_release_fx(burns[cell])
		burns.erase(cell)
		_apply_cell(cell, REGROW_END)


## Re-apply char/regrow looks after TerrainDetail3D rebuilt a chunk.
func reapply_chunk(chunk_key: Vector2i) -> void:
	for cell: Vector2i in detail.chunk_cells(chunk_key):
		if burns.has(cell):
			_apply_cell(cell, burns[cell]["age"])


## (char weight 0..1, height scale) for a burn age.
static func look_at_age(age: float) -> Vector2:
	if age >= REGROW_END:
		return Vector2(0.0, 1.0)
	var charred := smoothstep(0.0, 3.0, age)
	var life := smoothstep(REGROW_START, REGROW_END, age)
	var weight := charred * (1.0 - life)
	# The husk sags a little while charred, then stands back up as it greens.
	var height := lerpf(1.0, 0.86, charred) if life <= 0.0 else lerpf(0.86, 1.0, life)
	return Vector2(weight, height)


func _apply_cell(cell: Vector2i, age: float) -> void:
	if not detail.tree_slots.has(cell):
		return
	var look := look_at_age(age)
	if burns.has(cell) and burns[cell]["scar"]:
		look = look_at_age(BURN_TIME)
	var burning := age < BURN_TIME
	for slot: Array in detail.tree_slots[cell]:
		var mm := detail.slot_multimesh(slot)
		if mm == null:
			continue
		var index: int = slot[2]
		if index >= mm.instance_count:
			continue
		var base := detail.slot_base(slot)
		if not TerrainDetail3D.TINTED_KINDS.has(int(slot[1])):
			continue
		var xf := Transform3D(base.basis * Basis.from_scale(Vector3(1.0, look.y, 1.0)), base.origin)
		mm.set_instance_transform(index, xf)
		if mm.use_colors:
			var tint := detail.slot_tint(slot, cell)
			var charred := tint.lerp(CHAR_COLOR, look.x)
			if burning:
				# Glowing embers in the crown while the fire is live.
				var glow := 0.5 + 0.5 * sin(age * 9.0 + base.origin.x * 40.0)
				charred = charred.lerp(EMBER_COLOR, 0.35 * glow * (1.0 - age / BURN_TIME))
			mm.set_instance_color(index, charred)


func _update_fx(cell: Vector2i, burn: Dictionary) -> void:
	var age: float = burn["age"]
	var wants := age < SMOKE_TIME and _surface_view and detail.tree_slots.has(cell)
	var fx: Node3D = burn["fx"]
	if not wants:
		if fx != null:
			_release_fx(burn)
		return
	if fx == null:
		fx = _acquire_fx()
		if fx == null:
			return
		burn["fx"] = fx
		var base := detail.slot_base(detail.tree_slots[cell][0])
		fx.position = base.origin
	var fire: GPUParticles3D = fx.get_meta("fire")
	var smoke: GPUParticles3D = fx.get_meta("smoke")
	var light: OmniLight3D = fx.get_meta("light") if fx.has_meta("light") else null  # none on low quality
	fire.emitting = age < BURN_TIME
	smoke.emitting = age < SMOKE_TIME - 2.0
	if light != null:
		var k := clampf(1.0 - age / BURN_TIME, 0.0, 1.0)
		light.visible = k > 0.0
		light.light_energy = (1.1 + 0.45 * sin(age * 23.0) * sin(age * 7.0)) * k


func _acquire_fx() -> Node3D:
	var fx: Node3D = null
	if not _fx_pool.is_empty():
		fx = _fx_pool.pop_back()
	else:
		if get_child_count() >= MAX_FX:
			return null
		fx = _build_fx()
		add_child(fx)
	fx.visible = true
	(fx.get_meta("fire") as GPUParticles3D).restart()
	(fx.get_meta("smoke") as GPUParticles3D).restart()
	return fx


func _release_fx(burn: Dictionary) -> void:
	var fx: Node3D = burn["fx"]
	if fx == null:
		return
	burn["fx"] = null
	(fx.get_meta("fire") as GPUParticles3D).emitting = false
	(fx.get_meta("smoke") as GPUParticles3D).emitting = false
	fx.visible = false
	_fx_pool.append(fx)


func _build_fx() -> Node3D:
	var fx := Node3D.new()
	fx.name = "TreeFire"
	var fire := _particles(44, 0.85, Vector3(0.0, 0.7, 0.0), 0.1, 0.17,
		_ramp([Color(1.0, 0.92, 0.5, 1.0), Color(1.0, 0.5, 0.12, 0.95), Color(0.75, 0.16, 0.04, 0.6), Color(0.2, 0.08, 0.05, 0.0)]),
		true)
	fire.position.y = 0.12
	fx.add_child(fire)
	var smoke := _particles(14, 2.6, Vector3(0.05, 0.32, 0.0), 0.12, 0.3,
		_ramp([Color(0.25, 0.22, 0.2, 0.0), Color(0.2, 0.18, 0.17, 0.5), Color(0.35, 0.34, 0.34, 0.25), Color(0.5, 0.5, 0.52, 0.0)]),
		false)
	smoke.position.y = 0.2
	fx.add_child(smoke)
	fx.set_meta("fire", fire)
	fx.set_meta("smoke", smoke)
	if ArtStyle3D.quality != ArtStyle3D.Quality.POTATO:
		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.55, 0.2)
		light.omni_range = 0.9
		light.light_energy = 1.1
		light.position.y = 0.22
		fx.add_child(light)
		fx.set_meta("light", light)
	return fx


static func _ramp(colors: Array) -> GradientTexture1D:
	var g := Gradient.new()
	var offsets := PackedFloat32Array()
	var cols := PackedColorArray()
	for i in range(colors.size()):
		offsets.append(float(i) / float(colors.size() - 1))
		cols.append(colors[i])
	g.offsets = offsets
	g.colors = cols
	var tex := GradientTexture1D.new()
	tex.gradient = g
	return tex


static func _soft_texture() -> GradientTexture2D:
	if _flame_tex == null:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
		g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.45), Color(1, 1, 1, 0)])
		_flame_tex = GradientTexture2D.new()
		_flame_tex.gradient = g
		_flame_tex.fill = GradientTexture2D.FILL_RADIAL
		_flame_tex.fill_from = Vector2(0.5, 0.5)
		_flame_tex.fill_to = Vector2(1.0, 0.5)
		_flame_tex.width = 32
		_flame_tex.height = 32
	return _flame_tex


static func _particles(amount: int, lifetime: float, velocity: Vector3, size_min: float, size_max: float, ramp: GradientTexture1D, additive: bool) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = maxi(4, int(amount * ArtStyle3D.particle_mult()))
	p.lifetime = lifetime
	p.local_coords = false
	p.emitting = false
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.1 if additive else 0.07
	pm.direction = velocity.normalized()
	pm.spread = 14.0
	pm.initial_velocity_min = velocity.length() * 0.6
	pm.initial_velocity_max = velocity.length() * 1.1
	pm.gravity = Vector3(0.0, 0.12, 0.0)
	pm.scale_min = 1.0
	pm.scale_max = size_max / size_min
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.6))
	curve.add_point(Vector2(0.35, 1.0))
	curve.add_point(Vector2(1.0, 0.35 if additive else 1.6))
	var curve_tex := CurveTexture.new()
	curve_tex.curve = curve
	pm.scale_curve = curve_tex
	pm.color_ramp = ramp
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(size_min, size_min)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = _soft_texture()
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	if additive:
		ArtStyle3D.apply_emission(mat, Color(1.0, 0.55, 0.2), 1.6)
	quad.material = mat
	p.draw_pass_1 = quad
	p.visibility_aabb = AABB(Vector3(-1, -0.2, -1), Vector3(2, 3, 2))
	return p
