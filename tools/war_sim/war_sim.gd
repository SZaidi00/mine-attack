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
##   --factions <a:b>    pin factions, e.g. brute:arcane (friendly:enemy)
##   --openers <a:b>     pin openers, e.g. rush:turtle
##   --timeline          one sample a minute per side: crew, army, stocks
##   --round             three commanders on the round map
##   --no-clock          freeze the war clock at level 0 (the "before" picture)
##
## tools/war_sim/run.sh spreads seeds over several processes.

var _seeds: Array[int] = []
var _difficulty: int = 1
var _cap: float = 1800.0
var _clock: bool = true
var _side_count: int = 3
var _round := false
var _sides: Array[GameManager.Team] = []
## Side -> second it was knocked out.
var _out: Dictionary = {}
## Side -> [[second, rival it turned on], ...].
var _fought: Array[Array] = [[], [], []]
var _timeline: bool = false
var _samples: Array = []
var _next_sample: float = 0.0
var _states: Array[Dictionary] = [{}, {}]
var _factions: PackedStringArray = []
var _openers: PackedStringArray = []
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
## Per side: structures and signature units ever built by kind, and the match second of the first
## of each milestone.
var _built: Array[Dictionary] = [{}, {}]
var _first: Array[Dictionary] = [{}, {}]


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
			"--factions":
				i += 1
				_factions = args[i].split(":")
			"--openers":
				i += 1
				_openers = args[i].split(":")
			"--timeline":
				_timeline = true
			"--no-clock":
				_clock = false
			"--round":
				_round = true
			"--four":
				_round = true
				_side_count = 4
		i += 1
	GameManager.game_over.connect(_on_game_over)
	_next.call_deferred()


func _next() -> void:
	if _seeds.is_empty():
		get_tree().quit()
		return
	_seed = _seeds.pop_front()
	seed(_seed)
	_peak = [0, 0, 0, 0]
	_phase_hp = {}
	_built = [{}, {}, {}, {}]
	_first = [{}, {}, {}, {}]
	_out = {}
	_fought = [[], [], [], []]
	_finishing = false
	_samples = []
	_next_sample = 60.0
	_states = [{}, {}, {}, {}]
	GameManager.set_first_person_mode(true)
	GameManager.set_endless_mode(false)
	GameManager.set_difficulty(_difficulty as GameManager.Difficulty)
	GameManager.set_adaptive_difficulty(false)
	GameManager.set_world_profile_request("round" if _round else "wide", _side_count)
	_sides = GameManager.teams
	GameManager.set_random_layout_request(true)
	GameManager.set_map_seed(_seed)
	FactionManager.set_player_faction(FactionManager.FACTIONS.keys()[randi() % FactionManager.FACTIONS.size()])
	FactionManager.pick_random_enemy_faction()
	if _factions.size() == 2:
		FactionManager.set_player_faction(_factions[0])
		FactionManager.enemy_faction_id = _factions[1]
	GameManager.reset()
	FactionManager.reset()
	EconomyManager.reset()
	ResearchManager.reset()
	WeatherManager.reset()
	AIBeliefSystem.reset()
	GameManager.roll_ai_opener()
	if _openers.size() == 2:
		GameManager.friendly_opener = _openers[0]
		GameManager.ai_opener = _openers[1]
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
		for t in _sides:
			_peak[t] = maxi(_peak[t], _fighters(t))
			_track(t)
			if _timeline:
				_sample_states(t)
		if _timeline and GameManager.match_time - _t0 >= _next_sample:
			_samples.append(_sample())
			_next_sample += 60.0
		if not _phase_hp.has(GameManager.war_level):
			_phase_hp[GameManager.war_level] = _per_side(_hp)
	if GameManager.match_time - _t0 >= _cap:
		_finish("none", true)


