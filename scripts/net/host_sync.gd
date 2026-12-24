class_name HostSync
extends Node

## The host's half of an online match. The match runs here as in single player;
## ten times a second every guest is sent what has changed for it. A guest only
## ever hears of units, structures and ground its side (or an ally) can see, so
## a changed game client cannot lift the fog.
##
## The connection keeps order and loses nothing, so a guest is sent differences
## to what it was sent before. A guest that comes back starts from nothing.

const TICK_SEC: float = 0.1
## The ground is searched for changes in this many parts, one per tick.
const GROUND_PARTS: int = 5
## Slow things (money, research, keeps, weather) are looked at every so many ticks.
const BOOKS_EVERY: int = 2
const WEATHER_EVERY: int = 50
## The same sound no more often than this per guest.
const SOUND_GAP_SEC: float = 0.08
const MAX_EVENTS: int = 60
const MAX_SOUNDS: int = 12

## One guest.
class Viewer:
	var peer: int = 0
	var team: GameManager.Team = GameManager.Team.PLAYER
	## Unit id -> Vector2i(tick its record was sent, tick its place was sent).
	var units: Dictionary = {}
	## Structure id -> version sent; and where the vanished ones stood.
	var structures: Dictionary = {}
	var places: Dictionary = {}
	var own: Dictionary = {}       # unit id -> details sent
	var ground := PackedInt32Array()  # per cell, what the guest believes
	var trees: Dictionary = {}     # cell -> what the guest believes
	var books: Dictionary = {}
	var events: Array = []
	var sounds: Array = []
	var last_sound: Dictionary = {}
	var fresh: bool = true
	var bytes: int = 0

const _PROJECTILE_SCRIPT: GDScript = preload("res://scripts/units/projectile.gd")
const STRUCTURE_KINDS: Array[String] = ["tower", "wall", "lantern", "underground_lantern", "lumber_camp", "trap"]

signal packet(peer: int, content: Dictionary)

var viewers: Dictionary = {}  # peer -> Viewer
var grid: GridWorld
var _tick: int = 0
var _clock: float = 0.0
var _records: Dictionary = {}     # unit id -> UnitRecord
var _units: Dictionary = {}       # unit id -> Unit, as of the last tick
var _structures: Dictionary = {}  # structure id -> [node, Array state, version, cell]
var _ground_start := PackedInt32Array()
var _trees_start: Dictionary = {}
var _cost: float = 0.0
var _waiting: Array = []  # peers still to be served this tick
var _width: int = 0
var _height: int = 0


func _ready() -> void:
	grid = get_node("/root/Main/World/GridWorld")
	_width = GridWorld.X_MAX - GridWorld.X_MIN + 1
	_height = GridWorld.LAST_ROW - GridWorld.SURFACE_TOP + 1
	_ground_start = scan_ground(grid)
	for cell: Vector2i in grid.forest.trees:
		_trees_start[cell] = 1
	get_tree().node_added.connect(_on_node_added)
	AudioManager.heard.connect(_on_heard)
	grid.cave_opened.connect(_on_cave_opened)
	grid.cave_in_warning.connect(func(seconds: float, center: Vector2i) -> void: _tell_all(["cave_warning", seconds, center]))
	grid.cave_in_tremor.connect(func(seconds: float) -> void: _tell_all(["tremor", seconds]))
	grid.cave_in_occurred.connect(func(center: Vector2i) -> void: _tell_all(["cave_in", center]))
	ResearchManager.sonar_used.connect(func(team: int, count: int) -> void: _tell_side(team, ["sonar", count]))


## Starts sending to a guest, from nothing. `same_ground`: it generated the same
## ground as the host; otherwise it gets every cell.
func add_viewer(peer: int, team: GameManager.Team, same_ground: bool) -> void:
	var viewer := Viewer.new()
	viewer.peer = peer
	viewer.team = team
	viewer.ground = _ground_start.duplicate()
	if not same_ground:
		viewer.ground.fill(-1)
	viewer.trees = _trees_start.duplicate()
	viewers[peer] = viewer


