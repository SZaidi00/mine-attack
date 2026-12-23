class_name PlayerBuildPlacement
extends RefCounted

const _TOWER_SCENE: PackedScene = preload("res://scenes/tower.tscn")
const _WALL_SCENE: PackedScene = preload("res://scenes/wall_segment.tscn")
const _TRAP_SCENE: PackedScene = preload("res://scenes/trap.tscn")
const _LUMBER_CAMP_SCENE: PackedScene = preload("res://scenes/lumber_camp.tscn")


## Code-drawn placement marker for traps (no texture asset exists); drawn in
## white so the ghost's green/red validity modulate tints it like the sprites.
class _TrapGhostMarker:
	extends Node2D

	func _draw() -> void:
		draw_arc(Vector2.ZERO, 10.0, 0, TAU, 12, Color(1, 1, 1, 0.9), 2.0)
		for i in 5:
			var dir: Vector2 = Vector2.RIGHT.rotated(i * TAU / 5.0)
			draw_line(dir * 4.0, dir * 9.0, Color(1, 1, 1, 0.9), 2.0)


## Code-drawn range preview: a translucent filled disc with a crisp gold
## outline so the structure's reach (attack range for towers, vision for
## lanterns) reads clearly against any terrain. Kept untinted — the structure
## sprite carries the green/red placement-validity tint.
class _RangeIndicator:
	extends Node2D
	var radius: float = 0.0

	func _draw() -> void:
		draw_circle(Vector2.ZERO, radius, Color(1.0, 0.85, 0.4, 0.08))
		draw_arc(Vector2.ZERO, radius, 0, TAU, 48, Color(1.0, 0.85, 0.4, 0.55), 2.0, true)

var pc: PlayerController

## 3D rework Phase 1: while the 3D shell runs the scene, the ghost's gold
## range/vision disc is a flat 3D disc (the 2D _RangeIndicator would draw on
## the sim's hidden canvas); null in 2D mode.
var _range_disc_3d: RangeDisc3D = null
## Shell-mode placement preview model. The 2D GhostVisual sprite can't serve
## there: it would draw in the sim's stale 2D camera space (edge pan and
## zoom-to-cursor move only the rig), floating nowhere near the cursor's 3D
## ground point. Null in 2D mode.
var _ghost_3d: BuildGhost3D = null
## Cursor-side readout (invalid reason / wall-run cost); lives under the ghost.
var _hint: PlacementHint = null
## Click-drag wall runs (wall mode only).
var wall_drag: PlayerWallDrag


func _init(p: PlayerController) -> void:
	pc = p
	wall_drag = PlayerWallDrag.new(self)


func _update_ghost() -> void:
	# Lantern placement ghost: snap to the cell under the cursor and tint the
	# structure sprite by placement validity (green = valid, red = invalid).
	# The range indicator keeps its own gold color so it stays readable.
	if pc._build_mode != "" and pc._build_ghost != null:
		var world: Vector2 = pc._commands._screen_to_world(pc.get_viewport().get_mouse_position())
		var cell: Vector2i = pc._grid.world_to_grid(world)
		pc._build_ghost.global_position = pc._grid.grid_to_world(cell)
		if _range_disc_3d != null:
			_range_disc_3d.position = Presentation3D.to_3d(pc._build_ghost.global_position, _ground_y(pc._build_ghost.global_position))
		var err: String = _placement_error(pc._build_mode, cell)
		if err == "" and not _can_afford(pc._build_mode):
			err = "not enough " + currency_name(pc._build_mode)
		var tint := Color(0.4, 1.0, 0.4, 0.55) if err == "" else Color(1.0, 0.35, 0.35, 0.55)
		var visual: Node2D = pc._build_ghost.get_node_or_null("GhostVisual")
		if visual != null:
			visual.modulate = tint
		if _ghost_3d != null:
			_ghost_3d.position = Presentation3D.to_3d(pc._build_ghost.global_position, _ground_y(pc._build_ghost.global_position))
			_ghost_3d.set_valid(err == "")
		if _hint != null:
			var mouse: Vector2 = pc.get_viewport().get_mouse_position()
			if wall_drag.is_active():
				var info: String = wall_drag.update(cell)
				_hint.show_at(info, mouse, wall_drag.preview_count == 0)
			else:
				_hint.show_at(err, mouse, true)


