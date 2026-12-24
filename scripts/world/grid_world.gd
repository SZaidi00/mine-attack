class_name GridWorld
extends Node2D

signal cell_destroyed(grid_pos: Vector2i)
# Emitted only when ordinary mining erases a non-wall cell (underground
# digging feedback for the 3D dust bursts); wall breaches keep using
# cell_destroyed alone.
signal cell_mined(grid_pos: Vector2i)
signal wall_hp_changed(current: int, maximum: int)
# A wall between two mines fell; the cell is where it was hit last.
signal wall_breached(grid_pos: Vector2i)
# Emitted by the Ore Sonar scan with the newly revealed ore cells (VFX hook).
signal cells_revealed(cells: Array)
# Fog-change feed for the 3D projections: bumped by the fog recompute's
# change detector (vision moves, memory expiry, reveal-all flips). Fog3D and
# Terrain3D poll this counter at their refresh cadence — fog still emits no
# per-frame push signals by design.
var player_fog_revision: int = 0
var _player_fog_changed_cells: Dictionary = {}  # Vector2i -> true, drained by consumers
# Cap on the change accumulator above: bounds per-frame work for the
# chunk-granular consumer. A diff pass that exceeds it drops the excess cells,
# sets player_fog_overflow (logged, then drained by Fog3D's full-refresh
# fallback) — overflow is observability + recovery, never silent staleness.
const PLAYER_FOG_CHANGE_CAP: int = 2048
var player_fog_overflow: bool = false
# Revamp Phase 4 dynamic-terrain events (HUD banners, VFX hooks).
signal lava_warning_started(seconds: float, layers: int)
signal lava_risen(layers: int)
signal lava_receded()
signal cave_in_warning(seconds: float, center: Vector2i)
signal cave_in_occurred(center: Vector2i)
# A miner lost its way to the ladder, or got it back (MineRescue).
signal miner_trapped(unit: Unit)
signal miner_freed(unit: Unit)
## A sealed treasure cave was broken into (GridCaves): the cave Dictionary and
## the team whose dig opened it.
signal cave_opened(cave: Dictionary, team: int)
## A cave-in is about to collapse (GridEvents' short always-on tremor).
signal cave_in_tremor(seconds: float)

# Revamp Phase 4: LAVA is indestructible/impassable while the flood is up;
# MAGMA_ROCK is the diggable rock it leaves behind; FRESH_ORE is high-value
# ore spawned by the recede; SOLID_ROCK is temporary cave-in rubble.
enum CellType { EMPTY, SURFACE_GROUND, DIRT, ORE, WALL, LAVA, MAGMA_ROCK, FRESH_ORE, SOLID_ROCK }

class Cell:
	var type: CellType = CellType.EMPTY
	var hp: int = 0
	var max_hp: int = 0
	var layer: int = 0
	var miner_level_required: int = 1
	var coin_value: int = 0
	# Gold left in the tile: every mining swing extracts a share, destruction
	# pays out the remainder, so a tile always yields exactly coin_value total.
	var coin_remaining: int = 0
	var is_wall: bool = false
	# Instance id of the miner that reserved this cell (0 = unclaimed).
	var claimed_by: int = 0
	# Teams whose Ore Sonar scan has revealed this cell (team -> true).
	var sonar_revealed: Dictionary = {}
	# GridCaves.Treasure: NONE for ordinary tiles, CACHE/GEM on cave treasure.
	var treasure: int = 0

	func _init(t: CellType, l: int = 0, ml: int = 1, hp_val: int = 0, coin: int = 0, wall: bool = false):
		type = t
		layer = l
		miner_level_required = ml
		hp = hp_val
		max_hp = hp_val
		coin_value = coin
		coin_remaining = coin
		is_wall = wall

const _Constants = preload("res://scripts/autoload/constants.gd")

