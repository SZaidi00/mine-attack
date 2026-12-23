class_name PlayerController
extends Node

const _Constants = preload("res://scripts/autoload/constants.gd")
const _REJECT_POPUP: PackedScene = preload("res://scenes/effects/reject_popup.tscn")
const _LANTERN_SCENE: PackedScene = preload("res://scenes/lantern.tscn")

const PlayerSelection := preload("res://scripts/controllers/player_selection.gd")
const PlayerCommands := preload("res://scripts/controllers/player_commands.gd")
const PlayerCamera := preload("res://scripts/controllers/player_camera.gd")
const PlayerBuildPlacement := preload("res://scripts/controllers/player_build_placement.gd")

enum ViewMode { SURFACE, UNDERGROUND }
signal view_mode_changed(mode: ViewMode)

@export var camera: Camera2D
@export var selection_box: ColorRect

var _selected_units: Array = []
var _selected_structures: Array = []
## The player's own base while it is selected (right-click sets rallies).
var _selected_base: Node2D = null
## Last enemy unit left-clicked for inspection — enemies can't be selected,
## but the HUD top bar shows the inspected unit's name and live HP.
var _inspected_enemy: Unit = null
var _drag_start: Vector2 = Vector2.ZERO
var _is_dragging: bool = false
var _camera_speed: float = 600.0
var _zoom_min: float = 0.65
var _zoom_max: float = 2.0
# User wheel-zoom factor around the resolution-adaptive base zoom (1.0 default).
var _zoom_factor: float = 1.0

@onready var _grid: GridWorld = get_node("/root/Main/World/GridWorld")

var _view_mode: ViewMode = ViewMode.SURFACE
# Neutral default only: the real bookmark is computed in _ready (after the
# world profile was applied in main.gd's _enter_tree) by
# _camera_helper._init_view_positions() from the authored camera position.
var _last_surface_cam_pos: Vector2 = Vector2.ZERO
var _last_underground_cam_pos: Vector2 = Vector2(0, 400)
# Camera slide target after a view toggle (INF = not sliding).
var _view_slide_target: Vector2 = Vector2.INF
# Screen shake strength, decaying to 0; driven by building damage/destruction.
var _shake_strength: float = 0.0
# Rally stance armed: the next left-click sets the rally point for all fighters.
var _rally_armed: bool = false
# Spawn-point placement armed: the next left-click sets the building's spawn
# point (HUD "Set Spawn" button). Right-click or Esc cancels.
var _spawn_point_armed: bool = false
# Attack-move armed: the next left-click issues an attack-move order for the
# selected fighters. Toggled by the attack_move action (Q).
var _attack_move_armed: bool = false
# Control groups (Ctrl+1-9 assign, Alt+1-9 recall): digit int -> Array of units.
var _control_groups: Dictionary = {}
# Persistent army mode set by the Attack/Defend/Garrison buttons: newly
# trained fighters automatically receive this order when they spawn.
var _current_stance: String = "defend"
# Group formation for plain move / attack-move orders to 3+ fighters
# (F cycles line -> column -> spread). Queued Shift orders always use exact
# clicked positions — formations never apply to them.
var _formation_mode: String = "line"
# Lantern placement mode (Revamp Phase 1): "" when inactive, otherwise
# "lantern" (surface) or "underground_lantern". A ghost sprite follows the
# cursor — green where placement is valid, red where it is not.
var _build_mode: String = ""
var _build_ghost: Node2D = null

var _selection: PlayerSelection
var _commands: PlayerCommands
var _camera_helper: PlayerCamera
var _build_placement: PlayerBuildPlacement
var workers: PlayerWorkers
## "Play as a unit" (V): direct control of one selected unit.
var possession: PlayerPossession
## Phone/tablet gestures (tap / drag-pan / pinch / long-press box select).
var touch: PlayerTouch


func _init() -> void:
	possession = PlayerPossession.new(self)
	touch = PlayerTouch.new(self)
	_selection = PlayerSelection.new(self)
	_commands = PlayerCommands.new(self)
	_camera_helper = PlayerCamera.new(self)
	_build_placement = PlayerBuildPlacement.new(self)
	workers = PlayerWorkers.new(self)


