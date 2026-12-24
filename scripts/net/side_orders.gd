class_name SideOrders
extends RefCounted

## Everything a person can order their side to do, as plain data.
##
## The interface works out what a click means and gives the result here as a
## Dictionary of numbers, strings and vectors. In single player (and on the
## host) it is carried out at once by execute(); on a replica it travels to the
## host, which calls the same execute() for that player's side. So an order is
## always checked and carried out in one place, whoever gave it.
##
## execute() trusts nothing it is given: an order can come from any machine.
##
##   {op="unit", do=<see _order_unit>, units=ids, queue=bool, ...}
##   {op="disband", units=ids, structures=ids}
##   {op="stance", stance="attack"|"defend"|"garrison"}
##   {op="train", id=unit id}  {op="queue", do="pause"|"clear"|"cancel", index=n}
##   {op="upgrade", id="miner"|unit id}
##   {op="research", do="start"|"cancel"|"cancel_queued"|"respec"|"scan", tech=, index=}
##   {op="build", kind=, cell=}
##   {op="rally", do="clear"|"clear_miners"|"mine"|"timber"|"point"|"army", cell=, at=}

const _TOWER_SCENE: PackedScene = preload("res://scenes/tower.tscn")
const _WALL_SCENE: PackedScene = preload("res://scenes/wall_segment.tscn")
const _TRAP_SCENE: PackedScene = preload("res://scenes/trap.tscn")
const _LUMBER_CAMP_SCENE: PackedScene = preload("res://scenes/lumber_camp.tscn")
const _LANTERN_SCENE: PackedScene = preload("res://scenes/lantern.tscn")

const NO_CELL := Vector2i(-9999, -9999)
const STANCES: Array[String] = ["attack", "defend", "garrison"]
const BUILD_KINDS: Array[String] = ["lantern", "underground_lantern", "tower", "wall", "trap", "lumber_camp"]
const MAX_UNITS_PER_ORDER: int = 400
const MAX_QUEUED_ORDERS: int = 32

## Set by the network session on a replica: called with each order instead of
## carrying it out.
static var sender: Callable = Callable()
## Team -> standing order for fighters that leave its keep.
static var stances: Dictionary = {}


## An order from the person at this machine. True when it was accepted (on a
## replica: sent; the host has the last word).
static func give(tree: SceneTree, order: Dictionary) -> bool:
	if GameManager.is_replica:
		if sender.is_valid():
			sender.call(order)
			return true
		return false
	return execute(tree, GameManager.Team.PLAYER, order)


static func execute(tree: SceneTree, team: GameManager.Team, order: Dictionary) -> bool:
	match _text(order, "op"):
		"unit":
			return _order_units(team, order)
		"disband":
			return _disband(team, order)
		"stance":
			return _set_stance(tree, team, _text(order, "stance"))
		"train":
			return _train(tree, team, _text(order, "id"))
		"queue":
			return _training_queue(tree, team, order)
		"upgrade":
			var id: String = _text(order, "id")
			return EconomyManager.upgrade_miner(team) if id == "miner" else EconomyManager.upgrade_fighter(team, id)
		"research":
			return _research(team, order)
		"build":
			return build(tree, team, _text(order, "kind"), _cell(order, "cell")) == ""
		"rally":
			return _rally(tree, team, order)
	return false


# ─── Units ───

static func _order_units(team: GameManager.Team, order: Dictionary) -> bool:
	var units: Array[Unit] = _own_units(team, order)
	var given: bool = false
	for i in range(units.size()):
		given = _order_unit(units[i], team, order, i) or given
	return given


