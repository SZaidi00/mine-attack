class_name NetReplica
extends Node

## The guest's half of an online match: puts what HostSync reports into the same
## scene single player uses, so that the interface, the fog and the whole 3D
## view work on it unchanged. The scene's own rules are asleep
## (GameManager.is_replica).

const _UNIT_SCENE: PackedScene = preload("res://scenes/unit.tscn")
const _PROJECTILE_SCENE: PackedScene = preload("res://scenes/projectile.tscn")
const _METEOR_SCENE: PackedScene = preload("res://scenes/effects/meteor.tscn")
const _FIRE_SCENE: PackedScene = preload("res://scenes/effects/burning_ground.tscn")
const _STRUCTURE_SCENES: Dictionary = {
	"tower": preload("res://scenes/tower.tscn"),
	"wall": preload("res://scenes/wall_segment.tscn"),
	"lantern": preload("res://scenes/lantern.tscn"),
	"underground_lantern": preload("res://scenes/lantern.tscn"),
	"lumber_camp": preload("res://scenes/lumber_camp.tscn"),
	"trap": preload("res://scenes/trap.tscn"),
}

var me: int = 0          # this side's number at the host
var grid: GridWorld
var _units: Dictionary = {}       # id -> Unit
var _structures: Dictionary = {}  # id -> Node2D
## True until the first report is in: what it brings is not news.
var _catching_up: bool = true


func _ready() -> void:
	grid = get_node("/root/Main/World/GridWorld")


func _local(team: int) -> GameManager.Team:
	return MatchSetup.local_team(team, me) as GameManager.Team


## Forgets everything the host reported. The host starts over after a dropped
## connection.
func start_over() -> void:
	for unit: Unit in _units.values():
		if is_instance_valid(unit):
			unit.replica._leave()
			unit.queue_free()
	for structure: Node2D in _structures.values():
		if is_instance_valid(structure):
			structure.call("show_removed", false)
	_units.clear()
	_structures.clear()
	_catching_up = true


func receive(content: Dictionary) -> void:
	var time: float = content.get("t", GameManager.match_time)
	if absf(time - GameManager.match_time) > 0.3:
		GameManager.match_time = time
	# Money and research first: new units look their levels up.
	_read_books(content)
	_read_ground(content.get("c", PackedInt32Array()))
	for change: Array in content.get("f", []):
		_change_tree(change[0], change[1])
	for state: Array in content.get("b", []):
		_read_structure(state)
	for id: int in content.get("r", PackedInt32Array()):
		var structure: Node2D = _structures.get(id)
		_structures.erase(id)
		if is_instance_valid(structure):
			structure.call("show_removed", not _catching_up)
	_read_units(content)
	for event: Array in content.get("e", []):
		_play(event)
	for sound: Array in content.get("s", []):
		AudioManager.play(sound[0], sound[1], sound[2])
	_catching_up = false


# ─── Units ───

func _read_units(content: Dictionary) -> void:
	var whole: PackedByteArray = content.get("u", PackedByteArray())
	# Twice, so that a unit can aim at one that arrives in the same report.
	for offset in range(0, whole.size() - UnitRecord.SIZE + 1, UnitRecord.SIZE):
		if not _units.has(whole.decode_u32(offset)):
			_add_unit(whole, offset)
	for offset in range(0, whole.size() - UnitRecord.SIZE + 1, UnitRecord.SIZE):
		(_units[whole.decode_u32(offset)] as Unit).replica.read(whole, offset)
	var moved: PackedByteArray = content.get("m", PackedByteArray())
	for offset in range(0, moved.size() - UnitRecord.MOVE_SIZE + 1, UnitRecord.MOVE_SIZE):
		var unit: Unit = _units.get(moved.decode_u32(offset))
		if unit != null:
			unit.replica.move_to(UnitRecord.position_at(moved, offset + 4))
	var own: PackedByteArray = content.get("o", PackedByteArray())
	for offset in range(0, own.size() - 11, 12):
		var unit: Unit = _units.get(own.decode_u32(offset))
		if unit != null:
			unit.replica.read_own(own.decode_u16(offset + 4), own.decode_u16(offset + 6), own.decode_u16(offset + 8),
				own.decode_u8(offset + 10), own.decode_u8(offset + 11))
	for id: int in content.get("d", PackedInt32Array()):
		var unit: Unit = _units.get(id)
		_units.erase(id)
		EntityIds.forget(id)
		if is_instance_valid(unit):
			unit.replica.die()
	for id: int in content.get("g", PackedInt32Array()):
		var unit: Unit = _units.get(id)
		_units.erase(id)
		EntityIds.forget(id)
		if is_instance_valid(unit):
			unit.replica.vanish()