func _ready() -> void:
	# The camera export is assigned in main.tscn, but scene exports resolved
	# from NodePaths can be null in some contexts (e.g. headless harnesses) —
	# fall back to the well-known path instead of dying silently.
	if camera == null:
		camera = get_node_or_null("/root/Main/Camera2D")
	if selection_box:
		selection_box.visible = false
		# The box is purely visual: it must never consume mouse events, or a
		# drag-release landing inside it would be swallowed by the GUI and
		# _unhandled_input would never finish the selection.
		selection_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_camera_helper._init_view_positions()
	_connect_building_shake()
	_connect_building_spawns()
	_camera_helper._apply_zoom()
	get_window().size_changed.connect(_camera_helper._apply_zoom)
	call_deferred("_validate_setup")


## Newly trained player fighters automatically receive the current stance mode
## (Attack/Defend/Garrison) as soon as they leave the building.
func _connect_building_spawns() -> void:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.get("team") == GameManager.Team.PLAYER and b.has_signal("unit_spawned"):
			b.unit_spawned.connect(_on_fighter_spawned)


func _on_fighter_spawned(unit: Node2D) -> void:
	var data = unit.get("data")
	if data == null or not data.is_fighter:
		return  # Miners auto-enter the mine and engineers auto-seek repairs, regardless of stance.
	match _current_stance:
		"attack":
			var enemy_building: Node2D = _enemy_building()
			if enemy_building:
				unit.attack_building(enemy_building)
		"garrison":
			unit.garrison_home()
		# "defend" needs no order: a fresh fighter already holds its spawn post.


## Screen shake (Phase 8): small rumble on every building hit, a big one when
## either building falls.
func _connect_building_shake() -> void:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.has_signal("hp_changed"):
			b.hp_changed.connect(_on_building_shake_hit)
		if b.has_signal("destroyed"):
			b.destroyed.connect(_on_building_shake_destroyed)


func _on_building_shake_hit(_current: int, _maximum: int) -> void:
	_shake_strength = maxf(_shake_strength, 3.0)


func _on_building_shake_destroyed(_team: GameManager.Team) -> void:
	_shake_strength = maxf(_shake_strength, 20.0)


## External shake trigger (Revamp Phase 4: lava warning/rise, cave-ins).
func add_shake(strength: float) -> void:
	_shake_strength = maxf(_shake_strength, strength)


func _player_mine_entry() -> Node2D:
	for entry in get_tree().get_nodes_in_group("mine_entries"):
		if entry.get("team") == GameManager.Team.PLAYER:
			return entry
	return null


func _enemy_building() -> Node2D:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.get("team") != GameManager.Team.PLAYER:
			return b
	return null


## Phase 1 startup validation: fail loudly when the scene or groups the
## command pipeline depends on are missing, instead of at the first click.
func _validate_setup() -> void:
	var problems: Array[String] = []
	var buildings: Array = get_tree().get_nodes_in_group("buildings")
	if buildings.size() < 2:
		problems.append("expected 2 nodes in 'buildings' group, found %d" % buildings.size())
	var entries: Array = get_tree().get_nodes_in_group("mine_entries")
	if entries.size() < 2:
		problems.append("expected 2 nodes in 'mine_entries' group, found %d" % entries.size())
	for path in ["/root/Main/World/GridWorld", "/root/Main/Units", "/root/Main/Projectiles", "/root/Main/Camera2D"]:
		if get_node_or_null(path) == null:
			problems.append("missing node " + path)
	for b in buildings:
		if not b.has_method("get_bounds_rect"):
			problems.append("building %d lacks get_bounds_rect()" % b.get_instance_id())
	for b in buildings:
		if not b.is_in_group("buildings"):
			problems.append("building %d missing 'buildings' group" % b.get_instance_id())
	if problems.is_empty():
		DebugLog.log_command("PlayerController", "startup validation", "OK")
	for p in problems:
		push_error("PlayerController startup validation: " + p)
		DebugLog.log_reject("PlayerController", "startup validation", p)


