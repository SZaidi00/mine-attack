class_name PlayerTouch
extends RefCounted
## Touch control scheme for phones/tablets (PlatformInfo.touch_controls_enabled):
##
##   tap own unit / structure .... select it (tap empty ground with nothing
##                                 selected clears the selection)
##   tap anywhere else ........... context order for the selection (move,
##                                 attack, mine, repair — like a right-click)
##   one-finger drag ............. pan the camera
##   two fingers ................. pinch to zoom, drag to pan
##   long-press, then drag ....... box-select (the selection box appears once
##                                 the press is recognized; a light buzz confirms)
##   long-press, release ......... clear the selection
##
## Armed modes (build placement, rally, spawn point, attack-move) and direct
## control keep consuming the emulated left-click exactly as on desktop, so
## a tap places / orders there; the HUD's touch bar supplies Cancel.

## Finger travel (logical px) that still counts as a tap.
const TAP_SLOP := 18.0
## Hold time before a still finger becomes a long-press (box select).
const LONG_PRESS_SEC := 0.45
const LONG_PRESS_VIBRATE_MS := 25

enum Gesture { NONE, PENDING, PAN, LONG_PRESS, BOX, PINCH }

var pc: PlayerController
var gesture: Gesture = Gesture.NONE
## Finger index -> current logical position.
var _touches: Dictionary = {}
var _start_pos := Vector2.ZERO
var _held := 0.0


func _init(p: PlayerController) -> void:
	pc = p


## Raw touch events from PlayerController._unhandled_input. Returns true when
## consumed. Only ScreenTouch/ScreenDrag are handled; the emulated mouse
## stream is filtered out by the controller while this scheme is idle.
func handle_event(event: InputEvent) -> bool:
	if event is InputEventScreenTouch:
		if event.pressed:
			_on_down(event.index, event.position)
		else:
			_on_up(event.index, event.position)
		return true
	if event is InputEventScreenDrag:
		_on_drag(event.index, event.position)
		return true
	return false


## Per-frame: promotes a still, held finger to a long-press.
func process(delta: float) -> void:
	if gesture != Gesture.PENDING:
		return
	_held += delta
	if _held >= LONG_PRESS_SEC:
		gesture = Gesture.LONG_PRESS
		_show_box(_start_pos, _start_pos)
		if PlatformInfo.is_mobile():
			Input.vibrate_handheld(LONG_PRESS_VIBRATE_MS)


## Drop any gesture in flight (e.g. an armed mode started mid-touch).
func reset() -> void:
	_touches.clear()
	gesture = Gesture.NONE
	_hide_box()


func _on_down(index: int, pos: Vector2) -> void:
	# The GUI handles the emulated click on HUD buttons but lets the raw
	# ScreenTouch through, so a finger landing on any interactive control is
	# not ours: never a tap order, pan or pinch on the battlefield.
	if gui_control_at(pc.get_tree().root, pos) != null:
		return
	_touches[index] = pos
	if _touches.size() == 1:
		gesture = Gesture.PENDING
		_start_pos = pos
		_held = 0.0
	else:
		# A second finger always means camera control, whatever came before.
		gesture = Gesture.PINCH
		_hide_box()


func _on_drag(index: int, pos: Vector2) -> void:
	if not _touches.has(index):
		return
	if gesture == Gesture.PINCH and _touches.size() >= 2:
		var keys: Array = _touches.keys()
		var a_old: Vector2 = _touches[keys[0]]
		var b_old: Vector2 = _touches[keys[1]]
		_touches[index] = pos
		var a_new: Vector2 = _touches[keys[0]]
		var b_new: Vector2 = _touches[keys[1]]
		var old_dist: float = a_old.distance_to(b_old)
		var new_dist: float = a_new.distance_to(b_new)
		var old_mid: Vector2 = (a_old + b_old) * 0.5
		var new_mid: Vector2 = (a_new + b_new) * 0.5
		if old_dist > 1.0 and new_dist > 1.0:
			pc.touch_zoom(new_mid, new_dist / old_dist)
		pc.touch_pan(old_mid, new_mid)
		return
	var prev: Vector2 = _touches[index]
	_touches[index] = pos
	match gesture:
		Gesture.PENDING:
			if pos.distance_to(_start_pos) > TAP_SLOP:
				gesture = Gesture.PAN
				pc.touch_pan(_start_pos, pos)
		Gesture.PAN:
			pc.touch_pan(prev, pos)
		Gesture.LONG_PRESS, Gesture.BOX:
			gesture = Gesture.BOX
			_show_box(_start_pos, pos)