func remove_viewer(peer: int) -> void:
	viewers.erase(peer)


## Spread over several frames: first everything is read, then one guest is
## served per frame. On a machine too slow for that, whoever is still waiting
## when the next tick is due gets served then.
func _process(delta: float) -> void:
	_clock += delta
	var due: bool = _clock >= TICK_SEC
	while not _waiting.is_empty():
		var viewer: Viewer = viewers.get(_waiting.pop_back())
		if viewer != null:
			_serve(viewer)
		if not due:
			return
	if due:
		_clock = minf(_clock - TICK_SEC, TICK_SEC)
		_read()
		_waiting = viewers.keys()


func _read() -> void:
	var began: int = Time.get_ticks_usec()
	_tick += 1
	_read_units()
	_read_structures()
	_note_cost(began)


func _serve(viewer: Viewer) -> void:
	var began: int = Time.get_ticks_usec()
	var content: Dictionary = _look(viewer)
	viewer.fresh = false
	packet.emit(viewer.peer, content)
	_note_cost(began)


func _note_cost(began: int) -> void:
	var cost: float = Time.get_ticks_usec() - began
	_cost = maxf(cost, lerpf(_cost, cost, 0.02))


## The most that was added to one frame lately, in milliseconds (tests).
func frame_ms() -> float:
	return _cost / 1000.0


## All at once (the last report of a match, tests).
func tick() -> void:
	_waiting.clear()
	_read()
	for viewer: Viewer in viewers.values():
		_serve(viewer)


# ─── What there is ───

func _read_units() -> void:
	var now: Dictionary = {}
	for unit: Unit in Unit.roster(get_tree()):
		if unit._state == Unit.State.DEAD:
			continue
		var id: int = EntityIds.id_of(unit)
		now[id] = unit
		var record: UnitRecord = _records.get(id)
		if record == null:
			record = UnitRecord.new()
			_records[id] = record
		record.update(id, unit, _tick)
	for id: int in _units:
		if not now.has(id):
			_records.erase(id)
			EntityIds.forget(id)
	_units = now


func _read_structures() -> void:
	var now: Dictionary = {}
	for group: StringName in Structure.PLACEABLE_GROUPS:
		for node: Node2D in get_tree().get_nodes_in_group(group):
			var id: int = EntityIds.id_of(node)
			var entry: Array = _structures.get(id, [])
			if entry.is_empty():
				entry = [node, [], 0, grid.world_to_grid(node.global_position)]
			var state: Array = _structure_state(id, node, entry[3])
			if state != entry[1]:
				entry[1] = state
				entry[2] = _tick
			now[id] = entry
	for id: int in _structures:
		if not now.has(id):
			EntityIds.forget(id)
	_structures = now


## [id, kind, team, cell, hp, max hp, built, progress, tier]
func _structure_state(id: int, node: Node2D, cell: Vector2i) -> Array:
	if node is Trap:
		return [id, STRUCTURE_KINDS.find("trap"), int(node.team), cell, 0, 0, true, 1.0, 1]
	var structure := node as Structure
	var kind: String = "tower"
	var tier: int = 1
	if structure is WallSegment:
		kind = "wall"
	elif structure is LumberCamp:
		kind = "lumber_camp"
	elif structure is Lantern:
		kind = "underground_lantern" if structure.is_underground_lantern else "lantern"
		tier = structure.tier
	var progress: float = 1.0 if structure.is_built() else snappedf(clampf(
		structure._build_progress / maxf(structure.build_time, 0.01), 0.0, 1.0), 0.05)
	return [id, STRUCTURE_KINDS.find(kind), int(structure.team), cell, structure.hp, structure.max_hp,
		structure.is_built(), progress, tier]


## What a cell looks like, in one number (0: nothing there).
static func cell_code(cell: GridWorld.Cell) -> int:
	if cell == null:
		return 0
	var left: int = 0
	if cell.coin_value > 0:
		left = ceili(7.0 * cell.coin_remaining / cell.coin_value)
	var seen_by: int = 0
	for team: int in cell.sonar_revealed:
		seen_by |= 1 << team
	return 1 | (cell.type << 1) | (int(cell.hp > 0) << 5) | (left << 6) | (seen_by << 9) | (cell.treasure << 13) \
		| (mini(cell.coin_value, 0x7FFF) << 15)


