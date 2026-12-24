extends Node

const _Constants = preload("res://scripts/autoload/constants.gd")

signal coin_changed(team: GameManager.Team)
signal timber_changed(team: GameManager.Team)
signal population_changed(team: GameManager.Team)
signal miner_level_changed(team: GameManager.Team)
signal fighter_level_changed(team: GameManager.Team, unit_id: String)
signal stats_changed(team: GameManager.Team)

var _coin: Dictionary = GameManager.per_team(_Constants.STARTING_COIN)

var _timber: Dictionary = GameManager.per_team(_Constants.STARTING_TIMBER)
var _timber_cut: Dictionary = GameManager.per_team(0)

var _population: Dictionary = GameManager.per_team(0)

var _miner_level: Dictionary = GameManager.per_team(1)

var _fighter_levels: Dictionary = _fresh_fighter_levels()


func _fresh_fighter_levels() -> Dictionary:
	var per_team: Dictionary = {}
	for unit_id in _Constants.FIGHTER_UPGRADES:
		per_team[unit_id] = 1
	return GameManager.per_team(per_team)

var _units_trained: Dictionary = GameManager.per_team(0)

var _coin_mined: Dictionary = GameManager.per_team(0)

# Welfare trickle accumulator (game-time seconds since the last payout).
var _welfare_elapsed: float = 0.0
# Baseline income accumulator (game-time seconds since the last trickle).
var _baseline_elapsed: float = 0.0


func _process(delta: float) -> void:
	if not GameManager.game_active or GameManager.is_replica:
		return
	# Only during a live match — the main menu has no units, so both teams
	# would look like wiped economies there.
	if get_tree().root.get_node_or_null("Main") == null:
		return
	_welfare_elapsed += delta
	if _welfare_elapsed >= _Constants.WELFARE_INTERVAL:
		_welfare_elapsed = 0.0
		for team in GameManager.teams:
			if _count_live_miners(team) > 0:
				continue
			if get_coin(team) >= FactionManager.get_unit_cost(team, "miner"):
				continue
			var amount: int = _Constants.WELFARE_COIN
			if GameManager.is_ai_team(team):
				# Rates, never rules: same difficulty scaling as deposit income.
				amount = roundi(amount * GameManager.get_ai_coin_multiplier(team))
			DebugLog.log_command("EconomyManager", "welfare", "team=%s amount=%d" % [GameManager.team_key(team).to_upper(), amount])
			add_coin(team, amount)
	# Baseline income: both teams trickle from match start, no eligibility
	# gates — the early game always moves. Same difficulty scaling as welfare.
	_baseline_elapsed += delta
	if _baseline_elapsed >= _Constants.BASELINE_INCOME_INTERVAL:
		_baseline_elapsed = 0.0
		for team in GameManager.teams:
			var amount: int = _Constants.BASELINE_INCOME_COIN
			if GameManager.is_ai_team(team):
				amount = roundi(amount * GameManager.get_ai_coin_multiplier(team))
			add_coin(team, amount)


func _count_live_miners(team: GameManager.Team) -> int:
	var n: int = 0
	for unit in get_tree().get_nodes_in_group(GameManager.team_key(team)):
		var data = unit.get("data")
		if data != null and data.is_miner and unit.get("_state") != Unit.State.DEAD:
			n += 1
	return n


## One side's books, for the guest who plays it.
func side_state(team: GameManager.Team) -> Dictionary:
	return {"coin": _coin[team], "timber": _timber[team], "cut": _timber_cut[team], "pop": _population[team],
		"miners": _miner_level[team], "fighters": _fighter_levels[team].duplicate(),
		"trained": _units_trained[team], "mined": _coin_mined[team]}


func show_side_state(team: GameManager.Team, state: Dictionary) -> void:
	_coin[team] = state.coin
	_timber[team] = state.timber
	_timber_cut[team] = state.cut
	_population[team] = state.pop
	_units_trained[team] = state.trained
	_coin_mined[team] = state.mined
	coin_changed.emit(team)
	timber_changed.emit(team)
	population_changed.emit(team)
	stats_changed.emit(team)
	if _miner_level[team] != state.miners:
		_miner_level[team] = state.miners
		miner_level_changed.emit(team)
	for unit_id: String in state.fighters:
		if _fighter_levels[team].get(unit_id, 1) != state.fighters[unit_id]:
			_fighter_levels[team][unit_id] = state.fighters[unit_id]
			fighter_level_changed.emit(team, unit_id)


