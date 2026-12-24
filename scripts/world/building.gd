extends Node2D

const _Constants = preload("res://scripts/autoload/constants.gd")

const _HP_BAR_BG: Texture2D = preload("res://frost_mines_assets/ui/hp_bar_bg.png")
const _HP_BAR_GREEN: Texture2D = preload("res://frost_mines_assets/ui/hp_bar_green.png")
const _HP_BAR_RED: Texture2D = preload("res://frost_mines_assets/ui/hp_bar_red.png")

const _BUILDING_TEXTURES: Dictionary = {
	GameManager.Team.PLAYER: preload("res://frost_mines_assets/buildings/building_player.png"),
	GameManager.Team.ENEMY: preload("res://frost_mines_assets/buildings/building_enemy.png")
}

signal hp_changed(current: int, maximum: int)
signal queue_changed(entries: Array)
signal queue_paused_changed(paused: bool)
signal destroyed(team: GameManager.Team)
signal coin_deposited(team: GameManager.Team, amount: int)
signal unit_spawned(unit: Node2D)
signal spawn_point_changed(has_point: bool)
signal miner_rally_changed(kind: MinerRally)

## Where newly trained miners go. NONE: they wait beside the base.
enum MinerRally { NONE, MINE, POINT, TIMBER }

@export var team: GameManager.Team = GameManager.Team.PLAYER
@export var max_hp: int = _Constants.PLAYER_BUILDING_HP
@export var unit_scene: PackedScene
@export var width_cells: int = 6
@export var height_cells: int = 5

# Endless mode: the enemy base cannot fall (the match ends only when the
# player's base does). Set by EndlessDirector.
var invulnerable: bool = false
var _hp: int = max_hp
var _base_max_hp: int = max_hp  # Earth Shield research adds on top of this.
var _queue: Array = []  # { id: String, data: UnitData, remaining: float }
var _resources: Dictionary = {}
var _destroyed: bool = false
var _queue_paused: bool = false  # Manual pause toggled from the HUD.
var _deposit_point: Marker2D
# Collapse sequence after destruction: squash + darken over ~1.2 scaled
# seconds (stretched by the game-over slow-mo, which is the point).
var _collapsing: bool = false
var _collapse_t: float = 0.0
# match_time of the last hit taken (drives is_under_attack()).
var _last_damage_time: float = -999.0
# Throttle for the faction-identification scout check (enemy building only).
var _identify_accum: float = 0.0
# Spawn point: optional muster destination for newly trained fighters and
# engineers, set by the player from the HUD ("Set Spawn") or by right-clicking
# with the base selected. Miners have their own rally below; crawlers always
# descend into the mine.
var _spawn_point: Vector2 = Vector2.ZERO
var _has_spawn_point: bool = false
var _spawn_marker_3d: Node3D = null
var _miner_rally: MinerRally = MinerRally.NONE
var _miner_rally_point: Vector2 = Vector2.ZERO
var _miner_rally_cell: Vector2i = NO_CELL  # a specific rock to start on
var _miner_marker_3d: Node3D = null
var _selection_ring_3d: Node3D = null
## Picked by the player: right-clicks set rally points (PlayerCommands).
var selected: bool = false:
	set(value):
		if selected == value:
			return
		selected = value
		queue_redraw()
		_rebuild_rally_markers()

const NO_CELL := Vector2i(-9999, -9999)
const _ARMY_FLAG := Color("#FBBF24")
const _MINER_FLAG := Color("#6EE7A0")

@onready var _grid: GridWorld = get_node("/root/Main/World/GridWorld")


func _ready() -> void:
	_hp = max_hp
	_base_max_hp = max_hp
	_destroyed = false
	add_to_group("buildings")
	_resources["miner"] = preload("res://scripts/resources/units/miner.tres")
	_resources["swordsman"] = preload("res://scripts/resources/units/swordsman.tres")
	_resources["archer"] = preload("res://scripts/resources/units/archer.tres")
	_resources["wizard"] = preload("res://scripts/resources/units/wizard.tres")
	_resources["dragon"] = preload("res://scripts/resources/units/dragon.tres")
	_resources["engineer"] = preload("res://scripts/resources/units/engineer.tres")
	_resources["crawler"] = preload("res://scripts/resources/units/crawler.tres")
	for id: String in Constants.SIGNATURE_UNITS:
		_resources[id] = UnitCard.data_for(id)
	_mark_footprint_solid()
	_add_deposit_point()
	_connect_view_mode()
	if not ResearchManager.research_completed.is_connected(_on_research_completed):
		ResearchManager.research_completed.connect(_on_research_completed)
	if not ResearchManager.research_changed.is_connected(_on_research_changed):
		ResearchManager.research_changed.connect(_on_research_changed)
	queue_redraw()
	if not GameManager.is_replica:
		call_deferred("_spawn_starting_miners")


