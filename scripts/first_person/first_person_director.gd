class_name FirstPersonDirector
extends Node

## First-person mode (main-menu pick, GameManager.first_person_mode). Both
## sides are run by an AI commander; the player is one body in that war.
##
## main.gd adds this node as Main/FirstPersonDirector when the mode is on. It
## owns the match-level pieces: the second commander, the war clock, and the
## player's career (purse, bought classes, death and respawn). The body itself
## is AvatarController; camera, input and HUD are FirstPersonView, which only
## exists when the 3D shell is running (never in tests or simulations).
##
## Rules of the career:
##   * Everyone starts, and restarts, as a miner.
##   * A bought class stays yours, and you can switch between owned classes
##     and miner for free at your keep, until you die while wearing it.
##   * Dying as a miner costs time instead: a respawn wait that grows with
##     every miner death in a row.
##   * Better weapons and armor belong to a class (soldier, archer...) and stay
##     bought: lose the class, buy it back, and its gear is still there.
##   * Banked coin is never lost. Coin in the pack drops where you fell.

signal avatar_changed(controller: AvatarController)  # new body (spawn, class change)
signal avatar_died(class_id: String, wait: float)
signal gear_changed(controller: AvatarController)
signal purse_changed(coin: int, delta: int, reason: String)
signal radio(text: String, urgent: bool)
signal notice(text: String)

const _UNIT_SCENE: PackedScene = preload("res://scenes/unit.tscn")

var commander: AIController
var war: WarClock
var avatar: AvatarController

var purse: int = 0
var owned: Dictionary = { "miner": true }
var pick_level: int = 1
## Class id -> { "weapon": level, "armor": level }; level 1 when missing.
var gear: Dictionary = {}
var respawn_left: float = 0.0
## Career totals for the results screen.
var earned: int = 0
var mined: int = 0
var kills: int = 0
var deaths: int = 0
var structure_damage: int = 0

var _benched: bool = false
var _miner_deaths_in_a_row: int = 0
var _radio_tick: float = 0.0
var _seen_waves: Dictionary = {}
var _keep_alerts: Dictionary = {}
var _keep_hit_said_at: float = -999.0
var _pick_offer_said: bool = false
var _reach_gold: int = 0
var _reach_level: int = 0
var _reach_counted_at: float = -999.0
var _front_frame: int = -1
var _front_point: Vector2 = Vector2.INF


func _ready() -> void:
	war = WarClock.new()
	war.name = "WarClock"
	add_child(war)
	war.phase_changed.connect(_on_phase_changed)
	commander = AIController.new()
	commander.name = "FriendlyCommander"
	commander.team = GameManager.Team.PLAYER
	add_child(commander)
	_silence_rts_controls()
	_first_spawn.call_deferred()


## Nobody at the controls: simulations measure the war on its own.
func bench_avatar() -> void:
	_benched = true
	if avatar != null and avatar.is_alive():
		avatar.unit.queue_free()
	avatar = null


func _first_spawn() -> void:
	if _benched or not is_inside_tree():
		return
	spawn_avatar("miner", keep_spawn_point())
	if Presentation3D.shell(get_tree()) != null:
		var view := FirstPersonView.new()
		view.name = "FirstPersonView"
		view.setup(self)
		add_child(view)


## The RTS input layer would select, order and train the commander's units.
func _silence_rts_controls() -> void:
	var pc: Node = get_node_or_null("/root/Main/PlayerController")
	if pc != null:
		pc.set_process(false)
		pc.set_process_unhandled_input(false)


func _process(delta: float) -> void:
	if not GameManager.game_active:
		return
	if avatar != null:
		avatar.tick(delta)
		if avatar.is_alive() and avatar.is_miner() and avatar.pack_load() > 0:
			if near_keep(Constants.FP_DEPOSIT_RADIUS):
				_deposit()
			elif avatar.unit.carried_timber > 0 and near_camp():
				_deposit_timber()
	if respawn_left > 0.0:
		respawn_left -= delta
		if respawn_left <= 0.0:
			respawn_left = 0.0
			spawn_avatar("miner", keep_spawn_point())
	_radio_tick -= delta
	if _radio_tick <= 0.0:
		_radio_tick = 0.5
		_run_radio()


