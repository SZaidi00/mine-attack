## Chunked sim-to-render terrain projection. Surface and underground rows
## rebuild independently on Tab, with deterministic corner heights, lit vertex
## colors, weather snow cover, fog dimming, and a separate pulsing lava pass.
## R2 replaces the inherited 2D browns/ice with the revamp's shadow-snow,
## indigo rock, cooled dirt, tiered ore, and warm lava tokens. R3 (visual
## revamp) displaces the surface quads onto the HeightField3D dune field —
## corners sampled from the shared field so seams stay watertight, with shared
## surface corners smoothed into continuous normals. Standard+ multiplies the
## cell/fog vertex colors by a subtle world-triplanar detail texture. Plan 12
## applies MapDefinition compacted-road and authored-region tints before fog.
## Plan 13 gives mined-out underground cells presentation-only floors: cold
## depth-strata colors, deterministic seams, and the same fog tint semantics
## as normal cells. The grid is only read, never written.
extends Node3D

const WORLD_SCALE: float = 0.01
const LIT_TERRAIN: bool = true
const REBUILD_INTERVAL: float = 0.15
## Player-fog poll cadence: the tick only dirties chunks when the sim's fog
## diff actually bumped player_fog_revision (was: unconditional full rebuild).
const FOG_REFRESH_INTERVAL: float = 0.5
## Slow full-sweep backstop for the signal-less cell mutations (cave-in
## restore, ore respawn, depletion tint) the fog diff can't see.
const BACKSTOP_INTERVAL: float = 5.0
const CHUNK_COLS: int = 26
const CHUNK_ROWS: int = 8
const SNOW_RATE: float = 0.1
## Snow-dirty quantization: the cover tween marks chunks dirty only when the
## level crosses a 1/N step, so a storm ramp rebuilds ~N times total instead
## of every frame for its whole duration.
const SNOW_DIRTY_STEPS: int = 32
const GLOW_LIFT: float = 0.004

const LAVA_COLOR := ArtStyle3D.PALETTE.lava
const MAGMA_ROCK_COLOR := ArtStyle3D.PALETTE.magma
const FRESH_ORE_COLOR := ArtStyle3D.PALETTE.rust
const SOLID_ROCK_COLOR := ArtStyle3D.PALETTE.rock_dark
const DEPLETED_ORE_COLOR := ArtStyle3D.PALETTE.wood_dark
const WALL_DAMAGED_COLOR := Color("#8E3228")
const BORDER_WALL_COLOR := ArtStyle3D.PALETTE.night
const ORE_TIER_BRIGHT := ArtStyle3D.PALETTE.ore_bright
const ORE_VEIN_MIX: float = 0.2
const FOG_VOID_TINT := ArtStyle3D.PALETTE.fog_void
const FOG_SHADOW_TINT := ArtStyle3D.PALETTE.rock_dark
## Plan 13 floor décor lifts: seams sit just above the flat floor but stay
## under the lava glow pass (GLOW_LIFT 0.004) and the fog overlay (0.06).
const FLOOR_SEAM_LIFT: float = 0.002
const FLOOR_SEAM_SALT := 913
const FLOOR_SEAM_CHANCE: float = 0.42
const FLOOR_COLOR_SALT := 911
## Carved-rock relief: undug cells are extruded to Presentation3D.ROCK_HEIGHT
## and their top corners pull back from every open neighbor, which leaves
## sloped, watertight tunnel walls that stay readable from above.
const WALL_SLOPE: float = 0.075
const ROCK_JITTER: float = 0.022
const ROCK_SALT := 921
const CRUST_COLOR := ArtStyle3D.PALETTE.snow_shadow
## The chunk scan maps (cells, fog, open) carry a one-cell border.
const SCAN_STRIDE: int = CHUNK_COLS + 2
const SCAN_ROWS: int = CHUNK_ROWS + 2
## Script time a frame may spend on queued chunk rebuilds. At least one chunk
## lands per frame; the rest wait, so a sweep never stalls a frame.
const REBUILD_BUDGET_USEC: int = 2000

var _grid: GridWorld
var _map_definition: MapDefinition
var _mat: StandardMaterial3D
var _glow_mat: StandardMaterial3D
var _chunks: Dictionary = {}  # Vector2i chunk coord -> MeshInstance3D
var _glow_chunks: Dictionary = {}  # Vector2i chunk coord -> MeshInstance3D (lava emissive pass)
var _chunk_x_starts: Array[int] = []
var _chunk_y_starts: Array[int] = []
var _dirty: Dictionary = {}  # Vector2i chunk coord -> true
var _dirty_all := false
var _underground_view := false
var _accum := 0.0
var _fog_accum := 0.0
var _backstop_accum := 0.0
var _seen_fog_revision := -1
var _last_snow_step := -1
## Structure-clearance re-stamp is gated on the entity proxies actually
## spawning/culling a structure proxy (signal from main_3d); true at setup so
## the first rebuild batch stamps the initial board.
var _clearances_dirty := true
## Scratch state of the underground chunk being rebuilt.
var _open := PackedByteArray()
var _fog_scan := PackedByteArray()
var _scan_origin := Vector2i.ZERO
var _corners := PackedVector3Array()
var _verts := PackedVector3Array()
var _normals := PackedVector3Array()
var _colors := PackedColorArray()
## Jittered lattice corners before the wall pull-back, per chunk key.
var _corner_base: Dictionary = {}
var _snow_level := 0.0  # 0..1 surface snow accumulation (presentation only)
var _snow_target := 0.0
var _pulse_time := 0.0