func _exit_tree() -> void:
	# The 3D spawn marker lives in the shell's effects container, outside this
	# subtree — free it here so a destroyed/rebuilt building never leaks one.
	for marker: Node3D in [_spawn_marker_3d, _miner_marker_3d, _selection_ring_3d]:
		if is_instance_valid(marker):
			marker.queue_free()
	_spawn_marker_3d = null
	_miner_marker_3d = null
	_selection_ring_3d = null


func _on_research_completed(completed_team: GameManager.Team, _tech_id: String) -> void:
	_recompute_max_hp(completed_team)


func _on_research_changed(changed_team: GameManager.Team) -> void:
	_recompute_max_hp(changed_team)


## Earth Shield / Citadel / Fortification research: flat and multiplier
## building HP bonuses raise max HP on top of the base value and heal the
## delta, so upgrades are immediately visible in the HP bar. On respec the
## bonus shrinks back — no negative heal, current HP is clamped to the new max.
func _recompute_max_hp(changed_team: GameManager.Team) -> void:
	if changed_team != team or _destroyed:
		return
	var mult: float = 1.0 + ResearchManager.get_stat_bonus(team, "building_hp_mult")
	var new_max: int = roundi(_base_max_hp * mult) + int(ResearchManager.get_stat_bonus(team, "building_hp"))
	var delta: int = new_max - max_hp
	if delta == 0:
		return
	max_hp = new_max
	if delta > 0:
		_hp += delta
	else:
		_hp = mini(_hp, max_hp)
	hp_changed.emit(_hp, max_hp)
	queue_redraw()


## Citadel / Deep Fortress building regen: only while the building is not
## under attack and the match is active.
func _apply_regen(delta: float) -> void:
	if _destroyed or is_under_attack() or GameManager.war_level >= Constants.FP_WAR_NO_REPAIR_LEVEL:
		return
	var regen: float = ResearchManager.get_stat_bonus(team, "building_regen_hp_per_sec")
	if regen <= 0.0 or _hp >= max_hp:
		return
	_hp = mini(max_hp, _hp + int(roundf(regen * delta)))
	hp_changed.emit(_hp, max_hp)
	queue_redraw()


## Each base starts with free miners so the economy runs from the first
## second. They still count toward the population cap. Factions can grant
## bonus starting miners (Revamp Phase 2: Industrial +1).
func _spawn_starting_miners() -> void:
	for i in range(FactionManager.get_starting_miners(team)):
		_spawn_front("miner", _resources["miner"])


func _connect_view_mode() -> void:
	var pc: PlayerController = get_node_or_null("/root/Main/PlayerController")
	if pc:
		if not pc.view_mode_changed.is_connected(_on_view_mode_changed):
			pc.view_mode_changed.connect(_on_view_mode_changed)
		_on_view_mode_changed(pc.get_current_view_mode())


func _on_view_mode_changed(mode: PlayerController.ViewMode) -> void:
	# Surface and underground are shown simultaneously; keep the building visible.
	visible = true


func _mark_footprint_solid() -> void:
	if _grid == null:
		return
	var origin: Vector2i = _grid.world_to_grid(global_position)
	for x in range(-width_cells / 2, width_cells / 2):
		# Keep the bottom surface row (y = 0) walkable so units can pass the
		# base; the rows above it (matching get_footprint_cell_rect's full
		# height) are inside the surface band and seal for real.
		for y in range(-1, -height_cells - 1, -1):
			var pos: Vector2i = origin + Vector2i(x, y)
			if _grid.has_cell(pos):
				_grid._cells[pos] = GridWorld.Cell.new(GridWorld.CellType.WALL, 0, 99, 9999, 0, true)
				if _grid._astar.is_in_boundsv(pos):
					_grid._astar.set_point_solid(pos, true)


## World-space rect of the building body: its base sits at global_position and
## it extends width_cells wide and height_cells tall upward. Attack ranges are
## measured against this rect, not the center point.
func get_bounds_rect() -> Rect2:
	var size: Vector2 = Vector2(width_cells * GridWorld.CELL_SIZE, height_cells * GridWorld.CELL_SIZE)
	return Rect2(global_position - Vector2(size.x / 2.0, size.y), size)


