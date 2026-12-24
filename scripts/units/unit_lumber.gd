class_name UnitLumber
extends RefCounted

## The logger half of a miner's work: chop trees inside a lumber camp's range,
## carry the wood to the closest drop-off, and move on to the next tree by
## itself. Same pattern as UnitMining, but on the surface.

const NO_CELL := Vector2i(-9999, -9999)
## Seconds between looks for a new tree while none is free (all burning,
## claimed, or walled in).
const _RETRY_SEC: float = 1.0

var unit: Unit
## The tree this logger was sent to, then the last one it worked: it keeps to
## that part of the forest.
var anchor: Vector2i = NO_CELL
var _retry: float = 0.0
var _chop_progress: float = 0.0


func _init(u: Unit) -> void:
	unit = u


func capacity() -> int:
	return int(_stats().carry) + (unit._faction.miner_timber_bonus if unit._faction != null else 0)


func _stats() -> Dictionary:
	return Constants.LOGGER_STATS[clampi(unit.data.miner_level, 1, Constants.LOGGER_STATS.size())]


## Work order. Returns false (and says why in the log) when no camp of this
## team covers the tree.
func chop_tree(cell: Vector2i) -> bool:
	if unit.data == null or not unit.data.is_miner:
		DebugLog.log_reject("Unit %d" % unit.get_instance_id(), "chop_tree", "not a miner")
		return false
	if LumberCamp.covering(unit.get_tree(), unit.team, cell) == null:
		DebugLog.log_reject("Unit %d" % unit.get_instance_id(), "chop_tree", "needs a lumber camp")
		return false
	DebugLog.log_command("Unit %d" % unit.get_instance_id(), "chop_tree", str(cell))
	unit.job = Unit.Job.TIMBER
	anchor = cell
	_retry = 0.0
	if unit.is_underground:
		unit._commands.climb_up_ladder()
	elif unit.carried_coin > 0:
		unit._commands.deposit_coin()  # bank the gold first, then to work
	else:
		_start_chopping(cell)
	return true


func _start_chopping(cell: Vector2i) -> void:
	unit._clear_target()
	if not unit._grid.forest.can_chop(cell) or not unit._grid.is_cell_claimable(cell, unit.get_instance_id()):
		unit._set_state(Unit.State.IDLE, "tree taken")
		return
	anchor = cell
	unit._target_cell = cell
	unit._grid.claim_cell(cell, unit.get_instance_id())
	unit._set_state(Unit.State.CHOP, "chop_tree")
	if _in_reach(cell):
		return
	var stand: Vector2 = _stand_point(cell)
	unit._navigation._repath(stand)
	if unit._path.is_empty() or not unit._navigation._path_reaches(stand):
		_give_up(cell)


func _give_up(cell: Vector2i) -> void:
	unit._unreachable_cells[cell] = GameManager.game_msec()
	unit._release_claim()
	unit._set_state(Unit.State.IDLE, "tree unreachable")


func _in_reach(cell: Vector2i) -> bool:
	return unit.global_position.distance_to(unit._grid.grid_to_world(cell)) <= GridWorld.CELL_SIZE * 1.5


## The open cell beside the tree that is closest to the logger.
func _stand_point(cell: Vector2i) -> Vector2:
	var best: Vector2 = unit._grid.grid_to_world(cell)
	var best_d: float = INF
	for dir: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if not unit._grid.is_walkable(cell + dir):
			continue
		var at: Vector2 = unit._grid.grid_to_world(cell + dir)
		var d: float = unit.global_position.distance_squared_to(at)
		if d < best_d:
			best_d = d
			best = at
	return best


