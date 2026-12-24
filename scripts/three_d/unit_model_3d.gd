## R7 sculpted unit models (roadmap/3d-visual-revamp/04-phase-plan.md).
## Standard/Fancy load textured GLBs with shared rigs and faction attachment
## variants; Potato and failed imports retain the Phase 2 procedural recipes.
## Team-colored bodies with faction accent trims; every type reads by silhouette:
## miner = pickaxe + glowing helmet lamp + backpack, swordsman = sword +
## shield, archer = bow arc + quiver, wizard = wide-brim pointed hat + staff,
## dragon = big body + two flapping wing planes + tail, pigeon = tiny body +
## flapping wings, engineer = backpack + wrench (no weapon), crawler = low
## long spiky body. Undead get a post-build material pass toward
## ArtStyle3D.UNDEAD_TINT.
##
## Pure presentation: `sync_animation` reads the live unit's state/timers
## and poses the rig; it never writes sim state. Five humanoids use optional
## matching-rig KayKit Skeleton3D/AnimationPlayer assets on Standard/Fancy.
## Generated models, original named-pivot clips, and procedural motion remain
## available for Potato, non-humanoids, and incomplete rigs. Playback advances
## manually from visible proxy syncs. The rig faces -Z (Godot forward); yaw is
## derived from actual movement or the current work/attack target.

class_name UnitModel3D
extends Node3D

const TOPPLE_TIME: float = 0.5
const SINK_TIME: float = 0.6

const MOVE_STATES: Array[int] = [
	Unit.State.MOVE, Unit.State.CLIMB_UP, Unit.State.CLIMB_DOWN,
	Unit.State.ENTER_MINE, Unit.State.EXIT_MINE,
]

static var _flash_material: StandardMaterial3D = null

## Overall model height (feet at local y=0); the proxy uses it to lift the
## HP bar above the silhouette.
var model_height: float = 0.34

var _kind: StringName = &"swordsman"
var _flyer: bool = false
var _team: int = GameManager.Team.PLAYER
var _undead: bool = false
var _using_imported: bool = false
var _skeletal: bool = false
var _imported_instance: Node3D = null
var _skeleton: Skeleton3D = null
var _accent_mats: Array[Material] = []
var _animation_player: AnimationPlayer = null
var _current_clip: StringName = &""
var _clip_base_rotations: Dictionary = {}  # Node3D -> Quaternion
var _last_attack_timer: float = -1.0

const MINE_CLIP: StringName = &"mine"
const REPAIR_CLIP: StringName = &"repair"

var _rig: Node3D    # yaw facing
var _body: Node3D   # death topple pivot + idle bob
var _body_base_y: float = 0.0

# Animation pivots (null when the silhouette has no such part).
var _arm_l: Node3D = null
var _arm_r: Node3D = null
var _leg_l: Node3D = null
var _leg_r: Node3D = null
var _tool: Node3D = null
var _logger_kit: LoggerKit3D = null
var _wing_l: Node3D = null
var _wing_r: Node3D = null
var _tail: Node3D = null
var _signature: SignatureMotion3D = null

var _meshes: Array[MeshInstance3D] = []
var _orig_materials: Dictionary = {}  # MeshInstance3D -> Array[Material] per surface

var _idle_time: float = 0.0
var _walk_phase: float = 0.0
var _last_pos: Vector2 = Vector2.ZERO
var _last_dir: Vector2 = Vector2(1.0, 0.0)
var _has_last_pos: bool = false
var _target_yaw: float = -PI * 0.5

var _flashing: bool = false
var _dead: bool = false
var _dead_t: float = 0.0


