class_name PlayerCommands
extends RefCounted

const _ORDER_MARKER_SCENE: PackedScene = preload("res://scenes/effects/order_marker.tscn")

var pc: PlayerController


func _init(p: PlayerController) -> void:
	pc = p


func _issue_command(screen_pos: Vector2, shift_queued: bool = false) -> void:
	# Belt and braces: a right-click while rally placement is armed cancels it
	# (normally swallowed earlier in _unhandled_input).
	if pc._rally_armed:
		pc._rally_armed = false
		return
	if pc._spawn_point_armed:
		pc._spawn_point_armed = false
		return

	# Drop dead units from the selection before issuing anything.
	pc._selected_units = pc._selected_units.filter(func(u): return is_instance_valid(u))
	if pc._selected_units.is_empty():
		if pc.is_base_selected():
			set_rally_at(_screen_to_world(screen_pos), shift_queued)
			return
		DebugLog.log_reject("PlayerController", "RMB command", "no selected units")
		return
	var world_pos: Vector2 = _screen_to_world(screen_pos)
	var grid_pos: Vector2i = pc._grid.world_to_grid(world_pos)

	# Resolution order is deterministic and exclusive: exactly one command (or
	# one rejection) is produced per right-click.
	# 1. Enemy unit clicked -> attack with fighters (crawlers join: they are the
	# underground attackers, so a raider squad must be orderable onto miners).
	var enemy_unit: Unit = pc._selection._enemy_unit_at(world_pos)
	if enemy_unit != null:
		var fighters: Array = pc._selection._filter_fighters(pc._selected_units)
		fighters.append_array(pc._selection._filter_crawlers(pc._selected_units))
		if fighters.is_empty():
			_reject_command("attack_unit", "no fighters selected", world_pos)
			return
		# Only order units that can actually hurt the target (e.g. dragons are
		# immune to swordsmen — mixed selections should still send archers).
		var capable: Array = []
		for u in fighters:
			if u.can_damage_unit(enemy_unit):
				capable.append(u)
		if capable.is_empty():
			_reject_command("attack_unit", "target immune to selected units", world_pos)
			return
		DebugLog.log_command("PlayerController", "attack_unit", "target=%d fighters=%d" % [enemy_unit.get_instance_id(), capable.size()])
		for u in capable:
			_issue_or_queue(u, {"type": "attack_unit", "target": enemy_unit}, shift_queued)
		_spawn_order_marker(world_pos, Color("#E5E7EB") if shift_queued else Color("#B91C1C"), 0.75 if shift_queued else 1.0)
		_spawn_attack_telegraph(capable, world_pos)
		return

	# 2. Enemy building clicked -> attack with fighters.
	var enemy_building: Node2D = pc._selection._enemy_building_at(world_pos)
	if enemy_building != null:
		var fighters: Array = pc._selection._filter_fighters(pc._selected_units)
		if fighters.is_empty():
			_reject_command("attack_building", "no fighters selected", world_pos)
			return
		DebugLog.log_command("PlayerController", "attack_building", "target=%d fighters=%d" % [enemy_building.get_instance_id(), fighters.size()])
		for u in fighters:
			_issue_or_queue(u, {"type": "attack_building", "target": enemy_building}, shift_queued)
		_spawn_order_marker(world_pos, Color("#E5E7EB") if shift_queued else Color("#B91C1C"), 0.75 if shift_queued else 1.0)
		_spawn_attack_telegraph(fighters, world_pos)
		return

	# 2b. Enemy structure clicked (lantern/tower/wall) -> attack with fighters.
	var enemy_structure: Node2D = pc._selection._enemy_structure_at(world_pos)
	if enemy_structure != null:
		var fighters: Array = pc._selection._filter_fighters(pc._selected_units)
		if fighters.is_empty():
			_reject_command("attack_structure", "no fighters selected", world_pos)
			return
		DebugLog.log_command("PlayerController", "attack_structure", "target=%d fighters=%d" % [enemy_structure.get_instance_id(), fighters.size()])
		for u in fighters:
			_issue_or_queue(u, {"type": "attack_building", "target": enemy_structure}, shift_queued)
		_spawn_order_marker(world_pos, Color("#E5E7EB") if shift_queued else Color("#B91C1C"), 0.75 if shift_queued else 1.0)
		_spawn_attack_telegraph(fighters, world_pos)
		return

	# 2c. Damaged friendly structure clicked with engineers selected -> repair.
	# (Full-HP structures fall through to the move default; no engineers
	# selected likewise — mixed selections still move everyone.)
	var friendly_structure: Node2D = pc._selection._friendly_structure_at(world_pos)
	if friendly_structure != null and friendly_structure.has_method("needs_repair") and friendly_structure.needs_repair():
		var engineers: Array = pc._selection._filter_engineers(pc._selected_units)
		if not engineers.is_empty():
			DebugLog.log_command("PlayerController", "repair_structure", "target=%d engineers=%d" % [friendly_structure.get_instance_id(), engineers.size()])
			for u in engineers:
				u.repair_structure(friendly_structure)
			return

	# 3. Central wall clicked with miners selected -> breach.
	var miners: Array = pc._selection._filter_miners(pc._selected_units)
	if pc._grid.is_central_wall(grid_pos) and not miners.is_empty():
		DebugLog.log_command("PlayerController", "breach_wall", "cell=%s miners=%d" % [str(grid_pos), miners.size()])
		for u in miners:
			_issue_or_queue(u, {"type": "mine_cell", "cell": grid_pos}, shift_queued)
		_spawn_order_marker(world_pos, Color("#E5E7EB") if shift_queued else Color("#FBBF24"), 0.75 if shift_queued else 1.0)
		return

	# 3b. A tree (or an own lumber camp) clicked with miners selected -> chop.
	var tree: Vector2i = pc.workers.tree_target(world_pos) if not miners.is_empty() else UnitLumber.NO_CELL
	if tree != UnitLumber.NO_CELL:
		if not pc.workers.has_camp_for(tree):
			_reject_needs_camp(world_pos)
			return
		DebugLog.log_command("PlayerController", "chop_tree", "cell=%s miners=%d" % [str(tree), miners.size()])
		for u in miners:
			_issue_or_queue(u, {"type": "chop_tree", "cell": tree}, shift_queued)
		_spawn_order_marker(world_pos, Color("#E5E7EB") if shift_queued else Color("#FBBF24"), 0.75 if shift_queued else 1.0)
		return

	# 4. Diggable cell clicked with miners selected -> mine it.
	var cell: GridWorld.Cell = pc._grid.get_cell(grid_pos)
	var diggable: bool = cell != null and GridMining._is_diggable_type(cell.type)
	if diggable and not miners.is_empty():
		DebugLog.log_command("PlayerController", "mine_cell", "cell=%s miners=%d" % [str(grid_pos), miners.size()])
		for u in miners:
			_issue_or_queue(u, {"type": "mine_cell", "cell": grid_pos}, shift_queued)
		_spawn_order_marker(world_pos, Color("#E5E7EB") if shift_queued else Color("#FBBF24"), 0.75 if shift_queued else 1.0)
		return

	# 5. Own mine entry clicked -> deposit (miners with coin), enter, or exit.
	var entry: Node2D = pc._selection._mine_entry_at(world_pos)
	if entry != null and entry.get("team") == GameManager.Team.PLAYER:
		DebugLog.log_command("PlayerController", "mine_entry", "entry=%d units=%d" % [entry.get_instance_id(), pc._selected_units.size()])
		for u in pc._selected_units:
			if u.data.is_miner and u.carried_coin > 0:
				u.deposit_coin()
				u.job = Unit.Job.MINE  # then back down
			elif u.is_underground:
				u.exit_mine()
			else:
				u.enter_mine()
		return

	# 6. Enemy mine entry clicked -> reject: units can never enter the enemy mine.
	if entry != null and entry.get("team") != GameManager.Team.PLAYER:
		_reject_command("mine_entry", "cannot enter the enemy mine", world_pos)
		return

	# 7. Default: move. A plain (non-queued) order to 3+ fighters forms up
	# around the click (line/column/spread, F to cycle); miners, engineers and
	# other non-fighters still go to the exact point. Shift+click queues exact
	# waypoints instead — formations never apply to queued orders.
	var fighters: Array = pc._selection._filter_fighters(pc._selected_units)
	if not shift_queued and fighters.size() >= 3:
		DebugLog.log_command("PlayerController", "move_to", "pos=%s units=%d formation=%s" % [str(world_pos), pc._selected_units.size(), pc.get_formation_mode()])
		var destinations: Array = _formation_destinations(fighters, world_pos, pc.get_formation_mode())
		for i in range(fighters.size()):
			fighters[i].station_at(destinations[i])
		for u in pc._selected_units:
			if not fighters.has(u):
				u.move_to(world_pos)
	else:
		DebugLog.log_command("PlayerController", "move_to" + (" (queued)" if shift_queued else ""), "pos=%s units=%d" % [str(world_pos), pc._selected_units.size()])
		for u in pc._selected_units:
			_issue_or_queue(u, {"type": "move", "pos": world_pos}, shift_queued)
	_spawn_order_marker(world_pos, Color("#E5E7EB") if shift_queued else Color("#3B82F6"), 0.75 if shift_queued else 1.0)


