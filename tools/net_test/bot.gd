extends Node

## A scripted player for tests with real, separate processes (see run.py). It
## uses the session and the player controller the way the menu, the mouse and
## the keyboard do, and prints what this machine sees as "NET {json}" lines.
##
## Arguments after "--": --role=host|guest --key=ABCDE --name= --faction= --team=0..3
##   --ai=seat:difficulty:team,...  --humans=n (host: start once n people are ready)
##   --seconds=n (match time to play)  --speed=n  --seed=n  --attack-at=n
##   --drop-at=n (cut the connection; it comes back by itself)  --stay-away
##   --quit-at=n (kill the process)  --raze=side@n,... (host: that keep falls at n)
##   --rounds=n (go back to the room and play again)  --shot=path@n

var args: Dictionary = {}
var _dumped: int = -1
var _dropped: bool = false
var _acted: int = -1
var _started: float = -1.0
var _rounds_left: int = 1
var _razed: Dictionary = {}
var _team_set: bool = false
var _shot: bool = false
var _told: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for arg: String in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		args[parts[0]] = parts[1] if parts.size() > 1 else "1"
	_rounds_left = int(args.get("rounds", "1"))
	Net.player_name = args.get("name", "Bot")
	FactionManager.set_player_faction(args.get("faction", ""))
	Net.noticed.connect(func(text: String) -> void: say({"notice": text}))
	Net.phase_changed.connect(func(phase: int) -> void:
		say({"phase": Net.Phase.keys()[phase]})
		if phase == Net.Phase.OFF:
			quit_soon())
	Net.lobby_changed.connect(_on_lobby)
	if args.get("role") == "host":
		Net.host_room()
	else:
		Net.join_room(args.get("key", ""))


func say(what: Dictionary) -> void:
	what["who"] = args.get("name", "Bot")
	print("NET ", JSON.stringify(what))


func quit_soon() -> void:
	await get_tree().create_timer(0.5, true, false, true).timeout
	get_tree().quit()


func _on_lobby() -> void:
	if Net.phase != Net.Phase.LOBBY:
		return
	if Net.hosting:
		if not _team_set:
			_team_set = true
			say({"key": Net.room_key()})
			Net.choose(0, args.get("faction", ""), int(args.get("team", "0")))
		var people: int = Net.slots.filter(func(s: Dictionary) -> bool: return s.kind == "human").size()
		if people < int(args.get("humans", "1")):
			return
		for entry: String in String(args.get("ai", "")).split(",", false):
			var parts: PackedStringArray = entry.split(":")
			var seat: int = int(parts[0])
			if Net.slots[seat].kind == "empty":
				Net.set_slot(seat, "ai", int(parts[1]))
				return  # changes the lobby: comes back here
			if Net.slots[seat].kind == "ai" and Net.slots[seat].alliance != int(parts[2]):
				Net.choose(seat, "", int(parts[2]))
				return
		var problem: String = Net.start_problem()
		if problem == "":
			say({"slots": Net.slots})
			Net.start_match.call_deferred(int(args.get("seed", "7")))
		else:
			say({"waiting": problem})
	else:
		var mine: Dictionary = Net.slots[Net.my_slot]
		if mine.alliance != int(args.get("team", str(Net.my_slot))) and mine.kind == "human":
			Net.choose(Net.my_slot, args.get("faction", ""), int(args.get("team", str(Net.my_slot))))
		elif not mine.ready:
			Net.set_ready(true)


