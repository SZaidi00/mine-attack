## Underground atmosphere + treasure-cave dressing, split out of
## TerrainDetail3D (which calls collect() from its plan-13 underground pass).
##
## Per fog-visible underground cell it adds:
##   - glowing fungus clumps at the foot of rock faces that border a tunnel —
##     sparse in shallow layers, commoner deeper, thick inside opened caves;
##   - dripstones: small stalactites hanging off rock lips over tunnels, and
##     stalagmites around the edges of opened cave floors;
##   - treasure gems on opened-cave treasure tiles (caches amber/gold, gem
##     veins violet), which TerrainDetail3D then skips in its ore pass.
## Sealed caves are ordinary rock in the sim, so nothing here can reveal one.
## Everything is hashed per cell (deterministic per seed), decorative only.
class_name CaveDetail3D
extends RefCounted

## underground_log kinds this pass writes (TerrainDetail3D._add_cave_meshes).
const LOG_KINDS: Array[String] = ["fungus", "dripstone", "cache", "gem"]
const SALT_FUNGUS := 1300
const SALT_FUNGUS_N := 1301
const SALT_STALACTITE := 1310
const SALT_STALAGMITE := 1320
const FUNGUS_BASE_CHANCE: float = 0.03
const FUNGUS_PER_LAYER: float = 0.025
const FUNGUS_CAVE_CHANCE: float = 0.75
const STALACTITE_CHANCE: float = 0.12
const STALACTITE_CAVE_CHANCE: float = 0.6
const STALAGMITE_CHANCE: float = 0.55

const FUNGUS_SHALLOW := Color(0.55, 0.95, 0.45)
const FUNGUS_DEEP := Color(0.3, 0.9, 0.95)
const DRIPSTONE := Color(0.3, 0.27, 0.25)
const CACHE_TINT := Color(1.0, 0.78, 0.3)
const GEM_TINT := Color(0.72, 0.42, 1.0)

const _DIRS: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]

## Output arrays (transforms + colors) for one chunk.
var fungus_xf: Array[Transform3D] = []
var fungus_col: Array[Color] = []
var drip_xf: Array[Transform3D] = []
var drip_col: Array[Color] = []
var cache_xf: Array[Transform3D] = []
var cache_col: Array[Color] = []
var gem_xf: Array[Transform3D] = []
var gem_col: Array[Color] = []

var _grid: GridWorld
var _salt: int
var _half: float


func _init(grid: GridWorld, seed_salt: int) -> void:
	_grid = grid
	_salt = seed_salt
	_half = GridWorld.CELL_SIZE * 0.5 * TerrainDetail3D.WORLD_SCALE


## True when the ore pass should leave this tile to the gem pass.
static func is_shown_treasure(grid: GridWorld, pos: Vector2i) -> bool:
	return grid._caves != null and grid._caves.treasure_shown(pos)


## One visible underground cell that still holds rock or ore.
func add_cell(pos: Vector2i, cell: GridWorld.Cell, cx: float, cz: float) -> void:
	if cell.treasure != 0 and _grid._caves.treasure_shown(pos):
		_add_gems(pos, cell, cx, cz)
		return
	if cell.type != GridWorld.CellType.DIRT and cell.type != GridWorld.CellType.MAGMA_ROCK:
		return
	for dir in _DIRS:
		var n: Vector2i = pos + dir
		if n.y <= GridWorld.Y_MIN or n.y > GridWorld.LAST_ROW or _grid.has_cell(n):
			continue
		var in_cave: bool = _grid._caves.opened_cave_at(n) >= 0
		_maybe_fungus(pos, cell.layer, dir, in_cave, cx, cz)
		_maybe_stalactite(pos, dir, in_cave, cx, cz)


## One visible, hollow cell of an opened cave: stalagmites hug its corners.
func add_cave_floor(pos: Vector2i, cx: float, cz: float) -> void:
	for i in range(2):
		if _hash(pos, SALT_STALAGMITE + i) >= STALAGMITE_CHANCE:
			continue
		# Corners only, so the cave's middle stays walkable-looking.
		var sx := -1.0 if _hash(pos, SALT_STALAGMITE + 10 + i) < 0.5 else 1.0
		var sz := -1.0 if _hash(pos, SALT_STALAGMITE + 20 + i) < 0.5 else 1.0
		var h := lerpf(0.09, 0.17, _hash(pos, SALT_STALAGMITE + 30 + i))
		var r := lerpf(0.025, 0.04, _hash(pos, SALT_STALAGMITE + 40 + i))
		var at := Vector3(cx + sx * _half * 0.68, h * 0.5, cz + sz * _half * 0.68)
		drip_xf.append(Transform3D(Basis.from_scale(Vector3(r, h, r)), at))
		drip_col.append(DRIPSTONE.lightened(_hash(pos, SALT_STALAGMITE + 50 + i) * 0.15))