## Grid-space rect of the cells the building body occupies.
func get_footprint_cell_rect() -> Rect2i:
	var origin: Vector2i = _grid.world_to_grid(global_position)
	return Rect2i(origin.x - width_cells / 2, origin.y - height_cells, width_cells, height_cells)


## World position where miners stand to deposit cargo: on the walkable surface
## row just outside the building's front edge (the side facing the mine).
func get_deposit_point() -> Vector2:
	return _deposit_point.global_position


func _process(delta: float) -> void:
	if _collapsing:
		_collapse_t += delta
		var t: float = clampf(_collapse_t / 1.2, 0.0, 1.0)
		scale.y = lerpf(1.0, 0.25, t)
		modulate = Color.WHITE.lerp(Color(0.25, 0.25, 0.28, 0.85), t)
		if t >= 1.0:
			_collapsing = false
		return
	if _destroyed:
		return
	# Fog of War (Revamp Phase 1): the enemy base is hidden until the player
	# scouts it, then drawn dimmed while it is only remembered. Runs even with
	# the match over so the end screen keeps the right fog state.
	if team != GameManager.Team.PLAYER and _grid != null:
		if _grid.is_visible_to(GameManager.Team.PLAYER, global_position):
			visible = true
			modulate = Color.WHITE
		elif _grid.is_remembered_by(GameManager.Team.PLAYER, global_position):
			visible = true
			modulate = Color(0.3, 0.3, 0.33, 1.0)
		else:
			visible = false
	if GameManager.is_replica:
		_count_down_training(delta)
		return
	# Who has worked out this side's faction yet (icon next to the HP bar and HUD)?
	if not _known_to_all_rivals():
		_identify_accum += delta
		if _identify_accum >= 0.5:
			_identify_accum = 0.0
			_check_faction_identified()
	if not GameManager.game_active:
		return
	_apply_regen(delta)
	if _queue.is_empty():
		return
	var current = _queue[0]
	# Population cap or manual pause: the queue holds until space opens or the
	# player resumes. The unit is never despawned and the coin is not refunded.
	if _queue_paused or not EconomyManager.can_add_population(team, current.data.population):
		return
	# AI difficulty scales training speed (rates, never rules); players are 1.0.
	var train_time_mult: float = 1.0
	if GameManager.is_ai_team(team):
		train_time_mult = maxf(0.05, GameManager.get_ai_train_time_multiplier(team))
	current.remaining -= delta / train_time_mult
	if current.remaining <= 0.0:
		DebugLog.log_command("Building %d" % get_instance_id(), "training_complete", current.id)
		_spawn_front(current.id, current.data, current.get("cost", FactionManager.get_unit_cost(team, current.id)))
		_queue.pop_front()
		queue_changed.emit(_queue)


## On a guest's machine: the progress bar between two reports from the host,
## which alone finishes a unit.
func _count_down_training(delta: float) -> void:
	if not GameManager.game_active or _queue.is_empty() or _queue_paused:
		return
	var current: Dictionary = _queue[0]
	if EconomyManager.can_add_population(team, current.data.population):
		current.remaining = maxf(0.05, current.remaining - delta)


## A keep as the host reports it.
func show_state(hp: int, new_max_hp: int, fallen: bool) -> void:
	if _destroyed or (hp == _hp and new_max_hp == max_hp and not fallen):
		return
	var lost: int = _hp - hp
	max_hp = new_max_hp
	_hp = hp
	hp_changed.emit(_hp, max_hp)
	queue_redraw()
	if lost > 0 and _grid != null and _grid.is_visible_to(GameManager.Team.PLAYER, global_position):
		_spawn_damage_popup(lost)
	if fallen:
		_fall()


## The own training queue as the host reports it: [[id, cost, left, time], ...].
func show_queue(entries: Array, paused: bool) -> void:
	_queue.clear()
	for entry: Array in entries:
		if _resources.has(entry[0]):
			_queue.append({"id": entry[0], "data": _resources[entry[0]], "cost": entry[1],
				"remaining": entry[2], "train_time": entry[3]})
	if paused != _queue_paused:
		_queue_paused = paused
		queue_paused_changed.emit(paused)
	queue_changed.emit(_queue)


