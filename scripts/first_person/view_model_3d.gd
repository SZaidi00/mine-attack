class_name ViewModel3D
extends Node3D

## What the player sees of their own hands: a small procedural prop per class,
## parented to the camera. Built from the same ArtStyle3D primitives and
## palette as the units, at arm's length, so it never clips into tunnel walls.

const LAYER: int = 2
const SWING_SEC: float = 0.32
## Metal of a level 2 and a level 3 weapon: blue steel, then gold.
const BETTER_METAL: Array[Color] = [Color("#7FB4E6"), Color("#E9B949")]
const REST := Vector3(0.052, -0.052, -0.105)

var _prop: Node3D
## The weapon alone. It turns about the fist; the arm only follows a little.
var _tool: Node3D
var _off_hand: Node3D
var _glow: MeshInstance3D
var _class_id: String = ""
var _swing: float = 0.0
var _axe_head: Node3D
var _pick_head: Node3D
var _ability: float = 0.0
var _sparks: GPUParticles3D
var _sway: Vector2 = Vector2.ZERO
var _last_yaw: float = 0.0


func _ready() -> void:
	# Steel goes black against the night sky without a light of its own.
	var fill := OmniLight3D.new()
	fill.name = "HandFill"
	fill.light_cull_mask = LAYER
	fill.light_energy = 0.09
	fill.omni_range = 0.6
	fill.shadow_enabled = false
	fill.position = Vector3(-0.05, 0.08, 0.05)
	add_child(fill)


func build(class_id: String, weapon_level: int = 1) -> void:
	for child: Node in [_prop, _off_hand, _sparks]:
		if child != null:
			child.queue_free()
	_class_id = class_id
	_swing = 0.0
	_glow = null
	_prop = Node3D.new()
	_prop.position = REST
	add_child(_prop)
	_tool = Node3D.new()
	_prop.add_child(_tool)
	_off_hand = Node3D.new()
	_off_hand.position = Vector3(-0.062, -0.058, -0.1)
	add_child(_off_hand)
	var sleeve: Color = ArtStyle3D.team_color(GameManager.Team.PLAYER)
	var skin: Color = ArtStyle3D.PALETTE["skin"]
	var wood: Color = ArtStyle3D.PALETTE["wood"]
	var steel: Color = ArtStyle3D.PALETTE["steel"] if weapon_level < 2 else BETTER_METAL[weapon_level - 2]
	if class_id != "dragon":
		_arm(_prop, sleeve, skin, 1.0)
	match class_id:
		"miner":
			_cyl(_tool, 0.0032, 0.105, wood, Vector3(0.0, 0.03, -0.006), Vector3(-0.2, 0.0, 0.0))
			_axe_head = Node3D.new()
			_axe_head.visible = false
			_tool.add_child(_axe_head)
			_box(_axe_head, Vector3(0.007, 0.018, 0.024), steel, Vector3(0.0, 0.074, -0.028))
			_box(_axe_head, Vector3(0.0035, 0.03, 0.009), steel.lightened(0.25), Vector3(0.0, 0.073, -0.043))
			_pick_head = Node3D.new()
			_tool.add_child(_pick_head)
			for part: Array in [[-0.012, 0.024], [0.012, 0.024], [-0.032, 0.026], [0.032, 0.026]]:
				var tip: bool = absf(part[0]) > 0.02
				var lean: float = signf(part[0]) * (0.5 if tip else 0.18)
				_box(_pick_head, Vector3(0.006 if tip else 0.009, 0.006 if tip else 0.01, part[1]), steel.lightened(0.1 if tip else 0.0),
					Vector3(0.0, 0.082 - (0.0045 if tip else 0.0), part[0] - 0.012), Vector3(lean, 0.0, 0.0))
		"swordsman":
			_box(_tool, Vector3(0.0075, 0.1, 0.002), steel.lightened(0.15), Vector3(0.0, 0.062, -0.004))
			_box(_tool, Vector3(0.026, 0.005, 0.006), ArtStyle3D.PALETTE["wood"].lightened(0.2), Vector3(0.0, 0.011, -0.004))
			_arm(_off_hand, sleeve, skin, -1.0)
			_box(_off_hand, Vector3(0.042, 0.046, 0.006), sleeve.darkened(0.15), Vector3(0.0, 0.006, -0.014))
			_box(_off_hand, Vector3(0.045, 0.006, 0.008), steel, Vector3(0.0, 0.029, -0.014))
			_box(_off_hand, Vector3(0.014, 0.014, 0.008), steel, Vector3(0.0, 0.012, -0.018))
		"archer":
			_arm(_off_hand, sleeve, skin, -1.0)
			for side: float in [1.0, -1.0]:
				_box(_off_hand, Vector3(0.0045, 0.042, 0.006), wood, Vector3(0.004, 0.02 * side + 0.004, -0.012), Vector3(-0.35 * side, 0.0, 0.0))
				_box(_off_hand, Vector3(0.004, 0.02, 0.005), wood.lightened(0.1), Vector3(0.004, 0.048 * side + 0.004, 0.0), Vector3(-0.7 * side, 0.0, 0.0))
			_box(_off_hand, Vector3(0.0009, 0.108, 0.0009), Color(0.9, 0.9, 0.86), Vector3(0.004, 0.004, 0.008))
			_box(_tool, Vector3(0.0014, 0.0014, 0.09), wood.lightened(0.25), Vector3(-0.03, 0.024, -0.03))
			_box(_tool, Vector3(0.004, 0.004, 0.008), steel, Vector3(-0.03, 0.024, -0.077))
		"wizard":
			_cyl(_tool, 0.0035, 0.13, wood, Vector3(0.0, 0.03, -0.004))
			_glow = _orb(_tool, 0.009 + 0.002 * weapon_level, ArtStyle3D.PALETTE["lamp_warm"].lerp(Color(1.0, 0.45, 0.15), 0.6), Vector3(0.0, 0.102, -0.004))
			for a in range(3):
				var turn: float = TAU * a / 3.0
				_box(_tool, Vector3(0.003, 0.02, 0.003), wood, Vector3(cos(turn) * 0.01, 0.094, sin(turn) * 0.01 - 0.004))
		"dragon":
			# The rider's view: horns and snout ahead, below the crosshair.
			_prop.position = Vector3(0.0, -0.062, -0.13)
			_off_hand.position = Vector3.ZERO
			var hide: Color = sleeve.darkened(0.25)
			_box(_prop, Vector3(0.052, 0.024, 0.07), hide, Vector3(0.0, 0.0, -0.01))
			_box(_prop, Vector3(0.036, 0.018, 0.04), hide.lightened(0.08), Vector3(0.0, -0.003, -0.06))
			for side: float in [1.0, -1.0]:
				_box(_prop, Vector3(0.005, 0.03, 0.005), steel.lightened(0.2), Vector3(0.02 * side, 0.022, 0.016), Vector3(0.7, 0.0, -0.2 * side))
				_box(_prop, Vector3(0.006, 0.005, 0.006), Color(1.0, 0.6, 0.2), Vector3(0.012 * side, 0.01, -0.066))
	_sparks = _make_sparks()
	add_child(_sparks)


