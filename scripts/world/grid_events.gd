class_name GridEvents
extends RefCounted

## Dynamic terrain & events (Revamp Phase 4): lava rising, cave-ins, and ore
## vein respawn. All timers accumulate game-time delta from GridWorld._process
## (which only ticks while GameManager.game_active), so events freeze on pause
## and game-over exactly like units and research. Random scheduling is gated
## by events_enabled — forced triggers (tests, debug) always work.

const _Constants = preload("res://scripts/autoload/constants.gd")

var grid: GridWorld
# Random event scheduling on/off; in-flight events (warning, active lava,
# pending cave-in restore) always run to completion either way.
var events_enabled: bool = true

# Game-time clock driving the schedules (seconds of active match time).
var _clock: float = 0.0

enum LavaState { IDLE, WARNING, CREEPING_UP, CREEPING_DOWN }

# Lava state machine: idle → warning → creeping up → creeping down → idle.
# The tide rises from the bottom row to a hidden cosine-wave peak, then recedes
# back down. The exact peak is never shown to the player or AI.
var _lava_state: LavaState = LavaState.IDLE
var _lava_next_at: float = 0.0
var _lava_warning_left: float = 0.0
var _lava_layers: int = 0
var _lava_timer: float = 0.0
var _lava_sweep_timer: float = 0.0
# Current tide top (float). Cells with y >= ceil(_lava_y_tide) are flooded in
# their column, up to the column's wave top. Starts at Y_MAX + 1 (empty) and
# creeps down to _lava_top_min at the peak, then back up.
var _lava_y_tide: float = float(GridWorld.Y_MAX + 1)
# Hidden peak: the lowest y the tide reaches across the wave profile.
var _lava_top_min: int = GridWorld.Y_MAX + 1
# pos -> original Cell for ore/fresh-ore tiles submerged by the current lava
# event, so their gold can be restored after the flood if they weren't mined.
var _lava_original_cells: Dictionary = {}
# All cells currently LAVA, updated incrementally as the tide moves.
var _lava_flooded_cells: Array[Vector2i] = []
# Cosine-wave profile for the current event: maps column x to the topmost y
# that becomes lava in that column. Generated during the warning.
var _lava_wave_profile: Dictionary = {}
var _lava_wave_phase: float = 0.0
var _lava_wave_freq: float = 0.0
var _lava_wave_amp: int = 0
var _lava_wave_secondary_phase: float = 0.0

# Cave-in schedule and the pending restore (pos -> original cell fields).
var _cavein_next_at: float = 0.0
var _cave_in_cells: Dictionary = {}
var _cavein_restore_left: float = 0.0
var _cavein_warning_left: float = 0.0
var _cavein_warning_center: Vector2i = Vector2i(-9999, -9999)
var _cavein_tremor_left: float = 0.0

# Ore vein respawn schedule.
var _ore_respawn_next_at: float = 0.0


func _init(g: GridWorld) -> void:
	grid = g


## Called from GridWorld._ready: the first events land inside their random
## windows after match start. The first lava rise uses the shared shuffled deck
## so its order relative to the first snowstorm/volcano is unpredictable.
func schedule_initial() -> void:
	var cached_lava: float = WeatherManager.get_initial_event_time("lava")
	if cached_lava > 0.0:
		_lava_next_at = cached_lava
	else:
		_lava_next_at = randf_range(_Constants.LAVA_MIN_INTERVAL, _Constants.LAVA_MAX_INTERVAL)
	_cavein_next_at = randf_range(_Constants.CAVEIN_MIN_INTERVAL, _Constants.CAVEIN_MAX_INTERVAL)
	_ore_respawn_next_at = _Constants.ORE_RESPAWN_INTERVAL


