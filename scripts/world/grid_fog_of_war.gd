class_name GridFogOfWar
extends RefCounted

var grid: GridWorld

## The circles each team's vision was last stamped from. While they stay the
## same so does the vision, and the whole pass is skipped.
var _stamped: Dictionary = {}
var _lit: Dictionary = {}  # team -> what _merge_circles last returned
var _reaches: Dictionary = {}  # radius -> _circle_reaches
var _turn: int = 0


func _init(g: GridWorld) -> void:
	grid = g


## One side per frame, in turn: nobody notices the delay, and it keeps the most
## expensive part of the simulation the same however many sides play.
func tick() -> void:
	for i in range(GameManager.teams.size()):
		var team: GameManager.Team = GameManager.teams[i]
		if i != _turn and _stamped.has(team):
			continue
		_update_vision(team)
		if team == GameManager.Team.PLAYER:
			_detect_player_fog_changes()
	_turn = (_turn + 1) % GameManager.teams.size()


## Fog of War: both teams' maps start fully fogged (never seen).
func _init_vision_maps() -> void:
	_stamped.clear()
	for team in GameManager.teams:
		var vision_cols: Array = []
		var memory_cols: Array = []
		for x in range(grid.X_MIN, grid.X_MAX + 1):
			var vision_col: Array = []
			var memory_col: Array = []
			for y in range(grid.SURFACE_TOP, grid.LAST_ROW + 1):
				vision_col.append(false)
				memory_col.append(-1.0)
			vision_cols.append(vision_col)
			memory_cols.append(memory_col)
		grid._vision_maps[team] = vision_cols
		grid._memory_maps[team] = memory_cols


## Recomputes one team's vision from scratch: every currently visible cell is
## demoted to memory (timestamped now), then all vision sources re-reveal
## their circles. For the PLAYER team this also maintains the frozen enemy
## silhouettes (a unit that just left vision leaves a "?" ghost behind).
func _update_vision(team: GameManager.Team) -> void:
	var vision: Array = grid._vision_maps[team]
	var memory: Array = grid._memory_maps[team]
	var now: float = GameManager.match_time

	# Perf pass: crowded armies put many sources on the same cell with the
	# same radius and layer; each distinct circle only needs stamping once.
	var circles: Dictionary = {}
	for source in _get_vision_sources(team):
		var cell: Vector2i = source[0]
		circles[(((cell.x + 2048) * 8192 + (cell.y + 2048)) * 256 + int(source[1])) * 4 + int(source[2])] = source
	var last: Dictionary = _stamped.get(team, {})
	if circles.size() != last.size() or not circles.has_all(last.keys()):
		_restamp(team, vision, memory, circles.values(), now)
		_stamped[team] = circles

	if team == GameManager.Team.PLAYER:
		_track_ghosts(team, now)


## Crowded armies overlap heavily, so the circles are first merged into lit
## stretches per column; only columns whose stretches changed are rewritten.
func _restamp(team: GameManager.Team, vision: Array, memory: Array, sources: Array, now: float) -> void:
	var lit: Dictionary = _merge_circles(sources)
	var last: Dictionary = _lit.get(team, {})
	# The maps were reset (or a test drew on them): rewrite every column.
	var full: bool = not _stamped.has(team)
	_lit[team] = lit
	var none := PackedInt32Array()
	for ix in range(vision.size()):
		var stretches: PackedInt32Array = lit.get(ix, none)
		if not full and stretches == last.get(ix, none):
			continue
		var seen: Array = vision[ix]
		# Perf (mountain valley): native find/rfind bound the rows to walk
		# instead of the whole column; same cells demoted.
		var first: int = seen.find(true)
		if first >= 0:
			var remembered: Array = memory[ix]
			for iy in range(first, seen.rfind(true) + 1):
				if seen[iy]:
					remembered[iy] = now
					seen[iy] = false
		for i in range(0, stretches.size(), 2):
			for iy in range(stretches[i], stretches[i + 1] + 1):
				seen[iy] = true


