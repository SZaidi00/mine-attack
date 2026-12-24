class_name AIController
extends Node

const _Constants = preload("res://scripts/autoload/constants.gd")

const AIEconomy = preload("res://scripts/controllers/ai_economy.gd")
const AIMining = preload("res://scripts/controllers/ai_mining.gd")
const AILumber = preload("res://scripts/controllers/ai_lumber.gd")
const AICombat = preload("res://scripts/controllers/ai_combat.gd")
const AISmartBehaviors = preload("res://scripts/controllers/ai_smart_behaviors.gd")
const AIAwareness = preload("res://scripts/controllers/ai_awareness.gd")
const AICrawlers = preload("res://scripts/controllers/ai_crawlers.gd")
const AIDifficultySmoothing = preload("res://scripts/controllers/ai_difficulty_smoothing.gd")

## Target army composition — the economy tick trains whichever type is
## furthest below its share, so the AI fields a mixed force (tanky frontline,
## ranged support, a few dragons) instead of a stream of swordsmen.
const _ARMY_MIX: Dictionary = { "swordsman": 0.4, "archer": 0.3, "wizard": 0.2, "dragon": 0.1 }

@export var team: GameManager.Team = GameManager.Team.ENEMY

var _economy_tick: float = 0.0
# True while a deferred _run_economy is queued, so rapid economy signals
# (deposits, upgrades) collapse into one tick instead of stacking up.
var _economy_tick_queued: bool = false
var _mining_tick: float = 0.0
var _mining_interval: float = 1.0
var _attack_tick: float = 0.0
var _aggression_tick: float = 0.0
## Defense and launch checks look at every unit; ten times a second is as good
## as every frame.
const _REFLEX_INTERVAL: float = 0.1
var _aggression_interval: float = _Constants.ENEMY_AGGRESSION_INTERVAL
# Smart-behavior ticks (gated by the difficulty "smarts" tier).
var _tactics_tick: float = 0.0
var _harass_tick: float = 0.0
# Player fighter count at the previous aggression sample; a sharp drop opens
# a counter-attack window (smarts >= 2).
var _last_player_fighters: int = -1
# Bait-and-switch (smarts >= 2): a lone miner sent strolling toward the enemy
# base; the trap springs when enemy fighters come out to swat it.
var _bait_tick: float = 0.0
var _bait_miner: Unit = null
# Scout memory (smarts >= 2): exponential moving average of the enemy army's
# composition shares, resampled each aggression tick. The counter-composition
# mix reads the memory instead of the live count, so production counters the
# remembered army and doesn't jitter mid-fight.
var _player_comp_memory: Dictionary = {}
# Economic lookahead (smarts >= 2): coin-mined rates (per second) for both
# teams, resampled each aggression tick from EconomyManager totals.
var _player_income_rate: float = 0.0
var _ai_income_rate: float = 0.0
var _last_player_mined: int = -1
var _last_ai_mined: int = -1

# Awareness (Revamp Phase 8): scouting, lantern placement, weather response.
var _reflex_tick: float = 0.0
var _awareness_tick: float = 0.0
# Adaptive-difficulty smoothing tick (opt-in; the module self-gates).
var _smoothing_tick: float = 0.0
# Crawler guard/defense/raiding tick (smarts tier 1+; the module self-gates).
var _crawler_tick: float = 0.0
var _scout: Unit = null
var _next_scout_time: float = _Constants.ENEMY_SCOUT_TIME
# Re-scouting (tier 2+): once the enemy faction is identified, a swordsman
# re-visits every ENEMY_RESCOUT_INTERVAL to refresh tower/army intel.
var _next_rescout_time: float = 0.0

var _aggression_level: String = "balanced"  # "defend", "balanced", "push"
# match_time of the last wave that actually marched (any launch path). The
# combat-predictor veto lapses once this grows stale (ENEMY_WAVE_DESPERATION_DELAY).
var _last_wave_launched_at: float = 0.0
# True when the last wave launched via the desperation escape — it knew the
# sim was bad and went anyway, so the wave-retreat check leaves it alone.
var _last_wave_desperate: bool = false
# Miner-raid squad (smarts >= 2): fighters ordered to camp the enemy mine
# entry. Cleared when the raid disbands or a wave sweeps the raiders up.
var _raiders: Array = []
var _raid_started_at: float = 0.0
# Post-defense counterattack (smarts >= 2): true while enemy fighters are
# inside the base defense radius; the moment the threat clears (fled or died)
# the gathered army strikes back immediately instead of waiting for the timer.
var _base_threatened: bool = false

@onready var _grid: GridWorld = get_node("/root/Main/World/GridWorld")

