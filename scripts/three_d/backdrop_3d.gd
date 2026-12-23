## Seeded noninteractive scenery around the playable valley: one continuous,
## eroded mountain range that rises straight from the valley's irregular
## outline (GridWorld.mountain_cells, ValleyMask) on the back and both sides,
## the midfield stratovolcano behind it, and a low ridge in front of row 0 —
## the battlefield sits in a valley ringed by mountains. Pine forest climbs
## the lower slopes; the front ridge is dressed with drifts, groves and rocks.
## The range is a single deterministic height function: distance outside the
## valley (a chamfer distance field over the cells) shapes a steep foot that
## rises above the fog layer within a cell, then foothills and a field of
## seeded peaks with ridge arms, domain warp and ridged erosion noise. It is
## tessellated in blocks for culling. Everything stays outside playable cells
## and is hidden underground. Presentation only.
class_name Backdrop3D
extends Node3D

const CELL_WORLD: float = 0.32
const GROUND_Y: float = -0.28
const RIDGE_LAYERS: int = 3
## Grid step of the massif tessellation (Potato uses the coarse step).
const MASSIF_STEP: float = 0.2
const MASSIF_STEP_COARSE: float = 0.45
## Quads per mesh block side (frustum culling granularity).
const MASSIF_BLOCK: int = 48
## How far the range reaches behind / beside / in front of the board.
const MASSIF_DEPTH: float = 18.0
const MASSIF_SIDE: float = 12.0
const FRONT_DEPTH: float = 8.0
## Valley-distance field padding, in cells (covers the massif extent).
const FIELD_PAD_SIDE: int = 42
const FIELD_PAD_BACK: int = 60
const FIELD_PAD_FRONT: int = 27
## The board's surface level relative to GROUND_Y (terrain y = 0).
const BOARD_LIFT: float = 0.28
## Spacing of the seeded peak lattice around the valley.
const PEAK_SPACING: float = 2.3
## The front ridge (between the camera and row 0) stays this fraction of the
## back range's height so it never hides the front rows.
const FRONT_SCALE: float = 0.22
## How much of the smooth normal is mixed into the facet normal: facets keep
## the low-poly house style, the blend keeps slopes from looking like paper.
const NORMAL_SMOOTHING: float = 0.7
const PINE_TRIES: int = 2600
const FOREGROUND_TRIES: int = 1300
const FOREGROUND_DEPTH: float = 7.5
const FOREST_GAP: float = 1.4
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
## Mist streams rolling off the ridges into the valley: one entry per stream
## (source/tip in world x/z, width), for tests.
var stream_log: Array[Dictionary] = []
## 0 = calm wisps, 1 = a storm is about to break / raging: the streams
## thicken, reach farther into the valley and run faster. Driven from
## WeatherManager's schedule; the only advance warning of a snowstorm in 3D.
var storm_surge: float = 0.0
var _stream_materials: Array[ShaderMaterial] = []
var _seed: int = 0
var _underground: bool = false
var _rear_z: float = 0.0
var _large_forms: Node3D
var _details: Node3D
var _vertex_material: StandardMaterial3D
## Peaks bucketed by whole world units (Vector2i(x, z) -> PackedInt32Array of
## indices into the flat _peak_* tables), so height samples only test the few
## peaks that can reach them.
var _peak_buckets: Dictionary = {}
var _peak_x := PackedFloat64Array()
var _peak_z := PackedFloat64Array()
var _peak_radius := PackedFloat64Array()
var _peak_height := PackedFloat64Array()
var _peak_arms := PackedFloat64Array()
var _peak_phase := PackedFloat64Array()
var _no_peaks := PackedInt32Array()
## Chamfer distance (in cells) from each field cell to the nearest valley
## cell, row-major over _field_origin / _field_size.
var _field := PackedFloat32Array()
var _field_origin := Vector2i.ZERO
var _field_size := Vector2i.ZERO
## World z of the valley's front edge (the bottom of row 0).
var _front_z: float = 0.0
var _min_x: float = 0.0
var _max_x: float = 0.0
var _warp := FastNoiseLite.new()
var _erosion := FastNoiseLite.new()
var _volcano: Volcano3D


