## Seeded noninteractive scenery behind the playable band: a snowfield that
## rolls up into foothills and one continuous, eroded mountain massif, plus
## pine forest at its feet and a dressed snowfield in front of the board. The massif is a single deterministic height
## function (a field of seeded peaks with ridge arms, domain warp and ridged
## erosion noise) tessellated into RIDGE_LAYERS depth bands that share their
## border vertices, so the range has real saddles, spurs and valleys instead of
## separate cones. Everything stays outside playable cells and is hidden
## underground. Presentation only.
class_name Backdrop3D
extends Node3D

const CELL_WORLD: float = 0.32
const GROUND_Y: float = -0.28
const RIDGE_LAYERS: int = 3
## Grid step of the massif tessellation (Potato uses the coarse step).
const MASSIF_STEP: float = 0.2
const MASSIF_STEP_COARSE: float = 0.45
const MASSIF_DEPTH: float = 18.0
const MASSIF_SIDE: float = 11.0
## How much of the smooth normal is mixed into the facet normal: facets keep
## the low-poly house style, the blend keeps slopes from looking like paper.
const NORMAL_SMOOTHING: float = 0.7
const PINE_TRIES: int = 1500
const FOREGROUND_TRIES: int = 1300
const FOREGROUND_DEPTH: float = 7.5
const FOREST_GAP: float = 0.85
const PINES: Array[String] = ["foliage_pine_tall", "foliage_pine_broad"]
## The volcano: a lone stratovolcano standing in front of the massif at
## midfield (both sides see it). It owns the crater the eruption's meteors
## launch from and the lava channels that flood the foothills (Volcano3D).
const VOLCANO_X: float = 0.0
const VOLCANO_BACK: float = 6.4
const VOLCANO_HEIGHT: float = 3.5
const VOLCANO_RADIUS: float = 4.8
const CRATER_RADIUS: float = 0.62
const CRATER_DEPTH: float = 0.34

var layout_log: Array[Dictionary] = []
var detail_log: Array[Dictionary] = []
var foreground_log: Array[Dictionary] = []
var _seed: int = 0
var _underground: bool = false
var _rear_z: float = 0.0
var _large_forms: Node3D
var _details: Node3D
var _vertex_material: StandardMaterial3D
## Peaks bucketed by whole world units of x, so height samples stay cheap.
var _peak_buckets: Dictionary = {}
var _warp := FastNoiseLite.new()
var _erosion := FastNoiseLite.new()
var _volcano: Volcano3D


func setup(grid: GridWorld) -> void:
	_seed = maxi(grid.map_seed, 0)
	for child in get_children():
		child.free()
	layout_log.clear()
	_peak_buckets.clear()
	detail_log.clear()
	foreground_log.clear()
	_large_forms = Node3D.new()
	_large_forms.name = "LargeForms"
	add_child(_large_forms)
	_details = Node3D.new()
	_details.name = "Details"
	add_child(_details)
	_vertex_material = StandardMaterial3D.new()
	_vertex_material.vertex_color_use_as_albedo = true
	_vertex_material.vertex_color_is_srgb = true
	_vertex_material.roughness = ArtStyle3D.MATERIAL_ROUGHNESS
	_warp.seed = _seed * 17 + 71
	_warp.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_warp.frequency = 0.32
	_warp.fractal_octaves = 2
	_erosion.seed = _seed * 23 + 133
	_erosion.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_erosion.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_erosion.frequency = 0.26
	_erosion.fractal_octaves = 2
	_rear_z = (GridWorld.SURFACE_TOP - 1) * CELL_WORLD - 0.6
	var min_x := (GridWorld.X_MIN - 1) * CELL_WORLD
	var max_x := (GridWorld.X_MAX + 2) * CELL_WORLD
	_build_ground(min_x, max_x)
	_place_peaks(min_x, max_x)
	_build_massif(min_x, max_x)
	_build_distant_pines(min_x, max_x)
	_build_foreground(min_x, max_x)
	_build_valley_mist(min_x, max_x)
	_volcano = Volcano3D.new()
	_volcano.name = "Volcano3D"
	add_child(_volcano)
	_volcano.build(self)
	apply_quality()
	set_underground_view(_underground)


