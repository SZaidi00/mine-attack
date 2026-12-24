extends Node

## Online play (autoload "Net"): the room, the lobby, and the match while it
## runs. The host's machine simulates the match and decides everything; guests
## see what their side sees (HostSync -> NetReplica) and send orders back
## (SideOrders). How and why: roadmap/multiplayer/README.md.
##
## In single player this node does nothing: phase stays OFF.

signal lobby_changed()
signal phase_changed(phase: Phase)
## Something went wrong or somebody came or went; a line for the player.
signal noticed(text: String)

enum Phase { OFF, CONNECTING, LOBBY, LOADING, MATCH, OVER }

const SEATS: int = MatchSetup.SEATS
const MENU_SCENE: String = "res://scenes/ui/main_menu.tscn"
const MATCH_SCENE: String = "res://scenes/main_3d.tscn"
const RELAY_SETTING: String = "mineattack/online/relay_url"
const MAX_NAME: int = 16
## A match starts without a guest that has not finished loading by then; the
## guest joins in whenever it is ready.
const LOADING_PATIENCE: float = 60.0
## Seconds before an AI commander takes over for somebody who dropped out.
const TAKEOVER_AFTER: float = 12.0
const MAX_ORDERS_PER_SEC: int = 60

var phase: Phase = Phase.OFF
var hosting: bool = false
## The room as the host knows it; guests get a copy. One entry per seat:
## {kind: "human"|"ai"|"empty", peer, name, faction, alliance, ready, difficulty}
var slots: Array[Dictionary] = []
## Which of the slots is this machine's.
var my_slot: int = 0
var player_name: String = ""

var link: NetLink = null
var host_sync: HostSync = null
var replica: NetReplica = null
## The running match, and this machine's side in it by the host's numbering.
var setup: Dictionary = {}
var me: int = 0

## Host, during a match: peer -> {side, loaded, away (seconds, -1 = here), ai}.
var _players: Dictionary = {}
var _loading_for: float = 0.0
var _host_loaded: bool = false
var _going: bool = false
var _held: bool = false
var _order_counts: Dictionary = {}
var _order_clock: float = 0.0
var _last_msec: int = 0
var _single_player: Dictionary = {}
var _overlay: NetOverlay = null
## Guest: a report that came before the scene was up.
var _early: Array[Dictionary] = []
var _leaving: Array[NetLink] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	player_name = str(SettingsManager._load_value("online", "name", ""))
	GameManager.game_over.connect(_on_game_over)


func in_room() -> bool:
	return phase != Phase.OFF and phase != Phase.CONNECTING


func in_match() -> bool:
	return phase == Phase.LOADING or phase == Phase.MATCH or phase == Phase.OVER


func room_key() -> String:
	return link.key if link != null else ""


# ─── Where the room server is ───

func relay_url() -> String:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--relay="):
			return arg.trim_prefix("--relay=")
	var saved: String = str(SettingsManager._load_value("online", "relay", ""))
	return saved if saved != "" else default_relay_url()


static func default_relay_url() -> String:
	return str(ProjectSettings.get_setting(RELAY_SETTING, "ws://127.0.0.1:8377"))


## "" goes back to the built-in address.
func set_relay_url(url: String) -> void:
	url = url.strip_edges()
	if url != "" and not url.contains("://"):
		url = "ws://" + url
	SettingsManager._save_value("online", "relay", "" if url == default_relay_url() else url)


func set_player_name(text: String) -> void:
	player_name = clean_name(text)
	SettingsManager._save_value("online", "name", player_name)


static func clean_name(text: Variant) -> String:
	var plain: String = text if text is String else ""
	var out: String = ""
	for letter in plain.strip_edges():
		if letter.unicode_at(0) >= 32 and not letter in "[]{}\\\"":
			out += letter
	return out.left(MAX_NAME)


# ─── Entering and leaving a room ───

func host_room() -> void:
	_open_link(true)
	link.open_room(relay_url())


func join_room(key: String) -> void:
	_open_link(false)
	key = key.strip_edges().to_upper()
	# Back into a match this machine dropped out of, if it is that room.
	var token: String = ""
	if str(SettingsManager._load_value("online", "last_key", "")) == key:
		token = str(SettingsManager._load_value("online", "last_token", ""))
	link.join_room(relay_url(), key, token)