func _process_events(delta: float) -> void:
	_clock += delta

	# Lava: warning countdown → creeping up → creeping down → reschedule. The
	# tide rises and falls like an incoming wave; the peak is hidden. These run
	# regardless of events_enabled so a forced event always completes.
	match _lava_state:
		LavaState.WARNING:
			_lava_warning_left -= delta
			if _lava_warning_left <= 0.0:
				_lava_warning_left = 0.0
				_start_lava_creep()
		LavaState.CREEPING_UP:
			_lava_timer += delta
			_lava_sweep_timer -= delta
			var t: float = clampf(_lava_timer / _Constants.LAVA_CREEP_UP_TIME, 0.0, 1.0)
			_lava_y_tide = lerp(float(grid.Y_MAX + 1), float(_lava_top_min), _smoothstep(t))
			_apply_lava_tide()
			if _lava_sweep_timer <= 0.0:
				_lava_sweep_timer = _Constants.LAVA_SWEEP_INTERVAL
				_kill_units_in_lava()
			if _lava_timer >= _Constants.LAVA_CREEP_UP_TIME:
				_lava_state = LavaState.CREEPING_DOWN
				_lava_timer = 0.0
		LavaState.CREEPING_DOWN:
			_lava_timer += delta
			var t: float = clampf(_lava_timer / _Constants.LAVA_CREEP_DOWN_TIME, 0.0, 1.0)
			_lava_y_tide = lerp(float(_lava_top_min), float(grid.Y_MAX + 1), _smoothstep(t))
			_apply_lava_tide()
			if _lava_timer >= _Constants.LAVA_CREEP_DOWN_TIME:
				_finish_lava_event()
		LavaState.IDLE:
			if events_enabled and _clock >= _lava_next_at:
				_start_lava_warning()

	# Cave-in: warning → collapse → rock restore. The restore always ticks;
	# only new random cave-ins are gated by events_enabled.
	if _cavein_warning_left > 0.0:
		_cavein_warning_left -= delta
		if _cavein_warning_left <= 0.0:
			_cavein_warning_left = 0.0
			_trigger_cave_in(_cavein_warning_center)
	elif _cavein_restore_left > 0.0:
		_cavein_restore_left -= delta
		if _cavein_restore_left <= 0.0:
			_cavein_restore_left = 0.0
			_restore_cave_in()
	elif events_enabled and _clock >= _cavein_next_at - _get_cavein_warning_time():
		_start_cavein_warning()
	elif _cavein_tremor_left > 0.0:
		_cavein_tremor_left -= delta
		if _cavein_tremor_left <= 0.0:
			_cavein_tremor_left = 0.0
			_trigger_cave_in(_cavein_warning_center)
	elif events_enabled and _clock >= _cavein_next_at:
		_start_cavein_tremor()

	# Ore respawn.
	if events_enabled and _clock >= _ore_respawn_next_at:
		_ore_respawn_next_at = _clock + _Constants.ORE_RESPAWN_INTERVAL
		respawn_ore(false)


# ─── Online ───

## What a guest needs to show the lava: the phase, its clocks and the wave.
func state() -> Dictionary:
	var tops := PackedByteArray()
	for x in range(grid.X_MIN, grid.X_MAX + 1):
		tops.append(clampi(_lava_wave_profile.get(x, 0), 0, 255))
	return {"phase": _lava_state, "warning": _lava_warning_left, "timer": _lava_timer, "layers": _lava_layers,
		"top": _lava_top_min, "wave": tops if not _lava_wave_profile.is_empty() else PackedByteArray()}


func show_state(new: Dictionary) -> void:
	var was: LavaState = _lava_state
	_lava_state = new.phase
	_lava_warning_left = new.warning
	_lava_timer = new.timer
	_lava_layers = new.layers
	_lava_top_min = new.top
	_lava_wave_profile.clear()
	for i in range(new.wave.size()):
		_lava_wave_profile[grid.X_MIN + i] = int(new.wave[i])
	if _lava_state == was:
		return
	if _lava_state == LavaState.WARNING:
		AudioManager.play("rumble", Vector2.INF, -4.0)
		_shake(4.0)
		grid.lava_warning_started.emit(_lava_warning_left, _lava_layers)
	elif _lava_state == LavaState.IDLE:
		grid.lava_receded.emit()
	elif was == LavaState.IDLE or was == LavaState.WARNING:
		AudioManager.play("rumble", Vector2.INF, 0.0)
		_shake(8.0)
		grid.lava_risen.emit(_lava_layers)


## On a guest's machine: the clocks between two reports from the host. The
## flooded cells themselves arrive like any other change of the ground.
func count_down(delta: float) -> void:
	match _lava_state:
		LavaState.WARNING:
			_lava_warning_left = maxf(0.05, _lava_warning_left - delta)
		LavaState.CREEPING_UP, LavaState.CREEPING_DOWN:
			_lava_timer += delta


# ─── Lava rising ───

