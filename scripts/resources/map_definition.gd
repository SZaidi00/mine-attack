class_name MapDefinition
extends Resource

# World profile: the live GridWorld bounds this map describes. The wide
# defaults match Constants (the 3D mountain valley); scripts/resources/maps/legacy.tres
# carries the main-branch 81x1 profile for play_mode="2d". main.gd applies
# the profile via GridWorld.apply_world_profile() before child setup.
@export var grid_x_min: int = -70
@export var grid_x_max: int = 70
@export var surface_rows: int = 32
## Last row of the board. The mines end at GridWorld.Y_MAX; a map may have
## something underneath.
@export var last_row: int = 21
# Mine entries are cell-centered on the surface band (3D) when true;
# corner-origin on row 0 (the legacy main layout) when false.
@export var mine_entries_centered: bool = true
# Authored starting bookmark for the player Camera2D.
@export var camera_start: Vector2 = Vector2(-1744, -496)
@export var player_building_cell: Vector2i = Vector2i(-60, -13)
@export var enemy_building_cell: Vector2i = Vector2i(60, -13)
@export var player_mine_cell: Vector2i = Vector2i(-50, -16)
@export var enemy_mine_cell: Vector2i = Vector2i(50, -16)
@export var surface_regions: Array[Dictionary] = []
@export var surface_roads: Array[Rect2i] = []

# ─── Random base layout (mountain valley) ───
# Each side's HQ stands somewhere in its own end of the valley and its mine
# entrance somewhere ahead of it, so neither player can predict where the
# other one sits. Rolled from the map seed (a pinned seed replays the same
# layout). Columns are counted from the side's own edge of the board.
## HQ cell column, as columns in from the side's outer edge.
const BASE_EDGE_MIN := 10
const BASE_EDGE_MAX := 24
## Mine entrance: anywhere around the HQ (ahead, behind, above or below), this
## many cells from the HQ's center...
const MINE_DIST_MIN := 7.0
const MINE_DIST_MAX := 16.0
## ...at least this many columns in from the side's outer edge (clear of the
## side mountains) and this many from midfield (it stays on its own side).
const MINE_EDGE_MIN := 9
const MINE_MIDFIELD_MIN := 14
## Rows kept clear between the HQ footprint / mine and the back of the band
## (clear of ValleyMask's back mountains and rounded corners)...
const BASE_TOP_MARGIN := 6
## ...and the front of the band.
const BASE_ROW_MARGIN := 2
## The HQ footprint is 5 rows tall above its cell (building.gd).
const BASE_HEIGHT_CELLS := 5


func region_at(cell: Vector2i) -> Dictionary:
	for region in surface_regions:
		var rect: Rect2i = region.get("rect", Rect2i())
		if rect.has_point(cell):
			return region
	return {}


func is_road(cell: Vector2i) -> bool:
	for rect in surface_roads:
		if rect.has_point(cell):
			return true
	return false


# ─── Whose ground is it, and which way is home ───
# Everything that used to read "left half" or "right half" asks here, so a map
# of another shape only has to answer differently (RoundMap).

## Nobody's: the wall between two mines, or ground no side starts on.
const NOBODY := -1


## The sides this map has a keep and a mine for.
func sides() -> Array[GameManager.Team]:
	return [GameManager.Team.PLAYER, GameManager.Team.ENEMY]


func keep_cell(team: GameManager.Team) -> Vector2i:
	return player_building_cell if team == GameManager.Team.PLAYER else enemy_building_cell


## The mine entrance on the surface.
func mine_cell(team: GameManager.Team) -> Vector2i:
	return player_mine_cell if team == GameManager.Team.PLAYER else enemy_mine_cell


## The column of the shaft that entrance leads to.
func shaft_column(team: GameManager.Team) -> int:
	return mine_cell(team).x


## Whose surface a cell is.
func ground_owner(cell: Vector2i) -> int:
	return GameManager.Team.PLAYER if cell.x < 0 else GameManager.Team.ENEMY


## Whose mine an underground cell belongs to; the central wall is nobody's.
func mine_owner(cell: Vector2i) -> int:
	return NOBODY if absi(cell.x) <= 1 else ground_owner(cell)


## The walls between the mines: { "teams": [a, b], "columns": [x, ...] }.
func mine_walls() -> Array[Dictionary]:
	return [{"teams": [GameManager.Team.PLAYER, GameManager.Team.ENEMY], "columns": [-1, 0, 1]}]


## The columns that get the same rock and ore as this one, itself first; []
## when another column already covers it.
func twin_columns(x: int) -> Array[int]:
	return [x]


## Columns between a mine column and the nearest wall to another mine.
func wall_distance(x: int) -> int:
	return absi(x)


