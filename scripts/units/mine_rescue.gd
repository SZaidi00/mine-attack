class_name MineRescue
extends RefCounted

## Distress calls in the mine. A miner whose way to the ladder is closed (a
## cave-in or cooled lava behind it) marks itself trapped, digs toward the
## ladder even with a full bag, and up to MAX_HELPERS free miners with room in
## their bags dig in from the other side. Presentation reads `Unit.trapped` and
## GridWorld.miner_trapped / miner_freed.

const NO_CELL := Vector2i(-9999, -9999)
const GROUP: StringName = &"trapped_miners"
const MAX_HELPERS: int = 2
## Helpers farther than this (cells) keep working: they would come too late.
const HELP_RANGE: float = 30.0
## Between looks while nothing can be dug (cave-in rubble clears by itself).
const _WAIT_SEC: float = 1.0

var unit: Unit
var _wait: float = 0.0


func _init(u: Unit) -> void:
	unit = u


## True while a walkable route to the own ladder exists.
func can_reach_ladder() -> bool:
	var entry: Node2D = unit._nearest_friendly_mine_entry()
	if entry == null:
		return true  # nothing to be cut off from
	return not unit._navigation.route_to(entry.call("get_ladder_bottom")).is_empty()


func call_for_help() -> void:
	if not unit.trapped:
		unit.trapped = true
		unit.add_to_group(GROUP)
		DebugLog.log_command("Unit %d" % unit.get_instance_id(), "distress", "cut off from the ladder")
		unit._grid.miner_trapped.emit(unit)
	unit._set_state(Unit.State.IDLE, "trapped")


func end_distress() -> void:
	if not unit.trapped:
		return
	unit.trapped = false
	unit.remove_from_group(GROUP)
	unit._grid.miner_freed.emit(unit)


## Idle tick of a trapped miner: leave if the way is open, else dig on.
func process_trapped(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0:
		return
	if not unit.is_underground or can_reach_ladder():
		end_distress()
		return
	var entry: Node2D = unit._nearest_friendly_mine_entry()
	var face: Vector2i = _best_face(unit._grid.world_to_grid(entry.call("get_ladder_bottom")))
	if face == NO_CELL:
		_wait = _WAIT_SEC
	else:
		var job: Unit.Job = unit.job
		unit._commands.mine_cell(face)
		unit.job = job  # a logger stays a logger


## Idle tick of any other miner: true when it took a dig toward someone's call.
func answer_call() -> bool:
	var here: Vector2i = unit._grid.world_to_grid(unit.global_position)
	var best: Unit = null
	var best_d: float = HELP_RANGE
	for other: Unit in unit.get_tree().get_nodes_in_group(GROUP):
		if other.team != unit.team or other._state == Unit.State.DEAD:
			continue
		var d: float = Vector2(unit._grid.world_to_grid(other.global_position) - here).length()
		if d < best_d and _helpers(other) < MAX_HELPERS:
			best_d = d
			best = other
	unit.rescuing = best
	if best == null:
		return false
	var face: Vector2i = _best_face(unit._grid.world_to_grid(best.global_position))
	if face == NO_CELL:
		unit.rescuing = null
		return false
	unit._commands.mine_cell(face)
	return unit._state == Unit.State.MINE


func _helpers(trapped: Unit) -> int:
	var n: int = 0
	for other: Unit in Unit.roster(unit.get_tree()):
		if other != unit and is_instance_valid(other) and other.rescuing == trapped and other._state != Unit.State.DEAD:
			n += 1
	return n


## The diggable tile bordering the open space this miner stands in that is
## closest to `goal`. A tile that leads there is worth more than a near one.
func _best_face(goal: Vector2i) -> Vector2i:
	var grid: GridWorld = unit._grid
	var start: Vector2i = grid.world_to_grid(unit.global_position)
	var seen: Dictionary = { start: true }
	var open: Array[Vector2i] = [start]
	var best: Vector2i = NO_CELL
	var best_d: float = INF
	var level: int = unit.get_effective_miner_level()
	while not open.is_empty():
		var at: Vector2i = open.pop_back()
		for dir: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var next: Vector2i = at + dir
			if seen.has(next) or next.y < 1 or next.y > GridWorld.LAST_ROW or absi(next.x) > GridWorld.X_MAX:
				continue
			seen[next] = true
			if not grid.is_solid(next):
				open.append(next)
				continue
			var cell: GridWorld.Cell = grid.get_cell(next)
			if cell == null or not GridMining._is_diggable_type(cell.type) or level < cell.miner_level_required \
					or not grid.is_cell_claimable(next, unit.get_instance_id()) or unit._mining.is_cell_blacklisted(next):
				continue
			var d: float = Vector2(next - goal).length()
			if d < best_d:
				best_d = d
				best = next
	return best
