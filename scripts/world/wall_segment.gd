class_name WallSegment
extends Node2D

## Placeable wall segment (Revamp Phase 3): a single-cell surface barrier.
## Once construction finishes the cell becomes A*-solid (blocking movement)
## and enemy projectiles striking it are absorbed (see projectile.gd). Walls
## do not attack and provide no vision. Invulnerable while under
## construction; a destroyed wall frees its cell and drops half its build
## cost as a coin pickup.

signal hp_changed(current: int, maximum: int)
signal destroyed(wall: WallSegment)
signal construction_complete(wall: WallSegment)

const _Constants = preload("res://scripts/autoload/constants.gd")

const _TEXTURES: Dictionary = {
	GameManager.Team.PLAYER: preload("res://frost_mines_assets/props/wall_player.png"),
	GameManager.Team.ENEMY: preload("res://frost_mines_assets/props/wall_enemy.png"),
}

var team: GameManager.Team = GameManager.Team.PLAYER

var max_hp: int = _Constants.PLACED_WALL_HP
var hp: int = 0
var build_time: float = _Constants.PLACED_WALL_BUILD_TIME
# Timber spent on this wall (salvage drops half as gold).
var total_cost: int = 0
# match_time of the last hit taken (drives the engineer repair lockout).
var _last_damage_time: float = -999.0

var _build_progress: float = 0.0
var _is_built: bool = false
var _cell: Vector2i = Vector2i(-9999, -9999)
# Chain state: which of the 4 adjacent cells hold a same-team wall. Drives
# the post-and-rails look in _draw and the 3D proxy's link meshes. Refreshed
# group-wide whenever a wall spawns or leaves (refresh_group).
var _connections: Dictionary = {"left": false, "right": false, "up": false, "down": false}
# Post-spawn base stats; research bonuses recompute from these so already-
# placed walls update on research changes without compounding.
var _base_max_hp: int = 0
var _base_build_time: float = 0.0

# Selection highlight (set by PlayerController when the player clicks this
# structure; drawn as a gold outline around the segment).
var selected: bool = false

@onready var _grid: GridWorld = get_node("/root/Main/World/GridWorld")


func _ready() -> void:
	add_to_group("walls")
	hp = max_hp
	_base_max_hp = max_hp
	_base_build_time = build_time
	_cell = _grid.world_to_grid(global_position)
	_apply_research_bonuses()
	# A cell dug out beneath the finished wall stays blocked — the wall seals
	# its whole column, so enemies can't tunnel underneath it.
	if not _grid.cell_destroyed.is_connected(_on_cell_destroyed):
		_grid.cell_destroyed.connect(_on_cell_destroyed)
	if not ResearchManager.research_completed.is_connected(_on_research_completed):
		ResearchManager.research_completed.connect(_on_research_completed)
	if not ResearchManager.research_changed.is_connected(_on_research_changed):
		ResearchManager.research_changed.connect(_on_research_changed)
	queue_redraw()
	# A freshly placed wall links any adjacent same-team walls (and they it).
	refresh_group(get_tree())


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


func _on_research_completed(completed_team: GameManager.Team, _tech_id: String) -> void:
	if completed_team == team:
		_apply_research_bonuses()


func _on_research_changed(changed_team: GameManager.Team) -> void:
	if changed_team == team:
		_apply_research_bonuses()


## Fortification / Stone Masonry research: HP and build-time bonuses.
func _apply_research_bonuses() -> void:
	var hp_mult: float = (1.0 + ResearchManager.get_stat_bonus(team, "structure_hp_mult")) \
		* (1.0 + ResearchManager.get_stat_bonus(team, "wall_hp_mult"))
	var new_max: int = roundi(_base_max_hp * hp_mult)
	if new_max != max_hp:
		var hp_delta: int = new_max - max_hp
		max_hp = new_max
		if hp_delta > 0:
			hp += hp_delta
		else:
			hp = clampi(hp, 0, max_hp)
		hp_changed.emit(hp, max_hp)
	build_time = _base_build_time * maxf(0.1, 1.0 - ResearchManager.get_stat_bonus(team, "structure_build_time_mult"))
	queue_redraw()


func is_built() -> bool:
	return _is_built


func get_cell() -> Vector2i:
	return _cell


func _process(delta: float) -> void:
	if not GameManager.game_active:
		return
	if not _is_built:
		_build_progress += delta
		if _build_progress >= build_time:
			_is_built = true
			# The barrier only exists once built — block the column now.
			_seal_column()
			_repath_units_crossing_cell()
			construction_complete.emit(self)
		queue_redraw()


## Blocks the whole surface band and every dug cell directly below it. Walls
## are full-depth barriers, like the central wall that spans all layers —
## otherwise A* happily routes enemies around the wall through another band
## row or through tunnels dug beneath the surface and the wall never gets
## attacked. Undug dirt and real wall cells are already A*-solid on their own.
func _seal_column() -> void:
	for y in range(GridWorld.SURFACE_TOP, GridWorld.Y_MAX + 1):
		var pos := Vector2i(_cell.x, y)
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
	if _is_built and grid_pos.x == _cell.x:
		_grid.seal_wall_cell(grid_pos, team)