## The code of every cell, column by column.
static func scan_ground(world: GridWorld) -> PackedInt32Array:
	var out := PackedInt32Array()
	for x in range(GridWorld.X_MIN, GridWorld.X_MAX + 1):
		for y in range(GridWorld.SURFACE_TOP, GridWorld.LAST_ROW + 1):
			out.append(cell_code(world._cells.get(Vector2i(x, y))))
	return out


## Two machines that generated the same ground get the same number. Who starts
## with which rock revealed is left out: the sides are numbered differently.
static func ground_hash(codes: PackedInt32Array, trees: Dictionary) -> int:
	var plain := codes.duplicate()
	for i in range(plain.size()):
		plain[i] &= ~(0xF << 9)
	var cells: Array = trees.keys()
	cells.sort()
	return hash([hash(plain), hash(cells)])


# ─── What one guest sees of it ───

func _look(viewer: Viewer) -> Dictionary:
	var out: Dictionary = {"t": GameManager.match_time}
	_look_at_units(viewer, out)
	_look_at_structures(viewer, out)
	_look_at_ground(viewer, out)
	if viewer.fresh or _tick % BOOKS_EVERY == 0:
		_look_at_books(viewer, out)
	if not viewer.events.is_empty():
		out["e"] = viewer.events
		viewer.events = []
	if not viewer.sounds.is_empty():
		out["s"] = viewer.sounds
		viewer.sounds = []
	return out


func _look_at_units(viewer: Viewer, out: Dictionary) -> void:
	var whole := StreamPeerBuffer.new()
	var moved := StreamPeerBuffer.new()
	var own := StreamPeerBuffer.new()
	for id: int in _units:
		var unit: Unit = _units[id]
		var known: Variant = viewer.units.get(id)
		if not unit.is_seen_by(viewer.team):
			continue
		var record: UnitRecord = _records[id]
		if known == null or record.changed_at > known.x:
			record.write(whole, true)
		elif record.moved_at > known.y:
			record.write(moved, false)
		viewer.units[id] = Vector2i(_tick, _tick)
		if unit.team == viewer.team:
			_own_details(viewer, id, unit, own)
	var died := PackedInt32Array()
	var gone := PackedInt32Array()
	for id: int in viewer.units.keys():
		if (viewer.units[id] as Vector2i).x == _tick:
			continue
		viewer.units.erase(id)
		viewer.own.erase(id)
		# Not among the living: it died where the guest could see it.
		(gone if _units.has(id) else died).append(id)
	if whole.get_size() > 0:
		out["u"] = whole.data_array
	if moved.get_size() > 0:
		out["m"] = moved.data_array
	if own.get_size() > 0:
		out["o"] = own.data_array
	if not died.is_empty():
		out["d"] = died
	if not gone.is_empty():
		out["g"] = gone


func _own_details(viewer: Viewer, id: int, unit: Unit, own: StreamPeerBuffer) -> void:
	if not unit.data.is_miner and unit.data.id != "wizard":
		return
	var details: Array = [unit.carried_coin, unit.carried_timber, unit.bag_size(), unit.job,
		["off", "troops", "dragon"].find(unit._raise_mode)]
	if viewer.own.get(id) == details:
		return
	viewer.own[id] = details
	own.put_u32(id)
	own.put_u16(clampi(details[0], 0, 0xFFFF))
	own.put_u16(clampi(details[1], 0, 0xFFFF))
	own.put_u16(clampi(details[2], 0, 0xFFFF))
	own.put_u8(details[3])
	own.put_u8(maxi(details[4], 0))