## R3: placement previews ride the dune surface (0 on the flat underground
## floor), so the ghost/disc sit on the ground they preview.
func _ground_y(pos2d: Vector2) -> float:
	return Presentation3D.ground_height(pc.get_tree(),
		pos2d.x * Presentation3D.WORLD_SCALE, pos2d.y * Presentation3D.WORLD_SCALE)


func _handle_input(event: InputEvent) -> void:
	# Lantern placement mode: left-click confirms (stays active on an invalid
	# spot so the player can adjust), right-click or Esc cancels. Swallowed
	# either way so no selection/command leaks through.
	if pc._build_mode == "wall" and _handle_wall_drag(event):
		return
	if event.is_action_pressed(pc._Constants.INPUT_SELECT):
		var world: Vector2 = pc._commands._screen_to_world(pc.get_viewport().get_mouse_position())
		# Shift-click keeps the ghost armed for the next placement (wall runs,
		# lantern chains); a plain click places once and exits build mode.
		if try_place_structure(pc._build_mode, world) and not keeps_build_mode(event):
			_cancel_build_mode()
	elif event.is_action_pressed(pc._Constants.INPUT_COMMAND) or event.is_action_pressed(pc._Constants.INPUT_PAUSE):
		_cancel_build_mode()
		DebugLog.log_command("PlayerController", "build", "placement cancelled")


## Wall mode: press anchors a run, release places the dragged line (a click
## without movement places the single cell); the mode stays armed for more
## walls until cancelled. Returns true when consumed.
func _handle_wall_drag(event: InputEvent) -> bool:
	var world: Vector2 = pc._commands._screen_to_world(pc.get_viewport().get_mouse_position())
	var cell: Vector2i = pc._grid.world_to_grid(world)
	if event.is_action_pressed(pc._Constants.INPUT_SELECT):
		wall_drag.begin(cell)
		return true
	if event.is_action_released(pc._Constants.INPUT_SELECT) and wall_drag.is_active():
		# Walls stay armed after placing so a defensive line can be laid
		# click after click (or drag after drag); right-click/Esc — or the
		# touch bar's Cancel — exits.
		wall_drag.finish(cell)
		return true
	return false


## True for a Shift-held confirm: the ghost stays armed after placing.
static func keeps_build_mode(event: InputEvent) -> bool:
	return event is InputEventWithModifiers and (event as InputEventWithModifiers).shift_pressed


## Enters placement mode: a ghost follows the cursor until left-click
## confirms or right-click/Esc cancels. kind is "lantern" (surface),
## "underground_lantern", "tower", "wall", "trap" or "lumber_camp".
func start_build_placement(kind: String) -> void:
	_cancel_build_mode()
	pc._rally_armed = false
	pc._spawn_point_armed = false
	pc._build_mode = kind
	pc._build_ghost = Node2D.new()
	pc._build_ghost.name = "BuildGhost"
	var ring_radius_cells: float = 0.0
	match kind:
		"tower":
			ring_radius_cells = _tower_attack_range_cells()
		"lantern":
			ring_radius_cells = pc._Constants.LANTERN_T1_VISION
		"lumber_camp":
			ring_radius_cells = pc._Constants.LUMBER_CAMP_RANGE_CELLS + 0.5
	# 3D shell: the preview is a translucent 3D model at the snapped cell,
	# centered in the gold disc. Standalone 2D keeps the tinted sprite/marker.
	var parent3d := Presentation3D.effects_parent(pc.get_tree())
	if parent3d != null:
		_ghost_3d = BuildGhost3D.create(kind)
		var anchor: Vector2 = pc._grid.grid_to_world(pc._grid.world_to_grid(
			pc._commands._screen_to_world(pc.get_viewport().get_mouse_position())))
		_ghost_3d.position = Presentation3D.to_3d(anchor, _ground_y(anchor))
		parent3d.add_child(_ghost_3d)
	elif kind == "trap" or kind == "lumber_camp":
		var marker := _TrapGhostMarker.new()
		marker.name = "GhostVisual"
		pc._build_ghost.add_child(marker)
	else:
		var texture: Texture2D
		match kind:
			"underground_lantern":
				texture = preload("res://frost_mines_assets/props/lantern_underground.png")
			"tower":
				texture = preload("res://frost_mines_assets/props/tower_player.png")
			"wall":
				texture = preload("res://frost_mines_assets/props/wall_player.png")
			_:
				texture = preload("res://frost_mines_assets/props/lantern_t1.png")
		if texture != null:
			var sprite: Sprite2D = Sprite2D.new()
			sprite.name = "GhostVisual"
			sprite.texture = texture
			if kind == "lantern" or kind == "tower":
				# Surface structures stand on the ground line at the bottom of the row.
				sprite.position = Vector2(0, 16.0 - texture.get_height() / 2.0)
			pc._build_ghost.add_child(sprite)
	if ring_radius_cells > 0.0:
		# Faint disc showing the vision/attack radius the structure provides.
		if parent3d != null:
			_range_disc_3d = RangeDisc3D.create(ring_radius_cells * GridWorld.CELL_SIZE * Presentation3D.WORLD_SCALE)
			_range_disc_3d.position = _ghost_3d.position
			parent3d.add_child(_range_disc_3d)
		else:
			var indicator := _RangeIndicator.new()
			indicator.radius = ring_radius_cells * GridWorld.CELL_SIZE
			pc._build_ghost.add_child(indicator)
	_hint = PlacementHint.new()
	pc._build_ghost.add_child(_hint)
	pc.add_child(pc._build_ghost)
	DebugLog.log_command("PlayerController", "build", "placement mode: " + kind)


