class_name UnitMining
extends RefCounted

# How long a cell stays on this miner's no-path blacklist before a retry.
const _UNREACHABLE_FORGET_MS: int = 10000
# A blind dig picks one of this many nearest faces.
const _BLIND_CHOICES: int = 6
const NO_CELL := Vector2i(-9999, -9999)
# Idle wait near the surface entry before re-scanning an exhausted mine.
const _EXHAUSTED_RETRY_SEC: float = 5.0

var unit: Unit
var rescue: MineRescue

func _init(u: Unit) -> void:
	unit = u
	rescue = MineRescue.new(u)


func _process_mine(delta: float) -> void:
	var cell: GridWorld.Cell = unit._grid.get_cell(unit._target_cell)
	if cell == null or cell.type == GridWorld.CellType.EMPTY:
		# Already mined; idle or find next ore.
		unit._set_state(Unit.State.IDLE, "cell mined")
		return
	if unit.carried_coin >= unit.bag_size() and not unit.trapped:
		unit._commands.deposit_coin()
		return
	if unit.get_effective_miner_level() < cell.miner_level_required:
		unit._release_claim()
		unit._set_state(Unit.State.IDLE, "miner level too low")
		return

	var cell_world: Vector2 = unit._grid.grid_to_world(unit._target_cell)
	if unit.global_position.distance_to(cell_world) > GridWorld.CELL_SIZE * 1.5:
		# Repath only when there is no path in flight (see _process_climb_up).
		if unit._path.is_empty():
			var adj: Vector2 = unit._navigation._nearest_adjacent_world(unit._target_cell)
			unit._navigation._repath(adj)
			if not unit._navigation._path_reaches(adj):
				_mark_cell_unreachable(unit._target_cell)
				unit._set_state(Unit.State.IDLE, "mine target unreachable")
				return
		unit._navigation._follow_path(delta)
		return

	unit._path.clear()
	unit._mine_target_angle = (cell_world - unit.global_position).angle()
	unit._mine_timer -= delta
	unit._mine_hit_flash -= delta
	unit.queue_redraw()
	if unit._mine_timer <= 0:
		unit._mine_timer = 1.0 / max(0.1, unit.data.mining_swings_per_sec)
		unit._mine_hit_flash = 0.08
		var dmg: int = max(1, unit.data.mining_damage)
		var hp_before: int = cell.hp
		var coin: int = unit._grid.damage_cell(unit._target_cell, dmg, unit.get_effective_miner_level())
		if coin == 0 and unit._grid.get_cell(unit._target_cell) == cell and cell.hp == hp_before \
				and not unit._grid.is_central_wall(unit._target_cell):
			# The swing did nothing (cell turned undiggable under us: a
			# non-central wall seal, cave-in rubble, lava): give it up and
			# re-seek instead of chipping at it forever.
			_mark_cell_unreachable(unit._target_cell)
			unit._set_state(Unit.State.IDLE, "cell not diggable")
			return
		AudioManager.play("pickaxe", unit.global_position, -10.0)
		if coin > 0:
			# Efficiency (Industrial): ore yields bonus gold per swing.
			coin = unit._abilities.apply_miner_ore_yield(coin)
			unit.carried_coin = min(unit.bag_size(), unit.carried_coin + coin)
			unit.queue_redraw()


func _handle_idle_miner() -> void:
	# Full miners (and miners flagged with nothing left to dig) deposit at the
	# building. Otherwise surface miners with a job climb down the ladder —
	# digging only happens inside the mine — and those without one wait, while
	# underground miners resume a pending mine
	# command or look for the next cell to dig.
	if unit.carried_coin >= unit.bag_size() or (unit._deposit_requested and unit.carried_coin > 0):
		unit._commands.deposit_coin()
	elif _seek_nearby_coin_pickup():
		pass
	elif not unit.is_underground:
		if unit.job == Unit.Job.MINE and unit.carried_timber > 0:
			unit._lumber.deliver()  # a former logger hands its wood in first
		elif unit.job == Unit.Job.MINE and unit.works_surface_gold:
			_work_surface_gold()
		elif unit.job == Unit.Job.MINE:
			unit._commands.climb_down_ladder()
	elif unit._pending_mine_cell != Vector2i(-9999, -9999):
		unit._commands.mine_cell(unit._pending_mine_cell)
	elif rescue.answer_call():
		pass
	elif unit._mine_exhausted:
		_idle_near_mine_entry()
	else:
		_find_and_mine()


