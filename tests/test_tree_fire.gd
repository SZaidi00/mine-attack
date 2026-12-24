extends GutTest

# Fire on the 3D board (TreeFire3D). Forest trees burn in the sim and the layer
# only follows: they char and stay charred until felled. Shrubs are decoration:
# they burn, char and green back after about a minute.

var _shell: Node
var _main: Node
var _detail: TerrainDetail3D
var _saved_quality: int


func before_all() -> void:
	_saved_quality = ArtStyle3D.quality
	seed(12345)
	GameManager.set_map_seed(4242)
	WeatherManager.set_weather_events_enabled(false)
	WeatherManager.set_volcano_events_enabled(false)
	WeatherManager.force_snowstorm_end()
	WeatherManager.force_volcano_end()
	_shell = load("res://scenes/main_3d.tscn").instantiate()
	get_tree().root.add_child(_shell)
	for i in range(60):
		await get_tree().process_frame
		_main = get_node_or_null("/root/Main")
		if _main != null:
			break
	get_tree().current_scene = _main
	var grid := _main.get_node("World/GridWorld") as GridWorld
	grid.set_dynamic_events_enabled(false)
	grid.set_reveal_all(GameManager.Team.PLAYER, true)
	for i in range(120):
		await get_tree().process_frame
	_detail = (_shell.get_node("World3D/Terrain3D") as Node).get("detail")


func after_all() -> void:
	WeatherManager.set_weather_events_enabled(true)
	WeatherManager.set_volcano_events_enabled(true)
	var grid: GridWorld = get_node_or_null("/root/Main/World/GridWorld") as GridWorld
	if grid != null:
		grid.set_reveal_all(GameManager.Team.PLAYER, false)
		grid.set_dynamic_events_enabled(true)
	if _shell != null:
		_shell.free()
	_main = get_node_or_null("/root/Main")
	if _main != null:
		_main.free()
	GameManager.clear_map_seed()
	ArtStyle3D.apply_quality(_saved_quality)


func after_each() -> void:
	if _detail != null and _detail.fire != null:
		# Spread can chain up to MAX_GENERATION hops; drain every generation.
		for i in range(TreeFire3D.MAX_GENERATION + 2):
			_detail.fire.advance(TreeFire3D.REGROW_END + 1.0)


## A cell with burnable brush and no tree.
func _first_tree_cell() -> Vector2i:
	for cell: Vector2i in _detail.tree_slots:
		if not _forest().has_tree(cell):
			return cell
	return Vector2i(-9999, -9999)


func _forest() -> GridForest:
	return (_main.get_node("World/GridWorld") as GridWorld).forest


func test_forest_fire_follows_the_sim() -> void:
	var cell: Vector2i = _forest().trees.keys()[0]
	assert_eq(_detail.fire.ignite_at(_detail.slot_base(_detail.tree_slots[cell][0]).origin, 0.05), 0,
		"the visual layer never lights a tree on its own")
	assert_true(_forest().ignite(cell))
	assert_eq(_detail.fire.state_of(cell), "burning", "the sim's fire shows")
	_detail.fire.advance(TreeFire3D.BURN_TIME + 1.0)
	_detail.fire.advance(TreeFire3D.REGROW_END * 2.0)
	assert_eq(_detail.fire.state_of(cell), "charred", "a burned tree stays charred")
	_forest().burning.erase(cell)
	_forest().chop(cell, Constants.FOREST_TREE_WOOD)
	assert_eq(_detail.fire.state_of(cell), "", "felling it ends the burn state")


func test_revealed_board_registers_burnable_trees() -> void:
	assert_not_null(_detail, "terrain detail is up")
	assert_not_null(_detail.fire, "the detail layer owns a TreeFire3D")
	assert_gt(_detail.tree_slots.size(), 0, "visible surface groves are tracked per cell")


func test_flame_burst_sets_nearby_trees_alight() -> void:
	var cell := _first_tree_cell()
	var at := _detail.slot_base(_detail.tree_slots[cell][0]).origin
	var proj: ProjectileProxies3D = _shell.get_node("World3D/ProjectileProxies3D")
	proj.flame_landed.emit(at, 0.25)
	assert_eq(_detail.fire.state_of(cell), "burning", "a dragon flame burst ignites the grove it lands on")


func test_low_quality_fires_burn_without_a_light() -> void:
	var fire: TreeFire3D = _detail.fire
	ArtStyle3D.quality = ArtStyle3D.Quality.POTATO
	fire._fx_pool.append(fire._build_fx())
	fire.add_child(fire._fx_pool.back())
	assert_false(fire._fx_pool.back().has_meta("light"))
	fire.ignite_at(_detail.slot_base(_detail.tree_slots[_first_tree_cell()][0]).origin, 0.3)
	fire.advance(0.1)
	ArtStyle3D.quality = _saved_quality
	assert_eq(get_errors().size(), 0, "no error for the missing light")


func test_burn_chars_then_regrows_after_a_minute() -> void:
	var cell := _first_tree_cell()
	var at := _detail.slot_base(_detail.tree_slots[cell][0]).origin
	assert_gt(_detail.fire.ignite_at(at, 0.3), 0)
	_detail.fire.advance(TreeFire3D.BURN_TIME + 1.0)
	assert_eq(_detail.fire.state_of(cell), "charred", "the fire burns out to a charred husk")
	_detail.fire.advance(TreeFire3D.REGROW_START - TreeFire3D.BURN_TIME)
	assert_eq(_detail.fire.state_of(cell), "regrowing", "after ~1 minute the tree starts coming back")
	_detail.fire.advance(TreeFire3D.REGROW_END)
	assert_eq(_detail.fire.state_of(cell), "", "fully regrown trees drop their burn state")


func test_char_look_curve() -> void:
	assert_eq(TreeFire3D.look_at_age(0.0).x, 0.0, "fresh fire has not charred yet")
	assert_almost_eq(TreeFire3D.look_at_age(30.0).x, 1.0, 0.001, "mid-burn trees are fully charred")
	assert_lt(TreeFire3D.look_at_age(30.0).y, 1.0, "charred husks sag")
	var mid := TreeFire3D.look_at_age((TreeFire3D.REGROW_START + TreeFire3D.REGROW_END) * 0.5)
	assert_between(mid.x, 0.1, 0.9, "regrowth fades the char gradually, not in one step")
	assert_eq(TreeFire3D.look_at_age(TreeFire3D.REGROW_END), Vector2(0.0, 1.0), "regrown trees are back to normal")


func test_open_snow_does_not_ignite() -> void:
	assert_eq(_detail.fire.ignite_at(Vector3(0.0, 0.0, 50.0), 0.3), 0, "no trees, no fire")


func test_chunk_rebuild_keeps_burn_state() -> void:
	var cell := _first_tree_cell()
	var at := _detail.slot_base(_detail.tree_slots[cell][0]).origin
	_detail.fire.ignite_at(at, 0.3)
	_detail.fire.advance(20.0)
	var chunk: Vector2i = _detail.tree_slots[cell][0][0]
	_detail.fire.reapply_chunk(chunk)
	assert_eq(_detail.fire.state_of(cell), "charred", "a rebuild re-applies the char instead of losing it")
