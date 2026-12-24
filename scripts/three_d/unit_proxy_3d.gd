## Phase 2 unit proxy (roadmap/3d-conversion/phase-2-art-pass.md §2.2).
##
## A Node3D that mirrors one live 2D unit: position, flight altitude, fog
## visibility (the sim flips unit.visible per fog — mirrored, never
## reimplemented), the sim's layer (surface vs underground), HP as a tiny
## camera-facing bar (counter-scaled, so the Phase 2 proxy-root scale-up
## doesn't grow it), and death (unit.died -> proxy dead; the manager frees
## it, the proxy never writes to the unit). The Phase 1 billboard Sprite3D
## is replaced by an R7 imported UnitModel3D rig (procedural on Potato); the
## ground blob shadow and the fog/HP mirroring are unchanged.
extends Node3D
class_name UnitProxy3D

const WORLD_SCALE: float = 0.01
## 3D rework Phase 2: proxy-root scale-up so units read at RTS distance — the
## models themselves stay untouched (unit_model_3d.gd). The blob shadow is a
## child and scales along; the HP bar is counter-scaled so it keeps its
## world size, and the selection rings track the scale via this constant.
const PROXY_SCALE: float = 1.4
## Phase 1 3D-rework sizing: ~half the old bar, so a selected army reads as
## neat ticks instead of a stripe band; the dark plate behind is the border.
## All sizes are world-space (pre-proxy-scale); _build_hp_bar counter-scales.
const HP_BAR_WIDTH: float = 0.28
const HP_BAR_HEIGHT: float = 0.04
const HP_BAR_BORDER: float = 0.015
const HP_BAR_LIFT: float = 0.16
const POISONED_BAR := Color(0.72, 0.3, 0.95)

static var _shadow_texture: ImageTexture
static var _halo_texture: ImageTexture
## Polish pass: soft team-colored ground halo under every unit so friend and
## foe read at RTS distance (dimmer than the selection ring by design).
const TEAM_HALO_ALPHA: float = 0.3
static var _bg_material: StandardMaterial3D

var unit: Node2D
var dead := false
var source_id: int = 0

var _model: UnitModel3D
var _shadow: Sprite3D
var _hp_bar: Node3D
var _hp_fg: MeshInstance3D
var _hp_mat: StandardMaterial3D
var _model_height: float = 0.4
var _underground_unit: bool = false
var _entry: Node = null
## Change-detection cache: the sync below runs every frame from the proxy
## manager, but only re-derives/writes what actually changed. Surface units
## re-sample the dune field when they move past _GROUND_RESAMPLE_DIST or when
## the field itself changes (storm flattening, structure clearances).
var _last_ground_pos := Vector2(1e9, 1e9)
var _last_height_revision := -1
var _ground_y := 0.0
var _last_hp := -1
var _last_max_hp := -1
var _distress: Label3D = null
var _hidden_mark: Label3D = null
var _distress_time: float = 0.0
var _last_bar_shown := false
var _last_poisoned := false
var _unposed_time: float = 0.0
var _last_camera_yaw := 0.0
const _GROUND_RESAMPLE_DIST: float = 8.0  # px; 1/4 cell keeps snap error tiny
## R3: cached shell terrain for dune ground-snap (null in standalone 2D and
## in tests that never sync — both stay flat).
var _terrain: Node = null


static func create(u: Node2D, prefer_skeletal := true) -> UnitProxy3D:
	var p := UnitProxy3D.new()
	p.unit = u
	p._underground_unit = u.is_underground
	p.scale = Vector3.ONE * PROXY_SCALE

	p._model = UnitModel3D.create(u, prefer_skeletal)
	p._model_height = p._model.model_height
	p.add_child(p._model)

	p._shadow = Sprite3D.new()
	p._shadow.texture = _get_shadow_texture()
	p._shadow.pixel_size = WORLD_SCALE * 2.0
	p._shadow.rotation_degrees.x = -90.0
	p._shadow.position.y = 0.02
	p._shadow.modulate = Color(0.0, 0.0, 0.0, 0.35)
	p.add_child(p._shadow)

	var halo := Sprite3D.new()
	halo.name = "TeamHalo"
	halo.texture = _get_halo_texture()
	halo.pixel_size = WORLD_SCALE * 0.5
	halo.rotation_degrees.x = -90.0
	halo.position.y = 0.025
	var tc: Color = ArtStyle3D.team_color(int(u.get("team")))
	halo.modulate = Color(tc.r, tc.g, tc.b, TEAM_HALO_ALPHA)
	halo.shaded = false
	halo.no_depth_test = false
	p.add_child(halo)

	p._build_hp_bar()

	u.died.connect(p._on_unit_died)
	u.tree_exiting.connect(p._on_unit_died)
	return p


static func _get_shadow_texture() -> ImageTexture:
	if _shadow_texture == null:
		var size := 64
		var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
		var center := Vector2(size, size) * 0.5
		for py in range(size):
			for px in range(size):
				var d := Vector2(px, py).distance_to(center) / (size * 0.5)
				var a := clampf(1.0 - d, 0.0, 1.0)
				img.set_pixel(px, py, Color(0.0, 0.0, 0.0, a))
		_shadow_texture = ImageTexture.create_from_image(img)
	return _shadow_texture


