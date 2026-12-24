class_name RoundMap
extends MapDefinition
## The map for three or four sides: a round valley ringed by mountains, the keeps
## in a triangle or a square, a crater in the middle, and the mines side by side
## underground.
##
## Everything is rolled from one seed. The layout is measured before it is
## accepted: the walks from keep to keep, keep to mine and keep to the nearest
## trees come out the same length for every side (max_spread). Walking
## diagonally over square cells is not equally long in every direction, so a
## triangle that looks even usually is not; the keeps are moved until it is. In a
## square everyone has two near rivals and one across the crater.

const _Constants = preload("res://scripts/autoload/constants.gd")
const _ATTEMPTS: int = 120
const _ORTHO: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
const _NONE := Vector2i(-9999, -9999)

## In the order they sit around the crater.
var teams: Array[GameManager.Team] = []
var middle: Vector2i
var rim: float
var keep_walk: float
var max_spread: float
## By team.
var keeps: Array[Vector2i] = []
var mines: Array[Vector2i] = []
## The place of each side's mine underground, from west to east.
var mine_slots: Array[int] = []
## Mountain cells of the surface (a set).
var mountains: Dictionary = {}
## Every tree, grouped: "home" and "crater" by team, "border" one between
## every two neighbours.
var groves: Dictionary = {"home": [], "border": [], "crater": []}
## The crater's centre: near the middle, where the walk from every keep is
## equally long.
var crater: Vector2i
## Gold rocks in the crater: the same few turned towards each keep.
var gold: Array[Vector2i] = []
## Longest walk over shortest, minus one: keep to keep (neighbours and across
## the crater each among themselves), to mine, to trees.
var spread: Dictionary = {}

var _walker := AStarGrid2D.new()
var _roads: Dictionary = {}
var _rng := RandomNumberGenerator.new()


## The map for a seed. The same seed always gives the same map.
static func roll(layout_seed: int, side_count: int = 3) -> RoundMap:
	var best: RoundMap = null
	var best_spread: float = INF
	for attempt in range(_ATTEMPTS):
		var map := RoundMap.new(side_count)
		map._rng.seed = hash([layout_seed, attempt])
		if not map._build():
			continue
		var worst: float = map.spread.values().max()
		if worst < best_spread:
			best = map
			best_spread = worst
		if worst <= map.max_spread:
			break
	if best == null:
		push_error("RoundMap: no layout for seed %d" % layout_seed)
		return roll(layout_seed + 1, side_count)
	return best


func _init(side_count: int = 3) -> void:
	for side in range(side_count):
		teams.append(side as GameManager.Team)
		mine_slots.append(side)
	var board: Dictionary = _Constants.ROUND_BOARDS[side_count]
	grid_x_min = -board.x_max
	grid_x_max = board.x_max
	surface_rows = board.rows
	middle = board.middle
	crater = middle
	rim = board.rim
	keep_walk = board.keep_walk
	max_spread = board.max_spread
	last_row = _Constants.ROUND_BOTTOM


# ─── Answers ───

func sides() -> Array[GameManager.Team]:
	return teams


func keep_cell(team: GameManager.Team) -> Vector2i:
	return keeps[team]


func mine_cell(team: GameManager.Team) -> Vector2i:
	return mines[team]


func shaft_column(team: GameManager.Team) -> int:
	var span: Vector2i = mine_span(mine_slots[team])
	return span.x + (span.y - span.x) / 2


## The side whose keep is nearest.
func ground_owner(cell: Vector2i) -> int:
	var best: int = NOBODY
	var best_d: int = 0x7fffffff
	for team in teams:
		var d: int = (cell - _center(keeps[team])).length_squared()
		if d < best_d:
			best_d = d
			best = team
	return best


func mine_owner(cell: Vector2i) -> int:
	if cell.y < 1 or cell.y > _Constants.GRID_Y_MAX:
		return NOBODY
	for team in teams:
		var span: Vector2i = mine_span(mine_slots[team])
		if cell.x >= span.x and cell.x <= span.y:
			return team
	return NOBODY


func may_build_at(team: GameManager.Team, cell: Vector2i) -> bool:
	return ground_owner(cell) == team and (cell - crater).length() > _Constants.ROUND_CRATER_RADIUS


func home_direction(team: GameManager.Team) -> Vector2:
	return Vector2(_center(keeps[team]) - middle).normalized()


