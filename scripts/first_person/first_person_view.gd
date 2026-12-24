class_name FirstPersonView
extends Node

## Eyes, hands and keyboard of the first-person player: turns input into
## AvatarController calls, drives the 3D shell's camera from the avatar's head
## and owns the HUD. Presentation only; exists only under the 3D shell.
##
## The shell (main_3d.gd) asks drives_camera() every frame. While the avatar
## is down, or the match is over, it answers false and the normal battlefield
## rig takes over: the player watches the front until the respawn.

const LOOK_SPEED: float = 0.0022  # radians per pixel at sensitivity 1
const PITCH_MAX: float = 1.35
const FOV_WALK: float = 74.0
const FOV_SPRINT: float = 82.0
const FOV_AIM: float = 42.0
const NEAR: float = 0.012
const FADE_SEC: float = 0.22
const RIG_NEAR: float = 0.1

var director: FirstPersonDirector
var hud: FirstPersonHud
var hands: ViewModel3D
var armory_open: bool = false
## Input can be handed over to a script (capture runs, tests).
var autopilot: bool = false

var _shell: Node3D
var _camera: Camera3D
var _lamp: OmniLight3D
var _yaw: float = 0.0
var _pitch: float = 0.0
var _bob: float = 0.0
var _eye_y: float = 0.0
var _kick: float = 0.0
var _death_tilt: float = 0.0
var _underground: bool = false
var _ladder_busy: bool = false
var _sensitivity: float = 1.0
var _spectate_focus_timer: float = 0.0


func setup(d: FirstPersonDirector) -> void:
	director = d


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_shell = Presentation3D.shell(get_tree())
	_camera = Presentation3D.rig_camera(get_tree())
	_shell.set("first_person", self)
	_sensitivity = SettingsManager.get_look_sensitivity()
	hands = ViewModel3D.new()
	hands.name = "FirstPersonHands"
	_camera.add_child(hands)
	_lamp = OmniLight3D.new()
	_lamp.name = "FirstPersonLamp"
	_lamp.light_color = ArtStyle3D.PALETTE.lamp_warm
	_lamp.omni_range = 2.6
	_lamp.omni_attenuation = 0.8
	_lamp.light_energy = 0.0
	_lamp.shadow_enabled = false
	_lamp.light_cull_mask = ~ViewModel3D.LAYER
	_lamp.position = Vector3(0.05, 0.05, 0.02)
	_camera.add_child(_lamp)
	var ore := OreFaces3D.new()
	ore.name = "OreFaces3D"
	ore.setup(director)
	add_child(ore)
	hud = FirstPersonHud.new()
	hud.name = "FirstPersonHud"
	hud.setup(self)
	add_child(hud)
	director.avatar_changed.connect(_on_avatar_changed)
	director.gear_changed.connect(func(b: AvatarController) -> void: hands.build(b.class_id, b.weapon_level))
	director.avatar_died.connect(_on_avatar_died)
	GameManager.game_over.connect(_on_game_over)
	_on_avatar_changed(director.avatar)
	_capture_mouse(true)


func _exit_tree() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if GameManager.game_over.is_connected(_on_game_over):
		GameManager.game_over.disconnect(_on_game_over)


func body() -> AvatarController:
	return director.avatar


func drives_camera() -> bool:
	return director != null and director.avatar != null and director.avatar.is_alive() and GameManager.game_active


# ---------- Input ----------

func _capture_mouse(on: bool) -> void:
	if autopilot or DisplayServer.get_name() == "headless":
		return
	var wanted: Input.MouseMode = Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE
	if Input.mouse_mode != wanted:
		Input.mouse_mode = wanted


func _wants_mouse() -> bool:
	return GameManager.game_active and not get_tree().paused and not armory_open


func _input(event: InputEvent) -> void:
	if autopilot or not GameManager.game_active or get_tree().paused:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		look(event.relative)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and _wants_mouse() \
			and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		# Browsers only grant pointer lock on a click.
		_capture_mouse(true)
		get_viewport().set_input_as_handled()


func look(relative: Vector2) -> void:
	var speed: float = LOOK_SPEED * _sensitivity * (_camera.fov / FOV_WALK)
	_yaw = wrapf(_yaw - relative.x * speed, -PI, PI)
	_pitch = clampf(_pitch - relative.y * speed, -PITCH_MAX, PITCH_MAX)