## Enemy units that plotted a course through the wall's column before it was
## blocked must not walk through the finished wall — force a re-path around
## it (or a stop at the wall when no route exists). The owning team is
## untouched: its paths legally pass its own walls.
func _repath_units_crossing_cell() -> void:
	for unit in get_tree().get_nodes_in_group("units"):
		if unit._state == Unit.State.DEAD or unit._path.is_empty() or unit.team == team:
			continue
		for p: Vector2 in unit._path:
			if _grid.world_to_grid(p).x == _cell.x:
				unit._repath(unit._path[unit._path.size() - 1])
				break


func take_damage(amount: int) -> void:
	# Invulnerable while under construction (guide rule, same as lanterns).
	if not _is_built:
		return
	hp -= amount
	_last_damage_time = GameManager.match_time
	hp_changed.emit(hp, max_hp)
	queue_redraw()
	if hp <= 0:
		_destroy()


## Engineer repair support: true while damaged (under-construction walls are
## invulnerable, so they can never need repairs).
func needs_repair() -> bool:
	return _is_built and hp < max_hp


## True while an engineer may channel repairs: damaged and not hit within the
## lockout window (a live siege can never be out-repaired).
func can_be_repaired() -> bool:
	return needs_repair() and GameManager.match_time - _last_damage_time >= _Constants.ENGINEER_REPAIR_LOCKOUT_SEC


## Engineer repair: restores up to amount HP, clamped to max. Returns the HP
## actually applied so the engineer only charges for real repairs.
func repair(amount: int) -> int:
	var applied: int = mini(amount, max_hp - hp)
	if applied <= 0:
		return 0
	hp += applied
	hp_changed.emit(hp, max_hp)
	queue_redraw()
	return applied


## Player-initiated demolition: refunds 25% of the total cost directly as
## timber, frees the sealed column, and removes the wall (no salvage pickup).
func demolish() -> void:
	remove_from_group("walls")
	refresh_group(get_tree())
	if _grid != null:
		for y in range(GridWorld.SURFACE_TOP, GridWorld.Y_MAX + 1):
			var pos := Vector2i(_cell.x, y)
			if _is_sealable(pos):
				_grid.unseal_wall_cell(pos)
	destroyed.emit(self)
	AudioManager.play("blast", global_position, -6.0)
	var refund: int = roundi(total_cost * _Constants.STRUCTURE_DEMOLISH_REFUND_RATIO)
	if refund > 0 and team == GameManager.Team.PLAYER:
		EconomyManager.add_timber(team, refund)
	queue_free()


func _destroy() -> void:
	remove_from_group("walls")
	refresh_group(get_tree())
	# Free the cells this wall sealed: the surface band and dug cells beneath
	# it. Undug dirt stays A*-solid on its own.
	if _grid != null:
		for y in range(GridWorld.SURFACE_TOP, GridWorld.Y_MAX + 1):
			var pos := Vector2i(_cell.x, y)
			if _is_sealable(pos):
				_grid.unseal_wall_cell(pos)
	destroyed.emit(self)
	AudioManager.play("blast", global_position, -6.0)
	var salvage: int = roundi(total_cost * _Constants.STRUCTURE_SALVAGE_RATIO)
	if salvage > 0:
		var pickup: Node2D = preload("res://scenes/effects/coin_pickup.tscn").instantiate()
		pickup.global_position = global_position
		pickup.set("coin_value", salvage)
		get_tree().current_scene.add_child(pickup)
	queue_free()


## Interaction rect for unit.attack_building(): a zero-height strip at the
## wall's own cell row so the stand point lands on a walkable band cell.
func get_bounds_rect() -> Rect2:
	var top: float = floorf(global_position.y / GridWorld.CELL_SIZE) * GridWorld.CELL_SIZE
	return Rect2(global_position.x - 16.0, top, 32.0, 0.0)


func _draw() -> void:
	var texture: Texture2D = _TEXTURES[team]
	var tex_size: Vector2 = texture.get_size()
	var alpha: float = 1.0 if _is_built else 0.55
	var team_color: Color = GameManager.COLOR_PLAYER if team == GameManager.Team.PLAYER else GameManager.COLOR_ENEMY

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

	# Construction progress bar / HP bar.
	if not _is_built:
		var pct: float = clampf(_build_progress / build_time, 0.0, 1.0)
		var bar_rect := Rect2(-12, -tex_size.y / 2.0 - 8, 24, 4)
		draw_rect(bar_rect, Color(0, 0, 0, 0.7), true)
		draw_rect(Rect2(bar_rect.position, Vector2(bar_rect.size.x * pct, bar_rect.size.y)), Color(0.5, 0.8, 1.0), true)
	elif hp < max_hp:
		var pct: float = clampf(float(hp) / float(max_hp), 0.0, 1.0)
		var bar_rect := Rect2(-12, -tex_size.y / 2.0 - 8, 24, 4)
		draw_rect(bar_rect, Color(0, 0, 0, 0.7), true)
		draw_rect(Rect2(bar_rect.position, Vector2(bar_rect.size.x * pct, bar_rect.size.y)), Color.GREEN if pct >= 0.5 else Color.ORANGE, true)