static func create(u: Node2D, prefer_skeletal := true) -> UnitModel3D:
	var m := UnitModel3D.new()
	var data: UnitData = u.data
	m._kind = _resolve_kind(data)
	m._flyer = data.flight_altitude > 0.0
	m._undead = data.is_undead
	var team: int = int(u.get("team"))
	m._team = team
	var body: Color = ArtStyle3D.team_color(team)
	var accent: Color = ArtStyle3D.faction_accent_color(team, false)
	m._target_yaw = -PI * 0.5 if team == GameManager.Team.PLAYER else PI * 0.5
	# Facing lives on the rig alone (models face -Z); the body carries no
	# yaw of its own — a spawn yaw here stacked on the rig's travel yaw and
	# turned every unit 90 degrees off its heading (flyers read sideways).
	m._rig = Node3D.new()
	m._rig.rotation.y = m._target_yaw
	m.add_child(m._rig)
	m._body = Node3D.new()
	m._rig.add_child(m._body)

	var imported: Dictionary = {}
	if ArtStyle3D.detail_enabled() or Constants.SIGNATURE_UNITS.has(String(m._kind)):
		imported = UnitModelLoader.instantiate(UnitModelLoader.key_for(String(m._kind), team), team, prefer_skeletal)
	if not imported.is_empty():
		m._using_imported = true
		m._skeletal = bool(imported["skeletal"])
		m._imported_instance = imported["instance"] as Node3D
		m._skeleton = imported["skeleton"] as Skeleton3D
		m._animation_player = imported["animation_player"] as AnimationPlayer
		m._accent_mats = imported["accent_mats"]
		m.model_height = float(imported["model_height"])
		m._body.add_child(imported["root"] as Node3D)
		var pivots: Dictionary = imported["pivots"]
		m._arm_l = pivots.get(&"ArmL") as Node3D
		m._arm_r = pivots.get(&"ArmR") as Node3D
		m._leg_l = pivots.get(&"LegL") as Node3D
		m._leg_r = pivots.get(&"LegR") as Node3D
		m._tool = pivots.get(&"Tool") as Node3D
		m._wing_l = pivots.get(&"WingL") as Node3D
		m._wing_r = pivots.get(&"WingR") as Node3D
		m._tail = pivots.get(&"Tail") as Node3D
		if Constants.SIGNATURE_UNITS.has(String(m._kind)):
			m._signature = SignatureMotion3D.create(m, m._body, m._kind, pivots)
		FactionManager.faction_identified.connect(m._on_faction_identified)
	else:
		match m._kind:
			&"miner":
				m._build_miner(body, accent)
			&"archer":
				m._build_archer(body, accent)
			&"wizard":
				m._build_wizard(body, accent)
			&"dragon":
				m._build_dragon(body, accent)
			&"pigeon":
				m._build_pigeon(body, accent)
			&"engineer":
				m._build_engineer(body, accent)
			&"crawler":
				m._build_crawler(body, accent)
			_:
				m._build_swordsman(body, accent)
	if m._animation_player == null:
		var clip_pivots: Dictionary = {
			&"ArmL": m._arm_l, &"ArmR": m._arm_r,
			&"LegL": m._leg_l, &"LegR": m._leg_r, &"Tool": m._tool,
		}
		m._animation_player = UnitAnimationClips.attach(m, m._kind, clip_pivots)
		if m._animation_player != null:
			for pivot_name in UnitAnimationClips.HUMANOID_PIVOTS:
				var pivot := clip_pivots[pivot_name] as Node3D
				m._clip_base_rotations[pivot] = pivot.quaternion
	m._collect_meshes()
	if m._kind == &"miner":
		m._add_logger_kit()
	if m._undead:
		m._apply_undead_tint()
	return m


func _add_logger_kit() -> void:
	var pick: Node3D = find_child("pickaxe", true, false) as Node3D
	if pick != null:
		_logger_kit = LoggerKit3D.create(_body, pick.get_parent(), [pick], pick.transform, model_height)
	elif _tool != null:
		var parts: Array[Node3D] = []
		for part in _tool.get_children():
			if part is Node3D:
				parts.append(part)
		_logger_kit = LoggerKit3D.create(_body, _tool, parts,
			Transform3D(Basis.from_euler(Vector3(0.0, PI * 0.5, 0.0)).scaled(Vector3.ONE * 0.17),
				Vector3(0.0, -0.03, 0.0) if _tool.has_node("Pick") else Vector3(0.0, -0.1, -0.05)), model_height)


static func _resolve_kind(data: UnitData) -> StringName:
	if data.is_scout:
		return &"pigeon"
	if data.is_crawler:
		return &"crawler"
	if data.is_engineer:
		return &"engineer"
	if data.is_miner:
		return &"miner"
	var unit_id: String = data.id
	if Constants.SIGNATURE_UNITS.has(unit_id):
		return StringName(unit_id)
	if unit_id == "dragon" or data.flight_altitude > 0.0:
		return &"dragon"
	if unit_id == "archer":
		return &"archer"
	if unit_id == "wizard":
		return &"wizard"
	return &"swordsman"


# ---------- Primitive helpers (all flat-shaded via ArtStyle3D) ----------

func _box(parent: Node, size: Vector3, color: Color, pos := Vector3.ZERO) -> MeshInstance3D:
	var mi := ArtStyle3D.make_box(size, color, pos)
	parent.add_child(mi)
	return mi


func _cone(parent: Node, radius: float, height: float, color: Color, sides := 5, pos := Vector3.ZERO) -> MeshInstance3D:
	var mi := ArtStyle3D.make_cone(radius, height, color, sides, pos)
	parent.add_child(mi)
	return mi


func _cyl(parent: Node, radius: float, height: float, color: Color, sides := 6, pos := Vector3.ZERO) -> MeshInstance3D:
	var mi := ArtStyle3D.make_cylinder(radius, height, color, sides, pos)
	parent.add_child(mi)
	return mi


func _glow(parent: Node, size: Vector3, color: Color, energy: float, pos := Vector3.ZERO) -> MeshInstance3D:
	var mi := ArtStyle3D.make_box(size, color, pos)
	mi.set_material_override(ArtStyle3D.get_material(color, color, energy))
	parent.add_child(mi)
	return mi


## Shoulder/hip pivot with a limb hanging below it, so rotation.x swings it.
func _limb(parent: Node, pos: Vector3, size: Vector3, color: Color, len: float) -> Node3D:
	var pivot := Node3D.new()
	pivot.position = pos
	parent.add_child(pivot)
	_box(pivot, size, color, Vector3(0.0, -len * 0.5, 0.0))
	return pivot