func _open_link(as_host: bool) -> void:
	_drop_link()
	hosting = as_host
	link = NetLink.new()
	link.room_opened.connect(_on_room_opened)
	link.room_joined.connect(_on_room_joined)
	link.failed.connect(_on_failed)
	link.guest_came.connect(_on_guest_came)
	link.guest_went.connect(_on_guest_went)
	link.message.connect(_on_message)
	link.dropped.connect(_on_dropped)
	link.host_dropped.connect(_on_host_dropped)
	link.closed.connect(_on_closed)
	_set_phase(Phase.CONNECTING)


## Out of the room, whatever is going on. Ends the match for everybody when the
## host does it.
func leave_room() -> void:
	var playing: bool = in_match()
	_drop_link()
	if not hosting:
		SettingsManager._save_value("online", "last_key", "")
	slots.clear()
	_end_match_state()
	_set_phase(Phase.OFF)
	if playing:
		_to_menu()


## Says goodbye; the closed connection still needs a moment to get that out.
func _drop_link() -> void:
	if link != null:
		link.leave()
		_leaving.append(link)
		link = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and link != null:
		link.leave()


func _on_failed(reason: String) -> void:
	link = null
	_set_phase(Phase.OFF)
	noticed.emit(reason)


func _on_room_opened(_key: String, back: bool) -> void:
	if back:
		_hold(false)
		return
	my_slot = 0
	slots.clear()
	for seat in range(SEATS):
		slots.append(_empty_slot(seat))
	_seat_human(0, NetLink.HOST, player_name if player_name != "" else "Host", FactionManager.player_faction_id)
	_set_phase(Phase.LOBBY)
	lobby_changed.emit()


func _on_room_joined(key: String, _id: int, _back: bool) -> void:
	SettingsManager._save_value("online", "last_key", key)
	SettingsManager._save_value("online", "last_token", link.token)
	_say_hello()


func _say_hello() -> void:
	_to_host(NetProtocol.Message.HELLO, {"name": player_name, "faction": FactionManager.player_faction_id})


# ─── The lobby (host) ───

func _empty_slot(seat: int) -> Dictionary:
	return {"kind": "empty", "peer": 0, "name": "", "faction": "", "alliance": seat, "ready": false,
		"difficulty": int(GameManager.Difficulty.NORMAL)}


func _seat_human(seat: int, peer: int, who: String, faction: Variant) -> void:
	slots[seat] = _empty_slot(seat)
	slots[seat].merge({"kind": "human", "peer": peer, "name": _free_name(who),
		"faction": MatchSetup.known_faction(faction)}, true)


func _free_name(wanted: String) -> String:
	var taken: Array = slots.map(func(s: Dictionary) -> String: return s.name)
	if wanted == "":
		wanted = "Player"
	var out: String = wanted
	var count: int = 2
	while out in taken:
		out = "%s %d" % [wanted.left(MAX_NAME - 2), count]
		count += 1
	return out


func slot_of(peer: int) -> int:
	for seat in range(slots.size()):
		if slots[seat].kind == "human" and slots[seat].peer == peer:
			return seat
	return -1


## Host: turns a seat without a person into an AI commander or an empty one.
func set_slot(seat: int, kind: String, difficulty: int = -1) -> void:
	if not hosting or phase != Phase.LOBBY or slots[seat].kind == "human" or not kind in ["ai", "empty"]:
		return
	slots[seat].kind = kind
	slots[seat].name = ""
	if GameManager.DIFFICULTY_MODIFIERS.has(difficulty):
		slots[seat].difficulty = difficulty
	_share_lobby()


## Everybody's own choice; the host's also for the AI commanders.
func choose(seat: int, faction: String, alliance: int) -> void:
	if phase != Phase.LOBBY or seat < 0 or seat >= slots.size():
		return
	if hosting:
		if seat == my_slot or slots[seat].kind == "ai":
			_choose(seat, faction, alliance)
			_share_lobby()
	elif seat == my_slot:
		_to_host(NetProtocol.Message.CHOICE, {"faction": faction, "alliance": alliance, "ready": slots[seat].ready})


func _choose(seat: int, faction: Variant, alliance: Variant) -> void:
	slots[seat].faction = MatchSetup.known_faction(faction)
	if alliance is int and alliance >= 0 and alliance < SEATS and alliance != slots[seat].alliance:
		slots[seat].alliance = alliance
		_unready()


