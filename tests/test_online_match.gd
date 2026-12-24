extends GutTest

# A live four-sided match with people on every side, seen from the host: orders
# only move their giver's own, and a guest is told only what its side can see.
# (Real guests in processes of their own: tools/net_test/run.py.)

const A := GameManager.Team.PLAYER
const B := GameManager.Team.ENEMY
const C := GameManager.Team.THIRD
const D := GameManager.Team.FOURTH

var _main: Node2D
var _grid: GridWorld
var _sync: HostSync


func before_all() -> void:
	GameManager.set_online_sides(4)
	GameManager.human_teams = [A, B, C, D] as Array[GameManager.Team]
	GameManager.alliances = {A: 0, B: 1, C: 1, D: 2}
	GameManager.set_map_seed(11)
	EntityIds.reset()
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	await wait_physics_frames(2)
	_grid = _main.get_node("World/GridWorld")
	_grid.set_dynamic_events_enabled(false)
	WeatherManager.events_enabled = false
	WeatherManager.volcano_events_enabled = false
	_sync = HostSync.new()
	_sync.process_mode = Node.PROCESS_MODE_DISABLED
	add_child(_sync)
	await wait_physics_frames(6)


func after_all() -> void:
	_sync.free()
	_main.free()
	WeatherManager.events_enabled = true
	WeatherManager.volcano_events_enabled = true
	SideOrders.stances.clear()
	GameManager.clear_online()
	GameManager.set_world_profile_request("wide")
	GameManager._reset_match_state()
	GameManager.clear_map_seed()
	GridWorld.apply_world_profile(null)


func _spawn(team: GameManager.Team, at: Vector2, kind: String = "swordsman") -> Unit:
	var unit: Unit = preload("res://scenes/unit.tscn").instantiate()
	unit.data = UnitCard.data_for(kind).duplicate(true)
	unit.team = team
	unit.position = at
	_main.get_node("Units").add_child(unit)
	return unit


func _keep(team: GameManager.Team) -> Node2D:
	return SideOrders.keep_of(get_tree(), team)


func _beside_keep(team: GameManager.Team) -> Vector2:
	return _grid.grid_to_world(GridWorld.layout.gate_cell(team))


func _order(team: GameManager.Team, order: Dictionary) -> bool:
	return SideOrders.execute(get_tree(), team, order)


## What a fresh guest on this side is told.
func _report(team: GameManager.Team) -> Dictionary:
	# Sight is worked out one side per frame.
	for _i in range(4):
		_grid._fog.tick()
	var reports: Array = []
	var take := func(_peer: int, content: Dictionary) -> void: reports.append(content)
	_sync.packet.connect(take)
	_sync.viewers.clear()
	_sync.add_viewer(2, team, true)
	_sync.tick()
	_sync.packet.disconnect(take)
	return reports[0]


func _ids(report: Dictionary) -> Array:
	var data: PackedByteArray = report.get("u", PackedByteArray())
	var out: Array = []
	for offset in range(0, data.size(), UnitRecord.SIZE):
		out.append(data.decode_u32(offset))
	return out


# ─── Orders ───

func test_no_commander_plays_for_people() -> void:
	for node_name: String in ["AIController", "ThirdCommander", "FourthCommander"]:
		assert_null(_main.get_node_or_null(node_name))


func test_an_order_moves_only_the_givers_units() -> void:
	var own: Unit = _spawn(B, _beside_keep(B))
	var foreign: Unit = _spawn(A, _beside_keep(A))
	var spot: Vector2 = own.position + Vector2(96, 0)
	assert_true(_order(B, {"op": "unit", "do": "move", "units": EntityIds.ids_of([own, foreign]), "at": spot}))
	assert_eq(own._state, Unit.State.MOVE)
	assert_eq(foreign._state, Unit.State.IDLE)
	assert_true(_order(B, {"op": "disband", "units": EntityIds.ids_of([foreign, own])}))
	assert_eq(own._state, Unit.State.DEAD)
	assert_ne(foreign._state, Unit.State.DEAD, "nobody disbands somebody else's army")
	foreign.free()