func _process(_delta: float) -> void:
	_build_placement._update_ghost()
	if is_touch_armed():
		touch.reset()
	touch.process(_delta)
	possession.process(_delta)
	_camera_helper._process_camera(_delta)


func _unhandled_input(event: InputEvent) -> void:
	if not GameManager.game_active:
		return

	# Touch scheme: while no mode is armed, raw finger events drive selection,
	# orders and the camera, and the emulated mouse copy of the same touch is
	# dropped so it can't start a box select or a second order. Armed modes
	# and direct control keep the emulated left-click (a tap places/orders).
	if PlatformInfo.touch_controls_enabled() and _handle_touch_input(event):
		return

	# Lantern placement mode: left-click confirms (stays active on an invalid
	# spot so the player can adjust), right-click or Esc cancels. Swallowed
	# either way so no selection/command leaks through.
	if _build_mode != "":
		_build_placement._handle_input(event)
		return

	# Rally placement mode: left-click places the point (standard command-card
	# UX), right-click cancels. Swallow the input either way.
	if _rally_armed:
		_commands._handle_rally_input(event)
		return

	# Spawn-point placement mode: left-click places the point on a surface
	# cell, right-click or Esc cancels. Swallow the input either way.
	if _spawn_point_armed:
		_commands._handle_spawn_point_input(event)
		return

	# Direct control (V): toggle; while a unit is possessed, left-click acts,
	# Space strikes and Esc releases (the rest of the hotkeys still work).
	if event.is_action_pressed(_Constants.INPUT_POSSESS_UNIT):
		toggle_possession()
		get_viewport().set_input_as_handled()
		return
	if possession.is_active() and _handle_possessed_input(event):
		get_viewport().set_input_as_handled()
		return

	# Control groups: raw digit keys with Ctrl (assign) / Alt (recall), checked
	# before the action chain so they can't fall through to the train_* hotkeys
	# (digits 1-8 are bound there). Intentionally not remappable.
	if event is InputEventKey and event.pressed and not event.echo \
			and (event.ctrl_pressed or event.alt_pressed) \
			and event.keycode >= KEY_1 and event.keycode <= KEY_9:
		_handle_control_group_key(event)
		return

	# Attack-move (Q): arm only with a fighter selected; the next left-click
	# issues the order, right-click/Esc cancels (see the armed block below).
	if event.is_action_pressed(_Constants.INPUT_ATTACK_MOVE):
		_toggle_attack_move_arm()
		return

	# Formation mode (F): cycles line -> column -> spread for group moves.
	if event.is_action_pressed(_Constants.INPUT_CYCLE_FORMATION):
		_cycle_formation()
		return

	if _attack_move_armed:
		_commands._handle_attack_move_input(event)
		return

	if event.is_action_pressed(_Constants.INPUT_SELECT):
		_drag_start = get_viewport().get_mouse_position()
		_is_dragging = true
		if selection_box:
			selection_box.position = _drag_start
			selection_box.size = Vector2.ZERO
			selection_box.visible = true
	elif event.is_action_released(_Constants.INPUT_SELECT):
		if _is_dragging:
			var end: Vector2 = get_viewport().get_mouse_position()
			if end.distance_to(_drag_start) < 8:
				_selection._single_select(_drag_start)
			else:
				_selection._box_select(_drag_start, end)
			_is_dragging = false
			if selection_box:
				selection_box.visible = false
	elif event.is_action_pressed(_Constants.INPUT_COMMAND):
		var shift_queued: bool = event is InputEventMouseButton and event.shift_pressed
		_commands._issue_command(get_viewport().get_mouse_position(), shift_queued)
	elif event.is_action_pressed(_Constants.INPUT_SELECT_ALL):
		_selection._select_units(get_tree().get_nodes_in_group("player"))
	elif event.is_action_pressed(_Constants.INPUT_SELECT_MINERS):
		_selection._select_units(_selection._filter_miners(get_tree().get_nodes_in_group("player")))
	elif event.is_action_pressed(_Constants.INPUT_SELECT_IDLE_MINERS):
		select_idle_miners()
	elif event.is_action_pressed(_Constants.INPUT_SELECT_FIGHTERS):
		_selection._select_units(_selection._filter_fighters(get_tree().get_nodes_in_group("player")))
	elif event.is_action_pressed(_Constants.INPUT_SELECT_DRAGONS):
		_selection._select_units(_selection._filter_dragons(get_tree().get_nodes_in_group("player")))
	elif event.is_action_pressed(_Constants.INPUT_CAMERA_ZOOM_IN):
		_camera_helper._zoom_in()
	elif event.is_action_pressed(_Constants.INPUT_CAMERA_ZOOM_OUT):
		_camera_helper._zoom_out()
	elif event.is_action_pressed(_Constants.INPUT_TRAIN_MINER):
		train_unit("miner")
	elif event.is_action_pressed(_Constants.INPUT_TRAIN_SWORDSMAN):
		train_unit("swordsman")
	elif event.is_action_pressed(_Constants.INPUT_TRAIN_ARCHER):
		train_unit("archer")
	elif event.is_action_pressed(_Constants.INPUT_TRAIN_WIZARD):
		train_unit("wizard")
	elif event.is_action_pressed(_Constants.INPUT_TRAIN_DRAGON):
		train_unit("dragon")
	elif event.is_action_pressed(_Constants.INPUT_TRAIN_PIGEON):
		train_unit("pigeon")
	elif event.is_action_pressed(_Constants.INPUT_TRAIN_ENGINEER):
		train_unit("engineer")
	elif event.is_action_pressed(_Constants.INPUT_TRAIN_CRAWLER):
		train_unit("crawler")
	elif event.is_action_pressed(_Constants.INPUT_TRAIN_SIGNATURE):
		if FactionManager.get_signature_unit(GameManager.Team.PLAYER) != "":
			train_unit(FactionManager.get_signature_unit(GameManager.Team.PLAYER))
	elif event.is_action_pressed(_Constants.INPUT_TOGGLE_VIEW):
		_camera_helper._toggle_view()
	elif event.is_action_pressed(_Constants.INPUT_TOGGLE_RESEARCH):
		var hud: HUD = get_node_or_null("/root/Main/UI/HUD")
		if hud:
			hud.toggle_research_panel()
	elif event.is_action_pressed(_Constants.INPUT_KILL_UNITS):
		kill_selected()
	elif event.is_action_pressed(_Constants.INPUT_PAUSE):
		toggle_pause()

	if _is_dragging and event is InputEventMouseMotion:
		_selection._update_selection_box(get_viewport().get_mouse_position())


