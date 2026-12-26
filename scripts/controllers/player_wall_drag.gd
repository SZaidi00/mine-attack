## Click-drag wall lines for PlayerBuildPlacement: pressing in wall mode
## anchors a run, dragging previews every cell of a straight (horizontal or
## vertical) line, and releasing places each valid cell in order. Cells that
## fail validation (occupied, reserved, past the wall cap) are skipped; the
## run stops when timber runs out.
class_name PlayerWallDrag
extends RefCounted

var placement: PlayerBuildPlacement
var _anchor := Vector2i.ZERO
var _active := false
var _last_cells: Array[Vector2i] = []
## Valid cells in the current preview (0 = the hint shows the reason instead).
var preview_count := 0
## Shell mode: one translucent ghost per previewed cell beyond the cursor's.
var _ghosts: Array[BuildGhost3D] = []


func _init(p: PlayerBuildPlacement) -> void:
	placement = p


func is_active() -> bool:
	return _active


func begin(cell: Vector2i) -> void:
	_anchor = cell
	_active = true
	_last_cells = [cell]


## Straight line of cells from a to b along the dominant axis (ties go
## horizontal); a == b is the single cell.
static func line_cells(a: Vector2i, b: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var d := b - a
	if absi(d.x) >= absi(d.y):
		var step := signi(d.x) if d.x != 0 else 1
		for i in range(absi(d.x) + 1):
			out.append(Vector2i(a.x + i * step, a.y))
	else:
		var step_y := signi(d.y)
		for i in range(absi(d.y) + 1):
			out.append(Vector2i(a.x, a.y + i * step_y))
	return out


## Refreshes the preview for the cursor cell; returns the hint text
## ("3 walls · 150 timber", gold on a map without forests, or the reason nothing would be placed).
func update(cell: Vector2i) -> String:
	if not _active:
		return ""
	_last_cells = line_cells(_anchor, cell)
	var valid := 0
	for c in _last_cells:
		if placement._placement_error("wall", c) == "":
			valid += 1
	preview_count = valid
	_sync_ghosts()
	if valid == 0:
		return placement._placement_error("wall", _anchor)
	return "%d wall%s · %d %s" % [valid, "" if valid == 1 else "s",
		valid * FactionManager.get_structure_cost(GameManager.Team.PLAYER, "wall"), PlayerBuildPlacement.currency_name("wall")]


## Places the run ending at cell; returns how many walls were built.
func finish(cell: Vector2i) -> int:
	if not _active:
		return 0
	var cells := line_cells(_anchor, cell)
	cancel()
	if cells.size() == 1:
		return 1 if placement.try_place_structure("wall", placement.pc._grid.grid_to_world(cells[0])) else 0
	var placed := 0
	for c in cells:
		if placement._placement_error("wall", c) != "":
			continue
		if not placement._can_afford("wall"):
			break
		if placement.try_place_structure("wall", placement.pc._grid.grid_to_world(c)):
			placed += 1
	if placed == 0:
		var at: Vector2 = placement.pc._grid.grid_to_world(cells[0])
		placement.pc._commands._reject_command("build", placement._placement_error("wall", cells[0]), at)
	return placed


func cancel() -> void:
	_active = false
	_last_cells.clear()
	for g in _ghosts:
		if is_instance_valid(g):
			g.queue_free()
	_ghosts.clear()


## One extra 3D ghost per line cell (the cursor cell keeps the main ghost).
func _sync_ghosts() -> void:
	var parent3d := Presentation3D.effects_parent(placement.pc.get_tree())
	if parent3d == null:
		return
	var needed := maxi(_last_cells.size() - 1, 0)
	while _ghosts.size() < needed:
		var g := BuildGhost3D.create("wall")
		parent3d.add_child(g)
		_ghosts.append(g)
	while _ghosts.size() > needed:
		_ghosts.pop_back().queue_free()
	for i in range(needed):
		var c: Vector2i = _last_cells[i]
		var pos: Vector2 = placement.pc._grid.grid_to_world(c)
		_ghosts[i].position = Presentation3D.to_3d(pos, placement._ground_y(pos))
		_ghosts[i].set_valid(placement._placement_error("wall", c) == "")