## Final train cost for a unit from this building: faction pricing plus
## research discounts (Dragon Mastery / Broodmother for dragons). Single
## source of truth shared by queue_unit and the HUD's train buttons so the
## displayed price always matches what will actually be charged. Returns -1
## for unknown units.
func get_train_cost(unit_id: String) -> int:
	if not _resources.has(unit_id):
		return -1
	# Faction-modified price (Revamp Phase 2); base price when factionless.
	var cost: int = FactionManager.get_unit_cost(team, unit_id)
	# Dragon Mastery / Broodmother discounts for dragon training.
	if unit_id == "dragon":
		var dragon_cost_mult: float = maxf(0.1, 1.0 - ResearchManager.get_stat_bonus(team, "dragon_cost_mult"))
		cost = maxi(1, roundi(cost * dragon_cost_mult))
	return cost


## Final train time for a unit from this building, including research
## reductions (Dragon Mastery / Broodmother for dragons). Returns -1 for
## unknown units.
func get_train_time(unit_id: String) -> float:
	if not _resources.has(unit_id):
		return -1.0
	var train_time: float = _resources[unit_id].train_time
	if unit_id == "dragon":
		var dragon_time_mult: float = maxf(0.1, 1.0 - ResearchManager.get_stat_bonus(team, "dragon_train_time_mult"))
		train_time *= dragon_time_mult
	return train_time


func _draw_flag(at: Vector2, color: Color) -> void:
	var flag_base: Vector2 = to_local(at)
	var pole_top: Vector2 = flag_base + Vector2(0, -26)
	if selected:
		draw_dashed_line(to_local(_spawn_position_center()), flag_base, color, 2.0, 8.0)
	draw_line(flag_base, pole_top, color, 2.0)
	draw_colored_polygon(PackedVector2Array([pole_top, pole_top + Vector2(13, 4), pole_top + Vector2(0, 8)]), color)


## Spawn point: the player picks a surface cell from the HUD and newly
## trained fighters/engineers move there on spawn. The move is issued before
## unit_spawned emits, so an explicit stance order (attack/garrison) from
## PlayerController still wins for fighters. Miners follow the miner rally
## instead, and crawlers head straight into the mine shaft.
func set_spawn_point(world_pos: Vector2) -> void:
	_spawn_point = world_pos
	_has_spawn_point = true
	queue_redraw()
	spawn_point_changed.emit(true)
	_rebuild_rally_markers()


func clear_spawn_point() -> void:
	if not _has_spawn_point:
		return
	_has_spawn_point = false
	queue_redraw()
	spawn_point_changed.emit(false)
	_rebuild_rally_markers()


func has_spawn_point() -> bool:
	return _has_spawn_point


func get_spawn_point() -> Vector2:
	return _spawn_point


## New miners climb down and dig, starting on `cell` when one is given.
func set_miner_rally_mine(cell: Vector2i = NO_CELL) -> void:
	# The flag stands in front of the entrance, not inside its model.
	var at: Vector2 = _own_mine_position()
	if cell != NO_CELL and cell.y <= GridWorld.Y_MIN:
		at = _grid.grid_to_world(cell)
	_set_miner_rally(MinerRally.MINE, at + Vector2(0, GridWorld.CELL_SIZE * 1.5), cell)


## New miners walk to a surface spot and wait there.
func set_miner_rally_point(world_pos: Vector2) -> void:
	_set_miner_rally(MinerRally.POINT, world_pos, NO_CELL)


## New miners go and chop around this tree (it needs a lumber camp in range).
func set_miner_rally_timber(cell: Vector2i) -> void:
	_set_miner_rally(MinerRally.TIMBER, _grid.grid_to_world(cell), cell)


## A lumber camp of this team is gone: new miners must not be sent to trees
## nobody may chop.
func on_camp_lost() -> void:
	if _miner_rally == MinerRally.TIMBER and LumberCamp.covering(get_tree(), team, _miner_rally_cell) == null:
		clear_miner_rally()


func clear_miner_rally() -> void:
	if _miner_rally != MinerRally.NONE:
		_set_miner_rally(MinerRally.NONE, Vector2.ZERO, NO_CELL)


func get_miner_rally() -> MinerRally:
	return _miner_rally


func _set_miner_rally(kind: MinerRally, at: Vector2, cell: Vector2i) -> void:
	_miner_rally = kind
	_miner_rally_point = at
	_miner_rally_cell = cell
	queue_redraw()
	_rebuild_rally_markers()
	miner_rally_changed.emit(kind)


func _own_mine_position() -> Vector2:
	for entry in get_tree().get_nodes_in_group("mine_entries"):
		if entry.get("team") == team:
			return entry.global_position
	return global_position