const _SKY_TEXTURE: Texture2D = preload("res://frost_mines_assets/backgrounds/surface_sky.png")
const _SURFACE_GROUND_TEXTURE: Texture2D = preload("res://frost_mines_assets/backgrounds/surface_ground.png")
const _UNDERGROUND_TEXTURE: Texture2D = preload("res://frost_mines_assets/backgrounds/underground_base.png")
const _WALL_TEXTURE: Texture2D = preload("res://frost_mines_assets/props/wall_segment.png")
# Revamp Phase 4 terrain left behind by lava events.
const _MAGMA_ROCK_TEXTURE: Texture2D = preload("res://frost_mines_assets/tiles/magma_rock.png")
const _FRESH_ORE_TEXTURE: Texture2D = preload("res://frost_mines_assets/tiles/fresh_ore.png")
# Fog of War decoration: drifting cloud puffs over fogged surface cells and
# mist puffs in the fogged underground (the flat fog color underneath still
# guarantees occlusion — these are the moving "cloud cover" on top).
const _FOG_SURFACE_TEXTURE: Texture2D = preload("res://frost_mines_assets/effects/fog_surface.png")
const _FOG_UNDERGROUND_TEXTURE: Texture2D = preload("res://frost_mines_assets/effects/fog_underground.png")
const _LAYER_TILES: Array[Texture2D] = [
	preload("res://frost_mines_assets/tiles/layer_1_tile.png"),
	preload("res://frost_mines_assets/tiles/layer_2_tile.png"),
	preload("res://frost_mines_assets/tiles/layer_3_tile.png"),
	preload("res://frost_mines_assets/tiles/layer_4_tile.png"),
	preload("res://frost_mines_assets/tiles/layer_5_tile.png"),
	preload("res://frost_mines_assets/tiles/layer_6_tile.png"),
	preload("res://frost_mines_assets/tiles/layer_7_tile.png")
]

const CELL_SIZE: int = _Constants.TILE_SIZE

# Map bounds in grid coordinates. Y_MIN/Y_MAX/CELL_SIZE are true constants —
# every world profile shares them; Y_MAX is the mines' last row.
# X_MIN/X_MAX/SURFACE_ROWS/SURFACE_TOP/LAST_ROW are
# MATCH-SCOPED LIVE VALUES: they default to the wide Constants board but are
# swapped per match by apply_world_profile() from the active MapDefinition
# (wide 101x10 for 3D, legacy 81x1 for 2D). Never assign these statics
# individually; only apply_world_profile() may change them, and every sim
# scene re-applies its profile in main.gd's _enter_tree before any child
# _ready runs.
static var X_MIN: int = _Constants.GRID_X_MIN
static var X_MAX: int = _Constants.GRID_X_MAX
const Y_MIN: int = _Constants.GRID_Y_MIN
const Y_MAX: int = _Constants.GRID_Y_MAX
# The board's last row: below Y_MAX when something runs under the mines.
static var LAST_ROW: int = _Constants.GRID_Y_MAX

# Walkable surface battlefield: SURFACE_ROWS rows stacked above row 0
# (y in [SURFACE_TOP, Y_MIN]). Underground stays at y >= 1.
static var SURFACE_ROWS: int = _Constants.SURFACE_ROWS
static var SURFACE_TOP: int = Y_MIN - _Constants.SURFACE_ROWS + 1
## The map in play: who owns which ground, where the keeps and shafts are.
static var layout: MapDefinition = GridMapGeneration.DEFAULT_LAYOUT

# A wall between two mines is a single objective with shared HP (MineWall).
# The per-seed map profile scales the pool.
const WALL_HP_BASE: float = _Constants.WALL_HP


