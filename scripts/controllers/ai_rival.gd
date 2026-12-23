class_name AIRival
extends RefCounted

## Whom a commander fights when there is more than one enemy. Every rule that
## asks for "the enemy" (GameManager.rival_of) gets this side's choice: waves,
## raids, scouts, army comparisons. Nearby enemies of any side are still fought.
##
## Prefers, in this order of weight: the rival that looked strongest (nobody
## may run away with the match), a keep that is nearly down, and whoever hurt us
## last. Of two alike it takes the nearer one. Leaves a rival alone while another
## one is at its gates. It only knows
## what its own units have seen. A choice stands for RIVAL_COMMIT_SEC, and until
## the wave that is out has come to its end.

const _Constants = preload("res://scripts/autoload/constants.gd")

var ai: AIController
var _chosen_at: float = -INF
## Rival -> fighters seen at once, fading while nobody looks.
var _strength: Dictionary = {}


func _init(a: AIController) -> void:
	ai = a


## 1s tick.
func run() -> void:
	var rivals: Array[GameManager.Team] = GameManager.enemies_of(ai.team)
	if GameManager.teams.size() < 3 or rivals.is_empty():
		return
	_watch(rivals)
	var current: GameManager.Team = GameManager.rival_of(ai.team)
	if _chosen_at == -INF:
		_choose(_neighbor(rivals))
		return
	if GameManager.match_time - _chosen_at < _Constants.RIVAL_COMMIT_SEC or not ai._waves.members.is_empty():
		return
	var best: GameManager.Team = current
	var best_score: float = score(current) + _Constants.RIVAL_SWITCH_MARGIN
	for rival in rivals:
		if rival != current and score(rival) > best_score:
			best_score = score(rival)
			best = rival
	if best != current:
		_choose(best)


func score(rival: GameManager.Team) -> float:
	var share: float = _share(_strength, rival)
	var worth: float = share * _Constants.RIVAL_WEIGHT_STRENGTH
	worth += _share(AIBeliefSystem.grudges(ai.team), rival) * _Constants.RIVAL_WEIGHT_REVENGE
	var keep: Node2D = _keep(rival)
	if keep != null and ai._grid.is_remembered_by(ai.team, keep.global_position):
		worth += (1.0 - float(keep.get("_hp")) / float(keep.get("max_hp"))) * _Constants.RIVAL_WEIGHT_WEAK_KEEP
	worth -= (_march(rival) - 1.0) * _Constants.RIVAL_WEIGHT_FAR
	if share * GameManager.enemies_of(ai.team).size() < _Constants.RIVAL_LEADER_LEAD:
		worth -= _besieged(rival) * _Constants.RIVAL_WEIGHT_DOGPILE
	return worth


## Before anything is known the sides go around in a ring, so that every side
## starts out with exactly one attacker. Which way round depends on the map.
func _neighbor(rivals: Array[GameManager.Team]) -> GameManager.Team:
	var sides: int = GameManager.teams.size()
	var step: int = 1 if GameManager.map_seed % 2 == 0 else sides - 1
	var next: int = (ai.team + step) % sides
	return next as GameManager.Team if next in rivals else rivals[0]


func _choose(rival: GameManager.Team) -> void:
	_chosen_at = GameManager.match_time
	if GameManager.rival_of(ai.team) == rival:
		return
	GameManager.set_rival(ai.team, rival)
	# Army and income of the old rival say nothing about the new one.
	ai._last_player_fighters = -1
	ai._last_player_mined = -1
	ai._last_ai_mined = -1
	DebugLog.log_command("AIController", "rival", "%s turns on %s" % [
		GameManager.team_key(ai.team), GameManager.team_key(rival)])


func _watch(rivals: Array[GameManager.Team]) -> void:
	for rival in rivals:
		var seen: float = AIBeliefSystem.believed_fighters(ai.team, rival).size()
		_strength[rival] = maxf(seen, _strength.get(rival, 0.0) * _Constants.RIVAL_STRENGTH_FADE)


## This rival's part of a total over all rivals; even when nothing is known.
func _share(amounts: Dictionary, rival: GameManager.Team) -> float:
	var total: float = 0.0
	for other in GameManager.enemies_of(ai.team):
		total += amounts.get(other, 0.0)
	return amounts.get(rival, 0.0) / total if total > 0.0 else 1.0 / GameManager.enemies_of(ai.team).size()


## The way to this rival's keep, next to the way to the nearest one's. Rounded:
## keeps that count as equally far are a cell or so apart.
func _march(rival: GameManager.Team) -> float:
	var layout: MapDefinition = GridWorld.layout
	var home := Vector2(layout.keep_cell(ai.team))
	var nearest: float = INF
	for other in GameManager.enemies_of(ai.team):
		nearest = minf(nearest, home.distance_to(layout.keep_cell(other)))
	return snappedf(home.distance_to(layout.keep_cell(rival)) / nearest, 0.1)


## How much of the other rivals' known armies stands nearer to this rival's keep
## than to its own, 0..1.
func _besieged(rival: GameManager.Team) -> float:
	var here: Node2D = _keep(rival)
	var near: int = 0
	var known: int = 0
	for other in GameManager.enemies_of(ai.team):
		var home: Node2D = _keep(other)
		if other == rival or here == null or home == null:
			continue
		for belief: AIBeliefSystem.UnitBelief in AIBeliefSystem.believed_fighters(ai.team, other):
			known += 1
			var at: Vector2 = belief.last_seen_position
			if at.distance_squared_to(here.global_position) < at.distance_squared_to(home.global_position):
				near += 1
	return float(near) / known if known >= _Constants.RIVAL_SIEGE_MIN_UNITS else 0.0


func _keep(team: GameManager.Team) -> Node2D:
	for keep in ai.get_tree().get_nodes_in_group("buildings"):
		if keep.get("team") == team:
			return keep
	return null
