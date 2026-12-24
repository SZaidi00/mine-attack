class_name WallSegment
extends Structure

## Placeable wall segment (Revamp Phase 3): a single-cell surface barrier.
## Once construction finishes the cell becomes A*-solid (blocking movement)
## and enemy projectiles striking it are absorbed (see projectile.gd). Walls
## do not attack and provide no vision. Invulnerable while under
## construction; a destroyed wall frees its cell and drops half its build
## cost as a coin pickup.

const _Constants = preload("res://scripts/autoload/constants.gd")

const _TEXTURES: Dictionary = {
	GameManager.Team.PLAYER: preload("res://frost_mines_assets/props/wall_player.png"),
	GameManager.Team.ENEMY: preload("res://frost_mines_assets/props/wall_enemy.png"),
}

var _cell: Vector2i = Vector2i(-9999, -9999)
## The cells it closes to enemies once built.
var _barred: Array[Vector2i] = []
# Chain state: which of the 4 adjacent cells hold a same-team wall. Drives
# the post-and-rails look in _draw and the 3D proxy's link meshes. Refreshed
# group-wide whenever a wall spawns or leaves (refresh_group).
var _connections: Dictionary = {"left": false, "right": false, "up": false, "down": false}
func _ready() -> void:
	max_hp = _Constants.PLACED_WALL_HP
	build_time = _Constants.PLACED_WALL_BUILD_TIME
	_cell = _grid.world_to_grid(global_position)
	_barred = GridWorld.layout.cells_barred_by_wall(_cell)
	super()
	# A cell dug out beneath the finished wall stays blocked — the wall seals
	# its whole column, so enemies can't tunnel underneath it.
	_grid.cell_destroyed.connect(_on_cell_destroyed)
	# A freshly placed wall links any adjacent same-team walls (and they it).
	refresh_group(get_tree())


func _group() -> StringName:
	return &"walls"


## Recomputes this wall's chain links from the live "walls" group and redraws
## when the set changed. Links require a same-team wall on the 4-adjacent
## cell; built state is irrelevant — chains form as they build.
func refresh_connections() -> void:
	var conns: Dictionary = {"left": false, "right": false, "up": false, "down": false}
	for wall in get_tree().get_nodes_in_group("walls"):
		if wall == self or wall.team != team:
			continue
		var other_cell: Vector2i = wall.get_cell()
		if other_cell.y == _cell.y:
			if other_cell.x == _cell.x - 1:
				conns["left"] = true
			elif other_cell.x == _cell.x + 1:
				conns["right"] = true
		elif other_cell.x == _cell.x:
			if other_cell.y == _cell.y - 1:
				conns["up"] = true
			elif other_cell.y == _cell.y + 1:
				conns["down"] = true
	if conns != _connections:
		_connections = conns
		queue_redraw()


## Group-wide chain refresh: called when any wall spawns (its own _ready) or
## leaves (_destroy/demolish, after remove_from_group so it excludes itself).
static func refresh_group(tree: SceneTree) -> void:
	for wall in tree.get_nodes_in_group("walls"):
		wall.refresh_connections()


## Chain state for the 3D proxy (which rebuilds its link meshes at reconcile
## time when this changes) and the test suite.
func get_connections() -> Dictionary:
	return _connections.duplicate()


## Fortification / Stone Masonry research: HP and build-time bonuses.
func _apply_research_bonuses() -> void:
	var hp_mult: float = (1.0 + ResearchManager.get_stat_bonus(team, "structure_hp_mult")) \
		* (1.0 + ResearchManager.get_stat_bonus(team, "wall_hp_mult"))
	_set_max_hp(roundi(_base_max_hp * hp_mult))
	build_time = _base_build_time * maxf(0.1, 1.0 - ResearchManager.get_stat_bonus(team, "structure_build_time_mult"))
	queue_redraw()


func get_cell() -> Vector2i:
	return _cell


## The barrier only exists once built.
func _on_built() -> void:
	_seal_column()
	_repath_units_crossing_cell()


func _on_removed() -> void:
	refresh_group(get_tree())
	for pos in _barred:
		if _is_sealable(pos):
			_grid.unseal_wall_cell(pos)