func _on_up(index: int, pos: Vector2) -> void:
	if not _touches.has(index):
		return
	_touches.erase(index)
	if not _touches.is_empty():
		# Lifting one finger of a pinch keeps the gesture alive until the
		# last finger leaves, so the remaining finger can't turn into a tap.
		return
	var finished: Gesture = gesture
	gesture = Gesture.NONE
	_hide_box()
	match finished:
		Gesture.PENDING:
			tap(pos)
		Gesture.LONG_PRESS:
			pc._selection._select_units([])
		Gesture.BOX:
			if pos.distance_to(_start_pos) > TAP_SLOP:
				pc._selection._box_select(_start_pos, pos)
			else:
				pc._selection._select_units([])


## A tap: select what's under the finger, or order the selection there.
func tap(screen_pos: Vector2) -> void:
	var selected: Array = pc._selected_units.filter(func(u): return is_instance_valid(u))
	var world_pos: Vector2 = pc._commands._screen_to_world(screen_pos)
	if selected.is_empty():
		# With the base selected a tap on the ground or the mine sets a rally;
		# units and structures still get selected.
		if pc.is_base_selected() and pc._selection._unit_at(world_pos) == null \
				and pc._selection._own_structure_at(world_pos) == null:
			# Tapping the base again closes it instead of clearing its rallies.
			if pc._selection._building_at(world_pos) == pc._selected_base:
				pc._selection._select_units([])
			else:
				pc._commands.set_rally_at(world_pos)
			return
		pc._selection._single_select(screen_pos)
		return
	var own: Unit = pc._selection._unit_at(world_pos)
	# Tapping an own unit selects it (a double-tap picks its whole type).
	if own != null and own.team == GameManager.Team.PLAYER:
		pc._selection._single_select(screen_pos)
		return
	pc._commands._issue_command(screen_pos, false)


## The topmost-found visible Control under `pos` that takes mouse input
## (mouse_filter STOP/PASS), searched through CanvasLayers and the plain
## Node/Node3D scaffolding that can hold them. Null if none.
static func gui_control_at(node: Node, pos: Vector2) -> Control:
	for i in range(node.get_child_count() - 1, -1, -1):
		var child: Node = node.get_child(i)
		if child is Control:
			var c := child as Control
			if not c.is_visible_in_tree():
				continue
			var inner: Control = gui_control_at(c, pos)
			if inner != null:
				return inner
			if c.mouse_filter != Control.MOUSE_FILTER_IGNORE and c.get_global_rect().has_point(pos):
				return c
		elif child is CanvasLayer:
			if not (child as CanvasLayer).visible:
				continue
			var hit: Control = gui_control_at(child, pos)
			if hit != null:
				return hit
		elif not (child is VisualInstance3D or child is GPUParticles2D or child is Sprite2D):
			# Plain Nodes and Node2D/Node3D roots (Main, the 3D shell) may hold
			# CanvasLayers; meshes, particles and sprites never do.
			var deeper: Control = gui_control_at(child, pos)
			if deeper != null:
				return deeper
	return null


func _show_box(a: Vector2, b: Vector2) -> void:
	var box: ColorRect = pc.selection_box
	if box == null:
		return
	box.position = Vector2(minf(a.x, b.x), minf(a.y, b.y))
	box.size = (a - b).abs()
	box.visible = true


func _hide_box() -> void:
	if pc.selection_box != null:
		pc.selection_box.visible = false