## Per-chunk decorative geometry (ore crystals, snow drifts, ember spikes).
var detail: TerrainDetail3D

## R3 dune field: the surface quads displace onto it, world_height_at()
## answers from it, and proxies ground-snap against the same function.
var height_field: HeightField3D


func setup(grid: GridWorld, map_definition: MapDefinition = null) -> void:
	_grid = grid
	_map_definition = map_definition
	height_field = HeightField3D.new()
	height_field.setup(grid)
	_mat = StandardMaterial3D.new()
	_mat.vertex_color_use_as_albedo = true
	_mat.roughness = ArtStyle3D.MATERIAL_ROUGHNESS
	_mat.uv1_triplanar = true
	_mat.uv1_world_triplanar = true
	_mat.uv1_scale = Vector3(2.0, 2.0, 2.0)
	_mat.albedo_texture = _make_detail_texture()
	apply_quality()
	if not LIT_TERRAIN:
		_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# One shared emissive material for every glow chunk; _process pulses its
	# emission_energy_multiplier (ArtStyle3D's cache makes it shared state).
	_glow_mat = ArtStyle3D.get_material(ArtStyle3D.PALETTE.lava, ArtStyle3D.PALETTE.lava, 1.0)
	# Chunk starts cover the full cell range (incl. border walls at x=+-51,
	# the surface band above row 0, and the y=22 floor row); posmod keeps them
	# aligned to CHUNK_* sizes.
	var x0: int = GridWorld.X_MIN - 1 - int(posmod(GridWorld.X_MIN - 1, CHUNK_COLS))
	while x0 <= GridWorld.X_MAX + 1:
		_chunk_x_starts.append(x0)
		x0 += CHUNK_COLS
	var y0: int = GridWorld.SURFACE_TOP - int(posmod(GridWorld.SURFACE_TOP, CHUNK_ROWS))
	while y0 <= GridWorld.Y_MAX + 1:
		_chunk_y_starts.append(y0)
		y0 += CHUNK_ROWS
	for ix in range(_chunk_x_starts.size()):
		for iy in range(_chunk_y_starts.size()):
			var chunk := MeshInstance3D.new()
			add_child(chunk)
			_chunks[Vector2i(ix, iy)] = chunk
			var glow := MeshInstance3D.new()
			glow.set_material_override(_glow_mat)
			add_child(glow)
			_glow_chunks[Vector2i(ix, iy)] = glow
	detail = TerrainDetail3D.new()
	detail.name = "TerrainDetail"
	add_child(detail)
	detail.setup(grid, map_definition)
	# Snow cover follows the storm state: init from the live flag (a storm
	# may already be raging when the shell sets up) and track the signals.
	if is_instance_valid(WeatherManager):
		_snow_target = 1.0 if WeatherManager.is_snowstorm_active() else 0.0
		_snow_level = _snow_target
		WeatherManager.snowstorm_started.connect(_on_snowstorm_started)
		WeatherManager.snowstorm_ended.connect(_on_snowstorm_ended)
	_grid.cell_destroyed.connect(_on_cell_destroyed)
	_grid.cells_revealed.connect(_on_cells_revealed)
	_grid.wall_hp_changed.connect(_on_wall_hp_changed)
	_grid.lava_risen.connect(_on_world_changed)
	_grid.lava_receded.connect(_on_world_changed)
	_grid.cave_in_occurred.connect(_on_cave_in)
	_mark_all_dirty()
	_seen_fog_revision = _grid.player_fog_revision


func _make_detail_texture() -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.seed = 9401
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.055
	noise.fractal_octaves = 3
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.84, 0.87, 0.90))
	ramp.set_color(1, Color.WHITE)
	var texture := NoiseTexture2D.new()
	texture.width = 128
	texture.height = 128
	texture.generate_mipmaps = true
	texture.seamless = true
	texture.noise = noise
	texture.color_ramp = ramp
	return texture


func _make_ripple_normal_texture() -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.seed = 7723
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise.frequency = 0.045
	noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	noise.fractal_octaves = 3
	noise.fractal_gain = 0.45
	noise.domain_warp_enabled = true
	noise.domain_warp_amplitude = 12.0
	noise.domain_warp_frequency = 0.02
	var texture := NoiseTexture2D.new()
	texture.width = 256
	texture.height = 256
	texture.seamless = true
	texture.as_normal_map = true
	texture.bump_strength = 6.0
	texture.generate_mipmaps = true
	texture.noise = noise
	return texture


func apply_quality() -> void:
	if _mat == null:
		return
	var detailed := ArtStyle3D.detail_enabled()
	_mat.uv1_triplanar = detailed
	_mat.uv1_world_triplanar = detailed
	if detailed and _mat.albedo_texture == null:
		_mat.albedo_texture = _make_detail_texture()
	elif not detailed:
		_mat.albedo_texture = null
	# Wind ripples / sastrugi: a ridged-noise normal map, compressed along the
	# wind (+X) so the fine crests run across it like real wind-packed snow.
	# Normals only — the cell/fog vertex colors stay authoritative.
	_mat.normal_enabled = detailed
	if detailed and _mat.normal_texture == null:
		_mat.normal_texture = _make_ripple_normal_texture()
	elif not detailed:
		_mat.normal_texture = null
	_mat.normal_scale = 0.55
	_mat.uv1_scale = Vector3(4.2, 1.6, 1.4) if detailed else Vector3(2.0, 2.0, 2.0)


func get_snow_level() -> float:
	return _snow_level