func _maybe_fungus(pos: Vector2i, layer: int, dir: Vector2i, in_cave: bool, cx: float, cz: float) -> void:
	var chance: float = FUNGUS_CAVE_CHANCE if in_cave else FUNGUS_BASE_CHANCE + FUNGUS_PER_LAYER * layer
	var salt: int = SALT_FUNGUS + dir.x * 3 + dir.y * 7
	if _hash(pos, salt) >= chance:
		return
	# Clump sits on the tunnel floor just past the wall foot.
	var edge := Vector3(cx + dir.x * (_half + 0.04), 0.0, cz + dir.y * (_half + 0.04))
	var along := Vector3(absf(dir.y), 0.0, absf(dir.x))
	var tint: Color = FUNGUS_SHALLOW.lerp(FUNGUS_DEEP, clampf((layer - 1) / 6.0, 0.0, 1.0))
	var caps: int = 2 + int(_hash(pos, SALT_FUNGUS_N + salt) * 2.999)
	for i in range(caps):
		var r := lerpf(0.018, 0.04, _hash(pos, salt + 40 + i))
		var off := (_hash(pos, salt + 50 + i) - 0.5) * _half * 1.4
		var out := _hash(pos, salt + 60 + i) * 0.035
		var at := edge + along * off + Vector3(dir.x, 0.0, dir.y) * out + Vector3(0.0, r * 0.35, 0.0)
		fungus_xf.append(Transform3D(Basis.from_scale(Vector3(r, r * 0.6, r)), at))
		fungus_col.append(tint.lerp(Color.WHITE, _hash(pos, salt + 70 + i) * 0.2))


func _maybe_stalactite(pos: Vector2i, dir: Vector2i, in_cave: bool, cx: float, cz: float) -> void:
	var salt: int = SALT_STALACTITE + dir.x * 3 + dir.y * 7
	if _hash(pos, salt) >= (STALACTITE_CAVE_CHANCE if in_cave else STALACTITE_CHANCE):
		return
	var along := Vector3(absf(dir.y), 0.0, absf(dir.x))
	var count: int = 1 + int(in_cave and _hash(pos, salt + 1) < 0.5)
	for i in range(count):
		var h := lerpf(0.05, 0.1, _hash(pos, salt + 10 + i))
		var r := lerpf(0.01, 0.018, _hash(pos, salt + 20 + i))
		var off := (_hash(pos, salt + 30 + i) - 0.5) * _half * 1.2
		var lip := Vector3(cx + dir.x * (_half + 0.012), Presentation3D.rock_height - h * 0.5, cz + dir.y * (_half + 0.012))
		# A cone flipped tip-down, hanging off the rock lip.
		var basis := Basis(Vector3.RIGHT, PI) * Basis.from_scale(Vector3(r, h, r))
		drip_xf.append(Transform3D(basis, lip + along * off))
		drip_col.append(DRIPSTONE.darkened(_hash(pos, salt + 40 + i) * 0.2))


func _add_gems(pos: Vector2i, cell: GridWorld.Cell, cx: float, cz: float) -> void:
	var gem: bool = cell.treasure == GridCaves.Treasure.GEM
	var left := 1.0
	if cell.coin_value > 0:
		left = clampf(float(cell.coin_remaining) / float(cell.coin_value), 0.0, 1.0)
	var count := 4 + int(_hash(pos, 3) * 1.999)
	for i in range(count):
		var h := lerpf(0.18, 0.32, _hash(pos, 20 + i)) * lerpf(0.5, 1.0, left)
		var r := lerpf(0.05, 0.08, _hash(pos, 30 + i))
		var ox := (_hash(pos, 40 + i) - 0.5) * 0.18
		var oz := (_hash(pos, 50 + i) - 0.5) * 0.18
		var lean := Vector3(oz, 0.0, -ox) * 4.0
		var basis := Basis.from_euler(Vector3(lean.x, _hash(pos, 60 + i) * TAU, lean.z)) * Basis.from_scale(Vector3(r, h, r))
		var xf := Transform3D(basis, Vector3(cx + ox, Presentation3D.rock_height + h * 0.35, cz + oz))
		var tint: Color = (GEM_TINT if gem else CACHE_TINT).lerp(Color.WHITE, _hash(pos, 70 + i) * 0.3)
		if gem:
			gem_xf.append(xf)
			gem_col.append(tint)
		else:
			cache_xf.append(xf)
			cache_col.append(tint)


func _hash(pos: Vector2i, salt: int) -> float:
	return ArtStyle3D.cell_hash(pos, salt + _salt)


## Unlit glowing caps: unshaded vertex color reads as bioluminescence in the
## dark without adding lights; kept under the lantern emission tier.
static var _fungus_mat: StandardMaterial3D
static var _cache_mat: StandardMaterial3D
static var _gem_mat: StandardMaterial3D
static var _cap: SphereMesh


static func cap_mesh() -> SphereMesh:
	if _cap == null:
		_cap = SphereMesh.new()
		_cap.radius = 1.0
		_cap.height = 1.0
		_cap.radial_segments = 8
		_cap.rings = 4
		_cap.is_hemisphere = true
	return _cap


static func fungus_material() -> StandardMaterial3D:
	if _fungus_mat == null:
		_fungus_mat = StandardMaterial3D.new()
		_fungus_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_fungus_mat.vertex_color_use_as_albedo = true
		_fungus_mat.vertex_color_is_srgb = true
	return _fungus_mat


static func treasure_material(gem: bool) -> StandardMaterial3D:
	var mat: StandardMaterial3D = _gem_mat if gem else _cache_mat
	if mat == null:
		mat = StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.vertex_color_is_srgb = true
		mat.roughness = 0.2
		mat.metallic_specular = 0.9
		ArtStyle3D.apply_emission(mat, GEM_TINT if gem else CACHE_TINT, 0.9)
		if gem:
			_gem_mat = mat
		else:
			_cache_mat = mat
	return mat