# ---------- Humanoid base (miner/swordsman/archer/wizard/engineer) ----------

## Legs + torso + head; returns the torso-height center used for shoulders.
func _humanoid_base(body: Color, cloth: Color, skin: Color, height := 0.34) -> float:
	_leg_l = _limb(_body, Vector3(-0.035, 0.1, 0.0), Vector3(0.05, 0.1, 0.05), cloth, 0.1)
	_leg_r = _limb(_body, Vector3(0.035, 0.1, 0.0), Vector3(0.05, 0.1, 0.05), cloth, 0.1)
	_box(_body, Vector3(0.13, 0.14, 0.085), body, Vector3(0.0, 0.17, 0.0))
	_box(_body, Vector3(0.09, 0.085, 0.085), skin, Vector3(0.0, 0.275, 0.0))
	model_height = height
	return 0.215


func _build_miner(body: Color, accent: Color) -> void:
	var p: Color = ArtStyle3D.PALETTE["wood"]
	var steel: Color = ArtStyle3D.PALETTE["steel"]
	var shoulder := _humanoid_base(body, ArtStyle3D.PALETTE["cloth_dark"], ArtStyle3D.PALETTE["skin"])
	# Backpack + bedroll — the miner's read-behind silhouette.
	_box(_body, Vector3(0.1, 0.12, 0.05), p, Vector3(0.0, 0.18, 0.065))
	if ArtStyle3D.detail_enabled():
		_cyl(_body, 0.025, 0.11, accent, 5, Vector3(0.0, 0.255, 0.065)).rotation.z = PI * 0.5
	# Helmet + glowing lamp (the signature). Phase 5 emission hierarchy:
	# ambient unit accents sit below the combat-tracer tier (2.2+).
	_cone(_body, 0.075, 0.06, steel, 6, Vector3(0.0, 0.33, 0.0))
	_glow(_body, Vector3(0.03, 0.03, 0.02), ArtStyle3D.PALETTE["lamp_warm"], 1.8, Vector3(0.0, 0.315, -0.055))
	# Belt trim in the faction accent.
	_box(_body, Vector3(0.135, 0.02, 0.09), accent, Vector3(0.0, 0.115, 0.0))
	# Pickaxe in the right hand.
	_tool = Node3D.new()
	_tool.position = Vector3(0.085, shoulder, 0.0)
	_body.add_child(_tool)
	_cyl(_tool, 0.012, 0.2, p, 5, Vector3(0.0, -0.07, -0.03)).rotation.x = 0.5
	_box(_tool, Vector3(0.15, 0.03, 0.02), steel, Vector3(0.0, 0.025, -0.115))
	_arm_l = _limb(_body, Vector3(-0.075, shoulder, 0.0), Vector3(0.04, 0.1, 0.04), body, 0.09)
	_arm_r = _limb(_body, Vector3(0.075, shoulder, 0.0), Vector3(0.04, 0.1, 0.04), body, 0.09)


func _build_swordsman(body: Color, accent: Color) -> void:
	var steel: Color = ArtStyle3D.PALETTE["steel"]
	var shoulder := _humanoid_base(body, ArtStyle3D.PALETTE["cloth_dark"], ArtStyle3D.PALETTE["skin"], 0.36)
	model_height = 0.36
	_cone(_body, 0.08, 0.09, steel, 6, Vector3(0.0, 0.335, 0.0))
	# Small shield on the left arm (accent face).
	_box(_body, Vector3(0.02, 0.14, 0.11), accent, Vector3(-0.095, 0.18, -0.01))
	# Long sword blade in the right hand.
	_tool = Node3D.new()
	_tool.position = Vector3(0.085, shoulder, 0.0)
	_body.add_child(_tool)
	_box(_tool, Vector3(0.025, 0.26, 0.01), steel, Vector3(0.0, 0.14, -0.02))
	_box(_tool, Vector3(0.07, 0.02, 0.02), accent, Vector3(0.0, 0.02, -0.02))
	_arm_l = _limb(_body, Vector3(-0.075, shoulder, 0.0), Vector3(0.04, 0.1, 0.04), body, 0.09)
	_arm_r = _limb(_body, Vector3(0.075, shoulder, 0.0), Vector3(0.04, 0.1, 0.04), body, 0.09)