var _economy: AIEconomy
var _mining: AIMining
var _lumber: AILumber
var _combat: AICombat
var _smart: AISmartBehaviors
var _awareness: AIAwareness
var _crawlers: AICrawlers
var _smoothing: AIDifficultySmoothing
var _elite: AIEliteTactics
var _defense: AIBaseDefense
var _waves: AIWaveTactics
var _pickets: AIPickets
var _rival: AIRival


func _init() -> void:
	_economy = AIEconomy.new(self)
	_mining = AIMining.new(self)
	_lumber = AILumber.new(self)
	_combat = AICombat.new(self)
	_smart = AISmartBehaviors.new(self)
	_awareness = AIAwareness.new(self)
	_crawlers = AICrawlers.new(self)
	_smoothing = AIDifficultySmoothing.new(self)
	_elite = AIEliteTactics.new(self)
	_defense = AIBaseDefense.new(self)
	_waves = AIWaveTactics.new(self)
	_pickets = AIPickets.new(self)
	_rival = AIRival.new(self)


func _ready() -> void:
	# match_time accumulates through the main menu, so anchor both clocks to
	# match start: without this a player idling in the menu made the AI start
	# "desperate" (veto disabled from second 0) and sent the 1:00 scout out
	# immediately.
	_last_wave_launched_at = GameManager.match_time
	_next_scout_time = GameManager.match_time + _Constants.ENEMY_SCOUT_TIME
	_next_rescout_time = GameManager.match_time + AIEliteTactics.rescout_interval(team)
	# Pre-queued upgrades: re-run the economy the moment money lands or a
	# miner level completes instead of waiting out the decision tick.
	EconomyManager.coin_changed.connect(_on_economy_signal)
	EconomyManager.miner_level_changed.connect(_on_economy_signal)
	# Phase 8 weather/terrain response: same warnings the player gets.
	WeatherManager.weather_warning_started.connect(_awareness._on_snowstorm_warning)
	WeatherManager.snowstorm_ended.connect(_awareness._on_snowstorm_ended)
	WeatherManager.volcano_warning_started.connect(_awareness._on_volcano_warning)
	WeatherManager.volcano_ended.connect(_awareness._on_volcano_ended)
	# Weather offense: strike while the enemy is weakened (storm blindness,
	# post-eruption scatter).
	WeatherManager.snowstorm_started.connect(_awareness._on_snowstorm_started_offense)
	WeatherManager.snowstorm_ended.connect(_awareness._on_snowstorm_ended_offense)
	WeatherManager.volcano_ended.connect(_awareness._on_volcano_ended_offense)
	_grid.lava_warning_started.connect(_awareness._on_lava_warning)
	_grid.lava_receded.connect(_awareness._on_lava_receded)


## Deferred economy re-tick: miner_level_changed fires from inside
## _run_economy itself (re-entrancy), and the queue shouldn't mutate mid-emit.
## The flag collapses repeat signals into one queued tick, and the tree check
## keeps a tick queued before a scene switch from running on a torn-down scene.
func _on_economy_signal(signal_team: int) -> void:
	if signal_team != team:
		return
	if GameManager.game_active and not _economy_tick_queued:
		_economy_tick_queued = true
		call_deferred("_run_economy")


func _process(delta: float) -> void:
	if not GameManager.game_active:
		return

	_economy_tick += delta
	# Upgrade speed scales the decision rate (higher difficulty = faster ticks).
	var economy_interval: float = _Constants.ENEMY_DECISION_INTERVAL / maxf(0.05, GameManager.get_ai_upgrade_speed(team))
	if _economy_tick >= economy_interval:
		_economy_tick = 0.0
		_economy._run_economy()

	_mining_tick += delta
	if _mining_tick >= _mining_interval:
		_mining_tick = 0.0
		_lumber._run_lumber()
		_mining._run_mining()

	# Endless mode grace period: economy and mining only — no waves, raids,
	# scouting, harassment or aggression marches; the base still defends.
	if GameManager.endless_grace_active:
		_combat._defend_building()
		return

	_attack_tick += delta
	# Wave tick scales with the difficulty attack tempo (higher difficulty
	# checks for a launch more often).
	var wave_interval: float = _Constants.ENEMY_ATTACK_WAVE_INTERVAL * GameManager.get_ai_wave_multiplier(team)
	if _attack_tick >= wave_interval:
		_attack_tick = 0.0
		_combat._run_attack_wave()

	_aggression_tick += delta
	if _aggression_tick >= _aggression_interval:
		_aggression_tick = 0.0
		_smart._update_aggression_level()

	_awareness_tick += delta
	if _awareness_tick >= 1.0:
		_rival.run()
		_awareness._run_awareness(_awareness_tick)
		_awareness_tick = 0.0

	_smoothing_tick += delta
	if _smoothing_tick >= _Constants.SMOOTHING_EVAL_INTERVAL:
		_smoothing_tick = 0.0
		_smoothing._run_smoothing()

	_crawler_tick += delta
	if _crawler_tick >= 1.0:
		_crawlers._run_crawlers()
		_crawler_tick = 0.0

	var smarts: int = GameManager.get_ai_smarts(team)
	if smarts >= 1:
		_tactics_tick += delta
		if _tactics_tick >= 1.0:
			_tactics_tick = 0.0
			_smart._retreat_wounded()
			_smart._run_focus_fire()
			# Tier-2 behaviors gate themselves; they run on the fast tactics
			# tick (not the 20s harass tick) so raids and waves react in time.
			_smart._retreat_losing_wave()
			_smart._check_defense_counterattack()
			_smart._manage_raid()
			_elite.stream_reinforcements()
			_waves.run()
			_pickets.run()
	if smarts >= 2:
		_harass_tick += delta
		if _harass_tick >= AIEliteTactics.harass_interval(team):
			_harass_tick = 0.0
			_smart._run_harassment()
		_bait_tick += delta
		if _bait_tick >= _Constants.ENEMY_BAIT_INTERVAL:
			_bait_tick = 0.0
			_smart._run_bait()

	_reflex_tick += delta
	if _reflex_tick >= _REFLEX_INTERVAL:
		_reflex_tick = 0.0
		_combat._defend_building()
		_smart._apply_aggression_behavior()