## Column index -> [first row, last row, first row, last row, ...] lit by any of
## the circles, in order and without overlaps. Same cells as _reveal_circle.
func _merge_circles(sources: Array) -> Dictionary:
	var spans := PackedInt64Array()
	var width: int = grid.X_MAX - grid.X_MIN + 1
	var surface_top: int = grid.SURFACE_TOP
	for source: Array in sources:
		var center: Vector2i = source[0]
		var radius: int = source[1]
		var top: int = (grid.Y_MIN + 1 if source[2] == GridWorld.VISION_LAYER_UNDERGROUND else surface_top) - surface_top
		var bottom: int = (grid.Y_MIN if source[2] == GridWorld.VISION_LAYER_SURFACE else grid.LAST_ROW) - surface_top
		var row: int = center.y - surface_top
		var column: int = center.x - grid.X_MIN - radius
		for reach: int in _circle_reaches(radius):
			if column >= 0 and column < width:
				var from: int = maxi(row - reach, top)
				var to: int = mini(row + reach, bottom)
				if from <= to:
					spans.append((column << 32) | (from << 16) | to)
			column += 1
	spans.sort()
	var lit: Dictionary = {}
	var at: int = -1
	var from_row: int = 0
	var to_row: int = -1
	var merged := PackedInt32Array()
	for span: int in spans:
		var ix: int = span >> 32
		var from: int = (span >> 16) & 0xFFFF
		var to: int = span & 0xFFFF
		if ix == at and from <= to_row + 1:
			to_row = maxi(to_row, to)
			continue
		if at >= 0:
			merged.append(from_row)
			merged.append(to_row)
			if ix != at:
				lit[at] = merged
				merged = PackedInt32Array()
		at = ix
		from_row = from
		to_row = to
	if at >= 0:
		merged.append(from_row)
		merged.append(to_row)
		lit[at] = merged
	return lit


## Half the height of a circle in each of its columns, left to right.
func _circle_reaches(radius: int) -> PackedInt32Array:
	if not _reaches.has(radius):
		var reaches := PackedInt32Array()
		for dx in range(-radius, radius + 1):
			reaches.append(int(sqrt(float(radius * radius - dx * dx))))
		_reaches[radius] = reaches
	return _reaches[radius]


func _track_ghosts(team: GameManager.Team, now: float) -> void:
	# Ghost tracking: an enemy that was visible last frame but is not now
	# leaves a frozen silhouette at its current position. Units that died
	# in view are skipped — a corpse fades, it does not become a "?".
	var now_visible: Dictionary = {}
	for unit in GameManager.get_enemy_units(team):
		if unit._state == Unit.State.DEAD:
			continue
		var id: int = unit.get_instance_id()
		if _is_cell_visible(team, grid.world_to_grid(unit.global_position)):
			now_visible[id] = true
		elif grid._prev_visible_enemies.has(id):
			grid._unit_ghosts[id] = {
				"pos": unit.global_position,
				"unit_name": unit.data.unit_name,
				"expires": now + grid._Constants.FOG_MEMORY_DURATION,
			}
	grid._prev_visible_enemies = now_visible
	# A ghost whose cell is visible again is redundant — the real unit shows.
	for id in grid._unit_ghosts.keys():
		if _is_cell_visible(team, grid.world_to_grid(grid._unit_ghosts[id].pos)):
			grid._unit_ghosts.erase(id)


## 3D perf: per-cell player fog-state change detection. _update_vision runs
## every frame and used to notify nobody, so the 3D fog/terrain projections
## polled fog_state_at on fixed timers and rebuilt whether or not anything
## changed. This pass diffs the player's per-cell state (visible / remembered
## / hidden — memory expiry included, since a state can flip on time alone)
## against the previous frame; on any difference it bumps
## grid.player_fog_revision and records the cells so chunk-granular consumers
## (Terrain3D) can dirty only the chunks that actually changed. One O(cells)
## compare pass, cheap next to the recompute itself. Plain per-column Arrays
## (not Packed) so aliased element writes land in the stored columns.
var _prev_player_states: Array = []  # per-column Array[int], -1 = first-pass baseline
var _prev_reveal_all: bool = false
## Perf (mountain valley): per column, the first/last row whose recorded state
## is not 0 (hidden); lo > hi when the whole column is hidden. A hidden cell
## only changes state by becoming visible (memory is written solely by the
## demotion pass, for cells that were visible — state 2 — the frame before),
## so each column's diff walks just its visible rows plus these bounds.
var _state_lo := PackedInt32Array()
var _state_hi := PackedInt32Array()
## Set once a diff pass ran under reveal_all: every state is 2 and stays 2
## while reveal_all holds, so the next passes have nothing to compare.
var _reveal_all_settled: bool = false