## Rivals come from two sides here, past the middle: guard the back instead.
func guard_direction(team: GameManager.Team) -> Vector2:
	return home_direction(team)


func gate_direction(team: GameManager.Team) -> int:
	return -1 if _center(keeps[team]).x > middle.x else 1


## The line lies square across the way to the middle.
func front_line(team: GameManager.Team, share: float, along: float) -> Vector2i:
	var home := Vector2(_center(keeps[team]))
	return _across(home.lerp(crater, share), home_direction(team), along)


## ...or square across the way to the rival.
func muster_line(team: GameManager.Team, rival: GameManager.Team, columns: int, along: float) -> Vector2i:
	var march: Vector2 = march_direction(team, rival)
	var border: Vector2 = Vector2(_center(keeps[team]) + _center(keeps[rival])) * 0.5
	return _across(border - march * columns, march, along)


func march_direction(team: GameManager.Team, rival: GameManager.Team) -> Vector2:
	if team == rival:
		return -home_direction(team)
	return Vector2(_center(keeps[rival]) - _center(keeps[team])).normalized()


const _LINE_HALF_WIDTH: float = 13.0

func _across(at: Vector2, facing: Vector2, along: float) -> Vector2i:
	return Vector2i((at + facing.orthogonal() * lerpf(-_LINE_HALF_WIDTH, _LINE_HALF_WIDTH, along)).round())


func is_road(cell: Vector2i) -> bool:
	return _roads.has(cell)


# ─── Underground ───

## First and last column of the mine in a slot.
func mine_span(slot: int) -> Vector2i:
	var count: int = teams.size()
	var wall: int = _Constants.ROUND_WALL_THICKNESS
	var first: int = grid_x_min + _Constants.ROUND_TUNNEL_WIDTH + wall
	var width: int = (-2 * first + 1 - (count - 1) * wall) / count
	var start: int = first + slot * (width + wall)
	return Vector2i(start, start + width - 1)


## The walls between neighbours: { "teams": [a, b], "columns": [x, ...] }. The
## two outer mines meet in the ring tunnel, which has a plug at each end; the
## plugs are one wall.
func mine_walls() -> Array[Dictionary]:
	var last: int = teams.size() - 1
	var by_slot: Array[int] = []
	by_slot.resize(teams.size())
	for team in teams:
		by_slot[mine_slots[team]] = team
	var out: Array[Dictionary] = []
	for slot in range(last):
		out.append({
			"teams": [by_slot[slot], by_slot[slot + 1]],
			"columns": range(mine_span(slot).y + 1, mine_span(slot + 1).x),
		})
	var wall: int = _Constants.ROUND_WALL_THICKNESS
	out.append({
		"teams": [by_slot[last], by_slot[0]],
		"columns": range(mine_span(0).x - wall, mine_span(0).x) + range(mine_span(last).y + 1, mine_span(last).y + 1 + wall),
	})
	return out


## All mines hold the same rock, so nobody starts on richer ground.
func twin_columns(x: int) -> Array[int]:
	var first: Vector2i = mine_span(0)
	if x < first.x or x > first.y:
		return []
	var out: Array[int] = []
	for slot in range(teams.size()):
		out.append(x + mine_span(slot).x - first.x)
	return out


func wall_distance(x: int) -> int:
	var first: Vector2i = mine_span(0)
	return mini(x - first.x, first.y - x) + 2


func mine_copies() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for team in teams:
		out.append({"team": team, "flip": 1, "shift": mine_span(mine_slots[team]).x - mine_span(0).x})
	return out


func cave_columns() -> Vector2i:
	return mine_span(0) + Vector2i(4, -4)


func shafts_under_entrances() -> bool:
	return false


func lookout(team: GameManager.Team, rival_keep: Vector2, along: float) -> Vector2:
	var way: Vector2 = (rival_keep - Vector2(_center(keeps[team])) * GridWorld.CELL_SIZE).normalized()
	return rival_keep - way * 160.0 + way.orthogonal() * lerpf(-_LINE_HALF_WIDTH, _LINE_HALF_WIDTH, along) * GridWorld.CELL_SIZE


## Only itself: here a barrier takes a chain of segments.
func cells_barred_by_wall(cell: Vector2i) -> Array[Vector2i]:
	return [cell]