## First order for a fresh miner. AI-run teams work at once; the player's
## miners follow the rally, or wait beside the base for an order.
func _dispatch_new_miner(unit: Node2D) -> void:
	if GameManager.is_ai_team(team):
		unit.call("climb_down_ladder")
		return
	unit.set("job", Unit.Job.NONE)
	match _miner_rally:
		MinerRally.MINE:
			if _miner_rally_cell != NO_CELL and _grid.is_solid(_miner_rally_cell):
				unit.call("mine_cell", _miner_rally_cell)
			if unit.get("_state") == Unit.State.IDLE:
				unit.call("climb_down_ladder")
		MinerRally.POINT:
			unit.call("station_at", _miner_rally_point)
		MinerRally.TIMBER:
			# The flagged tree may be long gone: the crew works around it.
			unit._lumber.anchor = _miner_rally_cell
			var tree: Vector2i = unit._lumber.find_tree()
			if tree != UnitLumber.NO_CELL:
				unit.call("chop_tree", tree)


## 3D shell markers, rebuilt on every set/clear/selection and freed with the
## building. In 2D standalone (and tests) effects_parent() is null and only
## the 2D flags drawn in _draw exist.
func _rebuild_rally_markers() -> void:
	for marker: Node3D in [_spawn_marker_3d, _miner_marker_3d, _selection_ring_3d]:
		if is_instance_valid(marker):
			marker.queue_free()
	_spawn_marker_3d = null
	_miner_marker_3d = null
	_selection_ring_3d = null
	if not is_inside_tree():
		return
	if selected:
		_selection_ring_3d = SpawnPointMarker3D.create_ring(get_tree(), global_position,
			width_cells * GridWorld.CELL_SIZE * 0.75, _ARMY_FLAG)
	# The dotted trail from the base shows only while it is selected.
	var from: Vector2 = _spawn_position_center() if selected else Vector2.INF
	if _has_spawn_point:
		_spawn_marker_3d = SpawnPointMarker3D.create(get_tree(), _spawn_point, _ARMY_FLAG, from)
	if _miner_rally != MinerRally.NONE:
		_miner_marker_3d = SpawnPointMarker3D.create(get_tree(), _miner_rally_point, _MINER_FLAG, from)


func queue_unit(unit_id: String) -> bool:
	if not _resources.has(unit_id):
		DebugLog.log_reject("Building %d" % get_instance_id(), "queue_unit", "unknown unit_id " + unit_id)
		return false
	if Constants.SIGNATURE_UNITS.has(unit_id) and FactionManager.get_signature_unit(team) != unit_id:
		DebugLog.log_reject("Building %d" % get_instance_id(), "queue_unit", "another faction's unit " + unit_id)
		return false
	var data: UnitData = _resources[unit_id]
	var cost: int = get_train_cost(unit_id)
	if not EconomyManager.can_afford(team, cost):
		DebugLog.log_reject("Building %d" % get_instance_id(), "queue_unit", "cannot afford " + unit_id)
		return false
	# Population is not checked here: over-cap orders are accepted and the
	# queue simply pauses at the cap (see _process) instead of rejecting or
	# refunding the finished unit.
	if not EconomyManager.spend_coin(team, cost):
		DebugLog.log_reject("Building %d" % get_instance_id(), "queue_unit", "spend failed " + unit_id)
		return false
	var train_time: float = get_train_time(unit_id)
	_queue.append({ "id": unit_id, "data": data, "cost": cost, "remaining": train_time, "train_time": train_time })
	DebugLog.log_command("Building %d" % get_instance_id(), "queue_unit", unit_id)
	queue_changed.emit(_queue)
	return true


func _spawn_front(_unit_id: String, data: UnitData, paid_cost: int = -1) -> void:
	if paid_cost < 0:
		paid_cost = FactionManager.get_unit_cost(team, _unit_id)
	if not EconomyManager.can_add_population(team, data.population):
		# Refund if cap reached (the actual price paid, including discounts).
		EconomyManager.add_coin(team, paid_cost)
		return
	EconomyManager.add_population(team, data.population)
	EconomyManager.train_unit(team)
	var unit: Node2D = unit_scene.instantiate()
	var data_copy: UnitData = data.duplicate(true)
	unit.set("data", data_copy)
	unit.set("team", team)
	unit.position = _spawn_position()
	get_node("/root/Main/Units").add_child(unit)
	# Spawn point: issued before unit_spawned so the controller's stance hook
	# (attack/garrison) can override it for fighters.
	if _has_spawn_point and not data_copy.is_miner and not data_copy.is_crawler:
		unit.call("move_to", _spawn_point)
	unit_spawned.emit(unit)
	if data_copy.is_miner and unit.has_method("climb_down_ladder"):
		_dispatch_new_miner(unit)
	# Crawlers are underground-only: they walk to the own mine entry and
	# descend immediately, then live down there permanently.
	elif data_copy.is_crawler and unit.has_method("climb_down_ladder"):
		unit.call("climb_down_ladder")


