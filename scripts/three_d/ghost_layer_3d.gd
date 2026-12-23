## Ghost-surface "x-ray" memory layer. While the camera is underground, a
## translucent hologram of the surface band stays visible at its true board
## position: a per-cell terrain tint plus team-colored structure markers, all
## frozen at the moment the view left the surface — what you last knew up
## there, not live intel (live unit dots stay on the minimap's job). Cells
## hidden at snapshot time contribute nothing, so the ghost can never leak
## unexplored terrain or an unrevealed enemy base. Presentation only: reads
## GridWorld fog state and the structure groups, never writes sim state.
##
## One ArrayMesh per snapshot, vertex-colored, unshaded, depth-write off —
## the layer floats over the void where the surface terrain would be (the
## terrain pass skips surface rows while underground) and reads as a tactical
## projection of the world above. Everything lerps toward PALETTE.ice so it
## can never be mistaken for the live board.
class_name GhostLayer3D
extends MeshInstance3D

const WORLD_SCALE: float = 0.01
## Hover heights: above the flat plane but below Fog3D's lifts — the two
## never overlap (fog covers only the active layer), the ordering rule just
## keeps the "ground -> ghost -> fog" stack legible.
const GHOST_LIFT: float = 0.04
const MARK_LIFT: float = 0.055

const ALPHA_VISIBLE: float = 0.10
const ALPHA_REMEMBERED: float = 0.06
const ALPHA_MARK: float = 0.35

const HOLO_TINT := ArtStyle3D.PALETTE.ice
const HOLO_DEEP := ArtStyle3D.PALETTE.deep_ice

## Surface structures worth remembering. Traps are deliberately absent: a
## hidden mechanic has no business on a memory hologram. Ladders live
## underground; the mine entries mark the shafts.
const STRUCTURE_GROUPS: Array[StringName] = [
	&"buildings", &"towers", &"walls", &"lanterns", &"lumber_camps", &"mine_entries",
]

var _grid: GridWorld
var _mat: StandardMaterial3D
var _underground_view := false
## Frozen snapshot, taken when the view goes underground: Vector2i cell ->
## fog state (1 remembered / 2 visible; hidden cells are not stored, which is
## what keeps the ghost information-safe).
var _snapshot: Dictionary = {}
## Frozen structure marks: {"cell": Vector2i, "team": GameManager.Team}.
var _marks: Array[Dictionary] = []


func setup(grid: GridWorld) -> void:
	_grid = grid
	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.vertex_color_use_as_albedo = true
	_mat.vertex_color_is_srgb = true
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	set_material_override(_mat)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh = null


func is_underground_view() -> bool:
	return _underground_view


## Tab hook from the shell. Entering the underground freezes the snapshot and
## builds the ghost; surfacing drops it (the live terrain takes over).
func set_underground_view(underground: bool) -> void:
	if _underground_view == underground:
		return
	_underground_view = underground
	if underground:
		take_snapshot()
		_rebuild()
	else:
		_snapshot.clear()
		_marks.clear()
		mesh = null


## Captures the player's fog state over the surface band plus the surface
## structures standing on known cells. Public for tests; the layer otherwise
## only snapshots on the view switch.
func take_snapshot() -> void:
	_snapshot.clear()
	_marks.clear()
	if _grid == null:
		return
	# Perf (mountain valley): one bulk fog read for the whole band (4.5k
	# cells on the valley board) instead of a fog_state_at() call per cell;
	# same x-major insertion order as before.
	var width: int = GridWorld.X_MAX - GridWorld.X_MIN + 1
	var height: int = GridWorld.Y_MIN - GridWorld.SURFACE_TOP + 1
	var states := _grid.fog_states_rect(GameManager.Team.PLAYER,
		Vector2i(GridWorld.X_MIN, GridWorld.SURFACE_TOP), Vector2i(width, height))
	for ix in range(width):
		for iy in range(height):
			var state: int = states[iy * width + ix]
			if state > 0:
				_snapshot[Vector2i(GridWorld.X_MIN + ix, GridWorld.SURFACE_TOP + iy)] = state
	var tree := get_tree()
	if tree == null:
		return
	for group in STRUCTURE_GROUPS:
		for s in tree.get_nodes_in_group(group):
			var cell: Vector2i = _grid.world_to_grid((s as Node2D).global_position)
			if cell.y > GridWorld.Y_MIN:
				continue  # Underground structures stay off the surface ghost.
			if not _snapshot.has(cell):
				continue  # Never seen, never ghosted.
			var team_v: Variant = s.get("team")
			_marks.append({
				"cell": cell,
				"team": GameManager.Team.ENEMY if team_v == GameManager.Team.ENEMY else GameManager.Team.PLAYER,
			})