## The tower's actual attack range in cells, including the research
## multipliers Tower._apply_research_bonuses() applies (Surface War, Sentry
## Network), so the placement preview matches what the built tower reaches.
func _tower_attack_range_cells() -> float:
	var cells: float = pc._Constants.TOWER_RANGE_CELLS
	var team: GameManager.Team = GameManager.Team.PLAYER
	if ResearchManager.has_branch(team, "surface_war"):
		cells *= pc._Constants.SURFACE_WAR_TOWER_RANGE_MULT
	cells *= (1.0 + ResearchManager.get_stat_bonus(team, "tower_range_mult"))
	return cells


func _cancel_build_mode() -> void:
	wall_drag.cancel()
	_hint = null
	if _range_disc_3d != null:
		_range_disc_3d.queue_free()
		_range_disc_3d = null
	if _ghost_3d != null:
		_ghost_3d.queue_free()
		_ghost_3d = null
	if pc._build_mode == "":
		return
	pc._build_mode = ""
	if pc._build_ghost != null:
		pc._build_ghost.queue_free()
		pc._build_ghost = null


func is_build_mode_active() -> bool:
	return pc._build_mode != ""


## Validates a placement cell for any build kind. Returns "" when valid,
## otherwise a human-readable reason (also used to tint the placement ghost).
func _placement_error(kind: String, cell: Vector2i) -> String:
	if pc._grid.is_mountain(cell):
		return "blocked by the mountains"
	if pc._grid.forest.has_tree(cell):
		return "trees in the way"
	match kind:
		"tower":
			return _tower_placement_error(cell)
		"wall":
			return _wall_placement_error(cell)
		"trap":
			return _trap_placement_error(cell)
		"lumber_camp":
			return _lumber_camp_placement_error(cell)
		_:
			return _lantern_placement_error(kind, cell)


## Any placed structure standing on the given cell (any team — occupancy is
## physical).
func _structure_at_cell(cell: Vector2i) -> Node2D:
	for group: String in ["lanterns", "towers", "walls", "traps", "lumber_camps"]:
		for structure in pc.get_tree().get_nodes_in_group(group):
			if pc._grid.world_to_grid(structure.global_position) == cell:
				return structure
	return null


## Cells no placeable may claim: a base building's sealed footprint, and a
## mine entry's mouth (the shaft cell and the surface cell over it), so a
## wall or lantern never sinks into the keep or plugs the crew's ladder.
func _reserved_cell_error(cell: Vector2i) -> String:
	for b in pc.get_tree().get_nodes_in_group("buildings"):
		if b.get_footprint_cell_rect().has_point(cell):
			return "blocked by a building"
	for entry in pc.get_tree().get_nodes_in_group("mine_entries"):
		var entry_cell: Vector2i = pc._grid.world_to_grid(entry.global_position)
		if cell.x == entry_cell.x and absi(cell.y - entry_cell.y) <= 1:
			return "blocked by the mine entry"
	return ""