## The next rock in the crater; when there is none left, back to the mine.
func _work_surface_gold() -> void:
	var rock: Vector2i = unit._pending_mine_cell
	if rock == NO_CELL:
		rock = unit._grid.nearest_surface_gold(unit._grid.world_to_grid(unit.global_position), unit.get_instance_id())
	if rock != NO_CELL and not is_cell_blacklisted(rock):
		unit._commands.mine_cell(rock)
	elif unit.carried_coin > 0:
		unit._commands.deposit_coin()
	else:
		unit._commands.climb_down_ladder()


func _find_and_mine() -> void:
	# If the bag is nearly full, cash in before starting a big ore tile that
	# would waste most of its value.
	if unit.carried_coin > 0 and (unit.bag_size() - unit.carried_coin) < 5:
		unit._commands.deposit_coin()
		return

	var found: Dictionary = _survey()
	if found.gold != NO_CELL:
		unit._commands.mine_cell(found.gold)
		return
	if not found.blind.is_empty():
		# Blind dig: no discovered ore anywhere, so pick randomly among the
		# nearest few diggable faces instead of beelining to the closest one.
		unit._commands.mine_cell(found.blind.pick_random())
		return

	# Nothing diggable remains in range: cash in any cargo, then wait near the
	# shaft instead of thrashing up and down. AI miners re-scan on a tighter
	# interval (perfect worker allocation — the AI never idles long).
	unit._mine_exhausted = true
	unit._exhausted_retry_timer = Constants.ENEMY_MINER_RESCAN_INTERVAL if GameManager.is_ai_team(unit.team) else _EXHAUSTED_RETRY_SEC
	if unit.carried_coin > 0:
		unit._commands.deposit_coin()
	else:
		_idle_near_mine_entry()


## A tile was destroyed (by anyone). It may have opened a new route or ore
## pocket, so drop the exhausted flag and forget any blacklist for that cell.
func _on_cell_destroyed(grid_pos: Vector2i) -> void:
	if unit.trapped and rescue.can_reach_ladder():
		rescue.end_distress()
		unit._release_claim()
		unit._set_state(Unit.State.IDLE, "way out is open")
	unit._mine_exhausted = false
	unit._unreachable_cells.erase(grid_pos)


## Exhausted-mine idle: only surface to cash in cargo. Empty-handed miners wait
## near the shaft bottom so the retry timer can re-open the seek without a
## pointless climb up and down.
func _idle_near_mine_entry() -> void:
	var entry: Node2D = unit._nearest_friendly_mine_entry()
	if entry == null:
		return
	if unit.is_underground:
		if unit.carried_coin > 0:
			unit._commands.climb_up_ladder()
		else:
			var bottom: Vector2 = entry.call("get_ladder_bottom")
			if unit.global_position.distance_to(bottom) > GridWorld.CELL_SIZE * 1.5:
				unit._commands.move_to(bottom)
		return
	if unit.global_position.distance_to(entry.global_position) > GridWorld.CELL_SIZE * 2.0:
		unit._commands.move_to(entry.global_position)


## An idle miner with bag space looks for nearby coin pickups dropped by dead
## miners and walks over to collect them. The pickup's Area2D transfers the
## cargo on contact and flags the miner for deposit so the gold is not lost.
func _seek_nearby_coin_pickup() -> bool:
	if unit.data == null or not unit.data.is_miner:
		return false
	if unit.carried_coin >= unit.bag_size():
		return false

	var best: Node2D = null
	var best_dist: float = INF
	var range_cells: int = Constants.MINER_COIN_SCAN_RANGE_CELLS
	var range_world_sq: float = float(range_cells * range_cells) * GridWorld.CELL_SIZE * GridWorld.CELL_SIZE
	var my_grid: Vector2i = unit._grid.world_to_grid(unit.global_position)
	var my_layer_underground: bool = my_grid.y > unit._grid.Y_MIN

	for pickup in unit.get_tree().get_nodes_in_group("coin_pickups"):
		var pickup_grid: Vector2i = unit._grid.world_to_grid(pickup.global_position)
		var pickup_underground: bool = pickup_grid.y > unit._grid.Y_MIN
		if pickup_underground != my_layer_underground:
			continue
		var d_sq: float = unit.global_position.distance_squared_to(pickup.global_position)
		if d_sq > range_world_sq:
			continue
		if d_sq < best_dist:
			best_dist = d_sq
			best = pickup

	if best == null:
		return false

	# Don't spam move commands if the pickup is on the other side of an obstacle.
	unit._navigation._repath(best.global_position)
	if unit._path.is_empty():
		return false
	unit._commands.move_to(best.global_position)
	return true