func _track(t: int) -> void:
	var now: int = int(GameManager.match_time - _t0)
	for u in get_tree().get_nodes_in_group(GameManager.team_key(t)):
		if Constants.SIGNATURE_UNITS.has(u.data.id):
			if not _built[t].has(u.data.id):
				_built[t][u.data.id] = {}
			_built[t][u.data.id][u.get_instance_id()] = true
	for group in ["lumber_camps", "lanterns", "towers", "walls"]:
		for s in get_tree().get_nodes_in_group(group):
			if s.get("team") == t:
				if not _built[t].has(group):
					_built[t][group] = {}
					_first[t][group] = now
				_built[t][group][s.get_instance_id()] = true
	for level in [2, 3]:
		if EconomyManager.get_miner_level(t) >= level and not _first[t].has("L%d" % level):
			_first[t]["L%d" % level] = now
	for other in _sides:
		var foe: Node2D = _base(other)
		if other != t and foe != null and int(foe.get("_hp")) < int(foe.get("max_hp")) and not _first[t].has("hit_keep"):
			_first[t]["hit_keep"] = now
	if _round and not t in GameManager.fallen_teams \
			and (_fought[t].is_empty() or _fought[t][-1][1] != GameManager.rival_of(t)):
		_fought[t].append([now, GameManager.rival_of(t)])
	if t in GameManager.fallen_teams and not _out.has(t):
		_out[t] = now


## Where the miners' time goes: seconds per state since the last sample.
func _sample_states(t: int) -> void:
	for u: Unit in get_tree().get_nodes_in_group(GameManager.team_key(t)):
		if u.data.is_miner and u._state != Unit.State.DEAD:
			var key: String = Unit.State.keys()[u._state] + ("_u" if u.is_underground else "_s")
			_states[t][key] = int(_states[t].get(key, 0)) + 1


func _sample() -> Dictionary:
	var out: Dictionary = { "sec": int(GameManager.match_time - _t0), "sides": [] }
	for t in _sides:
		var units: Dictionary = {}
		for u: Unit in get_tree().get_nodes_in_group(GameManager.team_key(t)):
			if u._state != Unit.State.DEAD:
				units[u.data.unit_name] = int(units.get(u.data.unit_name, 0)) + 1
		out.sides.append({ "units": units, "gold": EconomyManager.get_coin(t), "timber": EconomyManager.get_timber(t),
			"mined": EconomyManager.get_coin_mined(t), "cut": EconomyManager.get_timber_cut(t),
			"lost": MatchStats.get_units_lost(t), "level": EconomyManager.get_miner_level(t), "time": _states[t] })
		_states[t] = {}
	return out


func _built_counts(t: int) -> Dictionary:
	var out: Dictionary = {}
	for group: String in _built[t]:
		out[group] = _built[t][group].size()
	return out


func _on_game_over(winner: GameManager.Team) -> void:
	_finish(["friendly", "enemy", "third", "fourth"][winner], false)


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
		"hp": _per_side(_hp), "phase_hp": _phase_hp,
		"factions": _per_side(func(t: int) -> String: return FactionManager.get_faction(t).faction_id),
		"openers": _per_side(func(t: int) -> String: return GameManager.openers[t]),
		"lost": _per_side(MatchStats.get_units_lost),
		"peak": _peak, "mined": _per_side(EconomyManager.get_coin_mined),
		"timber": _per_side(EconomyManager.get_timber_cut),
		"built": _per_side(_built_counts), "first": _first,
		"timeline": _samples,
		"out": _out,
		"fought": _fought if _round else [],
		"crater_left": _crater_left(),
		"slots": (GridWorld.layout as RoundMap).mine_slots if _round else [],
		"wall_ms": Time.get_ticks_msec() - _began,
	}))
	_teardown.call_deferred()


func _crater_left() -> int:
	var left: int = 0
	var grid: GridWorld = _main.get_node("World/GridWorld")
	for rock in GridWorld.layout.surface_gold():
		left += grid.get_cell(rock).coin_remaining
	return left


func _per_side(what: Callable) -> Array:
	return _sides.map(what)


func _teardown() -> void:
	_main.free()
	_main = null
	_next.call_deferred()


func _base(team: int) -> Node2D:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.get("team") == team:
			return b
	return null


func _hp(team: int) -> int:
	var base := _base(team)
	return 0 if base == null else int(base.get("_hp"))


func _fighters(team: int) -> int:
	var n := 0
	for u in get_tree().get_nodes_in_group(GameManager.team_key(team)):
		if u.data.is_fighter:
			n += 1
	return n