## 3D rework phase 3: true when the albedo pass is a lit material (receives
## mood light, sun shadows, and fog) instead of the old unshaded matte.
func uses_lit_terrain() -> bool:
	return _mat != null and _mat.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED


## Read-only ground height in world units at a world XZ position — the same
## deterministic height field the render pass samples, so a query lands on
## the visible ground (the underground layer is flat 0). The camera rig's
## zoom-to-cursor ray marches against this.
##
## While the underground view is up, undug rock answers with its block height
## and tunnels with 0, so order markers and clicks land on what is drawn.
func world_height_at(world_x: float, world_z: float) -> float:
	if height_field == null:
		return 0.0
	if _underground_view and world_z > 0.0 and _grid != null:
		var cell := Vector2i(floori(world_x / HeightField3D.CELL_WORLD), floori(world_z / HeightField3D.CELL_WORLD))
		if cell.y > GridWorld.Y_MIN:
			return 0.0 if _is_open(cell) else Presentation3D.ROCK_HEIGHT
	return height_field.height_at(world_x, world_z)


## Changes whenever the field's output changes (storm flattening, structure
## clearances) without the query position moving — ground-snapped proxies
## watch this to re-sample standing poses.
func ground_height_revision() -> int:
	return height_field.revision if height_field != null else 0


func _on_snowstorm_started() -> void:
	_snow_target = 1.0


func _on_snowstorm_ended() -> void:
	_snow_target = 0.0


func _chunk_key_for(pos: Vector2i) -> Vector2i:
	var ix := 0
	while ix < _chunk_x_starts.size() - 1 and pos.x >= _chunk_x_starts[ix] + CHUNK_COLS:
		ix += 1
	var iy := 0
	while iy < _chunk_y_starts.size() - 1 and pos.y >= _chunk_y_starts[iy] + CHUNK_ROWS:
		iy += 1
	return Vector2i(ix, iy)


## Layer switching rebuilds the visible world, exactly like the 2D camera
## EntityProxies3D emits structure_set_changed when a reconcile spawns or
## culls a structure proxy; the height field's clearance stamps only need a
## re-run at those moments (plus the first rebuild batch after setup).
## The re-stamp runs inside a rebuild batch, so a structure change must also
## dirty the chunks — otherwise the dune re-flattening and the plan-07 prop
## scatter re-filter would wait for the 5s backstop instead of landing with
## the next batch.
func notify_structures_changed() -> void:
	_clearances_dirty = true
	_queue_all()


## Public alias for the full-dirty mark (live quality switches, external
## callers); keeps the _dirty mechanics internal.
func force_full_rebuild() -> void:
	_mark_all_dirty()


## bookmark jump.
func set_underground_view(underground: bool) -> void:
	if _underground_view == underground:
		return
	_underground_view = underground
	_mark_all_dirty()
	_accum = REBUILD_INTERVAL  # The new layer shows on the next frame.


func _on_cell_destroyed(grid_pos: Vector2i) -> void:
	_mark_cell_dirty(grid_pos)


## A cell also shapes its neighbors' walls, so a change on a chunk border has
## to rebuild the chunk next door as well.
func _mark_cell_dirty(pos: Vector2i) -> void:
	for dy in [-1, 1]:
		for dx in [-1, 1]:
			_dirty[_chunk_key_for(pos + Vector2i(dx, dy))] = true


func _on_cells_revealed(cells: Array) -> void:
	for pos in cells:
		_mark_cell_dirty(pos)


func _on_cave_in(center: Vector2i) -> void:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			_mark_cell_dirty(center + Vector2i(dx, dy))


func _on_world_changed(_arg1: Variant = null, _arg2: Variant = null) -> void:
	_queue_all()


func _on_wall_hp_changed(_current: int, _maximum: int) -> void:
	for pos in _grid.get_wall_cells():
		_dirty[_chunk_key_for(pos)] = true


## Rebuild everything in one frame: layer switches and quality changes only.
func _mark_all_dirty() -> void:
	_dirty_all = true


## Rebuild everything, spread over the next frames.
func _queue_all() -> void:
	for key in _chunks:
		_dirty[key] = true