## In the narrow valley: the whole surface band and every dug cell directly
## below it. Walls there are full-depth barriers, like the central wall that spans all layers —
## otherwise A* happily routes enemies around the wall through another band
## row or through tunnels dug beneath the surface and the wall never gets
## attacked. Undug dirt and real wall cells are already A*-solid on their own.
func _seal_column() -> void:
	for pos in _barred:
		if _is_sealable(pos):
			_grid.seal_wall_cell(pos, team)


## A column cell the wall is responsible for sealing: any row in the surface
## band, and dug-out cells beneath (carved tunnels are erased from the grid,
## so they read as null; EMPTY covers any cell object left behind).
func _is_sealable(pos: Vector2i) -> bool:
	if _grid.is_surface_row(pos.y):
		return true
	var cell: GridWorld.Cell = _grid.get_cell(pos)
	return cell == null or cell.type == GridWorld.CellType.EMPTY


## Keeps the column sealed when a miner digs out a cell beneath the wall.
func _on_cell_destroyed(grid_pos: Vector2i) -> void:
	if _is_built and grid_pos in _barred:
		_grid.seal_wall_cell(grid_pos, team)


## Enemy units that plotted a course through the wall's column before it was
## blocked must not walk through the finished wall — force a re-path around
## it (or a stop at the wall when no route exists). The owning team is
## untouched: its paths legally pass its own walls.
func _repath_units_crossing_cell() -> void:
	for unit in get_tree().get_nodes_in_group("units"):
		if unit._state == Unit.State.DEAD or unit._path.is_empty() or GameManager.are_allied(unit.team, team):
			continue
		for p: Vector2 in unit._path:
			if _grid.world_to_grid(p) in _barred:
				unit._repath(unit._path[unit._path.size() - 1])
				break


func _draw() -> void:
	var texture: Texture2D = _TEXTURES[GameManager.art_side(team)]
	var tex_size: Vector2 = texture.get_size()
	var alpha: float = 1.0 if _is_built else 0.55
	var team_color: Color = _team_color()

	# Chained-wall look: a narrow post (the old texture squished to 16px) at
	# the cell center, with rails running to each connected neighbor's post.
	# Adjacent walls each paint half a rail, meeting at the cell boundary.
	# Unconnected x-sides keep short stubs so a lone wall still reads solid.
	var post := Rect2(-8, -tex_size.y / 2.0, 16, tex_size.y)
	draw_texture_rect(texture, post, false, Color(1, 1, 1, alpha))

	# Rails sit lower than the post top ("post + shorter link") in two lanes.
	var rail_color: Color = GameManager.COLOR_STEEL
	for side: String in ["left", "right"]:
		var dir: float = -1.0 if side == "left" else 1.0
		var outer: float = dir * (GridWorld.CELL_SIZE / 2.0 if _connections[side] else 20.0)
		var inner: float = dir * 8.0
		var rail := Rect2(minf(outer, inner), -10.0, absf(outer - inner), 5.0)
		draw_rect(rail, rail_color)
		draw_rect(Rect2(rail.position, Vector2(rail.size.x, 1.5)), team_color, true)
		var rail2 := Rect2(minf(outer, inner), 5.0, absf(outer - inner), 5.0)
		draw_rect(rail2, rail_color)
		draw_rect(Rect2(rail2.position, Vector2(rail2.size.x, 1.5)), team_color, true)
	for side: String in ["up", "down"]:
		if not _connections[side]:
			continue
		var dir: float = -1.0 if side == "up" else 1.0
		var outer: float = dir * GridWorld.CELL_SIZE / 2.0
		var inner: float = dir * (tex_size.y / 2.0)
		var rail := Rect2(-10.0, minf(outer, inner), 5.0, absf(outer - inner))
		draw_rect(rail, rail_color)
		draw_rect(Rect2(rail.position, Vector2(1.5, rail.size.y)), team_color, true)
		var rail2 := Rect2(5.0, minf(outer, inner), 5.0, absf(outer - inner))
		draw_rect(rail2, rail_color)
		draw_rect(Rect2(rail2.position, Vector2(1.5, rail2.size.y)), team_color, true)

	# Selection highlight outline.
	if selected:
		draw_rect(Rect2(-tex_size.x / 2.0 - 2.0, -tex_size.y / 2.0 - 2.0, tex_size.x + 4.0, tex_size.y + 4.0), Color(1.0, 0.9, 0.25), false, 2.0)

	_draw_status_bar(-tex_size.y / 2.0 - 8.0)
