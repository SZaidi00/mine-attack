## Moving parts of the four signature units (models from
## tools/gen_signature_glbs.py) that the shared rig of UnitModel3D has no
## pose for: the Prism's spin and beam, the Mammoth's hind legs and charge, the
## Mortar's wheels and recoil, the Treant's sway. Reads the unit, never writes it.
class_name SignatureMotion3D
extends RefCounted

const HOVER: float = 0.07
const WHEEL_RADIUS_PX: float = 11.0

var _model: Node3D
var _body: Node3D
var _kind: StringName
var _parts: Dictionary
var _clock: float = 0.0
var _roll: float = 0.0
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


## After the shared pose, so it may correct it. `moved` is in sim pixels.
func sync(unit: Node2D, delta: float, moved: float, walk_phase: float) -> void:
	_clock += delta
	var signature: UnitSignature = unit.get("signature")
	match _kind:
		&"prism":
			_sync_prism(unit, signature, delta)
		&"mammoth":
			var stride: float = sin(walk_phase) * 0.5 if moved > 0.01 else 0.0
			_turn(&"LegBL", stride)
			_turn(&"LegBR", -stride)
			if _parts.has(&"Tail"):
				_parts[&"Tail"].rotation.z = sin(_clock * 1.7) * 0.25
			var charging: bool = signature != null and signature.charge_left > 0.0
			_body.rotation.x = lerpf(_body.rotation.x, -0.16 if charging else 0.0, 0.15)
			if charging:
				_turn(&"Tool", -0.45)
		&"mortar":
			_roll += moved / WHEEL_RADIUS_PX
			_turn(&"WheelL", -_roll)
			_turn(&"WheelR", -_roll)
			_recoil(unit)
		&"treant":
			_body.rotation.z = sin(_clock * 1.3) * 0.035


## Unit died: nothing keeps firing.
func stop() -> void:
	if _beam != null:
		_beam.visible = false


func _turn(part: StringName, angle: float) -> void:
	if _parts.has(part):
		_parts[part].rotation.x = angle


## The barrel jumps back when it fires and creeps forward again.
func _recoil(unit: Node2D) -> void:
	if not _parts.has(&"Tool"):
		return
	var barrel: Node3D = _parts[&"Tool"]
	barrel.rotation.x = 0.0
	var kick: float = 0.0
	if int(unit.get("_state")) == Unit.State.ATTACK:
		var since: float = float(unit.data.attack_cooldown) - float(unit.get("_attack_timer"))
		kick = clampf(1.0 - since / 0.6, 0.0, 1.0) if since >= 0.0 else 0.0
	barrel.position = _tool_rest + Vector3(0.0, -0.05, 0.05) * kick


func _sync_prism(unit: Node2D, signature: UnitSignature, delta: float) -> void:
	var heat: float = 0.0
	if signature != null:
		heat = (signature.heat_mult() - 1.0) / (Constants.PRISM_HEAT_MAX - 1.0)
	_body.position.y += HOVER + sin(_clock * 1.8) * 0.02
	if _parts.has(&"Spin"):
		_parts[&"Spin"].rotation.y += delta * (0.8 + heat * 7.0)
	if _parts.has(&"Ring"):
		_parts[&"Ring"].rotation = Vector3(sin(_clock * 1.1) * 0.22, _parts[&"Ring"].rotation.y - delta * (0.5 + heat * 3.0), cos(_clock * 0.9) * 0.22)
	var firing: bool = signature != null and signature.beam_left > 0.0 and int(unit.get("_state")) == Unit.State.ATTACK \
			and _model.is_inside_tree() and _model.is_visible_in_tree()
	if firing and _beam == null:
		_beam = _make_beam(unit)
	if _beam == null:
		return
	_beam.visible = firing
	if not firing:
		return
	var from: Vector3 = _body.global_position + Vector3(0.0, 0.25, 0.0)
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