func set_ready(ready: bool) -> void:
	if phase == Phase.LOBBY and not hosting:
		var mine: Dictionary = slots[my_slot]
		_to_host(NetProtocol.Message.CHOICE, {"faction": mine.faction, "alliance": mine.alliance, "ready": ready})


## Host: one press for the usual line-ups. "ffa": everybody alone; "people":
## the people together against AI commanders; "pairs": two against two.
func arrange(line_up: String) -> void:
	if not hosting or phase != Phase.LOBBY:
		return
	for seat in range(SEATS):
		if line_up != "ffa" and slots[seat].kind == "empty":
			slots[seat].kind = "ai"
		match line_up:
			"ffa":
				slots[seat].alliance = seat
			"people":
				slots[seat].alliance = 0 if slots[seat].kind == "human" else 1
			"pairs":
				slots[seat].alliance = seat / 2
	_unready()
	_share_lobby()


## Whoever agreed to other teams has to agree again.
func _unready() -> void:
	for slot in slots:
		slot.ready = false


## Why the match cannot start yet ("" when it can).
func start_problem() -> String:
	var playing: Array = slots.filter(func(s: Dictionary) -> bool: return s.kind != "empty")
	if playing.size() < 2:
		return "Somebody has to play against you: wait for a player or add an AI"
	if playing.all(func(s: Dictionary) -> bool: return s.alliance == playing[0].alliance):
		return "Everybody is on the same team"
	for seat in range(slots.size()):
		if slots[seat].kind == "human" and seat != 0 and not slots[seat].ready:
			return "Waiting for %s to be ready" % slots[seat].name
	return ""


func _share_lobby() -> void:
	for slot in slots:
		if slot.kind == "human" and slot.peer != NetLink.HOST:
			_to(slot.peer, NetProtocol.Message.LOBBY, {"slots": slots, "you": slot_of(slot.peer)})
	lobby_changed.emit()


func _on_guest_came(_id: int, _back: bool) -> void:
	pass  # it says hello itself, once it can


func _on_hello(peer: int, said: Dictionary) -> void:
	if _players.has(peer):
		_send_setup(peer)
		return
	if in_match():
		link.tell_server({"t": "kick", "id": peer})
		return
	if slot_of(peer) < 0:
		# An empty seat, or else an AI makes room.
		var seat: int = -1
		for kind: String in ["empty", "ai"]:
			for i in range(1, SEATS):
				if seat < 0 and slots[i].kind == kind:
					seat = i
		if seat < 0:
			link.tell_server({"t": "kick", "id": peer})
			return
		var alliance: int = slots[seat].alliance
		_seat_human(seat, peer, clean_name(said.get("name")), said.get("faction"))
		slots[seat].alliance = alliance
		noticed.emit("%s joined" % slots[seat].name)
	_share_lobby()


func _on_choice(peer: int, said: Dictionary) -> void:
	var seat: int = slot_of(peer)
	if seat < 0 or phase != Phase.LOBBY:
		return
	_choose(seat, said.get("faction"), said.get("alliance"))
	var ready: Variant = said.get("ready")
	slots[seat].ready = ready is bool and ready
	_share_lobby()


# ─── Starting ───

## Host. Returns why not ("" when it is under way). `map_seed` -1: a new map.
func start_match(map_seed: int = -1) -> String:
	if not hosting or phase != Phase.LOBBY:
		return "Only the host can start"
	var problem: String = start_problem()
	if problem != "":
		return problem
	var sides: Array = []
	_players.clear()
	for seat in range(SEATS):
		var slot: Dictionary = slots[seat]
		if slot.kind == "empty":
			continue
		if slot.kind == "human" and slot.peer != NetLink.HOST:
			_players[slot.peer] = {"side": sides.size(), "loaded": false, "away": -1.0, "ai": false}
		sides.append({"name": slot.name if slot.kind == "human" else ai_name(slot.difficulty, sides), "faction": slot.faction,
			"alliance": slot.alliance, "human": slot.kind == "human", "difficulty": slot.difficulty})
	setup = MatchSetup.create(sides, map_seed if map_seed >= 0 else randi(), _theme())
	link.tell_server({"t": "lock", "on": true})
	for peer: int in _players:
		_send_setup(peer)
	_load_match(0)
	return ""


static func ai_name(difficulty: int, others: Array) -> String:
	var base: String = "%s AI" % String(GameManager.Difficulty.keys()[difficulty]).capitalize()
	var out: String = base
	var count: int = 2
	while others.any(func(s: Dictionary) -> bool: return s.name == out):
		out = "%s %d" % [base, count]
		count += 1
	return out