func _process(delta: float) -> void:
	# Snow cover tweens toward the storm target even when no chunk is dirty;
	# the level only marks chunks dirty when it crosses a 1/SNOW_DIRTY_STEPS
	# step (the chunk throttle below absorbs the ramp). The same tween
	# flattens the dune field (§2.4: storms fill the relief) — the height
	# field applies it on its next sample and bumps its revision.
	if _snow_level != _snow_target:
		_snow_level = move_toward(_snow_level, _snow_target, SNOW_RATE * delta)
		var snow_step := int(_snow_level * SNOW_DIRTY_STEPS + 0.5)
		if snow_step != _last_snow_step:
			_last_snow_step = snow_step
			_queue_all()
	if height_field != null:
		height_field.set_storm_level(_snow_level)
	# Slow emissive heartbeat on the shared lava material (~0.6s period).
	_pulse_time += delta
	_glow_mat.emission_energy_multiplier = lerpf(0.7, 1.6, 0.5 + 0.5 * sin(_pulse_time * TAU / 0.6))
	# Fog moves with vision every frame; GridFogOfWar diffs the player's fog
	# state each frame and bumps player_fog_revision on real changes, so this
	# tick only dirties the chunks those changed cells fall in (the old
	# unconditional full sweep rebuilt all 16 chunks every 0.5s for the whole
	# match). A slow full backstop covers the signal-less mutations.
	_fog_accum += delta
	if _fog_accum >= FOG_REFRESH_INTERVAL:
		_fog_accum = 0.0
		if _grid != null and _grid.player_fog_revision != _seen_fog_revision:
			_seen_fog_revision = _grid.player_fog_revision
			var changed := _grid.consume_player_fog_changes()
			if changed.size() >= GridWorld.PLAYER_FOG_CHANGE_CAP:
				_queue_all()  # The list was truncated; it cannot be trusted.
			else:
				for cell in changed:
					_mark_cell_dirty(cell)
	_backstop_accum += delta
	if _backstop_accum >= BACKSTOP_INTERVAL:
		_backstop_accum = 0.0
		_queue_all()
	if _dirty_all:
		_accum += delta
		if _accum < REBUILD_INTERVAL:
			return
		_accum = 0.0
	elif _dirty.is_empty():
		return
	# Structure placements mid-match re-stamp their clearances before the
	# batch samples heights — gated on the entity proxies actually
	# spawning/culling a structure proxy (main_3d wires the signal).
	if _clearances_dirty and height_field != null:
		_clearances_dirty = false
		height_field.refresh_clearances()
	var started := Time.get_ticks_usec()
	if _dirty_all:
		_dirty_all = false
		_dirty.clear()
		for key in _chunks:
			_rebuild_chunk(key)
	else:
		for key in _dirty.keys():
			_dirty.erase(key)
			_rebuild_chunk(key)
			if Time.get_ticks_usec() - started >= REBUILD_BUDGET_USEC:
				break
	if Probe3D.enabled:
		Probe3D.add("terrain_rebuild", (Time.get_ticks_usec() - started) / 1000.0)


func _rebuild_chunk(key: Vector2i) -> void:
	var x_start: int = _chunk_x_starts[key.x]
	var y_start: int = _chunk_y_starts[key.y]
	if _underground_view:
		_rebuild_rock_chunk(key, x_start, y_start)
	else:
		_rebuild_surface_chunk(key, x_start, y_start)
	detail.rebuild_chunk(key, x_start, y_start, _underground_view, _snow_level, height_field)


func _rebuild_surface_chunk(key: Vector2i, x_start: int, y_start: int) -> void:
	var chunk: MeshInstance3D = _chunks[key]
	(_glow_chunks[key] as MeshInstance3D).mesh = null
	if y_start > GridWorld.Y_MIN:
		chunk.mesh = null
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for dy in range(CHUNK_ROWS):
		for dx in range(CHUNK_COLS):
			var pos := Vector2i(x_start + dx, y_start + dy)
			if not _grid.is_surface_row(pos.y):
				continue
			var cell: GridWorld.Cell = _grid.get_cell(pos)
			if cell == null or cell.type == GridWorld.CellType.EMPTY:
				continue
			var center: Vector2 = _grid.grid_to_world(pos, true)
			var heights := _corner_heights(pos)
			var color := _cell_color(cell, pos, 0)
			var fog_state: int = _grid.fog_state_at(GameManager.Team.PLAYER, pos)
			match fog_state:
				0:
					color = FOG_VOID_TINT
				1:
					color = color.lerp(FOG_SHADOW_TINT, 0.5)
			if fog_state == 0:
				_add_quad(st, center.x * WORLD_SCALE, center.y * WORLD_SCALE, color,
					heights[0], heights[1], heights[2], heights[3])
			else:
				_add_quad_tinted(st, center.x * WORLD_SCALE, center.y * WORLD_SCALE, color,
					heights[0], heights[1], heights[2], heights[3])
	if LIT_TERRAIN:
		# Shared corners smooth into continuous dunes; differing cell colors
		# keep fog/material boundaries hard.
		st.index()
		st.generate_normals()
	chunk.mesh = st.commit()
	if chunk.mesh != null:
		chunk.set_material_override(_mat)


## Underground chunks rebuild constantly while crews dig, so this path writes
## plain arrays with face normals instead of going through SurfaceTool, and
## skips rock buried in the fog void (the overlay is fully opaque there and
## the background has the same color).
func _rebuild_rock_chunk(key: Vector2i, x_start: int, y_start: int) -> void:
	var chunk: MeshInstance3D = _chunks[key]
	var glow_chunk: MeshInstance3D = _glow_chunks[key]
	chunk.mesh = null
	glow_chunk.mesh = null
	if y_start + CHUNK_ROWS <= GridWorld.Y_MIN:
		return
	_scan_chunk(x_start, y_start)
	var has_crust := y_start <= GridWorld.Y_MIN
	if not has_crust and _fog_scan.count(0) == _fog_scan.size():
		return
	_compute_corners(key, x_start, y_start)
	var max_ore := _max_ore_value(x_start, y_start)
	_verts.clear()
	_normals.clear()
	_colors.clear()
	var glow: SurfaceTool = null
	for dy in range(CHUNK_ROWS):
		var y := y_start + dy
		if y < GridWorld.Y_MIN or y > GridWorld.Y_MAX + 1:
			continue
		for dx in range(CHUNK_COLS):
			var pos := Vector2i(x_start + dx, y)
			var cell: GridWorld.Cell = _grid._cells.get(pos)
			if y == GridWorld.Y_MIN:
				# The frozen crust closes the mine off from the surface above.
				if cell != null:
					_add_rock_block(pos, CRUST_COLOR.darkened(0.45 + 0.12 * ArtStyle3D.cell_hash(pos, ROCK_SALT)))
				continue
			var at := (dy + 1) * SCAN_STRIDE + dx + 1
			var fog := _fog_scan[at]
			if fog == 0:
				# Keep one ring of void-tinted rock under the feathered edge.
				# Never-seen tunnels are drawn as the same solid rock.
				if _near_seen_cell(at) and (cell != null or _is_excavated_floor(pos)):
					_add_rock_block(pos, FOG_VOID_TINT)
				continue
			if _open[at] != 0:
				if cell == null:
					# Plan 13: a missing in-bounds cell is excavated space; its
					# floor is presentation only.
					_add_excavated_floor(pos)
				elif cell.type != GridWorld.CellType.EMPTY:
					# Visible lava renders in the emissive glow pass.
					if glow == null:
						glow = SurfaceTool.new()
						glow.begin(Mesh.PRIMITIVE_TRIANGLES)
					var center: Vector2 = _grid.grid_to_world(pos, true)
					_add_flat_quad(glow, center.x * WORLD_SCALE, center.y * WORLD_SCALE, GLOW_LIFT)
				continue
			if cell == null:
				continue
			var color := _cell_color(cell, pos, max_ore)
			if fog == 1:
				color = color.lerp(FOG_SHADOW_TINT, 0.8)
			_add_rock_block(pos, color)
	if glow != null:
		glow_chunk.mesh = glow.commit()
	if _verts.is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _verts
	arrays[Mesh.ARRAY_NORMAL] = _normals
	arrays[Mesh.ARRAY_COLOR] = _colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	chunk.mesh = mesh
	chunk.set_material_override(_mat)