func is_lava_warning() -> bool:
	return _lava_state == LavaState.WARNING


func is_lava_active() -> bool:
	return _lava_state == LavaState.CREEPING_UP or _lava_state == LavaState.CREEPING_DOWN


func get_lava_warning_remaining() -> float:
	return _lava_warning_left


## Called when a volcano eruption warning starts: accelerate any pending or
## in-progress lava rise by halving its remaining time.
func halve_remaining_time() -> void:
	match _lava_state:
		LavaState.WARNING:
			_lava_warning_left *= 0.5
		LavaState.CREEPING_UP:
			# Advance the timer so only half the remaining up-time is left.
			var remaining: float = maxf(0.0, _Constants.LAVA_CREEP_UP_TIME - _lava_timer)
			_lava_timer += remaining * 0.5
		LavaState.CREEPING_DOWN:
			var remaining: float = maxf(0.0, _Constants.LAVA_CREEP_DOWN_TIME - _lava_timer)
			_lava_timer += remaining * 0.5
		LavaState.IDLE:
			if _lava_next_at > _clock:
				_lava_next_at = _clock + (_lava_next_at - _clock) * 0.5


## Ease-in-out curve for a more natural tide motion.
func _smoothstep(t: float) -> float:
	return t * t * (3.0 - 2.0 * t)


func _start_lava_warning(layers: int = -1) -> void:
	if _lava_state != LavaState.IDLE:
		return
	if layers > 0:
		_lava_layers = layers
	else:
		# Pick a random flood top. Layer 1 is shallowest, layer 7 is deepest;
		# flooding more layers means a lower (more severe) top layer. The most
		# severe top layer (3) is gated behind LAVA_TOP_LAYER_UNLOCK_TIME.
		var unlock_time: float = _Constants.LAVA_TOP_LAYER_UNLOCK_TIME
		var min_top: int = _Constants.LAVA_TOP_LAYER_MIN
		if _clock < unlock_time:
			var early_min: int = _Constants.LAVA_TOP_LAYER_EARLY_MIN
			var t: float = _clock / unlock_time
			min_top = int(round(lerp(float(early_min), float(min_top), t)))
		min_top = clampi(min_top, _Constants.LAVA_TOP_LAYER_MIN, _Constants.LAVA_TOP_LAYER_MAX)
		var top: int = randi_range(min_top, _Constants.LAVA_TOP_LAYER_MAX)
		_lava_layers = _Constants.LAVA_TOP_LAYER_MAX - top + 1
	var warning: float = _Constants.LAVA_WARNING_TIME
	_lava_warning_left = warning
	_lava_state = LavaState.WARNING
	_generate_lava_wave()
	DebugLog.log_command("GridEvents", "lava_warning", "layers=%d warning=%.0fs" % [_lava_layers, warning])
	AudioManager.play("rumble", Vector2.INF, -4.0)
	_shake(4.0)
	grid.lava_warning_started.emit(warning, _lava_layers)
	grid.queue_redraw()


## Top row of the lava zone for the current layer count.
func _lava_zone_top() -> int:
	return grid.Y_MAX - _lava_layers * _Constants.ROWS_PER_LAYER + 1


## Highest the lava reaches (lowest y) across the current wave profile.
func _lava_zone_top_min() -> int:
	var top: int = grid.Y_MAX + 1
	for x in range(grid.X_MIN, grid.X_MAX + 1):
		top = mini(top, _lava_top_at_x(x))
	return top if not _lava_wave_profile.is_empty() else _lava_zone_top()


## Shallowest the lava reaches (highest y) across the current wave profile.
func _lava_zone_top_max() -> int:
	var top: int = grid.Y_MIN - 1
	for x in range(grid.X_MIN, grid.X_MAX + 1):
		top = maxi(top, _lava_top_at_x(x))
	return top if not _lava_wave_profile.is_empty() else _lava_zone_top()


## Cosine-wave top for a single column. The base flat top is perturbed by a
## primary wave plus a smaller secondary wave so peaks and dips look uneven.
func _lava_top_at_x(x: int) -> int:
	if _lava_wave_profile.is_empty():
		return _lava_zone_top()
	return _lava_wave_profile.get(x, _lava_zone_top())