## Applies a MapDefinition's world profile to the match-scoped grid bounds
## statics above, atomically: X_MIN, X_MAX, SURFACE_ROWS, and the derived
## SURFACE_TOP are assigned together, before any consumer reads them.
## A null definition (or one with degenerate bounds: an empty/inverted X
## range or surface_rows < 1) restores the wide Constants defaults and, for a
## degenerate resource, logs an error — the previous profile stays live in
## neither case; the wide defaults are always a valid fallback.
static func apply_world_profile(definition: MapDefinition = null) -> void:
	var x_min: int = _Constants.GRID_X_MIN
	var x_max: int = _Constants.GRID_X_MAX
	var rows: int = _Constants.SURFACE_ROWS
	if definition != null:
		if definition.grid_x_min < definition.grid_x_max and definition.surface_rows >= 1:
			x_min = definition.grid_x_min
			x_max = definition.grid_x_max
			rows = definition.surface_rows
		else:
			push_error(("MapDefinition '%s' has degenerate world bounds (x: %d..%d, surface_rows: %d); "
					+ "falling back to the wide default profile")
				% [definition.resource_path, definition.grid_x_min, definition.grid_x_max,
					definition.surface_rows])
	layout = definition if definition != null else GridMapGeneration.DEFAULT_LAYOUT
	LAST_ROW = maxi(Y_MAX, layout.last_row)
	X_MIN = x_min
	X_MAX = x_max
	SURFACE_ROWS = rows
	SURFACE_TOP = Y_MIN - rows + 1

# Helper modules split grid responsibilities into smaller files.
const GridMapGeneration = preload("res://scripts/world/grid_map_generation.gd")
const GridPathfinding = preload("res://scripts/world/grid_pathfinding.gd")
const GridFogOfWar = preload("res://scripts/world/grid_fog_of_war.gd")
const GridDrawing = preload("res://scripts/world/grid_drawing.gd")
const GridMining = preload("res://scripts/world/grid_mining.gd")
const GridCaves = preload("res://scripts/world/grid_caves.gd")
const GridAmbience = preload("res://scripts/world/grid_ambience.gd")
const GridEvents = preload("res://scripts/world/grid_events.gd")
const GridForest = preload("res://scripts/world/grid_forest.gd")

var _cells: Dictionary = {}  # Vector2i -> Cell
var _astar: AStarGrid2D = AStarGrid2D.new()
# Revamp Phase 3: cells sealed by placeable walls (the column beneath each
# segment), mapped to the owning team. Stored on GridWorld so both the
# pathfinding helper and wall lifecycle can read/write it in one place.
var _wall_sealed_cells: Dictionary = {}

# ─── Fog of War (Revamp Phase 1) ───
# Per-team vision: _vision_maps[team][x - X_MIN][y - SURFACE_TOP] is true while the
# cell is inside any friendly vision source's radius; _memory_maps holds the
# GameManager.match_time when the cell was last visible (-1 = never seen).
# A remembered cell stays dimly visible for FOG_MEMORY_DURATION seconds, then
# fades back to full fog. Only the PLAYER team's fog is rendered; both teams
# get maps because combat and mining rules consult them symmetrically.
var _vision_maps: Dictionary = {}
var _memory_maps: Dictionary = {}
# Frozen silhouettes of enemy units that left the player's vision: instance id
# -> { pos, unit_name, expires }. Drawn with a "?" until the memory fades or
# the cell is seen again (then the real unit is simply visible).
var _unit_ghosts: Dictionary = {}
# Enemy unit ids inside the player's vision as of the last vision update;
# diffed frame-to-frame so a unit that slips into the fog leaves a ghost.
var _prev_visible_enemies: Dictionary = {}
# Debug/test hook: teams in this set see everything regardless of vision
# sources (is_visible_to / is_remembered_by short-circuit true and the fog
# overlay is skipped). Used by the test suite to keep fog-agnostic behavior
# tests readable; never set in gameplay.
var _reveal_all: Dictionary = {}

# Vision layer masks: whether a source lights the surface row, the
# underground, or both (lanterns, miners and dragons are layer-locked).
const VISION_LAYER_BOTH: int = 0
const VISION_LAYER_SURFACE: int = 1
const VISION_LAYER_UNDERGROUND: int = 2

## The walls between the mines (one in 1v1), and which one a cell is part of.
var mine_walls: Array[MineWall] = []
var _wall_at: Dictionary = {}
## Mountain-valley outline (ValleyMask): surface cells along the back and
## sides of the band that are mountain — WALL cells nobody can walk, build on
## or mine, drawn by Backdrop3D as the foot of the surrounding range.
var mountain_cells: Dictionary = {}