## The spot in front of the base where units appear, without the scatter.
func _spawn_position_center() -> Vector2:
	var dir: float = GridWorld.layout.gate_direction(team)
	# Multi-row bands spawn on the base's middle lane; the legacy 1-row board
	# keeps its original origin-height spawn.
	var spawn_y: float = _front_row_world_y() if GridWorld.SURFACE_ROWS > 1 else global_position.y
	return Vector2(global_position.x + dir * (width_cells * GridWorld.CELL_SIZE / 2.0 + 24), spawn_y)


func _spawn_position() -> Vector2:
	# Phase 3.4: slight spawn offset so multiple trained units don't stack into one sprite.
	return _spawn_position_center() + Vector2(randf_range(-8, 8), randf_range(-6, 6))


## World y of the walkable lane units use beside the base: the body's middle
## row, clamped into the surface band. On the wide board the base stands
## mid-band so this is its center row; the legacy 1-row band clamps to row 0.
func _front_row_world_y() -> float:
	var origin_row: int = floori(global_position.y / GridWorld.CELL_SIZE)
	var mid_row: int = origin_row - int(ceil(height_cells / 2.0))
	var row: int = clampi(mid_row, GridWorld.SURFACE_TOP, GridWorld.Y_MIN)
	return (row + 0.5) * GridWorld.CELL_SIZE


func _add_deposit_point() -> void:
	_deposit_point = Marker2D.new()
	_deposit_point.name = "DepositPoint"
	var dir: float = GridWorld.layout.gate_direction(team)
	# On the base's middle lane, just outside the front edge facing the mine
	# (the wide profile centers the base in the band; legacy clamps to row 0,
	# yielding the same 32px offset as before).
	var front_row_local_y: float = _front_row_world_y() - global_position.y
	_deposit_point.position = Vector2(
		dir * (width_cells * GridWorld.CELL_SIZE / 2.0 + GridWorld.CELL_SIZE * 0.5),
		front_row_local_y
	)
	add_child(_deposit_point)


## Miner deposit entry point (Phase 3.1): cargo is cashed in at the building
## after the visible surface walk, not at the mine shaft.
func deposit(unit: Node2D) -> void:
	if unit == null:
		DebugLog.log_reject("Building %d" % get_instance_id(), "deposit", "null unit")
		return
	var unit_data = unit.get("data")
	if unit_data == null or not unit_data.is_miner:
		return
	LumberCamp.bank_timber(unit, team, get_deposit_point())
	var carried: int = unit.get("carried_coin")
	if carried > 0:
		# AI difficulty scales deposit income (rates, never rules); players 1.0.
		var rate: float = FactionManager.get_income_multiplier(team)
		if GameManager.is_ai_team(team):
			rate *= GameManager.get_ai_coin_multiplier(team)
		var amount: int = roundi(carried * rate)
		DebugLog.log_command("Building %d" % get_instance_id(), "deposit", "team=%s amount=%d" % [GameManager.team_key(team).to_upper(), amount])
		EconomyManager.add_coin(team, amount)
		EconomyManager.mine_coin(team, amount)
		coin_deposited.emit(team, amount)
		unit.set("carried_coin", 0)
		_spawn_coin_popup(amount)
		AudioManager.play("coin", get_deposit_point(), -4.0)


func _spawn_coin_popup(amount: int) -> void:
	var popup: CoinPopup = preload("res://scenes/effects/coin_popup.tscn").instantiate()
	popup.setup(amount)
	popup.global_position = get_deposit_point() + Vector2(0, -30)
	get_tree().current_scene.add_child(popup)


func take_damage(amount: int) -> void:
	if _destroyed or invulnerable:
		return
	# First-person war clock: keeps are warded early and crack faster late
	# (1.0 in every other mode).
	amount = maxi(1, roundi(amount * GameManager.get_siege_multiplier()))
	_hp -= amount
	_last_damage_time = GameManager.match_time
	hp_changed.emit(_hp, max_hp)
	queue_redraw()
	_spawn_damage_popup(amount)
	# Alarm once the base is critical.
	if _hp > 0 and _hp < max_hp * 0.25:
		AudioManager.play("alarm", global_position, -2.0)
	if _hp <= 0:
		_fall()