func _unhandled_input(event: InputEvent) -> void:
	if autopilot or not GameManager.game_active:
		return
	if event.is_action_pressed(Constants.INPUT_PAUSE) and not (event is InputEventKey and event.keycode == KEY_SPACE):
		if armory_open:
			set_armory_open(false)
		else:
			get_tree().paused = not get_tree().paused
			_capture_mouse(_wants_mouse())
		get_viewport().set_input_as_handled()
		return
	if get_tree().paused:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed and not armory_open:
		_use_ability()
	elif event is InputEventKey and event.pressed and not event.echo:
		_handle_key(event)


func _handle_key(event: InputEventKey) -> void:
	var key: int = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	match key:
		KEY_E, KEY_F:
			interact()
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5:
			if armory_open:
				pick_armory_slot(key - KEY_1)
		KEY_6:
			if armory_open:
				director.buy_pick()
		KEY_7, KEY_8:
			if armory_open:
				director.buy_gear("weapon" if key == KEY_7 else "armor")
		KEY_MINUS, KEY_EQUAL:
			_sensitivity = clampf(_sensitivity + (0.1 if key == KEY_EQUAL else -0.1), 0.2, 3.0)
			SettingsManager.set_look_sensitivity(_sensitivity)
			hud.show_notice("Mouse sensitivity %d%%" % roundi(_sensitivity * 100.0))
		_:
			return
	get_viewport().set_input_as_handled()


func _use_ability() -> void:
	var b := body()
	if b != null and b.secondary():
		hands.play_ability()


## E: ladder first, then the armory.
func interact() -> void:
	if armory_open:
		set_armory_open(false)
		return
	if not drives_camera():
		return
	if director.ladder_action() != &"":
		_take_ladder()
	elif director.near_keep(Constants.FP_ARMORY_RADIUS):
		set_armory_open(true)


func set_armory_open(open: bool) -> void:
	armory_open = open
	hud.set_armory_visible(open)
	_capture_mouse(_wants_mouse())


func pick_armory_slot(slot: int) -> void:
	if slot < Constants.FP_CLASS_ORDER.size() and director.choose_class(Constants.FP_CLASS_ORDER[slot]):
		set_armory_open(false)


func _take_ladder() -> void:
	if _ladder_busy:
		return
	if director.ladder_action() == &"down" and not body().is_miner():
		director.use_ladder()  # says why not
		return
	_ladder_busy = true
	hud.fade_to(1.0, FADE_SEC)
	await get_tree().create_timer(FADE_SEC, false).timeout
	if not is_inside_tree():
		return
	if drives_camera() and director.use_ladder():
		if body().unit.is_underground:
			_yaw = PI  # face down the shaft, into the rock
		_pitch = 0.0
	hud.fade_to(0.0, FADE_SEC * 1.6)
	_ladder_busy = false


# ---------- Frame ----------

func _process(delta: float) -> void:
	_capture_mouse(_wants_mouse())
	if get_tree().paused:
		return
	var b := body()
	if not drives_camera():
		_spectate(delta)
		return
	if armory_open and director.armory_problem() == "Go to your keep to change class":
		set_armory_open(false)
	b.facing = Vector2(-sin(_yaw), -cos(_yaw))
	b.pitch = _pitch
	if not autopilot:
		_read_controls(b, delta)
	_sync_layer(b.unit.is_underground)
	_pose_camera(b, delta)
	hands.update(b, delta, _bob)


func _read_controls(b: AvatarController, delta: float) -> void:
	if armory_open or _ladder_busy:
		b.alt_held = false
		b.move(Vector2.ZERO, false, delta)
		return
	b.alt_held = Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	b.move(steer(PlayerPossession.read_move_input(), b.facing), Input.is_physical_key_pressed(KEY_SHIFT), delta)
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		strike()


## Camera-relative WASD (y = -1 is forward) to a ground direction.
static func steer(keys: Vector2, facing: Vector2) -> Vector2:
	return facing * -keys.y + facing.orthogonal() * keys.x * -1.0