## Price of a tower/wall/trap after faction pricing and research
## discounts (Siege Master, Stone Masonry). Lanterns return 0: their price
## depends on tier/upgrade and try_place_lantern checks it itself.
func _structure_cost(kind: String) -> int:
	var team: GameManager.Team = GameManager.Team.PLAYER
	match kind:
		"tower":
			var cost: int = FactionManager.get_tower_cost(team)
			if ResearchManager.has_branch(team, "siege_master"):
				cost = roundi(cost * pc._Constants.SIEGE_MASTER_TOWER_COST_MULT)
			return cost
		"wall":
			var mult: float = maxf(0.1, 1.0 - ResearchManager.get_stat_bonus(team, "wall_cost_mult"))
			return maxi(1, roundi(FactionManager.get_wall_cost(team) * mult))
		"trap":
			return pc._Constants.TRAP_COST
		"lumber_camp":
			return pc._Constants.LUMBER_CAMP_COST
	return 0


## Camps and traps cost gold; everything that is built from wood costs timber.
static func pays_in_timber(kind: String) -> bool:
	return kind != "trap" and kind != "lumber_camp"


static func currency_name(kind: String) -> String:
	return "timber" if pays_in_timber(kind) else "gold"


static func can_pay(kind: String, cost: int) -> bool:
	if pays_in_timber(kind):
		return EconomyManager.can_afford_timber(GameManager.Team.PLAYER, cost)
	return EconomyManager.can_afford(GameManager.Team.PLAYER, cost)


## Takes the price, or rejects the order with what is missing.
func _pay(kind: String, cost: int, world_pos: Vector2) -> bool:
	var team: GameManager.Team = GameManager.Team.PLAYER
	if EconomyManager.spend_timber(team, cost) if pays_in_timber(kind) else EconomyManager.spend_coin(team, cost):
		return true
	pc._commands._reject_command("build", "not enough %s (%d needed)" % [currency_name(kind), cost], world_pos)
	return false


## Ghost-only affordability check (the click path rejects with its own
## popup), so the preview turns red before the player clicks.
func _can_afford(kind: String) -> bool:
	return can_pay(kind, _structure_cost(kind))


## Tower rules (Revamp Phase 3): own half's surface band, not within 2 cells of
## a building or mine entry, max TOWER_MAX_COUNT per team plus research bonuses.
func _tower_placement_error(cell: Vector2i) -> String:
	if not pc._grid.is_surface_row(cell.y):
		return "must be placed on the surface"
	if cell.x > -2:
		return "own half of the map only"
	if _structure_at_cell(cell) != null:
		return "cell is occupied"
	for b in pc.get_tree().get_nodes_in_group("buildings"):
		if b.get_footprint_cell_rect().grow(pc._Constants.TOWER_MIN_BUILDING_DISTANCE).has_point(cell):
			return "too close to a building"
	for entry in pc.get_tree().get_nodes_in_group("mine_entries"):
		var entry_cell: Vector2i = pc._grid.world_to_grid(entry.global_position)
		if Vector2(entry_cell - cell).length() < pc._Constants.TOWER_MIN_BUILDING_DISTANCE:
			return "too close to the mine entry"
	var team: GameManager.Team = GameManager.Team.PLAYER
	var count: int = 0
	for tower in pc.get_tree().get_nodes_in_group("towers"):
		if tower.team == team:
			count += 1
	var max_count: int = pc._Constants.TOWER_MAX_COUNT + int(ResearchManager.get_stat_bonus(team, "tower_max_count_bonus"))
	if count >= max_count:
		return "max towers reached"
	return ""


