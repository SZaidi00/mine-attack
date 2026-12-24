class_name GridForest
extends RefCounted

## The surface forests: which cells hold a tree, how much wood is left in
## each, and which ones are on fire. Trees block ground units (dragons and
## pigeons pass over them) and are finite: a felled tree leaves a stump and
## opens its cell. They grow back in endless mode and around Wild camps.
##
## Generation is seeded from the map seed on its own RNG stream, so the ore
## and mountains of a seed are untouched. Both sides always get exactly the
## same number of trees, the front road stays open, and no grove ever closes
## off a piece of the map.

signal tree_felled(cell: Vector2i)
signal tree_ignited(cell: Vector2i)
signal tree_regrown(cell: Vector2i)

const _Constants = preload("res://scripts/autoload/constants.gd")
const _ORTHO: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
const NO_CELL := Vector2i(-9999, -9999)
## Bands shorter than this (the legacy 1-row board) have no forests.
const MIN_ROWS: int = 12
## Open cells kept between two groves, around the keep and around a mine.
const _GROVE_GAP: int = 3
const _KEEP_GAP: int = 4
const _MINE_GAP: int = 4
const _SITE_ATTEMPTS: int = 60
const _REGROW_TICK_SEC: float = 1.0

var grid: GridWorld
## Vector2i -> wood left (int).
var trees: Dictionary = {}
## Vector2i -> { "age": float, "gen": int, "spread": bool }.
var burning: Dictionary = {}
## Felled cells: Vector2i -> seconds it has been growing back.
var stumps: Dictionary = {}
var _regrow_clock: float = 0.0
## Fire spread rolls (random per match, like weather).
var _fire_rng := RandomNumberGenerator.new()

# Generation scratch: cells no tree may take, and the solid cells of the keeps.
var _reserved: Dictionary = {}
var _keep_cells: Dictionary = {}


func _init(g: GridWorld) -> void:
	grid = g


# ─── Queries ───

func has_tree(cell: Vector2i) -> bool:
	return trees.has(cell)


func wood_at(cell: Vector2i) -> int:
	return trees.get(cell, 0)


func is_burning(cell: Vector2i) -> bool:
	return burning.has(cell)


func can_chop(cell: Vector2i) -> bool:
	return trees.has(cell) and not burning.has(cell)


## Wood left on a side's own ground.
func wood_on_side(team: GameManager.Team) -> int:
	var total: int = 0
	for cell: Vector2i in trees:
		if GridWorld.layout.ground_owner(cell) == team:
			total += int(trees[cell])
	return total


func trees_in_range(center: Vector2i, radius: int) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	for y in range(center.y - radius, center.y + radius + 1):
		for x in range(center.x - radius, center.x + radius + 1):
			var cell := Vector2i(x, y)
			if trees.has(cell) and in_range(center, cell, radius):
				found.append(cell)
	return found


static func in_range(center: Vector2i, cell: Vector2i, radius: int) -> bool:
	return Vector2(cell - center).length() <= radius + 0.5


## The tree under a world point, or the closest one within `slack` pixels
## (crowns are wider than their cell, so clicks land beside the trunk).
func tree_at(world_pos: Vector2, slack: float = 20.0) -> Vector2i:
	var here: Vector2i = grid.world_to_grid(world_pos)
	if trees.has(here):
		return here
	var best: Vector2i = NO_CELL
	var best_d: float = slack + GridWorld.CELL_SIZE * 0.5
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var cell := here + Vector2i(dx, dy)
			if trees.has(cell):
				var d: float = grid.grid_to_world(cell).distance_to(world_pos)
				if d < best_d:
					best_d = d
					best = cell
	return best


## True when a unit can stand beside the tree (inner trees of a grove open up
## as the outer ones fall).
func is_exposed(cell: Vector2i) -> bool:
	for dir in _ORTHO:
		if grid.is_walkable(cell + dir):
			return true
	return false


## True when enough unburnt trees stand around a cell to hide in.
func gives_cover(cell: Vector2i) -> bool:
	if not grid.is_walkable(cell):
		return false
	var count: int = 0
	for near in trees_in_range(cell, _Constants.AMBUSH_COVER_CELLS):
		if not burning.has(near):
			count += 1
	return count >= _Constants.AMBUSH_COVER_TREES


