class_name PlacementRules
extends RefCounted

## Where a side may build what. The player's ghost and clicks and both AI
## commanders ask the same question here, so the rules cannot drift apart.

const _Constants = preload("res://scripts/autoload/constants.gd")


## "" when `team` may build `kind` on `cell`, else a reason to show the player.
## A surface lantern on an own upgradable lantern is allowed: that upgrades it.
static func error(grid: GridWorld, team: GameManager.Team, kind: String, cell: Vector2i) -> String:
	if kind == "underground_lantern":
		return _mine_lantern_error(grid, team, cell)
	if grid.is_mountain(cell):
		return "blocked by the mountains"
	if grid.forest.has_tree(cell):
		return "trees in the way"
	if kind == "trap":
		if not ResearchManager.has_branch(team, "guerrilla"):
			return "requires Guerrilla Tactics research"
		if not grid.is_walkable(cell):
			return "must be placed on a walkable cell"
	else:
		if not grid.is_surface_row(cell.y):
			return "must be placed on the surface"
		if not on_own_half(team, cell):
			return "own half of the map only"
	var standing: Node2D = structure_at(grid, cell)
	if standing != null:
		if kind == "lantern" and standing is Lantern and standing.team == team:
			return "" if standing.can_upgrade() else "lantern fully upgraded"
		return "cell is occupied"
	var reserved: String = base_error(grid, cell, _Constants.TOWER_MIN_BUILDING_DISTANCE if kind == "tower" else 0)
	if reserved != "":
		return reserved
	match kind:
		"tower":
			if count(grid, team, "towers") >= FactionManager.get_structure_limit(team, "tower"):
				return "max towers reached"
		"wall":
			if count(grid, team, "walls") >= FactionManager.get_structure_limit(team, "wall"):
				return "max walls reached"
		"trap":
			if count(grid, team, "traps") >= _Constants.TRAP_MAX_COUNT:
				return "max traps reached"
		"lumber_camp":
			return _camp_error(grid, team, cell)
		_:
			return _spacing_error(grid, _lanterns(grid, team, false), cell, _Constants.LANTERN_MAX_COUNT,
				_Constants.LANTERN_MIN_DISTANCE, "max lanterns reached")
	return ""


## The columns of the central wall belong to nobody.
static func on_own_half(team: GameManager.Team, cell: Vector2i) -> bool:
	return cell.x >= 2 if team == GameManager.Team.ENEMY else cell.x <= -2


## Anything built on the cell, by either side: occupancy is physical.
static func structure_at(grid: GridWorld, cell: Vector2i) -> Node2D:
	for group: StringName in Structure.PLACEABLE_GROUPS:
		for structure: Node2D in grid.get_tree().get_nodes_in_group(group):
			if grid.world_to_grid(structure.global_position) == cell:
				return structure
	return null


## Keeps and mine entries. Margin 0 only protects the keep's footprint and the
## mouth of the shaft (its cell and the ones above and below), so nothing sinks
## into the keep or plugs the ladder; a larger margin also keeps that distance.
static func base_error(grid: GridWorld, cell: Vector2i, margin: int = 0) -> String:
	for building: Node2D in grid.get_tree().get_nodes_in_group("buildings"):
		if building.get_footprint_cell_rect().grow(margin).has_point(cell):
			return "too close to a building" if margin > 0 else "blocked by a building"
	for entry: Node2D in grid.get_tree().get_nodes_in_group("mine_entries"):
		var mouth: Vector2i = grid.world_to_grid(entry.global_position)
		if margin > 0 and Vector2(mouth - cell).length() < margin:
			return "too close to the mine entry"
		if cell.x == mouth.x and absi(cell.y - mouth.y) <= 1:
			return "blocked by the mine entry"
	return ""


static func count(grid: GridWorld, team: GameManager.Team, group: StringName) -> int:
	var n: int = 0
	for structure in grid.get_tree().get_nodes_in_group(group):
		n += int(structure.team == team)
	return n


static func _camp_error(grid: GridWorld, team: GameManager.Team, cell: Vector2i) -> String:
	var spacing: String = _spacing_error(grid, LumberCamp.of_team(grid.get_tree(), team), cell,
		_Constants.LUMBER_CAMP_MAX_COUNT, _Constants.LUMBER_CAMP_MIN_DISTANCE, "max lumber camps reached", "too close to another camp")
	if spacing != "":
		return spacing
	if grid.forest.trees_in_range(cell, _Constants.LUMBER_CAMP_RANGE_CELLS).is_empty():
		return "no trees in range"
	return ""


static func _mine_lantern_error(grid: GridWorld, team: GameManager.Team, cell: Vector2i) -> String:
	if cell.y < 1:
		return "must be placed underground"
	if not on_own_half(team, cell):
		return "own half of the mine only"
	# Dug-out cells are erased from the grid; whatever is left is solid.
	if grid.get_cell(cell) != null:
		return "needs a dug-out tunnel cell"
	return _spacing_error(grid, _lanterns(grid, team, true), cell, _Constants.UNDERGROUND_LANTERN_MAX_COUNT,
		_Constants.UNDERGROUND_LANTERN_MIN_DISTANCE, "max underground lanterns reached")


static func _lanterns(grid: GridWorld, team: GameManager.Team, underground: bool) -> Array:
	return grid.get_tree().get_nodes_in_group("lanterns").filter(func(l: Lantern) -> bool:
		return l.team == team and l.is_underground_lantern == underground)


static func _spacing_error(grid: GridWorld, own: Array, cell: Vector2i, limit: int, distance: float,
		full: String, close: String = "too close to another lantern") -> String:
	if own.size() >= limit:
		return full
	for structure: Node2D in own:
		if Vector2(grid.world_to_grid(structure.global_position) - cell).length() < distance:
			return close
	return ""