func mountains_for(_map_seed: int) -> Dictionary:
	return mountains


func planted_trees() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for kind: String in groves:
		for cells: Array[Vector2i] in groves[kind]:
			out.append_array(cells)
	return out


func surface_gold() -> Array[Vector2i]:
	return gold


func random_surface_cell() -> Vector2i:
	for _attempt in range(50):
		var cell: Vector2i = super()
		if not mountains.has(cell):
			return cell
	return crater


## Open from the start, behind its plugs: down both ends of the board and
## along the bottom, under a layer of rock.
func is_ring_tunnel(cell: Vector2i) -> bool:
	return cell.y >= 1 and cell.y <= last_row and (
		absi(cell.x) > grid_x_max - _Constants.ROUND_TUNNEL_WIDTH
		or cell.y > last_row - _Constants.ROUND_TUNNEL_WIDTH)


# ─── Building it ───

func _build() -> bool:
	_raise_mountains()
	if not _place_keeps() or not _place_mines():
		return false
	_place_crater()
	_draw_roads()
	if not _plant():
		return false
	for slot in range(teams.size() - 1, 0, -1):
		var other: int = _rng.randi_range(0, slot)
		var kept: int = mine_slots[slot]
		mine_slots[slot] = mine_slots[other]
		mine_slots[other] = kept
	return _measure()


func _raise_mountains() -> void:
	var waves: Array[Vector3] = []  # (turns, phase, strength)
	for turns in [2, 3, 5, 8, 13]:
		waves.append(Vector3(turns, _rng.randf() * TAU, 1.0 / sqrt(turns)))
	var total: float = 0.0
	for wave in waves:
		total += wave.z
	_walker.region = Rect2i(grid_x_min, surface_top(), grid_x_max - grid_x_min + 1, surface_rows)
	_walker.default_compute_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	_walker.default_estimate_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	_walker.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_walker.update()
	for y in range(surface_top(), 1):
		for x in range(grid_x_min, grid_x_max + 1):
			var from_middle := Vector2(x - middle.x, y - middle.y)
			var bump: float = 0.0
			for wave in waves:
				bump += sin(from_middle.angle() * wave.x + wave.y) * wave.z
			var edge: float = rim + bump / total * 1.6 * _Constants.ROUND_RIM_WOBBLE
			if y == 0 or from_middle.length() > edge:
				mountains[Vector2i(x, y)] = true
				_walker.set_point_solid(Vector2i(x, y), true)


## The keeps on a circle, turned any way. The walks between them are evened
## out by nudging one keep at a time.
func _place_keeps() -> bool:
	var turn: float = _rng.randf() * TAU
	# Walks run up to 8% longer than the straight line, 5% on average. In a square
	# it is the same for all four sides, so it can be allowed for.
	var longer: float = 1.05
	if teams.size() == 4:
		var side: float = fposmod(turn + PI / 4.0, PI / 2.0)
		side = minf(side, PI / 2.0 - side)
		longer = cos(side) + (sqrt(2.0) - 1.0) * sin(side)
	var radius: float = keep_walk / longer / (2.0 * sin(PI / teams.size()))
	for team in teams:
		var at := Vector2(middle) + Vector2.from_angle(turn + team * TAU / teams.size()) * radius
		keeps.append(Vector2i(at.round()) + Vector2i(0, 3))
	var off: float = _keep_error()
	for _step in range(60):
		if off < 0.5:
			break
		var better := false
		for team in teams:
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var was: Vector2i = keeps[team]
					keeps[team] = was + Vector2i(dx, dy)
					var now: float = _keep_error()
					if now < off - 0.001:
						off = now
						better = true
					else:
						keeps[team] = was
		if not better:
			break
	for team in teams:
		var keep: Rect2i = footprint(keeps[team])
		for y in range(keep.position.y - 1, keep.end.y + 1):
			for x in range(keep.position.x - 1, keep.end.x + 1):
				if _is_blocked(Vector2i(x, y)):
					return false
		_walker.fill_solid_region(keep, true)
	# Cheap to turn down here; the trees are what takes time.
	return _spread(_marches()) <= max_spread