func set_underground_view(underground: bool) -> void:
	_underground = underground
	visible = not underground


func apply_quality() -> void:
	if _details != null:
		_details.visible = ArtStyle3D.detail_enabled()
	if _volcano != null:
		_volcano.apply_quality()


## Center of the volcano's base on the snowfield (backdrop-local).
func volcano_center() -> Vector3:
	return Vector3(VOLCANO_X, GROUND_Y, _rear_z - VOLCANO_BACK)


## Crater floor at the summit (backdrop-local).
func volcano_crater() -> Vector3:
	var c := volcano_center()
	return Vector3(c.x, height_at(c.x, c.z), c.z)


func get_volcano() -> Volcano3D:
	return _volcano


## Height of the volcano cone above GROUND_Y: a concave stratovolcano profile
## (steep summit, long gentle apron), gullied flanks and a summit crater bowl.
func _volcano_height(x: float, z: float) -> float:
	var c := volcano_center()
	var dx := x - c.x
	var dz := z - c.z
	var d := sqrt(dx * dx + dz * dz)
	if d >= VOLCANO_RADIUS:
		return 0.0
	var t := 1.0 - d / VOLCANO_RADIUS
	var h := VOLCANO_HEIGHT * pow(t, 1.75)
	# Radial gullies, strongest mid-slope.
	var ang := atan2(dz, dx)
	h *= 1.0 + 0.05 * sin(ang * 11.0 + _warp.get_noise_2d(x * 2.0, z * 2.0) * 2.0) * smoothstep(0.1, 0.5, t) * (1.0 - t)
	# Crater bowl.
	var rim := CRATER_RADIUS * 1.25
	if d < rim:
		var k := d / rim
		h -= CRATER_DEPTH * (1.0 - k * k)
	return h


func layout_signature() -> Dictionary:
	return {"mountains": layout_log.duplicate(true), "pines": detail_log.duplicate(true),
		"foreground": foreground_log.duplicate(true)}


static func snowfield_color() -> Color:
	# Closer in value to the board's snow so the playable band blends into the
	# landscape instead of reading as a bright strip on a dark plate.
	return MapTheme3D.color("snow_shadow").lerp(MapTheme3D.color("night"), 0.42)


func _build_ground(min_x: float, max_x: float) -> void:
	var ground := MeshInstance3D.new()
	ground.name = "GroundSkirt"
	var plane := PlaneMesh.new()
	# Reaches well past the camera's southern pan limit so no void edge shows.
	plane.size = Vector2(max_x - min_x + 60.0, 70.0)
	ground.mesh = plane
	ground.position = Vector3((min_x + max_x) * 0.5, GROUND_Y - 0.01, 0.0)
	ground.set_material_override(ArtStyle3D.get_material(snowfield_color()))
	_large_forms.add_child(ground)


## Three staggered rows of peaks, taller with distance.
func _place_peaks(min_x: float, max_x: float) -> void:
	for layer in range(RIDGE_LAYERS):
		var rng := RandomNumberGenerator.new()
		rng.seed = _seed + 700 + layer * 101
		var x := min_x - MASSIF_SIDE + rng.randf_range(0.0, 2.0)
		while x < max_x + MASSIF_SIDE:
			var height := rng.randf_range(0.9, 1.9) + layer * 0.8
			var radius := height * rng.randf_range(0.98, 1.2)
			var z := _rear_z - 5.0 - layer * 4.1 + rng.randf_range(-0.5, 0.5)
			layout_log.append({
				"layer": layer, "x": x, "z": z, "height": height, "radius": radius,
				"arms": rng.randi_range(3, 5), "phase": rng.randf() * TAU,
				"front_z": z + radius, "back_z": z - radius,
			})
			for bucket in range(floori(x - radius * 1.3), floori(x + radius * 1.3) + 1):
				if not _peak_buckets.has(bucket):
					_peak_buckets[bucket] = []
				(_peak_buckets[bucket] as Array).append(layout_log.back())
			x += radius * rng.randf_range(0.95, 1.45)


