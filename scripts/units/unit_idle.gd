class_name UnitIdle
extends RefCounted

## Seconds an idle fighter or crawler waits after an empty auto-attack scan.
const IDLE_SCAN_INTERVAL := 0.1

var unit: Unit

func _init(u: Unit) -> void:
	unit = u


func _handle_idle_fighter() -> void:
	if unit._attack_move_active:
		_handle_attack_move_idle()
		return
	if unit._rally_active:
		if _engage_rally_target_if_any():
			return
		_return_to_rally_point()
		return
	# Perf pass: a scan that found nothing is retried after a short, per-unit
	# staggered interval instead of every frame (an idle army at home used to
	# spend most of the frame here). Retaliation on damage is unaffected.
	var target = null
	if unit._idle_scan_cooldown <= 0.0:
		target = unit._vision._find_auto_attack_target()
		if target == null:
			_wait_before_next_scan()
	if target != null:
		# Auto-engagement, not an explicit order: remember that (the defend
		# leash cuts auto-chases short) and keep the hold-post flag that
		# attack_unit/attack_building clears for explicit orders.
		var hold: bool = unit._hold_post
		if target is Unit:
			unit._commands.attack_unit(target)
		else:
			unit._commands.attack_building(target)
		if unit._state == Unit.State.ATTACK:
			unit._hold_post = hold
			unit._auto_engaged = true
		return
	if unit.is_underground:
		_patrol_underground()
		return
	_return_to_post_if_needed()


## Not the same wait for everyone, so an army does not look around in one frame.
func _wait_before_next_scan() -> void:
	unit._idle_scan_cooldown = IDLE_SCAN_INTERVAL * (1.0 + 0.5 * float(unit.get_instance_id() % 7) / 7.0)


## Idle on the surface with nothing to fight: drift back to the standing point
## (spawn spot, last move destination, or hold position) so the army regroups
## instead of spreading across the map after every engagement.
func _return_to_post_if_needed() -> void:
	if unit._post_point == Vector2.ZERO:
		return
	if unit.global_position.distance_to(unit._post_point) <= GridWorld.CELL_SIZE * 1.5:
		return
	unit._navigation._repath(unit._post_point + unit._movement_offset)
	if not unit._path.is_empty():
		unit._set_state(Unit.State.MOVE, "return to post")


## Rally hunt: engage the best surface target without cancelling the rally.
## Deliberately bypasses attack_unit(), because explicit commands clear the
## rally flag via _clear_target() and this engagement must keep it — after
## the kill the unit goes idle and resumes the hunt / returns to the point.
func _engage_rally_target_if_any() -> bool:
	var target: Unit = unit._vision._find_rally_target()
	if target == null:
		return false
	DebugLog.log_command("Unit %d" % unit.get_instance_id(), "rally engage", "target=%d" % target.get_instance_id())
	unit._target_unit = target
	unit._navigation._repath(target.global_position)
	unit._set_state(Unit.State.ATTACK, "rally engage")
	return true


## Attack-move idle: re-engage any enemy in auto-attack range; otherwise
## resume the path toward the attack-move point (arriving ends the order).
func _handle_attack_move_idle() -> void:
	if _engage_attack_move_target_if_any():
		return
	_resume_attack_move_path()


## Attack-move engagement: engage the best auto-attack target without
## cancelling the attack-move order (same bookkeeping as the rally engage —
## explicit commands would clear the flag via _clear_target).
func _engage_attack_move_target_if_any() -> bool:
	var target = unit._vision._find_auto_attack_target()
	if target == null:
		return false
	DebugLog.log_command("Unit %d" % unit.get_instance_id(), "attack-move engage", "target=%d" % target.get_instance_id())
	if target is Unit:
		unit._target_unit = target
		unit._navigation._repath(target.global_position)
	else:
		unit._target_building = target
		unit._navigation._repath(unit._navigation._building_stand_point(target))
	unit._auto_engaged = true
	unit._set_state(Unit.State.ATTACK, "attack-move engage")
	return true