## Wall rules (Revamp Phase 3): own half's surface band, unoccupied cell, at
## most a couple of segments per team (faction-modified) plus research bonuses.
func _wall_placement_error(cell: Vector2i) -> String:
	if not pc._grid.is_surface_row(cell.y):
		return "must be placed on the surface"
	if cell.x > -2:
		return "own half of the map only"
	if _structure_at_cell(cell) != null:
		return "cell is occupied"
	var reserved: String = _reserved_cell_error(cell)
	if reserved != "":
		return reserved
	var team: GameManager.Team = GameManager.Team.PLAYER
	var count: int = 0
	for wall in pc.get_tree().get_nodes_in_group("walls"):
		if wall.team == team:
			count += 1
	var max_count: int = FactionManager.get_wall_max_count(team) + int(ResearchManager.get_stat_bonus(team, "wall_max_count_bonus"))
	if count >= max_count:
		return "max walls reached"
	return ""


## Lumber camp rules: own half's surface, clear of the keep and the shaft, with
## trees in range, not on top of another camp, and a small cap.
func _lumber_camp_placement_error(cell: Vector2i) -> String:
	if not pc._grid.is_surface_row(cell.y):
		return "must be placed on the surface"
	if cell.x > -2:
		return "own half of the map only"
	if _structure_at_cell(cell) != null:
		return "cell is occupied"
	var reserved: String = _reserved_cell_error(cell)
	if reserved != "":
		return reserved
	var camps: Array[LumberCamp] = LumberCamp.of_team(pc.get_tree(), GameManager.Team.PLAYER)
	if camps.size() >= pc._Constants.LUMBER_CAMP_MAX_COUNT:
		return "max lumber camps reached"
	for camp in camps:
		if Vector2(camp.get_cell() - cell).length() < pc._Constants.LUMBER_CAMP_MIN_DISTANCE:
			return "too close to another camp"
	if pc._grid.forest.trees_in_range(cell, pc._Constants.LUMBER_CAMP_RANGE_CELLS).is_empty():
		return "no trees in range"
	return ""


## Trap rules (Revamp Phase 6, Guerrilla Tactics branch): any walkable cell,
## unoccupied, at most TRAP_MAX_COUNT per team. Requires the branch research.
func _trap_placement_error(cell: Vector2i) -> String:
	var team: GameManager.Team = GameManager.Team.PLAYER
	if not ResearchManager.has_branch(team, "guerrilla"):
		return "requires Guerrilla Tactics research"
	if not pc._grid.is_walkable(cell):
		return "must be placed on a walkable cell"
	if _structure_at_cell(cell) != null:
		return "cell is occupied"
	var reserved: String = _reserved_cell_error(cell)
	if reserved != "":
		return reserved
	var count: int = 0
	for trap in pc.get_tree().get_nodes_in_group("traps"):
		if trap.team == team:
			count += 1
	if count >= pc._Constants.TRAP_MAX_COUNT:
		return "max traps reached"
	return ""


## Validates and executes a tower/wall/trap placement (lanterns route to
## try_place_lantern). Takes the price and spawns the structure on success.
## Public so the HUD, tests, and (later) the AI can share one code path.
func try_place_structure(kind: String, world_pos: Vector2) -> bool:
	if kind == "lantern" or kind == "underground_lantern":
		return try_place_lantern(kind, world_pos)
	var cell: Vector2i = pc._grid.world_to_grid(world_pos)
	var err: String = _placement_error(kind, cell)
	if err != "":
		pc._commands._reject_command("build", err, world_pos)
		return false
	var team: GameManager.Team = GameManager.Team.PLAYER
	var cost: int = _structure_cost(kind)
	var scene: PackedScene
	match kind:
		"tower":
			scene = _TOWER_SCENE
		"wall":
			scene = _WALL_SCENE
		"lumber_camp":
			scene = _LUMBER_CAMP_SCENE
		_:
			scene = _TRAP_SCENE
	if not _pay(kind, cost, world_pos):
		return false
	var structure: Node2D = scene.instantiate()
	structure.team = team
	structure.total_cost = cost
	structure.global_position = pc._grid.grid_to_world(cell)
	pc.get_node("/root/Main/Structures").add_child(structure)
	DebugLog.log_command("PlayerController", "build", "%s at %s" % [kind, str(cell)])
	return true


