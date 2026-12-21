extends GutTest

# Mobile touch scheme (PlayerTouch + TouchBar + PlatformInfo) on the 2D sim:
# tap select / tap order, one-finger pan, pinch zoom, long-press box select,
# emulated-mouse filtering and the on-screen Cancel.

const PLAYER: int = 0

var _main: Node
var _pc: PlayerController
var _units: Node


func before_all() -> void:
	seed(12345)
	PlatformInfo.touch_override = 1
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_pc = _main.get_node("PlayerController")
	_units = _main.get_node("Units")
	await get_tree().process_frame


func after_all() -> void:
	_main.free()
	PlatformInfo.touch_override = -1
	PlatformInfo.mobile_override = -1


func after_each() -> void:
	_pc.touch_cancel()
	_pc._selection._select_units([])
	_pc.touch.reset()


func _spawn(tres: String, pos: Vector2) -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/%s.tres" % tres).duplicate(true)
	unit.team = PLAYER
	unit.position = pos
	_units.add_child(unit)
	autofree(unit)
	return unit


func _screen(world: Vector2) -> Vector2:
	return _pc.get_viewport().get_canvas_transform() * world


func _touch(index: int, pos: Vector2, pressed: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = index
	e.position = pos
	e.pressed = pressed
	_pc._unhandled_input(e)


func _drag(index: int, pos: Vector2) -> void:
	var e := InputEventScreenDrag.new()
	e.index = index
	e.position = pos
	_pc._unhandled_input(e)


func _tap(pos: Vector2) -> void:
	_touch(0, pos, true)
	_touch(0, pos, false)


func _on_screen_point(dx: float = 0.0) -> Vector2:
	return _pc.get_viewport().get_visible_rect().size * 0.5 + Vector2(dx, 0)


func test_tap_selects_own_unit_then_orders_it() -> void:
	var cam_world: Vector2 = _pc.camera.get_screen_center_position()
	var miner := _spawn("swordsman", cam_world)
	await get_tree().process_frame
	_tap(_screen(miner.global_position))
	assert_eq(_pc.get_selected_units(), [miner], "a tap on an own unit selects it")
	_tap(_screen(miner.global_position + Vector2(96, 0)))
	assert_eq(_pc.get_selected_units(), [miner], "a tap on the ground keeps the selection")
	assert_ne(miner._state, Unit.State.IDLE, "and orders the selection there")


func test_one_finger_drag_pans_the_camera_without_selecting() -> void:
	var before: Vector2 = _pc.camera.position
	var start := _on_screen_point()
	_touch(0, start, true)
	_drag(0, start + Vector2(-40, 0))
	_drag(0, start + Vector2(-120, 0))
	_touch(0, start + Vector2(-120, 0), false)
	assert_almost_eq(_pc.camera.position.x - before.x, 120.0 / _pc.camera.zoom.x, 1.0,
		"the ground follows the finger")
	assert_eq(_pc.touch.gesture, PlayerTouch.Gesture.NONE)
	assert_eq(_pc.get_selected_units(), [], "a pan is never a tap")


func test_pinch_spreading_zooms_in() -> void:
	var before: float = _pc._zoom_factor
	var c := _on_screen_point()
	_touch(0, c - Vector2(50, 0), true)
	_touch(1, c + Vector2(50, 0), true)
	_drag(1, c + Vector2(150, 0))
	_touch(1, c + Vector2(150, 0), false)
	_touch(0, c - Vector2(50, 0), false)
	assert_gt(_pc._zoom_factor, before, "fingers apart zoom in")
	assert_eq(_pc.get_selected_units(), [], "the last finger lifting is not a tap")
	_pc._zoom_factor = before
	_pc._camera_helper._apply_zoom()


func test_long_press_drag_box_selects() -> void:
	var cam_world: Vector2 = _pc.camera.get_screen_center_position()
	var a := _spawn("swordsman", cam_world + Vector2(-40, 0))
	var b := _spawn("archer", cam_world + Vector2(40, 0))
	await get_tree().process_frame
	var start: Vector2 = _screen(cam_world + Vector2(-100, -60))
	var end: Vector2 = _screen(cam_world + Vector2(100, 60))
	_touch(0, start, true)
	_pc.touch.process(PlayerTouch.LONG_PRESS_SEC + 0.05)
	assert_eq(_pc.touch.gesture, PlayerTouch.Gesture.LONG_PRESS)
	assert_true(_pc.selection_box == null or _pc.selection_box.visible, "the box shows on recognition")
	_drag(0, end)
	_touch(0, end, false)
	var sel: Array = _pc.get_selected_units()
	assert_true(sel.has(a) and sel.has(b), "both units inside the box are selected")


func test_long_press_release_clears_the_selection() -> void:
	var u := _spawn("swordsman", _pc.camera.get_screen_center_position())
	_pc._selection._select_units([u])
	var p := _on_screen_point(200)
	_touch(0, p, true)
	_pc.touch.process(PlayerTouch.LONG_PRESS_SEC + 0.05)
	_touch(0, p, false)
	assert_eq(_pc.get_selected_units(), [])


func test_emulated_mouse_is_dropped_unless_a_mode_is_armed() -> void:
	var click := InputEventMouseButton.new()
	click.device = InputEvent.DEVICE_ID_EMULATION
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = _on_screen_point()
	assert_true(_pc._handle_touch_input(click), "idle: the touch scheme owns the finger")
	var u := _spawn("swordsman", _pc.camera.get_screen_center_position())
	_pc._selection._select_units([u])
	_pc.toggle_attack_move()
	assert_true(_pc.is_touch_armed())
	assert_false(_pc._handle_touch_input(click), "armed: the tap reaches the armed handler")


func test_cancel_backs_out_of_a_mode_then_deselects() -> void:
	var u := _spawn("swordsman", _pc.camera.get_screen_center_position())
	_pc._selection._select_units([u])
	_pc.toggle_attack_move()
	_pc.touch_cancel()
	assert_false(_pc._attack_move_armed, "first Cancel disarms attack-move")
	assert_eq(_pc.get_selected_units(), [u], "and keeps the selection")
	_pc.touch_cancel()
	assert_eq(_pc.get_selected_units(), [], "the next Cancel deselects")


func test_touch_bar_follows_the_touch_setting() -> void:
	var bar: TouchBar = _main.get_node("UI/HUD/TouchBar")
	bar.refresh()
	assert_true(bar.visible)
	PlatformInfo.touch_override = 0
	bar.refresh()
	assert_false(bar.visible, "desktop players never see it")
	PlatformInfo.touch_override = 1


func test_mobile_defaults() -> void:
	PlatformInfo.mobile_override = 1
	assert_true(PlatformInfo.is_low_power())
	assert_eq(PlatformInfo.default_ui_scale(), PlatformInfo.MOBILE_UI_SCALE)
	assert_eq(ArtStyle3D.auto_detect_quality(), ArtStyle3D.Quality.STANDARD)
	assert_false(SettingsManager.is_supported(), "no window resolution picker on phones")
	PlatformInfo.mobile_override = 0
	assert_eq(PlatformInfo.default_ui_scale(), 1.0)
	PlatformInfo.mobile_override = -1


func test_touches_on_hud_buttons_never_reach_the_battlefield() -> void:
	# The GUI takes the emulated click on a button but still passes the raw
	# ScreenTouch on to _unhandled_input, so PlayerTouch hit-tests the HUD.
	var bar: TouchBar = _main.get_node("UI/HUD/TouchBar")
	bar.refresh()
	await get_tree().process_frame
	var button: Button = bar.get_child(0)
	_touch(0, button.get_global_rect().get_center(), true)
	assert_eq(_pc.touch.gesture, PlayerTouch.Gesture.NONE, "a finger on a button is not ours")
	_touch(0, button.get_global_rect().get_center(), false)
	_touch(0, _on_screen_point(-300), true)
	assert_eq(_pc.touch.gesture, PlayerTouch.Gesture.PENDING, "open ground starts a gesture")
	_pc.touch.reset()


func test_gui_hit_test_is_cheap() -> void:
	var t0 := Time.get_ticks_usec()
	for i in range(10):
		PlayerTouch.gui_control_at(get_tree().root, _on_screen_point(-300))
	var per_call_ms := (Time.get_ticks_usec() - t0) / 10000.0
	gut.p("gui_control_at: %.2f ms per touch-down" % per_call_ms)
	assert_lt(per_call_ms, 8.0, "one scan per finger-down stays well under a frame")


func test_double_tap_selects_every_unit_of_that_type() -> void:
	var cam_world: Vector2 = _pc.camera.get_screen_center_position()
	var a := _spawn("archer", cam_world)
	var b := _spawn("archer", cam_world + Vector2(-600, 0))
	var sword := _spawn("swordsman", cam_world + Vector2(64, 0))
	var deep := _spawn("archer", cam_world + Vector2(-300, 0))
	deep.is_underground = true
	await get_tree().process_frame
	_pc._selection._last_click_unit = null
	_tap(_screen(a.global_position))
	assert_eq(_pc.get_selected_units(), [a], "first tap selects the one archer")
	_tap(_screen(a.global_position))
	var picked: Array = _pc.get_selected_units()
	assert_true(picked.has(a) and picked.has(b), "double-tap selects every surface archer")
	assert_false(picked.has(sword), "other unit types stay out")
	assert_false(picked.has(deep), "units on the other layer stay out")