func _resume_attack_move_path() -> void:
	if unit.global_position.distance_to(unit._attack_move_point) <= GridWorld.CELL_SIZE:
		unit._attack_move_active = false
		return
	unit._target_position = unit._attack_move_point
	unit._navigation._repath(unit._attack_move_point)
	if not unit._path.is_empty():
		unit._set_state(Unit.State.MOVE, "resume attack-move")


func _return_to_rally_point() -> void:
	if unit.global_position.distance_to(unit._rally_point) <= GridWorld.CELL_SIZE:
		return
	unit._target_position = unit._rally_point
	unit._navigation._repath(unit._rally_point)
	if not unit._path.is_empty():
		unit._set_state(Unit.State.MOVE, "return to rally point")


## Crawler idle (underground-only raider): on the surface the crawler just
## walks to the own mine entry and climbs down; underground it auto-engages
## any enemy unit in vision — on EITHER side of the central wall, the one
## deliberate exception to the midfield rule (raiding the enemy mine is its
## job) — and otherwise returns to its post. The post is the last explicit
## underground move destination, or the own mine entry's ladder bottom by
## default (guard-the-mine).
func _handle_idle_crawler() -> void:
	if not unit.is_underground:
		unit._commands.climb_down_ladder()
		return
	var target: Unit = null
	if unit._idle_scan_cooldown <= 0.0:
		target = unit._vision._find_crawler_target()
		if target == null:
			_wait_before_next_scan()
	if target != null:
		# Auto-engagement, not an explicit order (same bookkeeping as fighters):
		# keep the hold-post flag so a guard returns after the kill.
		var hold: bool = unit._hold_post
		unit._commands.attack_unit(target)
		if unit._state == Unit.State.ATTACK:
			unit._hold_post = hold
			unit._auto_engaged = true
		return
	_return_to_crawler_post()


## Idle underground with nothing to fight: drift back to the standing point.
## A surface post (the spawn point) means "not yet assigned" — guard the own
## mine entry's ladder bottom instead.
func _return_to_crawler_post() -> void:
	var post: Vector2 = unit._post_point
	if post == Vector2.ZERO or post.y <= GridWorld.CELL_SIZE:
		var entry: Node2D = unit._nearest_friendly_mine_entry()
		if entry == null:
			return
		post = entry.call("get_underground_position")
	if unit.global_position.distance_to(post) <= GridWorld.CELL_SIZE * 1.5:
		return
	unit._navigation._repath(post + unit._movement_offset)
	if not unit._path.is_empty():
		unit._set_state(Unit.State.MOVE, "return to mine post")


func _patrol_underground() -> void:
	var entry: Node2D = unit._nearest_friendly_mine_entry()
	if entry == null:
		return
	var center: Vector2 = entry.call("get_underground_position")
	var angle: float = randf() * TAU
	var radius: float = randf_range(80, 240)
	var target: Vector2 = center + Vector2(cos(angle), sin(angle)) * radius
	# Clamp within the mine bounds.
	target.x = clamp(target.x, (GridWorld.X_MIN + 1) * GridWorld.CELL_SIZE, (GridWorld.X_MAX - 1) * GridWorld.CELL_SIZE)
	target.y = clamp(target.y, GridWorld.CELL_SIZE, GridWorld.LAST_ROW * GridWorld.CELL_SIZE)
	unit._commands.move_to(target)


func _nearest_friendly_fighter() -> Unit:
	var best: Unit = null
	var best_dist: float = INF
	for u in unit.get_tree().get_nodes_in_group(unit.team_name()):
		if u == unit or not u.data.is_fighter:
			continue
		if u._state == Unit.State.DEAD:
			continue
		var d: float = unit.global_position.distance_squared_to(u.global_position)
		if d < best_dist:
			best_dist = d
			best = u
	return best