func _build_archer(body: Color, accent: Color) -> void:
	var p: Color = ArtStyle3D.PALETTE["wood"]
	var shoulder := _humanoid_base(body, ArtStyle3D.PALETTE["cloth"], ArtStyle3D.PALETTE["skin"], 0.35)
	model_height = 0.35
	# Hood instead of a helmet.
	_cone(_body, 0.08, 0.12, ArtStyle3D.PALETTE["cloth"], 5, Vector3(0.0, 0.34, 0.005))
	# Quiiver on the back with accent fletching.
	_cyl(_body, 0.028, 0.13, ArtStyle3D.PALETTE["cloth_dark"], 5, Vector3(-0.03, 0.2, 0.06)).rotation.x = -0.35
	if ArtStyle3D.detail_enabled():
		_box(_body, Vector3(0.02, 0.05, 0.02), accent, Vector3(-0.055, 0.265, 0.085))
	# Bow arc held vertically in the left hand.
	_tool = Node3D.new()
	_tool.position = Vector3(-0.085, shoulder, 0.0)
	_body.add_child(_tool)
	_cyl(_tool, 0.014, 0.26, p, 5, Vector3(-0.02, -0.04, -0.02))
	_arm_l = _limb(_body, Vector3(-0.075, shoulder, 0.0), Vector3(0.035, 0.1, 0.035), body, 0.09)
	_arm_r = _limb(_body, Vector3(0.075, shoulder, 0.0), Vector3(0.035, 0.1, 0.035), body, 0.09)


func _build_wizard(body: Color, accent: Color) -> void:
	var p: Color = ArtStyle3D.PALETTE["wood"]
	# Robe instead of legs.
	_cone(_body, 0.105, 0.26, body, 6, Vector3(0.0, 0.13, 0.0))
	_box(_body, Vector3(0.085, 0.08, 0.08), ArtStyle3D.PALETTE["skin"], Vector3(0.0, 0.28, 0.0))
	model_height = 0.38
	# Wide-brim pointed hat — the signature (brim in team color, cone accent).
	_cyl(_body, 0.14, 0.02, body, 8, Vector3(0.0, 0.325, 0.0))
	_cone(_body, 0.085, 0.19, accent, 6, Vector3(0.0, 0.425, 0.0))
	# Staff with a glowing arcane orb.
	_tool = Node3D.new()
	_tool.position = Vector3(0.095, 0.22, 0.0)
	_body.add_child(_tool)
	_cyl(_tool, 0.011, 0.34, p, 5, Vector3(0.0, 0.03, -0.01))
	_glow(_tool, Vector3(0.045, 0.045, 0.045), accent, 1.6, Vector3(0.0, 0.22, -0.01))
	_arm_l = _limb(_body, Vector3(-0.075, 0.225, 0.0), Vector3(0.04, 0.1, 0.04), body, 0.09)
	_arm_r = _limb(_body, Vector3(0.075, 0.225, 0.0), Vector3(0.04, 0.1, 0.04), body, 0.09)


func _build_engineer(body: Color, accent: Color) -> void:
	var p: Color = ArtStyle3D.PALETTE["wood"]
	var steel: Color = ArtStyle3D.PALETTE["steel"]
	var shoulder := _humanoid_base(body, ArtStyle3D.PALETTE["cloth"], ArtStyle3D.PALETTE["skin"], 0.34)
	model_height = 0.34
	# Hard hat.
	_cone(_body, 0.075, 0.055, ArtStyle3D.PALETTE["ore_bright"], 6, Vector3(0.0, 0.325, 0.0))
	# Oversized tool backpack — no weapon.
	_box(_body, Vector3(0.12, 0.15, 0.06), accent, Vector3(0.0, 0.185, 0.07))
	if ArtStyle3D.detail_enabled():
		_cyl(_body, 0.03, 0.12, p, 5, Vector3(0.0, 0.275, 0.07)).rotation.z = PI * 0.5
	# Wrench: handle + jaw.
	_tool = Node3D.new()
	_tool.position = Vector3(0.085, shoulder, 0.0)
	_body.add_child(_tool)
	_box(_tool, Vector3(0.025, 0.14, 0.015), steel, Vector3(0.0, -0.05, -0.02))
	_cyl(_tool, 0.028, 0.015, steel, 6, Vector3(0.0, 0.035, -0.02))
	_arm_l = _limb(_body, Vector3(-0.075, shoulder, 0.0), Vector3(0.04, 0.1, 0.04), body, 0.09)
	_arm_r = _limb(_body, Vector3(0.075, shoulder, 0.0), Vector3(0.04, 0.1, 0.04), body, 0.09)


# ---------- Non-humanoid silhouettes ----------