# Per-match map identity, resolved in _ready: map_seed is the effective seed
# (user-pinned or rolled) and map_profile the per-seed knobs (wall HP
# multiplier + ore curve) rolled by GridMapGeneration. Exposed for the debug
# overlay, match log, and tests.
var map_seed: int = -1
var map_profile: Dictionary = {}

# Backgrounds are padded this far beyond the map on every side so wide or
# tall windows (where the whole world fits in view) never show unpainted void.
const _BG_PAD: float = 3200.0

var _view_mode: PlayerController.ViewMode = PlayerController.ViewMode.SURFACE
var _cell_flash: Dictionary = {}  # Vector2i -> remaining flash time
# Drives the magma/crystal shimmer redraws on the deep layers (Phase 8).
var _shimmer_timer: float = 0.0
# Edge colors sampled from the background textures, used to fill the padded
# bands above the sky and below the deepest layer (tiling those textures
# vertically would visibly repeat the horizon/ground seam).
var _sky_top_color: Color = Color(0.02, 0.03, 0.06)
var _underground_bottom_color: Color = Color(0.02, 0.03, 0.06)

# Volcano background reference, set by VolcanoBackground._ready so GridWorld
# can draw it between the sky and the ground (behind gameplay).
var volcano_background: Node = null

# Cohesive helper objects: each group of GridWorld responsibilities is
# delegated to a RefCounted helper that accesses grid state via `grid.`.
var _map_gen: GridMapGeneration
var _path: GridPathfinding
var _fog: GridFogOfWar
var _draw_helper: GridDrawing
var _mining: GridMining
var _ambience: GridAmbience
var _events: GridEvents
var _caves: GridCaves
## Choppable trees on the surface (public: camps, loggers, the AI and the 3D
## view all read it).
var forest: GridForest


func _init() -> void:
	_map_gen = GridMapGeneration.new(self)
	_path = GridPathfinding.new(self)
	_fog = GridFogOfWar.new(self)
	_draw_helper = GridDrawing.new(self)
	_mining = GridMining.new(self)
	_ambience = GridAmbience.new(self)
	_events = GridEvents.new(self)
	_caves = GridCaves.new(self)
	forest = GridForest.new(self)


## Seed chain: a user-pinned seed wins; debug builds honor DEBUG_SEED (test
## harness); otherwise roll a fresh one. The effective seed is written back to
## GameManager so the settings panel, match log, and debug overlay all show
## the same number the map was generated from.
func _resolve_map_seed() -> void:
	if GameManager.map_seed >= 0:
		map_seed = GameManager.map_seed
	elif Constants.DEBUG and Constants.DEBUG_SEED >= 0:
		map_seed = Constants.DEBUG_SEED
	else:
		map_seed = randi()
		GameManager.map_seed = map_seed


func _ready() -> void:
	_sky_top_color = _SKY_TEXTURE.get_image().get_pixel(0, 0)
	_underground_bottom_color = _UNDERGROUND_TEXTURE.get_image().get_pixel(0, _UNDERGROUND_TEXTURE.get_height() - 1)
	_resolve_map_seed()
	_map_gen._generate_map()
	_map_gen._init_astar()
	forest.generate()
	_fog._init_vision_maps()
	if not GameManager.is_replica and not cell_mined.is_connected(_caves.on_cell_mined):
		cell_mined.connect(_caves.on_cell_mined)
	_connect_view_mode()
	_ambience._spawn_ambient_particles()
	_events.schedule_initial()
	queue_redraw()