func _add_unit(data: PackedByteArray, offset: int) -> void:
	var id: int = data.decode_u32(offset)
	var unit: Unit = _UNIT_SCENE.instantiate()
	var kind: String = UnitRecord.KINDS[mini(data.decode_u8(offset + 4), UnitRecord.KINDS.size() - 1)]
	unit.data = UnitCard.data_for(kind).duplicate(true)
	var flags: int = data.decode_u16(offset + 6)
	unit.data.is_undead = flags & UnitRecord.Flag.UNDEAD != 0
	if unit.data.is_undead:
		unit.data.population = 0
	unit.team = _local(data.decode_u8(offset + 5))
	unit.position = UnitRecord.position_at(data, offset + UnitRecord.SIZE - 4)
	unit.is_underground = flags & UnitRecord.Flag.UNDERGROUND != 0
	unit.replica = UnitReplica.new(unit)
	EntityIds.adopt(unit, id)
	_units[id] = unit
	get_node("/root/Main/Units").add_child(unit)
	unit.replica.move_to(unit.position)
	if unit.team == GameManager.Team.PLAYER and not _catching_up and not unit.data.is_undead:
		var keep: Node2D = SideOrders.keep_of(get_tree(), GameManager.Team.PLAYER)
		if keep != null and not unit.data.is_scout:
			keep.emit_signal("unit_spawned", unit)


# ─── Structures ───

func _read_structure(state: Array) -> void:
	var id: int = state[0]
	var kind: String = HostSync.STRUCTURE_KINDS[state[1]]
	var structure: Node2D = _structures.get(id)
	if not is_instance_valid(structure):
		structure = _STRUCTURE_SCENES[kind].instantiate()
		structure.set("team", _local(state[2]))
		if structure is Lantern:
			structure.is_underground_lantern = kind == "underground_lantern"
			structure.tier = state[8]
		structure.global_position = grid.grid_to_world(state[3])
		EntityIds.adopt(structure, id)
		_structures[id] = structure
		get_node("/root/Main/Structures").add_child(structure)
	if structure is Lantern:
		structure.show_tier(state[8])
	if structure is Structure:
		(structure as Structure).show_state(state[4], state[5], state[6], state[7])


# ─── Ground ───

func _read_ground(cells: PackedInt32Array) -> void:
	var height: int = GridWorld.LAST_ROW - GridWorld.SURFACE_TOP + 1
	var opened: Array[Vector2i] = []
	var revealed: Array[Vector2i] = []
	for i in range(0, cells.size() - 1, 2):
		var pos := Vector2i(cells[i] / height + GridWorld.X_MIN, cells[i] % height + GridWorld.SURFACE_TOP)
		var before: bool = grid.is_solid(pos)
		var shown: bool = grid.is_ore_revealed(pos, GameManager.Team.PLAYER)
		_set_cell(pos, cells[i + 1])
		if before and not grid.is_solid(pos):
			opened.append(pos)
		elif not shown and grid.is_ore_revealed(pos, GameManager.Team.PLAYER):
			revealed.append(pos)
		grid._player_fog_changed_cells[pos] = true
	if cells.is_empty():
		return
	grid.player_fog_revision += 1
	grid.queue_redraw()
	for pos in opened:
		grid.cell_destroyed.emit(pos)
		if not _catching_up:
			grid._cell_flash[pos] = 0.2
			grid.cell_mined.emit(pos)
	if not revealed.is_empty():
		grid.cells_revealed.emit(revealed)


