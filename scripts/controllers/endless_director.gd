class_name EndlessDirector
extends Node

## Endless mode (main-menu pick, GameManager.endless_mode). The player gets a
## quiet grace period (Constants.ENDLESS_GRACE_SEC): the AI keeps its economy
## but launches no waves, raids, scouts or harassment, and random weather and
## terrain events are held. Then the enemy base becomes an endless spawner:
## escalating waves (more units, tougher mixes, stat scaling) march on the
## player's base at a shrinking interval. The enemy base can't fall, so the
## match ends when the player's base does; GameManager.endless_survived holds
## the time survived past the grace period and the best run per difficulty is
## persisted through SettingsManager.
##
## main.gd adds this node as Main/EndlessDirector when the mode is on.

const _Constants = preload("res://scripts/autoload/constants.gd")
const UNIT_DIR := "res://scripts/resources/units/%s.tres"
const RAIDER_GROUP := &"endless_raiders"

signal grace_ended
signal wave_spawned(wave: int, count: int)

var _start_time: float = 0.0
var _next_wave_at: float = INF
var _held_weather: bool = false
var _prev_weather: bool = true
var _prev_volcano: bool = true
var _prev_terrain: bool = true
var _unit_data: Dictionary = {}
var best_recorded: bool = false
# Filled on game over for the HUD: the best before this run, and whether this
# run beat it.
var previous_best: float = 0.0
var new_best: bool = false


func _ready() -> void:
	_start_time = GameManager.match_time
	GameManager.endless_grace_active = true
	GameManager.endless_wave = 0
	GameManager.endless_survived = 0.0
	var enemy_building := _enemy_building()
	if enemy_building != null:
		enemy_building.set("invulnerable", true)
	_hold_events(true)
	GameManager.game_over.connect(_on_game_over)


func _exit_tree() -> void:
	_hold_events(false)
	GameManager.endless_grace_active = false


## Seconds of grace left (0 once the horde has started).
func grace_left() -> float:
	if not GameManager.endless_grace_active:
		return 0.0
	return maxf(0.0, _Constants.ENDLESS_GRACE_SEC - (GameManager.match_time - _start_time))


func _process(_delta: float) -> void:
	if not GameManager.game_active:
		return
	var elapsed: float = GameManager.match_time - _start_time
	if GameManager.endless_grace_active:
		if elapsed >= _Constants.ENDLESS_GRACE_SEC:
			end_grace()
		return
	GameManager.endless_survived = maxf(0.0, elapsed - _Constants.ENDLESS_GRACE_SEC)
	if GameManager.match_time >= _next_wave_at:
		spawn_wave()


## Ends the grace period now (also the test/debug skip).
func end_grace() -> void:
	if not GameManager.endless_grace_active:
		return
	GameManager.endless_grace_active = false
	# Re-anchor so survival counts from this moment even if the grace was
	# skipped early.
	_start_time = GameManager.match_time - _Constants.ENDLESS_GRACE_SEC
	_hold_events(false)
	_next_wave_at = GameManager.match_time + _Constants.ENDLESS_FIRST_WAVE_DELAY
	AudioManager.play("alarm", Vector2.ZERO, 0.0)
	var hud := get_tree().get_first_node_in_group("hud")
	if hud != null and hud.has_method("show_toast"):
		hud.call("show_toast", "The horde is coming", "ENDLESS")
	grace_ended.emit()


## Interval before the wave after `wave`.
static func wave_interval(wave: int) -> float:
	return maxf(_Constants.ENDLESS_WAVE_INTERVAL_MIN,
		_Constants.ENDLESS_WAVE_INTERVAL - wave * _Constants.ENDLESS_WAVE_INTERVAL_STEP)


## Unit count for a wave.
static func wave_size(wave: int) -> int:
	return mini(_Constants.ENDLESS_WAVE_MAX,
		_Constants.ENDLESS_WAVE_BASE + int(floor(wave * _Constants.ENDLESS_WAVE_GROWTH)))