func _process(delta: float) -> void:
	# Fog of War: keep both teams' vision current (frozen once the match
	# ends, like the units). Redraw every frame so the fog edge tracks
	# moving units smoothly.
	if GameManager.game_active:
		var probe_start := Time.get_ticks_usec() if Probe3D.enabled else 0
		_fog.tick()
		_fog._prune_unit_ghosts()
		if Probe3D.enabled:
			Probe3D.add("sim_fog_recompute", (Time.get_ticks_usec() - probe_start) / 1000.0)
		if GameManager.is_replica:
			_events.count_down(delta)
		else:
			_events._process_events(delta)
			forest.process(delta)
		queue_redraw()
	var expired: Array[Vector2i] = []
	for pos in _cell_flash.keys():
		_cell_flash[pos] -= delta
		if _cell_flash[pos] <= 0:
			expired.append(pos)
	if not expired.is_empty():
		for pos in expired:
			_cell_flash.erase(pos)
		queue_redraw()
	# Deep-layer shimmer (magma flicker L5-6, crystal pulse L7) at ~8fps.
	_shimmer_timer += delta
	if _shimmer_timer >= 0.12:
		_shimmer_timer = 0.0
		queue_redraw()


func _connect_view_mode() -> void:
	var pc: PlayerController = get_node_or_null("/root/Main/PlayerController")
	if pc:
		if not pc.view_mode_changed.is_connected(_on_view_mode_changed):
			pc.view_mode_changed.connect(_on_view_mode_changed)
		_on_view_mode_changed(pc.get_current_view_mode())


func _on_view_mode_changed(mode: PlayerController.ViewMode) -> void:
	_view_mode = mode
	queue_redraw()


func _draw() -> void:
	# Both layers are always drawn so the player can see surface activity and the
	# underground mine at the same time.
	_draw_helper._draw_surface()
	_draw_helper._draw_underground()
	# Fog of War is drawn last so it darkens the terrain; units handle their
	# own fog visibility (enemy units hide, remembered ones leave a ghost).
	_fog._draw_fog()
	_fog._draw_unit_ghosts()


# ─── Public API wrappers ───

func get_cell(grid_pos: Vector2i) -> Cell:
	return _cells.get(grid_pos)


func is_solid(grid_pos: Vector2i) -> bool:
	var cell: Cell = _cells.get(grid_pos)
	return _map_gen._is_solid_cell(cell)


func has_cell(grid_pos: Vector2i) -> bool:
	return _cells.has(grid_pos)


## True for grid rows in the walkable surface battlefield band
## ([SURFACE_TOP, Y_MIN]). Underground is y >= 1.
## True for a surface cell inside the mountain range around the valley.
func is_mountain(grid_pos: Vector2i) -> bool:
	return mountain_cells.has(grid_pos)


func is_surface_row(y: int) -> bool:
	return y >= SURFACE_TOP and y <= Y_MIN


func is_walkable(grid_pos: Vector2i) -> bool:
	return _path.is_walkable(grid_pos)


func world_to_grid(world_pos: Vector2) -> Vector2i:
	return Vector2i(floor(world_pos.x / CELL_SIZE), floor(world_pos.y / CELL_SIZE))


func grid_to_world(grid_pos: Vector2i, centered: bool = true) -> Vector2:
	if centered:
		return Vector2(grid_pos.x * CELL_SIZE + CELL_SIZE / 2.0, grid_pos.y * CELL_SIZE + CELL_SIZE / 2.0)
	return Vector2(grid_pos.x * CELL_SIZE, grid_pos.y * CELL_SIZE)


func is_wall(grid_pos: Vector2i) -> bool:
	var cell: Cell = _cells.get(grid_pos)
	return cell != null and cell.is_wall


func is_central_wall(grid_pos: Vector2i) -> bool:
	return _wall_at.has(grid_pos)


func get_wall_cells() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	out.assign(_wall_at.keys())
	return out


## The wall a cell is part of, or null.
func get_mine_wall(grid_pos: Vector2i) -> MineWall:
	return _wall_at.get(grid_pos)


## True while the side's mine is walled off from every other one.
func is_mine_sealed(team: int) -> bool:
	for wall in mine_walls:
		if team in wall.teams and not wall.stands():
			return false
	return true


## Whether tunnels can lead from the side's own mine to this cell's.
func can_dig_to(team: int, grid_pos: Vector2i) -> bool:
	var owner: int = layout.mine_owner(grid_pos)
	return owner == team or (not is_mine_sealed(team) and are_mines_joined(team, owner))


