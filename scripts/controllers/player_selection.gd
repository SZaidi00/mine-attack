class_name PlayerSelection
extends RefCounted

var pc: PlayerController

## Double-click window (ms) for "select every unit of this type".
const DOUBLE_CLICK_MSEC: int = 350
var _last_click_unit: Unit = null
var _last_click_msec: int = -100000


func _init(p: PlayerController) -> void:
	pc = p


func _update_selection_box(current: Vector2) -> void:
	if pc.selection_box == null:
		return
	pc.selection_box.position = Vector2(min(pc._drag_start.x, current.x), min(pc._drag_start.y, current.y))
	pc.selection_box.size = (pc._drag_start - current).abs()


func _single_select(screen_pos: Vector2) -> void:
	var world_pos: Vector2 = pc._commands._screen_to_world(screen_pos)
	var shift: bool = Input.is_key_pressed(KEY_SHIFT)
	# Check units first.
	var clicked_unit: Unit = _unit_at(world_pos)
	if clicked_unit != null and clicked_unit.team == GameManager.Team.PLAYER:
		var now: int = Time.get_ticks_msec()
		var double: bool = clicked_unit == _last_click_unit and now - _last_click_msec <= DOUBLE_CLICK_MSEC
		_last_click_unit = null if double else clicked_unit
		_last_click_msec = now
		if double:
			select_same_type(clicked_unit, shift)
			return
		if shift:
			if not pc._selected_units.has(clicked_unit):
				pc._selected_units.append(clicked_unit)
			_select_units(pc._selected_units)
		else:
			_select_units([clicked_unit])
		return
	# Then own placeable structures (towers/walls/lanterns/traps).
	var clicked_structure: Node2D = _own_structure_at(world_pos)
	if clicked_structure != null:
		if shift:
			if not pc._selected_structures.has(clicked_structure):
				pc._selected_structures.append(clicked_structure)
			_select_structures(pc._selected_structures)
		else:
			_select_structures([clicked_structure])
		return
	# Then buildings.
	var clicked_building: Node2D = _building_at(world_pos)
	if clicked_building != null and clicked_building.get("team") == GameManager.Team.PLAYER:
		if not shift:
			pc._inspected_enemy = null
			_select_units([])
			pc._selected_base = clicked_building
			clicked_building.set("selected", true)
		return
	# Enemy units can't be selected — a left click inspects them instead: the
	# HUD top bar shows the unit's name and live HP. Fog of War still applies
	# (_enemy_unit_at only finds units the player can currently see).
	var enemy_unit: Unit = _enemy_unit_at(world_pos)
	if enemy_unit != null:
		_select_units([])
		pc._inspected_enemy = enemy_unit
		return
	if shift:
		return
	pc._inspected_enemy = null
	_select_units([])


## Double-click: every living player unit of the clicked unit's type on the
## same layer (surface or underground). Shift adds them to the selection.
func select_same_type(sample: Unit, additive: bool = false) -> void:
	var picked: Array = pc._selected_units.duplicate() if additive else []
	for u in pc.get_tree().get_nodes_in_group("player"):
		if not (u is Unit) or u._state == Unit.State.DEAD or picked.has(u):
			continue
		if u.data.unit_name == sample.data.unit_name and u.is_underground == sample.is_underground:
			picked.append(u)
	_select_units(picked)


func _box_select(start: Vector2, end: Vector2) -> void:
	var units: Array = []
	var min_p: Vector2 = Vector2(min(start.x, end.x), min(start.y, end.y))
	var max_p: Vector2 = Vector2(max(start.x, end.x), max(start.y, end.y))
	var tree: SceneTree = pc.get_tree()
	var shell: Node3D = Presentation3D.shell(tree)
	var canvas: Transform2D = pc.get_viewport().get_canvas_transform()
	for unit in tree.get_nodes_in_group("player"):
		# Feet or combat body (flying dragons) — either inside the box counts.
		var feet_sp: Vector2
		var combat_sp: Vector2
		if shell != null:
			# 3D shell: the canvas transform belongs to the hidden sim Camera2D,
			# which no longer tracks the rig (dolly zoom, zoom-to-cursor, and the
			# 55/82.5-degree pitches exist only on the rig), so project each unit
			# through the rig camera instead — the same branch _screen_to_world
			# takes. The combat body lifts straight up from the feet by the
			# flight altitude, matching what unit proxies render.
			var altitude: float = float(unit.call("get_flight_altitude"))
			feet_sp = Presentation3D.screen_position(tree, unit.global_position)
			combat_sp = Presentation3D.screen_position(tree, unit.global_position, altitude)
		else:
			feet_sp = canvas * unit.global_position
			combat_sp = canvas * unit.get_combat_position()
		var feet_in: bool = feet_sp.x >= min_p.x and feet_sp.x <= max_p.x and feet_sp.y >= min_p.y and feet_sp.y <= max_p.y
		var combat_in: bool = combat_sp.x >= min_p.x and combat_sp.x <= max_p.x and combat_sp.y >= min_p.y and combat_sp.y <= max_p.y
		if feet_in or combat_in:
			units.append(unit)
	if Input.is_key_pressed(KEY_SHIFT):
		for u in units:
			if not pc._selected_units.has(u):
				pc._selected_units.append(u)
		_select_units(pc._selected_units)
	else:
		_select_units(units)