## Tunnels that are open from the start.
func is_ring_tunnel(_cell: Vector2i) -> bool:
	return false


## How the caves of the first side's mine map onto each side's: { "team",
## "flip" (1 or -1), "shift" }.
func mine_copies() -> Array[Dictionary]:
	return [{"team": GameManager.Team.PLAYER, "flip": 1, "shift": 0},
		{"team": GameManager.Team.ENEMY, "flip": -1, "shift": 0}]


## Where caves may lie, as columns of the mine the copies are made from.
func cave_columns() -> Vector2i:
	return Vector2i(GridWorld.X_MIN + 2, -Constants.CAVE_WALL_CLEARANCE)


## False when a mine's entrance and its shaft lie apart: nobody walks from one
## to the other, and the two layers do not touch.
func shafts_under_entrances() -> bool:
	return true


## The cells a player's wall segment on this cell closes. The valley is so
## narrow that one segment bars it from top to bottom, tunnels included.
func cells_barred_by_wall(cell: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in range(GridWorld.SURFACE_TOP, GridWorld.LAST_ROW + 1):
		out.append(Vector2i(cell.x, y))
	return out


## Surface cells that are mountain.
func mountains_for(map_seed: int) -> Dictionary:
	return ValleyMask.build(map_seed * 104729 + 7, GridWorld.X_MIN, GridWorld.X_MAX, GridWorld.SURFACE_TOP)


## Trees that come with the layout; GridForest grows its own when there are none.
func planted_trees() -> Array[Vector2i]:
	return []


## Rocks of gold on the surface, there for anyone.
func surface_gold() -> Array[Vector2i]:
	return []


## Anywhere on the surface a meteor may fall.
func random_surface_cell() -> Vector2i:
	return Vector2i(randi_range(grid_x_min, grid_x_max), randi_range(surface_top(), 0))


## Own ground, clear of the border.
func may_build_at(team: GameManager.Team, cell: Vector2i) -> bool:
	return absi(cell.x) >= 2 and ground_owner(cell) == team


## Unit vector from the middle of the map toward a side's home.
func home_direction(team: GameManager.Team) -> Vector2:
	return Vector2.LEFT if team == GameManager.Team.PLAYER else Vector2.RIGHT


## Where a side's towers and lanterns should rather stand, seen from its keep:
## towards the middle, where the enemy comes from.
func guard_direction(team: GameManager.Team) -> Vector2:
	return -home_direction(team)


## Which side of the keep its gate is on: -1 west, 1 east.
func gate_direction(team: GameManager.Team) -> int:
	return -int(home_direction(team).x)


## A spot on the line a side holds `share` of the way from its keep to the
## middle of the map; `along` runs from one end of the line (0) to the other.
func front_line(team: GameManager.Team, share: float, along: float) -> Vector2i:
	return _across_band(roundi(keep_cell(team).x * (1.0 - share)), along)


## Same, `columns` short of the border on the way to `rival`.
func muster_line(team: GameManager.Team, _rival: GameManager.Team, columns: int, along: float) -> Vector2i:
	return _across_band(int(home_direction(team).x) * columns, along)


func _across_band(column: int, along: float) -> Vector2i:
	return Vector2i(column, roundi(lerpf(surface_top() + 2, -2, along)))


## Unit vector for the march from one side's keep to another's.
func march_direction(team: GameManager.Team, _rival: GameManager.Team) -> Vector2:
	return -home_direction(team)


## World position a scout flies to in front of a rival's keep, on its own
## side's side of it. `along` (0..1) spreads scouts over the ground there.
func lookout(team: GameManager.Team, rival_keep: Vector2, along: float) -> Vector2:
	return Vector2(rival_keep.x + home_direction(team).x * 80.0, lerpf(
		(GridWorld.SURFACE_TOP + 0.5) * GridWorld.CELL_SIZE, GridWorld.Y_MIN * GridWorld.CELL_SIZE + 16.0, along))


## Topmost surface row of this profile's band.
func surface_top() -> int:
	return 1 - surface_rows


## A copy of this map with both HQs and mine entrances placed at random from
## `layout_seed`, plus the matching roads, backyard regions and camera start.
## Profiles without a multi-row band (legacy) are returned unchanged.
func randomized(layout_seed: int) -> MapDefinition:
	var copy := duplicate(true) as MapDefinition
	if surface_rows < BASE_HEIGHT_CELLS + BASE_TOP_MARGIN + BASE_ROW_MARGIN + 2:
		return copy
	var rng := RandomNumberGenerator.new()
	rng.seed = layout_seed
	var player := _roll_side(rng, -1)
	var enemy := _roll_equal_side(rng, player)
	copy.player_building_cell = player.base
	copy.player_mine_cell = player.mine
	copy.enemy_building_cell = enemy.base
	copy.enemy_mine_cell = enemy.mine
	copy.rebuild_layout_dressing()
	return copy


## The east side for a rolled west side: elsewhere, but with the same walk from
## mine to keep and the mine on the same row, so the ladder is as long too. Both
## decide how fast gold comes in.
func _roll_equal_side(rng: RandomNumberGenerator, west: Dictionary) -> Dictionary:
	var row: int = west.mine.y
	var walk := Vector2(west.base + Vector2i(0, -3)).distance_to(Vector2(west.mine))
	for _attempt in range(256):
		var base := Vector2i(grid_x_max - rng.randi_range(BASE_EDGE_MIN, BASE_EDGE_MAX), _roll_base_row(rng))
		var down: float = row - (base.y - 3)
		if absf(down) > walk:
			continue
		var across: float = sqrt(walk * walk - down * down) * (1.0 if rng.randf() < 0.5 else -1.0)
		var mine := Vector2i(base.x + roundi(across), row)
		if _is_mine_spot(mine, base, grid_x_max):
			return {"base": base, "mine": mine}
	return {"base": Vector2i(-west.base.x, west.base.y), "mine": Vector2i(-west.mine.x, row)}


## Footprint rows are base_y-5 .. base_y-1.
func _roll_base_row(rng: RandomNumberGenerator) -> int:
	return rng.randi_range(surface_top() + BASE_HEIGHT_CELLS + BASE_TOP_MARGIN, -BASE_ROW_MARGIN + 1)


func _is_mine_spot(at: Vector2i, base: Vector2i, edge: int) -> bool:
	if at.y < surface_top() + BASE_TOP_MARGIN + 1 or at.y > -1:
		return false
	if absi(at.x - edge) < MINE_EDGE_MIN or absi(at.x) < MINE_MIDFIELD_MIN:
		return false
	# Clear of the HQ footprint (cols base.x-3..base.x+2, rows
	# base.y-5..base.y-1) plus a two-cell apron.
	return not (at.x >= base.x - 5 and at.x <= base.x + 4 and at.y >= base.y - 7 and at.y <= base.y + 1)


## Picks one side's HQ cell and mine cell. side: -1 = west (player), 1 = east.
func _roll_side(rng: RandomNumberGenerator, side: int) -> Dictionary:
	var edge := grid_x_min if side < 0 else grid_x_max
	var inward := -side
	var base_x := edge + inward * rng.randi_range(BASE_EDGE_MIN, BASE_EDGE_MAX)
	var base_y := _roll_base_row(rng)
	var center := Vector2(base_x, base_y - 3)
	var mine := Vector2i(base_x + inward * 10, base_y - 3)
	for _attempt in range(256):
		var angle := rng.randf() * TAU
		var dist := rng.randf_range(MINE_DIST_MIN, MINE_DIST_MAX)
		var at := Vector2i((center + Vector2(cos(angle), sin(angle)) * dist).round())
		if _is_mine_spot(at, Vector2i(base_x, base_y), edge):
			mine = at
			break
	return {"base": Vector2i(base_x, base_y), "mine": mine}


## Re-derives the visual-only road, backyard regions and camera start from the
## current HQ / mine cells (wide valley profile).
func rebuild_layout_dressing() -> void:
	var top := surface_top()
	var rows := surface_rows
	surface_roads = [Rect2i(grid_x_min, 0, grid_x_max - grid_x_min + 1, 1)]
	# A spur from each mine down to the front road, unless the mine sits
	# above its HQ and the spur would run under the keep.
	for pair in [[player_mine_cell, player_building_cell], [enemy_mine_cell, enemy_building_cell]]:
		var mine: Vector2i = pair[0]
		var base: Vector2i = pair[1]
		if mine.y < base.y and mine.x >= base.x - 3 and mine.x <= base.x + 2:
			continue
		surface_roads.append(Rect2i(mine.x, mine.y, 1, 1 - mine.y))
	# Backyard dressing behind each HQ (decorative scatter only).
	var west_w := maxi(player_building_cell.x - 4 - grid_x_min, 1)
	var east_x := enemy_building_cell.x + 4
	surface_regions = [
		{"id": "west_pinewood", "recipe": "trees",
			"rect": Rect2i(grid_x_min, top + 1, west_w, rows - 3), "density": 1.6},
		{"id": "east_rockfield", "recipe": "rocks",
			"rect": Rect2i(east_x, top + 1, maxi(grid_x_max - east_x + 1, 1), rows - 3), "density": 1.15},
	]
	# Camera opens between the player's HQ and its mine entrance.
	var base_center := Vector2(player_building_cell.x, player_building_cell.y - 3)
	var focus := (base_center + Vector2(player_mine_cell)) * 0.5 + Vector2(0.5, 0.5)
	camera_start = focus * 32.0
