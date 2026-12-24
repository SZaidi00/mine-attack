## Phase 1 entity proxy manager (roadmap/3d-conversion/phase-1-25d-port.md §1.3).
##
## Reconciles 3D proxies against the live sim: scans the unit/structure
## groups on a short interval and spawns missing proxies (keyed by instance
## id, so a unit leaving its group on death — _die() removes it before the
## 1s fade — cues a cull without polling liveness). Units also sync every
## frame (position/altitude/fog/layer/HP bar); structures refresh at
## reconcile time (static, but construction alpha and fog visibility
## change). Layer (Tab) switches come in via set_underground_view().
extends Node3D

signal structure_set_changed  # a reconcile spawned/culled structure proxies

const RECONCILE_INTERVAL: float = 0.2
## With more units than this on screen, each is posed every other frame (limbs,
## facing, wings). Bodies still move every frame.
const CROWD_SIZE: int = 100
## Units outside the view follow the sim every this many frames.
const OFF_SCREEN_FRAMES: int = 4
## How far outside the view a unit still counts as on screen (world units).
const SCREEN_MARGIN: float = 1.0
const STRUCTURE_GROUPS: Array[StringName] = [
	&"buildings", &"towers", &"lanterns", &"walls", &"traps", &"lumber_camps", &"mine_entries", &"ladders",
]

var _units_container: Node3D
var _structures_container: Node3D
var _grid: GridWorld
var _effects_container: Node3D
var _camera: Camera3D

var _unit_proxies: Array[UnitProxy3D] = []
var _unit_proxy_ids: Dictionary = {}  # unit instance id -> proxy
var _structure_proxies: Array[StructureProxy3D] = []
var _structure_proxy_ids: Dictionary = {}  # structure instance id -> proxy
var _reconcile_accum := 0.0
var _underground_view := false
var _posed_last_frame: int = 0
var _frame: int = 0
var _pose_turn := false


func setup(units_c: Node3D, structures_c: Node3D, grid: GridWorld, effects_c: Node3D, camera: Camera3D) -> void:
	_units_container = units_c
	_structures_container = structures_c
	_grid = grid
	_effects_container = effects_c
	_camera = camera


func set_underground_view(underground: bool) -> void:
	_underground_view = underground
	for p in _structure_proxies:
		p.refresh(_underground_view)


## 3D rework phase 4: live palette swap (colorblind toggle). Team colors
## feed in through ArtStyle3D.team_color() at proxy build time, so dropping
## every proxy and letting the next reconcile respawn them re-skins the
## board without touching the sim.
func rebuild_all() -> void:
	for p in _unit_proxies:
		p.queue_free()
	_unit_proxies.clear()
	_unit_proxy_ids.clear()
	for p in _structure_proxies:
		p.queue_free()
	_structure_proxies.clear()
	_structure_proxy_ids.clear()
	_reconcile_accum = RECONCILE_INTERVAL


func _process(delta: float) -> void:
	_reconcile_accum += delta
	if _reconcile_accum >= RECONCILE_INTERVAL:
		_reconcile_accum = 0.0
		var reconcile_start := Time.get_ticks_usec() if Probe3D.enabled else 0
		_reconcile()
		if Probe3D.enabled:
			Probe3D.add("proxy_reconcile", (Time.get_ticks_usec() - reconcile_start) / 1000.0)
	var camera_yaw: float = _camera.global_rotation.y
	var probe_start := Time.get_ticks_usec() if Probe3D.enabled else 0
	var frustum: Array[Plane] = _camera.get_frustum()
	var crowd: bool = _posed_last_frame > CROWD_SIZE
	_posed_last_frame = 0
	_pose_turn = not _pose_turn
	_frame += 1
	for i in range(_unit_proxies.size()):
		var p: UnitProxy3D = _unit_proxies[i]
		if p.dead:
			continue
		var pose: bool = _on_screen(frustum, p.global_position)
		# Nobody sees this one: every few frames is enough to notice it walk in
		# (the margin around the view is wider than a unit gets in that time).
		if not pose and p.visible and (i + _frame) % OFF_SCREEN_FRAMES != 0:
			p._unposed_time += delta
			continue
		if pose and p.visible:
			_posed_last_frame += 1
		if crowd and (i % 2 == 0) != _pose_turn:
			pose = false
		p.sync_from_entity(_underground_view, camera_yaw, delta, pose)
	if Probe3D.enabled:
		Probe3D.add("unit_sync", (Time.get_ticks_usec() - probe_start) / 1000.0)


func _on_screen(frustum: Array[Plane], pos: Vector3) -> bool:
	for plane in frustum:
		if plane.distance_to(pos) > SCREEN_MARGIN:
			return false
	return true


func _reconcile() -> void:
	# Units.
	var seen_units := {}
	for unit in get_tree().get_nodes_in_group("units"):
		seen_units[unit.get_instance_id()] = true
		if not _unit_proxy_ids.has(unit.get_instance_id()):
			var proxy := UnitProxy3D.create(unit)
			proxy.source_id = unit.get_instance_id()
			_units_container.add_child(proxy)
			_unit_proxies.append(proxy)
			_unit_proxy_ids[unit.get_instance_id()] = proxy
	for i in range(_unit_proxies.size() - 1, -1, -1):
		var p: UnitProxy3D = _unit_proxies[i]
		var uid := p.source_id
		if p.unit != null and is_instance_valid(p.unit):
			uid = p.unit.get_instance_id()
		if p.dead or not seen_units.has(uid):
			_unit_proxies.remove_at(i)
			_unit_proxy_ids.erase(uid)
			p.queue_free()

	# Structures.
	var structures_changed := false
	var seen_structures := {}
	for group in STRUCTURE_GROUPS:
		for s in get_tree().get_nodes_in_group(group):
			seen_structures[s.get_instance_id()] = true
			if not _structure_proxy_ids.has(s.get_instance_id()):
				var proxy := StructureProxy3D.create(s, _grid)
				proxy.source_id = s.get_instance_id()
				_structures_container.add_child(proxy)
				_structure_proxies.append(proxy)
				_structure_proxy_ids[s.get_instance_id()] = proxy
				structures_changed = true
	for i in range(_structure_proxies.size() - 1, -1, -1):
		var p: StructureProxy3D = _structure_proxies[i]
		var sid := p.source_id
		if p.entity != null and is_instance_valid(p.entity):
			sid = p.entity.get_instance_id()
		if p.dead or not seen_structures.has(sid):
			_structure_proxies.remove_at(i)
			_structure_proxy_ids.erase(sid)
			p.queue_free()
			structures_changed = true
		else:
			p.refresh(_underground_view)
	if structures_changed:
		structure_set_changed.emit()
