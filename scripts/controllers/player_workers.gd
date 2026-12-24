class_name PlayerWorkers
extends RefCounted

## The player's miners as a workforce: who digs, who chops, who waits, and the
## moves between them (HUD job panel). Single orders stay in PlayerCommands.

const Building = preload("res://scripts/world/building.gd")

var pc: PlayerController


func _init(p: PlayerController) -> void:
	pc = p


## Online the host's answer takes a moment. Until then a miner that was just
## given a job must not be picked again by the next click.
const _ANSWER_MSEC: int = 1000
var _asked: Dictionary = {}  # unit instance id -> when


func _not_asked(units: Array[Unit]) -> Array[Unit]:
	if not GameManager.is_replica:
		return units
	var now: int = Time.get_ticks_msec()
	return units.filter(func(unit: Unit) -> bool:
		return now - int(_asked.get(unit.get_instance_id(), -_ANSWER_MSEC)) >= _ANSWER_MSEC)


## Living miners doing a job, the player's own body excluded.
func on_job(job: Unit.Job) -> Array[Unit]:
	var found: Array[Unit] = []
	for unit: Unit in pc.get_tree().get_nodes_in_group("player"):
		if unit.data != null and unit.data.is_miner and unit._state != Unit.State.DEAD \
				and unit.job == job and not unit.possessed:
			found.append(unit)
	return found


## Plus button: one more worker on a job, idle hands first, then the other
## job. Returns why not ("" when someone went).
func add_to(job: Unit.Job) -> String:
	var other: Unit.Job = Unit.Job.TIMBER if job == Unit.Job.MINE else Unit.Job.MINE
	var pool: Array[Unit] = _not_asked(on_job(Unit.Job.NONE))
	if pool.is_empty():
		pool = _not_asked(on_job(other))
	if job == Unit.Job.TIMBER:
		var why: String = timber_problem()
		if why != "":
			return why
	if pool.is_empty():
		return "No free miner"
	# The emptiest hands lose the least work.
	pool.sort_custom(func(a: Unit, b: Unit) -> bool:
		return a.carried_coin + a.carried_timber < b.carried_coin + b.carried_timber)
	return "" if send(pool[0], job) else "No tree within reach"


## Minus button: the emptiest worker stops and waits by the base.
func remove_from(job: Unit.Job) -> void:
	var pool: Array[Unit] = _not_asked(on_job(job))
	if pool.is_empty():
		return
	pool.sort_custom(func(a: Unit, b: Unit) -> bool:
		return a.carried_coin + a.carried_timber < b.carried_coin + b.carried_timber)
	_asked[pool[0].get_instance_id()] = Time.get_ticks_msec()
	pc._commands._order([pool[0]], {"do": "leave_job"})


func send(unit: Unit, job: Unit.Job) -> bool:
	if job == Unit.Job.TIMBER and unit._lumber.find_tree() == UnitLumber.NO_CELL:
		return false
	_asked[unit.get_instance_id()] = Time.get_ticks_msec()
	pc._commands._order([unit], {"do": "send_job", "job": int(job)})
	return true


## Why nobody can chop right now ("" when they can).
func timber_problem() -> String:
	var camps: Array[LumberCamp] = LumberCamp.of_team(pc.get_tree(), GameManager.Team.PLAYER)
	if camps.is_empty():
		return "Build a lumber camp near a forest first"
	var any_built: bool = false
	for camp in camps:
		if camp.is_built():
			any_built = true
			if not camp.trees().is_empty():
				return ""
	return "No trees left near your lumber camps" if any_built else "The lumber camp is still being built"


func select_job(job: Unit.Job) -> void:
	var units: Array[Unit] = on_job(job)
	if not units.is_empty():
		pc._selection._select_units(units)


## Where new miners go, as the panel's switch: wait -> gold -> timber.
func cycle_new_miners() -> String:
	var base: Node2D = pc._commands._player_building()
	if base == null:
		return ""
	match base.call("get_miner_rally"):
		Building.MinerRally.NONE, Building.MinerRally.POINT:
			pc._commands._rally({"do": "mine"})
		Building.MinerRally.MINE:
			var camp: LumberCamp = _best_camp()
			if camp == null:
				pc._commands._rally({"do": "clear_miners"})
				return timber_problem()
			pc._commands._rally({"do": "timber", "cell": nearest_tree(camp)})
		_:
			pc._commands._rally({"do": "clear_miners"})
	return ""


func _best_camp() -> LumberCamp:
	var best: LumberCamp = null
	for camp in LumberCamp.of_team(pc.get_tree(), GameManager.Team.PLAYER):
		if camp.is_built() and not camp.trees().is_empty() and (best == null or camp.trees().size() > best.trees().size()):
			best = camp
	return best


static func nearest_tree(camp: LumberCamp) -> Vector2i:
	var best: Vector2i = UnitLumber.NO_CELL
	var best_d: float = INF
	for cell in camp.trees():
		var d: float = Vector2(cell - camp.get_cell()).length()
		if d < best_d:
			best_d = d
			best = cell
	return best


## Right-click target for loggers: the tree under the cursor, or the nearest
## one of an own camp that was clicked. NO_CELL when it is neither.
func tree_target(world_pos: Vector2) -> Vector2i:
	for camp in LumberCamp.of_team(pc.get_tree(), GameManager.Team.PLAYER):
		if camp.global_position.distance_to(world_pos) < GridWorld.CELL_SIZE:
			return nearest_tree(camp) if camp.is_built() else UnitLumber.NO_CELL
	if pc._grid.world_to_grid(world_pos).y > GridWorld.Y_MIN:
		return UnitLumber.NO_CELL
	return pc._grid.forest.tree_at(world_pos, 8.0)


func has_camp_for(cell: Vector2i) -> bool:
	return LumberCamp.covering(pc.get_tree(), GameManager.Team.PLAYER, cell) != null