func test_money_orders_reach_the_right_side() -> void:
	var before: int = EconomyManager.get_coin(A)
	EconomyManager.add_coin(B, 500)
	assert_true(_order(B, {"op": "train", "id": "swordsman"}))
	assert_eq(_keep(B).get_queue().size(), 1)
	assert_eq(_keep(A).get_queue().size(), 0)
	assert_eq(EconomyManager.get_coin(A), before)
	assert_false(_order(B, {"op": "train", "id": "no such unit"}))
	assert_true(_order(B, {"op": "queue", "do": "cancel", "index": 0}))
	assert_eq(_keep(B).get_queue().size(), 0)


func test_building_follows_the_rules_for_that_side() -> void:
	EconomyManager.add_timber(C, 1000)
	var cell := Vector2i(-9999, -9999)
	for radius in range(5, 14):
		for dx in range(-radius, radius + 1):
			var at: Vector2i = GridWorld.layout.keep_cell(C) + Vector2i(dx, radius if GridWorld.layout.keep_cell(C).y < -60 else -radius)
			if PlacementRules.error(_grid, C, "wall", at) == "":
				cell = at
	assert_ne(cell, Vector2i(-9999, -9999))
	assert_false(_order(B, {"op": "build", "kind": "wall", "cell": cell}), "that is C's ground")
	assert_true(_order(C, {"op": "build", "kind": "wall", "cell": cell}))
	assert_eq(PlacementRules.structure_at(_grid, cell).team, C)
	assert_false(_order(C, {"op": "build", "kind": "castle", "cell": cell}))
	MatchFixture.free_structures(get_tree())


func test_nobody_attacks_what_they_cannot_see_or_their_allies() -> void:
	var attacker: Unit = _spawn(B, _beside_keep(B))
	var hidden: Unit = _spawn(A, _beside_keep(A))
	var ally: Unit = _spawn(C, _beside_keep(C))
	_report(B)
	var order: Dictionary = {"op": "unit", "do": "attack_unit", "units": EntityIds.ids_of([attacker])}
	order["target"] = EntityIds.id_of(hidden)
	assert_false(_order(B, order))
	order["target"] = EntityIds.id_of(ally)
	_order(B, order)
	assert_null(attacker._target_unit)
	order["do"] = "attack_building"
	order["target"] = EntityIds.id_of(_keep(C))
	assert_false(_order(B, order), "an ally's keep")
	for unit: Unit in [attacker, hidden, ally]:
		unit.free()


func test_rubbish_orders_do_nothing() -> void:
	var unit: Unit = _spawn(B, _beside_keep(B))
	var ids: PackedInt32Array = EntityIds.ids_of([unit])
	for order: Dictionary in [{}, {"op": 5}, {"op": "unit"}, {"op": "unit", "units": [1, 2], "do": "move"},
			{"op": "unit", "units": PackedInt32Array([999999]), "do": "move"}, {"op": "unit", "units": ids, "do": "fly"},
			{"op": "unit", "units": ids, "do": "attack_unit", "target": "x"}, {"op": "unit", "units": ids, "do": "chop_tree"},
			{"op": "queue", "do": "cancel", "index": -5}, {"op": "research", "do": "start", "tech": "nothing"},
			{"op": "research", "do": "cancel_queued", "index": 99}, {"op": "build"}, {"op": "upgrade", "id": "x"},
			{"op": "rally", "do": "x"}, {"op": "stance", "stance": "dance"}]:
		assert_false(_order(B, order), str(order))
	_order(B, {"op": "unit", "units": ids, "do": "move", "at": Vector2(NAN, INF)})
	assert_true(unit.global_position.is_finite())
	for _i in range(100):
		_order(B, {"op": "unit", "units": ids, "do": "move", "at": _beside_keep(B), "queue": true})
	assert_eq(unit.get_order_queue().size(), SideOrders.MAX_QUEUED_ORDERS)
	unit.free()


func test_attack_goes_for_the_nearest_enemy_keep() -> void:
	var target: Node2D = SideOrders.target_keep(get_tree(), B)
	assert_true(target.team in [A, D], "not its own nor its ally's")


# ─── What a guest is told ───