func reset() -> void:
	# Faction starting bonuses (Revamp Phase 2); neutral when no faction is set.
	_coin = GameManager.per_team(0)
	for team in GameManager.teams:
		_coin[team] = FactionManager.get_starting_coin(team)
	_timber = GameManager.per_team(_Constants.STARTING_TIMBER)
	_timber_cut = GameManager.per_team(0)
	_population = GameManager.per_team(0)
	_miner_level = GameManager.per_team(1)
	_fighter_levels = _fresh_fighter_levels()
	_units_trained = GameManager.per_team(0)
	_coin_mined = GameManager.per_team(0)
	_welfare_elapsed = 0.0
	_baseline_elapsed = 0.0
	for team in GameManager.teams:
		coin_changed.emit(team)
		timber_changed.emit(team)
		population_changed.emit(team)
		miner_level_changed.emit(team)
		stats_changed.emit(team)


func add_coin(team: GameManager.Team, amount: int) -> void:
	_coin[team] += amount
	coin_changed.emit(team)


func spend_coin(team: GameManager.Team, amount: int) -> bool:
	if _coin[team] < amount:
		return false
	_coin[team] -= amount
	coin_changed.emit(team)
	return true


func get_coin(team: GameManager.Team) -> int:
	return _coin[team]


func can_afford(team: GameManager.Team, amount: int) -> bool:
	return _coin[team] >= amount


func add_timber(team: GameManager.Team, amount: int) -> void:
	_timber[team] += amount
	timber_changed.emit(team)


func spend_timber(team: GameManager.Team, amount: int) -> bool:
	if _timber[team] < amount:
		return false
	_timber[team] -= amount
	timber_changed.emit(team)
	return true


func get_timber(team: GameManager.Team) -> int:
	return _timber[team]


func can_afford_timber(team: GameManager.Team, amount: int) -> bool:
	return _timber[team] >= amount


## Running total of wood delivered (match stats and the war simulation).
func record_timber_cut(team: GameManager.Team, amount: int) -> void:
	_timber_cut[team] += amount


func get_timber_cut(team: GameManager.Team) -> int:
	return _timber_cut[team]


func add_population(team: GameManager.Team, amount: int) -> void:
	_population[team] += amount
	population_changed.emit(team)


func remove_population(team: GameManager.Team, amount: int) -> void:
	_population[team] = max(0, _population[team] - amount)
	population_changed.emit(team)


func get_population(team: GameManager.Team) -> int:
	return _population[team]


func can_add_population(team: GameManager.Team, amount: int) -> bool:
	return _population[team] + amount <= GameManager.unit_limit()


func get_miner_level(team: GameManager.Team) -> int:
	return _miner_level[team]


func upgrade_miner(team: GameManager.Team) -> bool:
	var next_level: int = _miner_level[team] + 1
	if not _Constants.MINER_UPGRADE_COSTS.has(next_level):
		return false
	var cost: int = _Constants.MINER_UPGRADE_COSTS[next_level]
	if not spend_coin(team, cost):
		return false
	_miner_level[team] = next_level
	DebugLog.log_command("EconomyManager", "upgrade_miner", "team=%s level=%d cost=%d" % [GameManager.team_key(team).to_upper(), next_level, cost])
	miner_level_changed.emit(team)
	return true


func get_miner_upgrade_cost(team: GameManager.Team) -> int:
	var next_level: int = _miner_level[team] + 1
	if _Constants.MINER_UPGRADE_COSTS.has(next_level):
		return _Constants.MINER_UPGRADE_COSTS[next_level]
	return -1


func get_fighter_level(team: GameManager.Team, unit_id: String) -> int:
	return _fighter_levels[team].get(unit_id, 1)


func upgrade_fighter(team: GameManager.Team, unit_id: String) -> bool:
	var cost: int = get_fighter_upgrade_cost(team, unit_id)
	if cost < 0:
		return false
	if not spend_coin(team, cost):
		return false
	_fighter_levels[team][unit_id] += 1
	DebugLog.log_command("EconomyManager", "upgrade_fighter", "team=%s %s level=%d cost=%d" % [GameManager.team_key(team).to_upper(), unit_id, _fighter_levels[team][unit_id], cost])
	fighter_level_changed.emit(team, unit_id)
	return true


func get_fighter_upgrade_cost(team: GameManager.Team, unit_id: String) -> int:
	if not _Constants.FIGHTER_UPGRADE_COSTS.has(unit_id):
		return -1
	var next_level: int = get_fighter_level(team, unit_id) + 1
	if _Constants.FIGHTER_UPGRADE_COSTS[unit_id].has(next_level):
		return _Constants.FIGHTER_UPGRADE_COSTS[unit_id][next_level]
	return -1


func train_unit(team: GameManager.Team) -> void:
	_units_trained[team] += 1
	stats_changed.emit(team)


func get_units_trained(team: GameManager.Team) -> int:
	return _units_trained[team]


func mine_coin(team: GameManager.Team, amount: int) -> void:
	_coin_mined[team] += amount
	stats_changed.emit(team)


func get_coin_mined(team: GameManager.Team) -> int:
	return _coin_mined[team]