static func _order_unit(unit: Unit, team: GameManager.Team, order: Dictionary, index: int) -> bool:
	var what: String = _text(order, "do")
	match what:
		"move":
			return _go(unit, {"type": "move", "pos": _spot(order, index)}, order)
		"attack_unit":
			var target := EntityIds.node(_number(order, "target")) as Unit
			if target == null or not target.is_seen_by(team):
				return false
			return _go(unit, {"type": "attack_unit", "target": target}, order)
		"attack_building":
			var target: Node2D = EntityIds.node(_number(order, "target"))
			if target == null or not target.has_method("get_bounds_rect") \
					or GameManager.are_allied(int(target.get("team")), team) or not target.has_method("take_damage"):
				return false
			return _go(unit, {"type": "attack_building", "target": target}, order)
		"mine_cell", "chop_tree":
			return unit.data.is_miner and _go(unit, {"type": what, "cell": _cell(order, "cell")}, order)
		"walk":
			unit.move_to(_spot(order, index))
		"attack_move":
			unit.attack_move_to(_spot(order, index))
		"rally":
			unit.rally_to(_spot(order, index))
		"repair":
			unit.repair_structure(EntityIds.node(_number(order, "target")))
		"mine_entry":
			if unit.data.is_miner and unit.carried_coin > 0:
				unit.deposit_coin()
				unit.job = Unit.Job.MINE  # then back down
			elif unit.is_underground:
				unit.exit_mine()
			else:
				unit.enter_mine()
		"raise":
			var mode: String = _text(order, "mode")
			if not mode in ["off", "troops", "dragon"] or unit.data.id != "wizard" or unit.data.is_undead:
				return false
			unit.set_raise_mode(mode)
		"send_job":
			return unit.data.is_miner and _send_to_job(unit, _number(order, "job"))
		"leave_job":
			if not unit.data.is_miner:
				return false
			if unit.is_underground:
				unit.exit_mine()
			elif unit.carried_timber > 0:
				unit._lumber.deliver()
			else:
				unit.stop()
			unit.job = Unit.Job.NONE
		_:
			return false
	return true


## Carries a context order out now, or appends it to the unit's waypoints.
static func _go(unit: Unit, step: Dictionary, order: Dictionary) -> bool:
	if order.get("queue", false) == true:
		if unit.get_order_queue().size() < MAX_QUEUED_ORDERS:
			unit.queue_order(step)
		return true
	match step.type:
		"move":
			unit.station_at(step.pos)
		"attack_unit":
			unit.attack_unit(step.target)
		"attack_building":
			unit.attack_building(step.target)
		"mine_cell":
			unit.mine_cell(step.cell)
		"chop_tree":
			unit.chop_tree(step.cell)
	return true


static func _send_to_job(unit: Unit, job: int) -> bool:
	if job == Unit.Job.TIMBER:
		var cell: Vector2i = unit._lumber.find_tree()
		return cell != UnitLumber.NO_CELL and unit.chop_tree(cell)
	if job != Unit.Job.MINE:
		return false
	if unit.is_underground:
		unit.job = Unit.Job.MINE
	else:
		unit.climb_down_ladder()
	return true


static func _disband(team: GameManager.Team, order: Dictionary) -> bool:
	var structures: Array[Node2D] = []
	for id: int in _ids(order, "structures"):
		var node: Node2D = EntityIds.node(id)
		if node != null and node.has_method("demolish") and node.get("team") == team:
			structures.append(node)
	for unit in _own_units(team, order):
		unit.kill()
	for structure in structures:
		structure.call("demolish")
	return true


# ─── Stances ───

static func _set_stance(tree: SceneTree, team: GameManager.Team, stance: String) -> bool:
	if not stance in STANCES:
		return false
	stances[team] = stance
	var units: Array = tree.get_nodes_in_group(GameManager.team_key(team))
	var fighters: Array = units.filter(func(u: Unit) -> bool: return u.data.is_fighter)
	match stance:
		"attack":
			var keep: Node2D = target_keep(tree, team)
			if keep == null:
				DebugLog.log_reject("SideOrders", "stance attack", "no enemy building")
				return false
			for unit: Unit in fighters:
				unit.attack_building(keep)
		"defend":
			for unit: Unit in fighters:
				unit.stop()
		"garrison":
			# Fall back and defend the base: underground fighters climb out,
			# everyone gathers at the home building and holds there.
			for unit: Unit in fighters:
				unit.garrison_home()
	_crawler_stance(tree, team, stance, units.filter(func(u: Unit) -> bool: return u.data.is_crawler))
	return true