# ---------- Places ----------

func keep(team: GameManager.Team = GameManager.Team.PLAYER) -> Node2D:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.get("team") == team:
			return b
	return null


func mine_entry() -> Node2D:
	for entry in get_tree().get_nodes_in_group("mine_entries"):
		if entry.get("team") == GameManager.Team.PLAYER:
			return entry
	return null


func keep_spawn_point() -> Vector2:
	var home := keep()
	if home == null:
		return Vector2.ZERO
	var at: Vector2 = home.call("_spawn_position")
	var grid: GridWorld = get_node("/root/Main/World/GridWorld")
	var cell: Vector2i = grid.nearest_walkable_cell(grid.world_to_grid(at), 6)
	return grid.grid_to_world(cell)


func near_keep(radius: float) -> bool:
	var home := keep()
	if home == null or avatar == null or not avatar.is_alive() or avatar.unit.is_underground:
		return false
	var rect: Rect2 = home.call("get_bounds_rect")
	var at: Vector2 = avatar.unit.global_position
	return at.distance_to(at.clamp(rect.position, rect.end)) <= radius


## &"down" / &"up" when the avatar can use the ladder here, else &"".
func ladder_action() -> StringName:
	var entry := mine_entry()
	if entry == null or avatar == null or not avatar.is_alive():
		return &""
	var at: Vector2 = avatar.unit.global_position
	if avatar.unit.is_underground:
		return &"up" if at.distance_to(entry.call("get_ladder_bottom")) <= Constants.FP_LADDER_RADIUS else &""
	var near: bool = at.distance_to(entry.call("get_ladder_top")) <= Constants.FP_LADDER_RADIUS \
		or at.distance_to(entry.global_position) <= Constants.FP_LADDER_RADIUS
	return &"down" if near else &""


## Take the ladder. The view fades over the hop, so the climb itself is
## instant in the sim.
func use_ladder() -> bool:
	var action := ladder_action()
	if action == &"":
		return false
	var entry := mine_entry()
	if action == &"down":
		if not avatar.is_miner():
			notice.emit("Only miners fit down the shaft. Switch at your keep")
			return false
		entry.call("enter_mine_climb", avatar.unit)
		avatar.unit.global_position = entry.call("get_ladder_bottom")
	else:
		entry.call("exit_mine_climb", avatar.unit)
		avatar.unit.global_position = entry.call("get_ladder_top")
		_settle_on_walkable()
	return true


func _settle_on_walkable() -> void:
	if avatar._fits(avatar.unit.global_position):
		return
	var grid: GridWorld = avatar.unit._grid
	var cell: Vector2i = grid.world_to_grid(avatar.unit.global_position)
	cell.y = mini(cell.y, GridWorld.Y_MIN)
	avatar.unit.global_position = grid.grid_to_world(grid.nearest_walkable_cell(cell, 6))


# ---------- Purse and classes ----------

func earn(amount: int, reason: String = "") -> void:
	if amount <= 0:
		return
	purse += amount
	earned += amount
	purse_changed.emit(purse, amount, reason)


func _spend(amount: int, reason: String) -> bool:
	if purse < amount:
		return false
	purse -= amount
	purse_changed.emit(purse, -amount, reason)
	return true


## Own lumber camp close enough to drop wood at (the camp takes no gold).
func near_camp() -> bool:
	if avatar.unit.is_underground:
		return false
	for camp in LumberCamp.of_team(get_tree(), GameManager.Team.PLAYER):
		if camp.is_built() and camp.global_position.distance_to(avatar.unit.global_position) <= Constants.FP_DEPOSIT_RADIUS:
			return true
	return false


func _deposit_timber() -> void:
	var wood: int = avatar.unit.carried_timber
	avatar.unit.carried_timber = 0
	_miner_deaths_in_a_row = 0
	EconomyManager.add_timber(GameManager.Team.PLAYER, roundi(wood * Constants.FP_DEPOSIT_TITHE))
	AudioManager.play("coin", avatar.unit.global_position, -2.0)
	earn(maxi(1, roundi(wood * Constants.FP_TIMBER_PAY)), "Timber delivered")