func play_swing() -> void:
	_swing = 1.0


func play_ability() -> void:
	_ability = 1.0


func spark(_b: AvatarController) -> void:
	if ArtStyle3D.particle_mult() <= 0.0:
		return
	_sparks.restart()
	_sparks.emitting = true


## Per-frame pose. `bob` is the walk cycle phase.
func update(b: AvatarController, delta: float, bob: float) -> void:
	if _prop == null:
		return
	_swing = maxf(0.0, _swing - delta / SWING_SEC)
	_ability = maxf(0.0, _ability - delta / 0.45)
	var calm: bool = SettingsManager.get_reduced_motion()
	var yaw: float = b.facing.angle()
	var turn: float = wrapf(yaw - _last_yaw, -PI, PI)
	_last_yaw = yaw
	_sway = _sway.lerp(Vector2(clampf(turn * 0.12, -0.012, 0.012), 0.0), minf(1.0, delta * 12.0))
	var walk := Vector3.ZERO
	if b.moving and not calm:
		walk = Vector3(sin(bob) * 0.0028, -absf(cos(bob)) * 0.0028, 0.0)
	position = walk + Vector3(-_sway.x, 0.0, 0.0)
	# 0 -> 1 -> 0 over the swing, fast in and slow out.
	var arc: float = sin(pow(1.0 - _swing, 0.6) * PI) if _swing > 0.0 else 0.0
	match _class_id:
		"miner":
			# Near a tree the pick becomes an axe.
			_axe_head.visible = b.aim_tree(GridWorld.CELL_SIZE * 3.0) != AvatarController.NO_CELL
			_pick_head.visible = not _axe_head.visible
			_tool.rotation = Vector3(0.25 - arc * 1.35, 0.0, 0.1 + arc * 0.35)
			_prop.position = REST + Vector3(-arc * 0.03, arc * 0.012, -arc * 0.03)
		"swordsman":
			_tool.rotation = Vector3(-0.25 - arc * 1.1, arc * 0.5, -0.2 + arc * 1.2)
			_prop.position = REST + Vector3(-arc * 0.05, arc * 0.01, -arc * 0.03)
			var guard: float = 1.0 if b.is_blocking() else 0.0
			_off_hand.position = _off_hand.position.lerp(
				Vector3(-0.062, -0.058, -0.1).lerp(Vector3(-0.012, -0.022, -0.09), guard), minf(1.0, delta * 14.0))
		"archer":
			var draw: float = 1.0 if b.is_aiming() else 0.0
			_prop.position = _prop.position.lerp(REST + Vector3(-0.006 * draw, 0.006 * draw, 0.02 * draw - arc * 0.03), minf(1.0, delta * 16.0))
			_prop.visible = b.cooldown < float(b.stats.cooldown) * 0.5
			_off_hand.position = _off_hand.position.lerp(Vector3(-0.036 + 0.014 * draw, -0.036 + 0.008 * draw, -0.1), minf(1.0, delta * 12.0))
			_off_hand.rotation.z = lerpf(_off_hand.rotation.z, -0.3 + 0.2 * draw, minf(1.0, delta * 12.0))
		"wizard":
			_tool.rotation = Vector3(-0.15 - arc * 0.5, 0.0, 0.12)
			_prop.position = REST + Vector3(0.0, arc * 0.012 + _ability * 0.02, -arc * 0.03)
			if _glow != null:
				_glow.scale = Vector3.ONE * (1.0 + arc * 0.8 + _ability * 1.2 - 0.45 * clampf(b.cooldown, 0.0, 1.0))
		"dragon":
			_prop.rotation = Vector3(0.08 + arc * 0.22, 0.0, 0.0)
			_prop.position = Vector3(0.0, -0.062 - _ability * 0.02, -0.13 - arc * 0.014)