func _process(_delta: float) -> void:
	if Net.phase == Net.Phase.OVER and _started >= 0.0:
		_started = -1.0
		say({"over": MatchStats.last_summary.get("winner"), "teams": MatchStats.last_summary.get("teams", {}).keys(),
			"timeline": MatchStats.last_summary.get("timeline", []).size()})
		_after_match()
		return
	if Net.in_match() and Net.link == null and Net._overlay != null and not _told:
		# The host is gone and the notice waits for a click.
		_told = true
		say({"overlay": Net._overlay._label.text})
		Net._overlay._button.pressed.emit()
		return
	if Net.phase != Net.Phase.MATCH or not GameManager.game_active:
		return
	if _started < 0.0:
		_started = GameManager.match_time
		_dumped = -1
		_acted = -1
		Engine.time_scale = float(args.get("speed", "1"))
		say({"go": true, "side": Net.me, "setup": Net.setup.sides.map(func(s: Dictionary) -> Array:
			return [s.name, s.faction, s.alliance, s.human, s.difficulty])})
	var now: float = GameManager.match_time
	var second: int = int(now)
	if second != _acted:
		_acted = second
		_act(second)
	if second / 5 != _dumped:
		_dumped = second / 5
		_dump()
	if args.has("shot") and not _shot and now >= float(String(args.shot).get_slice("@", 1)):
		_shot = true
		get_viewport().get_texture().get_image().save_png(String(args.shot).get_slice("@", 0))
	if args.has("drop-at") and not _dropped and now >= float(args["drop-at"]):
		_dropped = true
		say({"cut": now})
		Net.link.cut()
		if args.has("stay-away"):
			Net.link._done = true
	if args.has("quit-at") and now >= float(args["quit-at"]):
		say({"killed": now})
		OS.kill(OS.get_process_id())
	for entry: String in String(args.get("raze", "")).split(",", false):
		if Net.hosting and not _razed.has(entry) and now >= float(entry.get_slice("@", 1)):
			_razed[entry] = true
			SideOrders.keep_of(get_tree(), int(entry.get_slice("@", 0)) as GameManager.Team).call("take_damage", 1000000)
	if now > float(args.get("seconds", "60")):
		_dump()
		say({"done": now})
		args["seconds"] = "1e9"
		if Net.hosting:
			await get_tree().create_timer(2.0, true, false, true).timeout
		Net.leave_room()


func _after_match() -> void:
	_rounds_left -= 1
	await get_tree().create_timer(3.0 if Net.hosting else 1.0, true, false, true).timeout
	if _rounds_left > 0:
		if Net.hosting:
			_razed.clear()
			Net.back_to_room()
	else:
		Net.leave_room()


# ─── Playing ───

func _pc() -> PlayerController:
	return get_node_or_null("/root/Main/PlayerController") as PlayerController


func _act(second: int) -> void:
	var pc: PlayerController = _pc()
	if pc == null or GameManager.Team.PLAYER in GameManager.fallen_teams:
		return
	match second:
		1:
			pc.workers.cycle_new_miners()  # new ones dig
			for _i in range(4):
				pc.workers.add_to(Unit.Job.MINE)
		2, 12, 22, 32, 52, 62, 82:
			say({"train": pc.train_unit("miner")})
		17, 27, 37, 42, 47, 57, 67, 72, 77, 87, 92, 97:
			say({"train": pc.train_unit("swordsman" if second % 2 else "archer")})
		5:
			var spot := _building_spot(pc, "tower")
			say({"build": pc.try_place_structure("tower", spot) if spot != Vector2.INF else false})
		20:
			var spot := _building_spot(pc, "lantern")
			say({"lantern": pc.try_place_structure("lantern", spot) if spot != Vector2.INF else false})
		50:
			say({"upgrade_before": EconomyManager.get_miner_level(GameManager.Team.PLAYER)})
			pc.upgrade_miner()
		55:
			say({"upgrade_after": EconomyManager.get_miner_level(GameManager.Team.PLAYER)})
	if Net.hosting and args.has("armies") and second == 6:
		_raise_armies(int(args.armies))
	if second > 60 and second % 15 == 0:
		SideOrders.give(get_tree(), {"op": "research", "do": "start", "tech": "ore_sonar"})
	if second == int(args.get("attack-at", "-1")):
		pc.set_stance("attack")


## Host: fighters for every side in a ring around the crater, all marching on
## the next side's keep. For measuring what a big battle costs.
func _raise_armies(count: int) -> void:
	var kinds: Array[String] = ["swordsman", "swordsman", "archer", "wizard", "dragon"]
	var crater: Vector2 = _pc()._grid.grid_to_world((GridWorld.layout as RoundMap).crater)
	for team in GameManager.teams:
		for i in range(count):
			var unit: Unit = preload("res://scenes/unit.tscn").instantiate()
			unit.data = UnitCard.data_for(kinds[i % kinds.size()]).duplicate(true)
			unit.data.max_hp *= int(args.get("toughness", "1"))
			unit.team = team
			unit.position = crater + GridWorld.layout.home_direction(team) * (300.0 + 12.0 * (i / 10)) \
				+ GridWorld.layout.home_direction(team).orthogonal() * 24.0 * (i % 10 - 5)
			get_node("/root/Main/Units").add_child(unit)
			unit.attack_move_to(crater)