## Hand the pack in at the keep: all of it goes to the purse, and the
## commander's treasury gets a tithe on top.
func _deposit() -> void:
	if avatar.unit.carried_timber > 0:
		_deposit_timber()
	if avatar.unit.carried_coin <= 0:
		return
	var amount: int = avatar.unit.carried_coin
	avatar.unit.carried_coin = 0
	avatar.unit.works_surface_gold = false
	mined += amount
	_miner_deaths_in_a_row = 0
	EconomyManager.add_coin(GameManager.Team.PLAYER, roundi(amount * Constants.FP_DEPOSIT_TITHE))
	AudioManager.play("coin", avatar.unit.global_position, -2.0)
	earn(amount, "Gold delivered")


static func class_price(id: String) -> int:
	return int(Constants.FP_CLASSES[id].price)


func owns(id: String) -> bool:
	return owned.get(id, false)


## Why the armory cannot serve the player right now ("" when it can).
func armory_problem() -> String:
	if avatar == null or not avatar.is_alive():
		return "You are down"
	if not near_keep(Constants.FP_ARMORY_RADIUS):
		return "Go to your keep to change class"
	if avatar.unit._regen_delay > Constants.UNIT_REGEN_DELAY - Constants.FP_SWAP_COMBAT_LOCK:
		return "Not while you are being hit"
	return ""


## Buy (when needed) and put on a class. Free for owned classes and miner.
func choose_class(id: String) -> bool:
	var problem := armory_problem()
	if problem == "" and avatar.class_id == id:
		problem = "You are already a %s" % Constants.FP_CLASSES[id].name
	if problem == "" and not owns(id) and purse < class_price(id):
		problem = "%d more coins needed" % (class_price(id) - purse)
	if problem != "":
		notice.emit(problem)
		return false
	var fresh: bool = not owns(id)
	if fresh:
		_spend(class_price(id), "%s bought" % Constants.FP_CLASSES[id].name)
		owned[id] = true
	var old: Unit = avatar.unit
	var health: float = 1.0 if fresh else float(old.hp) / maxf(1.0, float(old.data.max_hp))
	var at: Vector2 = old.global_position
	if avatar.is_miner() and avatar.pack_load() > 0:
		_deposit()
	_bank_controller()
	_retire(old)
	spawn_avatar(id, at, health)
	AudioManager.play("coin" if fresh else "click", at)
	return true


func has_best_pick() -> bool:
	return pick_level + 1 >= Constants.FP_PICK_PRICE.size()


## What the next pick costs the player right now, 0 when there is none left to
## buy (has_best_pick) or the commander pays for all of it.
func next_pick_price() -> int:
	if has_best_pick():
		return 0
	return purse if commander_pays_pick() else Constants.FP_PICK_PRICE[pick_level + 1]


## True when the player could be stuck with this pick for good: the gold it can
## dig is (nearly) gone, does not grow back, and the purse is short. Whatever
## the player has is then enough.
func commander_pays_pick() -> bool:
	if has_best_pick() or int(Constants.MINER_STATS[pick_level].max_layer) >= Constants.ORE_RESPAWN_MIN_LAYER:
		return false
	var missing: int = Constants.FP_PICK_PRICE[pick_level + 1] - purse
	return missing > 0 and _gold_in_reach() * Constants.FP_PICK_DRY_SHARE < missing


## Counting walks the whole mine, so the answer is kept for a few seconds.
func _gold_in_reach() -> int:
	var now: float = GameManager.match_time
	if _reach_level != pick_level or absf(now - _reach_counted_at) >= 3.0:
		_reach_level = pick_level
		_reach_counted_at = now
		_reach_gold = (get_node("/root/Main/World/GridWorld") as GridWorld).gold_left(GameManager.Team.PLAYER, pick_level)
	return _reach_gold


func buy_pick() -> bool:
	if has_best_pick():
		return false
	var price := next_pick_price()
	var problem := armory_problem()
	if problem == "" and purse < price:
		problem = "%d more coins needed" % (price - purse)
	if problem != "":
		notice.emit(problem)
		return false
	pick_level += 1
	_spend(price, "Level %d pick" % pick_level)
	if avatar.is_miner():
		avatar.pick_level = pick_level
		AvatarController.apply_pick(avatar.unit.data, pick_level)
	AudioManager.play("coin", avatar.unit.global_position)
	return true