# ─── Changes ───

## Take up to `amount` wood from a tree. Returns the wood gained.
func chop(cell: Vector2i, amount: int) -> int:
	if not can_chop(cell):
		return 0
	var taken: int = mini(amount, trees[cell])
	trees[cell] -= taken
	if trees[cell] <= 0:
		_fell(cell)
	return taken


## Dragon fire: light every tree within radius pixels of a point. Returns how
## many caught fire.
func ignite_at(world_pos: Vector2, radius: float) -> int:
	var reach: float = maxf(radius, _Constants.FOREST_MIN_IGNITE_RADIUS)
	var cells: int = ceili(reach / GridWorld.CELL_SIZE)
	var center: Vector2i = grid.world_to_grid(world_pos)
	var lit: int = 0
	for dy in range(-cells, cells + 1):
		for dx in range(-cells, cells + 1):
			var cell := center + Vector2i(dx, dy)
			if trees.has(cell) and grid.grid_to_world(cell).distance_to(world_pos) <= reach and ignite(cell):
				lit += 1
	return lit


func ignite(cell: Vector2i, generation: int = 0) -> bool:
	if not can_chop(cell):
		return false
	burning[cell] = {"age": 0.0, "gen": generation, "spread": false}
	tree_ignited.emit(cell)
	return true


func process(delta: float) -> void:
	if not burning.is_empty():
		_process_fire(delta)
	if not stumps.is_empty():
		_regrow_clock += delta
		if _regrow_clock >= _REGROW_TICK_SEC:
			_process_regrowth(_regrow_clock)
			_regrow_clock = 0.0


func _process_fire(delta: float) -> void:
	for cell: Vector2i in burning.keys():
		var fire: Dictionary = burning[cell]
		fire.age += delta
		if not fire.spread and fire.age >= _Constants.FOREST_SPREAD_AT:
			fire.spread = true
			if fire.gen < _Constants.FOREST_SPREAD_GENERATIONS:
				for dir in _ORTHO:
					if _fire_rng.randf() < _Constants.FOREST_SPREAD_CHANCE:
						ignite(cell + dir, fire.gen + 1)
		if fire.age >= _Constants.FOREST_BURN_TIME:
			burning.erase(cell)
			trees[cell] = floori(trees[cell] * (1.0 - _Constants.FOREST_BURN_LOSS))
			if trees[cell] < _Constants.FOREST_BURN_FELL_BELOW:
				_fell(cell)


func _process_regrowth(delta: float) -> void:
	var planters: Array[LumberCamp] = _replanting_camps()
	if planters.is_empty() and not GameManager.endless_mode:
		return
	for cell: Vector2i in stumps.keys():
		var tended: bool = planters.any(func(camp: LumberCamp) -> bool: return camp.reaches(cell))
		if not tended and not GameManager.endless_mode:
			continue
		stumps[cell] += delta
		var needed: float = _Constants.CAMP_REPLANT_SEC if tended else _Constants.FOREST_REGROW_SEC
		if stumps[cell] < needed or not _is_cell_clear(cell):
			continue
		stumps.erase(cell)
		_plant(cell)
		tree_regrown.emit(cell)


func _replanting_camps() -> Array[LumberCamp]:
	var out: Array[LumberCamp] = []
	if grid.is_inside_tree():
		for camp: LumberCamp in grid.get_tree().get_nodes_in_group("lumber_camps"):
			var faction: FactionData = FactionManager.get_faction(camp.team)
			if faction != null and faction.camps_replant and camp.is_built():
				out.append(camp)
	return out


## Nothing standing on the cell or right beside it (a tree must not grow
## through a tower or trap a unit).
func _is_cell_clear(cell: Vector2i) -> bool:
	if not grid.is_walkable(cell) or not grid.is_inside_tree():
		return false
	var center: Vector2 = grid.grid_to_world(cell)
	for group: StringName in Structure.PLACEABLE_GROUPS + [&"units"]:
		for node: Node2D in grid.get_tree().get_nodes_in_group(group):
			if node.global_position.distance_to(center) < GridWorld.CELL_SIZE * 1.5:
				return false
	return true