func strike() -> void:
	if body().primary():
		hands.play_swing()


func _pose_camera(b: AvatarController, delta: float) -> void:
	var unit := b.unit
	var at := Presentation3D.to_3d(unit.global_position)
	var ground: float = 0.0 if unit.is_underground else Presentation3D.ground_height(get_tree(), at.x, at.z)
	var eye: float = ground + float(b.stats.eye) + unit.get_flight_altitude() * Presentation3D.WORLD_SCALE
	_eye_y = eye if absf(eye - _eye_y) > 0.6 else lerpf(_eye_y, eye, minf(1.0, delta * 14.0))
	var calm: bool = SettingsManager.get_reduced_motion()
	if b.moving:
		_bob += delta * (13.0 if b.sprinting else 9.0)
	var bob_y: float = 0.0 if calm else absf(sin(_bob)) * 0.010 * (1.0 if b.moving else 0.0)
	_kick = move_toward(_kick, 0.0, delta * 1.2)
	var shake: Vector3 = Vector3.ZERO if calm else _shell.get("_frame_shake_offset") * 0.25
	var fov: float = FOV_WALK
	if b.is_aiming():
		fov = FOV_AIM
	elif (b.sprinting or b.is_diving()) and not calm:
		fov = FOV_SPRINT
	_camera.fov = lerpf(_camera.fov, fov, minf(1.0, delta * 10.0))
	_camera.near = NEAR
	var tilt: float = 0.0 if calm else sin(_bob) * 0.004
	_camera.global_transform = Transform3D(
		Basis.from_euler(Vector3(_pitch + _kick, _yaw, tilt)),
		Vector3(at.x, _eye_y + bob_y, at.z) + shake)
	_lamp.light_energy = lerpf(_lamp.light_energy, 0.32 if unit.is_underground else 0.12, minf(1.0, delta * 6.0))
	var cam2d: Camera2D = get_node_or_null("/root/Main/Camera2D")
	if cam2d != null:
		cam2d.global_position = unit.global_position  # positional audio pans here


## A knock from a hit.
func kick(amount: float) -> void:
	if not SettingsManager.get_reduced_motion():
		_kick = minf(0.08, _kick + amount)


func _sync_layer(underground: bool, force: bool = false) -> void:
	if underground == _underground and not force:
		return
	_underground = underground
	var pc: PlayerController = get_node_or_null("/root/Main/PlayerController")
	if pc != null and pc.is_underground_view() != underground:
		pc.set_view(underground)


## Down: the battlefield rig shows the front. WASD still pans it.
func _spectate(delta: float) -> void:
	hands.visible = false
	_lamp.light_energy = 0.0
	_camera.near = RIG_NEAR
	_camera.fov = float(_shell.get("CAMERA_FOV"))
	if armory_open:
		set_armory_open(false)
	if not GameManager.game_active or director.avatar == null:
		return
	_spectate_focus_timer -= delta
	if _spectate_focus_timer <= 0.0 and PlayerPossession.read_move_input() == Vector2.ZERO:
		_spectate_focus_timer = 2.0
		var front := director.front_point()
		_shell.call("focus_on_world", front if front != Vector2.INF else director.keep_spawn_point())


func _on_avatar_changed(b: AvatarController) -> void:
	if b == null:
		return
	_yaw = atan2(-b.facing.x, -b.facing.y)
	_pitch = 0.0
	_eye_y = 0.0
	hands.build(b.class_id, b.weapon_level)
	hands.visible = true
	_sync_layer(b.unit.is_underground, true)
	b.struck.connect(_on_struck)
	b.fired.connect(func(_kind: StringName) -> void: kick(0.012))
	hud.on_avatar_changed(b)


func _on_struck(kind: StringName, target: Node2D) -> void:
	hud.on_struck(kind, target)
	if kind == &"rock" or kind == &"wood":
		hands.spark(body())


func _on_avatar_died(_class_id: String, _wait: float) -> void:
	_spectate_focus_timer = 0.0
	if _underground:
		_sync_layer(false)


func _on_game_over(_winner: GameManager.Team) -> void:
	if armory_open:
		set_armory_open(false)
	_sync_layer(false)
	_capture_mouse(false)
	hands.visible = false