func gear_level(id: String, kind: String) -> int:
	return int(gear.get(id, {}).get(kind, 1))


## What the next level of the worn class's "weapon" or "armor" costs, 0 when
## there is none.
func next_gear_price(kind: String) -> int:
	if avatar == null or not Constants.FP_GEAR[avatar.class_id].has(kind):
		return 0
	var prices: Array = Constants.FP_GEAR[avatar.class_id].price
	var next: int = gear_level(avatar.class_id, kind) + 1
	return prices[next] if next < prices.size() else 0


## Buy the next weapon or armor for the class the player is wearing.
func buy_gear(kind: String) -> bool:
	var price := next_gear_price(kind)
	if price <= 0:
		return false
	var problem := armory_problem()
	if problem == "" and purse < price:
		problem = "%d more coins needed" % (price - purse)
	if problem != "":
		notice.emit(problem)
		return false
	var id: String = avatar.class_id
	var level: int = gear_level(id, kind) + 1
	if not gear.has(id):
		gear[id] = {}
	gear[id][kind] = level
	_spend(price, "Level %d %s" % [level, Constants.FP_GEAR[id][kind]])
	avatar.wear_gear(gear[id])
	AudioManager.play("coin", avatar.unit.global_position)
	gear_changed.emit(avatar)
	return true


# ---------- Body ----------

func spawn_avatar(id: String, at: Vector2, health: float = 1.0) -> void:
	var facing := Vector2.RIGHT
	if avatar != null:
		facing = avatar.facing
	else:
		var entry := mine_entry()
		if entry != null and entry.global_position.distance_to(at) > 1.0:
			facing = at.direction_to(entry.global_position)
	var unit: Unit = _UNIT_SCENE.instantiate()
	unit.data = AvatarController.build_data(id, pick_level, gear.get(id, {}))
	unit.team = GameManager.Team.PLAYER
	unit.avatar = true
	unit.position = at
	get_node("/root/Main/Units").add_child(unit)
	unit.hp = maxi(1, roundi(unit.data.max_hp * health))
	unit.died.connect(_on_avatar_died)
	avatar = AvatarController.new()
	avatar.setup(unit, id, pick_level, gear.get(id, {}))
	avatar.facing = facing
	avatar.bounty_earned.connect(earn)
	avatar.notice.connect(func(text: String) -> void: notice.emit(text))
	avatar_changed.emit(avatar)


## Take a body out of the world without it counting as a death.
func _retire(unit: Unit) -> void:
	unit.died.disconnect(_on_avatar_died)
	unit.remove_from_group("units")
	Unit.mark_roster_dirty()
	unit.queue_free()


func _bank_controller() -> void:
	kills += avatar.kills
	structure_damage += avatar.structure_damage
	avatar.kills = 0
	avatar.structure_damage = 0


func total_kills() -> int:
	return kills + (avatar.kills if avatar != null else 0)


func total_structure_damage() -> int:
	return structure_damage + (avatar.structure_damage if avatar != null else 0)


static func miner_wait(deaths_in_a_row: int) -> float:
	return minf(Constants.FP_RESPAWN_MINER_MAX,
		Constants.FP_RESPAWN_MINER_SEC + Constants.FP_RESPAWN_MINER_STEP * float(maxi(0, deaths_in_a_row - 1)))


func _on_avatar_died(_unit: Variant) -> void:
	var id: String = avatar.class_id
	_bank_controller()
	deaths += 1
	if id == "miner":
		_miner_deaths_in_a_row += 1
		respawn_left = miner_wait(_miner_deaths_in_a_row)
	else:
		owned.erase(id)
		respawn_left = Constants.FP_RESPAWN_FIGHTER_SEC
	avatar_died.emit(id, respawn_left)


# ---------- Radio: what the commander wants the player to know ----------

func _on_phase_changed(level: int) -> void:
	radio.emit("%s. %s" % [WarClock.phase_name(level), WarClock.phase_blurb(level)], true)