func _detect_player_fog_changes() -> void:
	var vision: Array = grid._vision_maps[GameManager.Team.PLAYER]
	var memory: Array = grid._memory_maps[GameManager.Team.PLAYER]
	var now: float = GameManager.match_time
	var duration: float = grid._Constants.FOG_MEMORY_DURATION
	var reveal_all: bool = grid._reveal_all.get(GameManager.Team.PLAYER, false)
	var changed := reveal_all != _prev_reveal_all
	_prev_reveal_all = reveal_all
	var width: int = vision.size()
	if _prev_player_states.size() != width:
		_prev_player_states.clear()
		_state_lo.resize(width)
		_state_hi.resize(width)
		_reveal_all_settled = false
		for ix in range(width):
			var states: Array = []
			states.resize(vision[ix].size())
			states.fill(-1)
			_prev_player_states.append(states)
			# The -1 sentinel counts as non-hidden: the first pass walks all.
			_state_lo[ix] = 0
			_state_hi[ix] = states.size() - 1
	if reveal_all and not changed and _reveal_all_settled:
		return
	var dropped: int = 0
	# reveal_all, or its toggle this frame, can change any cell.
	var full := reveal_all or changed
	for ix in range(width):
		var states: Array = _prev_player_states[ix]
		var vcol: Array = vision[ix]
		var mcol: Array = memory[ix]
		var lo: int = _state_lo[ix]
		var hi: int = _state_hi[ix]
		if full:
			lo = 0
			hi = states.size() - 1
		else:
			var vlo: int = vcol.find(true)
			if vlo >= 0:
				lo = mini(lo, vlo)
				hi = maxi(hi, vcol.rfind(true))
		# A column that is dark and was dark cannot change.
		if lo > hi:
			continue
		# Rows outside [lo, hi] were hidden and are not visible now: they
		# stay hidden, so only the bounded rows are compared.
		var new_lo: int = states.size()
		var new_hi: int = -1
		for iy in range(lo, hi + 1):
			var state := 2
			if not reveal_all and not vcol[iy]:
				state = 0
				var last_seen: float = mcol[iy]
				var elapsed: float = now - last_seen
				if last_seen >= 0.0 and elapsed >= 0.0 and elapsed < duration:
					state = 1
			if states[iy] != state:
				# -1 is the never-observed sentinel: count it as a change too,
				# otherwise the initial vision reveal at match start (the
				# consumer's assumed all-hidden baseline) would never trigger
				# a rebuild. Costs one full fog/terrain rebuild per match.
				changed = true
				# Capped accumulation: standalone 2D runs have no Terrain3D
				# draining this, and a big bounded set still maps to "dirty
				# everything" for the chunk-granular consumer. Past the cap
				# the excess is dropped — but never silently: the overflow
				# flag + warning make the burst observable, and Fog3D's
				# full-refresh fallback guarantees the visuals still catch up.
				if grid._player_fog_changed_cells.size() < grid.PLAYER_FOG_CHANGE_CAP:
					grid._player_fog_changed_cells[Vector2i(ix + grid.X_MIN, iy + grid.SURFACE_TOP)] = true
				else:
					dropped += 1
				states[iy] = state
			if state != 0:
				if new_lo > iy:
					new_lo = iy
				new_hi = iy
		_state_lo[ix] = new_lo
		_state_hi[ix] = new_hi
	_reveal_all_settled = reveal_all
	if dropped > 0:
		grid.player_fog_overflow = true
		var detail: String = "%d cells dropped past the %d-cell cap in one diff pass" % [dropped, grid.PLAYER_FOG_CHANGE_CAP]
		DebugLog.log_reject("GridWorld", "player_fog_change_accumulate", detail)
		push_warning("Fog diff overflow: " + detail)
	if changed:
		grid.player_fog_revision += 1


## Every vision source for a team as [center_cell, radius_cells, layer_mask]
## triples: living units (per-type radii), the team's building, its mine
## entry (surface only), built lanterns, and built sentry towers (surface only). A raging snowstorm
## (Revamp Phase 5) scales unit, lantern, and tower radius; buildings keep
## their full radius.
func _get_vision_sources(team: GameManager.Team) -> Array:
	var sources: Array = []
	# Allies see what the other sees (online teams; otherwise only the side itself).
	for ally in GameManager.allies_of(team):
		_add_vision_sources(ally, sources)
	return sources