func setup(grid: GridWorld) -> void:
	_seed = maxi(grid.map_seed, 0)
	for child in get_children():
		child.free()
	layout_log.clear()
	_peak_buckets.clear()
	# (Packed arrays are values: clear each member, not a loop copy.)
	_peak_x.clear()
	_peak_z.clear()
	_peak_radius.clear()
	_peak_height.clear()
	_peak_arms.clear()
	_peak_phase.clear()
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
	_front_z = (GridWorld.Y_MIN + 1) * CELL_WORLD
	var min_x := GridWorld.X_MIN * CELL_WORLD
	var max_x := (GridWorld.X_MAX + 1) * CELL_WORLD
	_min_x = min_x
	_max_x = max_x
	# Load-time laps (BENCH mode only; a flag check otherwise).
	var t := Time.get_ticks_usec()
	_build_valley_field(grid)
	t = Probe3D.lap("load_backdrop_field", t)
	_build_ground(min_x, max_x)
	_place_peaks(min_x, max_x)
	t = Probe3D.lap("load_backdrop_peaks", t)
	_build_massif(min_x, max_x)
	t = Probe3D.lap("load_backdrop_massif", t)
	_build_distant_pines(min_x, max_x)
	t = Probe3D.lap("load_backdrop_pines", t)
	_build_foreground(min_x, max_x)
	t = Probe3D.lap("load_backdrop_foreground", t)
	_build_valley_mist(min_x, max_x)
	_build_mist_streams(grid)
	t = Probe3D.lap("load_backdrop_mist", t)
	_volcano = Volcano3D.new()
	_volcano.name = "Volcano3D"
	add_child(_volcano)
	_volcano.build(self)
	t = Probe3D.lap("load_backdrop_volcano", t)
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


## Distance field over the cells around the board: 0 on valley cells (the
## surface band minus mountain cells), else the chamfer distance in cells to
## the nearest one. Two-pass 3-4 chamfer, so it is cheap at load.
func _build_valley_field(grid: GridWorld) -> void:
	_field_origin = Vector2i(GridWorld.X_MIN - FIELD_PAD_SIDE, GridWorld.SURFACE_TOP - FIELD_PAD_BACK)
	_field_size = Vector2i(GridWorld.X_MAX - GridWorld.X_MIN + 1 + FIELD_PAD_SIDE * 2,
		GridWorld.SURFACE_ROWS + FIELD_PAD_BACK + FIELD_PAD_FRONT)
	var w := _field_size.x
	var h := _field_size.y
	var big := 1.0e9
	_field.resize(w * h)
	for iy in range(h):
		var y := _field_origin.y + iy
		var surface := y >= GridWorld.SURFACE_TOP and y <= GridWorld.Y_MIN
		for ix in range(w):
			var x := _field_origin.x + ix
			var valley := surface and x >= GridWorld.X_MIN and x <= GridWorld.X_MAX \
				and not grid.is_mountain(Vector2i(x, y))
			_field[iy * w + ix] = 0.0 if valley else big
	const A := 1.0
	const D := 1.4142
	for iy in range(h):
		for ix in range(w):
			var i := iy * w + ix
			var v := _field[i]
			if v == 0.0:
				continue
			if ix > 0:
				v = minf(v, _field[i - 1] + A)
			if iy > 0:
				v = minf(v, _field[i - w] + A)
				if ix > 0:
					v = minf(v, _field[i - w - 1] + D)
				if ix < w - 1:
					v = minf(v, _field[i - w + 1] + D)
			_field[i] = v
	for iy in range(h - 1, -1, -1):
		for ix in range(w - 1, -1, -1):
			var i := iy * w + ix
			var v := _field[i]
			if v == 0.0:
				continue
			if ix < w - 1:
				v = minf(v, _field[i + 1] + A)
			if iy < h - 1:
				v = minf(v, _field[i + w] + A)
				if ix < w - 1:
					v = minf(v, _field[i + w + 1] + D)
				if ix > 0:
					v = minf(v, _field[i + w - 1] + D)
			_field[i] = v


## World distance from a point to the valley's edge: <= 0 over valley cells,
## growing outward through the mountains (bilinear over cell centers).
func valley_distance(x: float, z: float) -> float:
	if _field_size.x == 0:
		return 0.0
	var fx := x / CELL_WORLD - 0.5 - _field_origin.x
	var fz := z / CELL_WORLD - 0.5 - _field_origin.y
	var extra := 0.0
	var cx := clampf(fx, 0.0, _field_size.x - 1.001)
	var cz := clampf(fz, 0.0, _field_size.y - 1.001)
	extra = Vector2(fx - cx, fz - cz).length()
	var ix := int(cx)
	var iz := int(cz)
	var tx := cx - ix
	var tz := cz - iz
	var w := _field_size.x
	var i := iz * w + ix
	var top := lerpf(_field[i], _field[i + 1], tx)
	var bottom := lerpf(_field[i + w], _field[i + w + 1], tx)
	# Cell centers of the valley read 0; the valley edge sits half a cell out.
	return (lerpf(top, bottom, tz) + extra - 0.5) * CELL_WORLD