## How far the marches (each keep's gate to each rival's walls) are from the
## length they should have, plus a pull toward an even ring.
func _keep_error() -> float:
	if teams.size() > 3:
		return _square_error()
	var worst: float = 0.0
	for a in teams:
		for b in teams:
			if a != b:
				worst = maxf(worst, absf(_straight(gate_cell(a), _nearest_wall(b, gate_cell(a))) - _march_goal(a, b)))
	for team in teams:
		var out: float = Vector2(_center(keeps[team]) - middle).length()
		worst += maxf(0.0, out - (rim - _Constants.ROUND_RIM_WOBBLE - 6.0))
	return worst


## The same for a square. No single keep can even out all twelve marches, so here
## every one of them counts, not just the worst, and they only have to agree
## with each other: all may come out a little longer or shorter.
func _square_error() -> float:
	var off: Array[float] = []
	var mean: float = 0.0
	for a in teams:
		for b in teams:
			if a != b:
				off.append((_straight(gate_cell(a), _nearest_wall(b, gate_cell(a))) / _march_goal(a, b) - 1.0) * keep_walk)
				mean += off[-1] / 12.0
	var squares: float = 0.0
	for one in off:
		squares += (one - mean) * (one - mean)
	var error: float = sqrt(squares / 12.0) + absf(mean) * 0.1
	for team in teams:
		error += maxf(0.0, Vector2(_center(keeps[team]) - middle).length() - (rim - _Constants.ROUND_RIM_WOBBLE - 6.0))
	return error


## A neighbour's keep is keep_walk away, the one across the crater further.
func _march_goal(a: GameManager.Team, b: GameManager.Team) -> float:
	var apart: float = sin(PI * absi(a - b) / teams.size()) / sin(PI / teams.size())
	return keep_walk * apart - 4.0


func _nearest_wall(team: GameManager.Team, from: Vector2i) -> Vector2i:
	var keep: Rect2i = footprint(keeps[team]).grow(1)
	return from.clamp(keep.position, keep.end - Vector2i.ONE)


## Each mine lies the same walk from its keep and at the same angle to the way
## in, so none is more exposed than the others.
func _place_mines() -> bool:
	var walk: float = _rng.randf_range(_Constants.ROUND_MINE_WALK.x, _Constants.ROUND_MINE_WALK.y)
	var angle: float = deg_to_rad(_rng.randf_range(35.0, 150.0)) * (1.0 if _rng.randf() < 0.5 else -1.0)
	for team in teams:
		var gate: Vector2i = gate_cell(team)
		var want: Vector2 = (-home_direction(team)).rotated(angle)
		var best: Vector2i = _NONE
		var best_cost: float = INF
		var reach: int = ceili(walk) + 8
		for dy in range(-reach, reach + 1):
			for dx in range(-reach, reach + 1):
				var cell: Vector2i = _center(keeps[team]) + Vector2i(dx, dy)
				var cost: float = absf(_straight(gate, cell) - walk) * 3.0 \
					+ absf(want.angle_to(Vector2(dx, dy))) * 4.0
				if cost >= best_cost or not _is_mine_site(cell, team):
					continue
				if absf(_walk(gate, cell) - walk) > walk * 0.015:
					continue
				best = cell
				best_cost = cost
		if best == _NONE:
			return false
		mines.append(best)
	return true


func _is_mine_site(cell: Vector2i, team: GameManager.Team) -> bool:
	if footprint(keeps[team]).grow(2).has_point(cell):
		return false
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			if _is_blocked(cell + Vector2i(dx, dy)):
				return false
	return true


## Keep clear of trees: the straight ways between the keeps, into the crater,
## and to the mines. The ways into the crater and to the mines are trodden.
var _lanes: Dictionary = {}

func _draw_roads() -> void:
	for a in teams:
		for b in teams:
			if a < b:
				_lane(gate_cell(a), gate_cell(b), 2, false)
		_lane(gate_cell(a), crater, 2, true)
		_lane(gate_cell(a), mines[a], 1, true)
		for cell in _cells(footprint(keeps[a]).grow(3)):
			_lanes[cell] = true
		for cell in _cells(Rect2i(mines[a], Vector2i.ONE).grow(3)):
			_lanes[cell] = true
	_look_home()


## The camera starts between the first side's keep and its mine.
func _look_home() -> void:
	var focus: Vector2 = (Vector2(_center(keeps[0])) + Vector2(mines[0])) * 0.5 + Vector2(0.5, 0.5)
	camera_start = focus * 32.0