## New trees around a spot (a fallen Treant). Each needs open ground on all
## sides, so none can close a path. Returns how many took root.
func sprout_around(center: Vector2i, count: int) -> int:
	var spots: Array[Vector2i] = []
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			spots.append(center + Vector2i(dx, dy))
	spots.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return (a - center).length_squared() < (b - center).length_squared())
	var grown: int = 0
	for cell in spots:
		if grown >= count:
			break
		if cell.y > -_Constants.FOREST_OPEN_FRONT_ROWS or not _ring_is_open(cell) or not _is_cell_clear(cell):
			continue
		stumps.erase(cell)
		_plant(cell)
		tree_regrown.emit(cell)
		grown += 1
	return grown


func _ring_is_open(cell: Vector2i) -> bool:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if not _is_open(cell + Vector2i(dx, dy)):
				return false
	return true


func _plant(cell: Vector2i) -> void:
	trees[cell] = _Constants.FOREST_TREE_WOOD
	grid._astar.set_point_solid(cell, true)


func _fell(cell: Vector2i) -> void:
	trees.erase(cell)
	burning.erase(cell)
	stumps[cell] = 0.0
	# A placed wall keeps its whole column sealed.
	if not grid._wall_sealed_cells.has(cell):
		grid._astar.set_point_solid(cell, false)
	tree_felled.emit(cell)


# ─── Generation ───

## Runs once per match, after the A* grid exists. The layout defaults to the
## live match's (tests pass their own).
func generate(layout: MapDefinition = null) -> void:
	for cell: Vector2i in trees.keys():
		_unplant(cell)
	burning.clear()
	stumps.clear()
	_fire_rng.randomize()
	if GridWorld.SURFACE_ROWS < MIN_ROWS:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = grid.map_seed * 7919 + 13
	if layout == null:
		layout = grid._map_gen._layout()
	var planted: Array[Vector2i] = layout.planted_trees()
	for cell in planted:
		_plant(cell)
	if not planted.is_empty():
		return
	_reserve(layout)
	var sides: Array = [
		{"side": -1, "keep": layout.player_building_cell, "cells": []},
		{"side": 1, "keep": layout.enemy_building_cell, "cells": []},
	]
	for grove: Dictionary in _Constants.FOREST_GROVES:
		for entry: Dictionary in sides:
			(entry.cells as Array).append_array(_grow_grove(rng, grove, entry.side, entry.keep))
	# A side that could not fit everything sets the total for both.
	var count: int = mini(sides[0].cells.size(), sides[1].cells.size())
	for entry: Dictionary in sides:
		while entry.cells.size() > count:
			_unplant(entry.cells.pop_back())
	_reserved.clear()
	_keep_cells.clear()


func _reserve(layout: MapDefinition) -> void:
	_reserved.clear()
	_keep_cells.clear()
	for pair: Array in [[layout.player_building_cell, layout.player_mine_cell],
			[layout.enemy_building_cell, layout.enemy_mine_cell]]:
		var base: Vector2i = pair[0]
		var mine: Vector2i = pair[1]
		var keep := Rect2i(base.x - 3, base.y - 5, 6, 5)
		_mark(_keep_cells, keep)
		_mark(_reserved, keep.grow(_KEEP_GAP))
		_mark(_reserved, Rect2i(mine, Vector2i.ONE).grow(_MINE_GAP))
		# The miners' walk between the shaft and the keep stays a straight one.
		var from := Vector2(mine)
		var to := Vector2(base.x, base.y - 2)
		var steps: int = maxi(1, ceili(from.distance_to(to)))
		for i in range(steps + 1):
			_mark(_reserved, Rect2i(Vector2i(from.lerp(to, float(i) / steps).round()), Vector2i.ONE).grow(1))
	for road: Rect2i in layout.surface_roads:
		_mark(_reserved, road.grow(1))


func _mark(into: Dictionary, rect: Rect2i) -> void:
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			into[Vector2i(x, y)] = true


