class_name GridMapGeneration
extends RefCounted

var grid: GridWorld

# Dedicated map RNG: seeded from the match's map seed so the same seed always
# rebuilds the same map, while weather/AI rolls stay random per match.
var rng := RandomNumberGenerator.new()

# Per-map profile knobs, rolled from rng at generation time (deterministic
# per seed): central wall HP multiplier and ore richness curve.
var _wall_hp_mult: float = 1.0
var _ore_curve: Dictionary = {}


func _init(g: GridWorld) -> void:
	grid = g


func _roll_profile() -> void:
	var mults: Array = grid._Constants.MAP_WALL_HP_MULTS
	_wall_hp_mult = mults[rng.randi_range(0, mults.size() - 1)]
	var curve_ids: Array = grid._Constants.MAP_ORE_CURVES.keys()
	_ore_curve = grid._Constants.MAP_ORE_CURVES[curve_ids[rng.randi_range(0, curve_ids.size() - 1)]]
	grid.map_profile = {"wall_hp_mult": _wall_hp_mult, "ore_curve": _ore_curve}


func _generate_map() -> void:
	rng.seed = grid.map_seed
	_roll_profile()
	# Surface battlefield: a band of open-ground rows stacked above row 0.
	for y in range(grid.SURFACE_TOP, 1):
		for x in range(grid.X_MIN, grid.X_MAX + 1):
			_set_cell(Vector2i(x, y), GridWorld.Cell.new(GridWorld.CellType.SURFACE_GROUND, 0, 99, 9999, 0))

	var layout := _layout()
	for pos in layout.surface_gold():
		var rock := GridWorld.Cell.new(GridWorld.CellType.ORE, 0, 1,
			grid._Constants.ROUND_CRATER_GOLD_HP, grid._Constants.ROUND_CRATER_GOLD_COIN)
		for team in layout.sides():
			rock.sonar_revealed[team] = true
		_set_cell(pos, rock)
	_raise_walls(layout)
	# Underground layers: 3 rows per layer => 7 layers total.
	for y in range(1, grid.Y_MAX + 1):
		var layer: int = (y - 1) / 3 + 1
		var ml_req: int = _layer_miner_level(layer)
		var tile_hp: int = grid._Constants.LAYER_TILE_HP[layer]

		for x in range(grid.X_MIN, grid.X_MAX + 1):
			if grid._wall_at.has(Vector2i(x, y)):
				continue
			var columns: Array[int] = layout.twin_columns(x)
			if columns.is_empty():
				continue
			# Ore chance follows the per-map richness curve (base + slope per
			# layer, plus a bonus near the wall on rich-center maps).
			var ore_chance: float = _ore_curve.base + layer * _ore_curve.slope
			if _ore_curve.center_bonus > 0.0 and layout.wall_distance(x) <= grid._Constants.MAP_RICH_CENTER_HALF_WIDTH:
				ore_chance += _ore_curve.center_bonus
			var type: GridWorld.CellType = GridWorld.CellType.DIRT
			var coin: int = 0
			if rng.randf() < ore_chance:
				var coin_range: Vector2i = grid._Constants.LAYER_COIN_RANGES[layer]
				type = GridWorld.CellType.ORE
				coin = rng.randi_range(coin_range.x, coin_range.y)
			for column in columns:
				_set_cell(Vector2i(column, y), GridWorld.Cell.new(type, layer, ml_req, tile_hp, coin))
	# Solid rock under the mines, with whatever tunnel runs through it.
	for y in range(grid.Y_MAX + 1, grid.LAST_ROW + 1):
		for x in range(grid.X_MIN, grid.X_MAX + 1):
			if not layout.is_ring_tunnel(Vector2i(x, y)):
				_set_cell(Vector2i(x, y), GridWorld.Cell.new(GridWorld.CellType.WALL, 0, 99, 9999, 0, true))

	for team in layout.sides():
		carve_shaft(layout.shaft_column(team))
	# Treasure caves (sealed until breached), the same for every side.
	grid._caves.generate(layout)

	# The mountains around the valley (own RNG stream, so the ore layout is
	# untouched).
	grid.mountain_cells = layout.mountains_for(grid.map_seed)
	for pos: Vector2i in grid.mountain_cells:
		_set_cell(pos, GridWorld.Cell.new(GridWorld.CellType.WALL, 0, 99, 9999, 0, true))

	# Border walls.
	for y in range(grid.SURFACE_TOP, grid.LAST_ROW + 1):
		_set_cell(Vector2i(grid.X_MIN - 1, y), GridWorld.Cell.new(GridWorld.CellType.WALL, 0, 99, 9999, 0, true))
		_set_cell(Vector2i(grid.X_MAX + 1, y), GridWorld.Cell.new(GridWorld.CellType.WALL, 0, 99, 9999, 0, true))
	for x in range(grid.X_MIN - 1, grid.X_MAX + 2):
		_set_cell(Vector2i(x, grid.LAST_ROW + 1), GridWorld.Cell.new(GridWorld.CellType.WALL, 0, 99, 9999, 0, true))