## World height of the backdrop at a point (GROUND_Y on the flat snowfield).
func height_at(x: float, z: float) -> float:
	var behind := _rear_z - z
	if behind <= 0.0:
		return GROUND_Y
	var wx := x + _warp.get_noise_2d(x, z) * 0.55
	var wz := z + _warp.get_noise_2d(x + 91.0, z - 37.0) * 0.55
	var best := 0.0
	var second := 0.0
	for peak: Dictionary in _peak_buckets.get(floori(wx), []):
		var radius: float = peak["radius"]
		var dx: float = wx - float(peak["x"])
		if absf(dx) > radius * 1.3:
			continue
		var dz: float = wz - float(peak["z"])
		if absf(dz) > radius * 1.3:
			continue
		# Ridge arms: the footprint bulges along a few spurs per peak.
		var reach := radius * (1.0 + 0.24 * cos(atan2(dz, dx) * float(peak["arms"]) + float(peak["phase"])))
		var t := 1.0 - sqrt(dx * dx + dz * dz) / reach
		if t <= 0.0:
			continue
		var h: float = float(peak["height"]) * pow(t, 1.15)
		if h > best:
			second = best
			best = h
		elif h > second:
			second = h
	# Overlapping flanks pile up a little, which makes saddles between peaks.
	var mass := best + second * 0.2
	var ridged := _erosion.get_noise_2d(x, z)
	mass *= 1.0 + 0.13 * ridged
	# Foothill swell between the board and the first peaks.
	var swell := (0.5 + 0.5 * _warp.get_noise_2d(x * 0.6 - 20.0, z * 0.6)) * 0.34
	# The volcano stands alone: the massif opens up around it.
	var c := volcano_center()
	var vd := Vector2(x - c.x, z - c.z).length()
	mass *= lerpf(0.25, 1.0, smoothstep(VOLCANO_RADIUS * 0.55, VOLCANO_RADIUS * 1.3, vd))
	var land := (mass + swell) * smoothstep(0.0, 3.2, behind)
	return GROUND_Y + maxf(land, _volcano_height(x, z) + swell * smoothstep(0.0, 3.2, behind) * 0.5)


func _build_massif(min_x: float, max_x: float) -> void:
	var step := MASSIF_STEP if ArtStyle3D.detail_enabled() else MASSIF_STEP_COARSE
	var x0 := min_x - MASSIF_SIDE
	var cols := int(ceil((max_x - min_x + MASSIF_SIDE * 2.0) / step))
	var rows := int(ceil(MASSIF_DEPTH / step))
	var points: Array[PackedVector3Array] = []
	for row in range(rows + 1):
		var line := PackedVector3Array()
		line.resize(cols + 1)
		for col in range(cols + 1):
			# Jittered lattice: no visible grid rows in the facets.
			var id := Vector2i(col, row)
			var px := x0 + col * step
			var pz := _rear_z - row * step
			if row > 0:
				px += (ArtStyle3D.cell_hash(id, 611) - 0.5) * step * 0.45
				pz += (ArtStyle3D.cell_hash(id, 612) - 0.5) * step * 0.45
			line[col] = Vector3(px, height_at(px, pz), pz)
		points.append(line)
	var normals: Array[PackedVector3Array] = []
	for row in range(rows + 1):
		var line := PackedVector3Array()
		line.resize(cols + 1)
		for col in range(cols + 1):
			var ex := points[row][mini(col + 1, cols)] - points[row][maxi(col - 1, 0)]
			var ez := points[maxi(row - 1, 0)][col] - points[mini(row + 1, rows)][col]
			line[col] = ez.cross(ex).normalized()
		normals.append(line)
	for layer in range(RIDGE_LAYERS):
		var verts := PackedVector3Array()
		var norms := PackedVector3Array()
		var colors := PackedColorArray()
		for row in range(rows * layer / RIDGE_LAYERS, rows * (layer + 1) / RIDGE_LAYERS):
			for col in range(cols):
				var a := Vector2i(col, row)
				var b := Vector2i(col + 1, row)
				var c := Vector2i(col + 1, row + 1)
				var d := Vector2i(col, row + 1)
				var tris := [[a, d, c], [a, c, b]] if (col + row) % 2 == 0 else [[a, d, b], [b, d, c]]
				for tri in tris:
					_add_facet(points, normals, tri, verts, norms, colors)
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = norms
		arrays[Mesh.ARRAY_COLOR] = colors
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var ridge := MeshInstance3D.new()
		ridge.name = "Ridge_%d" % layer
		ridge.mesh = mesh
		ridge.set_material_override(_vertex_material)
		_large_forms.add_child(ridge)