## Stances for the underground arm (crawlers): Attack sends them raiding
## through the breached central wall toward the enemy mine (their auto-acquire
## hunts enemy miners on the way — underground targeting has no midfield
## rule); Defend holds position; Garrison recalls them to guard the own mine
## entry's ladder bottom. While the wall stands there is no raid route, so
## Attack leaves the guard in place.
static func _crawler_stance(tree: SceneTree, team: GameManager.Team, stance: String, crawlers: Array) -> void:
	if crawlers.is_empty():
		return
	var entry: Node2D = null
	match stance:
		"attack":
			var grid := tree.root.get_node_or_null("Main/World/GridWorld") as GridWorld
			if grid == null or grid.is_mine_sealed(team):
				return  # no route into the enemy mine yet — keep guarding
			entry = _nearest(tree, &"mine_entries", team, false)
		"garrison":
			entry = _nearest(tree, &"mine_entries", team, true)
		_:
			for unit: Unit in crawlers:
				unit.stop()
			return
	if entry == null:
		return
	var post: Vector2 = entry.call("get_underground_position")
	for unit: Unit in crawlers:
		if unit.is_underground:
			unit.move_to(post)


## The keep a side's Attack stance marches on: the first enemy one, or between
## several people the nearest, so that nobody is everybody's first target.
static func target_keep(tree: SceneTree, team: GameManager.Team) -> Node2D:
	return _nearest(tree, &"buildings", team, false)


static func _nearest(tree: SceneTree, group: StringName, team: GameManager.Team, own: bool) -> Node2D:
	var home: Node2D = keep_of(tree, team)
	var online: bool = GameManager.human_teams.size() > 1 or not GameManager.alliances.is_empty()
	var best: Node2D = null
	var best_d: float = INF
	for node: Node2D in tree.get_nodes_in_group(group):
		var side: int = node.get("team")
		if own != (side == team) or (not own and GameManager.are_allied(side, team)):
			continue
		if own or not online or home == null:
			return node
		var d: float = home.global_position.distance_squared_to(node.global_position)
		if d < best_d:
			best_d = d
			best = node
	return best


## What a fighter fresh from the keep does under its side's stance ("defend"
## needs no order: it already holds its spawn post).
static func apply_stance(unit: Unit, stance: String) -> void:
	if unit == null or unit.data == null or not unit.data.is_fighter:
		return  # miners go to the mine and engineers seek repairs regardless
	match stance:
		"attack":
			var keep: Node2D = target_keep(unit.get_tree(), unit.team)
			if keep != null:
				unit.attack_building(keep)
		"garrison":
			unit.garrison_home()


# ─── Keep, research, building ───

static func keep_of(tree: SceneTree, team: GameManager.Team) -> Node2D:
	for keep: Node2D in tree.get_nodes_in_group("buildings"):
		if keep.get("team") == team:
			return keep
	return null


static func _train(tree: SceneTree, team: GameManager.Team, id: String) -> bool:
	if id == "pigeon":
		# Pigeons train from the first available built tower.
		for tower: Tower in tree.get_nodes_in_group("towers"):
			if tower.team == team and tower.is_built() and tower.queue_pigeon():
				return true
		DebugLog.log_reject("SideOrders", "train_pigeon", "no available tower")
		return false
	var keep: Node2D = keep_of(tree, team)
	return keep != null and keep.call("queue_unit", id)


static func _training_queue(tree: SceneTree, team: GameManager.Team, order: Dictionary) -> bool:
	var keep: Node2D = keep_of(tree, team)
	if keep == null:
		return false
	match _text(order, "do"):
		"pause":
			keep.call("toggle_queue_paused")
		"clear":
			keep.call("clear_queue")
		"cancel":
			return keep.call("cancel_queue", _number(order, "index", -1))
		_:
			return false
	return true


static func _research(team: GameManager.Team, order: Dictionary) -> bool:
	match _text(order, "do"):
		"start":
			return ResearchManager.start_research(team, _text(order, "tech"))
		"cancel":
			return ResearchManager.cancel_research(team)
		"cancel_queued":
			return ResearchManager.cancel_research_queue_entry(team, _number(order, "index", -1))
		"respec":
			return ResearchManager.respec(team)
		"scan":
			return ResearchManager.scan(team) >= 0
	return false


static func _rally(tree: SceneTree, team: GameManager.Team, order: Dictionary) -> bool:
	var keep: Node2D = keep_of(tree, team)
	if keep == null:
		return false
	match _text(order, "do"):
		"clear":
			keep.call("clear_spawn_point")
			keep.call("clear_miner_rally")
		"clear_miners":
			keep.call("clear_miner_rally")
		"mine":
			if order.has("cell"):
				keep.call("set_miner_rally_mine", _cell(order, "cell"))
			else:
				keep.call("set_miner_rally_mine")
		"timber":
			keep.call("set_miner_rally_timber", _cell(order, "cell"))
		"point":
			keep.call("set_miner_rally_point", _spot(order, 0))
		"army":
			keep.call("set_spawn_point", _spot(order, 0))
		_:
			return false
	return true