## Fog state the snapshot holds for a surface cell: 1/2 when known, 0 when
## the cell was hidden at freeze time, -1 when no snapshot is active (the
## surface view drops the snapshot entirely).
func snapshot_state_at(pos: Vector2i) -> int:
	if _snapshot.is_empty():
		return -1
	return int(_snapshot.get(pos, 0))


func mark_count() -> int:
	return _marks.size()


## Teams present in the frozen structure marks (test/debug readout).
func mark_teams() -> Array:
	var teams: Array = []
	for mark in _marks:
		teams.append(mark["team"])
	return teams


## Ghost alpha per fog state; hidden cells get nothing.
func ghost_alpha_for_state(state: int) -> float:
	match state:
		2:
			return ALPHA_VISIBLE
		1:
			return ALPHA_REMEMBERED
	return 0.0


## Ghost color per fog state (alpha included): visible cells read as pale
## ice, remembered cells sink toward deep-ice shadow.
func ghost_color_for_state(state: int) -> Color:
	match state:
		2:
			return Color(HOLO_TINT, ALPHA_VISIBLE)
		1:
			return Color(HOLO_DEEP, ALPHA_REMEMBERED)
	return Color(0.0, 0.0, 0.0, 0.0)


func _rebuild() -> void:
	if _grid == null or _snapshot.is_empty():
		mesh = null
		return
	# Perf (mountain valley): packed arrays straight into an ArrayMesh (was a
	# SurfaceTool with a set_color + add_vertex call per vertex); the same
	# unindexed vertex stream in the same order.
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var count := (_snapshot.size() + _marks.size()) * 6
	verts.resize(count)
	colors.resize(count)
	var at := 0
	for pos: Vector2i in _snapshot:
		at = _add_quad(verts, colors, at, pos, GHOST_LIFT, ghost_color_for_state(int(_snapshot[pos])))
	for mark in _marks:
		var team_color := ArtStyle3D.team_color(int(mark["team"]))
		at = _add_quad(verts, colors, at, mark["cell"], MARK_LIFT, Color(team_color.lerp(HOLO_TINT, 0.3), ALPHA_MARK))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = colors
	var built := ArrayMesh.new()
	built.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh = built


func _add_quad(verts: PackedVector3Array, colors: PackedColorArray, at: int, pos: Vector2i, lift: float, color: Color) -> int:
	var center: Vector2 = _grid.grid_to_world(pos, true)
	var cx := center.x * WORLD_SCALE
	var cz := center.y * WORLD_SCALE
	var half: float = GridWorld.CELL_SIZE * 0.5 * WORLD_SCALE
	var x0 := cx - half
	var x1 := cx + half
	var z0 := cz - half
	var z1 := cz + half
	verts[at] = Vector3(x0, lift, z0)
	verts[at + 1] = Vector3(x1, lift, z0)
	verts[at + 2] = Vector3(x1, lift, z1)
	verts[at + 3] = Vector3(x0, lift, z0)
	verts[at + 4] = Vector3(x1, lift, z1)
	verts[at + 5] = Vector3(x0, lift, z1)
	for k in range(6):
		colors[at + k] = color
	return at + 6
