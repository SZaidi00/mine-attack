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
		if err == "" and not _can_afford(pc._build_mode, cell):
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
	return PlacementRules.error(pc._grid, GameManager.Team.PLAYER, kind, cell)


## Camps and traps cost gold; everything that is built from wood costs timber,
## on maps that have any.
static func pays_in_timber(kind: String) -> bool:
	return kind != "trap" and kind != "lumber_camp" and EconomyManager.has_timber()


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
func _can_afford(kind: String, cell: Vector2i = Vector2i(-9999, -9999)) -> bool:
	return can_pay(kind, _price(kind, cell))


## What a click on the cell would cost: on an own lantern, its next tier.
func _price(kind: String, cell: Vector2i) -> int:
	match kind:
		"underground_lantern":
			return Lantern.cost_for(true, 1)
		"lantern":
			var standing := PlacementRules.structure_at(pc._grid, cell) as Lantern
			return Lantern.cost_for(false, standing.tier + 1 if standing != null else 1)
	return FactionManager.get_structure_cost(GameManager.Team.PLAYER, kind)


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
	var cost: int = FactionManager.get_structure_cost(GameManager.Team.PLAYER, kind)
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


## Validates and executes a lantern placement (or in-place tier upgrade when
## the cell already holds an own surface lantern). Takes the price and spawns
## the structure on success. Public so the HUD, tests, and (later) the AI can
## share one code path.
func try_place_lantern(kind: String, world_pos: Vector2) -> bool:
	var cell: Vector2i = pc._grid.world_to_grid(world_pos)
	var err: String = _placement_error(kind, cell)
	if err != "":
		pc._commands._reject_command("build", err, world_pos)
		return false
	var team: GameManager.Team = GameManager.Team.PLAYER
	# In-place upgrade: T1 -> T2 -> T3 at the same location.
	if kind == "lantern":
		var existing: Node2D = PlacementRules.structure_at(pc._grid, cell)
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