func _theme() -> String:
	var theme: String = SettingsManager.get_map_theme()
	return MapTheme3D.ids().pick_random() if theme == MapTheme3D.RANDOM_ID else theme


func _send_setup(peer: int) -> void:
	_players[peer].loaded = false
	if host_sync != null:
		host_sync.remove_viewer(peer)
	_to(peer, NetProtocol.Message.START, {"setup": setup, "you": _players[peer].side})


func _on_setup(said: Dictionary) -> void:
	var new: Variant = said.get("setup")
	var side: Variant = said.get("you")
	if not new is Dictionary or not side is int or side < 1 or not MatchSetup.is_valid(new, side):
		_on_closed("The host sent a match this game does not understand")
		return
	if replica != null and setup.get("id") == new.get("id") and phase != Phase.OVER:
		# The same match after a dropped connection: the scene still stands.
		replica.start_over()
		_hold(false)
		_report_loaded()
		return
	setup = new
	_load_match(side)


func _load_match(side: int) -> void:
	if _single_player.is_empty():
		_single_player = {"difficulty": GameManager.difficulty, "speed": GameManager.game_speed,
			"adaptive": GameManager.adaptive_difficulty, "faction": FactionManager.player_faction_id,
			"seed": GameManager.map_seed if GameManager.map_seed_locked else -1}
	_drop_match_nodes()
	me = side
	_host_loaded = false
	_going = false
	_loading_for = 0.0
	_early.clear()
	_set_phase(Phase.LOADING)
	get_tree().paused = false
	MatchSetup.apply(setup, side)
	_show_overlay("Loading the match...")
	get_tree().change_scene_to_file.call_deferred(MATCH_SCENE)


## main.gd: the simulation scene stands (every match, online or not).
func match_scene_ready() -> void:
	if phase != Phase.LOADING:
		return
	# Nothing moves until everybody is there.
	GameManager.game_active = false
	for keep: Node2D in get_tree().get_nodes_in_group("buildings"):
		EntityIds.adopt(keep, EntityIds.KEEP + MatchSetup.local_team(int(keep.get("team")), me))
	if hosting:
		host_sync = HostSync.new()
		host_sync.name = "HostSync"
		host_sync.packet.connect(func(peer: int, content: Dictionary) -> void:
			_to(peer, NetProtocol.Message.STATE, content))
		host_sync.process_mode = Node.PROCESS_MODE_DISABLED
		add_child(host_sync)
		for peer: int in _players:
			_follow_stance(_players[peer].side)
	else:
		replica = NetReplica.new()
		replica.name = "NetReplica"
		replica.me = me
		add_child(replica)
	# Let the 3D view build its first frames before saying so.
	for _frame in range(4):
		await get_tree().process_frame
	if phase != Phase.LOADING:
		return
	_show_overlay("Waiting for the other players...")
	if hosting:
		_host_loaded = true
	else:
		_report_loaded()


func _report_loaded() -> void:
	var grid := get_node_or_null("/root/Main/World/GridWorld") as GridWorld
	if grid != null:
		_to_host(NetProtocol.Message.LOADED, {"ground": _ground_hash(grid)})


var _generated_ground: int = 0

## The ground as generated, before the first report changes it.
func _ground_hash(grid: GridWorld) -> int:
	if _generated_ground == 0:
		_generated_ground = HostSync.ground_hash(HostSync.scan_ground(grid), grid.forest.trees)
	return _generated_ground


func _on_loaded(peer: int, said: Dictionary) -> void:
	if not _players.has(peer) or host_sync == null:
		return
	var player: Dictionary = _players[peer]
	player.loaded = true
	player.away = -1.0
	var theirs: Variant = said.get("ground")
	var same: bool = theirs is int and theirs == HostSync.ground_hash(host_sync._ground_start, host_sync._trees_start)
	if not same:
		push_warning("Net: guest %d generated another ground; sending it all" % peer)
	host_sync.add_viewer(peer, player.side as GameManager.Team, same)
	if player.ai:
		_hand_back(peer)
	if _going:
		_to(peer, NetProtocol.Message.GO)


func _everybody_loaded() -> bool:
	return _host_loaded and _players.values().all(func(p: Dictionary) -> bool: return p.loaded or p.away >= 0.0)