## Generate a new wave profile from the current layer count. The profile varies
## per event so each rise has a different non-linear shape.
func _generate_lava_wave() -> void:
	_lava_wave_profile.clear()
	var base_top: int = _lava_zone_top()
	var width: float = float(grid.X_MAX - grid.X_MIN)
	if width <= 0.0:
		width = 1.0
	_lava_wave_amp = randi_range(_Constants.LAVA_WAVE_AMPLITUDE_MIN, _Constants.LAVA_WAVE_AMPLITUDE_MAX)
	var cycles: float = randf_range(_Constants.LAVA_WAVE_CYCLES_MIN, _Constants.LAVA_WAVE_CYCLES_MAX)
	_lava_wave_freq = TAU * cycles / width
	_lava_wave_phase = randf() * TAU
	_lava_wave_secondary_phase = randf() * TAU
	for x in range(grid.X_MIN, grid.X_MAX + 1):
		var nx: float = float(x - grid.X_MIN)
		var primary: float = _lava_wave_amp * cos(_lava_wave_freq * nx + _lava_wave_phase)
		var secondary: float = _Constants.LAVA_WAVE_SECONDARY_AMP * cos(
			(TAU * _Constants.LAVA_WAVE_SECONDARY_CYCLES / width) * nx + _lava_wave_secondary_phase)
		var top: int = base_top + roundi(primary + secondary)
		# Clamp so the wave never leaves the underground and never floods the
		# entire map from the surface.
		top = clampi(top, grid.Y_MIN + 1, grid.Y_MAX)
		_lava_wave_profile[x] = top


func _start_lava_creep() -> void:
	_lava_state = LavaState.CREEPING_UP
	_lava_timer = 0.0
	_lava_y_tide = float(grid.Y_MAX + 1)
	_lava_top_min = _lava_zone_top_min()
	_lava_original_cells.clear()
	_lava_flooded_cells.clear()
	_lava_sweep_timer = _Constants.LAVA_SWEEP_INTERVAL
	DebugLog.log_command("GridEvents", "lava_creep_started", "layers=%d peak=%d" % [_lava_layers, _lava_top_min])
	AudioManager.play("rumble", Vector2.INF, 0.0)
	_shake(8.0)
	grid.lava_risen.emit(_lava_layers)
	grid.queue_redraw()


## Test/debug hook: skip warning and creep, flood instantly to the wave peak and
## begin receding. This preserves the old test assumption that force_lava_rise
## makes lava active immediately.
func force_full_rise(layers: int) -> void:
	if _lava_state != LavaState.IDLE:
		return
	_lava_layers = layers
	_lava_warning_left = 0.0
	if _lava_wave_profile.is_empty():
		_generate_lava_wave()
	_lava_top_min = _lava_zone_top_min()
	_lava_y_tide = float(_lava_top_min)
	_lava_state = LavaState.CREEPING_DOWN
	_lava_timer = 0.0
	_lava_original_cells.clear()
	_lava_flooded_cells.clear()
	_lava_sweep_timer = _Constants.LAVA_SWEEP_INTERVAL
	_apply_lava_tide()
	grid.lava_risen.emit(_lava_layers)
	grid.queue_redraw()


## Applies the current tide level: converts newly flooded cells to lava and
## recedes cells the tide has left behind. Called every frame while creeping.
func _apply_lava_tide() -> void:
	var tide_top: int = ceili(_lava_y_tide)
	var new_flooded: Dictionary[Vector2i, bool] = {}
	for x in range(grid.X_MIN, grid.X_MAX + 1):
		var col_top: int = maxi(_lava_top_at_x(x), tide_top)
		for y in range(col_top, grid.Y_MAX + 1):
			var pos: Vector2i = Vector2i(x, y)
			var cell: GridWorld.Cell = grid._cells.get(pos)
			if (cell != null and cell.is_wall) or GridWorld.layout.is_ring_tunnel(pos):
				continue
			if cell == null or cell.type != GridWorld.CellType.LAVA:
				# Preserve existing gold deposits so unmined ore survives the flood.
				if cell != null and (cell.type == GridWorld.CellType.ORE or cell.type == GridWorld.CellType.FRESH_ORE) and cell.coin_remaining > 0:
					_lava_original_cells[pos] = cell
				var layer: int = (y - 1) / _Constants.ROWS_PER_LAYER + 1
				# Level 99 gate: lava is indestructible and undiggable.
				grid._cells[pos] = GridWorld.Cell.new(GridWorld.CellType.LAVA, layer, 99, 9999, 0)
				if grid._astar.is_in_boundsv(pos):
					grid._astar.set_point_solid(pos, true)
				grid._cell_flash[pos] = 0.6
				_kill_unit_in_cell(pos)
				_destroy_lantern_in_cell(pos)
			new_flooded[pos] = true
	# Recede any cells that are no longer in the tide.
	for pos: Vector2i in _lava_flooded_cells:
		if new_flooded.has(pos):
			continue
		var cell: GridWorld.Cell = grid._cells.get(pos)
		if cell == null or cell.type != GridWorld.CellType.LAVA:
			continue
		_recede_cell(pos)
	_lava_flooded_cells.assign(new_flooded.keys())
	grid.queue_redraw()