func _lane(from: Vector2i, to: Vector2i, margin: int, trodden: bool) -> void:
	for cell in _walker.get_id_path(from, to):
		for near in _cells(Rect2i(cell, Vector2i.ONE).grow(margin)):
			_lanes[near] = true
		if trodden:
			_roads[cell] = true


func _cells(rect: Rect2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			out.append(Vector2i(x, y))
	return out


func _plant() -> bool:
	var bend_a: float = _rng.randf() * TAU
	var bend_b: float = _rng.randf() * TAU
	for team in teams:
		if not _plant_home(team, bend_a, bend_b):
			return false
	for team in teams:
		if not _plant_border(team, bend_b, bend_a):
			return false
	for team in teams:
		if not _plant_crater(team):
			return false
	_scatter_gold()
	return true


## The home grove goes wherever its nearest tree is the right walk away,
## preferably on the far side of the keep from the mine.
func _plant_home(team: GameManager.Team, bend_a: float, bend_b: float) -> bool:
	var center: Vector2i = _center(keeps[team])
	var away := Vector2(center - mines[team])
	var sites: Array = []
	for dy in range(-14, 15):
		for dx in range(-14, 15):
			var offset := Vector2(dx, dy)
			# The nearest tree stands about two cells in front of the middle.
			var ahead: float = _straight(gate_cell(team), center + Vector2i(dx, dy)) - 2.0
			if offset.length() >= 8.0 and absf(ahead - _Constants.ROUND_GROVE_WALK) < 2.0:
				sites.append([absf(away.angle_to(offset)) + absf(offset.length() - 11.0) * 0.1, center + Vector2i(dx, dy)])
	sites.sort()
	for site: Array in sites:
		var cells: Array[Vector2i] = _grove(site[1], _Constants.ROUND_HOME_TREES, bend_a, bend_b)
		if cells.is_empty() or absf(_walk_to_trees(gate_cell(team), cells) - _Constants.ROUND_GROVE_WALK) > 0.15:
			continue
		_take(cells)
		groves.home.append(cells)
		return true
	return false


## The forest between the next two keeps around the ring, out toward the mountains, as
## far from one as from the other.
func _plant_border(team: GameManager.Team, bend_a: float, bend_b: float) -> bool:
	var a: GameManager.Team = teams[(team + 1) % teams.size()]
	var b: GameManager.Team = teams[(team + 2) % teams.size()]
	var out: Vector2 = (home_direction(a) + home_direction(b)).normalized()
	var best: Array[Vector2i] = []
	var best_gap: float = 3.0
	for along: int in [0, -2, 2, -4, 4, -6, 6]:
		for short: int in [13, 16, 10]:
			var site := Vector2i((Vector2(middle) + out * (rim - short) + out.orthogonal() * along).round())
			var cells: Array[Vector2i] = _grove(site, _Constants.ROUND_BORDER_TREES, bend_a, bend_b)
			if cells.is_empty():
				continue
			var gap: float = absf(_walk_to_trees(gate_cell(a), cells) - _walk_to_trees(gate_cell(b), cells))
			if gap < best_gap:
				best_gap = gap
				best = cells
		if best_gap < 1.0:
			break
	if best.is_empty():
		return false
	_take(best)
	groves.border.append(best)
	return true


func _place_crater() -> void:
	var best: float = INF
	for dy in range(-10, 11):
		for dx in range(-10, 11):
			var cell: Vector2i = middle + Vector2i(dx, dy)
			var uneven: float = _spread(_straight_walks([cell])) + Vector2(dx, dy).length() * 0.0005
			if uneven < best:
				best = uneven
				crater = cell


## Per side, the average walk over open ground to some cells.
func _straight_walks(cells: Array[Vector2i]) -> Array[float]:
	var out: Array[float] = []
	for team in teams:
		var sum: float = 0.0
		for cell in cells:
			sum += _straight(gate_cell(team), cell)
		out.append(sum / cells.size())
	return out


## A few single trees on the crater's edge, either side of the road in.
func _plant_crater(team: GameManager.Team) -> bool:
	var cells: Array[Vector2i] = []
	for _try in range(200):
		if cells.size() == _Constants.ROUND_CRATER_TREES:
			break
		var side: float = 1.0 if cells.size() % 2 == 0 else -1.0
		var angle: float = home_direction(team).angle() + side * deg_to_rad(_rng.randf_range(18.0, 56.0))
		var cell := Vector2i((Vector2(crater) + Vector2.from_angle(angle) * _rng.randf_range(
			_Constants.ROUND_CRATER_RADIUS + 1.0, _Constants.ROUND_CRATER_RADIUS + 7.0)).round())
		if not _lanes.has(cell) and not _walker.is_point_solid(cell):
			cells.append(cell)
			_take([cell])
	groves.crater.append(cells)
	return cells.size() == _Constants.ROUND_CRATER_TREES


## The same rocks turned towards each keep.
func _scatter_gold() -> void:
	for i in range(_Constants.ROUND_CRATER_GOLD):
		var reach: float = _rng.randf_range(2.0, _Constants.ROUND_CRATER_RADIUS - 1.0)
		var turn: float = _rng.randf_range(-1.0, 1.0) * PI / teams.size()
		for team in teams:
			var spot := Vector2i((Vector2(crater) + home_direction(team).rotated(turn) * reach).round())
			while spot in gold:
				spot += Vector2i(Vector2(spot - crater).normalized().round())
			gold.append(spot)


func _take(cells: Array[Vector2i]) -> void:
	for cell in cells:
		_walker.set_point_solid(cell, true)
		# The next grove keeps its distance.
		for near in _cells(Rect2i(cell, Vector2i.ONE).grow(2)):
			_lanes[near] = true


## The `count` cells of a rounded, slightly lobed blob, center first; [] when
## the ground there is too cramped.
func _grove(site: Vector2i, count: int, bend_a: float, bend_b: float) -> Array[Vector2i]:
	var ranked: Array = []
	var radius: float = sqrt(count / PI)
	var span: int = ceili(radius * 1.6)
	for dy in range(-span, span + 1):
		for dx in range(-span, span + 1):
			var cell: Vector2i = site + Vector2i(dx, dy)
			if _lanes.has(cell) or not _is_open_around(cell):
				continue
			var angle: float = Vector2(dx, dy).angle()
			var lobe: float = 1.0 + 0.2 * sin(2.0 * angle + bend_a) + 0.12 * sin(3.0 * angle + bend_b)
			var d: float = Vector2(dx, dy).length() / lobe
			if d <= radius * 1.3:
				ranked.append([d, cell])
	var cells: Array[Vector2i] = []
	if ranked.size() < count:
		return cells
	ranked.sort()
	for i in range(count):
		cells.append(ranked[i][1])
	return cells


## One open cell all around keeps a path between a grove and the mountains.
func _is_open_around(cell: Vector2i) -> bool:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if _is_blocked(cell + Vector2i(dx, dy)):
				return false
	return true


# ─── Measuring ───

func _is_blocked(cell: Vector2i) -> bool:
	return not _walker.is_in_boundsv(cell) or _walker.is_point_solid(cell)


func _measure() -> bool:
	for rock in gold:  # in the way of a march across the crater
		_walker.set_point_solid(rock, true)
	var marches: Array[float] = _marches()
	var to_mine: Array[float] = []
	var to_trees: Array[float] = []
	for a in teams:
		to_mine.append(_walk(gate_cell(a), mines[a]))
		to_trees.append(_walk_to_trees(gate_cell(a), groves.home[a]))
	for walks: Array[float] in [marches, to_mine, to_trees]:
		if walks.max() == INF:
			return false
	spread = {"keeps": _spread(marches), "mines": _spread(to_mine), "trees": _spread(to_trees),
		"gold": _spread(_straight_walks(gold))}
	return true


## Every keep's gate to every rival's walls. Marches across the crater count
## as if they were to a neighbour, so all of them can be compared.
func _marches() -> Array[float]:
	var out: Array[float] = []
	for a in teams:
		for b in teams:
			if a != b:
				out.append(_walk(gate_cell(a), _nearest_wall(b, gate_cell(a))) * (keep_walk - 4.0) / _march_goal(a, b))
	return out


static func _spread(walks: Array[float]) -> float:
	return walks.max() / walks.min() - 1.0


## Length in cells of the path a unit takes (INF: there is none).
func _walk(from: Vector2i, to: Vector2i) -> float:
	var path: PackedVector2Array = _walker.get_point_path(from, to)
	if path.is_empty():
		return INF
	var length: float = 0.0
	for i in range(1, path.size()):
		length += path[i].distance_to(path[i - 1])
	return length


func _walk_to_trees(from: Vector2i, cells: Array[Vector2i]) -> float:
	# The few nearest as the crow flies are enough to find the nearest on foot.
	var ranked: Array = cells.map(func(cell: Vector2i) -> Array: return [_straight(from, cell), cell])
	ranked.sort()
	var best: float = INF
	for i in range(mini(3, ranked.size())):
		for side in _ORTHO:
			var cell: Vector2i = ranked[i][1] + side
			if cell in cells or _is_blocked(cell):
				continue
			best = minf(best, _walk(from, cell))
	return best


## The walk over open ground, without looking for a path.
static func _straight(a: Vector2i, b: Vector2i) -> float:
	var d: Vector2i = (b - a).abs()
	return maxi(d.x, d.y) + (sqrt(2.0) - 1.0) * mini(d.x, d.y)


static func _center(keep: Vector2i) -> Vector2i:
	return keep - Vector2i(0, 3)


## The cells a keep stands on.
static func footprint(keep: Vector2i) -> Rect2i:
	return Rect2i(keep.x - 3, keep.y - 5, 6, 5)


## Where units leave the keep and miners hand in their gold.
func gate_cell(team: GameManager.Team) -> Vector2i:
	return keeps[team] + Vector2i(3 if gate_direction(team) > 0 else -4, -3)


# ─── Online ───

## The same map with its places handed to other sides: the place of side `i`
## goes to side `to[i]`. Ground, rock and trees stay exactly where they are.
## Guests use it to see themselves as PLAYER, the host to seat allies together.
func reseated(to: Array[int]) -> RoundMap:
	var map := RoundMap.new(teams.size())
	map.keeps.resize(teams.size())
	map.mines.resize(teams.size())
	for side in range(teams.size()):
		map.keeps[to[side]] = keeps[side]
		map.mines[to[side]] = mines[side]
		map.mine_slots[to[side]] = mine_slots[side]
	map.mountains = mountains
	map.groves = groves
	map.crater = crater
	map.gold = gold
	map.spread = spread
	map._roads = _roads
	map._look_home()
	return map


## Everything needed to rebuild this map elsewhere. It travels as data because
## the layout is searched with sines and square roots, which two kinds of
## machine need not round alike; the rock inside the mines is whole numbers
## from the seed and is the same everywhere.
func to_data() -> Dictionary:
	var places := PackedInt32Array()
	for side in range(teams.size()):
		places.append_array([keeps[side].x, keeps[side].y, mines[side].x, mines[side].y, mine_slots[side]])
	var trees: Array[Vector2i] = planted_trees()
	return {"sides": teams.size(), "places": places, "crater": crater, "gold": _pack(gold),
		"trees": _pack(trees), "mountains": _pack(mountains.keys()), "roads": _pack(_roads.keys())}


## null when the data is not a map.
static func from_data(data: Dictionary) -> RoundMap:
	var count: Variant = data.get("sides")
	var places: Variant = data.get("places")
	if not count is int or not _Constants.ROUND_BOARDS.has(count) or not places is PackedInt32Array \
			or places.size() != count * 5 or not data.get("crater") is Vector2i:
		return null
	for key: String in ["gold", "trees", "mountains", "roads"]:
		if not data.get(key) is PackedInt32Array:
			return null
	var map := RoundMap.new(count)
	for side in range(count):
		map.keeps.append(Vector2i(places[side * 5], places[side * 5 + 1]))
		map.mines.append(Vector2i(places[side * 5 + 2], places[side * 5 + 3]))
		map.mine_slots[side] = clampi(places[side * 5 + 4], 0, count - 1)
	map.crater = data.crater
	map.gold = _unpack(data.gold)
	map.groves = {"home": [_unpack(data.trees)]}
	for cell in _unpack(data.mountains):
		map.mountains[cell] = true
	for cell in _unpack(data.roads):
		map._roads[cell] = true
	map._look_home()
	return map


static func _pack(cells: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell: Vector2i in cells:
		out.append((cell.x + 32768) << 16 | (cell.y + 32768))
	return out


static func _unpack(cells: PackedInt32Array) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for cell in cells:
		out.append(Vector2i(((cell >> 16) & 0xFFFF) - 32768, (cell & 0xFFFF) - 32768))
	return out