func process_chop(delta: float) -> void:
	var cell: Vector2i = unit._target_cell
	var forest: GridForest = unit._grid.forest
	if unit.carried_timber >= capacity():
		deliver()
		return
	if not forest.can_chop(cell):
		unit._release_claim()
		unit._set_state(Unit.State.IDLE, "tree gone")
		return
	if not _in_reach(cell):
		if unit._path.is_empty():
			_give_up(cell)
			return
		unit._navigation._follow_path(delta)
		return
	unit._path.clear()
	unit._mine_target_angle = (unit._grid.grid_to_world(cell) - unit.global_position).angle()
	unit._mine_hit_flash -= delta
	unit._mine_timer -= delta
	unit.queue_redraw()
	if unit._mine_timer > 0.0:
		return
	unit._mine_timer = 1.0 / Constants.LOGGER_SWINGS_PER_SEC
	unit._mine_hit_flash = 0.08
	# The camp may have fallen while the axe was in the air.
	if LumberCamp.covering(unit.get_tree(), unit.team, cell) == null:
		unit._release_claim()
		unit._set_state(Unit.State.IDLE, "camp lost")
		return
	var pace: float = unit._faction.miner_chop_mult if unit._faction != null else 1.0
	_chop_progress += float(_stats().chop_per_sec) * pace / Constants.LOGGER_SWINGS_PER_SEC
	var amount: int = mini(floori(_chop_progress), capacity() - unit.carried_timber)
	_chop_progress -= floorf(_chop_progress)
	unit.carried_timber += forest.chop(cell, amount)
	AudioManager.play("pickaxe", unit.global_position, -14.0)


## Carry the wood to the closest finished camp, or the keep if that is nearer.
func deliver() -> void:
	unit._clear_target()
	var target: Node2D = unit._friendly_building()
	var best: float = INF if target == null else unit.global_position.distance_to(target.call("get_deposit_point"))
	for camp in LumberCamp.of_team(unit.get_tree(), unit.team):
		var d: float = unit.global_position.distance_to(camp.global_position)
		if camp.is_built() and d < best:
			best = d
			target = camp
	if target == null:
		unit._set_state(Unit.State.IDLE, "nowhere to deliver")
		return
	unit._deposit_target = target
	unit._set_state(Unit.State.DEPOSIT, "deliver timber")
	unit._target_position = target.call("get_deposit_point")
	unit._navigation._repath(unit._target_position)


## Idle logger: get rid of the load, then find the next tree.
func handle_idle(delta: float) -> void:
	if unit.is_underground:
		unit._commands.climb_up_ladder()
		return
	if unit.carried_coin > 0:
		unit._commands.deposit_coin()
		return
	if unit.carried_timber >= capacity():
		deliver()
		return
	_retry -= delta
	if _retry > 0.0:
		return
	var next: Vector2i = find_tree()
	if next != NO_CELL:
		_start_chopping(next)
		return
	_retry = _RETRY_SEC
	if unit.carried_timber > 0:
		deliver()
	elif not _has_work_left():
		# No camp, or no wood left around any: the job is over.
		unit.job = Unit.Job.NONE
		DebugLog.log_command("Unit %d" % unit.get_instance_id(), "timber_job", "over")


## Closest free tree to the anchor in range of any own camp.
func find_tree() -> Vector2i:
	var from: Vector2i = anchor if anchor != NO_CELL else unit._grid.world_to_grid(unit.global_position)
	var here: Vector2i = unit._grid.world_to_grid(unit.global_position)
	var forest: GridForest = unit._grid.forest
	var best: Vector2i = NO_CELL
	var best_d: float = INF
	for camp in LumberCamp.of_team(unit.get_tree(), unit.team):
		if not camp.is_built():
			continue
		for cell in camp.trees():
			var d: float = Vector2(cell - from).length() + Vector2(cell - here).length() * 0.25
			if d >= best_d or not forest.can_chop(cell) or not forest.is_exposed(cell) \
					or not unit._grid.is_cell_claimable(cell, unit.get_instance_id()):
				continue
			if unit.is_cell_blacklisted(cell):
				continue
			best_d = d
			best = cell
	return best


func _has_work_left() -> bool:
	for camp in LumberCamp.of_team(unit.get_tree(), unit.team):
		if camp.is_built() and not camp.trees().is_empty():
			return true
	return false