static func _get_halo_texture() -> ImageTexture:
	if _halo_texture == null:
		var size := 64
		var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
		var center := Vector2(size, size) * 0.5
		for py in range(size):
			for px in range(size):
				var d := Vector2(px, py).distance_to(center) / (size * 0.5)
				# Soft filled pool (no hard rim, so it never reads as the
				# selection ring).
				var a := clampf(1.0 - smoothstep(0.35, 1.0, d), 0.0, 1.0)
				img.set_pixel(px, py, Color(1.0, 1.0, 1.0, a))
		_halo_texture = ImageTexture.create_from_image(img)
	return _halo_texture


static func _get_bg_material() -> StandardMaterial3D:
	if _bg_material == null:
		_bg_material = StandardMaterial3D.new()
		_bg_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_bg_material.albedo_color = Color(0.05, 0.06, 0.08, 0.9)
		_bg_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return _bg_material


func _build_hp_bar() -> void:
	_hp_bar = Node3D.new()
	# Counter the proxy-root scale: the bar keeps its authored world size and
	# still crowns the scaled silhouette (model_height is pre-scale, so the
	# lift is divided back out of the scaled parent space).
	_hp_bar.scale = Vector3.ONE / PROXY_SCALE
	_hp_bar.position.y = (_model_height + HP_BAR_LIFT) / PROXY_SCALE
	# Dark border plate: slightly larger than the fill so it frames it.
	var bg := MeshInstance3D.new()
	var bg_mesh := QuadMesh.new()
	bg_mesh.size = Vector2(HP_BAR_WIDTH + HP_BAR_BORDER * 2.0, HP_BAR_HEIGHT + HP_BAR_BORDER * 2.0)
	bg.mesh = bg_mesh
	bg.set_material_override(_get_bg_material())
	_hp_bar.add_child(bg)
	_hp_fg = MeshInstance3D.new()
	var fg_mesh := QuadMesh.new()
	fg_mesh.size = Vector2(HP_BAR_WIDTH, HP_BAR_HEIGHT)
	_hp_fg.mesh = fg_mesh
	# Sit a hair in front of the border plate so the frame never z-fights.
	_hp_fg.position.z = 0.002
	_hp_mat = StandardMaterial3D.new()
	_hp_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_hp_fg.set_material_override(_hp_mat)
	_hp_bar.add_child(_hp_fg)
	_hp_bar.visible = false
	add_child(_hp_bar)


## Per-frame mirror of the live unit, driven from EntityProxies3D with the
## frame delta (the proxy keeps no _process of its own). underground_view is
## the rig's current Tab layer; the unit shows iff it is on that layer AND
## the sim considers it visible to the player (fog). Change-detected: a
## proxy that is already off-layer or fog-hidden returns after the cheap
## visibility read, and visible proxies re-sample the dune field / rewrite
## the HP bar only on real changes — at army scale the no-op fast path is
## the common case. `delta` defaults so existing two-arg test callers keep
## working (animation just advances a standstill tick). `pose` false moves the
## body but leaves limbs and facing for a later call, which catches up on the
## time skipped.
func sync_from_entity(underground_view: bool, camera_yaw: float, delta: float = 0.016, pose: bool = true) -> void:
	if dead or unit == null or not is_instance_valid(unit):
		return
	# The first-person player is looking out of this body.
	var now_visible: bool = _on_layer(underground_view) and unit.visible and unit.get("avatar") != true
	if not now_visible and not visible:
		# Off the active layer or fog-hidden: nothing renders, so no pose,
		# ground-snap, or HP-bar work is needed. A visibility flip, a move,
		# or an hp/selection change drops through to the full sync below.
		return
	visible = now_visible
	var pos: Vector2 = unit.global_position
	# R3: surface units ground-snap to the dune field (underground floor is
	# flat 0, flyers lift the model from the snapped base).
	if not _underground_unit and is_inside_tree():
		if pos.distance_squared_to(_last_ground_pos) > _GROUND_RESAMPLE_DIST * _GROUND_RESAMPLE_DIST:
			_resample_ground(pos)
		else:
			var rev := _height_revision()
			if rev != _last_height_revision:
				_resample_ground(pos)
	global_position = Vector3(pos.x * WORLD_SCALE, _ground_y, pos.y * WORLD_SCALE)
	var altitude: float = float(unit.call("get_flight_altitude")) * WORLD_SCALE
	# The model's feet sit at local y=0; flying units lift the whole rig.
	_model.position.y = altitude
	_unposed_time += delta
	if pose:
		_model.sync_animation(unit, _unposed_time, pos)
		_unposed_time = 0.0
	if camera_yaw != _last_camera_yaw:
		_last_camera_yaw = camera_yaw
		_hp_bar.rotation.y = camera_yaw
	_sync_distress(delta)
	_sync_hidden_mark()
	var max_hp := int(unit.data.max_hp)
	if max_hp > 0:
		var hp := int(unit.hp)
		# Selected or hovered units always show their bar (2D parity:
		# unit_rendering.gd); otherwise only while damaged. get() so test
		# doubles without those properties keep working.
		var bar_shown: bool = unit.get("selected") == true or unit.get("hovered") == true \
				or hp < max_hp
		var poisoned: bool = unit.has_method("is_poisoned") and unit.call("is_poisoned")
		if hp != _last_hp or max_hp != _last_max_hp or bar_shown != _last_bar_shown or poisoned != _last_poisoned:
			_last_poisoned = poisoned
			_last_hp = hp
			_last_max_hp = max_hp
			_last_bar_shown = bar_shown
			var ratio := clampf(float(hp) / float(max_hp), 0.0, 1.0)
			_hp_bar.visible = ratio > 0.0 and bar_shown
			_hp_fg.scale.x = maxf(ratio, 0.001)
			# QuadMesh scales about its center; shift left so the bar drains
			# right-to-left from a fixed left edge.
			_hp_fg.position.x = -HP_BAR_WIDTH * (1.0 - ratio) * 0.5
			_hp_mat.albedo_color = POISONED_BAR if poisoned else Color(1.0 - ratio, 0.75 * ratio + 0.15, 0.15, 1.0)
	else:
		if _hp_bar.visible:
			_hp_bar.visible = false


