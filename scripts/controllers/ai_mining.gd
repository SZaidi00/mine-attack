class_name AIMining
extends RefCounted

const _Constants = preload("res://scripts/autoload/constants.gd")

var ai: AIController

func _init(a: AIController) -> void:
	ai = a


func _run_mining() -> void:
	_run_crater()
	for unit in ai.get_tree().get_nodes_in_group(ai._combat.team_name()):
		if not unit.data.is_miner:
			continue
		# Revamp Phase 8: miners under shelter orders (storm/lava) hold their
		# position until the awareness module releases them.
		if unit.shelter_in_place or unit.trapped or is_instance_valid(unit.rescuing):
			continue
		if unit.job == Unit.Job.TIMBER:
			continue  # AILumber's worker
		if unit.works_surface_gold:
			continue  # finds its own next rock
		# A commander never leaves a miner waiting for an order.
		unit.job = Unit.Job.MINE
		if _is_busy(unit):
			continue
		if unit.carried_coin >= unit.data.carry_capacity:
			unit.deposit_coin()
		else:
			var ore: Vector2i = _find_best_ore(unit)
			if ore != Vector2i(-9999, -9999):
				unit.mine_cell(ore)
			elif unit.carried_coin > 0:
				unit.deposit_coin()


## Sends miners who are on the surface with empty bags to the crater, one per
## tick, up to the crew's share.
func _run_crater() -> void:
	if ai._grid.nearest_surface_gold(Vector2i.ZERO) == UnitMining.NO_CELL:
		return
	var crew: Array[Unit] = []
	var there: Array[Unit] = []
	for unit: Unit in ai.get_tree().get_nodes_in_group(ai._combat.team_name()):
		if unit.data.is_miner and unit.job == Unit.Job.MINE and unit._state != Unit.State.DEAD:
			crew.append(unit)
			if unit.works_surface_gold:
				there.append(unit)
	if _is_crater_dangerous():
		for unit in there:
			unit.works_surface_gold = false
			if unit.carried_coin > 0:
				unit.deposit_coin()
			else:
				unit.climb_down_ladder()
		return
	if crew.size() < _Constants.ENEMY_CRATER_MIN_CREW or there.size() >= int(crew.size() * _Constants.ENEMY_CRATER_CREW_SHARE):
		return
	for unit in crew:
		if unit in there or unit.is_underground or unit.carried_coin > 0 or unit.carried_timber > 0 \
				or unit.shelter_in_place or not unit._state in [Unit.State.IDLE, Unit.State.CLIMB_DOWN]:
			continue
		var rock: Vector2i = ai._grid.nearest_surface_gold(ai._grid.world_to_grid(unit.global_position), unit.get_instance_id())
		if rock != UnitMining.NO_CELL:
			unit.mine_cell(rock)
		return


func _is_crater_dangerous() -> bool:
	var gold: Array[Vector2i] = GridWorld.layout.surface_gold()
	var middle := Vector2.ZERO
	for rock in gold:
		middle += ai._grid.grid_to_world(rock) / gold.size()
	var reach: float = _Constants.ENEMY_CRATER_DANGER_CELLS * GridWorld.CELL_SIZE
	for rival in GameManager.enemies_of(ai.team):
		for belief: AIBeliefSystem.UnitBelief in AIBeliefSystem.believed_fighters(ai.team, rival):
			if belief.last_seen_position.distance_to(middle) < reach:
				return true
	return false


func _find_best_ore(unit: Unit) -> Vector2i:
	var center: Vector2i = ai._grid.world_to_grid(unit.global_position)
	var best: Vector2i = Vector2i(-9999, -9999)
	var best_score: float = -999999.0
	for x in range(-12, 13):
		for y in range(0, 15):
			var pos: Vector2i = center + Vector2i(x, y)
			var cell: GridWorld.Cell = ai._grid.get_cell(pos)
			if pos.y <= GridWorld.Y_MIN:
				continue  # the crater's gold is _run_crater's business
			if cell == null or (cell.type != GridWorld.CellType.ORE and cell.type != GridWorld.CellType.FRESH_ORE):
				continue
			# Depleted veins (Revamp Phase 4) trickle at a tenth rate — the AI
			# leaves them to the miner's blind auto-seek.
			if GridMining.is_depleted(cell):
				continue
			# Miners don't know where buried ore is: the AI may only route to
			# ore that already proved itself (damaged = yielded gold) or that
			# an Ore Sonar scan revealed. Undiscovered ore is dug blind via
			# the miner's own auto-seek.
			if cell.hp >= cell.max_hp and not cell.sonar_revealed.get(ai.team, false):
				continue
			if unit.data.miner_level < cell.miner_level_required:
				continue
			# If wall is still up, stick to own side.
			if not ai._grid.can_dig_to(ai.team, pos):
				continue
			# Respect miner reservations and this miner's no-path blacklist so
			# the AI doesn't re-order tiles the miner already failed to reach.
			if not ai._grid.is_cell_claimable(pos, unit.get_instance_id()):
				continue
			if unit.is_cell_blacklisted(pos):
				continue
			var dist: float = center.distance_to(pos)
			var score: float = cell.coin_value - dist * 0.5
			if score > best_score:
				best_score = score
				best = pos
	return best


## True while a unit is in a transition state that the AI tick should not override.
func _is_busy(unit: Unit) -> bool:
	match unit._state:
		Unit.State.IDLE, Unit.State.MOVE:
			return false
		_:
			return true
