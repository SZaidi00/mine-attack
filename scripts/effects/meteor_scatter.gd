class_name MeteorScatter
extends RefCounted

## Where the meteors of one eruption come down: at random over the open ground,
## never aimed at anything. Two things keep the luck fair. Every side's ground
## takes its turn, in shuffled order, so nobody gets the whole rain; and each
## meteor takes the emptiest of a few random spots, so they do not clump.

## Random spots looked at per meteor. One is pure chance, many is a neat grid.
const _CANDIDATES: int = 3
## Impacts remembered for the spacing.
const _RECENT: int = 6
const _ATTEMPTS: int = 60

var _turns: Array = []
var _recent: Array[Vector2i] = []


func next_cell(grid: GridWorld) -> Vector2i:
	if _turns.is_empty():
		_turns = GameManager.teams.duplicate()
		_turns.shuffle()
	var side: int = _turns.pop_back()
	var best := Vector2i.ZERO
	var best_gap: float = -1.0
	for i in range(_CANDIDATES):
		var cell := _open_cell(grid, side)
		var gap: float = INF
		for other in _recent:
			gap = minf(gap, Vector2(cell - other).length())
		if gap > best_gap:
			best_gap = gap
			best = cell
	_recent.append(best)
	if _recent.size() > _RECENT:
		_recent.pop_front()
	return best


## A random cell on this side's ground that is not inside a mountain, where the
## impact would be lost.
func _open_cell(grid: GridWorld, side: int) -> Vector2i:
	var cell := Vector2i.ZERO
	for i in range(_ATTEMPTS):
		cell = GridWorld.layout.random_surface_cell()
		if not grid.is_mountain(cell) and GridWorld.layout.ground_owner(cell) == side:
			return cell
	return cell