func _add_facet(points: Array[PackedVector3Array], normals: Array[PackedVector3Array], tri: Array,
		verts: PackedVector3Array, norms: PackedVector3Array, colors: PackedColorArray) -> void:
	var a: Vector3 = points[tri[0].y][tri[0].x]
	var b: Vector3 = points[tri[1].y][tri[1].x]
	var c: Vector3 = points[tri[2].y][tri[2].x]
	var face := (c - a).cross(b - a).normalized()
	if face.y < 0.0:
		face = -face
	var shade := ArtStyle3D.cell_hash(tri[0], 613 + (tri[1] as Vector2i).x % 2)
	for id: Vector2i in tri:
		verts.append(points[id.y][id.x])
		var smooth_normal: Vector3 = normals[id.y][id.x]
		norms.append(face.lerp(smooth_normal, NORMAL_SMOOTHING).normalized())
		# Snow follows the land (smooth normal), with a slight facet lean so
		# the snow line breaks along facets.
		colors.append(_ground_color(points[id.y][id.x], smooth_normal.lerp(face, 0.35), shade))


## Snow caps the summits and settles on gentle ground; steep flanks below the
## snow line expose banded rock. Distance fades the far rows toward the haze.
func _ground_color(point: Vector3, normal: Vector3, shade: float) -> Color:
	var height := point.y - GROUND_Y
	var field := snowfield_color()
	var band := 0.5 + 0.5 * sin(point.y * 7.0 + _warp.get_noise_2d(point.x, point.z) * 3.0)
	var rock: Color = ArtStyle3D.PALETTE.rock.lerp(ArtStyle3D.PALETTE.steel, 0.1 + 0.4 * band)
	rock = rock.darkened(0.14 * shade)
	var snow: Color = MapTheme3D.color("snow_shadow").lerp(MapTheme3D.color("snow"), smoothstep(0.8, 2.4, height))
	var line := 1.25 + 0.35 * _warp.get_noise_2d(point.x * 1.7, point.z * 1.7)
	var cover := smoothstep(line - 0.18, line + 0.3, height + (normal.y - 0.62) * 1.5)
	var mountain := rock.lerp(snow, clampf(cover, 0.0, 1.0))
	var color := field.lerp(mountain, smoothstep(0.2, 0.62, height))
	# Volcano: dark basalt and ash, snow only in the lower gullies, a rusty
	# scorched summit around the crater.
	var vc := volcano_center()
	var vd := Vector2(point.x - vc.x, point.z - vc.z).length()
	var vol := 1.0 - smoothstep(VOLCANO_RADIUS * 0.5, VOLCANO_RADIUS * 1.02, vd)
	if vol > 0.0:
		var basalt := Color(0.17, 0.145, 0.15).lerp(Color(0.26, 0.22, 0.22), band * 0.6).darkened(0.2 * shade)
		var scorch := Color(0.34, 0.16, 0.1)
		basalt = basalt.lerp(scorch, smoothstep(VOLCANO_RADIUS * 0.22, CRATER_RADIUS, vd) * 0.75)
		var gully := 0.5 + 0.5 * sin(atan2(point.z - vc.z, point.x - vc.x) * 11.0 + _warp.get_noise_2d(point.x * 2.0, point.z * 2.0) * 2.0)
		var snow_low := smoothstep(0.55, 0.9, gully) * (1.0 - smoothstep(0.9, 1.9, height)) * smoothstep(0.75, 0.95, normal.y + 0.25)
		basalt = basalt.lerp(MapTheme3D.color("snow_shadow"), snow_low * 0.85)
		color = color.lerp(basalt, vol)
	var haze := smoothstep(4.0, MASSIF_DEPTH, _rear_z - point.z) * 0.45
	return color.lerp(MapTheme3D.color("night").lerp(MapTheme3D.color("snow_shadow"), 0.12), haze)