## The reverse of HostSync.cell_code.
func _set_cell(pos: Vector2i, code: int) -> void:
	if code & 1 == 0:
		grid._cells.erase(pos)
	else:
		var type := ((code >> 1) & 0xF) as GridWorld.CellType
		var layer: int = (pos.y - 1) / Constants.ROWS_PER_LAYER + 1 if pos.y >= 1 and pos.y <= GridWorld.Y_MAX else 0
		var cell: GridWorld.Cell = grid._cells.get(pos)
		if cell == null or cell.type != type:
			var gate: int = 1 if pos.y < 1 else grid._map_gen._layer_miner_level(layer)
			var hp: int = Constants.LAYER_TILE_HP[layer] if Constants.LAYER_TILE_HP.has(layer) else 1
			if type in [GridWorld.CellType.WALL, GridWorld.CellType.LAVA, GridWorld.CellType.SOLID_ROCK, GridWorld.CellType.SURFACE_GROUND]:
				gate = 99
				hp = 9999
			cell = GridWorld.Cell.new(type, layer, gate, hp, 0, type == GridWorld.CellType.WALL)
			grid._cells[pos] = cell
		if code & (1 << 5) == 0:
			cell.hp = 0
		cell.coin_value = (code >> 15) & 0x7FFF
		cell.coin_remaining = roundi(cell.coin_value * ((code >> 6) & 0x7) / 7.0)
		cell.treasure = (code >> 13) & 0x3
		for team in range(4):
			var here: GameManager.Team = _local(team)
			if (code >> (9 + team)) & 1 and GameManager.are_allied(here, GameManager.Team.PLAYER):
				cell.sonar_revealed[here] = true
				cell.sonar_revealed[GameManager.Team.PLAYER] = true
	if grid._astar.is_in_boundsv(pos) and not grid._wall_sealed_cells.has(pos) and not grid.forest.has_tree(pos):
		grid._astar.set_point_solid(pos, grid.is_solid(pos))


func _change_tree(cell: Vector2i, now: int) -> void:
	var forest: GridForest = grid.forest
	if now == 0:
		if forest.trees.has(cell):
			forest._fell(cell)
		return
	if not forest.trees.has(cell):
		forest.stumps.erase(cell)
		forest._plant(cell)
		forest.tree_regrown.emit(cell)
	if now == 2:
		forest.ignite(cell)
	else:
		forest.burning.erase(cell)


# ─── Books ───

func _read_books(content: Dictionary) -> void:
	if content.has("money"):
		EconomyManager.show_side_state(GameManager.Team.PLAYER, content.money)
	for team: int in content.get("research", {}):
		ResearchManager.show_side_state(_local(team), content.research[team])
	for keep: Array in content.get("keeps", []):
		var node: Node2D = SideOrders.keep_of(get_tree(), _local(keep[0]))
		if node != null:
			node.call("show_state", keep[1], keep[2], false)
	for team: int in content.get("fallen", []):
		var side: GameManager.Team = _local(team)
		if side in GameManager.fallen_teams:
			continue
		GameManager.fallen_teams.append(side)
		var node: Node2D = SideOrders.keep_of(get_tree(), side)
		if node != null:
			node.call("show_state", 0, node.get("max_hp"), true)
	if content.has("walls"):
		_read_walls(content.walls)
	var own: Node2D = SideOrders.keep_of(get_tree(), GameManager.Team.PLAYER)
	if own != null:
		if content.has("queue"):
			own.call("show_queue", content.queue[0], content.queue[1])
		if content.has("rally"):
			var rally: Array = content.rally
			if rally[0]:
				own.call("set_spawn_point", rally[1])
			else:
				own.call("clear_spawn_point")
			own.call("_set_miner_rally", rally[2], rally[3], rally[4])
	if content.has("stance"):
		var pc := get_node_or_null("/root/Main/PlayerController") as PlayerController
		if pc != null:
			pc._current_stance = content.stance
	if content.has("pigeons"):
		for id: int in _structures:
			var tower := _structures[id] as Tower
			if tower != null and tower.team == GameManager.Team.PLAYER:
				tower.show_pigeon_queue(content.pigeons.get(id, 0))
	if content.has("lava"):
		grid._events.show_state(content.lava)
	if content.has("weather"):
		WeatherManager.show_state(content.weather)