func _select_units(units: Array) -> void:
	for u in pc._selected_units:
		if is_instance_valid(u):
			u.selected = false
			u.queue_redraw()
	pc._selected_units = units
	_deselect_base()
	if not units.is_empty():
		# A real selection replaces any enemy inspection.
		pc._inspected_enemy = null
	for u in pc._selected_units:
		if is_instance_valid(u):
			u.selected = true
			u.queue_redraw()
	# Selecting units clears any selected structures.
	for s in pc._selected_structures:
		if is_instance_valid(s):
			s.selected = false
			s.queue_redraw()
	pc._selected_structures = []


func _deselect_base() -> void:
	if is_instance_valid(pc._selected_base):
		pc._selected_base.set("selected", false)
	pc._selected_base = null


func _select_structures(structures: Array) -> void:
	for s in pc._selected_structures:
		if is_instance_valid(s):
			s.selected = false
			s.queue_redraw()
	pc._selected_structures = structures
	_deselect_base()
	pc._inspected_enemy = null
	for s in pc._selected_structures:
		if is_instance_valid(s):
			s.selected = true
			s.queue_redraw()
	# Selecting structures clears any selected units.
	for u in pc._selected_units:
		if is_instance_valid(u):
			u.selected = false
			u.queue_redraw()
	pc._selected_units = []


func _unit_at(world_pos: Vector2) -> Unit:
	var best: Unit = null
	var best_dist: float = 999999.0
	for unit in pc.get_tree().get_nodes_in_group("units"):
		var d: float = unit.get_combat_position().distance_to(world_pos)
		if d < GridWorld.CELL_SIZE / 1.5 and d < best_dist:
			best_dist = d
			best = unit
	return best


func _enemy_unit_at(world_pos: Vector2) -> Unit:
	var unit: Unit = _unit_at(world_pos)
	# Fog of War: hidden enemy units cannot be clicked (their ghost is a
	# memory, not a target).
	if unit != null and unit.team != GameManager.Team.PLAYER \
			and pc._grid.is_visible_to(GameManager.Team.PLAYER, unit.global_position):
		return unit
	return null


## Enemy structure near the click point (Fog of War: only while visible).
func _enemy_structure_at(world_pos: Vector2) -> Node2D:
	for group: String in ["lanterns", "towers", "walls", "lumber_camps"]:
		for structure in pc.get_tree().get_nodes_in_group(group):
			if structure.team == GameManager.Team.PLAYER:
				continue
			if not pc._grid.is_visible_to(GameManager.Team.PLAYER, structure.global_position):
				continue
			if structure.global_position.distance_to(world_pos) < GridWorld.CELL_SIZE:
				return structure
	return null


## Own placeable structure near the click point (lanterns/towers/walls/traps).
func _own_structure_at(world_pos: Vector2) -> Node2D:
	for group: String in ["lanterns", "towers", "walls", "traps", "lumber_camps"]:
		for structure in pc.get_tree().get_nodes_in_group(group):
			if structure.team != GameManager.Team.PLAYER:
				continue
			if structure.global_position.distance_to(world_pos) < GridWorld.CELL_SIZE:
				return structure
	return null


func _building_at(world_pos: Vector2) -> Node2D:
	# Pick against the building's full body rect (base plus sprite height)
	# instead of a radius around its base point, so clicks anywhere on the
	# building register as building clicks.
	var best: Node2D = null
	var best_dist: float = 999999.0
	for building in pc.get_tree().get_nodes_in_group("buildings"):
		var rect: Rect2 = building.call("get_bounds_rect")
		if not rect.has_point(world_pos):
			continue
		var d: float = building.global_position.distance_squared_to(world_pos)
		if d < best_dist:
			best_dist = d
			best = building
	return best


func _enemy_building_at(world_pos: Vector2) -> Node2D:
	var building: Node2D = _building_at(world_pos)
	if building != null and building.get("team") != GameManager.Team.PLAYER:
		return building
	return null


func _mine_entry_at(world_pos: Vector2) -> Node2D:
	var best: Node2D = null
	var best_dist: float = 999999.0
	for entry in pc.get_tree().get_nodes_in_group("mine_entries"):
		var d: float = entry.global_position.distance_to(world_pos)
		if d < GridWorld.CELL_SIZE * 2.0 and d < best_dist:
			best_dist = d
			best = entry
	return best


func _filter_miners(units: Array) -> Array:
	return units.filter(func(u): return u.data.is_miner)


func _filter_engineers(units: Array) -> Array:
	return units.filter(func(u): return u.data.is_engineer)


func _filter_crawlers(units: Array) -> Array:
	return units.filter(func(u): return u.data.is_crawler)


## Own repairable structure near the click point: placeables within a cell
## (traps excluded — engineers only fix walls/towers/lanterns), or the team's
## building picked against its full body rect.
func _friendly_structure_at(world_pos: Vector2) -> Node2D:
	for group: String in ["lanterns", "towers", "walls", "lumber_camps"]:
		for structure in pc.get_tree().get_nodes_in_group(group):
			if structure.team != GameManager.Team.PLAYER:
				continue
			if structure.global_position.distance_to(world_pos) < GridWorld.CELL_SIZE:
				return structure
	var building: Node2D = _building_at(world_pos)
	if building != null and building.get("team") == GameManager.Team.PLAYER:
		return building
	return null


func _filter_fighters(units: Array) -> Array:
	return units.filter(func(u): return u.data.is_fighter)


func _filter_dragons(units: Array) -> Array:
	return units.filter(func(u): return u.data != null and u.data.unit_name.to_lower() == "dragon")
