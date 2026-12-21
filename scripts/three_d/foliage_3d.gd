## Procedural snow-dusted foliage shared by the board scatter (TerrainDetail3D)
## and the scenery around it (Backdrop3D), so a pine on the battlefield and a
## pine at the foot of the mountains are the same tree. Meshes are unit height
## with their base at the origin, cost a few dozen triangles, and carry one
## shared vertex-color material.
class_name Foliage3D
extends RefCounted

## Mesh key -> height in world units at scale 1.
const HEIGHTS := {
	"foliage_pine_tall": 0.60,
	"foliage_pine_broad": 0.47,
	"foliage_pine_slim": 0.68,
	"foliage_shrub": 0.13,
	"foliage_log": 0.09,
	"foliage_mound": 0.10,
}

static var _meshes: Dictionary = {}
static var _material: StandardMaterial3D


## Drops the baked meshes so the next mesh() call re-reads the map theme.
static func clear_cache() -> void:
	_meshes.clear()


static func has_mesh(key: String) -> bool:
	return HEIGHTS.has(key)


static func material() -> StandardMaterial3D:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.vertex_color_use_as_albedo = true
		_material.vertex_color_is_srgb = true
		_material.roughness = ArtStyle3D.MATERIAL_ROUGHNESS
	return _material


static func mesh(key: String) -> ArrayMesh:
	if not _meshes.has(key):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		match key:
			"foliage_pine_tall":
				_pine(st, 5, 0.21, 0.0)
			"foliage_pine_broad":
				_pine(st, 4, 0.33, 0.5)
			"foliage_pine_slim":
				_pine(st, 6, 0.16, 0.25)
			"foliage_shrub":
				_shrub(st)
			"foliage_log":
				_log(st)
			"foliage_mound":
				_mound(st)
		# The mound supplies its own normals so its rim melts into the field.
		if key != "foliage_mound":
			st.generate_normals()
		st.set_material(material())
		_meshes[key] = st.commit()
	return _meshes[key]


## One MultiMesh node for a list of placements (instance color multiplies).
static func multimesh(source: Mesh, xforms: Array[Transform3D], colors: Array[Color] = []) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = not colors.is_empty()
	mm.mesh = source
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])
		if mm.use_colors:
			mm.set_instance_color(i, colors[i])
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	return node


## Trunk plus overlapping skirts with drooping, uneven boughs. Each skirt runs
## from dark needles at the rim to snow near its crown.
static func _pine(st: SurfaceTool, tiers: int, radius: float, phase: float) -> void:
	var bark: Color = ArtStyle3D.PALETTE.wood_dark
	var needles: Color = MapTheme3D.color("pine").darkened(0.15)
	var frost: Color = MapTheme3D.color("snow_shadow").lerp(MapTheme3D.color("snow"), 0.35)
	_skirt(st, 0.0, 0.24, 0.045, 0.0, 5, phase, bark, bark)
	for tier in range(tiers):
		var t := float(tier) / tiers
		var base := lerpf(0.12, 0.74, t)
		var top := minf(base + lerpf(0.42, 0.26, t), 1.0) if tier < tiers - 1 else 1.0
		_skirt(st, base, top, radius * lerpf(1.0, 0.36, t), 0.035, 10, phase + tier * 0.45,
			needles.lightened(0.05 * t), needles.lerp(frost, lerpf(0.45, 0.95, t)))


## Cone whose rim alternates between long drooping boughs and short ones.
static func _skirt(st: SurfaceTool, y0: float, y1: float, radius: float, droop: float, sides: int, phase: float, rim: Color, tip: Color) -> void:
	for side in range(sides):
		var points: Array[Vector3] = []
		for corner: int in [side, side + 1]:
			var long: bool = corner % 2 == 0 or droop == 0.0
			var angle := phase + TAU * corner / sides
			var r := radius if long else radius * 0.74
			points.append(Vector3(cos(angle) * r, y0 - (droop if long else 0.0), sin(angle) * r))
		st.set_color(tip)
		st.add_vertex(Vector3(0.0, y1, 0.0))
		st.set_color(rim)
		st.add_vertex(points[0])
		st.set_color(rim)
		st.add_vertex(points[1])


