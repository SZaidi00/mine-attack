extends GutTest

# Miners wait for an order: new ones stand beside the base unless its miner
# rally sends them to the mine or to a spot, and once sent to work they keep
# going back by themselves. AI-run teams put theirs to work at once.

const PLAYER: int = 0
const ENEMY: int = 1

var _main: Node
var _base: Node2D
var _enemy_base: Node2D
var _pc: PlayerController
var _grid: GridWorld


func before_all() -> void:
	seed(12345)
	GameManager.set_map_seed(12345)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_grid = _main.get_node("World/GridWorld")
	_pc = _main.get_node("PlayerController")
	# The enemy commander stays out of it: only spawn orders are under test.
	_main.get_node("AIController").process_mode = Node.PROCESS_MODE_DISABLED
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.get("team") == PLAYER:
			_base = b
		else:
			_enemy_base = b
	await wait_seconds(0.3)


func after_all() -> void:
	GameManager.first_person_mode = false
	_main.free()
	GameManager.clear_map_seed()


func before_each() -> void:
	GameManager.first_person_mode = false
	GameManager.game_active = true
	EconomyManager.reset()
	_pc._selection._select_units([])
	_base.call("clear_spawn_point")
	_base.call("clear_miner_rally")
	for u in get_tree().get_nodes_in_group("units"):
		u.free()


func _train(base: Node2D, unit_id: String = "miner") -> Unit:
	base.call("_spawn_front", unit_id, base.get("_resources")[unit_id])
	var group: String = "player" if base == _base else "enemy"
	return get_tree().get_nodes_in_group(group).back()


func _entry(team: int) -> Node2D:
	for entry in get_tree().get_nodes_in_group("mine_entries"):
		if entry.get("team") == team:
			return entry
	return null


func _ground() -> Vector2:
	var cell: Vector2i = _grid.world_to_grid(_base.global_position)
	return _grid.grid_to_world(Vector2i(cell.x + 4, 0))


func _rock() -> Vector2i:
	var x: int = _grid.world_to_grid(_entry(PLAYER).global_position).x
	for y in range(2, 12):
		for dx in range(0, 8):
			var pos := Vector2i(x + dx, y)
			var cell: GridWorld.Cell = _grid.get_cell(pos)
			if cell != null and GridMining._is_diggable_type(cell.type) and pos.x < 0:
				return pos
	return Vector2i(-9999, -9999)


func test_new_miner_waits_without_a_rally() -> void:
	var miner: Unit = _train(_base)
	await wait_seconds(0.5)
	assert_false(miner.is_underground)
	assert_eq(miner._state, Unit.State.IDLE, "it stands and waits")
	assert_eq(_pc.idle_miners(), [miner], "and counts as idle")


func test_ai_miner_goes_straight_to_work() -> void:
	var miner: Unit = _train(_enemy_base)
	assert_eq(miner._state, Unit.State.CLIMB_DOWN)
	GameManager.first_person_mode = true
	var friendly: Unit = _train(_base)
	assert_eq(friendly._state, Unit.State.CLIMB_DOWN, "the friendly commander's miners do too")


func test_commander_puts_a_waiting_miner_to_work() -> void:
	var miner: Unit = _train(_enemy_base)
	miner.stop()
	miner.job = Unit.Job.NONE
	_main.get_node("AIController")._mining._run_mining()
	assert_eq(miner.job, Unit.Job.MINE)


func test_rally_on_the_mine_sends_new_miners_to_dig() -> void:
	_pc._commands.set_rally_at(_entry(PLAYER).global_position)
	assert_eq(_base.call("get_miner_rally"), 1)
	assert_false(_base.call("has_spawn_point"), "the army's point is separate")
	assert_eq(_train(_base)._state, Unit.State.CLIMB_DOWN)


func test_rally_on_a_rock_starts_there() -> void:
	var rock: Vector2i = _rock()
	assert_ne(rock.y, -9999, "found a rock on the own side")
	_pc._commands.set_rally_at(_grid.grid_to_world(rock))
	var miner: Unit = _train(_base)
	assert_eq(miner._pending_mine_cell, rock)
	assert_eq(miner.job, Unit.Job.MINE)


func test_enemy_mine_is_refused() -> void:
	_pc._commands.set_rally_at(_entry(ENEMY).global_position)
	assert_eq(_base.call("get_miner_rally"), 0)
	assert_false(_base.call("has_spawn_point"))


func test_ground_is_the_armys_and_shift_ground_the_miners() -> void:
	_pc._commands.set_rally_at(_ground())
	assert_true(_base.call("has_spawn_point"))
	assert_eq(_base.call("get_miner_rally"), 0)
	_pc._commands.set_rally_at(_ground() + Vector2(64, 0), true)
	assert_eq(_base.call("get_miner_rally"), 2)
	var miner: Unit = _train(_base)
	assert_eq(miner._state, Unit.State.MOVE)
	miner.global_position = miner._target_position
	miner.stop()
	await wait_seconds(0.4)
	assert_eq(miner._state, Unit.State.IDLE, "it waits at the flag")
	assert_true(_pc.idle_miners().has(miner))


func test_clicking_the_base_clears_both() -> void:
	_base.call("set_spawn_point", _ground())
	_base.call("set_miner_rally_mine")
	_pc._commands.set_rally_at(_base.global_position + Vector2(0, -20))
	assert_false(_base.call("has_spawn_point"))
	assert_eq(_base.call("get_miner_rally"), 0)


func test_working_miner_goes_back_after_a_deposit() -> void:
	var miner: Unit = _train(_base)
	miner.enter_mine()
	assert_eq(miner.job, Unit.Job.MINE)
	# Back on the surface with nothing in hand, as after a deposit.
	miner.stop()
	await wait_seconds(0.2)
	assert_eq(miner._state, Unit.State.CLIMB_DOWN)


func test_moving_a_miner_takes_it_off_the_job() -> void:
	var miner: Unit = _train(_base)
	miner.enter_mine()
	miner.station_at(_ground())
	assert_eq(miner.job, Unit.Job.NONE)
	miner.mine_cell(_rock())
	assert_eq(miner.job, Unit.Job.MINE)


func test_selecting_the_base_and_its_rally_order() -> void:
	_pc._selection._select_units([])
	_pc._selected_base = _base
	_base.set("selected", true)
	assert_true(_pc.is_base_selected())
	var miner: Unit = _train(_base)
	_pc._selection._select_units([miner])
	assert_false(_pc.is_base_selected(), "selecting units closes the base")
	assert_false(_base.get("selected"))


func test_idle_button_counts_and_selects() -> void:
	var hud: HUD = _main.get_node("UI/HUD")
	var miners: Array = [_train(_base), _train(_base)]
	hud._update_worker_row(_pc)
	assert_true(hud._idle_miner_button.visible)
	assert_eq(hud._idle_miner_button.text, "2 idle miners")
	hud._idle_miner_button.pressed.emit()
	assert_eq(_pc.get_selected_units().size(), 2)
	for m: Unit in miners:
		m.enter_mine()
	hud._update_worker_row(_pc)
	assert_false(hud._idle_miner_button.visible)


func test_idle_key_is_bound() -> void:
	assert_true(InputMap.has_action(&"select_idle_miners"))