## Places a structure, or upgrades the own lantern standing on the cell. Takes
## the price. Returns why not ("" when it was done).
static func build(tree: SceneTree, team: GameManager.Team, kind: String, cell: Vector2i) -> String:
	var grid := tree.root.get_node_or_null("Main/World/GridWorld") as GridWorld
	if grid == null or not kind in BUILD_KINDS:
		return "cannot build that"
	var error: String = PlacementRules.error(grid, team, kind, cell)
	if error != "":
		return error
	var standing: Lantern = PlacementRules.structure_at(grid, cell) as Lantern if kind == "lantern" else null
	var cost: int = price(grid, team, kind, cell)
	if not _pay(team, kind, cost):
		return "not enough %s (%d needed)" % [PlayerBuildPlacement.currency_name(kind), cost]
	if standing != null:
		# In-place upgrade: T1 -> T2 -> T3 at the same location.
		standing.total_cost += cost
		standing.upgrade()
		return ""
	var structure: Node2D
	match kind:
		"tower":
			structure = _TOWER_SCENE.instantiate()
		"wall":
			structure = _WALL_SCENE.instantiate()
		"trap":
			structure = _TRAP_SCENE.instantiate()
		"lumber_camp":
			structure = _LUMBER_CAMP_SCENE.instantiate()
		_:
			structure = _LANTERN_SCENE.instantiate()
			(structure as Lantern).is_underground_lantern = kind == "underground_lantern"
	structure.set("team", team)
	structure.set("total_cost", cost)
	structure.global_position = grid.grid_to_world(cell)
	tree.root.get_node("Main/Structures").add_child(structure)
	return ""


## What building on the cell costs: on an own lantern, its next tier.
static func price(grid: GridWorld, team: GameManager.Team, kind: String, cell: Vector2i) -> int:
	match kind:
		"underground_lantern":
			return Lantern.cost_for(true, 1)
		"lantern":
			var standing := PlacementRules.structure_at(grid, cell) as Lantern
			return Lantern.cost_for(false, standing.tier + 1 if standing != null else 1)
	return FactionManager.get_structure_cost(team, kind)


static func _pay(team: GameManager.Team, kind: String, cost: int) -> bool:
	if PlayerBuildPlacement.pays_in_timber(kind):
		return EconomyManager.spend_timber(team, cost)
	return EconomyManager.spend_coin(team, cost)


# ─── Reading an order that may hold anything ───

static func _own_units(team: GameManager.Team, order: Dictionary) -> Array[Unit]:
	var out: Array[Unit] = []
	for id: int in _ids(order, "units"):
		var unit := EntityIds.node(id) as Unit
		if unit != null and unit.team == team and unit._state != Unit.State.DEAD and not unit.avatar:
			out.append(unit)
	return out


static func _ids(order: Dictionary, key: String) -> PackedInt32Array:
	var value: Variant = order.get(key)
	if not value is PackedInt32Array:
		return PackedInt32Array()
	return (value as PackedInt32Array).slice(0, MAX_UNITS_PER_ORDER)


static func _text(order: Dictionary, key: String) -> String:
	var value: Variant = order.get(key)
	return value if value is String else ""


static func _number(order: Dictionary, key: String, missing: int = 0) -> int:
	var value: Variant = order.get(key)
	return value if value is int else missing


static func _cell(order: Dictionary, key: String) -> Vector2i:
	var value: Variant = order.get(key)
	return value if value is Vector2i else NO_CELL


## The place meant for the index-th unit: its own of "spots", else "at".
static func _spot(order: Dictionary, index: int) -> Vector2:
	var spots: Variant = order.get("spots")
	var at: Variant = order.get("at")
	var spot := Vector2.ZERO
	if spots is PackedVector2Array and index < spots.size():
		spot = spots[index]
	elif at is Vector2:
		spot = at
	# Off the map is for the unit to turn down, as ever; only nonsense is not.
	return spot if spot.is_finite() and spot.abs() < Vector2(1e6, 1e6) else Vector2.ZERO