## Three squat evergreen clumps with a little snow on their crowns.
static func _shrub(st: SurfaceTool) -> void:
	var leaf: Color = MapTheme3D.color("pine").lerp(ArtStyle3D.PALETTE.wood, 0.22)
	var crown: Color = leaf.lerp(MapTheme3D.color("snow_shadow"), 0.5)
	for clump: Vector4 in [Vector4(0.0, 0.0, 0.85, 1.0), Vector4(0.72, 0.25, 0.6, 0.7), Vector4(-0.35, 0.65, 0.55, 0.6)]:
		var part := SurfaceTool.new()
		part.begin(Mesh.PRIMITIVE_TRIANGLES)
		_skirt(part, 0.12, 0.72, 1.0, 0.12, 10, clump.x * 3.0, leaf.darkened(0.2), leaf)
		_skirt(part, 0.42, 1.0, 0.68, 0.1, 10, clump.x * 3.0 + 0.5, leaf, crown)
		# Copy vertex by vertex: SurfaceTool.append_from() into an empty tool
		# drops the COLOR channel, which rendered every shrub black.
		_append_colored(st, part.commit_to_arrays(), Transform3D(
			Basis.from_scale(Vector3(clump.z, clump.w, clump.z)), Vector3(clump.x, 0.0, clump.y)))


static func _append_colored(st: SurfaceTool, arrays: Array, xform: Transform3D) -> void:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var order: PackedInt32Array = indices
	if order.is_empty():
		order.resize(verts.size())
		for i in verts.size():
			order[i] = i
	var nbasis := xform.basis.inverse().transposed()
	for i in order:
		if i < colors.size():
			st.set_color(colors[i])
		if i < normals.size():
			st.set_normal((nbasis * normals[i]).normalized())
		st.add_vertex(xform * verts[i])


## Wide snowdrift: a bell profile whose rim matches the snowfield exactly.
static func _mound(st: SurfaceTool) -> void:
	const SIDES := 14
	const RADIUS := 6.0
	var field := Backdrop3D.snowfield_color()
	var crest := field.lerp(MapTheme3D.color("snow_shadow"), 0.16)
	var rings: Array[Vector2] = [Vector2(1.0, 0.0), Vector2(0.78, 0.1), Vector2(0.55, 0.38), Vector2(0.3, 0.78), Vector2(0.0, 1.0)]
	for ring in range(rings.size() - 1):
		for side in range(SIDES):
			for step: Vector2i in [Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(0, 0), Vector2i(1, 1), Vector2i(1, 0)]:
				var angle := TAU * (side + step.y) / SIDES
				var profile := rings[ring + step.x]
				var wobble := 0.8 + 0.2 * sin(angle * 2.0 + 1.0) + 0.08 * sin(angle * 3.0)
				var out := Vector3(cos(angle), 0.0, sin(angle))
				var lean := 0.35 * sin(profile.x * PI)
				st.set_normal((Vector3.UP + out * lean).normalized())
				st.set_color(field.lerp(crest, profile.y))
				st.add_vertex(out * (RADIUS * profile.x * wobble) + Vector3.UP * profile.y)


## Fallen trunk lying along x, snow along its upper side.
static func _log(st: SurfaceTool) -> void:
	st.set_smooth_group(-1)
	var bark: Color = ArtStyle3D.PALETTE.wood
	var snow: Color = MapTheme3D.color("snow_shadow").lerp(MapTheme3D.color("snow"), 0.4)
	const SIDES := 8
	const HALF := 2.3
	for side in range(SIDES):
		var a0 := TAU * (side + 0.5) / SIDES
		var a1 := TAU * (side + 1.5) / SIDES
		var p0 := Vector3(0.0, 0.5 + 0.5 * sin(a0), 0.5 * cos(a0))
		var p1 := Vector3(0.0, 0.5 + 0.5 * sin(a1), 0.5 * cos(a1))
		var left := Vector3(-HALF, 0.0, 0.0)
		var right := Vector3(HALF, 0.0, 0.0)
		var color := snow if sin((a0 + a1) * 0.5) > 0.95 else bark
		for v: Vector3 in [p0 + left, p1 + left, p1 + right, p0 + left, p1 + right, p0 + right]:
			st.set_color(color)
			st.add_vertex(v)
		for v: Vector3 in [Vector3(HALF, 0.5, 0.0), p0 + right, p1 + right]:
			st.set_color(bark.lightened(0.15))
			st.add_vertex(v)
		for v: Vector3 in [Vector3(-HALF, 0.5, 0.0), p1 + left, p0 + left]:
			st.set_color(bark.lightened(0.15))
			st.add_vertex(v)