func _go() -> void:
	_going = true
	host_sync.process_mode = Node.PROCESS_MODE_ALWAYS
	for peer: int in _players:
		if _players[peer].loaded:
			_to(peer, NetProtocol.Message.GO)
	_begin()


func _begin() -> void:
	_held = false
	GameManager.game_active = true
	_hide_overlay()
	_set_phase(Phase.MATCH)


# ─── While it runs ───

func _process(_delta: float) -> void:
	# Real seconds: the game's own clock slows down for effect at the end.
	var now: int = Time.get_ticks_msec()
	var delta: float = minf((now - _last_msec) / 1000.0, 1.0)
	_last_msec = now
	for old: NetLink in _leaving.duplicate():
		old.poll(delta)
		if old.is_silent():
			_leaving.erase(old)
	if link == null:
		return
	var current: NetLink = link  # stays alive while it reports, even its own end
	current.poll(delta)
	if link == null:
		return
	_order_clock += delta
	if _order_clock >= 1.0:
		_order_clock = 0.0
		_order_counts.clear()
	if hosting and phase == Phase.LOADING:
		_loading_for += delta
		if _host_loaded and (_everybody_loaded() or _loading_for > LOADING_PATIENCE):
			_go()
	if hosting and phase == Phase.MATCH and not _held:
		for peer: int in _players:
			var player: Dictionary = _players[peer]
			if player.away >= 0.0 and not player.ai:
				player.away += delta
				if player.away >= TAKEOVER_AFTER:
					_take_over(peer)


## Guest: an order for the own side. True when it is on its way.
func send_order(order: Dictionary) -> bool:
	if phase != Phase.MATCH or _held:
		return false
	_to_host(NetProtocol.Message.ORDER, order)
	return true


func _on_order(peer: int, order: Dictionary) -> void:
	if phase != Phase.MATCH or _held or not _players.has(peer):
		return
	_order_counts[peer] = _order_counts.get(peer, 0) + 1
	if _order_counts[peer] > MAX_ORDERS_PER_SEC or not GameManager.game_active:
		return
	SideOrders.execute(get_tree(), _players[peer].side as GameManager.Team, order)


## Fighters that leave a guest's keep follow its stance, as the player's do.
func _follow_stance(side: int) -> void:
	var keep: Node2D = SideOrders.keep_of(get_tree(), side as GameManager.Team)
	if keep != null:
		keep.connect("unit_spawned", func(unit: Node2D) -> void:
			if side in GameManager.human_teams:
				SideOrders.apply_stance(unit as Unit, SideOrders.stances.get(side, "defend")))


func _on_guest_went(peer: int, left: bool) -> void:
	if in_match() and _players.has(peer):
		var player: Dictionary = _players[peer]
		player.loaded = false
		player.away = TAKEOVER_AFTER if left else 0.0
		if host_sync != null:
			host_sync.remove_viewer(peer)
		if phase != Phase.OVER:
			_tell_everybody("%s %s" % [setup.sides[player.side].name, "left the match" if left else "lost the connection"])
		return
	var seat: int = slot_of(peer)
	if seat >= 0 and phase == Phase.LOBBY:
		noticed.emit("%s left" % slots[seat].name)
		slots[seat] = _empty_slot(seat)
		_share_lobby()


## An AI commander runs the side until its player is back.
func _take_over(peer: int) -> void:
	var player: Dictionary = _players[peer]
	player.ai = true
	var team := player.side as GameManager.Team
	GameManager.human_teams.erase(team)
	if team in GameManager.fallen_teams or get_node_or_null("/root/Main") == null:
		return
	GameManager.openers[team] = "balanced"
	for unit: Unit in Unit.allies(get_tree(), team):
		if unit.data.is_miner and unit.job == Unit.Job.NONE:
			unit.job = Unit.Job.MINE
		elif unit.data.id == "wizard":
			unit._raise_mode = "troops"
	var commander := AIController.new()
	commander.name = "StandIn%d" % team
	commander.team = team
	get_node("/root/Main").add_child(commander)
	_tell_everybody("An AI commander has taken over for %s" % setup.sides[team].name)


func _hand_back(peer: int) -> void:
	var player: Dictionary = _players[peer]
	player.ai = false
	var team := player.side as GameManager.Team
	if not team in GameManager.human_teams:
		GameManager.human_teams.append(team)
	var commander: Node = get_node_or_null("/root/Main/StandIn%d" % team)
	if commander != null:
		commander.free()
	_tell_everybody("%s is back" % setup.sides[team].name)