## Esc / Space / the Android Back gesture: close the research panel if it is
## open, else toggle the pause menu.
func toggle_pause() -> void:
	var hud: HUD = get_node_or_null("/root/Main/UI/HUD")
	if hud != null and hud.is_research_panel_open():
		hud.toggle_research_panel()
	else:
		get_tree().paused = not get_tree().paused


## Android Back (quit_on_go_back is off in project.godot): pause in a match.
## The pause menu stays usable while paused because the HUD always processes.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and GameManager.game_active:
		toggle_pause()


# ---------- Touch ----------

## True while a mode that consumes the next (emulated) left-click is active.
func is_touch_armed() -> bool:
	return _build_mode != "" or _rally_armed or _spawn_point_armed \
			or _attack_move_armed or possession.is_active()


## Returns true when the event was consumed by the touch scheme.
func _handle_touch_input(event: InputEvent) -> bool:
	var emulated_mouse: bool = (event is InputEventMouseButton or event is InputEventMouseMotion) \
			and event.device == InputEvent.DEVICE_ID_EMULATION
	if is_touch_armed():
		# The armed handler consumes the emulated click (a tap places/orders);
		# gestures stay off until the mode ends or the touch bar cancels it.
		return false
	if emulated_mouse:
		return true
	return touch.handle_event(event)