func _run_radio() -> void:
	if not _pick_offer_said and commander_pays_pick():
		_pick_offer_said = true
		radio.emit("The upper mine is dug out. Come to the keep, we pay for your better pick", false)
	_announce_wave(commander, "Our wave is marching. Go with them")
	for path: String in ["AIController", "ThirdCommander", "FourthCommander"]:
		var enemy_ai := get_node_or_null("/root/Main/" + path) as AIController
		if enemy_ai != null and GameManager.rival_of(enemy_ai.team) == GameManager.Team.PLAYER \
				and _enemy_wave_in_sight(enemy_ai.team):
			_announce_wave(enemy_ai, "Enemy wave coming in. Hold the line")
	for team in GameManager.fallen_teams:
		if not _keep_alerts.has(team):
			_keep_alerts[team] = true
			radio.emit("%s keep has fallen" % _keep_owner(team), false)
	for team in GameManager.teams:
		var building := keep(team)
		if building == null:
			continue
		var share: float = float(building.get("_hp")) / maxf(1.0, float(building.get("max_hp")))
		for mark: float in [0.75, 0.5, 0.25, 0.1]:
			var key := "%d:%s" % [team, mark]
			if share <= mark and not _keep_alerts.has(key):
				_keep_alerts[key] = true
				radio.emit("%s keep is down to %d%%" % [_keep_owner(team), roundi(mark * 100.0)],
					team == GameManager.Team.PLAYER)
		var ward: float = GameManager.get_keep_floor()
		if ward > 0.0 and share <= ward + 0.001 and not _keep_alerts.has("%d:ward:%s" % [team, ward]):
			_keep_alerts["%d:ward:%s" % [team, ward]] = true
			radio.emit("The wards hold %s keep. It cannot fall before %s" % [
				_keep_owner(team).to_lower(), WarClock.phase_name(Constants.FP_WAR_COMMIT_LEVEL).to_lower()], false)
		if team == GameManager.Team.PLAYER and bool(building.call("is_under_attack")) \
				and GameManager.match_time - _keep_hit_said_at > 45.0:
			_keep_hit_said_at = GameManager.match_time
			radio.emit("They are hitting our keep. Get back here", true)


func _keep_owner(team: GameManager.Team) -> String:
	if team == GameManager.Team.PLAYER:
		return "Our"
	return "Their" if GameManager.teams.size() < 3 else "The %s" % UIThemeTokens.rival_name(team)


func _announce_wave(ai: Node, text: String) -> void:
	var launched: float = float(ai.get("_last_wave_launched_at"))
	var seen: float = float(_seen_waves.get(ai, 0.0))
	if launched > 0.0 and launched - seen > 40.0:
		_seen_waves[ai] = launched
		radio.emit(text, ai != commander)


## The commander only reports what our side can see.
func _enemy_wave_in_sight(team: GameManager.Team) -> bool:
	var count: int = 0
	for u: Unit in Unit.roster(get_tree()):
		if u.team == team and u.data.is_fighter and u.visible:
			count += 1
	return count >= 3


## The liveliest spot on the surface, for the spectator camera and the
## "front" marker: halfway between the closest pair of opposing fighters.
## Asked more than once a frame, so the answer is kept until the next one.
func front_point() -> Vector2:
	var frame: int = Engine.get_process_frames()
	if frame != _front_frame:
		_front_frame = frame
		_front_point = _find_front_point()
	return _front_point


func _find_front_point() -> Vector2:
	var best := Vector2.INF
	var best_d: float = INF
	var ours: Array = []
	var theirs: Array = []
	for u: Unit in Unit.roster(get_tree()):
		if u._state == Unit.State.DEAD or u.is_underground or not u.data.is_fighter or u.avatar:
			continue
		if u.team == GameManager.Team.PLAYER:
			ours.append(u.global_position)
		elif u.visible:
			theirs.append(u.global_position)
	for a: Vector2 in ours:
		for b: Vector2 in theirs:
			var d: float = a.distance_squared_to(b)
			if d < best_d:
				best_d = d
				best = (a + b) * 0.5
	return best