## Whether fallen walls join two mines, directly or through a third one.
func are_mines_joined(a: int, b: int) -> bool:
	var reached: Array[int] = [a]
	var grew := true
	while grew and not b in reached:
		grew = false
		for wall in mine_walls:
			if wall.stands() or (wall.teams[0] in reached) == (wall.teams[1] in reached):
				continue
			reached.append(wall.teams[1] if wall.teams[0] in reached else wall.teams[0])
			grew = true
	return b in reached or b == MapDefinition.NOBODY


## The nearest gold rock on the surface this unit may start on, or the NO_CELL
## of UnitMining. `unit_id` 0 also counts rocks others are working on.
func nearest_surface_gold(from: Vector2i, unit_id: int = 0) -> Vector2i:
	var best := UnitMining.NO_CELL
	var best_d: float = INF
	for pos in layout.surface_gold():
		if _cells[pos].type != CellType.ORE or (unit_id != 0 and not is_cell_claimable(pos, unit_id)):
			continue
		var d: float = from.distance_squared_to(pos)
		if d < best_d:
			best_d = d
			best = pos
	return best


## True when a world position is on another side's ground.
static func is_foreign_ground(team: int, world_pos: Vector2) -> bool:
	return layout.ground_owner(Vector2i((world_pos / CELL_SIZE).floor())) != team


## The central wall of 1v1 (elsewhere: the first wall).
func get_wall_hp() -> int:
	return mine_walls[0].hp if not mine_walls.is_empty() else 0


func get_wall_max_hp() -> int:
	return mine_walls[0].max_hp if not mine_walls.is_empty() else 0


## What is left of the wall a cell is part of, 0..1.
func get_wall_hp_ratio(grid_pos: Vector2i) -> float:
	var wall: MineWall = _wall_at.get(grid_pos)
	return float(wall.hp) / wall.max_hp if wall != null else 0.0


func get_layer_at(grid_pos: Vector2i) -> int:
	var cell: Cell = _cells.get(grid_pos)
	if cell == null:
		return 0
	return cell.layer


func carve_shaft(x: int, y_from: int = 1, y_to: int = 6) -> void:
	_map_gen.carve_shaft(x, y_from, y_to)


## flying: trees don't block the query (dragons and pigeons pass over them).
func find_path(from_world: Vector2, to_world: Vector2, team: int = -1, flying: bool = false) -> PackedVector2Array:
	return _path.find_path(from_world, to_world, team, flying)


## Underground-only path (crawlers): the surface row is sealed for the query.
func find_path_underground(from_world: Vector2, to_world: Vector2, team: int = -1) -> PackedVector2Array:
	return _path.find_path_underground(from_world, to_world, team)


func nearest_walkable_cell(to_cell: Vector2i, max_radius: int = 4) -> Vector2i:
	return _path.nearest_walkable_cell(to_cell, max_radius)


func cells_adjacent_to_rect(rect: Rect2i) -> Array[Vector2i]:
	return _path.cells_adjacent_to_rect(rect)


func seal_wall_cell(pos: Vector2i, team: GameManager.Team) -> void:
	_path.seal_wall_cell(pos, team)


func unseal_wall_cell(pos: Vector2i) -> void:
	_path.unseal_wall_cell(pos)


func claim_cell(grid_pos: Vector2i, unit_id: int) -> void:
	_mining.claim_cell(grid_pos, unit_id)


func release_cell(grid_pos: Vector2i, unit_id: int) -> void:
	_mining.release_cell(grid_pos, unit_id)


func is_cell_claimable(grid_pos: Vector2i, unit_id: int) -> bool:
	return _mining.is_cell_claimable(grid_pos, unit_id)


func damage_cell(grid_pos: Vector2i, damage: int, miner_level: int) -> int:
	return _mining.damage_cell(grid_pos, damage, miner_level)