func _mark_cell_unreachable(grid_pos: Vector2i) -> void:
	DebugLog.log_reject("Unit %d" % unit.get_instance_id(), "mine_cell", "no path to " + str(grid_pos))
	unit._unreachable_cells[grid_pos] = GameManager.game_msec()
	unit._release_claim()


## True while the cell is on this miner's no-path blacklist (the AI consults
## this so it doesn't re-order cells the miner already failed to reach).
func is_cell_blacklisted(grid_pos: Vector2i) -> bool:
	if not unit._unreachable_cells.has(grid_pos):
		return false
	if GameManager.game_msec() - unit._unreachable_cells[grid_pos] >= _UNREACHABLE_FORGET_MS:
		unit._unreachable_cells.erase(grid_pos)
		return false
	return true


## Looks over the whole own side (both sides once the wall is down) so no
## corner of the mine is starved. Fog of War blind dig (Revamp Phase 1): miners
## cannot see buried ore on their own. Ore only counts as discovered once it
## already yielded gold (hp < max_hp) or an Ore Sonar scan / underground lantern
## revealed it (sonar_revealed). Returns "gold": the nearest discovered ore at
## any distance, or NO_CELL, and "blind": the nearest few other faces.
## Works outward column by column, so once a few faces are known the rest of
## the mine is only checked for ore.
func _survey() -> Dictionary:
	var grid: GridWorld = unit._grid
	var center: Vector2i = grid.world_to_grid(unit.global_position)
	var level: int = unit.get_effective_miner_level()
	var id: int = unit.get_instance_id()

	var gold: Vector2i = NO_CELL
	var gold_dist: float = INF
	var blind: Array[Vector2i] = []
	var blind_dist: Array[float] = []  # sorted, parallel to blind
	for step in range(2 * (GridWorld.X_MAX - GridWorld.X_MIN) + 2):
		# 0, +1, -1, +2, -2, ... columns from the miner.
		var dx: int = (step + 1) / 2 if step % 2 == 1 else -step / 2
		var x: int = center.x + dx
		if x < GridWorld.X_MIN or x > GridWorld.X_MAX or not grid.can_dig_to(unit.team, Vector2i(x, 1)):
			continue
		var blind_reach: float = blind_dist[-1] if blind.size() == _BLIND_CHOICES else INF
		if absi(dx) > gold_dist and absi(dx) > blind_reach:
			break
		for y in range(1, GridWorld.Y_MAX + 1):
			var pos := Vector2i(x, y)
			var c: GridWorld.Cell = grid._cells.get(pos)
			if c == null or not GridMining._is_diggable_type(c.type):
				continue
			var ore: bool = c.type == GridWorld.CellType.ORE or c.type == GridWorld.CellType.FRESH_ORE
			# Depleted veins (Revamp Phase 4) fall back to blind picks.
			var known: bool = ore and (c.hp < c.max_hp or c.sonar_revealed.get(unit.team, false)) and not GridMining.is_depleted(c)
			var d: float = center.distance_to(pos)
			if d >= (gold_dist if known else blind_reach):
				continue
			if not _can_dig(pos, c, level, id):
				continue
			if known:
				gold_dist = d
				gold = pos
				continue
			var at: int = blind_dist.bsearch(d, false)
			blind.insert(at, pos)
			blind_dist.insert(at, d)
			if blind.size() > _BLIND_CHOICES:
				blind.resize(_BLIND_CHOICES)
				blind_dist.resize(_BLIND_CHOICES)
			if blind.size() == _BLIND_CHOICES:
				blind_reach = blind_dist[-1]
	return { "gold": gold, "blind": blind }


## Level gate (never walk to a tile that cannot be dug), other miners'
## reservations, tiles this miner recently failed to reach, and fully
## surrounded tiles nobody can stand next to yet.
func _can_dig(pos: Vector2i, cell: GridWorld.Cell, level: int, id: int) -> bool:
	if level < cell.miner_level_required or (cell.claimed_by != 0 and cell.claimed_by != id):
		return false
	return not is_cell_blacklisted(pos) and _has_empty_neighbor(pos)


func _has_empty_neighbor(grid_pos: Vector2i) -> bool:
	for off in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		if not unit._grid.is_solid(grid_pos + off):
			return true
	return false