## Converts a single lava cell back to magma rock / fresh ore / its original
## ore deposit once the tide recedes past it.
func _recede_cell(pos: Vector2i) -> void:
	var cell: GridWorld.Cell = grid._cells.get(pos)
	if cell == null or cell.type != GridWorld.CellType.LAVA:
		return
	var layer: int = (pos.y - 1) / _Constants.ROWS_PER_LAYER + 1
	var ml_req: int = grid._map_gen._layer_miner_level(layer)
	# Fresh ore only appears on the deepest three layers; higher flooded
	# layers reset to empty magma rock.
	var can_spawn_gold: bool = layer >= 5
	# If this tile held an unmined gold deposit before the flood,
	# restore it exactly as it was.
	var backup: GridWorld.Cell = _lava_original_cells.get(pos)
	if backup != null and backup.coin_remaining > 0:
		grid._cells[pos] = backup
		if grid._astar.is_in_boundsv(pos):
			grid._astar.set_point_solid(pos, true)
		grid._cell_flash[pos] = 0.6
		return
	if can_spawn_gold and randf() < _Constants.MAGMA_ORE_CHANCE:
		var coin: int = randi_range(_Constants.MAGMA_ORE_MIN, _Constants.MAGMA_ORE_MAX)
		grid._cells[pos] = GridWorld.Cell.new(GridWorld.CellType.FRESH_ORE, layer, ml_req, _Constants.MAGMA_ROCK_HP, coin)
	else:
		grid._cells[pos] = GridWorld.Cell.new(GridWorld.CellType.MAGMA_ROCK, layer, ml_req, _Constants.MAGMA_ROCK_HP, 0)
	# Magma rock blocks like dirt until dug out.
	if grid._astar.is_in_boundsv(pos):
		grid._astar.set_point_solid(pos, true)
	grid._cell_flash[pos] = 0.6


## Kills a unit standing in a specific lava cell. Called incrementally as the
## tide floods a cell, so units are caught the moment lava touches them.
func _kill_unit_in_cell(pos: Vector2i) -> void:
	for unit in grid.get_tree().get_nodes_in_group("units"):
		if not unit.is_underground:
			continue
		if grid.world_to_grid(unit.global_position) != pos:
			continue
		var cell: GridWorld.Cell = grid._cells.get(pos)
		if cell != null and cell.type == GridWorld.CellType.LAVA:
			unit.die_in_lava()


## Destroys an underground lantern in a specific lava cell.
func _destroy_lantern_in_cell(pos: Vector2i) -> void:
	for lantern in grid.get_tree().get_nodes_in_group("lanterns"):
		if not lantern.is_underground_lantern:
			continue
		if grid.world_to_grid(lantern.global_position) != pos:
			continue
		lantern._destroy()


func _finish_lava_event() -> void:
	# Ensure any remaining lava is receded.
	for pos: Vector2i in _lava_flooded_cells:
		_recede_cell(pos)
	_lava_original_cells.clear()
	_lava_flooded_cells.clear()
	_lava_wave_profile.clear()
	_lava_layers = 0
	_lava_top_min = grid.Y_MAX + 1
	_lava_y_tide = float(grid.Y_MAX + 1)
	_lava_state = LavaState.IDLE
	_lava_timer = 0.0
	DebugLog.log_command("GridEvents", "lava_receded", "")
	grid.lava_receded.emit()
	_lava_next_at = _clock + randf_range(_Constants.LAVA_MIN_INTERVAL, _Constants.LAVA_MAX_INTERVAL)
	grid.queue_redraw()