## A jittered lattice of peaks over the mountains around the valley, taller
## with distance from the valley; none in front of the board (the front ridge
## stays low).
func _place_peaks(min_x: float, max_x: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed + 700
	var z := _rear_z - MASSIF_DEPTH
	while z < _front_z:
		var x := min_x - MASSIF_SIDE
		while x < max_x + MASSIF_SIDE:
			var px := x + rng.randf_range(-0.45, 0.45) * PEAK_SPACING
			var pz := z + rng.randf_range(-0.45, 0.45) * PEAK_SPACING
			var lift := rng.randf_range(1.0, 2.1)
			var radius_roll := rng.randf_range(0.8, 1.0)
			var arms := rng.randi_range(3, 5)
			var phase := rng.randf() * TAU
			x += PEAK_SPACING
			var dist := valley_distance(px, pz)
			if dist < 1.1 or pz > _front_z - 0.4:
				continue
			var height := lift + 0.55 * clampf((dist - 1.5) / 3.0, 0.0, 3.0)
			var radius := height * radius_roll
			var layer := clampi(int((dist - 1.1) / 4.0), 0, RIDGE_LAYERS - 1)
			layout_log.append({
				"layer": layer, "x": px, "z": pz, "height": height, "radius": radius,
				"arms": arms, "phase": phase, "front_z": pz + radius, "back_z": pz - radius,
			})
			# Flat peak table for height_at (perf: no Dictionary reads per
			# sample); doubles, so heights match the layout_log values.
			var peak_index := _peak_x.size()
			_peak_x.append(px)
			_peak_z.append(pz)
			_peak_radius.append(radius)
			_peak_height.append(height)
			_peak_arms.append(float(arms))
			_peak_phase.append(phase)
			var reach := radius * 1.3
			for bx in range(floori(px - reach), floori(px + reach) + 1):
				for bz in range(floori(pz - reach), floori(pz + reach) + 1):
					var key := Vector2i(bx, bz)
					if not _peak_buckets.has(key):
						_peak_buckets[key] = PackedInt32Array()
					var bucket: PackedInt32Array = _peak_buckets[key]
					bucket.append(peak_index)
					_peak_buckets[key] = bucket
		z += PEAK_SPACING


## World height of the backdrop at a point: just under the board on valley
## cells; outside, a steep foot that climbs over the fog layer within about a
## cell, foothills, and the peak field (low in front of the board).
func height_at(x: float, z: float) -> float:
	return _height_at_dist(x, z, valley_distance(x, z))


## height_at() for a point whose valley_distance() the caller already has.
func _height_at_dist(x: float, z: float, dist: float) -> float:
	if dist <= 0.0:
		return GROUND_Y + BOARD_LIFT - 0.08
	var wx := x + _warp.get_noise_2d(x, z) * 0.55
	var wz := z + _warp.get_noise_2d(x + 91.0, z - 37.0) * 0.55
	var best := 0.0
	var second := 0.0
	for k: int in _peak_buckets.get(Vector2i(floori(wx), floori(wz)), _no_peaks):
		var radius: float = _peak_radius[k]
		var dx: float = wx - _peak_x[k]
		if absf(dx) > radius * 1.3:
			continue
		var dz: float = wz - _peak_z[k]
		if absf(dz) > radius * 1.3:
			continue
		# Ridge arms: the footprint bulges along a few spurs per peak.
		var reach := radius * (1.0 + 0.24 * cos(atan2(dz, dx) * _peak_arms[k] + _peak_phase[k]))
		var t := 1.0 - sqrt(dx * dx + dz * dz) / reach
		if t <= 0.0:
			continue
		var h: float = _peak_height[k] * pow(t, 1.15)
		if h > best:
			second = best
			best = h
		elif h > second:
			second = h
	# Overlapping flanks pile up a little, which makes saddles between peaks.
	var mass := best + second * 0.2
	var ridged := _erosion.get_noise_2d(x, z)
	mass *= 1.0 + 0.13 * ridged
	# The volcano stands alone: the massif opens up around it.
	var c := volcano_center()
	var vd := Vector2(x - c.x, z - c.z).length()
	mass *= lerpf(0.25, 1.0, smoothstep(VOLCANO_RADIUS * 0.55, VOLCANO_RADIUS * 1.3, vd))
	# ...and sits in a low basin of its own, so the cone towers and its lava
	# runs downhill onto the flats.
	var basin := lerpf(0.2, 1.0, smoothstep(VOLCANO_RADIUS * 0.8, VOLCANO_RADIUS * 1.6, vd))
	var swell := (0.5 + 0.5 * _warp.get_noise_2d(x * 0.6 - 20.0, z * 0.6)) * 0.34
	var land := BOARD_LIFT - 0.08 + _foot(dist) * basin + (mass + swell) * smoothstep(0.6, 3.2, dist)
	# In front of row 0 the range drops to a low ridge (no fog to cover there,
	# and it must not hide the front rows from the camera).
	var front := smoothstep(_front_z + 0.05, _front_z + 0.7, z)
	if front > 0.0:
		var ridge := BOARD_LIFT - 0.08 + 0.42 * smoothstep(0.05, 1.4, dist) + (mass + swell) * FRONT_SCALE * smoothstep(0.6, 3.2, dist)
		land = lerpf(land, ridge, front)
	return GROUND_Y + maxf(land, _volcano_height(x, z) + swell * 0.5)


## Steep foot out of the valley floor (over the fog layer within about a
## cell), then rolling foothills; the peaks stand on top of it.
static func _foot(dist: float) -> float:
	return 0.75 * smoothstep(0.0, 0.5, dist) + 0.9 * smoothstep(0.4, 3.0, dist)


func _build_massif(min_x: float, max_x: float) -> void:
	var step := MASSIF_STEP if ArtStyle3D.detail_enabled() else MASSIF_STEP_COARSE
	var x0 := min_x - MASSIF_SIDE
	# Rows run from the front edge back (-z), which keeps the facet winding
	# and the smoothed normals facing up.
	var z0 := _front_z + FRONT_DEPTH
	var cols := int(ceil((max_x - min_x + MASSIF_SIDE * 2.0) / step))
	var rows := int(ceil((z0 - (_rear_z - MASSIF_DEPTH)) / step))
	var points: Array[PackedVector3Array] = []
	var inside: Array[PackedByteArray] = []
	_begin_point_colors((rows + 1) * (cols + 1))
	for row in range(rows + 1):
		var line := PackedVector3Array()
		line.resize(cols + 1)
		var flags := PackedByteArray()
		flags.resize(cols + 1)
		for col in range(cols + 1):
			# Jittered lattice: no visible grid rows in the facets.
			var id := Vector2i(col, row)
			var px := x0 + col * step + (ArtStyle3D.cell_hash(id, 611) - 0.5) * step * 0.45
			var pz := z0 - row * step + (ArtStyle3D.cell_hash(id, 612) - 0.5) * step * 0.45
			# Perf: one valley-distance sample per lattice point serves the
			# height, the under-the-board flag and the colour inputs.
			var dist := valley_distance(px, pz)
			var point := Vector3(px, _height_at_dist(px, pz, dist), pz)
			line[col] = point
			flags[col] = 1 if dist < -CELL_WORLD * 0.4 else 0
			# Quads wholly under the board are skipped, so their corners need
			# no colour inputs (the whole board interior, about a sixth of
			# the lattice).
			if not flags[col] or row == 0 or col == 0 or row == rows or col == cols:
				_store_point_color(row * (cols + 1) + col, point, dist)
		points.append(line)
		inside.append(flags)
	# Interior corners of skipped quads may still border a kept quad.
	for row in range(1, rows):
		for col in range(1, cols):
			if inside[row][col] and not (inside[row - 1][col - 1] and inside[row - 1][col] and inside[row - 1][col + 1] \
					and inside[row][col - 1] and inside[row][col + 1] \
					and inside[row + 1][col - 1] and inside[row + 1][col] and inside[row + 1][col + 1]):
				var p := points[row][col]
				_store_point_color(row * (cols + 1) + col, p, valley_distance(p.x, p.z))
	var normals: Array[PackedVector3Array] = []
	for row in range(rows + 1):
		var line := PackedVector3Array()
		line.resize(cols + 1)
		for col in range(cols + 1):
			var ex := points[row][mini(col + 1, cols)] - points[row][maxi(col - 1, 0)]
			var ez := points[maxi(row - 1, 0)][col] - points[mini(row + 1, rows)][col]
			line[col] = ez.cross(ex).normalized()
		normals.append(line)
	var stride := cols + 1
	for block_row in range(0, rows, MASSIF_BLOCK):
		for block_col in range(0, cols, MASSIF_BLOCK):
			var verts := PackedVector3Array()
			var norms := PackedVector3Array()
			var colors := PackedColorArray()
			for row in range(block_row, mini(block_row + MASSIF_BLOCK, rows)):
				for col in range(block_col, mini(block_col + MASSIF_BLOCK, cols)):
					# Quads wholly under the board are never seen.
					if inside[row][col] and inside[row][col + 1] and inside[row + 1][col] and inside[row + 1][col + 1]:
						continue
					var a := Vector2i(col, row)
					var b := Vector2i(col + 1, row)
					var c := Vector2i(col + 1, row + 1)
					var d := Vector2i(col, row + 1)
					if (col + row) % 2 == 0:
						_add_facet(points, normals, stride, a, d, c, verts, norms, colors)
						_add_facet(points, normals, stride, a, c, b, verts, norms, colors)
					else:
						_add_facet(points, normals, stride, a, d, b, verts, norms, colors)
						_add_facet(points, normals, stride, b, d, c, verts, norms, colors)
			if verts.is_empty():
				continue
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = verts
			arrays[Mesh.ARRAY_NORMAL] = norms
			arrays[Mesh.ARRAY_COLOR] = colors
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			var ridge := MeshInstance3D.new()
			ridge.name = "Ridge_%d_%d" % [block_row / MASSIF_BLOCK, block_col / MASSIF_BLOCK]
			ridge.mesh = mesh
			ridge.set_material_override(_vertex_material)
			_large_forms.add_child(ridge)
	_end_point_colors()


func _add_facet(points: Array[PackedVector3Array], normals: Array[PackedVector3Array], stride: int,
		ia: Vector2i, ib: Vector2i, ic: Vector2i,
		verts: PackedVector3Array, norms: PackedVector3Array, colors: PackedColorArray) -> void:
	var a: Vector3 = points[ia.y][ia.x]
	var b: Vector3 = points[ib.y][ib.x]
	var c: Vector3 = points[ic.y][ic.x]
	var face := (c - a).cross(b - a).normalized()
	if face.y < 0.0:
		face = -face
	var shade := ArtStyle3D.cell_hash(ia, 613 + ib.x % 2)
	for id: Vector2i in [ia, ib, ic]:
		verts.append(points[id.y][id.x])
		var smooth_normal: Vector3 = normals[id.y][id.x]
		norms.append(face.lerp(smooth_normal, NORMAL_SMOOTHING).normalized())
		# Snow follows the land (smooth normal), with a slight facet lean so
		# the snow line breaks along facets.
		colors.append(_point_color(id.y * stride + id.x, smooth_normal.lerp(face, 0.35).y, shade))


## Massif colouring, split for load time (perf pass, 2026-12): everything in
## _ground_color() that depends only on the lattice point (valley distance,
## noise bands, palette lerps) is stored once per point here; _point_color()
## finishes it per facet corner with the facet's normal and shade. The split
## does the same float operations in the same order, so the colours match
## _ground_color() exactly (tests/test_perf_mountain.gd).
var _pc_rock := PackedColorArray()
var _pc_snow := PackedColorArray()
var _pc_basalt := PackedColorArray()
## Per point: height, snow line, field->mountain mix, volcano weight, scorch
## mix, gully snow factor, haze (PC_STRIDE floats each).
var _pc_vals := PackedFloat64Array()
const PC_STRIDE: int = 7
var _pc_field := Color()
var _pc_haze := Color()
var _pc_snow_shadow := Color()


func _begin_point_colors(count: int) -> void:
	_pc_rock.resize(count)
	_pc_snow.resize(count)
	_pc_basalt.resize(count)
	_pc_vals.resize(count * PC_STRIDE)
	_pc_field = snowfield_color()
	_pc_snow_shadow = MapTheme3D.color("snow_shadow")
	_pc_haze = MapTheme3D.color("night").lerp(_pc_snow_shadow, 0.12)


func _end_point_colors() -> void:
	_pc_rock = PackedColorArray()
	_pc_snow = PackedColorArray()
	_pc_basalt = PackedColorArray()
	_pc_vals = PackedFloat64Array()


func _store_point_color(i: int, point: Vector3, dist: float) -> void:
	var height := point.y - GROUND_Y - BOARD_LIFT - _foot(dist) * 0.6
	var band := 0.5 + 0.5 * sin(point.y * 7.0 + _warp.get_noise_2d(point.x, point.z) * 3.0)
	_pc_rock[i] = ArtStyle3D.PALETTE.rock.lerp(ArtStyle3D.PALETTE.steel, 0.1 + 0.4 * band)
	_pc_snow[i] = _pc_snow_shadow.lerp(MapTheme3D.color("snow"), smoothstep(0.8, 2.4, height))
	var o := i * PC_STRIDE
	_pc_vals[o] = height
	_pc_vals[o + 1] = 1.3 + 0.35 * _warp.get_noise_2d(point.x * 1.7, point.z * 1.7)
	_pc_vals[o + 2] = smoothstep(0.2, 0.62, height)
	var vc := volcano_center()
	var vd := Vector2(point.x - vc.x, point.z - vc.z).length()
	var vol := 1.0 - smoothstep(VOLCANO_RADIUS * 0.5, VOLCANO_RADIUS * 1.02, vd)
	_pc_vals[o + 3] = vol
	if vol > 0.0:
		_pc_basalt[i] = Color(0.17, 0.145, 0.15).lerp(Color(0.26, 0.22, 0.22), band * 0.6)
		_pc_vals[o + 4] = smoothstep(VOLCANO_RADIUS * 0.22, CRATER_RADIUS, vd) * 0.75
		var gully := 0.5 + 0.5 * sin(atan2(point.z - vc.z, point.x - vc.x) * 11.0 + _warp.get_noise_2d(point.x * 2.0, point.z * 2.0) * 2.0)
		_pc_vals[o + 5] = smoothstep(0.55, 0.9, gully) * (1.0 - smoothstep(0.9, 1.9, height))
	_pc_vals[o + 6] = smoothstep(4.0, MASSIF_DEPTH, dist) * 0.45


func _point_color(i: int, normal_y: float, shade: float) -> Color:
	var o := i * PC_STRIDE
	var height: float = _pc_vals[o]
	var line: float = _pc_vals[o + 1]
	var rock: Color = _pc_rock[i].darkened(0.14 * shade)
	var cover := smoothstep(line - 0.18, line + 0.3, height + (normal_y - 0.62) * 1.5)
	var mountain := rock.lerp(_pc_snow[i], clampf(cover, 0.0, 1.0))
	var color := _pc_field.lerp(mountain, _pc_vals[o + 2])
	var vol: float = _pc_vals[o + 3]
	if vol > 0.0:
		var basalt: Color = _pc_basalt[i].darkened(0.2 * shade)
		basalt = basalt.lerp(Color(0.34, 0.16, 0.1), _pc_vals[o + 4])
		var snow_low: float = _pc_vals[o + 5] * smoothstep(0.75, 0.95, normal_y + 0.25)
		basalt = basalt.lerp(_pc_snow_shadow, snow_low * 0.85)
		color = color.lerp(basalt, vol)
	return color.lerp(_pc_haze, _pc_vals[o + 6])


## Snow caps the summits and settles on gentle ground; steep flanks below the
## snow line expose banded rock. Distance fades the far rows toward the haze.
func _ground_color(point: Vector3, normal: Vector3, shade: float) -> Color:
	# Height above the foothill base, so rock and snow band on the peaks the
	# way they did when the range stood on a flat snowfield.
	var dist := valley_distance(point.x, point.z)
	var height := point.y - GROUND_Y - BOARD_LIFT - _foot(dist) * 0.6
	var field := snowfield_color()
	var band := 0.5 + 0.5 * sin(point.y * 7.0 + _warp.get_noise_2d(point.x, point.z) * 3.0)
	var rock: Color = ArtStyle3D.PALETTE.rock.lerp(ArtStyle3D.PALETTE.steel, 0.1 + 0.4 * band)
	rock = rock.darkened(0.14 * shade)
	var snow: Color = MapTheme3D.color("snow_shadow").lerp(MapTheme3D.color("snow"), smoothstep(0.8, 2.4, height))
	var line := 1.3 + 0.35 * _warp.get_noise_2d(point.x * 1.7, point.z * 1.7)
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
	var haze := smoothstep(4.0, MASSIF_DEPTH, dist) * 0.45
	return color.lerp(MapTheme3D.color("night").lerp(MapTheme3D.color("snow_shadow"), 0.12), haze)


## Forest on the lower slopes all around the valley, thinning out toward the
## tree line. Never on valley cells, the volcano, or the front ridge (the
## front dressing owns that).
func _build_distant_pines(min_x: float, max_x: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed + 1701
	var scatter := {}
	for index in range(PINE_TRIES):
		var x := rng.randf_range(min_x - MASSIF_SIDE * 0.7, max_x + MASSIF_SIDE * 0.7)
		var z := rng.randf_range(_rear_z - 7.0, _front_z)
		var height := rng.randf_range(0.36, 0.8)
		var roll := rng.randf()
		var yaw := rng.randf() * TAU
		var dist := valley_distance(x, z)
		if dist < 0.45 or dist > 6.0 or z > _front_z - 0.3:
			continue
		# Groves: noise opens clearings between the stands.
		if _warp.get_noise_2d(x * 0.7, z * 0.9 + 55.0) < roll * 0.55 - 0.3:
			continue
		var ground := height_at(x, z)
		if ground - GROUND_Y > 1.9:
			continue
		# No trees on the volcano or in its lava apron.
		if Vector2(x - VOLCANO_X, z - volcano_center().z).length() < VOLCANO_RADIUS * 1.05:
			continue
		if absf(x - VOLCANO_X) < VOLCANO_RADIUS * 1.3 and z > volcano_center().z:
			continue
		_add_scenery(scatter, PINES[index % 2], x, ground - 0.02, z, height, yaw, roll)
		detail_log.append({"x": x, "z": z, "height": height})
	_commit_scenery(scatter, "DistantPines")


## The low ridge between the camera and the board: drifts, groves, boulders,
## shrubs and fallen logs on its slopes. Tall trees keep FOREST_GAP from the
## front lane so they never cover units from the fixed camera pitch.
func _build_foreground(min_x: float, max_x: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed + 2903
	var scatter := {}
	for index in range(FOREGROUND_TRIES):
		var x := rng.randf_range(min_x - 8.0, max_x + 8.0)
		var depth := rng.randf_range(0.25, FOREGROUND_DEPTH)
		var z := _front_z + depth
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
		if valley_distance(x, z) < 0.1:
			continue
		# Drifts keep the exact field tint so their rims stay invisible.
		_add_scenery(scatter, key, x, height_at(x, z) - 0.01, z, height, yaw, 0.0 if key == "foliage_mound" else roll)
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


## High valley mist: drifting translucent sheets caught between the ridges
## behind the board. Kept off the playable valley so units and fog-of-war
## never sit under a haze.
func _build_valley_mist(min_x: float, max_x: float) -> void:
	var shader := Shader.new()
	shader.code = _MIST_SHADER
	var strips := [
		# [z_near, z_far, height above the board, strength]
		[_rear_z - 2.0, _rear_z - 5.0, 1.0, 0.36],
		[_rear_z - 4.5, _rear_z - 8.5, 1.5, 0.28],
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
		mi.position = Vector3((min_x + max_x) * 0.5, GROUND_Y + BOARD_LIFT + float(strip[2]), (float(strip[0]) + float(strip[1])) * 0.5)
		_details.add_child(mi)


const STREAM_COUNT: int = 5
const STREAM_MIN_GAP: float = 7.0
const STREAM_SEGMENTS: int = 18
## The streams start swelling this many seconds before a storm breaks...
const STREAM_LEAD_SEC: float = 30.0
## ...and take this long to settle back after it ends.
const STREAM_SETTLE_SEC: float = 8.0

const _STREAM_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec3 mist_color = vec3(0.8, 0.86, 0.94);
uniform float strength = 0.42;
uniform float drift = 1.0;
uniform float phase = 0.0;
uniform float surge = 0.0;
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
void fragment() {
	// UV.x across the stream, UV.y from the ridge (0) to the tip (1).
	float t = TIME * drift * 0.05 * (1.0 + 1.4 * surge) + phase;
	vec2 flow = vec2(UV.x * 2.2, UV.y * 5.0 - t * 3.0);
	float n = fbm(flow + fbm(flow * 0.6 + vec2(t, 0.0)) * 1.3);
	// Calm wisps stop short; a coming storm pushes them deep into the valley.
	float reach_len = mix(0.4, 1.0, surge);
	float reach = clamp((reach_len - UV.y) / reach_len, 0.0, 1.0);
	// Fingers: the tip frays as the noise lifts the cutoff.
	float a = smoothstep(0.32 + 0.3 * UV.y / reach_len - 0.12 * surge, 0.8, n);
	// Wide in the middle, tapering toward the tip; soft root on the slope.
	float half_width = mix(0.5, 0.22, UV.y);
	a *= smoothstep(half_width, half_width - 0.2, abs(UV.x - 0.5));
	a *= smoothstep(0.0, 0.3, UV.y) * smoothstep(0.0, 0.35, reach);
	// The front slowly breathes in and out.
	a *= 0.75 + 0.25 * sin(TIME * drift * 0.25 + phase * 6.0);
	ALBEDO = pow(mist_color, vec3(2.2));
	ALPHA = a * strength * mix(0.4, 1.7, surge);
}
"""


## A few streams of mist spill out of gaps in the ridgeline and roll a short
## way into the valley — seeded per map, only at some edges. They drape over
## the mountain foot and settle just above the board; purely decorative (the
## sim's fog of war is untouched), and hidden underground with the backdrop.
func _build_mist_streams(grid: GridWorld) -> void:
	stream_log.clear()
	_stream_materials.clear()
	set_process(false)
	if grid.mountain_cells.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed * 7919 + 4051
	# Valley cells on the back and side edges, with the way into the valley.
	var edges: Array[Dictionary] = []
	for cell: Vector2i in grid.mountain_cells:
		for dir: Vector2i in [Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var inner := cell + dir
			if grid.mountain_cells.has(inner) or not grid.is_surface_row(inner.y):
				continue
			if inner.x < GridWorld.X_MIN or inner.x > GridWorld.X_MAX:
				continue
			edges.append({"cell": inner, "dir": Vector2(dir)})
	if edges.is_empty():
		return
	var shader := Shader.new()
	shader.code = _STREAM_SHADER
	var center := Vector2(0.0, (GridWorld.SURFACE_TOP + GridWorld.Y_MIN) * 0.5 * CELL_WORLD)
	var tries := 0
	while stream_log.size() < STREAM_COUNT and tries < 200:
		tries += 1
		var edge: Dictionary = edges[rng.randi() % edges.size()]
		var cell: Vector2i = edge["cell"]
		var root := Vector2((cell.x + 0.5) * CELL_WORLD, (cell.y + 0.5) * CELL_WORLD)
		var spaced := true
		for other: Dictionary in stream_log:
			if root.distance_to(Vector2(other["x"], other["z"])) < STREAM_MIN_GAP:
				spaced = false
				break
		if not spaced:
			continue
		# Into the valley, leaning a little toward its middle.
		var dir: Vector2 = (edge["dir"] as Vector2 + (center - root).normalized() * 0.45).normalized()
		dir = dir.rotated(rng.randf_range(-0.25, 0.25))
		var length := rng.randf_range(4.5, 8.0)
		var width := rng.randf_range(2.0, 3.2)
		var start := root - dir * 1.6  # begins up on the slope
		var tip := root + dir * length
		var mesh := _stream_mesh(start, tip, width)
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter("phase", rng.randf() * 10.0)
		mat.set_shader_parameter("strength", rng.randf_range(0.34, 0.48))
		mat.set_shader_parameter("drift", 0.0 if ArtStyle3D.quality == ArtStyle3D.Quality.POTATO else 1.0)
		mat.set_shader_parameter("surge", storm_surge)
		# Drawn after the fog-of-war quad (default priority), which would
		# otherwise sort over the mist and swallow it.
		mat.render_priority = 2
		_stream_materials.append(mat)
		var mi := MeshInstance3D.new()
		mi.name = "MistStream"
		mi.mesh = mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		stream_log.append({"x": root.x, "z": root.y, "tip_x": tip.x, "tip_z": tip.y, "width": width})
	set_process(not _stream_materials.is_empty())


func _process(delta: float) -> void:
	set_storm_surge(advance_surge(storm_surge, surge_target(WeatherManager.get_snowstorm_eta()), Presentation3D.real_delta(delta)))


## Where the streams are heading for a storm `eta` seconds out (see
## WeatherManager.get_snowstorm_eta): calm until STREAM_LEAD_SEC before, then
## a slow swell that is full by the time the storm breaks. Pure for tests.
static func surge_target(eta: float) -> float:
	if eta < 0.0:
		return 0.0
	return 1.0 - smoothstep(0.0, STREAM_LEAD_SEC, eta)


## The surge follows its target: up as fast as the schedule asks (so it is
## never late), down over STREAM_SETTLE_SEC after a storm. Pure for tests.
static func advance_surge(current: float, target: float, delta: float) -> float:
	if target >= current:
		return target
	return move_toward(current, target, delta / STREAM_SETTLE_SEC)


func set_storm_surge(value: float) -> void:
	if is_equal_approx(value, storm_surge):
		return
	storm_surge = value
	for mat in _stream_materials:
		mat.set_shader_parameter("surge", value)


## A draped ribbon from start to tip: each row follows the mountain surface
## and settles a little above the valley floor (over the fog layer).
func _stream_mesh(start: Vector2, tip: Vector2, width: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var along := (tip - start)
	var side := Vector2(-along.y, along.x).normalized() * width * 0.5
	# Over the fog-of-war layer (Fog3D.SURFACE_LIFT), so the mist reads as
	# rolling across the dark fog too, not tucked beneath it.
	var floor_y := Fog3D.SURFACE_LIFT + 0.16
	for i in range(STREAM_SEGMENTS + 1):
		var v := float(i) / STREAM_SEGMENTS
		var mid := start + along * v
		for u in [0.0, 1.0]:
			var p: Vector2 = mid + side * (u * 2.0 - 1.0)
			var y := maxf(height_at(p.x, p.y) + 0.12, floor_y)
			st.set_uv(Vector2(u, v))
			st.add_vertex(Vector3(p.x, y, p.y))
	for i in range(STREAM_SEGMENTS):
		var a := i * 2
		st.add_index(a); st.add_index(a + 2); st.add_index(a + 1)
		st.add_index(a + 1); st.add_index(a + 2); st.add_index(a + 3)
	return st.commit()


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
