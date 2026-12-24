extends Node
## Screenshots of first-person mode, played by a script instead of a player.
##
##   xvfb-run -a godot --path . --rendering-driver opengl3 --audio-driver Dummy \
##       --fixed-fps 15 --resolution 1920x1080 res://tools/capture/first_person_capture.tscn \
##       -- --out /tmp/shots --seed 12345 [--only keep,mine,dig] [--round]
##
## Each scene stages the avatar through the director's own API, so a shot that
## looks wrong is a game problem and not a staging one.

const SCENES: Array[String] = ["keep", "armory", "gear", "mine", "dig", "soldier", "archer", "wizard", "dragon", "front", "down", "menu_pause", "crater"]

var _out: String = "/tmp/shots"
var _only: PackedStringArray = []
var _director: FirstPersonDirector
var _view: FirstPersonView


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var pinned: int = 12345
	for i in range(args.size() - 1):
		match args[i]:
			"--out":
				_out = args[i + 1]
			"--seed":
				pinned = args[i + 1].to_int()
			"--only":
				_only = args[i + 1].split(",")
	DirAccess.make_dir_recursive_absolute(_out)
	seed(pinned)
	GameManager.reset()
	EconomyManager.reset()
	FactionManager.reset()
	ResearchManager.reset()
	GameManager.set_first_person_mode(true)
	GameManager.set_endless_mode(false)
	GameManager.set_difficulty(GameManager.Difficulty.NORMAL)
	GameManager.set_world_profile_request("round" if "--round" in args or "--four" in args else "wide", 4 if "--four" in args else 3)
	GameManager.set_random_layout_request(true)
	GameManager.set_map_seed(pinned)
	FactionManager.set_player_faction("arcane")
	FactionManager.pick_random_enemy_faction()
	GameManager.roll_ai_opener()
	_run.call_deferred()


func _run() -> void:
	# Outlive the scene change: this node must not be the current scene.
	get_tree().current_scene = null
	get_tree().change_scene_to_file("res://scenes/main_3d.tscn")
	while _view == null:
		await get_tree().process_frame
		_director = get_node_or_null("/root/Main/FirstPersonDirector")
		if _director != null:
			_view = _director.get_node_or_null("FirstPersonView")
	_view.autopilot = true
	WeatherManager.events_enabled = false
	await _wait(1.5)
	for scene in SCENES:
		if _only.is_empty() or _only.has(scene):
			await call("_shot_" + scene)
	get_tree().quit()


func _wait(seconds: float) -> void:
	var left: float = seconds
	while left > 0.0:
		await get_tree().process_frame
		left -= get_process_delta_time()


func _snap(shot: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_out, shot])
	print("shot ", shot)


func _look_at(pos: Vector2, pitch: float = 0.0) -> void:
	var d: Vector2 = pos - _director.avatar.unit.global_position
	_view._yaw = atan2(-d.x, -d.y)
	_view._pitch = pitch


func _stand(pos: Vector2) -> void:
	var grid: GridWorld = _director.avatar.unit._grid
	_director.avatar.unit.global_position = grid.grid_to_world(grid.nearest_walkable_cell(grid.world_to_grid(pos), 8))


## Put on a class without the armory rules.
func _wear(id: String, pos: Vector2) -> void:
	var old: Unit = _director.avatar.unit
	_director._retire(old)
	_director.owned[id] = true
	_director.spawn_avatar(id, pos)


func _midway(share: float) -> Vector2:
	return _director.keep().global_position.lerp(_director.keep(GameManager.Team.ENEMY).global_position, share)


func _shot_keep() -> void:
	_look_at(_director.mine_entry().global_position)
	await _wait(0.8)
	await _snap("01_spawn")
	var home := _director.keep()
	_stand(home.global_position + Vector2(190, 60))
	_look_at(home.global_position, 0.12)
	await _wait(0.6)
	await _snap("02_keep")


## The gold in the middle of the round map (--round).
func _shot_crater() -> void:
	var rocks: Array[Vector2i] = GridWorld.layout.surface_gold()
	if rocks.is_empty():
		return
	var grid: GridWorld = _director.avatar.unit._grid
	var rock: Vector2 = grid.grid_to_world(rocks[0])
	_wear("miner", grid.grid_to_world(grid.nearest_walkable_cell(rocks[0], 4)))
	_look_at(rock, -0.25)
	await _wait(1.0)
	for _swing in range(6):
		_director.avatar.primary()
		await _wait(0.4)
	await _snap("20_crater")


func _shot_armory() -> void:
	_stand(_director.keep_spawn_point())
	_director.earn(170, "Gold delivered")
	_look_at(_director.keep().global_position, 0.1)
	_view.set_armory_open(true)
	await _wait(0.4)
	await _snap("03_armory")
	_view.set_armory_open(false)


