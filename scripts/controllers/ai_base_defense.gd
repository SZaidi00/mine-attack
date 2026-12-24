class_name AIBaseDefense
extends RefCounted
## AI base defense with a proportional split: when enemy fighters come within
## ENEMY_DEFENSE_RADIUS of the AI's HQ, only enough of the nearest free
## fighters respond to outnumber them (ENEMY_DEFENSE_RATIO, at least
## ENEMY_DEFENSE_MIN). Everyone else keeps their job — waves keep marching,
## raiders keep camping, posts stay held. Only fighters already near home
## (ENEMY_DEFENSE_RECALL_RADIUS, own half) are ever recalled.
##
## Defenders are leashed to the base: once their target leaves
## ENEMY_DEFENSE_LEASH of the HQ (or crosses midfield) they let go, take the
## next threat if one remains, or stand down. Before this split every free
## fighter on the map was ordered to chase the nearest enemy to *itself*,
## unleashed, whenever anything — even a scouting pigeon — came near the base.

const _Constants = preload("res://scripts/autoload/constants.gd")

var ai: AIController
## Fighters currently assigned to base defense.
var defenders: Array = []


func _init(a: AIController) -> void:
	ai = a


## Per-frame entry point (AIController._process, also during the Endless grace).
func run() -> void:
	var building: Node2D = ai._combat._get_building()
	if building == null:
		return
	var threats: Array = threats_near(building)
	_release_finished(building, threats)
	if threats.is_empty():
		return
	var wanted: int = defenders_needed(threats.size())
	# Retarget committed defenders whose target went away.
	for d in defenders:
		if d._state != Unit.State.ATTACK or not threats.has(d._target_unit):
			_engage(d, threats)
	if defenders.size() >= wanted:
		return
	for candidate in _free_candidates(building):
		if defenders.size() >= wanted:
			break
		_engage(candidate, threats)


## How many defenders answer `threat_count` intruders.
static func defenders_needed(threat_count: int) -> int:
	if threat_count <= 0:
		return 0
	return maxi(_Constants.ENEMY_DEFENSE_MIN, ceili(threat_count * _Constants.ENEMY_DEFENSE_RATIO))


## Enemy combat units on the surface inside the defense radius: fighters,
## plus anything currently hitting the HQ. Scouts and passing miners are not
## threats and never pull the army.
func threats_near(building: Node2D) -> Array:
	var result: Array = []
	var r2: float = _Constants.ENEMY_DEFENSE_RADIUS * _Constants.ENEMY_DEFENSE_RADIUS
	# The first-person player is in no team group; a lone raider still counts.
	var raiders: Array = ai.get_tree().get_nodes_in_group(_other_team_name())
	for avatar in ai.get_tree().get_nodes_in_group("fp_avatar"):
		if avatar.team != ai.team:
			raiders.append(avatar)
	for u in raiders:
		if u._state == Unit.State.DEAD or u.is_underground:
			continue
		if not u.data.is_fighter and u._target_building != building:
			continue
		if u.global_position.distance_squared_to(building.global_position) <= r2:
			result.append(u)
	return result


## Which intruder a defender engages. Smarts tier 0 takes the nearest threat;
## tier 1+ scores hp_fraction * 1000 + distance so the defense focuses
## wounded enemies first, with distance as the tiebreak.
func pick_target(defender: Unit, threats: Array) -> Unit:
	var smart: bool = GameManager.get_ai_smarts() >= 1
	var best: Unit = null
	var best_score: float = INF
	for t in threats:
		var d: float = t.global_position.distance_to(defender.global_position)
		var score: float = d
		if smart:
			score += float(t.hp) / maxf(1.0, float(t.data.max_hp)) * 1000.0
		if score < best_score:
			best_score = score
			best = t
	return best


func _engage(defender: Unit, threats: Array) -> void:
	var target: Unit = pick_target(defender, threats)
	if target == null:
		return
	defender.attack_unit(target)
	if defender._target_unit != target:
		return  # rejected (e.g. a flier the defender can't hit)
	# Auto-engaged chases also respect the unit's own midfield leash.
	defender._auto_engaged = true
	if not defenders.has(defender):
		defenders.append(defender)


## Drop dead defenders and stand down any whose fight left the base.
func _release_finished(building: Node2D, threats: Array) -> void:
	var leash2: float = _Constants.ENEMY_DEFENSE_LEASH * _Constants.ENEMY_DEFENSE_LEASH
	var keep: Array = []
	for d in defenders:
		if not is_instance_valid(d) or d._state == Unit.State.DEAD:
			continue
		var target = d._target_unit
		var chasing_away: bool = target != null and is_instance_valid(target) \
				and target.global_position.distance_squared_to(building.global_position) > leash2
		if threats.is_empty() or chasing_away:
			if d._state == Unit.State.ATTACK and (chasing_away or not threats.has(target)):
				d.stop()
			continue
		keep.append(d)
	defenders = keep


## Free fighters near home, nearest to the HQ first. Busy units (sieging,
## mining, climbing) and anything on the enemy half are left alone.
func _free_candidates(building: Node2D) -> Array:
	var recall2: float = _Constants.ENEMY_DEFENSE_RECALL_RADIUS * _Constants.ENEMY_DEFENSE_RECALL_RADIUS
	var pool: Array = []
	for u in ai.get_tree().get_nodes_in_group(ai._combat.team_name()):
		if not u.data.is_fighter or u.is_underground or defenders.has(u):
			continue
		if u._state != Unit.State.IDLE and u._state != Unit.State.MOVE:
			continue
		if u._vision._is_enemy_half(u.global_position):
			continue
		if u.global_position.distance_squared_to(building.global_position) > recall2:
			continue
		pool.append(u)
	var home: Vector2 = building.global_position
	pool.sort_custom(func(a, b): return a.global_position.distance_squared_to(home) < b.global_position.distance_squared_to(home))
	return pool


func _other_team_name() -> String:
	return "player" if ai.team == GameManager.Team.ENEMY else "enemy"
