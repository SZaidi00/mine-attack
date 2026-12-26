extends GutTest

# The game speed belongs to one match: whatever starts the next one (Play in
# the menu, Restart, Quit to menu) puts it back to 1x.


func after_each() -> void:
	GameManager.reset()


func test_reset_returns_to_normal_speed() -> void:
	GameManager.set_game_speed(5.0)
	assert_eq(Engine.time_scale, 5.0)
	GameManager.reset()
	assert_eq(GameManager.game_speed, 1.0)
	assert_eq(Engine.time_scale, 1.0)


func test_restart_and_quit_show_normal_speed_from_the_first_frame() -> void:
	GameManager.set_game_speed(10.0)
	GameManager.reset_after_scene_switch()  # what both pause-menu buttons call
	assert_eq(GameManager.game_speed, 1.0, "before the new match builds its speed buttons")
	for i in range(3):
		await get_tree().process_frame
	assert_eq(GameManager.game_speed, 1.0)
	assert_eq(Engine.time_scale, 1.0)


func test_a_new_match_highlights_normal_speed() -> void:
	GameManager.set_game_speed(3.0)
	GameManager.reset()
	var main: Node = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(main)
	get_tree().current_scene = main
	var hud: HUD = main.get_node("UI/HUD")
	assert_true(hud._speed_buttons[1.0].button_pressed)
	assert_false(hud._speed_buttons[3.0].button_pressed)
	main.free()
