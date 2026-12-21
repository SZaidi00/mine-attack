## Underground rock mesher (split out of Terrain3D, 2026-12 underground pass 2).
##
## Builds the extruded undug-rock geometry for one chunk: a lattice of shared
## top corners (so neighboring cells and chunks stay watertight), each cell
## top raised into a low boulder dome, and walls toward open cells that run
## top -> bulging mid -> splayed foot instead of one flat slab, so tunnels read
## as carved rock rather than stacked blocks. Normals are averaged over shared
## vertex positions (soft shading on walls and shoulders); floors and seams
## from Terrain3D go through add_face() and are smoothed the same way.
##
## Every point is derived from the lattice corner id or the cell position
## (deterministic hashes), so rebuilds and pinned seeds replay identical rock.
class_name RockMesher3D
extends RefCounted

const WALL_SLOPE: float = 0.075
const ROCK_JITTER: float = 0.022
const ROCK_SALT := 921
## Corners touching open space drop toward the tunnel: rounded shoulders.
const SHOULDER_DROP: float = 0.045
## Wall mid-row: how far the profile bulges out into the tunnel (convex rock).
const WALL_BULGE: float = 0.03
## Feet splay into the tunnel a little, with jitter, so the floor line wanders.
const FOOT_SPLAY: float = 0.022
const FOOT_JITTER: float = 0.014
## Cell-top dome: center rises by up to this much (stays under the fog layer).
const DOME_RISE: float = 0.018
## Shading: lip catches light, foot sinks into ambient occlusion.
const LIP_LIGHTEN: float = 0.16
const MID_DARKEN: float = 0.18
const FOOT_DARKEN: float = 0.5

var cols: int
var rows: int
var stride: int
var verts := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
## Top corners, feet and wall mid points per lattice corner of the chunk.
var _tops := PackedVector3Array()
var _feet := PackedVector3Array()
var _push := PackedVector3Array()  # unit-ish direction into the solid side
var _base: Dictionary = {}  # chunk key -> jittered lattice before pull-back
var _open := PackedByteArray()
var _scan_origin := Vector2i.ZERO
## Optional per-lattice-corner colors (alpha 0 = no blend at that corner).
## Terrain3D fills them with the average of the rock cells meeting there, so
## neighboring cells shade into each other instead of reading as tiles.
var corner_colors := PackedColorArray()


func _init(chunk_cols: int, chunk_rows: int) -> void:
	cols = chunk_cols
	rows = chunk_rows
	stride = chunk_cols + 2


func clear() -> void:
	verts.clear()
	normals.clear()
	colors.clear()


func is_empty() -> bool:
	return verts.is_empty()


## Lattice for a chunk given its open/solid scan (stride cols+2, one-cell
## border, origin = chunk start - 1).
func compute_corners(key: Vector2i, x_start: int, y_start: int, open: PackedByteArray, scan_origin: Vector2i) -> void:
	_open = open
	_scan_origin = scan_origin
	if not _base.has(key):
		_base[key] = _jittered(x_start, y_start)
	_tops = (_base[key] as PackedVector3Array).duplicate()
	var n := (cols + 1) * (rows + 1)
	_feet.resize(n)
	_push.resize(n)
	for dy in range(rows + 1):
		for dx in range(cols + 1):
			var i := dy * (cols + 1) + dx
			var lattice := Vector3(x_start + dx, 0.0, y_start + dy) * HeightField3D.CELL_WORLD
			_feet[i] = lattice
			_push[i] = Vector3.ZERO
			# Scan index of the cell down-right of the corner; the others touch it.
			var at := (dy + 1) * stride + dx + 1
			var nw := open[at - stride - 1]
			var ne := open[at - stride]
			var sw := open[at - 1]
			var se := open[at]
			var count := nw + ne + sw + se
			if count == 0:
				continue
			var push := Vector3(clampi(nw + sw - ne - se, -1, 1), 0.0, clampi(nw + ne - sw - se, -1, 1))
			_push[i] = push
			var id := Vector2i(x_start + dx, y_start + dy)
			var drop := SHOULDER_DROP * (0.6 + 0.4 * ArtStyle3D.cell_hash(id, ROCK_SALT + 4)) * minf(float(count), 2.0) * 0.5
			_tops[i] += push * WALL_SLOPE + Vector3(0.0, -drop, 0.0)
			var jitter := Vector3(ArtStyle3D.cell_hash(id, ROCK_SALT + 5) - 0.5, 0.0,
				ArtStyle3D.cell_hash(id, ROCK_SALT + 6) - 0.5) * 2.0 * FOOT_JITTER
			_feet[i] = lattice - push * FOOT_SPLAY + jitter