func _add_vision_sources(team: GameManager.Team, sources: Array) -> void:
	for unit: Unit in Unit.allies(grid.get_tree(), team):
		if unit._state == Unit.State.DEAD:
			continue
		var weather_mult: float = WeatherManager.get_unit_vision_multiplier(unit)
		var radius: int = maxi(1, roundi(unit.get_vision_radius() * weather_mult))
		if radius > 0:
			sources.append([grid.world_to_grid(unit.global_position), radius, unit.get_vision_layer()])
	for b in grid.get_tree().get_nodes_in_group("buildings"):
		if b.get("team") == team:
			var b_cell: Vector2i = grid.world_to_grid(b.global_position)
			sources.append([b_cell, grid._Constants.VISION_BUILDING, GridWorld.VISION_LAYER_BOTH])
			# The base sits mid-band on the wide board; keep its view of the
			# rock just beneath the front lane (as when it stood at row -2) so
			# the crew starts with the same underground patch revealed.
			var under_y: int = maxi(b_cell.y, grid.Y_MIN - 2)
			if under_y != b_cell.y:
				sources.append([Vector2i(b_cell.x, under_y), grid._Constants.VISION_BUILDING, GridWorld.VISION_LAYER_UNDERGROUND])
	for entry in grid.get_tree().get_nodes_in_group("mine_entries"):
		if entry.get("team") == team:
			var radius: int = maxi(1, roundi(grid._Constants.VISION_MINE_ENTRY * WeatherManager.get_vision_multiplier()))
			sources.append([grid.world_to_grid(entry.call("get_surface_position")), radius, GridWorld.VISION_LAYER_SURFACE])
	for lantern in grid.get_tree().get_nodes_in_group("lanterns"):
		if lantern.team == team and lantern.is_built():
			var layer: int = GridWorld.VISION_LAYER_UNDERGROUND if lantern.is_underground_lantern else GridWorld.VISION_LAYER_SURFACE
			var weather_mult: float = WeatherManager.get_lantern_vision_multiplier(team)
			var radius_cells: int = lantern.vision_radius
			# Deep Fortress: underground lanterns reveal a larger area.
			if lantern.is_underground_lantern and ResearchManager.has_branch(team, "deep_fortress"):
				radius_cells += grid._Constants.DEEP_FORTRESS_LANTERN_VISION_BONUS
			sources.append([grid.world_to_grid(lantern.global_position), maxi(1, roundi(radius_cells * weather_mult)), layer])
	for tower in grid.get_tree().get_nodes_in_group("towers"):
		# Built towers lift surface fog within their dedicated vision radius
		# (TOWER_VISION — shorter than attack range since plan 18, so one tower
		# cannot light the whole surface band; range research never widens
		# vision). Under-construction towers reveal nothing, and the surface
		# layer lock keeps underground cells dark. Storms scale tower vision
		# with the same global multiplier buildings use.
		if tower.team == team and tower.is_built():
			sources.append([grid.world_to_grid(tower.global_position), maxi(1, roundi(tower.vision_radius * WeatherManager.get_vision_multiplier())), GridWorld.VISION_LAYER_SURFACE])
	for camp in grid.get_tree().get_nodes_in_group("lumber_camps"):
		if camp.team == team and camp.is_built():
			sources.append([camp.get_cell(), maxi(1, roundi(camp.vision_radius * WeatherManager.get_vision_multiplier())), GridWorld.VISION_LAYER_SURFACE])
	for wall in grid.get_tree().get_nodes_in_group("walls"):
		# Built walls hold a small brazier: a really small surface radius.
		if wall.team == team and wall.is_built():
			sources.append([wall.get_cell(), grid._Constants.VISION_WALL, GridWorld.VISION_LAYER_SURFACE])


func _reveal_circle(team: GameManager.Team, center: Vector2i, radius: int, layer_mask: int = GridWorld.VISION_LAYER_BOTH) -> void:
	var vision: Array = grid._vision_maps[team]
	# Layer-locked sources (lanterns, built towers, miners, dragons) only light
	# their own layer: the surface band, or everything below it.
	var top: int = grid.Y_MIN + 1 if layer_mask == GridWorld.VISION_LAYER_UNDERGROUND else grid.SURFACE_TOP
	var bottom: int = grid.Y_MIN if layer_mask == GridWorld.VISION_LAYER_SURFACE else grid.LAST_ROW
	var x_min: int = grid.X_MIN
	var surface_top: int = grid.SURFACE_TOP
	var r2: int = radius * radius
	for x in range(maxi(center.x - radius, x_min), mini(center.x + radius, grid.X_MAX) + 1):
		var dx := x - center.x
		var reach := int(sqrt(float(r2 - dx * dx)))
		var column: Array = vision[x - x_min]
		for y in range(maxi(center.y - reach, top) - surface_top, mini(center.y + reach, bottom) - surface_top + 1):
			column[y] = true