## Dispatch an order dict to one unit, or append it to the unit's waypoint
## queue when Shift was held (queued orders execute one per IDLE tick).
func _issue_or_queue(u: Unit, order: Dictionary, shift_queued: bool) -> void:
	if shift_queued:
		u.queue_order(order)
		return
	match String(order["type"]):
		"move":
			u.station_at(order["pos"])
		"attack_unit":
			u.attack_unit(order["target"])
		"attack_building":
			u.attack_building(order["target"])
		"mine_cell":
			u.mine_cell(order["cell"])
		"chop_tree":
			u.chop_tree(order["cell"])


## Per-fighter destinations for a group move / attack-move order. The
## formation is built from the click point and the direction from the group's
## centroid to the click: "line" spreads the squad perpendicular to the travel
## direction (centred on the click), "column" marches single file through the
## click, "spread" forms a shallow 3-column grid with the front rank on the
## click. Offsets are one cell apart and snapped to the nearest walkable spot.
func _formation_destinations(fighters: Array, click: Vector2, mode: String) -> Array:
	var n: int = fighters.size()
	var centroid: Vector2 = Vector2.ZERO
	for u in fighters:
		centroid += u.global_position
	centroid /= n
	var dir: Vector2 = click - centroid
	if dir.length_squared() < 1.0:
		dir = Vector2.RIGHT
	dir = dir.normalized()
	var perp: Vector2 = Vector2(-dir.y, dir.x)
	var spacing: float = GridWorld.CELL_SIZE
	var offsets: Array = []
	match mode:
		"column":
			# Single file: lead fighter on the click, the rest trailing behind.
			for i in range(n):
				offsets.append(-dir * spacing * i)
		"spread":
			# Shallow grid, 3 columns; each rank centred, following ranks fall
			# back behind the click.
			var cols: int = 3
			for i in range(n):
				var row: int = i / cols
				var col: int = i % cols
				var rank_n: int = mini(cols, n - row * cols)
				offsets.append(perp * spacing * (col - (rank_n - 1) * 0.5) - dir * spacing * row)
		_:
			# "line" (default): side by side, centred on the click.
			for i in range(n):
				offsets.append(perp * spacing * (i - (n - 1) * 0.5))
	var destinations: Array = []
	var claimed: Array = []  # Slots already taken, so snap-search skips them.
	for i in range(n):
		var dest: Vector2 = _snap_walkable(fighters[0], click + offsets[i], claimed)
		destinations.append(dest)
		claimed.append(dest)
	return destinations