## The armory for a soldier, then the sword at levels 1 to 3.
func _shot_gear() -> void:
	_wear("swordsman", _director.keep_spawn_point())
	_director.earn(500)
	_look_at(_director.mine_entry().global_position)
	_view.set_armory_open(true)
	await _wait(0.6)
	await _snap("gear_armory")
	_view.set_armory_open(false)
	for level in range(1, 4):
		if level > 1:
			_director.buy_gear("weapon")
		await _wait(0.5)
		await _snap("gear_sword_%d" % level)


func _shot_mine() -> void:
	_stand(_director.mine_entry().call("get_ladder_top") + Vector2(-70, 20))
	_look_at(_director.mine_entry().global_position)
	await _wait(0.6)
	await _snap("04_mine_entrance")
	_director.avatar.unit.global_position = _director.mine_entry().call("get_ladder_top")
	_director.use_ladder()
	_view._yaw = PI
	_view._pitch = -0.05
	await _wait(1.2)
	await _snap("05_shaft")


func _shot_dig() -> void:
	if not _director.avatar.unit.is_underground:
		_director.avatar.unit.global_position = _director.mine_entry().call("get_ladder_top")
		_director.use_ladder()
	_view._yaw = PI * 0.5
	var dug: float = 0.0
	var snapped_dig: bool = false
	while dug < 9.0:
		await get_tree().process_frame
		var step: float = get_process_delta_time()
		dug += step
		var b := _director.avatar
		b.move(b.facing, false, step)
		_view.strike()
		if dug > 2.0 and not snapped_dig:
			snapped_dig = true
			await _snap("06_digging")
	_director.avatar.secondary()
	_view._yaw = PI
	await _wait(0.4)
	await _snap("07_prospect")
	_view._yaw = -PI * 0.5
	await _wait(0.3)
	await _snap("08_tunnel")
	_director.avatar.unit.global_position = _director.mine_entry().call("get_ladder_bottom")
	_director.use_ladder()


func _shot_soldier() -> void:
	await _duel("swordsman", "09_soldier", 34.0)
	_director.avatar.alt_held = true
	await _wait(0.4)
	await _snap("10_soldier_block")
	_director.avatar.alt_held = false


func _shot_archer() -> void:
	await _duel("archer", "11_archer", 170.0)


func _shot_wizard() -> void:
	await _duel("wizard", "12_wizard", 130.0)


func _shot_dragon() -> void:
	await _duel("dragon", "13_dragon", 150.0)


## Face a small enemy group and strike.
func _duel(id: String, shot: String, distance: float) -> void:
	_wear(id, _midway(0.3))
	_stand(_midway(0.3))
	var at: Vector2 = _director.avatar.unit.global_position
	var squad: Array[Unit] = []
	for i in range(3):
		var foe: Unit = load("res://scenes/unit.tscn").instantiate()
		foe.data = (load("res://scripts/resources/units/%s.tres" % ["swordsman", "archer", "swordsman"][i]) as UnitData).duplicate(true)
		foe.team = GameManager.Team.ENEMY
		foe.position = at + Vector2(distance + i * 14.0, (i - 1) * 34.0)
		get_node("/root/Main/Units").add_child(foe)
		squad.append(foe)
	_look_at(at + Vector2(100, 0), -0.12 if id == "dragon" else -0.02)
	await _wait(0.5)
	_view.strike()
	await _wait(0.14)
	await _snap(shot)
	for foe in squad:
		if is_instance_valid(foe) and foe._state != Unit.State.DEAD:
			foe.kill()


## A staged clash in open war: two squads meet, the player among them.
func _shot_front() -> void:
	_wear("swordsman", _midway(0.4))
	_stand(_midway(0.4))
	var at: Vector2 = _director.avatar.unit.global_position
	for i in range(6):
		for team: int in [GameManager.Team.PLAYER, GameManager.Team.ENEMY]:
			var id: String = ["swordsman", "archer", "swordsman", "wizard", "swordsman", "archer"][i]
			var unit: Unit = load("res://scenes/unit.tscn").instantiate()
			unit.data = (load("res://scripts/resources/units/%s.tres" % id) as UnitData).duplicate(true)
			unit.team = team as GameManager.Team
			var side: float = 60.0 if team == GameManager.Team.PLAYER else 230.0
			unit.position = at + Vector2(side + (i % 2) * 24.0, (i - 2.5) * 32.0)
			get_node("/root/Main/Units").add_child(unit)
			unit.attack_move_to(at + Vector2(150.0, 0.0))
	_look_at(at + Vector2(100, 0))
	await _wait(2.2)
	await _snap("14_front")


func _shot_down() -> void:
	_director.avatar.unit.take_damage(9999)
	await _wait(1.6)
	await _snap("15_down")


func _shot_menu_pause() -> void:
	await _wait(0.5)
	get_tree().paused = true
	for i in range(5):
		await get_tree().process_frame
	await _snap("16_pause")
	get_tree().paused = false
