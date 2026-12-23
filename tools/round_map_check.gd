extends Node
## Measures the round map's fairness rule on many seeds, on the paths the game
## itself finds. Exit code 1 when a map breaks it.
##
##   godot --headless --path . res://tools/round_map_check.tscn -- [first seed] [count] [sides]

const LIMIT := 0.01  # above what the map itself allows


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var first: int = args[0].to_int() if args.size() > 0 else 0
	var count: int = args[1].to_int() if args.size() > 1 else 200
	var side_count: int = args[2].to_int() if args.size() > 2 else 3
	var worst: Dictionary = {"keeps": 0.0, "mines": 0.0, "trees": 0.0, "gold": 0.0}
	var shortest: float = INF
	var longest: float = 0.0
	var broken: int = 0
	var slowest: int = 0
	for map_seed in range(first, first + count):
		var began: int = Time.get_ticks_msec()
		var map: RoundMap = RoundMap.roll(map_seed, side_count)
		slowest = maxi(slowest, Time.get_ticks_msec() - began)
		var grid: GridWorld = build_grid(map, map_seed)
		var marches: Array[float] = []
		var to_mine: Array[float] = []
		for a in map.sides():
			for b in map.sides():
				if a != b:
					marches.append(walk(grid, map.gate_cell(a), map._nearest_wall(b, map.gate_cell(a))) * (map.keep_walk - 4.0) / map._march_goal(a, b))
			to_mine.append(walk(grid, map.gate_cell(a), map.mine_cell(a)))
		var spread: Dictionary = {
			"keeps": spread_of(marches), "mines": spread_of(to_mine), "trees": map.spread.trees, "gold": spread_of(to_gold(grid, map))}
		shortest = minf(shortest, marches.min())
		longest = maxf(longest, marches.max())
		for what: String in worst:
			worst[what] = maxf(worst[what], spread[what])
		if marches.max() == INF or spread.values().max() > map.max_spread + LIMIT:
			broken += 1
			print("seed %d breaks the rule: %s" % [map_seed, spread])
		grid.free()
	print("%d maps, %d break the rule. Largest gaps: %s. Keep to keep %.0f-%.0f cells. Slowest roll %d ms." % [
		count, broken, worst, shortest, longest, slowest])
	get_tree().quit(1 if broken > 0 else 0)


## The board as the game builds it, without a match around it.
static func build_grid(map: RoundMap, map_seed: int) -> GridWorld:
	GridWorld.apply_world_profile(map)
	var grid := GridWorld.new()
	grid.map_seed = map_seed
	grid._map_gen._generate_map()
	grid._map_gen._init_astar()
	for team in map.sides():
		grid._astar.fill_solid_region(RoundMap.footprint(map.keep_cell(team)), true)
	grid.forest.generate(map)
	return grid


## Cells walked along the path the game finds; INF when there is none.
static func walk(grid: GridWorld, from: Vector2i, to: Vector2i) -> float:
	var path: PackedVector2Array = grid.find_path(grid.grid_to_world(from), grid.grid_to_world(to))
	if path.is_empty() or grid.world_to_grid(path[-1]) != to:
		return INF
	var length: float = 0.0
	for i in range(1, path.size()):
		length += path[i].distance_to(path[i - 1])
	return length / GridWorld.CELL_SIZE


static func spread_of(walks: Array[float]) -> float:
	return walks.max() / walks.min() - 1.0


## Per side, the average walk to the rocks in the crater, whichever side of a
## rock is nearest.
static func to_gold(grid: GridWorld, map: RoundMap) -> Array[float]:
	var out: Array[float] = []
	for team in map.sides():
		var sum: float = 0.0
		for rock in map.surface_gold():
			var nearest: float = INF
			for side: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				if grid.is_walkable(rock + side):
					nearest = minf(nearest, walk(grid, map.gate_cell(team), rock + side))
			sum += nearest
		out.append(sum / map.surface_gold().size())
	return out
