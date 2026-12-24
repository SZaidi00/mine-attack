## Moving parts of the four signature units (models from
## tools/gen_signature_glbs.py) that the shared rig of UnitModel3D has no
## pose for: the Oracle's crystal and beam, the Yeti's charge and two-fisted
## smash, the Steambot's stomp and recoil, the Treant's sway. Reads the unit,
## never writes it.
class_name SignatureMotion3D
extends RefCounted

const HOVER: float = 0.07
## Radians of the walk cycle per sim pixel.
const STRIDE: float = 0.11

var _model: Node3D
var _body: Node3D
var _kind: StringName
var _parts: Dictionary
var _clock: float = 0.0
var _stride: float = 0.0
var _last_pos: Vector2 = Vector2.INF
var _tool_rest: Vector3 = Vector3.ZERO
var _beam: MeshInstance3D = null


static func create(model: Node3D, body: Node3D, kind: StringName, parts: Dictionary) -> SignatureMotion3D:
	var motion := SignatureMotion3D.new()
	motion._model = model
	motion._body = body
	motion._kind = kind
	motion._parts = parts
	motion._clock = randf() * TAU  # a line of them must not move as one
	if parts.has(&"Tool"):
		motion._tool_rest = parts[&"Tool"].position
	return motion


## After the shared pose, so it may correct it.
func sync(unit: Node2D, delta: float) -> void:
	_clock += delta
	var pos: Vector2 = unit.global_position
	var moved: float = pos.distance_to(_last_pos) if _last_pos.is_finite() else 0.0
	_last_pos = pos
	_stride += moved * STRIDE
	var signature: UnitSignature = unit.get("signature")
	var attacking: bool = int(unit.get("_state")) == Unit.State.ATTACK
	if _kind == &"oracle":
		_sync_oracle(unit, signature, delta)
		return
	var walking: bool = moved > 0.01
	if attacking:
		# The shared attack pose stands still; these close in on foot.
		_walk(walking)
	match _kind:
		&"yeti":
			var charging: bool = signature != null and signature.charge_left > 0.0
			_body.rotation.x = lerpf(_body.rotation.x, -0.35 if charging else 0.0, 0.15)
			if charging:
				_turn(&"ArmL", 1.5 + sin(_stride) * 0.5)
				_turn(&"ArmR", 1.5 - sin(_stride) * 0.5)
			elif attacking and not walking:
				var angle: float = _smash(unit)
				_turn(&"ArmL", angle)
				_turn(&"ArmR", angle)
		&"steambot":
			_body.rotation.z = sin(_stride) * 0.06 if walking else lerpf(_body.rotation.z, 0.0, 0.2)
			_recoil(unit, attacking)
		&"treant":
			_body.rotation.z = sin(_clock * 1.3) * 0.035
			if attacking and not walking:
				_turn(&"ArmL", 0.2)
				_turn(&"ArmR", _smash(unit))


func _walk(walking: bool) -> void:
	var swing: float = sin(_stride) * 0.5 if walking else 0.0
	_turn(&"LegL", -swing)
	_turn(&"LegR", swing)
	_turn(&"ArmL", swing)
	_turn(&"ArmR", -swing)


## How far a hanging arm is raised to the front (radians): up slowly, down hard
## as the hit lands, then back to rest.
func _smash(unit: Node2D) -> float:
	var phase: float = 1.0 - clampf(float(unit.get("_attack_timer")) / maxf(float(unit.data.attack_cooldown), 0.05), 0.0, 1.0)
	return 0.8 * (1.0 - smoothstep(0.0, 0.3, phase)) + 2.5 * smoothstep(0.35, 0.8, phase) - 1.7 * smoothstep(0.88, 1.0, phase)


## Unit died: nothing keeps firing.
func stop() -> void:
	if _beam != null:
		_beam.visible = false


func _turn(part: StringName, angle: float) -> void:
	if _parts.has(part):
		_parts[part].rotation.x = angle


## The shoulder cannon jumps back when it fires and creeps forward again; the
## whole machine leans back with it.
func _recoil(unit: Node2D, attacking: bool) -> void:
	var kick: float = 0.0
	if attacking:
		var since: float = float(unit.data.attack_cooldown) - float(unit.get("_attack_timer"))
		kick = clampf(1.0 - since / 0.6, 0.0, 1.0) if since >= 0.0 else 0.0
	_body.rotation.x = 0.12 * kick
	if _parts.has(&"Tool"):
		_parts[&"Tool"].rotation.x = 0.0
		_parts[&"Tool"].position = _tool_rest + Vector3(0.0, -0.04, 0.05) * kick


func _sync_oracle(unit: Node2D, signature: UnitSignature, delta: float) -> void:
	var heat: float = 0.0
	if signature != null:
		heat = (signature.heat_mult() - 1.0) / (Constants.ORACLE_HEAT_MAX - 1.0)
	_body.position.y += HOVER + sin(_clock * 1.8) * 0.02
	if _parts.has(&"Spin"):
		_parts[&"Spin"].rotation.y += delta * (0.8 + heat * 7.0)
	if _parts.has(&"Ring"):
		_parts[&"Ring"].rotation.z -= delta * (0.4 + heat * 3.0)
	var firing: bool = signature != null and signature.beam_left > 0.0 and int(unit.get("_state")) == Unit.State.ATTACK \
			and _model.is_inside_tree() and _model.is_visible_in_tree()
	# Hands around the crystal: calm, or pushed forward while the beam burns.
	var reach: float = 0.35 if firing else sin(_clock * 1.3) * 0.08
	for arm: StringName in [&"ArmL", &"ArmR"]:
		if _parts.has(arm):
			_parts[arm].rotation.x = lerpf(_parts[arm].rotation.x, reach, 0.2)
	_body.rotation.x = lerpf(_body.rotation.x, 0.0 if firing or int(unit.get("_state")) != Unit.State.MOVE else -0.15, 0.1)
	if firing and _beam == null:
		_beam = _make_beam(unit)
	if _beam == null:
		return
	_beam.visible = firing
	if not firing:
		return
	var from: Vector3 = _parts[&"Spin"].global_position if _parts.has(&"Spin") else _body.global_position + Vector3(0.0, 0.35, 0.0)
	var ground: float = Presentation3D.ground_height(_model.get_tree(), signature.beam_to.x * Presentation3D.WORLD_SCALE, signature.beam_to.y * Presentation3D.WORLD_SCALE)
	var to: Vector3 = Presentation3D.to_3d(signature.beam_to, ground + 0.22)
	var along: Vector3 = to - from
	if along.length() < 0.05:
		_beam.visible = false
		return
	var width: float = (0.5 + heat) * (1.0 + 0.15 * sin(_clock * 30.0))
	var up: Vector3 = Vector3.RIGHT if absf(along.normalized().y) > 0.98 else Vector3.UP
	var basis := Basis.looking_at(along, up) * Basis(Vector3.RIGHT, PI * 0.5)
	_beam.global_transform = Transform3D(basis.scaled_local(Vector3(width, along.length(), width)), from + along * 0.5)


func _make_beam(unit: Node2D) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.022
	mesh.bottom_radius = 0.022
	mesh.height = 1.0
	mesh.radial_segments = 6
	mesh.rings = 0
	var beam := MeshInstance3D.new()
	beam.name = "Beam"
	beam.mesh = mesh
	beam.top_level = true
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	var color: Color = ArtStyle3D.faction_accent_color(int(unit.get("team")), false)
	mat.albedo_color = Color(color.lerp(Color.WHITE, 0.4) * 2.0, 0.85)
	beam.material_override = mat
	_model.add_child(beam)
	return beam
