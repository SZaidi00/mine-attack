extends GutTest

# Touch camera on the 3D rig: finger pan moves the focus with the ground,
# pinch changes the dolly, and edge-pan stays off under touch.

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
	for i in range(5):
		await get_tree().process_frame


func after_all() -> void:
	PlatformInfo.touch_override = -1
	_shell.free()
	var sim: Node = get_node_or_null("/root/Main")
	if sim != null:
		sim.free()
	GameManager.clear_map_seed()


func _center() -> Vector2:
	return get_viewport().get_visible_rect().size * 0.5


func test_finger_pan_drags_the_ground_point() -> void:
	_shell.call("pose_camera", _shell.get("_focus"), 10.0)
	await get_tree().process_frame
	var c := _center()
	var before: Vector3 = _shell.get("_focus")
	var ground_a: Vector3 = _shell.call("_terrain_point_at", c)
	_shell.call("touch_pan", c, c + Vector2(-200, 0))
	var after: Vector3 = _shell.get("_focus")
	assert_gt(after.x, before.x, "dragging left moves the view right")
	await get_tree().process_frame
	await get_tree().process_frame
	var ground_b: Vector3 = _shell.call("_terrain_point_at", c + Vector2(-200, 0))
	assert_almost_eq(ground_b.x, ground_a.x, 0.4, "the touched ground stays (roughly) under the finger")


func test_pinch_changes_dolly() -> void:
	_shell.call("pose_camera", _shell.get("_focus"), 10.0)
	_shell.call("touch_zoom", _center(), 1.25)
	assert_lt(float(_shell.get("_dolly")), 10.0, "spread fingers zoom in")
	_shell.call("touch_zoom", _center(), 0.5)
	assert_gt(float(_shell.get("_dolly")), 10.0, "pinched fingers zoom out")


func test_edge_pan_is_off_under_touch() -> void:
	PlatformInfo.touch_override = 1
	get_viewport().warp_mouse(Vector2(1, 1))
	assert_eq(_shell.call("_edge_pan_dir"), Vector2.ZERO, "a resting finger at the edge doesn't pan")
	PlatformInfo.touch_override = -1