## First-person last stand (WarClock): the keep loses HP to the mountain, not
## to an attacker, so nothing reads it as a siege (no popups, no alarm).
func crumble(amount: int) -> void:
	if _destroyed or invulnerable:
		return
	_hp -= amount
	hp_changed.emit(_hp, max_hp)
	queue_redraw()
	if _hp <= 0:
		_fall()


func _fall() -> void:
	_hp = 0
	_destroyed = true
	_queue.clear()
	remove_from_group("buildings")
	destroyed.emit(team)
	AudioManager.play("blast", global_position, 2.0)
	_start_collapse()
	if not GameManager.is_replica:
		GameManager.eliminate(team)


## True for a few seconds after the building last took damage — defend-mode
## units read this to pull their chase leash in tight and fight at the base.
func is_under_attack() -> bool:
	return GameManager.match_time - _last_damage_time < _Constants.BUILDING_UNDER_ATTACK_SEC


## Engineer repair support: true while damaged (and not destroyed).
func needs_repair() -> bool:
	return not _destroyed and _hp < max_hp


## True while an engineer may channel repairs: damaged and not hit within the
## lockout window (a live siege can never be out-repaired).
func can_be_repaired() -> bool:
	return needs_repair() and GameManager.war_level < Constants.FP_WAR_NO_REPAIR_LEVEL \
			and GameManager.match_time - _last_damage_time >= _Constants.ENGINEER_REPAIR_LOCKOUT_SEC


## Engineer repair: restores up to amount HP, clamped to max. Returns the HP
## actually applied so the engineer only charges coin for real repairs.
func repair(amount: int) -> int:
	if _destroyed:
		return 0
	var applied: int = mini(amount, max_hp - _hp)
	if applied <= 0:
		return 0
	_hp += applied
	hp_changed.emit(_hp, max_hp)
	queue_redraw()
	return applied


## One-time dust explosion over the footprint as the building starts to fall.
func _start_collapse() -> void:
	_collapsing = true
	_collapse_t = 0.0
	var dust: GPUParticles2D = GPUParticles2D.new()
	dust.one_shot = true
	dust.explosiveness = 0.9
	dust.amount = 80
	dust.lifetime = 1.4
	dust.texture = _make_dot_texture()
	dust.modulate = Color(0.7, 0.65, 0.55, 0.8)
	var mat: ParticleProcessMaterial = ParticleProcessMaterial.new()
	mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	mat.emission_box_extents = Vector3(width_cells * GridWorld.CELL_SIZE / 2.0, height_cells * GridWorld.CELL_SIZE / 2.0, 1)
	mat.direction = Vector3(0, -1, 0)
	mat.spread = 90.0
	mat.gravity = Vector3(0, 60, 0)
	mat.initial_velocity_min = 40.0
	mat.initial_velocity_max = 120.0
	mat.scale_min = 0.4
	mat.scale_max = 1.2
	dust.process_material = mat
	# Emit from the middle of the building body.
	dust.position = Vector2(0, -height_cells * GridWorld.CELL_SIZE / 2.0)
	add_child(dust)
	dust.emitting = true