func _tell_everybody(text: String) -> void:
	for peer: int in _players:
		if _players[peer].away < 0.0:
			_to(peer, NetProtocol.Message.NOTICE, text)
	_notice(text)


func _notice(text: String) -> void:
	var hud: Node = get_tree().get_first_node_in_group("hud")
	if in_match() and hud != null:
		hud.call("show_toast", text, "ONLINE")
	noticed.emit(text)


## Stops the clock while the room is out of reach.
func _hold(on: bool, why: String = "") -> void:
	if on and (phase == Phase.MATCH or phase == Phase.LOADING):
		_held = true
		GameManager.game_active = false
		_show_overlay(why)
	elif not on and _held and phase == Phase.MATCH:
		_held = false
		GameManager.game_active = true
		_hide_overlay()


func _on_dropped() -> void:
	if hosting:
		for peer: int in _players:
			_players[peer].loaded = false
		if host_sync != null:
			host_sync.viewers.clear()
	_hold(true, "Connection lost. Trying to reconnect...")
	if phase == Phase.LOBBY:
		noticed.emit("Connection lost. Trying to reconnect...")


func _on_host_dropped(back: bool) -> void:
	if back:
		_say_hello()
	else:
		_hold(true, "The host lost the connection. Waiting...")
		if phase == Phase.LOBBY:
			noticed.emit("The host lost the connection. Waiting...")


## The room is gone for good.
func _on_closed(reason: String) -> void:
	_drop_link()
	if hosting and phase == Phase.MATCH:
		# The host's match lives on its own machine: play on against the AI.
		for peer: int in _players:
			if not _players[peer].ai:
				_take_over(peer)
		_hold(false)
		_notice(reason + ". AI commanders play on")
		return
	if phase == Phase.OVER:
		return  # the results stay up
	if in_match():
		_held = true
		GameManager.game_active = false
		_show_overlay(reason, "Back to menu")
		return
	slots.clear()
	_set_phase(Phase.OFF)
	noticed.emit(reason)


# ─── The end ───

func _on_game_over(winner: GameManager.Team) -> void:
	if not in_match():
		return
	if hosting:
		if host_sync != null:
			host_sync.tick()  # the last blow
		for peer: int in _players:
			_to(peer, NetProtocol.Message.OVER, {"winner": int(winner), "summary": MatchStats.last_summary})
	_set_phase(Phase.OVER)


func _on_over(said: Dictionary) -> void:
	if replica == null or not said.get("winner") is int or not said.get("summary") is Dictionary:
		return
	MatchStats.last_summary = local_summary(said.summary, me)
	MatchStats.last_log_path = ""
	_held = false
	_hide_overlay()
	GameManager.game_active = true
	GameManager.declare_winner(MatchSetup.local_team(said.winner, me) as GameManager.Team)


## The host's match summary with the sides named the way this machine does.
static func local_summary(summary: Dictionary, side: int) -> Dictionary:
	var renamed: Dictionary = {}
	for team in range(SEATS):
		renamed[GameManager.team_key(team)] = GameManager.team_key(MatchSetup.local_team(team, side))
	var out: Dictionary = summary.duplicate(true)
	out["winner"] = renamed.get(summary.get("winner"), "")
	out["teams"] = {}
	for key: String in summary.get("teams", {}):
		out.teams[renamed[key]] = summary.teams[key]
	out["player_max_tier"] = out.teams.get("player", {}).get("max_tier", 0)
	out["enemy_max_tier"] = out.teams.get("enemy", {}).get("max_tier", 0)
	out["timeline"] = []
	for sample: Dictionary in summary.get("timeline", []):
		var point: Dictionary = {}
		for key: String in sample:
			var name: String = key.get_slice("_", 0)
			point[renamed[name] + key.trim_prefix(name) if renamed.has(name) else key] = sample[key]
		out.timeline.append(point)
	return out


## After a match: back to the room with everybody still in it.
func back_to_room() -> void:
	if link == null or phase != Phase.OVER:
		leave_room()
		return
	if hosting:
		for peer: int in _players:
			_to(peer, NetProtocol.Message.BACK)
			if _players[peer].away >= 0.0:
				var seat: int = slot_of(peer)
				if seat >= 0:
					slots[seat] = _empty_slot(seat)
		link.tell_server({"t": "lock", "on": false})
		_unready()
	_end_match_state()
	_set_phase(Phase.LOBBY)
	_to_menu()
	if hosting:
		_share_lobby()