## Plants one grove and returns its cells, center first ([] when no site on
## this side can hold it).
func _grow_grove(rng: RandomNumberGenerator, grove: Dictionary, side: int, keep: Vector2i) -> Array[Vector2i]:
	for _attempt in range(_SITE_ATTEMPTS):
		var cells: Array[Vector2i] = _shape_grove(rng, _roll_site(rng, grove.id, side, keep), grove.trees, side)
		if _try_plant(cells):
			return cells
	# Crowded half: try every other cell of it before giving up.
	var sites: Array[Vector2i] = []
	for y in range(GridWorld.SURFACE_TOP, -_Constants.FOREST_OPEN_FRONT_ROWS + 1, 2):
		for x in range(8, GridWorld.X_MAX + 1, 2):
			sites.append(Vector2i(x * side, y))
	while not sites.is_empty():
		var index: int = rng.randi_range(0, sites.size() - 1)
		var cells: Array[Vector2i] = _shape_grove(rng, sites[index], grove.trees, side)
		if _try_plant(cells):
			return cells
		sites.remove_at(index)
	return []


func _roll_site(rng: RandomNumberGenerator, id: String, side: int, keep: Vector2i) -> Vector2i:
	var back: int = GridWorld.SURFACE_TOP + 4
	var front: int = -_Constants.FOREST_OPEN_FRONT_ROWS - 2
	match id:
		"home":
			var at := Vector2(keep.x, keep.y - 3) + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(9.0, 12.0)
			return Vector2i(at.round())
		"side":
			return Vector2i(side * rng.randi_range(26, GridWorld.X_MAX - 8), rng.randi_range(back, front))
		_:
			return Vector2i(side * rng.randi_range(9, 24), rng.randi_range(back, front))


## The `count` cells of a rounded, slightly lobed blob around a site, center
## first; [] when the site is too cramped to hold them close together.
func _shape_grove(rng: RandomNumberGenerator, site: Vector2i, count: int, side: int) -> Array[Vector2i]:
	var phase_a: float = rng.randf() * TAU
	var phase_b: float = rng.randf() * TAU
	if not _can_plant(site, side):
		return []
	var radius: float = sqrt(count / PI)
	var span: int = ceili(radius * 1.8)
	var ranked: Array = []
	for dy in range(-span, span + 1):
		for dx in range(-span, span + 1):
			var offset := Vector2(dx, dy * 1.15)
			var angle: float = offset.angle()
			var lobe: float = 1.0 + 0.2 * sin(2.0 * angle + phase_a) + 0.12 * sin(3.0 * angle + phase_b)
			var d: float = offset.length() / lobe
			if d <= radius * 1.35 and _can_plant(site + Vector2i(dx, dy), side):
				ranked.append([d, site + Vector2i(dx, dy)])
	if ranked.size() < count:
		return []
	ranked.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var cells: Array[Vector2i] = []
	for i in range(count):
		cells.append(ranked[i][1])
	return cells


func _can_plant(cell: Vector2i, side: int) -> bool:
	if signi(cell.x) != side or absi(cell.x) < 4 or cell.y > -_Constants.FOREST_OPEN_FRONT_ROWS \
			or _reserved.has(cell) or not _is_open(cell):
		return false
	# One open cell all around keeps a path between a grove and the mountains.
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var near := cell + Vector2i(dx, dy)
			if near.y < GridWorld.SURFACE_TOP or not _is_open(near):
				return false
	for dy in range(-_GROVE_GAP, _GROVE_GAP + 1):
		for dx in range(-_GROVE_GAP, _GROVE_GAP + 1):
			if trees.has(cell + Vector2i(dx, dy)):
				return false
	return true


func _is_open(cell: Vector2i) -> bool:
	return grid.is_walkable(cell) and grid.is_surface_row(cell.y) and not _keep_cells.has(cell)


## Plants the cells unless they would cut any open ground off from the rest.
func _try_plant(cells: Array[Vector2i]) -> bool:
	if cells.is_empty():
		return false
	var before: int = _count_reachable()
	for cell in cells:
		_plant(cell)
	if _count_reachable() == before - cells.size():
		return true
	for cell in cells:
		_unplant(cell)
	return false


func _unplant(cell: Vector2i) -> void:
	trees.erase(cell)
	grid._astar.set_point_solid(cell, false)


## Open surface cells connected to the middle of the front road.
func _count_reachable() -> int:
	var start := Vector2i(0, GridWorld.Y_MIN)
	var seen: Dictionary = {start: true}
	var frontier: Array[Vector2i] = [start]
	while not frontier.is_empty():
		var cell: Vector2i = frontier.pop_back()
		for dir in _ORTHO:
			var next := cell + dir
			if not seen.has(next) and _is_open(next):
				seen[next] = true
				frontier.append(next)
	return seen.size()
