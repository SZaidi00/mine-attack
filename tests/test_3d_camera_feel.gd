extends GutTest

# Stage 1 camera feel (roadmap/ux-overhaul): smooth zoom, ramped edge pan on
# the viewport (ultrawide-aware), zoom vignette, Home/End jump glides.

const MAIN_3D := preload("res://scripts/three_d/main_3d.gd")

var _shell: Node


func before_all() -> void:
	seed(12345)
	GameManager.set_map_seed(7)
	_shell = load("res://scenes/main_3d.tscn").instantiate()
	get_tree().root.add_child(_shell)
	for i in range(60):
		await get_tree().process_frame
		if get_node_or_null("/root/Main") != null:
			break
	get_tree().current_scene = get_node_or_null("/root/Main")
	get_viewport().warp_mouse(get_viewport().get_visible_rect().size * 0.5)
	await get_tree().process_frame


func after_all() -> void:
	_shell.free()
	var sim: Node = get_node_or_null("/root/Main")
	if sim != null:
		sim.free()
	GameManager.clear_map_seed()


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


func test_edge_pan_is_zero_in_the_interior() -> void:
	var v: Vector2 = MAIN_3D.edge_pan_vector(Vector2(960, 540), Vector2(1920, 1080))
	assert_eq(v, Vector2.ZERO)


func test_edge_pan_ramps_toward_the_border() -> void:
	var view := Vector2(1920, 1080)
	var margin: float = maxf(MAIN_3D.EDGE_PAN_MARGIN, view.x * MAIN_3D.EDGE_PAN_MARGIN_FRACTION)
	var inner: Vector2 = MAIN_3D.edge_pan_vector(Vector2(view.x - margin + 1.0, 540), view)
	var border: Vector2 = MAIN_3D.edge_pan_vector(Vector2(view.x, 540), view)
	assert_gt(inner.x, 0.0, "inside the zone pans right")
	assert_almost_eq(inner.x, MAIN_3D.EDGE_PAN_MIN_STRENGTH, 0.05, "starts at the minimum strength")
	assert_almost_eq(border.x, 1.0, 0.001, "full speed at the border")
	assert_eq(border.y, 0.0)


func test_edge_pan_margin_grows_on_ultrawide() -> void:
	# 3440 wide: 1.2% = ~41 px, so a cursor 35 px from the edge still pans,
	# while on 1920 (24 px floor) it would not.
	var ultra: Vector2 = MAIN_3D.edge_pan_vector(Vector2(3440 - 35, 700), Vector2(3440, 1440))
	var hd: Vector2 = MAIN_3D.edge_pan_vector(Vector2(1920 - 35, 500), Vector2(1920, 1080))
	assert_gt(ultra.x, 0.0)
	assert_eq(hd.x, 0.0)


func test_edge_pan_corner_and_outside() -> void:
	var corner: Vector2 = MAIN_3D.edge_pan_vector(Vector2(0, 0), Vector2(1920, 1080))
	assert_almost_eq(corner.x, -1.0, 0.001)
	assert_almost_eq(corner.y, -1.0, 0.001)
	assert_eq(MAIN_3D.edge_pan_vector(Vector2(-5, 100), Vector2(1920, 1080)), Vector2.ZERO)


func test_vignette_strength_ramps_with_dolly() -> void:
	assert_eq(ZoomVignette.strength_for_dolly(3.0), 0.0)
	assert_eq(ZoomVignette.strength_for_dolly(ZoomVignette.RAMP_START), 0.0)
	assert_almost_eq(ZoomVignette.strength_for_dolly(ZoomVignette.RAMP_END), 1.0, 0.001)
	assert_gt(ZoomVignette.strength_for_dolly(12.0), 0.0)


func test_smooth_zoom_eases_to_target_and_accumulates() -> void:
	await _frames(5)
	_shell.call("pose_camera", _shell.get("_focus"), 8.0)
	_shell.set("_zoom_target", -1.0)
	_shell.call("_request_zoom", null, 1.1)
	_shell.call("_request_zoom", null, 1.1)
	var target: float = float(_shell.get("_zoom_target"))
	assert_almost_eq(target, 8.0 * 1.1 * 1.1, 0.001, "ticks accumulate on the target")
	assert_almost_eq(float(_shell.get("_dolly")), 8.0, 0.001, "dolly does not jump on the wheel event")
	await _frames(3)
	var mid: float = float(_shell.get("_dolly"))
	assert_gt(mid, 8.0, "dolly started moving")
	await get_tree().create_timer(2.0).timeout
	assert_almost_eq(float(_shell.get("_dolly")), target, 0.01, "dolly settles on the target")
	assert_lt(float(_shell.get("_zoom_target")), 0.0, "zoom goes idle once settled")


func test_smooth_zoom_respects_the_dolly_clamp() -> void:
	_shell.call("pose_camera", _shell.get("_focus"), 15.5)
	for i in range(10):
		_shell.call("_request_zoom", null, 1.1)
	assert_almost_eq(float(_shell.get("_zoom_target")), 16.0, 0.001)


func test_home_glides_to_the_player_base() -> void:
	# Headless mouse parks in a corner: stop _process so edge pan can't cancel the glide.
	_shell.set_process(false)
	_shell.call("pose_camera", Vector3(5.0, 0.0, 2.0), 10.0)
	_shell.call("jump_to_base")
	await get_tree().create_timer(0.6).timeout
	var base: Node2D = get_tree().root.get_node("Main/World/PlayerBuilding")
	var focus: Vector3 = _shell.get("_focus")
	var expected: Vector3 = _shell.call("_to_ground", base.global_position)
	assert_almost_eq(focus.x, expected.x, 0.05)
	assert_almost_eq(focus.z, expected.z, 0.05)
	_shell.set_process(true)


func test_end_jumps_to_the_last_alert_and_is_a_noop_without_one() -> void:
	_shell.set_process(false)
	var hud: Node = get_tree().root.get_node("Main/UI/HUD")
	hud.set("last_threat_pos", null)
	_shell.call("pose_camera", Vector3(1.0, 0.0, 1.0), 10.0)
	_shell.call("jump_to_last_alert")
	await _frames(5)
	assert_almost_eq((_shell.get("_focus") as Vector3).x, 1.0, 0.001, "no alert, no movement")
	var target := Vector2(300.0, 120.0)
	hud.set("last_threat_pos", target)
	_shell.call("jump_to_last_alert")
	await get_tree().create_timer(0.6).timeout
	var expected: Vector3 = _shell.call("_to_ground", target)
	assert_almost_eq((_shell.get("_focus") as Vector3).x, expected.x, 0.05)
	_shell.set_process(true)