func _on_back() -> void:
	if phase == Phase.OVER:
		back_to_room()
	elif phase == Phase.LOBBY:
		lobby_changed.emit()


func _end_match_state() -> void:
	_drop_match_nodes()
	_players.clear()
	setup = {}
	me = 0
	_held = false
	_hide_overlay()


func _drop_match_nodes() -> void:
	_generated_ground = 0
	for node: Node in [host_sync, replica]:
		if node != null and is_instance_valid(node):
			node.free()
	host_sync = null
	replica = null


## Leaves the match scene and puts single player back the way it was.
func _to_menu() -> void:
	get_tree().paused = false
	get_tree().change_scene_to_file.call_deferred(MENU_SCENE)
	# After the switch, like every reset (GameManager.reset_after_scene_switch).
	await get_tree().process_frame
	await get_tree().process_frame
	if phase == Phase.LOADING or phase == Phase.MATCH:
		return
	GameManager.clear_online()
	SideOrders.stances.clear()
	GameManager.set_world_profile_request("wide")
	if not _single_player.is_empty():
		GameManager.set_difficulty(_single_player.difficulty)
		GameManager.set_adaptive_difficulty(_single_player.adaptive)
		GameManager.game_speed = _single_player.speed
		FactionManager.set_player_faction(_single_player.faction)
		if _single_player.seed >= 0:
			GameManager.set_map_seed(_single_player.seed)
		else:
			GameManager.clear_map_seed()
		_single_player = {}
	GameManager._reset_match_state()


# ─── Messages ───

func _to(peer: int, kind: NetProtocol.Message, content: Variant = {}) -> void:
	if link != null:
		link.send(peer, NetProtocol.pack(kind, content))


func _to_host(kind: NetProtocol.Message, content: Variant = {}) -> void:
	if not hosting:
		_to(NetLink.HOST, kind, content)


func _on_message(from: int, data: PackedByteArray) -> void:
	var said: Array = NetProtocol.unpack(data)
	if said.is_empty():
		return
	var content: Variant = said[1]
	if said[0] == NetProtocol.Message.NOTICE:
		if not hosting and content is String:
			_notice(content)
		return
	if not content is Dictionary:
		return
	if hosting:
		match said[0]:
			NetProtocol.Message.HELLO:
				_on_hello(from, content)
			NetProtocol.Message.CHOICE:
				_on_choice(from, content)
			NetProtocol.Message.LOADED:
				_on_loaded(from, content)
			NetProtocol.Message.ORDER:
				_on_order(from, content)
		return
	match said[0]:
		NetProtocol.Message.LOBBY:
			if phase == Phase.CONNECTING or phase == Phase.LOBBY or phase == Phase.OVER:
				_on_lobby(content)
		NetProtocol.Message.START:
			_on_setup(content)
		NetProtocol.Message.GO:
			if replica != null and phase == Phase.LOADING:
				_begin()
				for report in _early:
					replica.receive(report)
				_early.clear()
		NetProtocol.Message.STATE:
			if replica != null and phase == Phase.MATCH:
				replica.receive(content)
			elif phase == Phase.LOADING:
				_early.append(content)
		NetProtocol.Message.OVER:
			_on_over(content)
		NetProtocol.Message.BACK:
			_on_back()


func _on_lobby(said: Dictionary) -> void:
	if not said.get("slots") is Array or said.slots.size() != SEATS or not said.get("you") is int:
		return
	slots.assign(said.slots)
	my_slot = clampi(said.you, 0, SEATS - 1)
	if phase == Phase.CONNECTING:
		_set_phase(Phase.LOBBY)
	lobby_changed.emit()


func _set_phase(new: Phase) -> void:
	if phase != new:
		phase = new
		phase_changed.emit(new)


# ─── The notice over the match ───

func _show_overlay(text: String, button: String = "") -> void:
	if _overlay == null:
		_overlay = NetOverlay.new()
		_overlay.pressed.connect(leave_room)
		add_child(_overlay)
	_overlay.show_text(text, button if button != "" else "Leave")


func _hide_overlay() -> void:
	if _overlay != null:
		_overlay.queue_free()
		_overlay = null