## Instantly kills every unit standing in a current lava cell (no cargo drop —
## the coin melts). Runs periodically while the tide is moving, catching
## stragglers whose in-flight paths carried them into already-flooded cells.
func _kill_units_in_lava() -> void:
	for unit in grid.get_tree().get_nodes_in_group("units"):
		if not unit.is_underground:
			continue
		var upos: Vector2i = grid.world_to_grid(unit.global_position)
		var cell: GridWorld.Cell = grid._cells.get(upos)
		if cell != null and cell.type == GridWorld.CellType.LAVA:
			unit.die_in_lava()


# ─── Cave-ins ───

func is_cave_in_rock(grid_pos: Vector2i) -> bool:
	var cell: GridWorld.Cell = grid._cells.get(grid_pos)
	return cell != null and cell.type == GridWorld.CellType.SOLID_ROCK


func _pick_cave_in_center() -> Vector2i:
	# Anywhere underground, clear of the walls between the mines.
	for _attempt in range(20):
		var x: int = randi_range(grid.X_MIN + 2, grid.X_MAX - 2)
		if [x - 1, x, x + 1].any(func(column: int) -> bool:
				return GridWorld.layout.mine_owner(Vector2i(column, 1)) == MapDefinition.NOBODY):
			continue
		return Vector2i(x, randi_range(2, grid.Y_MAX - 1))
	return Vector2i(-20, 10)


## Weather Alert (Revamp Phase 6+): seconds of heads-up before a random cave-in.
## Zero when neither team has researched the tech.
func _get_cavein_warning_time() -> float:
	var bonus: float = ResearchManager.best_stat_bonus(GameManager.teams, "weather_warning_bonus")
	if bonus <= 0.0:
		return 0.0
	return _Constants.WEATHER_ALERT_CAVEIN_WARNING


## Start the cave-in warning phase: emit a signal and subtle audio, then the
## collapse triggers after WEATHER_ALERT_CAVEIN_WARNING seconds.
func _start_cavein_warning() -> void:
	if _cavein_warning_left > 0.0:
		return
	_cavein_warning_center = _pick_cave_in_center()
	_cavein_warning_left = _Constants.WEATHER_ALERT_CAVEIN_WARNING
	DebugLog.log_command("GridEvents", "cave_in_warning", "center=%s warning=%.0fs" % [str(_cavein_warning_center), _cavein_warning_left])
	AudioManager.play("rumble", Vector2.INF, -12.0)
	grid.cave_in_warning.emit(_cavein_warning_left, _cavein_warning_center)


## Unwarned cave-ins still settle first: a short, location-free rumble and
## camera shiver (presentation listens to cave_in_tremor) before the rock
## drops. The located warning stays a Weather Alert research perk.
func _start_cavein_tremor() -> void:
	_cavein_warning_center = _pick_cave_in_center()
	_cavein_tremor_left = _Constants.CAVEIN_TREMOR_SEC
	AudioManager.play("rumble", Vector2.INF, -16.0)
	_shake(2.0)
	grid.cave_in_tremor.emit(_cavein_tremor_left)