## Validates a lantern placement cell. Returns "" when valid, otherwise a
## human-readable reason (also used to tint the placement ghost).
func _lantern_placement_error(kind: String, cell: Vector2i) -> String:
	var underground: bool = kind == "underground_lantern"
	var team: GameManager.Team = GameManager.Team.PLAYER
	var same_kind: Array = []
	for lantern in pc.get_tree().get_nodes_in_group("lanterns"):
		if lantern.team == team and lantern.is_underground_lantern == underground:
			same_kind.append(lantern)
	if underground:
		if cell.y < 1:
			return "must be placed underground"
		if cell.x > -2:
			return "own half of the mine only"
		# Carved tunnel cells are erased from the grid; anything still present
		# (dirt/ore/wall) is solid and cannot hold a lantern.
		if pc._grid.get_cell(cell) != null:
			return "needs a dug-out tunnel cell"
		if same_kind.size() >= pc._Constants.UNDERGROUND_LANTERN_MAX_COUNT:
			return "max underground lanterns reached"
		for lantern in same_kind:
			if Vector2(pc._grid.world_to_grid(lantern.global_position) - cell).length() < pc._Constants.UNDERGROUND_LANTERN_MIN_DISTANCE:
				return "too close to another lantern"
	else:
		if not pc._grid.is_surface_row(cell.y):
			return "must be placed on the surface"
		if pc._grid.is_mountain(cell):
			return "blocked by the mountains"
		if pc._grid.forest.has_tree(cell):
			return "trees in the way"
		if cell.x > -2:
			return "own half of the map only"
		var reserved: String = _reserved_cell_error(cell)
		if reserved != "":
			return reserved
		for lantern in same_kind:
			if pc._grid.world_to_grid(lantern.global_position) == cell:
				return "" if lantern.can_upgrade() else "lantern fully upgraded"
		if same_kind.size() >= pc._Constants.LANTERN_MAX_COUNT:
			return "max lanterns reached"
		for lantern in same_kind:
			if Vector2(pc._grid.world_to_grid(lantern.global_position) - cell).length() < pc._Constants.LANTERN_MIN_DISTANCE:
				return "too close to another lantern"
	return ""


## Own surface lantern standing on the given cell (upgrade target), if any.
func _surface_lantern_at_cell(cell: Vector2i) -> Node2D:
	for lantern in pc.get_tree().get_nodes_in_group("lanterns"):
		if lantern.team == GameManager.Team.PLAYER and not lantern.is_underground_lantern \
				and pc._grid.world_to_grid(lantern.global_position) == cell:
			return lantern
	return null


## Validates and executes a lantern placement (or in-place tier upgrade when
## the cell already holds an own surface lantern). Takes the price and spawns
## the structure on success. Public so the HUD, tests, and (later) the AI can
## share one code path.
func try_place_lantern(kind: String, world_pos: Vector2) -> bool:
	var cell: Vector2i = pc._grid.world_to_grid(world_pos)
	var err: String = _lantern_placement_error(kind, cell)
	if err != "":
		pc._commands._reject_command("build", err, world_pos)
		return false
	var team: GameManager.Team = GameManager.Team.PLAYER
	# In-place upgrade: T1 -> T2 -> T3 at the same location.
	if kind == "lantern":
		var existing: Node2D = _surface_lantern_at_cell(cell)
		if existing != null:
			var upgrade_cost: int = Lantern.cost_for(false, existing.tier + 1)
			if not _pay(kind, upgrade_cost, world_pos):
				return false
			existing.total_cost += upgrade_cost
			existing.upgrade()
			DebugLog.log_command("PlayerController", "build", "lantern upgraded to T%d at %s" % [existing.tier, str(cell)])
			return true
	var underground: bool = kind == "underground_lantern"
	var cost: int = Lantern.cost_for(underground, 1)
	if not _pay(kind, cost, world_pos):
		return false
	var lantern: Lantern = pc._LANTERN_SCENE.instantiate()
	lantern.team = team
	lantern.is_underground_lantern = underground
	lantern.total_cost = cost
	lantern.global_position = pc._grid.grid_to_world(cell)
	pc.get_node("/root/Main/Structures").add_child(lantern)
	DebugLog.log_command("PlayerController", "build", "%s at %s" % [kind, str(cell)])
	return true