# -----------------------------------------------------------------------------
# Thin wrappers — the public API is preserved by delegating to the helpers.
# -----------------------------------------------------------------------------

func _run_economy() -> void:
	_economy_tick_queued = false
	if not is_inside_tree():
		# Deferred tick landed after a scene switch tore the match down.
		return
	_economy._run_economy()


func _pick_fighter_to_train(budget: int) -> String:
	return _economy._pick_fighter_to_train(budget)


func _effective_army_mix() -> Dictionary:
	return _economy._effective_army_mix()


func _pick_research(_building: Node2D) -> String:
	return _economy._pick_research()


func _research_open(tech_id: String) -> bool:
	return _economy._research_open(tech_id)


func _cull_miners(n: int) -> void:
	_economy._cull_miners(n)


func _count_miners() -> int:
	return _economy._count_miners()


func _run_mining() -> void:
	_mining._run_mining()


func _find_best_ore(unit: Unit) -> Vector2i:
	return _mining._find_best_ore(unit)


func _is_busy(unit: Unit) -> bool:
	return _mining._is_busy(unit)


func _run_attack_wave() -> void:
	_combat._run_attack_wave()


func _launch_wave_if_ready(threshold_override: int = -1) -> void:
	_combat._launch_wave_if_ready(threshold_override)


func _wave_threshold(target: Node2D) -> int:
	return _combat._wave_threshold(target)


func _defend_building() -> void:
	_combat._defend_building()


func _attempt_wall_breach() -> void:
	_combat._attempt_wall_breach()


func _nearest_enemy_unit(pos: Vector2, max_dist: float) -> Unit:
	return _combat._nearest_enemy_unit(pos, max_dist)


func _get_building() -> Node2D:
	return _combat._get_building()


func _get_enemy_building() -> Node2D:
	return _combat._get_enemy_building()


func team_name() -> String:
	return _combat.team_name()


func _retreat_wounded() -> void:
	_smart._retreat_wounded()


func _is_wounded(unit: Unit, building: Node2D) -> bool:
	return _smart._is_wounded(unit, building)


func _run_focus_fire() -> void:
	_smart._run_focus_fire()


func _update_aggression_level() -> void:
	_smart._update_aggression_level()


func _sample_player_composition() -> void:
	_smart._sample_player_composition()


func _apply_aggression_behavior() -> void:
	_smart._apply_aggression_behavior()


func _run_harassment() -> void:
	_smart._run_harassment()


func _manage_raid() -> void:
	_smart._manage_raid()


func _retreat_losing_wave() -> void:
	_smart._retreat_losing_wave()


func _check_defense_counterattack() -> void:
	_smart._check_defense_counterattack()


func _run_bait() -> void:
	_smart._run_bait()


func _run_awareness(delta: float = 1.0) -> void:
	_awareness._run_awareness(delta)


func _run_crawlers() -> void:
	_crawlers._run_crawlers()


func _run_scouting() -> void:
	_awareness._run_scouting()


func _run_lantern_placement() -> bool:
	return _awareness._run_lantern_placement()


func _run_tower_placement() -> bool:
	return _awareness._run_tower_placement()


func _simulate_combat(duration: float = -1.0) -> float:
	return _smart._simulate_combat(duration)


func _sim_focus_step(attackers: Array, defenders: Array) -> void:
	_smart._sim_focus_step(attackers, defenders)


func _sim_apply_damage(defenders: Array, pool: float, include_air: bool) -> void:
	_smart._sim_apply_damage(defenders, pool, include_air)


func _sim_army_hp(army: Array) -> float:
	return _smart._sim_army_hp(army)