func _near_seen_cell(at: int) -> bool:
	return (_fog_scan[at - 1] | _fog_scan[at + 1]
		| _fog_scan[at - SCAN_STRIDE - 1] | _fog_scan[at - SCAN_STRIDE] | _fog_scan[at - SCAN_STRIDE + 1]
		| _fog_scan[at + SCAN_STRIDE - 1] | _fog_scan[at + SCAN_STRIDE] | _fog_scan[at + SCAN_STRIDE + 1]) != 0


## R3: the four quad corners sample the shared dune field at their cell-space
## positions (corner order matches _add_quad: (x0,z0), (x1,z0), (x1,z1),
## (x0,z1)) — adjacent chunks sample the same continuous function, so seams
## stay watertight. Wall cells keep their ridge
## and open ground rolls in dunes, both inside the field.
func _corner_heights(pos: Vector2i) -> Array[float]:
	return [
		height_field.height_at_cell(pos.x, pos.y),
		height_field.height_at_cell(pos.x + 1, pos.y),
		height_field.height_at_cell(pos.x + 1, pos.y + 1),
		height_field.height_at_cell(pos.x, pos.y + 1),
	]


## True when the player can see into this cell as open space: a dug tunnel or
## molten lava. Cells hidden by fog always count as solid, so wall geometry
## can never give away a tunnel the player has not seen.
func _is_open(pos: Vector2i) -> bool:
	if pos.y <= GridWorld.Y_MIN or pos.y > GridWorld.Y_MAX \
			or pos.x < GridWorld.X_MIN or pos.x > GridWorld.X_MAX:
		return false
	var fog := _grid.fog_state_at(GameManager.Team.PLAYER, pos)
	if fog == 0:
		return false
	var cell: GridWorld.Cell = _grid.get_cell(pos)
	if cell == null or cell.type == GridWorld.CellType.EMPTY:
		return true
	# Lava renders as a molten pool only while visible (the glow pass).
	return fog == 2 and (cell.type == GridWorld.CellType.LAVA
		or (cell.type == GridWorld.CellType.MAGMA_ROCK and _has_lava_neighbor(pos)))


## Fill the fog and open/solid maps for a chunk plus its border (the same rule
## as _is_open, without the per-cell fog lookups).
func _scan_chunk(x_start: int, y_start: int) -> void:
	_scan_origin = Vector2i(x_start - 1, y_start - 1)
	_fog_scan = _grid.fog_states_rect(GameManager.Team.PLAYER, _scan_origin, Vector2i(SCAN_STRIDE, SCAN_ROWS))
	_open.resize(_fog_scan.size())
	_open.fill(0)
	for at in range(_fog_scan.size()):
		if _fog_scan[at] == 0:
			continue
		var pos := _scan_origin + Vector2i(at % SCAN_STRIDE, at / SCAN_STRIDE)
		if pos.y <= GridWorld.Y_MIN:
			continue
		var cell: GridWorld.Cell = _grid._cells.get(pos)
		if cell == null or cell.type == GridWorld.CellType.EMPTY:
			_open[at] = 1
		elif _fog_scan[at] == 2 and (cell.type == GridWorld.CellType.LAVA
				or (cell.type == GridWorld.CellType.MAGMA_ROCK and _has_lava_neighbor(pos))):
			_open[at] = 1


## Top vertices of the chunk's rock lattice. Every solid cell touching a corner
## reads the same point, which keeps tops and walls watertight.
func _compute_corners(key: Vector2i, x_start: int, y_start: int) -> void:
	if not _corner_base.has(key):
		_corner_base[key] = _jittered_corners(x_start, y_start)
	_corners = (_corner_base[key] as PackedVector3Array).duplicate()
	for dy in range(CHUNK_ROWS + 1):
		for dx in range(CHUNK_COLS + 1):
			# Scan index of the cell down-right of the corner; the others touch it.
			var at := (dy + 1) * SCAN_STRIDE + dx + 1
			var nw := _open[at - SCAN_STRIDE - 1]
			var ne := _open[at - SCAN_STRIDE]
			var sw := _open[at - 1]
			var se := _open[at]
			if nw + ne + sw + se == 0:
				continue
			var push_x := clampi(nw + sw - ne - se, -1, 1) * WALL_SLOPE
			var push_z := clampi(nw + ne - sw - se, -1, 1) * WALL_SLOPE
			_corners[dy * (CHUNK_COLS + 1) + dx] += Vector3(push_x, 0.0, push_z)