func reveal_ore_in_radius(center: Vector2i, radius_cells: int, team: GameManager.Team, only_exposed_or_claimed: bool = false) -> int:
	return _mining.reveal_ore_in_radius(center, radius_cells, team, only_exposed_or_claimed)


func is_ore_revealed(grid_pos: Vector2i, team: GameManager.Team) -> bool:
	return _mining.is_ore_revealed(grid_pos, team)


func count_accessible_unmined_tiles(side: int, miner_level: int) -> int:
	return _mining.count_accessible_unmined_tiles(side, miner_level)


func set_reveal_all(team: GameManager.Team, enabled: bool) -> void:
	_fog.set_reveal_all(team, enabled)


func is_visible_to(team: GameManager.Team, world_pos: Vector2) -> bool:
	return _fog.is_visible_to(team, world_pos)


func is_remembered_by(team: GameManager.Team, world_pos: Vector2) -> bool:
	return _fog.is_remembered_by(team, world_pos)


func fog_state_at(team: GameManager.Team, grid_pos: Vector2i) -> int:
	return _fog.fog_state_at(team, grid_pos)


## Bulk fog_state_at over a rectangle (row-major, off-map cells read 0).
func fog_states_rect(team: GameManager.Team, origin: Vector2i, size: Vector2i) -> PackedByteArray:
	return _fog.fog_states_rect(team, origin, size)


## Drains the player-side fog cells that changed since the last drain — the
## 3D terrain projection turns these into per-chunk dirty marks instead of
## rebuilding everything on a timer.
func consume_player_fog_changes() -> Array:
	var cells: Array = _player_fog_changed_cells.keys()
	_player_fog_changed_cells.clear()
	return cells


## Drains the overflow flag set when a diff pass dropped changed cells past
## PLAYER_FOG_CHANGE_CAP. Fog3D consumes it at its refresh cadence to fall back
## to a full rebuild; the flag lives on the sim and is only ever cleared here.
func consume_player_fog_overflow() -> bool:
	var overflowed: bool = player_fog_overflow
	player_fog_overflow = false
	return overflowed


func _get_vision_sources(team: GameManager.Team) -> Array:
	return _fog._get_vision_sources(team)


func _init_vision_maps() -> void:
	_fog._init_vision_maps()


# ─── Dynamic terrain & events (Revamp Phase 4) ───

## Test/debug hook: random lava/cave-in/ore-respawn scheduling on or off.
## Forced triggers below work either way.
func set_dynamic_events_enabled(enabled: bool) -> void:
	_events.events_enabled = enabled


func is_lava_warning() -> bool:
	return _events.is_lava_warning()


func is_lava_active() -> bool:
	return _events.is_lava_active()


func get_lava_warning_remaining() -> float:
	return _events.get_lava_warning_remaining()


## Called by WeatherManager when a volcano eruption warning starts.
func halve_lava_remaining_time() -> void:
	_events.halve_remaining_time()


## Highest the impending lava wave will reach (lowest y). Useful for evacuation
## logic that needs to clear every column that might flood.
func get_lava_warning_top_min() -> int:
	return _events._lava_zone_top_min()


## Highest the active lava currently reaches (lowest y). Returns Y_MAX + 1 when
## lava is not active.
func get_active_lava_top_min() -> int:
	return _events._lava_zone_top_min() if _events.is_lava_active() else Y_MAX + 1


## All cells currently converted to LAVA by the active rise.
func get_lava_cells() -> Array[Vector2i]:
	return _events._lava_flooded_cells.duplicate()


func is_cave_in_rock(grid_pos: Vector2i) -> bool:
	return _events.is_cave_in_rock(grid_pos)


func force_lava_warning(layers: int = -1) -> void:
	_events._start_lava_warning(layers)


func force_lava_rise(layers: int = 1) -> void:
	_events.force_full_rise(layers)


func force_lava_recede() -> void:
	_events._finish_lava_event()


func force_cave_in(center: Vector2i) -> void:
	_events._trigger_cave_in(center)


func force_ore_respawn() -> int:
	return _events.respawn_ore(true)