func _jittered(x_start: int, y_start: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	for y in range(y_start, y_start + rows + 1):
		for x in range(x_start, x_start + cols + 1):
			var id := Vector2i(x, y)
			var jitter := Vector3(
				ArtStyle3D.cell_hash(id, ROCK_SALT + 1) - 0.5,
				ArtStyle3D.cell_hash(id, ROCK_SALT + 2) - 0.5,
				ArtStyle3D.cell_hash(id, ROCK_SALT + 3) - 0.5) * 2.0 * ROCK_JITTER
			out.append(Vector3(x * HeightField3D.CELL_WORLD, Presentation3D.ROCK_HEIGHT,
				y * HeightField3D.CELL_WORLD) + jitter)
	return out


## One undug cell: a domed rough top plus a carved wall toward each open
## neighbor.
func add_block(pos: Vector2i, color: Color) -> void:
	var local := pos - _scan_origin - Vector2i.ONE
	var c := local.y * (cols + 1) + local.x
	var i00 := c
	var i10 := c + 1
	var i01 := c + cols + 1
	var i11 := c + cols + 2
	var t00 := _tops[i00]
	var t10 := _tops[i10]
	var t01 := _tops[i01]
	var t11 := _tops[i11]
	var center := (t00 + t10 + t01 + t11) * 0.25 \
		+ Vector3(0.0, DOME_RISE * (0.35 + 0.65 * ArtStyle3D.cell_hash(pos, ROCK_SALT + 7)), 0.0)
	# The crown keeps the cell's own color (ore tint, depth band); the rim
	# corners take the blended lattice color.
	var crown := color.lightened(0.06)
	var c00 := _corner_color(i00, color)
	var c10 := _corner_color(i10, color)
	var c01 := _corner_color(i01, color)
	var c11 := _corner_color(i11, color)
	add_tri(t00, t10, center, c00, c10, crown)
	add_tri(t10, t11, center, c10, c11, crown)
	add_tri(t11, t01, center, c11, c01, crown)
	add_tri(t01, t00, center, c01, c00, crown)
	var at := (local.y + 1) * stride + local.x + 1
	if _open[at + stride] | _open[at - stride] | _open[at + 1] | _open[at - 1] == 0:
		return
	if _open[at + stride] != 0:
		_add_wall(i01, i11, color)
	if _open[at - stride] != 0:
		_add_wall(i10, i00, color)
	if _open[at + 1] != 0:
		_add_wall(i11, i10, color)
	if _open[at - 1] != 0:
		_add_wall(i00, i01, color)


func _corner_color(i: int, fallback: Color) -> Color:
	if i >= corner_colors.size():
		return fallback
	var c := corner_colors[i]
	return fallback if c.a <= 0.0 else Color(c.r, c.g, c.b, 1.0)


## Wall between lattice corners a and b: top -> bulge -> foot, two bands.
func _add_wall(a: int, b: int, color: Color) -> void:
	var lip := color.lightened(LIP_LIGHTEN)
	var mid_col := color.darkened(MID_DARKEN)
	var foot := color.darkened(FOOT_DARKEN)
	var ma := _mid(a)
	var mb := _mid(b)
	add_face(_tops[a], _tops[b], mb, ma, lip, mid_col)
	add_face(ma, mb, _feet[b], _feet[a], mid_col, foot)


## Mid point of a corner's wall profile — shared by both walls meeting there.
func _mid(i: int) -> Vector3:
	var top := _tops[i]
	var foot := _feet[i]
	var m := top.lerp(foot, 0.55)
	var dir := _push[i]
	if dir != Vector3.ZERO:
		m -= dir.normalized() * WALL_BULGE
	return m


func add_tri(a: Vector3, b: Vector3, c: Vector3, ca: Color, cb: Color, cc: Color) -> void:
	var n := (a - c).cross(a - b).normalized()
	verts.append_array([a, b, c])
	normals.append_array([n, n, n])
	colors.append_array([ca, cb, cc])


## Quad a-b-c-d (clockwise seen from its front); a/b and c/d share a color.
func add_face(a: Vector3, b: Vector3, c: Vector3, d: Vector3, ab: Color, cd: Color) -> void:
	var n1 := (a - c).cross(a - b).normalized()
	var n2 := (a - d).cross(a - c).normalized()
	verts.append_array([a, b, c, a, c, d])
	normals.append_array([n1, n1, n1, n2, n2, n2])
	colors.append_array([ab, ab, cd, ab, cd, cd])


## Floor ambient occlusion at a lattice corner: 0 in open space, up to 1
## where the corner is wedged between rock (the 4 cells touching it).
func corner_occlusion(cell: Vector2i, corner: Vector2i) -> float:
	var at := (cell.y - _scan_origin.y + corner.y) * stride + (cell.x - _scan_origin.x + corner.x)
	var solid := 4 - (_open[at - stride - 1] + _open[at - stride] + _open[at - 1] + _open[at])
	return clampf(float(solid) / 2.0, 0.0, 1.0)


## Average normals over vertices that share a position (soft rock shading).
## Flat floors keep pointing up because every face touching them does;
## sharp creases between a wall and the floor soften into a rounded foot.
func smooth_normals() -> void:
	var sums := {}
	for i in range(verts.size()):
		var k := _key(verts[i])
		sums[k] = (sums.get(k, Vector3.ZERO) as Vector3) + normals[i]
	for i in range(verts.size()):
		var s: Vector3 = sums[_key(verts[i])]
		if s.length_squared() > 0.000001:
			normals[i] = s.normalized()


static func _key(v: Vector3) -> Vector3i:
	return Vector3i(roundi(v.x * 4096.0), roundi(v.y * 4096.0), roundi(v.z * 4096.0))


func build_mesh() -> ArrayMesh:
	smooth_normals()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