## Small soft white dot used as the particle sprite (no art dependency).
func _make_dot_texture() -> Texture2D:
	var img: Image = Image.create(8, 8, false, Image.FORMAT_RGBA8)
	for x in range(8):
		for y in range(8):
			var d: float = Vector2(x - 3.5, y - 3.5).length()
			img.set_pixel(x, y, Color(1, 1, 1, clampf(1.0 - d / 4.0, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


func _spawn_damage_popup(amount: int) -> void:
	# 3D mode: billboarded popup floating over the keep model.
	if DamagePopup3D.spawn_damage(get_tree(), global_position, amount):
		return
	var popup: DamagePopup = preload("res://scenes/effects/damage_popup.tscn").instantiate()
	popup.setup(amount)
	popup.global_position = global_position + Vector2(0, -100)
	get_tree().current_scene.add_child(popup)


func get_queue() -> Array:
	return _queue


func is_queue_paused() -> bool:
	return _queue_paused


func toggle_queue_paused() -> bool:
	_queue_paused = not _queue_paused
	queue_paused_changed.emit(_queue_paused)
	return _queue_paused


func clear_queue() -> void:
	# Refund every queued entry in reverse order so indices stay valid.
	while not _queue.is_empty():
		var entry: Dictionary = _queue.pop_back()
		EconomyManager.add_coin(team, entry.get("cost", FactionManager.get_unit_cost(team, entry.id)))
	queue_changed.emit(_queue)


func cancel_queue(index: int) -> bool:
	if _queue.is_empty() or index < 0 or index >= _queue.size():
		DebugLog.log_reject("Building %d" % get_instance_id(), "cancel_queue", "invalid index %d" % index)
		return false
	var entry = _queue[index]
	var refund: int = entry.get("cost", entry.data.cost)
	EconomyManager.add_coin(team, refund)
	_queue.remove_at(index)
	DebugLog.log_command("Building %d" % get_instance_id(), "cancel_queue", "%s refund=%d" % [entry.id, refund])
	queue_changed.emit(_queue)
	return true


func _known_to_all_rivals() -> bool:
	for side in GameManager.enemies_of(team):
		if not FactionManager.is_faction_identified(team, side):
			return false
	return true


## A faction stays hidden from a rival until that rival sees one of its units,
## which look like nobody else's, or gets a unit within IDENTIFY_RANGE_CELLS of
## this building. Works for and against everybody.
func _check_faction_identified() -> void:
	for side in GameManager.enemies_of(team):
		if FactionManager.is_faction_identified(team, side):
			continue
		for own in Unit.foes(get_tree(), side):
			if own.team == team and own._state != Unit.State.DEAD and own.is_seen_by(side):
				FactionManager.identify_faction(team, side)
				queue_redraw()
				break
	var range_px: float = FactionManager.IDENTIFY_RANGE_CELLS * GridWorld.CELL_SIZE
	for unit in GameManager.get_enemy_units(team):
		if unit is Unit and not FactionManager.is_faction_identified(team, unit.team) \
				and global_position.distance_to(unit.global_position) <= range_px:
			FactionManager.identify_faction(team, unit.team)
			queue_redraw()


func _draw() -> void:
	var texture: Texture2D = _BUILDING_TEXTURES[GameManager.art_side(team)]
	var sprite_size: Vector2 = texture.get_size()
	var sprite_rect: Rect2 = Rect2(-sprite_size.x / 2.0, -sprite_size.y, sprite_size.x, sprite_size.y)
	draw_texture(texture, sprite_rect.position)

	# Health bar (hidden once destroyed — the rubble doesn't need one).
	if _destroyed:
		return
	var hp_pct: float = float(_hp) / float(max_hp)
	var bar_w: float = sprite_size.x - 16
	var bar_h: float = 8
	var bar_pos: Vector2 = Vector2(sprite_rect.position.x + 8, sprite_rect.position.y - 16)
	var bar_rect: Rect2 = Rect2(bar_pos, Vector2(bar_w, bar_h))
	draw_texture_rect(_HP_BAR_BG, bar_rect, false)
	var fill_texture: Texture2D = _HP_BAR_GREEN if team == GameManager.Team.PLAYER else _HP_BAR_RED
	if hp_pct > 0.0:
		var fill_rect: Rect2 = Rect2(bar_pos, Vector2(bar_w * hp_pct, bar_h))
		var src_rect: Rect2 = Rect2(0, 0, fill_texture.get_width() * hp_pct, fill_texture.get_height())
		draw_texture_rect_region(fill_texture, fill_rect, src_rect)
	# Revamp Phase 2: once scouted, the enemy's faction icon sits by the HP bar.
	if FactionManager.is_faction_identified(team):
		var faction: FactionData = FactionManager.get_faction(team)
		if faction != null and faction.icon != null:
			var icon_size := Vector2(24, 24)
			var icon_pos := Vector2(bar_pos.x + bar_w + 6, bar_pos.y + bar_h / 2.0 - icon_size.y / 2.0)
			draw_texture_rect(faction.icon, Rect2(icon_pos, icon_size), false)
	# Rally flags: gold for the army, green for miners.
	if _has_spawn_point:
		_draw_flag(_spawn_point, _ARMY_FLAG)
	if _miner_rally != MinerRally.NONE:
		_draw_flag(_miner_rally_point, _MINER_FLAG)
	if selected:
		var bounds: Rect2 = get_bounds_rect()
		draw_rect(Rect2(to_local(bounds.position), bounds.size).grow(3.0), _ARMY_FLAG, false, 2.0)
