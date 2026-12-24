class_name WarClock
extends Node

## The first-person mode's escalation clock. Two AI commanders left alone are
## happy to mass behind their towers, so every match walks through five
## phases (Constants.FP_WAR_PHASES) that both sides share: waves get smaller
## and more frequent, the "don't march into a loss" brakes come off, income
## rises, keeps stop healing and crack faster, and in the last phase both
## keeps crumble on their own. Whoever fought better until then outlasts the
## other, and no match can run forever.
##
## The current level lives in GameManager.war_level; the AI helpers and
## building.gd read it from there and treat level 0 as "no war clock".

signal phase_changed(level: int)

const LAST_LEVEL: int = 4

var _start_time: float = 0.0
var _decay_accum: Dictionary = {}
var _chest_accum: float = 0.0
var _edge_accum: float = 0.0


func _ready() -> void:
	_start_time = GameManager.match_time
	GameManager.war_level = 0


func _exit_tree() -> void:
	GameManager.war_level = 0


func elapsed() -> float:
	return GameManager.match_time - _start_time


## The war level for a match second.
static func level_at(seconds: float) -> int:
	var level: int = 0
	for i in range(Constants.FP_WAR_PHASES.size()):
		if seconds >= float(Constants.FP_WAR_PHASES[i].at):
			level = i
	return level


static func phase_name(level: int) -> String:
	return str(Constants.FP_WAR_PHASES[clampi(level, 0, LAST_LEVEL)].name)


static func phase_blurb(level: int) -> String:
	return str(Constants.FP_WAR_PHASES[clampi(level, 0, LAST_LEVEL)].blurb)


## Seconds until the next phase (0 in the last one).
func time_to_next() -> float:
	if GameManager.war_level >= LAST_LEVEL:
		return 0.0
	return maxf(0.0, float(Constants.FP_WAR_PHASES[GameManager.war_level + 1].at) - elapsed())


## Share of max HP both keeps lose per second, `seconds` into the last stand.
static func decay_rate(seconds: float) -> float:
	return Constants.FP_LAST_STAND_DECAY + Constants.FP_LAST_STAND_DECAY_GROWTH * floorf(maxf(0.0, seconds) / 60.0)


func _process(delta: float) -> void:
	if not GameManager.game_active:
		return
	# Restart reloads the scene first and zeroes match_time a frame later.
	if GameManager.match_time < _start_time:
		_start_time = GameManager.match_time
	var level: int = level_at(elapsed())
	if level != GameManager.war_level:
		GameManager.war_level = level
		DebugLog.log_command("WarClock", "phase", phase_name(level))
		phase_changed.emit(level)
	_pay_war_chests(delta)
	if level >= LAST_LEVEL:
		_crumble(delta)


## Every commander draws the same stipend (the enemies' difficulty edge applies
## on top), in whole coins once a second.
func _pay_war_chests(delta: float) -> void:
	_chest_accum += delta
	if _chest_accum < 1.0:
		return
	_chest_accum -= 1.0
	var pay: float = float(Constants.FP_WAR_CHEST_PER_SEC[GameManager.war_level])
	EconomyManager.add_coin(GameManager.Team.PLAYER, roundi(pay))
	_edge_accum += pay * float(Constants.FP_ENEMY_INCOME_EDGE[GameManager.difficulty])
	for enemy in GameManager.enemies_of(GameManager.Team.PLAYER):
		EconomyManager.add_coin(enemy, int(_edge_accum))
	_edge_accum -= int(_edge_accum)


## Last stand: wear both keeps down together. The weaker keep is always
## processed first, so an equal decay can never flip who was ahead.
func _crumble(delta: float) -> void:
	var rate: float = decay_rate(elapsed() - float(Constants.FP_WAR_PHASES[LAST_LEVEL].at))
	var keeps: Array = get_tree().get_nodes_in_group("buildings")
	keeps.sort_custom(func(a: Node, b: Node) -> bool: return _hp_share(a) < _hp_share(b))
	for keep in keeps:
		if not GameManager.game_active:
			return
		var id: int = keep.get_instance_id()
		var pending: float = float(_decay_accum.get(id, 0.0)) + rate * float(keep.get("max_hp")) * delta
		var whole: int = int(pending)
		_decay_accum[id] = pending - whole
		if whole > 0:
			keep.call("crumble", whole)


static func _hp_share(keep: Node) -> float:
	return float(keep.get("_hp")) / maxf(1.0, float(keep.get("max_hp")))