## A structure stays on a guest's map as it was last seen, also when it is no
## longer there; the guest learns of that when it looks again.
func _look_at_structures(viewer: Viewer, out: Dictionary) -> void:
	var changed: Array = []
	for id: int in _structures:
		var entry: Array = _structures[id]
		if entry[2] <= viewer.structures.get(id, -1):
			continue
		if not GameManager.are_allied(entry[1][2], viewer.team) \
				and grid.fog_state_at(viewer.team, entry[3]) != 2:
			continue
		viewer.structures[id] = _tick
		viewer.places[id] = [entry[3], entry[1][2]]
		changed.append(entry[1])
	var removed := PackedInt32Array()
	for id: int in viewer.structures.keys():
		if _structures.has(id):
			continue
		var place: Array = viewer.places[id]
		if GameManager.are_allied(place[1], viewer.team) or grid.fog_state_at(viewer.team, place[0]) == 2:
			viewer.structures.erase(id)
			viewer.places.erase(id)
			removed.append(id)
	if not changed.is_empty():
		out["b"] = changed
	if not removed.is_empty():
		out["r"] = removed


func _look_at_ground(viewer: Viewer, out: Dictionary) -> void:
	# A guest whose ground came out differently gets all of it at once.
	var everything: bool = viewer.fresh and viewer.ground[0] < 0
	var cells := PackedInt32Array()  # index, code, index, code, ...
	var lit: Dictionary = grid._fog._lit.get(viewer.team, {})
	for column: int in (range(_width) if everything else lit.keys()):
		if not everything and not viewer.fresh and column % GROUND_PARTS != _tick % GROUND_PARTS:
			continue
		var rows: PackedInt32Array = PackedInt32Array([0, _height - 1]) if everything else lit[column]
		for i in range(0, rows.size(), 2):
			for row in range(rows[i], rows[i + 1] + 1):
				var at: int = column * _height + row
				var cell := Vector2i(column + GridWorld.X_MIN, row + GridWorld.SURFACE_TOP)
				var code: int = cell_code(grid._cells.get(cell))
				if code != viewer.ground[at]:
					viewer.ground[at] = code
					cells.append(at)
					cells.append(code)
				if cell.y <= GridWorld.Y_MIN:
					_look_at_tree(viewer, cell, out)
	if not cells.is_empty():
		out["c"] = cells


## 1 a tree, 2 a burning one, 0 none.
func _look_at_tree(viewer: Viewer, cell: Vector2i, out: Dictionary) -> void:
	var forest: GridForest = grid.forest
	if not forest.trees.has(cell) and not viewer.trees.has(cell):
		return
	var now: int = 0
	if forest.trees.has(cell):
		now = 2 if forest.burning.has(cell) else 1
	if now == viewer.trees.get(cell, 0):
		return
	if now == 0:
		viewer.trees.erase(cell)
	else:
		viewer.trees[cell] = now
	if not out.has("f"):
		out["f"] = []
	out["f"].append([cell, now])


## Everything that is not on the map: only what changed since the last time.
func _look_at_books(viewer: Viewer, out: Dictionary) -> void:
	var now: Dictionary = {}
	var keeps: Array = []
	for keep: Node2D in get_tree().get_nodes_in_group("buildings"):
		keeps.append([int(keep.get("team")), keep.get("_hp"), keep.get("max_hp")])
	now["keeps"] = keeps
	now["fallen"] = GameManager.fallen_teams.duplicate()
	var walls := PackedInt32Array()
	for wall in grid.mine_walls:
		walls.append(wall.hp)
	now["walls"] = walls
	now["money"] = EconomyManager.side_state(viewer.team)
	now["stance"] = SideOrders.stances.get(viewer.team, "defend")
	var research: Dictionary = {}
	for ally in GameManager.allies_of(viewer.team):
		research[int(ally)] = ResearchManager.side_state(ally)
	now["research"] = research
	var own_keep: Node2D = SideOrders.keep_of(get_tree(), viewer.team)
	if own_keep != null:
		now["queue"] = [own_keep.call("get_queue").map(func(e: Dictionary) -> Array:
			return [e.id, e.cost, e.remaining, e.train_time]), own_keep.call("is_queue_paused")]
		now["rally"] = [own_keep.call("has_spawn_point"), own_keep.call("get_spawn_point"),
			own_keep.get("_miner_rally"), own_keep.get("_miner_rally_point"), own_keep.get("_miner_rally_cell")]
	var pigeons: Dictionary = {}
	for tower: Tower in get_tree().get_nodes_in_group("towers"):
		if tower.team == viewer.team and tower.get_pigeon_queue_count() > 0:
			pigeons[EntityIds.id_of(tower)] = tower.get_pigeon_queue_count()
	now["pigeons"] = pigeons
	now["lava"] = grid._events.state()
	now["weather"] = WeatherManager.state()
	for key: String in now:
		if viewer.fresh or not _same(key, now[key], viewer.books.get(key)):
			viewer.books[key] = now[key]
			out[key] = now[key]