func _build_dragon(body: Color, accent: Color) -> void:
	var belly: Color = ArtStyle3D.PALETTE["cloth_dark"]
	# Big body along the facing axis (-Z forward).
	_box(_body, Vector3(0.26, 0.22, 0.48), body, Vector3(0.0, 0.36, 0.02))
	_box(_body, Vector3(0.2, 0.06, 0.4), belly, Vector3(0.0, 0.26, 0.0))
	# Neck + head + snout + horns.
	_box(_body, Vector3(0.12, 0.12, 0.16), body, Vector3(0.0, 0.5, -0.3))
	_box(_body, Vector3(0.09, 0.07, 0.12), body, Vector3(0.0, 0.47, -0.42))
	_glow(_body, Vector3(0.025, 0.02, 0.015), accent, 1.4, Vector3(-0.045, 0.51, -0.37))
	_glow(_body, Vector3(0.025, 0.02, 0.015), accent, 1.4, Vector3(0.045, 0.51, -0.37))
	_cone(_body, 0.02, 0.08, ArtStyle3D.PALETTE["steel"], 4, Vector3(-0.045, 0.585, -0.28)).rotation.x = -0.4
	_cone(_body, 0.02, 0.08, ArtStyle3D.PALETTE["steel"], 4, Vector3(0.045, 0.585, -0.28)).rotation.x = -0.4
	# Stubby legs.
	for sx in [-0.09, 0.09]:
		for sz in [-0.14, 0.16]:
			_box(_body, Vector3(0.07, 0.14, 0.08), body, Vector3(sx, 0.07, sz))
	# Two flapping wing planes (accent tips).
	_wing_l = Node3D.new()
	_wing_l.position = Vector3(0.12, 0.46, 0.05)
	_body.add_child(_wing_l)
	_box(_wing_l, Vector3(0.44, 0.015, 0.24), body, Vector3(0.24, 0.0, 0.03))
	if ArtStyle3D.detail_enabled():
		_box(_wing_l, Vector3(0.12, 0.017, 0.2), accent, Vector3(0.42, 0.0, 0.03))
	_wing_r = Node3D.new()
	_wing_r.position = Vector3(-0.12, 0.46, 0.05)
	_body.add_child(_wing_r)
	_box(_wing_r, Vector3(0.44, 0.015, 0.24), body, Vector3(-0.24, 0.0, 0.03))
	if ArtStyle3D.detail_enabled():
		_box(_wing_r, Vector3(0.12, 0.017, 0.2), accent, Vector3(-0.42, 0.0, 0.03))
	# Tail tapering behind.
	_tail = Node3D.new()
	_tail.position = Vector3(0.0, 0.34, 0.26)
	_body.add_child(_tail)
	var tail_mi := _cone(_tail, 0.06, 0.4, body, 5, Vector3(0.0, 0.0, 0.2))
	tail_mi.rotation.x = PI * 0.5
	model_height = 0.7


func _build_pigeon(body: Color, accent: Color) -> void:
	# Potato/fallback courier pigeon: slate body, team breast + flight
	# feathers (the top-down read), fan tail, accent message tube.
	var slate: Color = ArtStyle3D.PALETTE["cloth"]
	_box(_body, Vector3(0.06, 0.055, 0.11), slate, Vector3(0.0, 0.065, 0.0))
	_box(_body, Vector3(0.056, 0.05, 0.05), body, Vector3(0.0, 0.07, -0.035))
	_box(_body, Vector3(0.04, 0.04, 0.042), slate, Vector3(0.0, 0.112, -0.055))
	_cone(_body, 0.009, 0.024, ArtStyle3D.PALETTE["ore_bright"], 4, Vector3(0.0, 0.108, -0.086)).rotation.x = -PI * 0.5
	# Fan tail.
	_box(_body, Vector3(0.07, 0.008, 0.06), body, Vector3(0.0, 0.06, 0.08))
	_box(_body, Vector3(0.074, 0.009, 0.014), ArtStyle3D.PALETTE["coal"], Vector3(0.0, 0.06, 0.112))
	# Message tube.
	_box(_body, Vector3(0.012, 0.012, 0.03), accent, Vector3(0.022, 0.03, 0.005))
	_wing_l = Node3D.new()
	_wing_l.position = Vector3(0.03, 0.09, 0.0)
	_body.add_child(_wing_l)
	_box(_wing_l, Vector3(0.07, 0.008, 0.07), slate, Vector3(0.035, 0.0, 0.005))
	_box(_wing_l, Vector3(0.08, 0.007, 0.06), body, Vector3(0.105, -0.002, 0.02))
	_wing_r = Node3D.new()
	_wing_r.position = Vector3(-0.03, 0.09, 0.0)
	_body.add_child(_wing_r)
	_box(_wing_r, Vector3(0.07, 0.008, 0.07), slate, Vector3(-0.035, 0.0, 0.005))
	_box(_wing_r, Vector3(0.08, 0.007, 0.06), body, Vector3(-0.105, -0.002, 0.02))
	model_height = 0.17


func _build_crawler(body: Color, accent: Color) -> void:
	var rock: Color = ArtStyle3D.PALETTE["rock_dark"]
	# Low, long body — the underground read.
	_box(_body, Vector3(0.16, 0.09, 0.4), rock, Vector3(0.0, 0.07, 0.0))
	_box(_body, Vector3(0.13, 0.07, 0.12), rock, Vector3(0.0, 0.06, -0.24))
	_glow(_body, Vector3(0.02, 0.015, 0.01), accent, 1.6, Vector3(-0.035, 0.07, -0.3))
	_glow(_body, Vector3(0.02, 0.015, 0.01), accent, 1.6, Vector3(0.035, 0.07, -0.3))
	# Dorsal spikes.
	for i in range(4):
		_cone(_body, 0.025, 0.08 - i * 0.012, body, 4, Vector3(0.0, 0.145, 0.1 - i * 0.1))
	# Side legs (skittering nubs).
	if ArtStyle3D.detail_enabled():
		for i in range(3):
			for sx in [-0.09, 0.09]:
				_box(_body, Vector3(0.05, 0.02, 0.03), rock, Vector3(sx, 0.03, 0.12 - i * 0.12))
	model_height = 0.16