## Nearest walkable point to a formation destination: the raw point when it is
## walkable, otherwise the closest candidate of the two surrounding cell rings,
## otherwise the raw point (a blocked slot is still a coherent order). Slots in
## `claimed` are skipped so the squad spreads across the surface band instead
## of stacking every slot onto the same cell.
func _snap_walkable(fighter: Unit, point: Vector2, claimed: Array) -> Vector2:
	if fighter._is_walkable_point(point) and not claimed.has(point):
		return point
	var best: Vector2 = point
	var best_d: float = INF
	for ring in range(1, 3):
		for dx in range(-ring, ring + 1):
			for dy in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dy)) != ring:
					continue
				var candidate: Vector2 = point + Vector2(dx, dy) * GridWorld.CELL_SIZE
				if claimed.has(candidate):
					continue
				if fighter._is_walkable_point(candidate):
					var d: float = point.distance_squared_to(candidate)
					if d < best_d:
						best_d = d
						best = candidate
		if best_d < INF:
			return best
	return point


## Brief expanding ring flashed at the world destination of a player order.
## Player-only feedback: this command path never runs for the AI. Queued
## (Shift) orders use a smaller ring so they read as waypoints, not orders.
## In 3D mode (main_3d shell running the scene) the ring is a terrain-
## projected 3D marker; the 2D canvas marker stays for the standalone scene.
func _spawn_order_marker(at: Vector2, color: Color, scale_mult: float = 1.0) -> void:
	if OrderMarker3D.spawn(pc.get_tree(), at, color, scale_mult):
		return
	var marker: Node2D = _ORDER_MARKER_SCENE.instantiate()
	marker.global_position = at
	marker.setup(color, scale_mult)
	pc.get_tree().current_scene.add_child(marker)