func test_enemies_out_of_sight_are_not_mentioned() -> void:
	var enemy: Unit = _spawn(A, _beside_keep(A))
	var own: Unit = _spawn(B, _beside_keep(B))
	var report: Dictionary = _report(B)
	assert_has(_ids(report), EntityIds.id_of(own))
	assert_does_not_have(_ids(report), EntityIds.id_of(enemy))
	enemy.global_position = own.global_position + Vector2(40, 0)
	assert_has(_ids(_report(B)), EntityIds.id_of(enemy), "beside the own keep it is seen")
	enemy.concealed = true
	assert_does_not_have(_ids(_report(B)), EntityIds.id_of(enemy), "hidden among trees it is not")
	enemy.free()
	own.free()


func test_allies_share_what_they_see() -> void:
	var ally: Unit = _spawn(C, _beside_keep(C))
	var enemy: Unit = _spawn(A, _beside_keep(C) + Vector2(40, 0))
	var told: Array = _ids(_report(B))
	assert_has(told, EntityIds.id_of(ally))
	assert_has(told, EntityIds.id_of(enemy), "seen by the ally")
	assert_does_not_have(_ids(_report(D)), EntityIds.id_of(enemy))
	ally.free()
	enemy.free()


func test_leaving_sight_and_dying_are_told_apart() -> void:
	var enemy: Unit = _spawn(A, _beside_keep(B) + Vector2(40, 0))
	var other: Unit = _spawn(A, _beside_keep(B) + Vector2(60, 0))
	_report(B)
	var gone_id: int = EntityIds.id_of(enemy)
	var died_id: int = EntityIds.id_of(other)
	var next: Array = []
	var take := func(_peer: int, content: Dictionary) -> void: next.append(content)
	_sync.packet.connect(take)
	enemy.global_position = _beside_keep(A)
	other.kill()
	_sync.tick()
	_sync.packet.disconnect(take)
	assert_eq(Array(next[0].get("g", [])), [gone_id])
	assert_eq(Array(next[0].get("d", [])), [died_id])
	enemy.free()


func test_changes_of_the_ground_wait_until_somebody_looks() -> void:
	# A dug cell under A's keep, far from anything B sees.
	var shaft: int = GridWorld.layout.shaft_column(A)
	var cell := Vector2i(shaft + 1, 4)
	assert_not_null(_grid.get_cell(cell))
	_report(B)
	_grid._cells.erase(cell)
	assert_false(_report(B).has("c"), "B is told nothing")
	var height: int = GridWorld.LAST_ROW - GridWorld.SURFACE_TOP + 1
	var index: int = (cell.x - GridWorld.X_MIN) * height + cell.y - GridWorld.SURFACE_TOP
	var scout: Unit = _spawn(B, _grid.grid_to_world(Vector2i(shaft, 4)), "miner")
	scout.is_underground = true
	var cells: PackedInt32Array = _report(B).get("c", PackedInt32Array())
	assert_true(cells.has(index), "now it is in sight")
	scout.free()


func test_another_sides_books_stay_closed() -> void:
	EconomyManager.add_coin(A, 1234)
	var report: Dictionary = _report(B)
	assert_eq(report.money.coin, EconomyManager.get_coin(B))
	assert_has(report.research, int(B))
	assert_has(report.research, int(C), "an ally's research changes what it sees")
	assert_does_not_have(report.research, int(A))


func test_a_unit_record_carries_the_unit() -> void:
	var unit: Unit = _spawn(B, _beside_keep(B), "archer")
	unit.hp = 17
	var record := UnitRecord.new()
	record.update(EntityIds.id_of(unit), unit, 1)
	var out := StreamPeerBuffer.new()
	record.write(out, true)
	assert_eq(out.get_size(), UnitRecord.SIZE)
	var copy: Unit = _spawn(B, Vector2.ZERO, "archer")
	copy.replica = UnitReplica.new(copy)
	copy.replica.read(out.data_array, 0)
	assert_eq(copy.hp, 17)
	assert_lt(copy.global_position.distance_to(unit.global_position), 0.2)
	record.update(EntityIds.id_of(unit), unit, 2)
	assert_eq(record.changed_at, 1, "nothing new, nothing sent")
	unit.free()
	copy.free()