## Blinking SOS over a miner that is cut off from its ladder. Enemy miners
## keep their trouble to themselves.
func _sync_distress(delta: float) -> void:
	var calling: bool = unit.get("trapped") == true and unit.get("team") == GameManager.Team.PLAYER
	if not calling:
		if _distress != null:
			_distress.queue_free()
			_distress = null
		return
	if _distress == null:
		_distress = Label3D.new()
		_distress.text = "SOS"
		_distress.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_distress.no_depth_test = true
		_distress.pixel_size = 0.003 if Presentation3D.first_person else 0.009
		_distress.font_size = 32
		_distress.outline_size = 10
		_distress.position.y = 0.62
		add_child(_distress)
	_distress_time += delta
	_distress.modulate = Color(1.0, 0.5, 0.2, 0.55 + 0.45 * sin(_distress_time * 6.0))


## Own swordsmen hiding among trees (Wild) say so while selected or hovered.
func _sync_hidden_mark() -> void:
	var wanted: bool = unit.get("concealed") == true and (unit.get("selected") == true or unit.get("hovered") == true)
	if wanted == (_hidden_mark != null):
		return
	if not wanted:
		_hidden_mark.queue_free()
		_hidden_mark = null
		return
	_hidden_mark = Label3D.new()
	_hidden_mark.text = "hidden"
	_hidden_mark.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_hidden_mark.no_depth_test = true
	_hidden_mark.pixel_size = 0.007
	_hidden_mark.font_size = 26
	_hidden_mark.outline_size = 8
	_hidden_mark.modulate = ArtStyle3D.FACTION_ACCENTS["wild"].lightened(0.3)
	_hidden_mark.position.y = 0.62
	add_child(_hidden_mark)


## The sim keeps a climber on its old layer until the far end of the ladder.
## Show what the art shows instead: on the surface a climber is gone once it is
## inside the mine portal, and underground it appears as it drops out of the
## crust into the shaft.
func _on_layer(underground_view: bool) -> bool:
	var state: Variant = unit.get("_state")
	if state == Unit.State.CLIMB_DOWN or state == Unit.State.CLIMB_UP:
		var entry := _climb_entry()
		if entry != null:
			var top: Vector2 = entry.call("get_ladder_top")
			var pos: Vector2 = unit.global_position
			if absf(pos.x - top.x) <= 8.0 and pos.y > top.y + 6.0:
				return underground_view and pos.y >= GridWorld.CELL_SIZE
	return unit.is_underground == underground_view


func _climb_entry() -> Node:
	if _entry != null and is_instance_valid(_entry):
		return _entry
	if not is_inside_tree():
		return null
	for e in get_tree().get_nodes_in_group("mine_entries"):
		if e.get("team") == unit.get("team") and e.has_method("get_ladder_top"):
			_entry = e
			return e
	return null


func _resample_ground(pos: Vector2) -> void:
	_last_ground_pos = pos
	if _terrain == null or not is_instance_valid(_terrain):
		_terrain = Presentation3D.terrain(get_tree())
		_last_height_revision = -1
	if _terrain == null:
		return
	if _terrain.has_method("ground_height_revision"):
		_last_height_revision = int(_terrain.call("ground_height_revision"))
	_ground_y = float(_terrain.call("world_height_at", pos.x * WORLD_SCALE, pos.y * WORLD_SCALE))


func _height_revision() -> int:
	if _terrain != null and is_instance_valid(_terrain) \
			and _terrain.has_method("ground_height_revision"):
		return int(_terrain.call("ground_height_revision"))
	return _last_height_revision


func _on_unit_died(_arg: Variant = null) -> void:
	dead = true