## 3D rework Phase 5: on an explicit attack order, flash a red telegraph arc
## from the attacker group's centroid to the target — 3D mode only (the
## static spawn no-ops without the shell), presentation-only, sim untouched.
func _spawn_attack_telegraph(attackers: Array, target: Vector2) -> void:
	var centroid := Vector2.ZERO
	var count := 0
	for u in attackers:
		if is_instance_valid(u):
			centroid += u.global_position
			count += 1
	if count == 0:
		return
	centroid /= count
	Telegraph3D.spawn_attack(pc.get_tree(), centroid, target)


func _reject_needs_camp(at: Vector2) -> void:
	_reject_command("chop_tree", "needs a lumber camp", at)
	pc.notify("This forest needs a lumber camp in range", "TIMBER")


func _reject_command(action: String, reason: String, at: Vector2) -> void:
	DebugLog.log_reject("PlayerController", action, reason)
	var popup: Node2D = pc._REJECT_POPUP.instantiate()
	popup.global_position = at
	pc.get_tree().current_scene.add_child(popup)


func _screen_to_world(screen_pos: Vector2) -> Vector2:
	# 3D shell: the 2D canvas transform belongs to the hidden sim camera, which
	# no longer tracks the 3D rig (edge pan and zoom-to-cursor exist only on the
	# rig), so map the click through the 3D camera ray against the sculpted
	# terrain instead. Null hit (ray misses the ground) falls back to the 2D
	# transform. Standalone main.tscn and the GUT suite have no shell and keep
	# the 2D path.
	var shell := Presentation3D.shell(pc.get_tree())
	if shell != null:
		var hit: Variant = shell._terrain_point_at(screen_pos)
		if hit != null:
			return Vector2(hit.x, hit.z) / Presentation3D.WORLD_SCALE
	# Camera2D has no project_position() (that is a Camera3D API); convert via
	# the viewport's canvas transform, which also handles zoom and stretch.
	return pc.get_viewport().get_canvas_transform().affine_inverse() * screen_pos


func train_unit(unit_id: String) -> bool:
	if unit_id == "pigeon":
		return train_pigeon()
	for building in pc.get_tree().get_nodes_in_group("buildings"):
		if building.get("team") == GameManager.Team.PLAYER:
			return building.call("queue_unit", unit_id)
	return false


func train_pigeon() -> bool:
	# Pigeons train from the first available built player tower.
	for tower in pc.get_tree().get_nodes_in_group("towers"):
		if tower.get("team") == GameManager.Team.PLAYER and tower.is_built():
			if tower.call("queue_pigeon"):
				return true
	DebugLog.log_reject("PlayerController", "train_pigeon", "no available tower")
	return false


func upgrade_miner() -> void:
	EconomyManager.upgrade_miner(GameManager.Team.PLAYER)


func upgrade_fighter(unit_id: String) -> void:
	EconomyManager.upgrade_fighter(GameManager.Team.PLAYER, unit_id)