const DEFAULT_LAYOUT: MapDefinition = preload("res://scripts/resources/maps/default.tres")


func _layout() -> MapDefinition:
	if grid.is_inside_tree():
		var main: Node = grid.get_node_or_null("/root/Main")
		if main != null:
			var layout := main.get("map_definition") as MapDefinition
			if layout != null:
				return layout
	return GridWorld.layout


func _raise_walls(layout: MapDefinition) -> void:
	grid.mine_walls.clear()
	grid._wall_at.clear()
	for entry: Dictionary in layout.mine_walls():
		var wall := MineWall.new()
		wall.teams.assign(entry.teams)
		wall.max_hp = roundi(grid.WALL_HP_BASE * _wall_hp_mult)
		wall.hp = wall.max_hp
		for y in range(1, grid.Y_MAX + 1):
			for x: int in entry.columns:
				var pos := Vector2i(x, y)
				_set_cell(pos, GridWorld.Cell.new(GridWorld.CellType.WALL, (y - 1) / 3 + 1, 1, 9999, 0, true))
				wall.cells.append(pos)
				grid._wall_at[pos] = wall
		grid.mine_walls.append(wall)


func _layer_miner_level(layer: int) -> int:
	if layer <= 2:
		return 1
	if layer <= 4:
		return 2
	return 3


func _init_astar() -> void:
	grid._astar.region = Rect2i(grid.X_MIN - 1, grid.SURFACE_TOP, (grid.X_MAX - grid.X_MIN) + 3, (grid.LAST_ROW + 2) - grid.SURFACE_TOP)
	grid._astar.cell_size = Vector2(grid.CELL_SIZE, grid.CELL_SIZE)
	grid._astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	grid._astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	grid._astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	# get_point_path returns point * cell_size + offset; offset by half a cell
	# so path points land on cell centers, matching grid_to_world() and every
	# arrival threshold in unit movement code.
	grid._astar.offset = Vector2(grid.CELL_SIZE, grid.CELL_SIZE) * 0.5
	grid._astar.update()
	for pos in grid._cells.keys():
		grid._astar.set_point_solid(pos, _is_solid_cell(grid._cells[pos]))


func _set_cell(grid_pos: Vector2i, cell: GridWorld.Cell) -> void:
	grid._cells[grid_pos] = cell


## Public shaft carving. The default columns match the default map, but
## MineEntry can carve its own shaft wherever it actually sits.
func carve_shaft(x: int, y_from: int = 1, y_to: int = 6) -> void:
	for y in range(y_from, y_to + 1):
		var pos: Vector2i = Vector2i(x, y)
		grid._cells.erase(pos)
		if grid._astar.is_in_boundsv(pos):
			grid._astar.set_point_solid(pos, false)
	grid.queue_redraw()


func _is_solid_cell(cell: GridWorld.Cell) -> bool:
	if cell == null or cell.type == GridWorld.CellType.EMPTY:
		return false
	# Surface ground is walkable, not an obstacle.
	if cell.type == GridWorld.CellType.SURFACE_GROUND:
		return false
	return cell.hp > 0