## Touch camera pan: the ground point under `from_screen` follows the finger
## to `to_screen` (3D rig when the shell runs, else the 2D camera).
func touch_pan(from_screen: Vector2, to_screen: Vector2) -> void:
	var shell: Node3D = Presentation3D.shell(get_tree())
	if shell != null:
		shell.touch_pan(from_screen, to_screen)
	elif camera != null:
		camera.position += (from_screen - to_screen) / camera.zoom
		_view_slide_target = Vector2.INF


## Touch pinch zoom: factor > 1 means the fingers spread apart (zoom in).
func touch_zoom(screen_pos: Vector2, factor: float) -> void:
	if factor <= 0.0:
		return
	var shell: Node3D = Presentation3D.shell(get_tree())
	if shell != null:
		shell.touch_zoom(screen_pos, factor)
	elif camera != null:
		_zoom_factor = clampf(_zoom_factor * factor, _zoom_min, _zoom_max)
		_camera_helper._apply_zoom()


## Touch bar Cancel: back out of whatever is armed, else drop the selection.
func touch_cancel() -> void:
	touch.reset()
	if _build_mode != "":
		cancel_build_mode()
	elif _rally_armed:
		_rally_armed = false
	elif _spawn_point_armed:
		_spawn_point_armed = false
	elif _attack_move_armed:
		_attack_move_armed = false
	elif possession.is_active():
		possession.release()
	else:
		_selection._select_units([])
		_inspected_enemy = null


## Touch bar: arm attack-move for the selected fighters (desktop Q).
func toggle_attack_move() -> void:
	_toggle_attack_move_arm()


## Touch bar: cycle line -> column -> spread (desktop F).
func cycle_formation() -> void:
	_cycle_formation()


## HUD toast from the input layer: says why an order was turned down.
func notify(title: String, eyebrow: String = "") -> void:
	var hud := get_tree().get_first_node_in_group("hud")
	if hud != null and hud.has_method("show_toast"):
		hud.call("show_toast", title, eyebrow)


func is_base_selected() -> bool:
	return is_instance_valid(_selected_base)


## Miners standing on the surface with no work order.
func idle_miners() -> Array:
	return _selection._filter_miners(get_tree().get_nodes_in_group("player")).filter(func(u: Unit) -> bool:
		return u._state == Unit.State.IDLE and not u.is_underground and u.job == Unit.Job.NONE and not u.possessed)


## HUD "Idle miners" button / I: select them all and look at them.
func select_idle_miners() -> void:
	var idle: Array = idle_miners()
	if idle.is_empty():
		return
	_selection._select_units(idle)
	var shell: Node3D = Presentation3D.shell(get_tree())
	if shell != null:
		if is_underground_view():
			set_view(false)
		shell.call("focus_on_world", idle[0].global_position)


## Touch bar: select every living player fighter (desktop Ctrl+F).
func select_all_fighters() -> void:
	_selection._select_units(_selection._filter_fighters(get_tree().get_nodes_in_group("player")))


## Touch bar: direct-control strike (desktop Space).
func possession_strike() -> void:
	if possession.is_active():
		possession.strike()


# ---------- Direct control ----------

## V / the HUD "Take Control" button: possess the selected unit, or release.
func toggle_possession() -> bool:
	var took: bool = possession.toggle(_selected_units.filter(func(u): return is_instance_valid(u)))
	if took:
		_select_units([possession.unit])
	return took


func get_possessed_unit() -> Unit:
	return possession.unit if possession.is_active() else null


## Input while possessing. Returns true when the event was consumed.
func _handle_possessed_input(event: InputEvent) -> bool:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			possession.release()
			return true
		if event.keycode == KEY_SPACE:
			possession.strike()
			return true
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		# Left-click: the unit's context order at the cursor (like right-click).
		_commands._issue_command(get_viewport().get_mouse_position(), false)
		return true
	return false


# ---------- Public API wrappers ----------

func train_unit(unit_id: String) -> bool:
	return _commands.train_unit(unit_id)