## Rally placement: army-wide order, so it does not need a selection. Called
## with the screen position of the confirming left-click.
func _set_rally_point(screen_pos: Vector2) -> void:
	pc._rally_armed = false
	pc._spawn_point_armed = false
	var world_pos: Vector2 = _screen_to_world(screen_pos)
	var fighters: Array = pc._selection._filter_fighters(pc.get_tree().get_nodes_in_group("player"))
	if fighters.is_empty():
		_reject_command("rally", "no fighters", world_pos)
		return
	DebugLog.log_command("PlayerController", "rally", "point=%s fighters=%d" % [str(world_pos), fighters.size()])
	for u in fighters:
		u.rally_to(world_pos)


func _handle_rally_input(event: InputEvent) -> void:
	if event.is_action_pressed(pc._Constants.INPUT_SELECT):
		_set_rally_point(pc.get_viewport().get_mouse_position())
	elif event.is_action_pressed(pc._Constants.INPUT_COMMAND):
		pc._rally_armed = false
		DebugLog.log_command("PlayerController", "rally", "placement cancelled")


## Spawn point (HUD "Set Spawn"): where newly trained units go. Toggle the
## armed state; the next left-click sets it (see set_rally_at for what each
## target means), right-click or Esc cancels. Arming
## cancels the other armed modes; the other modes cancel this one on entry.
func toggle_spawn_point_armed() -> void:
	pc._spawn_point_armed = not pc._spawn_point_armed
	if pc._spawn_point_armed:
		pc._rally_armed = false
		pc._attack_move_armed = false
		pc._build_placement._cancel_build_mode()
	DebugLog.log_command("PlayerController", "spawn_point", "armed" if pc._spawn_point_armed else "disarmed")


func _set_spawn_point(screen_pos: Vector2) -> void:
	set_rally_at(_screen_to_world(screen_pos), Input.is_key_pressed(KEY_SHIFT))


## Point the base's new units somewhere. What was clicked decides who it is
## for: the own mine, rock inside it, a forest or a lumber camp sends miners to
## work, open ground is the
## army's muster point (with Shift: the miners'), and the base itself clears
## both.
func set_rally_at(world_pos: Vector2, for_miners: bool = false) -> void:
	pc._spawn_point_armed = false
	var building: Node2D = _player_building()
	if building == null:
		DebugLog.log_reject("PlayerController", "rally_point", "no player building")
		return
	var entry: Node2D = pc._selection._mine_entry_at(world_pos)
	if entry == null and pc._selection._building_at(world_pos) == building:
		building.call("clear_spawn_point")
		building.call("clear_miner_rally")
		DebugLog.log_command("PlayerController", "rally_point", "cleared")
		return
	var grid_pos: Vector2i = pc._grid.world_to_grid(world_pos)
	var cell: GridWorld.Cell = pc._grid.get_cell(grid_pos)
	var tree: Vector2i = pc.workers.tree_target(world_pos)
	if entry != null and entry.get("team") == GameManager.Team.PLAYER:
		building.call("set_miner_rally_mine")
	elif entry != null:
		_reject_command("rally_point", "cannot enter the enemy mine", world_pos)
		return
	elif not pc._grid.is_surface_row(grid_pos.y):
		# Underground: a rock on the own side (or the wall) is a work order.
		if cell == null or not pc._grid.can_dig_to(GameManager.Team.PLAYER, grid_pos) and not pc._grid.is_central_wall(grid_pos) or not (GridMining._is_diggable_type(cell.type) or pc._grid.is_central_wall(grid_pos)):
			_reject_command("rally_point", "nothing to dig there", world_pos)
			return
		building.call("set_miner_rally_mine", grid_pos)
	elif tree != UnitLumber.NO_CELL:
		if not pc.workers.has_camp_for(tree):
			_reject_needs_camp(world_pos)
			return
		building.call("set_miner_rally_timber", tree)
	elif cell != null and cell.type == GridWorld.CellType.ORE:
		building.call("set_miner_rally_mine", grid_pos)
	elif not pc._grid.is_walkable(grid_pos):
		_reject_command("rally_point", "blocked ground", world_pos)
		return
	elif for_miners:
		building.call("set_miner_rally_point", world_pos)
	else:
		building.call("set_spawn_point", world_pos)
	DebugLog.log_command("PlayerController", "rally_point", "point=%s miners=%s" % [str(world_pos), str(for_miners)])
	_spawn_order_marker(world_pos, Color("#FBBF24"))


