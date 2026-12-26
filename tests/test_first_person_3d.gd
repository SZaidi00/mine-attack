extends GutTest

# First-person mode under the 3D shell: the camera sits in the avatar's head,
# the overview layers are gone, tunnels get their first-person height, and all
# of it is handed back when the mode ends.

var _root3d: Node3D
var _main: Node
var _director: FirstPersonDirector
var _view: FirstPersonView
var _camera: Camera3D


func before_all() -> void:
	seed(12345)
	GameManager.set_map_seed(12345)
	GameManager.reset()
	EconomyManager.reset()
	GameManager.set_world_profile_request("wide")
	GameManager.set_first_person_mode(true)
	_root3d = load("res://scenes/main_3d.tscn").instantiate()
	get_tree().root.add_child(_root3d)
	get_tree().current_scene = _root3d
	for i in range(6):
		await get_tree().process_frame
	_main = get_tree().root.get_node("Main")
	_director = _main.get_node("FirstPersonDirector")
	_director.commander.set_process(false)
	_main.get_node("AIController").set_process(false)
	_view = _director.get_node_or_null("FirstPersonView")
	_camera = Presentation3D.rig_camera(get_tree())
	if _view != null:
		_view.autopilot = true


func after_all() -> void:
	if is_instance_valid(_main):
		_main.free()
	if is_instance_valid(_root3d):
		_root3d.free()
	GameManager.set_first_person_mode(false)
	GameManager.set_world_profile_request("")
	GameManager.reset()
	EconomyManager.reset()
	GameManager.clear_map_seed()
	assert_eq(Presentation3D.rock_height, Presentation3D.ROCK_HEIGHT, "the RTS view gets its own rock height back")


func _frames(count: int) -> void:
	for i in range(count):
		await get_tree().process_frame


func test_view_and_hud_exist() -> void:
	assert_not_null(_view, "the 3D shell gets a first-person view")
	assert_not_null(_view.hud)
	assert_true(_view.drives_camera())
	assert_eq(Presentation3D.rock_height, Constants.FP_ROCK_HEIGHT)


func test_camera_is_at_eye_height_looking_where_you_face() -> void:
	_view._yaw = 0.0
	_view._pitch = 0.0
	await _frames(20)
	var unit := _director.avatar.unit
	var at := Presentation3D.to_3d(unit.global_position)
	assert_almost_eq(_camera.global_position.x, at.x, 0.05)
	assert_almost_eq(_camera.global_position.z, at.z, 0.05)
	assert_between(_camera.global_position.y, 0.2, 1.5)
	assert_almost_eq(-_camera.global_basis.z.z, -1.0, 0.05, "yaw 0 looks north (-Z)")
	assert_almost_eq(_director.avatar.facing, Vector2.UP, Vector2(0.01, 0.01), "and the sim faces the same way")


func test_mouse_right_turns_right() -> void:
	_view._yaw = 0.0
	_view.look(Vector2(200, 0))
	await _frames(1)
	assert_gt(_director.avatar.facing.x, 0.0)


func test_rts_hud_is_put_away() -> void:
	await _frames(3)
	var hud: Control = _main.get_node("UI/HUD")
	for child in hud.get_children():
		if child is CanvasItem and not _view.hud._KEPT_RTS_NODES.has(String(child.name)) and not _view.hud._is_banner(child):
			assert_false(child.visible, "%s is an RTS panel" % child.name)


func test_own_body_is_not_drawn_in_the_camera() -> void:
	await _frames(3)
	var found := false
	for proxy in _root3d.find_children("*", "", true, false):
		if proxy is UnitProxy3D and proxy.unit == _director.avatar.unit:
			found = true
			assert_false(proxy.visible, "the camera is inside this body")
	assert_true(found, "the avatar does have a proxy")


func test_ladder_swaps_the_layer_and_back() -> void:
	_director.avatar.unit.global_position = _director.mine_entry().get_ladder_top()
	_director.use_ladder()
	await _frames(3)
	assert_true(_main.get_node("PlayerController").is_underground_view())
	_director.use_ladder()
	await _frames(3)
	assert_false(_main.get_node("PlayerController").is_underground_view())


func test_down_hands_the_camera_to_the_battlefield_rig() -> void:
	_director.avatar.unit.take_damage(99999)
	await _frames(5)
	assert_false(_view.drives_camera())
	assert_false(_view.hands.visible)
	assert_true(_view.hud._down_panel.visible)
	_director._process(Constants.FP_RESPAWN_MINER_MAX)
	await _frames(3)
	assert_true(_view.drives_camera(), "and takes it back on respawn")
	assert_true(_view.hands.visible)


func test_armory_opens_only_at_the_keep() -> void:
	_director.avatar.unit.global_position = _director.keep_spawn_point()
	_view.interact()
	assert_true(_view.armory_open)
	_view.interact()
	assert_false(_view.armory_open)


func test_armory_shows_what_the_pick_costs_you() -> void:
	var row: Dictionary = _view.hud._pick_row
	_director.pick_level = 1
	_director.purse = 60
	_director._reach_counted_at = -999.0
	_view.hud._refresh_armory()
	assert_eq(row.price.text, str(Constants.FP_PICK_PRICE[2]))
	assert_true(row.button.disabled, "not enough yet")
	# The upper mine is dug out: the 60 coins have to do.
	_director._reach_level = 1
	_director._reach_counted_at = GameManager.match_time
	_director._reach_gold = 0
	_view.hud._refresh_armory()
	assert_eq(row.price.text, "60")
	assert_false(row.button.disabled)
	assert_string_contains(row.detail.text, "commander pays")
	_director.purse = 0
	_view.hud._refresh_armory()
	assert_eq(row.price.text, "Free")
	assert_false(row.button.disabled)
	_director.pick_level = 3
	_view.hud._refresh_armory()
	assert_eq(row.price.text, "Best")
	assert_true(row.button.disabled)
	_director.pick_level = 1
	_director._reach_counted_at = -999.0


func test_settings_can_open_from_the_pause_menu() -> void:
	var hud: Control = _main.get_node("UI/HUD")
	var panel := PanelContainer.new()
	hud.add_child(panel)
	await _frames(2)
	assert_false(panel.visible, "RTS panels are hidden in play")
	get_tree().paused = true
	panel.visible = true
	await _frames(2)
	assert_true(panel.visible, "but usable while paused")
	get_tree().paused = false
	panel.free()