## The walls between the mines. Everybody hears them fall.
func _read_walls(hit_points: PackedInt32Array) -> void:
	for i in range(mini(hit_points.size(), grid.mine_walls.size())):
		var wall: MineWall = grid.mine_walls[i]
		if wall.hp == hit_points[i]:
			continue
		var stood: bool = wall.stands()
		wall.hp = hit_points[i]
		grid.wall_hp_changed.emit(wall.hp, wall.max_hp)
		if stood and not wall.stands():
			for pos in wall.cells:
				grid._cells.erase(pos)
				grid._wall_at.erase(pos)
				grid._astar.set_point_solid(pos, false)
				grid._cell_flash[pos] = 0.6
			var middle: Vector2i = wall.cells[wall.cells.size() / 2]
			grid.cell_destroyed.emit(middle)
			grid.wall_breached.emit(middle)


# ─── Things that happen ───

func _play(event: Array) -> void:
	match event[0]:
		"shot":
			var shot: Node2D = _PROJECTILE_SCENE.instantiate()
			shot.position = event[1]
			shot.set("target_position", event[2])
			var target: Node2D = EntityIds.node(event[3])
			shot.set("homing_target" if target is Unit else "homing_building", target)
			shot.set("is_fireball", event[4] & 1 != 0)
			shot.set("is_dragon_flame", event[4] & 2 != 0)
			shot.set("is_shell", event[4] & 4 != 0)
			shot.set("team", _local(event[5]))
			shot.set("speed", float(event[6]))
			shot.set("aoe_radius", event[7])
			shot.set("tint", event[8])
			get_node("/root/Main/Projectiles").add_child(shot)
			if event[4] & 1:
				var color := Color(1.0, 0.45, 0.1) if event[4] & 2 else Color(1.0, 0.62, 0.22)
				if shot.get("is_poison_breath"):
					color = ProjectileProxies3D.POISON_COLOR
				elif event[4] & 4:
					color = ProjectileProxies3D.SHELL_COLOR
				ProjectileProxies3D.cast_flash(get_tree(), event[1], color)
		"meteor":
			var meteor: Meteor = _METEOR_SCENE.instantiate()
			meteor.setup(event[1])
			meteor.impact_radius = event[2]
			get_tree().current_scene.add_child(meteor)
		"fire":
			var fire: BurningGround = _FIRE_SCENE.instantiate()
			fire.position = event[1]
			fire.radius = event[2]
			fire.duration = event[3]
			fire.is_volcano_fire = event[4]
			fire.team = _local(event[5])
			get_node("/root/Main/Projectiles").add_child(fire)
		"cave":
			for cave: Dictionary in grid._caves.caves:
				if cave.center == event[1] and not cave.opened:
					cave.opened = true
					cave.opened_by = _local(event[2])
					for cell: Vector2i in cave.cells + cave.treasure:
						grid._caves._cave_of.erase(cell)
						grid._caves._opened_cells[cell] = cave.id
					grid.cave_opened.emit(cave, cave.opened_by)
		"cave_warning":
			AudioManager.play("rumble", Vector2.INF, -12.0)
			grid.cave_in_warning.emit(event[1], event[2])
		"tremor":
			AudioManager.play("rumble", Vector2.INF, -16.0)
			grid.cave_in_tremor.emit(event[1])
		"cave_in":
			grid._events._shake(8.0)
			grid.cave_in_occurred.emit(event[1])
		"sonar":
			ResearchManager.sonar_used.emit(GameManager.Team.PLAYER, event[1])