func _building_spot(pc: PlayerController, kind: String) -> Vector2:
	var keep: Vector2i = pc._grid.world_to_grid(SideOrders.keep_of(get_tree(), GameManager.Team.PLAYER).global_position)
	for radius in range(5, 16):
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				var cell := keep + Vector2i(dx, dy)
				if maxi(absi(dx), absi(dy)) == radius and PlacementRules.error(pc._grid, GameManager.Team.PLAYER, kind, cell) == "":
					return pc._grid.grid_to_world(cell)
	return Vector2.INF


# ─── What this machine sees ───

## The host prints, for every side, what that side should be seeing; a guest
## prints what is on its screen. All in the host's numbering.
func _dump() -> void:
	var out: Dictionary = {"t": GameManager.match_time, "views": {}}
	for team in (GameManager.teams if Net.hosting else [GameManager.Team.PLAYER]):
		out.views[str(MatchSetup.local_team(team, Net.me))] = _view(team)
	if not Net.hosting:
		out["received"] = Net.link.received
		out["sent"] = Net.link.sent
	else:
		out["sent"] = Net.link.sent
		out["all_units"] = Unit.roster(get_tree()).size()
		out["tick_ms"] = Net.host_sync.frame_ms()
		out["fps"] = Engine.get_frames_per_second()
	say(out)


func _view(team: GameManager.Team) -> Dictionary:
	var grid: GridWorld = _pc()._grid
	var units: Dictionary = {}
	for unit: Unit in Unit.roster(get_tree()):
		if Net.hosting and not unit.is_seen_by(team):
			continue
		units[str(EntityIds.id_of(unit))] = [unit.data.id, MatchSetup.local_team(unit.team, Net.me), unit.hp, unit.data.max_hp,
			roundi(unit.global_position.x), roundi(unit.global_position.y), int(unit._state), int(unit.is_underground)]
	var structures: Dictionary = {}
	for group: StringName in Structure.PLACEABLE_GROUPS:
		for node: Node2D in get_tree().get_nodes_in_group(group):
			if Net.hosting and grid.fog_state_at(team, grid.world_to_grid(node.global_position)) != 2 and not GameManager.are_allied(node.team, team):
				continue
			structures[str(EntityIds.id_of(node))] = [String(group), MatchSetup.local_team(node.team, Net.me), node.get("hp"),
				node.has_method("is_built") and node.is_built()]
	# The ground in sight, as one number per kind of cell.
	var ground: Dictionary = {}
	var lit: int = 0
	for x in range(GridWorld.X_MIN, GridWorld.X_MAX + 1):
		for y in range(GridWorld.SURFACE_TOP, GridWorld.LAST_ROW + 1):
			if grid._vision_maps[team][x - GridWorld.X_MIN][y - GridWorld.SURFACE_TOP]:
				lit += 1
				var cell: GridWorld.Cell = grid.get_cell(Vector2i(x, y))
				var type: String = str(cell.type) if cell != null else "-"
				ground[type] = ground.get(type, 0) + 1
	var keeps: Dictionary = {}
	for keep: Node2D in get_tree().get_nodes_in_group("buildings"):
		keeps[str(MatchSetup.local_team(int(keep.get("team")), Net.me))] = keep.get("_hp")
	return {"units": units, "structures": structures, "lit": lit, "ground": ground, "keeps": keeps,
		"weather": [WeatherManager.is_snowstorm_active(), WeatherManager.is_volcano_active(), grid.is_lava_active()],
		"trees": grid.forest.trees.size(), "coin": EconomyManager.get_coin(team), "timber": EconomyManager.get_timber(team),
		"pop": EconomyManager.get_population(team), "queue": SideOrders.keep_of(get_tree(), team).call("get_queue").size() \
			if SideOrders.keep_of(get_tree(), team) != null else -1,
		"mined": EconomyManager.get_coin_mined(team), "smarts": GameManager.get_ai_smarts(team),
		"ai": GameManager.is_ai_team(team)}