func _trigger_cave_in(center: Vector2i) -> void:
	var half: int = _Constants.CAVEIN_AREA_SIZE / 2
	for dx in range(-half, half + 1):
		for dy in range(-half, half + 1):
			var pos: Vector2i = center + Vector2i(dx, dy)
			var cell: GridWorld.Cell = grid._cells.get(pos)
			if cell == null or cell.is_wall:
				continue
			if not _is_diggable_type(cell.type):
				continue
			_cave_in_cells[pos] = {
				"type": cell.type,
				"hp": cell.hp,
				"max_hp": cell.max_hp,
				"ml": cell.miner_level_required,
			}
			# Indestructible while the rock settles (level 99 gate + guard in
			# damage_cell); A* stays solid because hp > 0.
			cell.type = GridWorld.CellType.SOLID_ROCK
			cell.hp = 9999
			cell.max_hp = 9999
			cell.miner_level_required = 99
			grid._cell_flash[pos] = 0.6
	_cavein_restore_left = _Constants.CAVEIN_ROCK_DURATION

	# Units caught in the collapse take damage and are shoved to safety.
	for unit in grid.get_tree().get_nodes_in_group("units"):
		if not unit.is_underground:
			continue
		var upos: Vector2i = grid.world_to_grid(unit.global_position)
		if absi(upos.x - center.x) > half or absi(upos.y - center.y) > half:
			continue
		unit.take_damage(_Constants.CAVEIN_DAMAGE)
		if unit._state == Unit.State.DEAD:
			continue
		# Reinforced Pack (Revamp Phase 6): miners take the damage but brace
		# against the shove — no push/reposition.
		if unit.data.is_miner and ResearchManager.has_branch(unit.team, "reinforced_pack"):
			continue
		var escape: Vector2i = grid._path.nearest_walkable_cell(upos, 6)
		if grid._path.is_walkable(escape):
			unit._clear_target()
			unit._set_state(Unit.State.IDLE, "cave-in push")
			unit.global_position = grid.grid_to_world(escape)

	# Underground lanterns in the area are destroyed.
	for lantern in grid.get_tree().get_nodes_in_group("lanterns"):
		if not lantern.is_underground_lantern:
			continue
		var lpos: Vector2i = grid.world_to_grid(lantern.global_position)
		if absi(lpos.x - center.x) <= half and absi(lpos.y - center.y) <= half:
			lantern._destroy()

	DebugLog.log_command("GridEvents", "cave_in", "center=%s cells=%d" % [str(center), _cave_in_cells.size()])
	AudioManager.play("blast", grid.grid_to_world(center), -4.0)
	_shake(8.0)
	grid.cave_in_occurred.emit(center)
	_cavein_next_at = _clock + randf_range(_Constants.CAVEIN_MIN_INTERVAL, _Constants.CAVEIN_MAX_INTERVAL)
	grid.queue_redraw()


func _restore_cave_in() -> void:
	for pos in _cave_in_cells:
		var cell: GridWorld.Cell = grid._cells.get(pos)
		if cell == null or cell.type != GridWorld.CellType.SOLID_ROCK:
			continue
		var backup: Dictionary = _cave_in_cells[pos]
		cell.type = backup.type
		cell.hp = backup.hp
		cell.max_hp = backup.max_hp
		cell.miner_level_required = backup.ml
		grid._cell_flash[pos] = 0.3
	_cave_in_cells.clear()
	grid.queue_redraw()


# ─── Ore vein respawn ───

## Spawns up to ORE_RESPAWN_COUNT fresh veins on random DIRT cells in deep
## layers when the ore count is below the threshold (force skips the check —
## tests and debug hooks). Returns the number of veins spawned.
func respawn_ore(force: bool = false) -> int:
	if not force:
		var ore_count: int = 0
		for pos in grid._cells:
			var t: GridWorld.CellType = grid._cells[pos].type
			if t == GridWorld.CellType.ORE or t == GridWorld.CellType.FRESH_ORE:
				ore_count += 1
		if ore_count >= _Constants.ORE_RESPAWN_THRESHOLD:
			return 0
	var candidates: Array = []
	for pos in grid._cells:
		var cell: GridWorld.Cell = grid._cells[pos]
		if cell.type == GridWorld.CellType.DIRT and cell.layer >= _Constants.ORE_RESPAWN_MIN_LAYER:
			candidates.append(pos)
	candidates.shuffle()
	var spawned: int = 0
	for pos in candidates.slice(0, mini(_Constants.ORE_RESPAWN_COUNT, candidates.size())):
		var cell: GridWorld.Cell = grid._cells[pos]
		var coin_range: Vector2i = _Constants.LAYER_COIN_RANGES[cell.layer]
		var coin: int = randi_range(coin_range.x, coin_range.y)
		cell.type = GridWorld.CellType.ORE
		cell.coin_value = coin
		cell.coin_remaining = coin
		spawned += 1
	if spawned > 0:
		DebugLog.log_command("GridEvents", "ore_respawn", "spawned=%d" % spawned)
		grid.queue_redraw()
	return spawned


# ─── Shared ───

func _is_diggable_type(t: GridWorld.CellType) -> bool:
	return t == GridWorld.CellType.DIRT or t == GridWorld.CellType.ORE \
		or t == GridWorld.CellType.MAGMA_ROCK or t == GridWorld.CellType.FRESH_ORE


func _shake(strength: float) -> void:
	var pc: PlayerController = grid.get_node_or_null("/root/Main/PlayerController")
	if pc != null:
		pc.add_shake(strength)