## Running clocks do not count as changes: the guest runs them itself.
func _same(key: String, now: Variant, before: Variant) -> bool:
	match key:
		"weather":
			if _tick % WEATHER_EVERY < BOOKS_EVERY or before == null:
				return false
			for i in range(4):
				if (now[i] > 0.0) != (before[i] > 0.0):
					return false
			return true
		"lava":
			return now.phase == before.phase and now.wave == before.wave
		"queue":
			return now[1] == before[1] and now[0].size() == before[0].size() \
				and (now[0].is_empty() or (now[0][0][2] <= before[0][0][2] and now[0].map(_first) == before[0].map(_first)))
		"research":
			for team: int in now:
				var a: Dictionary = now[team]
				var b: Dictionary = before[team]
				if a.levels != b.levels or a.active.get("tech_id") != b.active.get("tech_id") or a.locked != b.locked \
						or a.queue != b.queue or a.respec != b.respec or a.sonar > b.sonar:
					return false
			return true
	return now == before


static func _first(entry: Array) -> String:
	return entry[0]


# ─── Things that happen ───

func _on_node_added(node: Node) -> void:
	if viewers.is_empty() or not node is Node2D:
		return
	var event: Array = []
	var from: Vector2 = (node as Node2D).position
	var to: Vector2 = from
	if node.get_script() == _PROJECTILE_SCRIPT:
		to = node.target_position
		var target: Node2D = node.homing_target if node.homing_target != null else node.homing_building
		var looks: int = int(node.is_fireball) | int(node.is_dragon_flame) << 1 | int(node.is_shell) << 2
		event = ["shot", from, to, EntityIds.id_of(target) if is_instance_valid(target) else 0, looks, int(node.team),
			roundi(node.speed), node.aoe_radius, node.tint]
	elif node is Meteor:
		to = node._target_pos
		event = ["meteor", to, node.impact_radius]
	elif node is BurningGround:
		event = ["fire", from, node.radius, node.duration, node.is_volcano_fire, int(node.team)]
	else:
		return
	for viewer: Viewer in viewers.values():
		if viewer.events.size() < MAX_EVENTS and (node is Meteor \
				or grid.is_visible_to(viewer.team, from) or grid.is_visible_to(viewer.team, to)):
			viewer.events.append(event)


func _on_heard(sound: String, at: Vector2, volume_db: float) -> void:
	for viewer: Viewer in viewers.values():
		if viewer.sounds.size() >= MAX_SOUNDS or GameManager.match_time - viewer.last_sound.get(sound, -1.0) < SOUND_GAP_SEC:
			continue
		if grid.is_visible_to(viewer.team, at):
			viewer.last_sound[sound] = GameManager.match_time
			viewer.sounds.append([sound, at, volume_db])


func _on_cave_opened(cave: Dictionary, team: int) -> void:
	for viewer: Viewer in viewers.values():
		if GameManager.are_allied(team, viewer.team) or grid.fog_state_at(viewer.team, cave.center) == 2:
			viewer.events.append(["cave", cave.center, team])


func _tell_all(event: Array) -> void:
	for viewer: Viewer in viewers.values():
		viewer.events.append(event)


func _tell_side(team: int, event: Array) -> void:
	for viewer: Viewer in viewers.values():
		if viewer.team == team:
			viewer.events.append(event)
