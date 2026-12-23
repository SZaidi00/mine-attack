class_name OreFaces3D
extends MultiMeshInstance3D

## Gold nuggets on the rock faces around the first-person player. The RTS
## camera reads ore from crystals on top of the rock, which a miner standing
## in the tunnel can never see. Only cells the player's side currently sees or
## remembers get nuggets, so buried ore stays a secret. Presentation only.

const RADIUS_CELLS: int = 8
const REFRESH_SEC: float = 0.25
const PER_FACE: int = 12
const MAX_NUGGETS: int = 900

var _director: FirstPersonDirector
var _timer: float = 0.0


func setup(director: FirstPersonDirector) -> void:
	_director = director


func _ready() -> void:
	var chip := BoxMesh.new()
	chip.size = Vector3(0.026, 0.02, 0.022)
	var gold := Color("#F2A81D")
	chip.material = ArtStyle3D.get_material(gold, gold, 0.28)
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = chip
	multimesh.instance_count = MAX_NUGGETS
	multimesh.visible_instance_count = 0
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The instances move with the player; skip per-refresh bounds work.
	custom_aabb = AABB(Vector3(-40, -1, -20), Vector3(80, 4, 40))


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = REFRESH_SEC
	var b := _director.avatar
	if b == null or not b.is_alive() or not b.unit.is_underground:
		multimesh.visible_instance_count = 0
		return
	_rebuild(b.unit)


func _rebuild(unit: Unit) -> void:
	var grid: GridWorld = unit._grid
	var here: Vector2i = grid.world_to_grid(unit.global_position)
	var n: int = 0
	for dy in range(-RADIUS_CELLS, RADIUS_CELLS + 1):
		for dx in range(-RADIUS_CELLS, RADIUS_CELLS + 1):
			var pos := here + Vector2i(dx, dy)
			var cell: GridWorld.Cell = grid.get_cell(pos)
			if cell == null or cell.coin_remaining <= 0 or grid.fog_state_at(unit.team, pos) == 0:
				continue
			for dir: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var next := pos + dir
				if next.y <= GridWorld.Y_MIN or grid.is_solid(next):
					continue
				for k in range(PER_FACE):
					if n >= MAX_NUGGETS:
						break
					multimesh.set_instance_transform(n, nugget(pos, dir, k))
					n += 1
	multimesh.visible_instance_count = n


## Nugget k on the face of `pos` toward `dir`: same spot every rebuild.
static func nugget(pos: Vector2i, dir: Vector2i, k: int) -> Transform3D:
	var salt: int = 4100 + k * 7 + (dir.x + 2) * 131 + (dir.y + 2) * 977
	var across: float = ArtStyle3D.cell_hash(pos, salt) - 0.5
	var up: float = 0.12 + 0.72 * ArtStyle3D.cell_hash(pos, salt + 1)
	var size: float = 0.35 + 0.95 * ArtStyle3D.cell_hash(pos, salt + 2)
	var cell: float = GridWorld.CELL_SIZE * Presentation3D.WORLD_SCALE
	var center := Vector3((pos.x + 0.5) * cell, 0.0, (pos.y + 0.5) * cell)
	var out := Vector3(dir.x, 0.0, dir.y)
	var side := Vector3(-dir.y, 0.0, dir.x)
	# The carved wall leans: its foot reaches the cell edge, its top sits back.
	var reach: float = cell * 0.5 + 0.02 - 0.085 * up * up
	var at := center + out * reach + side * across * cell * 0.72 + Vector3.UP * up * Presentation3D.rock_height
	var turn := Basis.from_euler(Vector3(across * 5.0, up * 7.0, size * 3.0))
	return Transform3D(turn.scaled(Vector3.ONE * size), at)
