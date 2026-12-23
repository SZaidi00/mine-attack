class_name GridCaves
extends RefCounted

## Treasure caves: a few natural caverns per side, mirrored so both teams get
## the same layout, placed from the map seed. Until a tunnel breaks in, a cave
## is ordinary rock (its interior is plain DIRT), so fog, terrain relief and
## the minimap can never leak it. Mining any interior cell, or any cell next
## to one, opens the cave: the interior hollows out and its treasure cells
## (high-value ORE flagged Cell.treasure) are revealed to the team that broke
## in, so that team's miners and AI treat them as discovered gold. Shallow
## caves hold caches; deep caves (GEM_MIN_LAYER+) hold gem veins that need
## the deep-layer miner level like any other tile there.

enum Treasure { NONE, CACHE, GEM }

var grid: GridWorld
## One Dictionary per cave: id, team (owning side), center, layer, kind
## (Treasure), cells (interior, Array[Vector2i]), treasure (Array[Vector2i]),
## opened (bool), opened_by (team or -1).
var caves: Array[Dictionary] = []
var _cave_of: Dictionary = {}  # sealed interior Vector2i -> cave id
var _opened_cells: Dictionary = {}  # opened interior + treasure -> cave id
var _rng := RandomNumberGenerator.new()


func _init(g: GridWorld) -> void:
	grid = g


## Carves the (still sealed) caves into the freshly generated map. Uses its
## own RNG seeded from the map seed so the ore layout stream is untouched.
func generate(player_mine_x: int, enemy_mine_x: int = 0x7fffffff) -> void:
	# Caves are mirrored, so the enemy shaft's clearance is checked on the
	# player side at its mirrored column (random layouts put the two shafts at
	# different distances from midfield).
	var mirrored_enemy_x: int = -enemy_mine_x if enemy_mine_x != 0x7fffffff else player_mine_x
	caves.clear()
	_cave_of.clear()
	_opened_cells.clear()
	_rng.seed = grid.map_seed * 7919 + 101
	var count: int = _rng.randi_range(Constants.CAVE_COUNT_MIN, Constants.CAVE_COUNT_MAX)
	var bands: Array = [Constants.CAVE_BAND_SHALLOW, Constants.CAVE_BAND_DEEP]
	if count >= 3:
		bands.insert(1, Constants.CAVE_BAND_MID)
	# The wide valley has room for a second deep cave per side.
	if count >= 4:
		bands.append(Constants.CAVE_BAND_DEEP)
	var placed: Array[Vector2i] = []
	for band: Vector2i in bands:
		var shape := _pick_cave(band, player_mine_x, mirrored_enemy_x, placed)
		if shape.is_empty():
			continue
		placed.append(shape.center)
		_add_cave(shape, GameManager.Team.PLAYER, 1)
		_add_cave(shape, GameManager.Team.ENEMY, -1)


## Picks one cave shape on the player side (x < 0) inside the depth band.
func _pick_cave(band: Vector2i, mine_x: int, mirrored_enemy_x: int, placed: Array[Vector2i]) -> Dictionary:
	var y_lo: int = maxi(band.x, 2)
	var y_hi: int = mini(band.y, grid.Y_MAX - 2)
	if y_hi < y_lo:
		return {}
	for _attempt in range(40):
		var rx: int = _rng.randi_range(2, 3)
		var cy: int = _rng.randi_range(y_lo, y_hi)
		var x_lo: int = grid.X_MIN + rx + 2
		var x_hi: int = -Constants.CAVE_WALL_CLEARANCE - rx
		if x_hi < x_lo:
			return {}
		var cx: int = _rng.randi_range(x_lo, x_hi)
		# Keep the crew's starting patch under the shaft plain rock.
		if cy <= Constants.CAVE_SHAFT_CLEAR_DEPTH and (absi(cx - mine_x) <= Constants.CAVE_SHAFT_CLEARANCE + rx
				or absi(cx - mirrored_enemy_x) <= Constants.CAVE_SHAFT_CLEARANCE + rx):
			continue
		var clash := false
		for other in placed:
			if absi(other.x - cx) < 9 and absi(other.y - cy) < 5:
				clash = true
				break
		if clash:
			continue
		var cells: Array[Vector2i] = []
		for dy in range(-1, 2):
			for dx in range(-rx, rx + 1):
				var nx := float(dx) / (float(rx) + 0.5)
				var ny := float(dy) / 1.5
				if nx * nx + ny * ny <= 1.0:
					cells.append(Vector2i(cx + dx, cy + dy))
		return {"center": Vector2i(cx, cy), "cells": cells, "rx": rx}
	return {}