func upgrade_miner() -> void:
	_commands.upgrade_miner()


func upgrade_fighter(unit_id: String) -> void:
	_commands.upgrade_fighter(unit_id)


func set_stance(stance: String) -> void:
	_commands.set_stance(stance)


func set_raise_mode(mode: String) -> void:
	_commands.set_raise_mode(mode)


func get_stance() -> String:
	return _current_stance


func get_formation_mode() -> String:
	return _formation_mode


func set_view(underground: bool) -> void:
	_camera_helper.set_view(underground)


func is_underground_view() -> bool:
	return _camera_helper.is_underground_view()


func get_current_view_mode() -> ViewMode:
	return _camera_helper.get_current_view_mode()


func get_selected_units() -> Array:
	return _selected_units


func get_selected_structures() -> Array:
	return _selected_structures


func kill_selected() -> void:
	_commands.kill_selected()


func is_rally_armed() -> bool:
	return _rally_armed


func is_spawn_point_armed() -> bool:
	return _spawn_point_armed


func toggle_spawn_point_armed() -> void:
	_commands.toggle_spawn_point_armed()


## Control groups: Ctrl+digit stores a snapshot of the current selection under
## that digit (even an empty one — that is how a group is cleared); Alt+digit
## recalls it, dropping units that died in the meantime.
func _handle_control_group_key(event: InputEventKey) -> void:
	var digit: int = event.keycode - KEY_0
	if event.ctrl_pressed:
		_control_groups[digit] = _selected_units.duplicate()
		DebugLog.log_command("PlayerController", "control_group_assign", "group=%d units=%d" % [digit, _control_groups[digit].size()])
	elif event.alt_pressed:
		var group: Array = _control_groups.get(digit, [])
		var living: Array = group.filter(func(u): return is_instance_valid(u))
		_selection._select_units(living)
		DebugLog.log_command("PlayerController", "control_group_recall", "group=%d units=%d" % [digit, living.size()])


## Attack-move (Q): toggle the armed state when a fighter is selected.
func _toggle_attack_move_arm() -> void:
	var fighters: Array = _selection._filter_fighters(_selected_units.filter(func(u): return is_instance_valid(u)))
	if fighters.is_empty():
		DebugLog.log_reject("PlayerController", "attack_move", "no fighters selected")
		return
	_attack_move_armed = not _attack_move_armed
	_spawn_point_armed = false
	DebugLog.log_command("PlayerController", "attack_move", "armed" if _attack_move_armed else "disarmed")


## Formation mode (F): cycles line -> column -> spread. Applies to plain
## (non-queued) group move and attack-move orders; the HUD shows the new mode.
func _cycle_formation() -> void:
	match _formation_mode:
		"line":
			_formation_mode = "column"
		"column":
			_formation_mode = "spread"
		_:
			_formation_mode = "line"
	DebugLog.log_command("PlayerController", "cycle_formation", _formation_mode)
	var hud: HUD = get_node_or_null("/root/Main/UI/HUD")
	if hud:
		hud.show_formation_mode(_formation_mode)


func start_build_placement(kind: String) -> void:
	_build_placement.start_build_placement(kind)


func is_build_mode_active() -> bool:
	return _build_placement.is_build_mode_active()


## Public cancellation hook for the HUD build tray: close the menu and the
## active ghost without requiring a right-click/Escape event.
func cancel_build_mode() -> void:
	_build_placement._cancel_build_mode()


func try_place_structure(kind: String, world_pos: Vector2) -> bool:
	return _build_placement.try_place_structure(kind, world_pos)


func try_place_lantern(kind: String, world_pos: Vector2) -> bool:
	return _build_placement.try_place_lantern(kind, world_pos)


## Backwards-compatibility wrappers: the old direct helpers now live in
## PlayerSelection, but the test suite calls them on the controller.
func _filter_dragons(units: Array) -> Array:
	return _selection._filter_dragons(units)


func _select_units(units: Array) -> void:
	_selection._select_units(units)


func _select_structures(structures: Array) -> void:
	_selection._select_structures(structures)