func _handle_spawn_point_input(event: InputEvent) -> void:
	if event.is_action_pressed(pc._Constants.INPUT_SELECT):
		_set_spawn_point(pc.get_viewport().get_mouse_position())
	elif event.is_action_pressed(pc._Constants.INPUT_COMMAND) or event.is_action_pressed(pc._Constants.INPUT_PAUSE):
		pc._spawn_point_armed = false
		DebugLog.log_command("PlayerController", "spawn_point", "placement cancelled")


func _player_building() -> Node2D:
	for b in pc.get_tree().get_nodes_in_group("buildings"):
		if b.get("team") == GameManager.Team.PLAYER:
			return b
	return null


## Attack-move: order every selected fighter to attack-move to the click. The
## order marker is red, matching the explicit attack branches.
func attack_move_order(screen_pos: Vector2) -> void:
	pc._attack_move_armed = false
	pc._spawn_point_armed = false
	var world_pos: Vector2 = _screen_to_world(screen_pos)
	var fighters: Array = pc._selection._filter_fighters(pc._selected_units.filter(func(u): return is_instance_valid(u)))
	if fighters.is_empty():
		_reject_command("attack_move", "no fighters selected", world_pos)
		return
	if fighters.size() >= 3:
		DebugLog.log_command("PlayerController", "attack_move", "pos=%s fighters=%d formation=%s" % [str(world_pos), fighters.size(), pc.get_formation_mode()])
		var destinations: Array = _formation_destinations(fighters, world_pos, pc.get_formation_mode())
		for i in range(fighters.size()):
			fighters[i].attack_move_to(destinations[i])
	else:
		DebugLog.log_command("PlayerController", "attack_move", "pos=%s fighters=%d" % [str(world_pos), fighters.size()])
		for u in fighters:
			u.attack_move_to(world_pos)
	_spawn_order_marker(world_pos, Color("#B91C1C"))
	_spawn_attack_telegraph(fighters, world_pos)


## Attack-move armed: left-click issues the order, right-click or Esc cancels.
## Everything else is swallowed so no selection/command leaks through.
func _handle_attack_move_input(event: InputEvent) -> void:
	if event.is_action_pressed(pc._Constants.INPUT_SELECT):
		var screen_pos: Vector2 = event.position if event is InputEventMouseButton else pc.get_viewport().get_mouse_position()
		attack_move_order(screen_pos)
	elif event.is_action_pressed(pc._Constants.INPUT_COMMAND) or event.is_action_pressed(pc._Constants.INPUT_PAUSE):
		pc._attack_move_armed = false
		DebugLog.log_command("PlayerController", "attack_move", "cancelled")


func set_stance(stance: String) -> void:
	# [DECISION] Stances are army-wide orders to every living player fighter;
	# right-click issues orders to the current selection only. Attack/Defend/
	# Garrison are also persistent modes: the choice is remembered and applied
	# to every fighter trained afterwards (see _on_fighter_spawned), so setting
	# a mode with zero fighters is valid.
	if stance in ["attack", "defend", "garrison"]:
		# Choosing any stance cancels a pending rally-point or spawn-point
		# placement.
		pc._rally_armed = false
		pc._spawn_point_armed = false
		pc._build_placement._cancel_build_mode()
		pc._current_stance = stance
	var fighters: Array = pc._selection._filter_fighters(pc.get_tree().get_nodes_in_group("player"))
	match stance:
		"rally":
			if fighters.is_empty():
				DebugLog.log_reject("PlayerController", "set_stance rally", "no fighters")
				return
			# No immediate order: the next left-click places the rally point
			# (see _set_rally_point; right-click cancels). Fighters then hunt
			# everything on the surface — enemy miners included.
			pc._rally_armed = true
			DebugLog.log_command("PlayerController", "stance rally", "armed; awaiting rally point left-click")
		"attack":
			var enemy_building: Node2D = pc._enemy_building()
			if enemy_building == null:
				DebugLog.log_reject("PlayerController", "set_stance attack", "no enemy building")
				return
			DebugLog.log_command("PlayerController", "stance attack", "fighters=%d" % fighters.size())
			for u in fighters:
				u.attack_building(enemy_building)
		"defend":
			DebugLog.log_command("PlayerController", "stance defend", "fighters=%d" % fighters.size())
			for u in fighters:
				u.stop()
		"garrison":
			# Fall back and defend the base: underground fighters climb out,
			# everyone gathers at the home building and holds there.
			DebugLog.log_command("PlayerController", "stance garrison", "fighters=%d" % fighters.size())
			for u in fighters:
				u.garrison_home()
		_:
			DebugLog.log_reject("PlayerController", "set_stance", "unknown stance " + stance)
	_apply_crawler_stance(stance)


