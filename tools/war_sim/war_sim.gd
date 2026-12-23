extends Node
## Headless AI-vs-AI match runner for first-person mode. Plays full matches
## of the two commanders with nobody at the controls and prints one JSON line
## per match ("WARSIM {...}"), so pacing and balance are measured, not guessed.
##
##   godot --headless --path . --fixed-fps 30 res://tools/war_sim/war_sim.tscn -- \
##       --seeds 1,2,3 --difficulty 1 --cap 1800
##
##   --seeds <a,b,c>     one match per map seed (factions/openers roll from it)
##   --difficulty <0-4>  GameManager.Difficulty (default 1 = NORMAL)
##   --cap <sec>         give up after this many match seconds ("timeout": true)
##   --player            a scripted player (PlayerBot) takes part
##   --miner-only        that player never leaves the mine (income measurement)
##   --no-clock          freeze the war clock at level 0 (the "before" picture)
##
## tools/war_sim/run.sh spreads seeds over several processes.

var _seeds: Array[int] = []
var _difficulty: int = 1
var _cap: float = 1800.0
var _clock: bool = true
var _player: bool = false
var _miner_only: bool = false
var _bot: PlayerBot = null
var _main: Node = null
var _seed: int = 0
var _began: int = 0
var _t0: float = 0.0
var _peak: Array[int] = [0, 0]
var _phase_hp: Dictionary = {}
var _finishing: bool = false


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--seeds":
				i += 1
				for part in args[i].split(",", false):
					_seeds.append(part.to_int())
			"--difficulty":
				i += 1
				_difficulty = args[i].to_int()
			"--cap":
				i += 1
				_cap = args[i].to_float()
			"--player":
				_player = true
			"--miner-only":
				_player = true
				_miner_only = true
			"--no-clock":
				_clock = false
		i += 1
	GameManager.game_over.connect(_on_game_over)
	_next.call_deferred()


func _next() -> void:
	if _seeds.is_empty():
		get_tree().quit()
		return
	_seed = _seeds.pop_front()
	seed(_seed)
	_peak = [0, 0]
	_phase_hp = {}
	_finishing = false
	GameManager.set_first_person_mode(true)
	GameManager.set_endless_mode(false)
	GameManager.set_difficulty(_difficulty as GameManager.Difficulty)
	GameManager.set_adaptive_difficulty(false)
	GameManager.set_world_profile_request("wide")
	GameManager.set_random_layout_request(true)
	GameManager.set_map_seed(_seed)
	FactionManager.set_player_faction(["arcane", "brute", "industrial"][randi() % 3])
	FactionManager.pick_random_enemy_faction()
	GameManager.reset()
	FactionManager.reset()
	EconomyManager.reset()
	ResearchManager.reset()
	WeatherManager.reset()
	AIBeliefSystem.reset()
	GameManager.roll_ai_opener()
	_main = load("res://scenes/main.tscn").instantiate()
	_main.set("visible", false)  # nothing to draw for
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_t0 = GameManager.match_time
	_began = Time.get_ticks_msec()
	var director := _main.get_node("FirstPersonDirector")
	if _player:
		_bot = PlayerBot.new()
		_bot.setup(director)
		_bot.fights = not _miner_only
		_main.add_child(_bot)
	else:
		director.call("bench_avatar")
	if not _clock:
		director.get_node("WarClock").set_process(false)


func _process(_delta: float) -> void:
	if _main == null or _finishing:
		return
	# No 3D shell drains the fog-change feed here; keep it empty.
	var grid: GridWorld = _main.get_node("World/GridWorld")
	grid.consume_player_fog_changes()
	if Engine.get_process_frames() % 30 == 0:
		for t in [0, 1]:
			_peak[t] = maxi(_peak[t], _fighters(t))
		if not _phase_hp.has(GameManager.war_level):
			_phase_hp[GameManager.war_level] = [_hp(0), _hp(1)]
	if GameManager.match_time - _t0 >= _cap:
		_finish("none", true)


func _on_game_over(winner: GameManager.Team) -> void:
	_finish("friendly" if winner == GameManager.Team.PLAYER else "enemy", false)


func _finish(winner: String, timeout: bool) -> void:
	if _finishing:
		return
	_finishing = true
	var career: Dictionary = {}
	if _player:
		var d: FirstPersonDirector = _main.get_node("FirstPersonDirector")
		career = { "earned": d.earned, "mined": d.mined, "kills": d.total_kills(), "deaths": d.deaths,
			"structure": d.total_structure_damage(), "log": _bot.log_events }
	print("WARSIM ", JSON.stringify({
		"career": career,
		"seed": _seed, "winner": winner, "timeout": timeout,
		"sec": int(GameManager.match_time - _t0), "level": GameManager.war_level,
		"hp": [_hp(0), _hp(1)], "phase_hp": _phase_hp,
		"factions": [FactionManager.player_faction_id, FactionManager.enemy_faction_id],
		"openers": [GameManager.friendly_opener, GameManager.ai_opener],
		"lost": [MatchStats.get_units_lost(0), MatchStats.get_units_lost(1)],
		"peak": _peak, "mined": [EconomyManager.get_coin_mined(0), EconomyManager.get_coin_mined(1)],
		"wall_ms": Time.get_ticks_msec() - _began,
	}))
	_teardown.call_deferred()


func _teardown() -> void:
	_main.free()
	_main = null
	_next.call_deferred()


func _hp(team: int) -> int:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.get("team") == team:
			return int(b.get("_hp"))
	return 0


func _fighters(team: int) -> int:
	var n := 0
	for u in get_tree().get_nodes_in_group("player" if team == 0 else "enemy"):
		if u.data.is_fighter:
			n += 1
	return n