# ---------- Material passes ----------

func _collect_meshes() -> void:
	for node in _body.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		_meshes.append(mi)
		var originals: Array = []
		for surface in range(mi.mesh.get_surface_count()):
			originals.append(mi.get_active_material(surface))
		_orig_materials[mi] = originals


## Necromancy: pull every body material toward the sickly green tint while
## preserving imported textures and each instance's material isolation.
func _apply_undead_tint() -> void:
	for mi in _meshes:
		var replacements: Array = []
		for surface in range(mi.mesh.get_surface_count()):
			var mat := mi.get_active_material(surface)
			if mat is ShaderMaterial:
				var shader_copy := (mat as ShaderMaterial).duplicate() as ShaderMaterial
				shader_copy.set_shader_parameter("tint_color", ArtStyle3D.UNDEAD_TINT)
				shader_copy.set_shader_parameter("tint_weight", 0.55)
				var accent_index := _accent_mats.find(mat)
				if accent_index >= 0:
					_accent_mats[accent_index] = shader_copy
				mi.set_surface_override_material(surface, shader_copy)
				replacements.append(shader_copy)
				continue
			var standard := mat as StandardMaterial3D
			if standard == null:
				replacements.append(null)
				continue
			var replacement := standard.duplicate() as StandardMaterial3D
			replacement.albedo_color = standard.albedo_color.lerp(ArtStyle3D.UNDEAD_TINT, 0.55)
			if standard.emission_enabled:
				ArtStyle3D.apply_emission(replacement,
					standard.emission.lerp(ArtStyle3D.UNDEAD_TINT, 0.55), standard.emission_energy_multiplier)
			mi.set_surface_override_material(surface, replacement)
			replacements.append(replacement)
		_orig_materials[mi] = replacements


static func _get_flash_material() -> StandardMaterial3D:
	if _flash_material == null:
		_flash_material = ArtStyle3D.get_material(Color(1, 1, 1), Color(1, 1, 1), 1.6)
	return _flash_material


func _set_flashing(on: bool) -> void:
	_flashing = on
	for mi in _meshes:
		for surface in range(mi.mesh.get_surface_count()):
			var original: Material = _orig_materials[mi][surface] as Material
			mi.set_surface_override_material(surface, _get_flash_material() if on else original)


func _on_faction_identified(team: GameManager.Team) -> void:
	if team != _team or not _using_imported or not is_instance_valid(_imported_instance):
		return
	UnitModelLoader.apply_faction(_imported_instance, _team, _accent_mats)
	if not _undead:
		return
	var accent := ArtStyle3D.faction_accent_color(_team, false).lerp(ArtStyle3D.UNDEAD_TINT, 0.55)
	for mi in _meshes:
		for surface in range(mi.mesh.get_surface_count()):
			var mat := mi.get_active_material(surface) as StandardMaterial3D
			if mat != null and mat.resource_name.to_lower().contains("accent"):
				mat.albedo_color = accent


func _exit_tree() -> void:
	if FactionManager.faction_identified.is_connected(_on_faction_identified):
		FactionManager.faction_identified.disconnect(_on_faction_identified)


# ---------- Animation driver ----------