## Forest at the foot of the mountains, thinning out toward the tree line.
func _build_distant_pines(min_x: float, max_x: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed + 1701
	var scatter := {}
	for index in range(PINE_TRIES):
		var x := rng.randf_range(min_x - 8.0, max_x + 8.0)
		var z := _rear_z - 0.5 - pow(rng.randf(), 0.8) * 5.0
		var height := rng.randf_range(0.36, 0.8)
		var roll := rng.randf()
		var yaw := rng.randf() * TAU
		# Groves: noise opens clearings between the stands.
		if _warp.get_noise_2d(x * 0.7, z * 0.9 + 55.0) < roll * 0.55 - 0.3:
			continue
		var ground := height_at(x, z)
		if ground - GROUND_Y > 0.95:
			continue
		# No trees on the volcano or in its lava apron.
		if Vector2(x - VOLCANO_X, z - volcano_center().z).length() < VOLCANO_RADIUS * 1.05:
			continue
		if absf(x - VOLCANO_X) < VOLCANO_RADIUS * 1.3 and z > volcano_center().z:
			continue
		_add_scenery(scatter, PINES[index % 2], x, ground - 0.02, z, height, yaw, roll)
		detail_log.append({"x": x, "z": z, "height": height})
	_commit_scenery(scatter, "DistantPines")


## The snowfield between the camera and the board: drifts, groves, boulders,
## shrubs and fallen logs. Tall trees keep FOREST_GAP from the front lane so
## they never cover units from the fixed camera pitch.
func _build_foreground(min_x: float, max_x: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed + 2903
	var front_z := (GridWorld.Y_MIN + 1) * CELL_WORLD
	var scatter := {}
	for index in range(FOREGROUND_TRIES):
		var x := rng.randf_range(min_x - 8.0, max_x + 8.0)
		var depth := rng.randf_range(0.25, FOREGROUND_DEPTH)
		var z := front_z + depth
		var roll := rng.randf()
		var yaw := rng.randf() * TAU
		var size := rng.randf_range(0.75, 1.25)
		var grove := _warp.get_noise_2d(x * 0.8 + 300.0, z * 0.9)
		var key := ""
		var height := 0.0
		if index % 14 == 0:
			key = "foliage_mound"
			height = Foliage3D.HEIGHTS[key] * size * 1.4
		elif grove > roll * 0.6 - 0.12 and depth > FOREST_GAP:
			key = PINES[index % 2]
			height = 0.58 * size
		elif roll > 0.86:
			key = ["foliage_shrub", "foliage_shrub", "foliage_log"][index % 3]
			height = Foliage3D.HEIGHTS[key] * size
		elif roll > 0.8:
			key = ["pack_rock_medium_1", "pack_rock_medium_2", "pack_rock_medium_3"][index % 3]
			height = size * 0.9
		else:
			continue
		# Drifts keep the exact field tint so their rims stay invisible.
		_add_scenery(scatter, key, x, GROUND_Y - 0.01, z, height, yaw, 0.0 if key == "foliage_mound" else roll)
		foreground_log.append({"key": key, "x": x, "z": z, "height": height})
	_commit_scenery(scatter, "Foreground")


const _MIST_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec3 mist_color = vec3(0.78, 0.84, 0.93);
uniform float strength = 0.38;
uniform float drift = 1.0;
varying vec3 wpos;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
float fbm(vec2 p) {
	float v = 0.0; float a = 0.5;
	for (int i = 0; i < 4; i++) { v += a * vnoise(p); p = p * 2.03 + 1.7; a *= 0.5; }
	return v;
}
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	float t = TIME * drift;
	vec2 p = wpos.xz * vec2(0.22, 0.55) + vec2(t * 0.03, 0.0);
	float n = fbm(p + fbm(p * 0.7 - vec2(0.0, t * 0.01)) * 1.4);
	float a = smoothstep(0.38, 0.85, n);
	// Soft edges in both directions (UV spans the strip).
	a *= smoothstep(0.0, 0.25, UV.y) * smoothstep(1.0, 0.7, UV.y);
	a *= smoothstep(0.0, 0.06, UV.x) * smoothstep(1.0, 0.94, UV.x);
	ALBEDO = pow(mist_color, vec3(2.2));
	ALPHA = a * strength;
}
"""


## Low valley mist: drifting translucent sheets lying in the snowfield
## behind the board (at the mountain foot) and in front of it. Kept off the
## playable band so units and fog-of-war never sit under a haze.
func _build_valley_mist(min_x: float, max_x: float) -> void:
	var shader := Shader.new()
	shader.code = _MIST_SHADER
	var front_z := (GridWorld.Y_MIN + 1) * CELL_WORLD + 0.5
	var strips := [
		# [z_near, z_far, height, strength]
		[_rear_z - 0.2, _rear_z - 3.2, 0.22, 0.42],
		[_rear_z - 2.6, _rear_z - 6.5, 0.55, 0.3],
		[front_z + 0.3, front_z + 3.5, 0.18, 0.3],
	]
	for strip in strips:
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter("strength", strip[3])
		mat.set_shader_parameter("drift", 0.0 if ArtStyle3D.quality == ArtStyle3D.Quality.POTATO else 1.0)
		var plane := PlaneMesh.new()
		var depth: float = absf(float(strip[1]) - float(strip[0]))
		plane.size = Vector2(max_x - min_x + 8.0, depth)
		var mi := MeshInstance3D.new()
		mi.name = "ValleyMist"
		mi.mesh = plane
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = Vector3((min_x + max_x) * 0.5, GROUND_Y + float(strip[2]), (float(strip[0]) + float(strip[1])) * 0.5)
		_details.add_child(mi)


func _add_scenery(scatter: Dictionary, key: String, x: float, y: float, z: float, size: float, yaw: float, shade: float) -> void:
	if not scatter.has(key):
		scatter[key] = {"xforms": [] as Array[Transform3D], "colors": [] as Array[Color]}
	var place := Transform3D(Basis.from_euler(Vector3(0.0, yaw, 0.0)).scaled(Vector3.ONE * size), Vector3(x, y, z))
	if not Foliage3D.has_mesh(key):
		place *= TerrainDetail3D._prop_source(key).get("norm", Transform3D.IDENTITY) as Transform3D
	(scatter[key]["xforms"] as Array[Transform3D]).append(place)
	(scatter[key]["colors"] as Array[Color]).append(Color.WHITE.darkened(shade * 0.25))


func _commit_scenery(scatter: Dictionary, label: String) -> void:
	for key: String in scatter:
		var source: Mesh = Foliage3D.mesh(key) if Foliage3D.has_mesh(key) else TerrainDetail3D._prop_source(key).get("mesh")
		if source == null:
			continue
		var node := Foliage3D.multimesh(source, scatter[key]["xforms"], scatter[key]["colors"])
		node.name = "%s_%s" % [label, key]
		_details.add_child(node)