## Stances for the underground arm (crawlers): Attack sends them raiding
## through the breached central wall toward the enemy mine (their auto-acquire
## hunts enemy miners on the way — underground targeting has no midfield
## rule); Defend holds position; Garrison recalls them to guard the own mine
## entry's ladder bottom. While the wall stands there is no raid route, so
## Attack leaves the guard in place.
func _apply_crawler_stance(stance: String) -> void:
	if not stance in ["attack", "defend", "garrison"]:
		return
	var crawlers: Array = pc._selection._filter_crawlers(pc.get_tree().get_nodes_in_group("player"))
	if crawlers.is_empty():
		return
	match stance:
		"attack":
			if pc._grid.is_mine_sealed(GameManager.Team.PLAYER):
				return  # no route into the enemy mine yet — keep guarding
			var enemy_entry: Node2D = _enemy_mine_entry()
			if enemy_entry == null:
				return
			var raid_point: Vector2 = enemy_entry.call("get_underground_position")
			DebugLog.log_command("PlayerController", "stance attack", "crawlers=%d raiding" % crawlers.size())
			for u in crawlers:
				if u.is_underground:
					u.move_to(raid_point)
		"defend":
			for u in crawlers:
				u.stop()
		"garrison":
			var own_entry: Node2D = pc._player_mine_entry()
			if own_entry == null:
				return
			var post: Vector2 = own_entry.call("get_underground_position")
			DebugLog.log_command("PlayerController", "stance garrison", "crawlers=%d to mine post" % crawlers.size())
			for u in crawlers:
				if u.is_underground:
					u.move_to(post)


func _enemy_mine_entry() -> Node2D:
	for entry in pc.get_tree().get_nodes_in_group("mine_entries"):
		if entry.get("team") != GameManager.Team.PLAYER:
			return entry
	return null


## Necromancy: set the raise toggle ("off"/"troops"/"dragon") on every
## selected living wizard. Undead copies are toggled by their own necromancer
## only, so they are skipped; mixed selections ignore non-wizards.
func set_raise_mode(mode: String) -> void:
	if not mode in ["off", "troops", "dragon"]:
		DebugLog.log_reject("PlayerController", "set_raise_mode", "unknown mode " + mode)
		return
	var wizards: Array = []
	for u in pc._selected_units:
		if not is_instance_valid(u):
			continue
		var data = u.get("data")
		if data != null and data.id == "wizard" and not data.is_undead:
			wizards.append(u)
	if wizards.is_empty():
		DebugLog.log_reject("PlayerController", "set_raise_mode", "no wizards selected")
		return
	DebugLog.log_command("PlayerController", "set_raise_mode", "mode=%s wizards=%d" % [mode, wizards.size()])
	for u in wizards:
		u.set_raise_mode(mode)


func kill_selected() -> void:
	pc._selected_units = pc._selected_units.filter(func(u): return is_instance_valid(u))
	pc._selected_structures = pc._selected_structures.filter(func(s): return is_instance_valid(s))
	if pc._selected_units.is_empty() and pc._selected_structures.is_empty():
		DebugLog.log_reject("PlayerController", "kill_selected", "no selection")
		return
	DebugLog.log_command("PlayerController", "kill_selected", "units=%d structures=%d" % [pc._selected_units.size(), pc._selected_structures.size()])
	var victims: Array = pc._selected_units.duplicate()
	var structures: Array = pc._selected_structures.duplicate()
	pc._selection._select_units([])  # dying units must not linger in the selection
	pc._selection._select_structures([])
	for u in victims:
		u.kill()
	for s in structures:
		if s.has_method("demolish"):
			s.demolish()