## Unit kinds for a wave: swordsmen first, archers from wave 2, wizards from
## wave 4, the raiders' signature unit from wave 5, dragons from wave 7 (every
## 4th slot of the mix rotates through).
static func wave_composition(wave: int, signature: String = "") -> Array[String]:
	var kinds: Array[String] = []
	var n := wave_size(wave)
	for i in range(n):
		var kind := "swordsman"
		if wave >= 5 and signature != "" and i % 8 == 6:
			kind = signature
		elif wave >= 7 and i % 6 == 5:
			kind = "dragon"
		elif wave >= 4 and i % 4 == 3:
			kind = "wizard"
		elif wave >= 2 and i % 3 == 1:
			kind = "archer"
		kinds.append(kind)
	return kinds


func live_raiders() -> int:
	var n := 0
	for u in get_tree().get_nodes_in_group(RAIDER_GROUP):
		if is_instance_valid(u) and u._state != Unit.State.DEAD:
			n += 1
	return n


## Spawns the next wave at the enemy base and sends it at the player's base.
func spawn_wave() -> int:
	GameManager.endless_wave += 1
	var wave: int = GameManager.endless_wave
	_next_wave_at = GameManager.match_time + wave_interval(wave)
	var enemy_building := _enemy_building()
	var target := _player_building()
	var units_root := get_node_or_null("/root/Main/Units")
	if enemy_building == null or target == null or units_root == null:
		return 0
	var room: int = maxi(0, _Constants.ENDLESS_MAX_LIVE - live_raiders())
	var kinds := wave_composition(wave, FactionManager.get_signature_unit(GameManager.Team.ENEMY))
	var stat_mult: float = 1.0 + wave * _Constants.ENDLESS_STAT_SCALE_PER_WAVE
	var spawned := 0
	var unit_scene: PackedScene = enemy_building.get("unit_scene")
	if unit_scene == null:
		unit_scene = load("res://scenes/unit.tscn")
	var origin: Vector2 = enemy_building.call("_spawn_position")
	for i in range(mini(room, kinds.size())):
		var data: UnitData = _data_for(kinds[i]).duplicate(true)
		data.max_hp = int(round(data.max_hp * stat_mult))
		data.damage_per_hit = data.damage_per_hit * stat_mult
		var unit: Unit = unit_scene.instantiate()
		unit.set("data", data)
		unit.set("team", GameManager.Team.ENEMY)
		# Fan the wave out over the surface band so it doesn't spawn stacked.
		var row: int = i % 4
		var col: int = i / 4
		unit.position = origin + Vector2(-col * 18.0, -row * GridWorld.CELL_SIZE * 0.8)
		unit.add_to_group(RAIDER_GROUP)
		units_root.add_child(unit)
		unit.attack_building(target)
		spawned += 1
	DebugLog.log_command("EndlessDirector", "spawn_wave", "wave=%d count=%d" % [wave, spawned])
	wave_spawned.emit(wave, spawned)
	return spawned


func _data_for(kind: String) -> UnitData:
	if not _unit_data.has(kind):
		_unit_data[kind] = load(UNIT_DIR % kind)
	return _unit_data[kind]


func _hold_events(hold: bool) -> void:
	if hold == _held_weather:
		return
	_held_weather = hold
	var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
	if hold:
		_prev_weather = WeatherManager.events_enabled
		_prev_volcano = WeatherManager.volcano_events_enabled
		WeatherManager.set_weather_events_enabled(false)
		WeatherManager.set_volcano_events_enabled(false)
		if grid != null:
			_prev_terrain = grid._events.events_enabled
			grid.set_dynamic_events_enabled(false)
	else:
		WeatherManager.set_weather_events_enabled(_prev_weather)
		WeatherManager.set_volcano_events_enabled(_prev_volcano)
		if grid != null:
			grid.set_dynamic_events_enabled(_prev_terrain)


func _on_game_over(_winner: GameManager.Team) -> void:
	if best_recorded:
		return
	best_recorded = true
	var key := str(GameManager.difficulty)
	var best: float = SettingsManager.get_endless_best(key)
	previous_best = best
	new_best = GameManager.endless_survived > best
	if new_best:
		SettingsManager.set_endless_best(key, GameManager.endless_survived, GameManager.endless_wave)


func _enemy_building() -> Node2D:
	return get_node_or_null("/root/Main/World/EnemyBuilding") as Node2D


func _player_building() -> Node2D:
	return get_node_or_null("/root/Main/World/PlayerBuilding") as Node2D