## Per-frame pose sync, driven entirely by the live unit's state. `unit` is
## duck-typed (the real Unit in game, a fake in tests): it exposes _state,
## _attack_timer, _mine_timer, _mine_target_angle, _hit_flash_timer,
## _target_unit/_target_building/_target_position, global_position and
## get_flight_altitude(). `pos` is the caller's already-read unit position
## (the proxy sync reads it each frame); omitting it falls back to a fresh
## read so direct test callers keep working.
func sync_animation(unit: Node2D, delta: float, pos := Vector2(1e18, 1e18)) -> void:
	delta = clampf(delta, 0.0, 0.1)
	if _dead:
		if _signature != null:
			_signature.stop()
		_advance_death(delta)
		return
	var state: int = int(unit.get("_state"))
	if _logger_kit != null:
		_logger_kit.sync(unit)
	if state == Unit.State.DEAD:
		_dead = true
		_play_clip(UnitAnimationClips.DEATH)
		_advance_death(delta)
		return
	var want_flash: bool = float(unit.get("_hit_flash_timer")) > 0.0
	if want_flash != _flashing:
		_set_flashing(want_flash)
	if pos.x > 9e17:
		pos = unit.global_position
	var moved: float = pos.distance_to(_last_pos)
	var traveling := _has_travel_path(unit)
	if moved > 0.4:
		_last_dir = (pos - _last_pos) / moved
		_last_pos = pos
		_target_yaw = atan2(-_last_dir.x, -_last_dir.y)
	elif (state == Unit.State.MINE or state == Unit.State.CHOP) and not traveling:
		var angle := float(unit.get("_mine_target_angle"))
		_target_yaw = atan2(-cos(angle), -sin(angle))
	elif state == Unit.State.ATTACK or (state == Unit.State.REPAIR and not traveling):
		var aim := _attack_aim(unit, pos)
		if aim.length_squared() > 0.001:
			var n := aim.normalized()
			_target_yaw = atan2(-n.x, -n.y)
	_rig.rotation.y = lerp_angle(_rig.rotation.y, _target_yaw, minf(delta * 10.0, 1.0))
	_idle_time += delta
	if _flyer:
		_animate_flight(unit, delta, state)
	var use_clips := _animation_player != null
	if MOVE_STATES.has(state) or (traveling and [Unit.State.MINE, Unit.State.CHOP, Unit.State.REPAIR, Unit.State.DEPOSIT].has(state)):
		_last_attack_timer = -1.0
		_walk_phase += moved * 0.11
		if use_clips:
			_play_clip(UnitAnimationClips.WALK)
		_animate_move(state, not use_clips)
	elif state == Unit.State.ATTACK:
		var attack_timer := float(unit.get("_attack_timer"))
		if use_clips:
			var restart := _current_clip != UnitAnimationClips.ATTACK \
				or (_last_attack_timer >= 0.0 and attack_timer > _last_attack_timer + 0.001)
			_play_clip(UnitAnimationClips.ATTACK, restart)
			var cooldown := maxf(float(unit.data.attack_cooldown), 0.05)
			var duration := UnitAnimationClips.ATTACK_DURATION
			if _skeletal:
				duration = _animation_player.get_animation(UnitAnimationClips.ATTACK).length
			_animation_player.speed_scale = duration / cooldown
		_last_attack_timer = attack_timer
		_animate_attack(unit, not use_clips)
	elif (state == Unit.State.MINE or state == Unit.State.CHOP) and use_clips and _animation_player.has_animation(MINE_CLIP):
		_last_attack_timer = -1.0
		_play_clip(MINE_CLIP)
		var period := _swing_period(unit)
		_animation_player.speed_scale = _animation_player.get_animation(MINE_CLIP).length / period
		_animate_mine(unit)
	elif state == Unit.State.MINE or state == Unit.State.CHOP:
		_last_attack_timer = -1.0
		_stop_clips()
		_animate_mine(unit)
	elif state == Unit.State.REPAIR and use_clips and _animation_player.has_animation(REPAIR_CLIP) and _repair_active(unit):
		_last_attack_timer = -1.0
		_play_clip(REPAIR_CLIP)
		_animate_idle(false)
	else:
		_last_attack_timer = -1.0
		if use_clips:
			_play_clip(UnitAnimationClips.IDLE)
		_animate_idle(not use_clips)
	if _signature != null:
		_signature.sync(unit, delta)
	_advance_clip(delta)


func _has_travel_path(unit: Node2D) -> bool:
	var path: Variant = unit.get("_path")
	return path is PackedVector2Array and int(unit.get("_path_index")) < path.size()


func _play_clip(clip: StringName, restart := false) -> void:
	if _animation_player == null or not _animation_player.has_animation(clip) \
			or (_current_clip == clip and not restart):
		return
	if restart and _current_clip == clip:
		_animation_player.stop()
	_current_clip = clip
	_animation_player.speed_scale = 1.0
	_animation_player.play(clip, 0.08 if _skeletal else 0.0)


func _stop_clips() -> void:
	if _animation_player == null or _current_clip.is_empty():
		return
	_animation_player.stop()
	_current_clip = &""
	for pivot in _clip_base_rotations:
		if is_instance_valid(pivot):
			var base_rotation: Quaternion = _clip_base_rotations[pivot]
			pivot.quaternion = base_rotation


func _advance_clip(delta: float) -> void:
	if _animation_player != null and _animation_player.is_playing():
		_animation_player.advance(delta)


func _repair_active(unit: Node2D) -> bool:
	var target: Variant = unit.get("_repair_target")
	if target == null:
		return true
	if not target is Node2D or not is_instance_valid(target) or not target.has_method("can_be_repaired"):
		return false
	if not target.call("can_be_repaired"):
		return false
	var repair: Variant = unit.get("_repair")
	if repair != null and repair.get("_timber_owed") != null:
		var due := float(repair.get("_timber_owed")) + Constants.ENGINEER_REPAIR_TIMBER_PER_HP
		return EconomyManager.get_timber(int(unit.get("team"))) >= ceili(due)
	return true


func _attack_aim(unit: Node2D, pos: Vector2) -> Vector2:
	var t: Variant = unit.get("_target_unit")
	if is_instance_valid(t) and t is Node2D and t.global_position.distance_squared_to(pos) > 0.01:
		return t.global_position - pos
	var b: Variant = unit.get("_target_building")
	if is_instance_valid(b) and b is Node2D and b.global_position.distance_squared_to(pos) > 0.01:
		return b.global_position - pos
	var repair: Variant = unit.get("_repair_target")
	if is_instance_valid(repair) and repair is Node2D and repair.global_position.distance_squared_to(pos) > 0.01:
		return repair.global_position - pos
	var tp: Variant = unit.get("_target_position")
	if tp is Vector2 and tp.length_squared() > 0.01:
		return tp - pos
	return Vector2.ZERO