## Writes one cave into the grid, mirrored by `dir` (1 = player side as
## picked, -1 = the enemy side's mirror image).
func _add_cave(shape: Dictionary, team: int, dir: int) -> void:
	var id: int = caves.size()
	var center: Vector2i = shape.center
	center.x *= dir
	var layer: int = (center.y - 1) / Constants.ROWS_PER_LAYER + 1
	var kind: int = Treasure.GEM if layer >= Constants.CAVE_GEM_MIN_LAYER else Treasure.CACHE
	var interior: Array[Vector2i] = []
	var floor_cells: Array[Vector2i] = []
	for p: Vector2i in shape.cells:
		var pos := Vector2i(p.x * dir, p.y)
		var cell: GridWorld.Cell = grid._cells.get(pos)
		if cell == null or cell.is_wall:
			continue
		var cell_layer: int = (pos.y - 1) / Constants.ROWS_PER_LAYER + 1
		var ml: int = grid._map_gen._layer_miner_level(cell_layer)
		var hp: int = Constants.LAYER_TILE_HP[cell_layer]
		grid._cells[pos] = GridWorld.Cell.new(GridWorld.CellType.DIRT, cell_layer, ml, hp, 0)
		interior.append(pos)
		_cave_of[pos] = id
		if pos.y == center.y + 1:
			floor_cells.append(pos)
	# Treasure sits on the cave floor, nearest the middle first (the mirror
	# keeps both sides identical because the order only depends on |dx|).
	floor_cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return absi(a.x - center.x) < absi(b.x - center.x) \
			or (absi(a.x - center.x) == absi(b.x - center.x) and a.x * dir < b.x * dir))
	var want: int = 2 + int(shape.rx >= 3)
	var treasure: Array[Vector2i] = []
	for pos in floor_cells.slice(0, mini(want, floor_cells.size())):
		var cell: GridWorld.Cell = grid._cells[pos]
		var mult: float = Constants.CAVE_GEM_COIN_MULT if kind == Treasure.GEM else Constants.CAVE_CACHE_COIN_MULT
		var coin: int = roundi(Constants.LAYER_COIN_RANGES[cell.layer].y * mult)
		var hp: int = roundi(Constants.LAYER_TILE_HP[cell.layer] * Constants.CAVE_TREASURE_HP_MULT)
		var ore := GridWorld.Cell.new(GridWorld.CellType.ORE, cell.layer, cell.miner_level_required, hp, coin)
		ore.treasure = kind
		grid._cells[pos] = ore
		treasure.append(pos)
		interior.erase(pos)
		_cave_of.erase(pos)
	caves.append({
		"id": id, "team": team, "center": center, "layer": layer, "kind": kind,
		"cells": interior, "treasure": treasure, "opened": false, "opened_by": -1,
	})


## GridWorld.cell_mined handler: a dig into or beside a sealed cave opens it.
func on_cell_mined(pos: Vector2i) -> void:
	if caves.is_empty():
		return
	var id: int = _cave_of.get(pos, -1)
	if id < 0:
		for off in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			id = _cave_of.get(pos + off, -1)
			if id >= 0 and not caves[id].opened:
				break
			id = -1
	if id < 0 or caves[id].opened:
		return
	open_cave(id, _breaker_team(pos, caves[id].team))


## Hollows cave `id` and reveals its treasure to `team`. Interior cells that
## lava, cave-in rubble or a wall currently occupy are left alone.
func open_cave(id: int, team: int) -> void:
	var cave: Dictionary = caves[id]
	if cave.opened:
		return
	cave.opened = true
	cave.opened_by = team
	for pos: Vector2i in cave.cells:
		_cave_of.erase(pos)
		_opened_cells[pos] = id
		var cell: GridWorld.Cell = grid._cells.get(pos)
		if cell == null or cell.is_wall or cell.treasure != Treasure.NONE:
			continue
		if not GridMining._is_diggable_type(cell.type):
			continue
		grid._cells.erase(pos)
		if grid._astar.is_in_boundsv(pos):
			grid._astar.set_point_solid(pos, false)
		grid._cell_flash[pos] = 0.4
		grid.cell_destroyed.emit(pos)
	var revealed: Array = []
	for pos: Vector2i in cave.treasure:
		_opened_cells[pos] = id
		var cell: GridWorld.Cell = grid._cells.get(pos)
		if cell != null and cell.treasure != Treasure.NONE:
			cell.sonar_revealed[team] = true
			revealed.append(pos)
	if not revealed.is_empty():
		grid.cells_revealed.emit(revealed)
	DebugLog.log_command("GridCaves", "cave_opened", "id=%d team=%d center=%s" % [id, team, str(cave.center)])
	grid.queue_redraw()
	grid.cave_opened.emit(cave, team)


## The team whose unit stands closest to the breach (within two cells);
## falls back to the side that owns the cave.
func _breaker_team(pos: Vector2i, fallback: int) -> int:
	var world: Vector2 = grid.grid_to_world(pos)
	var best_d: float = GridWorld.CELL_SIZE * 2.5
	var team: int = fallback
	for unit in grid.get_tree().get_nodes_in_group("units"):
		if not unit.is_underground or unit._state == Unit.State.DEAD:
			continue
		var d: float = unit.global_position.distance_to(world)
		if d < best_d:
			best_d = d
			team = unit.team
	return team


func is_sealed_cave_cell(pos: Vector2i) -> bool:
	var id: int = _cave_of.get(pos, -1)
	return id >= 0 and not caves[id].opened


## Id of the opened cave whose interior or treasure covers `pos`, else -1.
## Sealed caves never answer, so presentation can't leak them.
func opened_cave_at(pos: Vector2i) -> int:
	return _opened_cells.get(pos, -1)


## True for a treasure tile whose cave has been opened (drawn as gems).
func treasure_shown(pos: Vector2i) -> bool:
	if not _opened_cells.has(pos):
		return false
	var cell: GridWorld.Cell = grid._cells.get(pos)
	return cell != null and cell.treasure != Treasure.NONE


## Opened caves the player has discovered or can currently see — the 3D
## presentation's glow/fungus source list (never sealed caves).
func open_caves() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for cave in caves:
		if cave.opened:
			out.append(cave)
	return out


func cave_count(team: int) -> int:
	var n := 0
	for cave in caves:
		if cave.team == team:
			n += 1
	return n