func _prune_unit_ghosts() -> void:
	var now: float = GameManager.match_time
	for id in grid._unit_ghosts.keys():
		if now >= grid._unit_ghosts[id].expires:
			grid._unit_ghosts.erase(id)


func _is_cell_visible(team: GameManager.Team, grid_pos: Vector2i) -> bool:
	if grid_pos.x < grid.X_MIN or grid_pos.x > grid.X_MAX or grid_pos.y < grid.SURFACE_TOP or grid_pos.y > grid.LAST_ROW:
		return false
	if grid._reveal_all.get(team, false):
		return true
	return grid._vision_maps[team][grid_pos.x - grid.X_MIN][grid_pos.y - grid.SURFACE_TOP]


## Debug/test hook: let a team see the whole map (see _reveal_all).
func set_reveal_all(team: GameManager.Team, enabled: bool) -> void:
	grid._reveal_all[team] = enabled


## True while the cell at world_pos is inside the team's live vision.
func is_visible_to(team: GameManager.Team, world_pos: Vector2) -> bool:
	return _is_cell_visible(team, grid.world_to_grid(world_pos))


## True while the team can see the cell OR still remembers it (seen within
## FOG_MEMORY_DURATION seconds of game time).
func is_remembered_by(team: GameManager.Team, world_pos: Vector2) -> bool:
	var grid_pos: Vector2i = grid.world_to_grid(world_pos)
	if _is_cell_visible(team, grid_pos):
		return true
	if grid._reveal_all.get(team, false):
		return true
	if grid_pos.x < grid.X_MIN or grid_pos.x > grid.X_MAX or grid_pos.y < grid.SURFACE_TOP or grid_pos.y > grid.LAST_ROW:
		return false
	var last_seen: float = grid._memory_maps[team][grid_pos.x - grid.X_MIN][grid_pos.y - grid.SURFACE_TOP]
	if last_seen < 0.0:
		return false
	# Elapsed can go negative when match_time resets (Play Again, test
	# harnesses) — a memory from "the future" is stale, not fresh.
	var elapsed: float = GameManager.match_time - last_seen
	return elapsed >= 0.0 and elapsed < grid._Constants.FOG_MEMORY_DURATION


## 0 = fog (never seen / memory expired), 1 = remembered, 2 = visible.
## Diagnostic helper for the debug overlay and the test suite.
func fog_state_at(team: GameManager.Team, grid_pos: Vector2i) -> int:
	if _is_cell_visible(team, grid_pos):
		return 2
	return 1 if is_remembered_by(team, grid.grid_to_world(grid_pos)) else 0


## fog_state_at for a whole rectangle in one call, row-major; cells off the map
## read 0. The 3D projections scan thousands of cells per refresh, where the
## per-cell call chain dominated the cost.
func fog_states_rect(team: GameManager.Team, origin: Vector2i, size: Vector2i) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(size.x * size.y)
	var reveal_all: bool = grid._reveal_all.get(team, false)
	var vision: Array = grid._vision_maps[team]
	var memory: Array = grid._memory_maps[team]
	var now: float = GameManager.match_time
	var duration: float = grid._Constants.FOG_MEMORY_DURATION
	var x_min: int = grid.X_MIN
	var y_min: int = grid.SURFACE_TOP
	var from_y := maxi(origin.y, y_min)
	var to_y := mini(origin.y + size.y - 1, grid.LAST_ROW)
	for x in range(maxi(origin.x, x_min), mini(origin.x + size.x - 1, grid.X_MAX) + 1):
		var seen: Array = vision[x - x_min]
		var remembered: Array = memory[x - x_min]
		var dx := x - origin.x
		for y in range(from_y, to_y + 1):
			var state := 0
			if reveal_all or seen[y - y_min]:
				state = 2
			else:
				var last_seen: float = remembered[y - y_min]
				if last_seen >= 0.0 and now >= last_seen and now - last_seen < duration:
					state = 1
			if state != 0:
				out[(y - origin.y) * size.x + dx] = state
	return out