func _arm(parent: Node3D, sleeve: Color, skin: Color, side: float) -> void:
	_box(parent, Vector3(0.013, 0.012, 0.014), skin, Vector3(0.0, 0.0, 0.0))
	_box(parent, Vector3(0.0165, 0.0155, 0.01), sleeve.darkened(0.1), Vector3(0.001 * side, -0.001, 0.011))
	_box(parent, Vector3(0.0145, 0.0135, 0.05), sleeve.darkened(0.5), Vector3(0.006 * side, -0.009, 0.038), Vector3(0.24, 0.16 * side, 0.0))


func _box(parent: Node3D, size: Vector3, color: Color, pos: Vector3, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := ArtStyle3D.make_box(size, color, pos)
	return _adopt(parent, mi, rot)


func _cyl(parent: Node3D, radius: float, height: float, color: Color, pos: Vector3, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := ArtStyle3D.make_cylinder(radius, height, color, 6, pos)
	return _adopt(parent, mi, rot)


func _adopt(parent: Node3D, mi: MeshInstance3D, rot: Vector3) -> MeshInstance3D:
	mi.rotation = rot
	mi.layers = LAYER  # the headlamp sits on top of the hands and skips them
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _orb(parent: Node3D, radius: float, color: Color, pos: Vector3) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 10
	mesh.rings = 6
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = ArtStyle3D.get_material(color, color, 2.0)
	return _adopt(parent, mi, Vector3.ZERO)


func _make_sparks() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	p.explosiveness = 1.0
	p.amount = 14
	p.lifetime = 0.45
	p.position = Vector3(0.0, -0.01, -0.2)
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0.0, 0.4, 1.0)
	pm.spread = 65.0
	pm.initial_velocity_min = 0.15
	pm.initial_velocity_max = 0.5
	pm.gravity = Vector3(0.0, -1.4, 0.0)
	pm.scale_min = 0.5
	pm.scale_max = 1.3
	p.process_material = pm
	var chip := BoxMesh.new()
	chip.size = Vector3.ONE * 0.007
	chip.material = ArtStyle3D.get_material(ArtStyle3D.PALETTE["lamp_warm"], ArtStyle3D.PALETTE["lamp_warm"], 0.8)
	p.draw_pass_1 = chip
	return p