func _jittered_corners(x_start: int, y_start: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	for y in range(y_start, y_start + CHUNK_ROWS + 1):
		for x in range(x_start, x_start + CHUNK_COLS + 1):
			var id := Vector2i(x, y)
			var jitter := Vector3(
				ArtStyle3D.cell_hash(id, ROCK_SALT + 1) - 0.5,
				ArtStyle3D.cell_hash(id, ROCK_SALT + 2) - 0.5,
				ArtStyle3D.cell_hash(id, ROCK_SALT + 3) - 0.5) * 2.0 * ROCK_JITTER
			out.append(Vector3(x * HeightField3D.CELL_WORLD, Presentation3D.ROCK_HEIGHT,
				y * HeightField3D.CELL_WORLD) + jitter)
	return out


## One undug cell: a rough top plus a sloped wall toward each open neighbor.
func _add_rock_block(pos: Vector2i, color: Color) -> void:
	var local := pos - _scan_origin - Vector2i.ONE
	var corner := local.y * (CHUNK_COLS + 1) + local.x
	var t00 := _corners[corner]
	var t10 := _corners[corner + 1]
	var t01 := _corners[corner + CHUNK_COLS + 1]
	var t11 := _corners[corner + CHUNK_COLS + 2]
	_add_face(t00, t10, t11, t01, color, color)
	var at := (local.y + 1) * SCAN_STRIDE + local.x + 1
	if _open[at + SCAN_STRIDE] | _open[at - SCAN_STRIDE] | _open[at + 1] | _open[at - 1] == 0:
		return
	var lip := color.lightened(0.16)
	var foot := color.darkened(0.45)
	if _open[at + SCAN_STRIDE] != 0:
		_add_wall(t01, t11, Vector2i(pos.x, pos.y + 1), Vector2i(pos.x + 1, pos.y + 1), lip, foot)
	if _open[at - SCAN_STRIDE] != 0:
		_add_wall(t10, t00, Vector2i(pos.x + 1, pos.y), pos, lip, foot)
	if _open[at + 1] != 0:
		_add_wall(t11, t10, Vector2i(pos.x + 1, pos.y + 1), Vector2i(pos.x + 1, pos.y), lip, foot)
	if _open[at - 1] != 0:
		_add_wall(t00, t01, pos, Vector2i(pos.x, pos.y + 1), lip, foot)


## Wall between two top corners and the floor-level lattice points below them.
func _add_wall(top_a: Vector3, top_b: Vector3, foot_a: Vector2i, foot_b: Vector2i, lip: Color, foot: Color) -> void:
	var a := Vector3(foot_a.x, 0.0, foot_a.y) * HeightField3D.CELL_WORLD
	var b := Vector3(foot_b.x, 0.0, foot_b.y) * HeightField3D.CELL_WORLD
	_add_face(top_a, top_b, b, a, lip, foot)


## Quad a-b-c-d (clockwise seen from its front); a/b and c/d share a color.
func _add_face(a: Vector3, b: Vector3, c: Vector3, d: Vector3, ab: Color, cd: Color) -> void:
	var n1 := (a - c).cross(a - b).normalized()
	var n2 := (a - d).cross(a - c).normalized()
	_verts.append_array([a, b, c, a, c, d])
	_normals.append_array([n1, n1, n1, n2, n2, n2])
	_colors.append_array([ab, ab, cd, ab, cd, cd])


## Plan 13: true when pos is genuine excavated space — a real in-bounds
## underground grid position whose sim entry was mined away. Surface rows,
## out-of-bounds positions, present cells, and the surface view never qualify,
## so tests can separate tunnel floors from plain absent data.
func _is_excavated_floor(pos: Vector2i) -> bool:
	return _underground_view \
		and pos.y > GridWorld.Y_MIN and pos.y <= GridWorld.Y_MAX \
		and pos.x >= GridWorld.X_MIN and pos.x <= GridWorld.X_MAX \
		and not _grid.has_cell(pos)


## Plan 13 excavated-floor base color: the seven-layer depth mapping
## ((pos.y - 1) / 3 + 1) picks the shallow/mid/deep mine-floor token, nudged
## by a small deterministic hash so floors stay stable across rebuilds and
## pinned seeds replay identical strata.
func _floor_color(pos: Vector2i) -> Color:
	var layer := (pos.y - 1) / 3 + 1
	var base: Color
	if layer <= 2:
		base = ArtStyle3D.PALETTE.mine_floor_shallow
	elif layer <= 4:
		base = ArtStyle3D.PALETTE.mine_floor_mid
	else:
		base = ArtStyle3D.PALETTE.mine_floor_deep
	return base.lightened(ArtStyle3D.cell_hash(pos, FLOOR_COLOR_SALT) * 0.05)


## Floor color with the exact normal-cell fog semantics: hidden floors take
## the opaque void tint (the fog overlay keeps them covered), remembered
## floors dim toward deep-rock shadow, visible floors keep their strata color.
func _excavated_floor_color(pos: Vector2i) -> Color:
	var color := _floor_color(pos)
	match _grid.fog_state_at(GameManager.Team.PLAYER, pos):
		0:
			return FOG_VOID_TINT
		1:
			return color.lerp(FOG_SHADOW_TINT, 0.8)
	return color


## Deterministic per-cell decision (stable across rebuilds) for the subtle
## crack strip on an excavated floor.
func _has_floor_seam(pos: Vector2i) -> bool:
	return ArtStyle3D.cell_hash(pos, FLOOR_SEAM_SALT) < FLOOR_SEAM_CHANCE


## One flat floor quad (plus its optional seam strips) for an excavated cell.
## Purely presentational — the sim never gains a Cell and A* stays untouched.
func _add_excavated_floor(pos: Vector2i) -> void:
	var center: Vector2 = _grid.grid_to_world(pos, true)
	var cx := center.x * WORLD_SCALE
	var cz := center.y * WORLD_SCALE
	var color := _excavated_floor_color(pos)
	var half: float = GridWorld.CELL_SIZE * 0.5 * WORLD_SCALE
	_add_face(Vector3(cx - half, 0.0, cz - half), Vector3(cx + half, 0.0, cz - half),
		Vector3(cx + half, 0.0, cz + half), Vector3(cx - half, 0.0, cz + half), color, color)
	if _has_floor_seam(pos):
		_add_floor_seam(pos, cx, cz, color)


## Subtle deterministic seam/crack strips, drawn at FLOOR_SEAM_LIFT (under the
## lava glow lift and the fog overlay) in the fog-tinted floor's darkened hue.
func _add_floor_seam(pos: Vector2i, cx: float, cz: float, color: Color) -> void:
	var seam_color := color.darkened(0.38)
	var half: float = GridWorld.CELL_SIZE * 0.5 * WORLD_SCALE
	var h1 := ArtStyle3D.cell_hash(pos, FLOOR_SEAM_SALT + 1)
	var h2 := ArtStyle3D.cell_hash(pos, FLOOR_SEAM_SALT + 2)
	var h3 := ArtStyle3D.cell_hash(pos, FLOOR_SEAM_SALT + 3)
	var a := Vector3(cx - half + h1 * half * 2.0, FLOOR_SEAM_LIFT, cz - half)
	var mid := Vector3(cx - half * 0.6 + h2 * half * 1.2, FLOOR_SEAM_LIFT,
		cz - half * 0.6 + h3 * half * 1.2)
	var b := Vector3(cx + half, FLOOR_SEAM_LIFT, cz - half + h1 * half * 1.6)
	_add_flat_strip(a, mid, 0.013, seam_color)
	_add_flat_strip(mid, b, 0.010, seam_color)
	if h2 > 0.55:
		var c := Vector3(cx - half + h3 * half * 2.0, FLOOR_SEAM_LIFT, cz + half)
		_add_flat_strip(mid, c, 0.008, seam_color)


## Thin flat quad strip between two points (a crack segment); y comes from the
## endpoints so seams stay a constant lift above the floor.
func _add_flat_strip(a: Vector3, b: Vector3, width: float, color: Color) -> void:
	var dir := b - a
	dir.y = 0.0
	if dir.length_squared() < 0.000001:
		return
	dir = dir.normalized()
	var side := Vector3(-dir.z, 0.0, dir.x) * (width * 0.5)
	_add_face(a - side, a + side, b + side, b - side, color, color)


func _has_lava_neighbor(pos: Vector2i) -> bool:
	for dir in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var n: GridWorld.Cell = _grid.get_cell(pos + dir)
		if n != null and n.type == GridWorld.CellType.LAVA:
			return true
	return false


## Richest ore cell in this chunk normalizes the tier tint.
func _max_ore_value(x_start: int, y_start: int) -> int:
	var best := 0
	for dy in range(CHUNK_ROWS):
		for dx in range(CHUNK_COLS):
			var pos := Vector2i(x_start + dx, y_start + dy)
			var cell: GridWorld.Cell = _grid._cells.get(pos)
			if cell != null and cell.type == GridWorld.CellType.ORE and cell.coin_value > best:
				best = cell.coin_value
	return best


func _add_quad(st: SurfaceTool, cx: float, cz: float, color: Color, y00 := 0.0, y10 := 0.0, y11 := 0.0, y01 := 0.0) -> void:
	var half: float = GridWorld.CELL_SIZE * 0.5 * WORLD_SCALE
	var x0 := cx - half
	var x1 := cx + half
	var z0 := cz - half
	var z1 := cz + half
	st.set_color(color)
	st.add_vertex(Vector3(x0, y00, z0))
	st.set_color(color)
	st.add_vertex(Vector3(x1, y10, z0))
	st.set_color(color)
	st.add_vertex(Vector3(x1, y11, z1))
	st.set_color(color)
	st.add_vertex(Vector3(x0, y00, z0))
	st.set_color(color)
	st.add_vertex(Vector3(x1, y11, z1))
	st.set_color(color)
	st.add_vertex(Vector3(x0, y01, z1))


## Dune-shaded quad: each corner's color is lifted toward wind-packed white
## on crests and cooled toward blue shadow in troughs, from that corner's own
## height. The tint is a pure function of the shared corner, so adjacent
## quads still weld into smooth dunes.
func _add_quad_tinted(st: SurfaceTool, cx: float, cz: float, color: Color, y00 := 0.0, y10 := 0.0, y11 := 0.0, y01 := 0.0) -> void:
	var half: float = GridWorld.CELL_SIZE * 0.5 * WORLD_SCALE
	var x0 := cx - half
	var x1 := cx + half
	var z0 := cz - half
	var z1 := cz + half
	var c00 := _dune_tint(color, y00)
	var c10 := _dune_tint(color, y10)
	var c11 := _dune_tint(color, y11)
	var c01 := _dune_tint(color, y01)
	st.set_color(c00)
	st.add_vertex(Vector3(x0, y00, z0))
	st.set_color(c10)
	st.add_vertex(Vector3(x1, y10, z0))
	st.set_color(c11)
	st.add_vertex(Vector3(x1, y11, z1))
	st.set_color(c00)
	st.add_vertex(Vector3(x0, y00, z0))
	st.set_color(c11)
	st.add_vertex(Vector3(x1, y11, z1))
	st.set_color(c01)
	st.add_vertex(Vector3(x0, y01, z1))


const _DUNE_CREST := Color(1.0, 1.0, 1.0)
const _DUNE_TROUGH := Color(0.58, 0.68, 0.88)


static func _dune_tint(color: Color, h: float) -> Color:
	var k := h / HeightField3D.DUNE_HEIGHT
	if k >= 0.0:
		return color.lerp(_DUNE_CREST, 0.14 * minf(k, 1.0))
	return color.lerp(_DUNE_TROUGH, 0.30 * minf(-k / 0.55, 1.0))


## Glow-pass quad: no vertex colors at all — the chunk's shared emissive
## material supplies the flat lava albedo.
func _add_flat_quad(st: SurfaceTool, cx: float, cz: float, y: float) -> void:
	var half: float = GridWorld.CELL_SIZE * 0.5 * WORLD_SCALE
	var x0 := cx - half
	var x1 := cx + half
	var z0 := cz - half
	var z1 := cz + half
	st.add_vertex(Vector3(x0, y, z0))
	st.add_vertex(Vector3(x1, y, z0))
	st.add_vertex(Vector3(x1, y, z1))
	st.add_vertex(Vector3(x0, y, z0))
	st.add_vertex(Vector3(x1, y, z1))
	st.add_vertex(Vector3(x0, y, z1))


func _cell_color(cell: GridWorld.Cell, pos: Vector2i, max_ore: int) -> Color:
	match cell.type:
		GridWorld.CellType.SURFACE_GROUND:
			return _surface_color(pos, lerpf(0.32, 1.0, _snow_level))
		GridWorld.CellType.DIRT:
			return _dirt_color(cell.layer).lightened(ArtStyle3D.cell_hash(pos, ROCK_SALT + 4) * 0.04)
		GridWorld.CellType.ORE:
			var tier := ArtStyle3D.PALETTE.rust
			if max_ore > 0:
				tier = tier.lerp(ORE_TIER_BRIGHT, clampf(float(cell.coin_value) / float(max_ore), 0.0, 1.0) * 0.7)
			if cell.coin_value > 0:
				var frac := clampf(1.0 - float(cell.coin_remaining) / float(cell.coin_value), 0.0, 1.0)
				tier = tier.lerp(DEPLETED_ORE_COLOR, frac)
			# Veins run through the host rock; the crystals on top carry the
			# richness read (TerrainDetail3D).
			return _dirt_color(cell.layer).lerp(tier, ORE_VEIN_MIX)
		GridWorld.CellType.WALL:
			if _grid.is_central_wall(pos):
				return ArtStyle3D.PALETTE.steel.lerp(WALL_DAMAGED_COLOR, 1.0 - _grid.get_wall_hp_ratio())
			return BORDER_WALL_COLOR
		GridWorld.CellType.LAVA:
			return LAVA_COLOR
		GridWorld.CellType.MAGMA_ROCK:
			return MAGMA_ROCK_COLOR
		GridWorld.CellType.FRESH_ORE:
			return FRESH_ORE_COLOR
		GridWorld.CellType.SOLID_ROCK:
			return SOLID_ROCK_COLOR
	return ArtStyle3D.PALETTE.night


func _surface_color(pos: Vector2i, snow_mix: float) -> Color:
	var color := _surface_base_color(pos, snow_mix)
	if _map_definition == null:
		return color
	if _map_definition.is_road(pos):
		return color.lerp(ArtStyle3D.PALETTE.compacted_snow, 0.6)
	var region := _map_definition.region_at(pos)
	if region.is_empty():
		return color
	var tint: Color = ArtStyle3D.PALETTE.rock
	match str(region.get("recipe", "")):
		"trees":
			tint = ArtStyle3D.PALETTE.pine
		"low":
			tint = ArtStyle3D.PALETTE.wood_dark
	return color.lerp(tint, 0.12)


## Open-snow color for a surface cell before road/region tints.
func _surface_base_color(pos: Vector2i, snow_mix: float) -> Color:
	var color := ArtStyle3D.PALETTE.snow_shadow.lerp(ArtStyle3D.PALETTE.snow, snow_mix)
	# Natural tonal drift across the field (wind-packed patches, blue hollows)
	# so the board reads as terrain rather than a flat white plate.
	var drift := 0.5 + 0.5 * sin(pos.x * 0.41 + pos.y * 0.83) * sin(pos.x * 0.17 - pos.y * 0.57 + 1.3)
	color = color.lerp(ArtStyle3D.PALETTE.snow_shadow.lerp(ArtStyle3D.PALETTE.night, 0.25), drift * 0.18 * (1.0 - _snow_level))
	return color.lightened((ArtStyle3D.cell_hash(pos, 911) - 0.5) * 0.05)


func _dirt_color(layer: int) -> Color:
	return ArtStyle3D.STRATA[clampi(layer, 1, ArtStyle3D.STRATA.size()) - 1]