func _animate_flight(unit: Node2D, _delta: float, state: int) -> void:
	var altitude: float = float(unit.call("get_flight_altitude"))
	if altitude > 0.0:
		# Airborne: wing flap + gentle body bob.
		if _wing_l != null:
			var flap := sin(_idle_time * 7.0) * 0.7
			_wing_l.rotation.z = flap
			_wing_r.rotation.z = -flap
		_body.position.y = _body_base_y + sin(_idle_time * 3.1) * 0.03
	else:
		if _wing_l != null:
			_wing_l.rotation.z = lerpf(_wing_l.rotation.z, 0.9, 0.1)
			_wing_r.rotation.z = lerpf(_wing_r.rotation.z, -0.9, 0.1)
		_body.position.y = _body_base_y
	if _tail != null:
		_tail.rotation.y = sin(_idle_time * 3.0) * 0.2
	if state == Unit.State.MOVE:
		_walk_phase += 0.05


func _swing(pivot: Node3D, phase: float, amp: float) -> void:
	if pivot != null:
		pivot.rotation.x = sin(phase) * amp


func _animate_move(_state: int, animate_pivots := true) -> void:
	if animate_pivots:
		_swing(_arm_l, _walk_phase, 0.55)
		_swing(_arm_r, _walk_phase + PI, 0.55)
		_swing(_leg_l, _walk_phase + PI, 0.5)
		_swing(_leg_r, _walk_phase, 0.5)
		if _tool != null:
			_tool.rotation.x = sin(_walk_phase) * 0.15
	if _skeletal:
		return
	if _kind == &"crawler":
		_body.rotation.z = sin(_walk_phase) * 0.07
	else:
		_body.position.y = _body_base_y + absf(sin(_walk_phase)) * 0.012


func _animate_attack(unit: Node2D, animate_pivots := true) -> void:
	var cooldown := maxf(float(unit.data.attack_cooldown), 0.05)
	# _attack_timer counts down to 0 and resets to cooldown; phase 0 = just
	# struck, phase 1 = next strike about to land.
	var phase := 1.0 - clampf(float(unit.get("_attack_timer")) / cooldown, 0.0, 1.0)
	var strike := sin(phase * PI)
	if _skeletal:
		return
	if animate_pivots:
		if _tool != null:
			# Chop/thrust forward (-Z is the facing axis).
			_tool.rotation.x = -strike * (1.2 if _kind == &"wizard" else 0.9)
		if _arm_r != null:
			_arm_r.rotation.x = -strike * 0.8
		if _arm_l != null:
			# Archer "draw": the bow arm pulls back as the strike lands.
			_arm_l.rotation.x = strike * 0.4
	if _kind == &"crawler":
		_body.position.z = -strike * 0.05
	else:
		# Body lunge keyed on the same timer.
		_body.position.z = -strike * 0.03
	_body.position.y = _body_base_y


static func _swing_period(unit: Node2D) -> float:
	if int(unit.get("_state")) == Unit.State.CHOP:
		return 1.0 / Constants.LOGGER_SWINGS_PER_SEC
	return 1.0 / maxf(float(unit.data.mining_swings_per_sec), 0.1)


func _animate_mine(unit: Node2D) -> void:
	var period := _swing_period(unit)
	var phase := 1.0 - clampf(float(unit.get("_mine_timer")) / period, 0.0, 1.0)
	var swing := sin(phase * PI)
	# Aim the rig at the cell being dug.
	var angle: float = float(unit.get("_mine_target_angle"))
	_target_yaw = atan2(-cos(angle), -sin(angle))
	_rig.rotation.y = _target_yaw
	if _skeletal:
		return
	if _tool != null:
		_tool.rotation.x = -1.3 * swing
	if _arm_r != null:
		_arm_r.rotation.x = -swing * 0.7


func _animate_idle(animate_pivots := true) -> void:
	if not _skeletal:
		var breathe := sin(_idle_time * 2.2) * 0.008
		_body.position.y = _body_base_y + breathe
		_body.position.z = lerpf(_body.position.z, 0.0, 0.2)
		_body.rotation.z = lerpf(_body.rotation.z, 0.0, 0.2)
	if animate_pivots:
		_swing(_arm_l, _idle_time * 2.2, 0.06)
		_swing(_arm_r, _idle_time * 2.2 + PI, 0.06)
		_swing(_leg_l, 0.0, 0.0)
		_swing(_leg_r, 0.0, 0.0)
		if _tool != null:
			_tool.rotation.x = lerpf(_tool.rotation.x, 0.0, 0.1)


func _advance_death(delta: float) -> void:
	_dead_t += delta
	if not _skeletal:
		var k := minf(_dead_t / TOPPLE_TIME, 1.0)
		_body.rotation.x = -PI * 0.5 * k
	if _dead_t > TOPPLE_TIME:
		_body.position.y = _body_base_y - 0.06 * minf((_dead_t - TOPPLE_TIME) / SINK_TIME, 1.0)
	_advance_clip(delta)