## Fog of War overlay from the player's perspective: revealed cells draw
## nothing, remembered cells are darkened, never-seen cells are pitch black.
## Cells near a revealed cell get a softened edge (2-cell gradient). Full-fog
## areas get drifting decoration on top: cloud puffs on the surface, mist
## puffs underground.
func _draw_fog() -> void:
	var team: GameManager.Team = GameManager.Team.PLAYER
	if grid._reveal_all.get(team, false):
		return
	var vision: Array = grid._vision_maps[team]
	var now: float = GameManager.match_time
	var fog_color: Color = grid._Constants.FOG_COLOR
	for ix in range(vision.size()):
		for iy in range(vision[ix].size()):
			if vision[ix][iy]:
				continue
			var last_seen: float = grid._memory_maps[team][ix][iy]
			var elapsed: float = now - last_seen
			var remembered: bool = last_seen >= 0.0 and elapsed >= 0.0 and elapsed < grid._Constants.FOG_MEMORY_DURATION
			var alpha: float = grid._Constants.FOG_MEMORY_ALPHA if remembered else 1.0
			alpha *= _fog_edge_factor(ix, iy)
			var rect: Rect2 = Rect2((ix + grid.X_MIN) * grid.CELL_SIZE, (iy + grid.SURFACE_TOP) * grid.CELL_SIZE, grid.CELL_SIZE, grid.CELL_SIZE)
			grid.draw_rect(rect, Color(fog_color, alpha), true)
			if not remembered:
				_draw_fog_puff(ix, iy, rect)


## Drifting cloud/mist sprite for a full-fog cell. The puff wanders on a slow
## per-cell phase so the fog bank reads as moving weather, not a static
## texture grid. Underground puffs are sparser and fainter (cave mist).
func _draw_fog_puff(ix: int, iy: int, rect: Rect2) -> void:
	var cell: Vector2i = Vector2i(ix + grid.X_MIN, iy + grid.SURFACE_TOP)
	var phase: float = float(hash(cell) % 1000) / 1000.0 * TAU
	var t: float = Time.get_ticks_msec() / 1000.0
	if grid.is_surface_row(cell.y):
		# Surface cloud cover: wide, slow-drifting puffs hanging over the row.
		var drift: Vector2 = Vector2(sin(t * 0.22 + phase) * 14.0, cos(t * 0.16 + phase * 1.7) * 6.0)
		var size: float = grid.CELL_SIZE * 2.6
		var center: Vector2 = rect.get_center() + drift
		grid.draw_texture_rect(grid._FOG_SURFACE_TEXTURE, Rect2(center - Vector2(size, size) / 2.0, Vector2(size, size)), false, Color(0.6, 0.66, 0.78, 0.5))
	elif hash(cell) % 3 == 0:
		# Cave mist: only every third cell, subtler and slower.
		var drift: Vector2 = Vector2(sin(t * 0.12 + phase) * 8.0, cos(t * 0.1 + phase) * 4.0)
		var size: float = grid.CELL_SIZE * 2.0
		var center: Vector2 = rect.get_center() + drift
		grid.draw_texture_rect(grid._FOG_UNDERGROUND_TEXTURE, Rect2(center - Vector2(size, size) / 2.0, Vector2(size, size)), false, Color(0.5, 0.55, 0.65, 0.25))


## Soft fog edge: cells within 2 cells of live vision fade toward clear.
func _fog_edge_factor(ix: int, iy: int) -> float:
	var vision: Array = grid._vision_maps[GameManager.Team.PLAYER]
	for r in range(1, 3):
		for dx in range(-r, r + 1):
			for dy in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var nx: int = ix + dx
				var ny: int = iy + dy
				if nx < 0 or nx >= vision.size() or ny < 0 or ny >= vision[nx].size():
					continue
				if vision[nx][ny]:
					return 0.45 if r == 1 else 0.75
	return 1.0


## Frozen silhouettes of enemy units that left the player's vision: a dark
## body at the last known position with a "?" overhead until the memory fades.
func _draw_unit_ghosts() -> void:
	var font: Font = ThemeDB.fallback_font
	for id in grid._unit_ghosts:
		var pos: Vector2 = grid._unit_ghosts[id].pos
		grid.draw_circle(pos + Vector2(0, -9), 9.0, Color(0.16, 0.2, 0.28, 0.85))
		grid.draw_circle(pos + Vector2(0, -9), 9.0, Color(0.5, 0.58, 0.7, 0.5), false, 1.0)
		grid.draw_string(font, pos + Vector2(0, -22), "?", HORIZONTAL_ALIGNMENT_CENTER, 16, 14, Color(0.92, 0.94, 1.0, 0.9))
