class_name Unit
extends Node2D

signal died(unit)

enum State { IDLE, MOVE, ATTACK, MINE, DEPOSIT, ENTER_MINE, EXIT_MINE, CLIMB_UP, CLIMB_DOWN, DEAD, REPAIR, CHOP }

const _COIN_PICKUP_SCENE: PackedScene = preload("res://scenes/effects/coin_pickup.tscn")
const _REJECT_POPUP_SCENE: PackedScene = preload("res://scenes/effects/reject_popup.tscn")

# Helper modules are instance-based so unit.gd stays readable; preloading them
# here makes their class_name types resolvable in headless/export builds.
const UnitCommands = preload("res://scripts/units/unit_commands.gd")
const UnitCombat = preload("res://scripts/units/unit_combat.gd")
const UnitMining = preload("res://scripts/units/unit_mining.gd")
const UnitNavigation = preload("res://scripts/units/unit_navigation.gd")
const UnitAbilities = preload("res://scripts/units/unit_abilities.gd")
const UnitVisionTargeting = preload("res://scripts/units/unit_vision_targeting.gd")
const UnitRendering = preload("res://scripts/units/unit_rendering.gd")
const UnitIdle = preload("res://scripts/units/unit_idle.gd")
const UnitRepair = preload("res://scripts/units/unit_repair.gd")
const UnitLumber = preload("res://scripts/units/unit_lumber.gd")
const UnitNecromancy = preload("res://scripts/units/unit_necromancy.gd")
const UnitPigeon = preload("res://scripts/units/unit_pigeon.gd")

@export var data: UnitData
@export var team: GameManager.Team = GameManager.Team.PLAYER

var hp: int = 0
var carried_coin: int = 0
var carried_timber: int = 0
## Miners only: what they do by themselves. MINE climbs down and keeps finding
## ore, TIMBER keeps chopping around a lumber camp (UnitLumber), NONE waits
## where it stands. The player's miners spawn with NONE (building.gd); AI-run
## miners always have work.
enum Job { NONE, MINE, TIMBER }
var job: Job = Job.MINE
var is_underground: bool = false
var selected: bool = false
var hovered: bool = false
# Revamp Phase 8: set by the AI's weather response — a miner under shelter
# orders (snowstorm/lava) must not wander back to work when it falls IDLE.
var shelter_in_place: bool = false
## Direct control ("play as this unit", PlayerPossession): idle AI is
## suspended and pigeons fly along possess_dir instead of patrolling.
var possessed: bool = false
var possess_dir: Vector2 = Vector2.ZERO
## First-person mode: this unit is the player's own body, driven entirely by
## AvatarController. It joins "units" (so enemies see and fight it) but not
## the team-name group, which is how commanders find their army: nobody can
## order, count, garrison or cull the player. No idle AI, no state machine,
## no team research on its stats. Set before the unit enters the tree.
var avatar: bool = false
var avatar_damage_mult: float = 1.0

var _state: State = State.IDLE
var _path: PackedVector2Array = PackedVector2Array()
var _path_index: int = 0
var _target_unit = null
var _target_building: Node2D = null
# Engineer repair channel target (a friendly structure; see unit_repair.gd).
var _repair_target: Node2D = null
# Where a loaded logger is heading (camp or keep); null means the keep.
var _deposit_target: Node2D = null
var _target_cell: Vector2i = Vector2i(-9999, -9999)
var _target_position: Vector2 = Vector2.ZERO
var _attack_timer: float = 0.0
var _mine_timer: float = 0.0
var _mine_target_angle: float = 0.0
var _mine_hit_flash: float = 0.0
var _hit_flash_timer: float = 0.0
var _dead_timer: float = 0.0
var _flee_timer: float = 0.0
var _flee_target: Vector2 = Vector2.ZERO
# Set when the miner still has cargo but nothing left to dig; the next surface
# idle tick sends it to the building deposit point instead of back down.
var _deposit_requested: bool = false
# Phase 3.3: cells this miner failed to path to (Vector2i -> GameManager.game_msec()
# when marked). Forgotten after a cooldown so newly connected pockets are retried.
var _unreachable_cells: Dictionary = {}
# Set when a seek scan found no diggable target; the miner waits near the
# surface entry and retries periodically instead of thrashing down and up.
var _mine_exhausted: bool = false
## Cut off from the ladder and calling for help (MineRescue).
var trapped: bool = false
## The trapped miner this one is digging toward.
var rescuing: Unit = null
var _exhausted_retry_timer: float = 0.0
# Set when a mine command arrives while the miner is on the surface: digging
# is only allowed from inside the mine, so the miner rides the ladder down
# first and _handle_idle_miner re-issues this cell once underground.
var _pending_mine_cell: Vector2i = Vector2i(-9999, -9999)
## Sent to the gold on the surface: stays with it until it runs out.
var works_surface_gold: bool = false
# Phase 3.4: small per-unit offset applied to deposit and mine-entry targets
# so multiple miners do not stack into a single sprite on the surface parade.
var _movement_offset: Vector2 = Vector2.ZERO
# Rally stance: fighters hunt every enemy on the surface (miners included)
# and fall back to the rally point. Any explicit command cancels the rally.
var _rally_active: bool = false
var _rally_point: Vector2 = Vector2.ZERO
var _rally_scan_timer: float = 0.0
static var _made: int = 0
# Attack-move (Q + click): move toward the point while engaging any enemy in
# auto-attack range — surface or underground. Cancelled by _clear_target, so
# any explicit order ends the attack-move.
var _attack_move_active: bool = false
var _attack_move_point: Vector2 = Vector2.ZERO
# Team-wide fighter upgrade level already applied to this unit's data.
var _fighter_level_applied: int = 1
# Research tree bonuses: the base combat stats below are captured once so
# research bonuses recompute from them each tick — nothing else mutates them,
# and the recompute never compounds (miner speed/carry recompute from
# Constants.MINER_STATS for the same reason: _apply_miner_upgrade rewrites
# those stats on level-up). _armor was the Bulwark tech's flat damage
# reduction; the tech is gone (Revamp Phase 6) so nothing sets it anymore,
# but the take_damage hook stays in place.
var _armor: int = 0
var _research_base_captured: bool = false
var _base_attack_range: float = 0.0
var _base_aoe_radius: float = 0.0
var _base_attack_cooldown: float = 0.0
# Captured after _apply_faction_bonuses() in _ready (faction adds its HP
# terms at spawn); miner/fighter upgrades mirror their max_hp gains into it.
var _base_max_hp: int = 0
# Dragon damage is set by faction bonuses and then multiplied by research.
var _base_dragon_damage: float = 0.0
# Fighter damage (swordsman/archer/wizard) after faction/upgrade bonuses;
# research bonuses recompute from this base.
var _base_fighter_damage: float = 0.0
# Out-of-combat regen: counts down after each hit taken; HP accrues once it
# reaches zero (see _process).
var _regen_delay: float = 0.0
var _regen_accum: float = 0.0
# Rolling window of combat damage taken: [age_seconds, amount] entries, aged
# in _process and pruned past 3s. Environmental hits (cave-ins, lava) are
# excluded so they don't read as attacks. Feeds get_incoming_dps(), which the
# AI's predictive retreat, bait-and-switch spring, and crawler distress
# signal all read.
var _damage_log: Array = []
# The spot a fighter returns to when idle on the surface (its "standing
# point"). Set at spawn, updated by explicit move/stop orders; attack and
# auto-attack engagements leave it alone, so units regroup after a fight
# instead of spreading across the map.
var _post_point: Vector2 = Vector2.ZERO
# Defend leash: _hold_post is set by hold-style orders (stop / garrison) and
# cleared by movement and attack orders. _auto_engaged marks a target the
# idle handler picked on its own (not an explicit order). While both are
# set, the chase is leashed to UNIT_DEFEND_LEASH_RANGE from the standing
# point — a little chase is fine, then the unit drops the target and walks
# home. Explicit player orders are never leashed.
var _hold_post: bool = false
var _auto_engaged: bool = false
# Last applied flight altitude for HoverArea / z_index sync.
var _flight_visual_altitude: float = -1.0
# Faction (Revamp Phase 2): cached once in _ready; null = neutral (no pick,
# e.g. tests). Stat multipliers are folded into the per-tick recompute
# functions; the rest is applied once by _apply_faction_bonuses().
var _faction: FactionData = null
# Rune Blade (Arcane): the first hit of each engagement deals bonus damage.
var _has_hit_this_engagement: bool = false
# Mana Burn (Arcane dragon): debuff multiplier consumed by this unit's next
# damage-dealing hit.
var _next_attack_damage_mult: float = 1.0
# Miner Reveal (Arcane): personal ore-sonar cooldown.
var _reveal_timer: float = 0.0
# Swarm (Industrial): throttled proximity check around the captured base speed.
var _swarm_timer: float = 0.0
# Ambush (Wild): true while this unit hides among trees. No rival sees or
# targets it, until one comes close (UnitAbilities.update_ambush).
var concealed: bool = false
# Mend (Wild wizard): seconds to the next look for wounded allies.
var _mend_timer: float = 0.0
var _base_speed: float = 0.0
# What _apply_research_bonuses last worked from; it only runs again when one
# of these changes.
var _bonuses_stale: bool = true
var _bonus_stamp: int = 0
var _bonus_swarm: bool = false
var _bonus_base_hp: int = 0
var _bonus_miner_level: int = 0
var _swarm_active: bool = false
# Guerrilla (Revamp Phase 6): throttled lone-unit check; while active the
# unit moves faster (read by UnitNavigation).
var _guerrilla_timer: float = 0.0
var _guerrilla_active: bool = false
# Heavy Bolt (Brute archer): movement-slow debuff.
var _slow_mult: float = 1.0
# AI wave cohesion: a leader ahead of its wave walks at this pace until the
# body catches up (AIWaveTactics). Any new order resets it.
var march_pace: float = 1.0
var _slow_timer: float = 0.0
# Crush (Brute dragon): hard stun — no movement or attacks while it lasts.
var _stun_timer: float = 0.0
# Snowstorm exposure (Revamp Phase 5): set by WeatherManager while this unit
# is on the surface outside a friendly lantern's radius — blue frost overlay.
var _frosted: bool = false
# Blink (wizard): defensive teleport, 15s cooldown (Arcane: 10s).
var _blink_timer: float = 0.0
# Perf pass: an idle fighter whose auto-attack scan found nothing waits this
# long before scanning again (UnitIdle) instead of rescanning every frame.
var _idle_scan_cooldown: float = 0.0

# Perf pass: shared snapshot of the "units" group. Target scans run hundreds
# of times per frame; get_nodes_in_group() allocates a fresh Array per call.
# Membership changes (_ready joins, _die leaves, tree exit) mark it dirty.
# Callers iterate it read-only and still filter on DEAD/team as before.
static var _roster: Array = []
static var _roster_dirty: bool = true
static var _foes: Dictionary = {}  # Team -> Array, rebuilt with the roster
static var _allies: Dictionary = {}
# Arcane Shot (Arcane archer): piercing-arrow cooldown (8s).
var _arcane_shot_timer: float = 0.0
# Volley (Industrial archer): group-fire cooldown (12s).
var _volley_timer: float = 0.0
# Necromancy (Deep Delve tier-3 capstone): what this wizard raises from
# corpses — "off" (disabled), "troops" (undead swordsmen/archers), or "dragon"
# (undead dragon, needs a dragon corpse). Set by the HUD toggle (player) or
# defaulted to "troops" for enemy wizards; inert without the research and on
# non-wizards (see unit_necromancy.gd).
var _raise_mode: String = "off"
# Undead only: the wizard that raised this unit. When the necromancer dies,
# the magic fails and the undead collapses with it.
var _necro_owner: Unit = null
# Queued waypoint orders (Shift+right-click): dictionaries
# {"type": "move", "pos": Vector2}, {"type": "attack_unit" / "attack_building",
# "target": Node2D}, or {"type": "mine_cell", "cell": Vector2i}. One order is
# popped per IDLE tick (see _process) before any idle handler can grab the
# unit. Any plain explicit order drops the whole queue via _clear_target();
# _executing_queued_order keeps the tail alive while a queued order itself is
# being dispatched (the order runs through _clear_target too).
var _order_queue: Array = []
# True only while a queued order is being dispatched from _order_queue.
var _executing_queued_order: bool = false

# Instance helpers (created in _init so other nodes can call Unit APIs from
# their own _ready() before this node's _ready() runs).
var _commands: UnitCommands
var _combat: UnitCombat
var _mining: UnitMining
var _navigation: UnitNavigation
var _abilities: UnitAbilities
var _vision: UnitVisionTargeting
var _rendering: UnitRendering
var _idle: UnitIdle
var _repair: UnitRepair
var _lumber: UnitLumber
var _necromancy: UnitNecromancy
var _pigeon: UnitPigeon
## Only signature units have one (Constants.SIGNATURE_UNITS).
var signature: UnitSignature = null
## Only on a guest's machine (GameManager.is_replica): moves this copy the way
## the host says, instead of everything in _process below.
var replica: UnitReplica = null

@onready var _grid: GridWorld = get_node("/root/Main/World/GridWorld")


func _init() -> void:
	_init_helpers()


## Every Unit in the "units" group (shared, read-only snapshot).
static func roster(tree: SceneTree) -> Array:
	if _roster_dirty or tree == null:
		if tree == null:
			return []
		_roster = tree.get_nodes_in_group("units")
		_roster_dirty = false
		_foes.clear()
		_allies.clear()
	return _roster


## The roster without `side`'s own and allied units (shared, read-only). Attackers scan
## this constantly, and half or more of the roster is never a target.
static func foes(tree: SceneTree, side: GameManager.Team) -> Array:
	var all: Array = roster(tree)
	if not _foes.has(side):
		_foes[side] = all.filter(func(u: Unit) -> bool: return not GameManager.are_allied(u.team, side))
	return _foes[side]


## Only `side`'s own units (shared, read-only).
static func allies(tree: SceneTree, side: GameManager.Team) -> Array:
	var all: Array = roster(tree)
	if not _allies.has(side):
		_allies[side] = all.filter(func(u: Unit) -> bool: return u.team == side)
	return _allies[side]


static func mark_roster_dirty() -> void:
	_roster_dirty = true


func _exit_tree() -> void:
	_roster_dirty = true


func _ready() -> void:
	# An army ordered in one go must not look for targets in one frame.
	_made += 1
	_rally_scan_timer = 0.25 * float(_made % 16) / 16.0
	if data == null:
		data = preload("res://scripts/resources/units/swordsman.tres")
	# Undead are factionless by design: no faction abilities or stat bonuses
	# (every ability in unit_abilities.gd and every bonus in
	# _apply_faction_bonuses gates on _faction != null / is_undead).
	if data.is_undead or avatar:
		_faction = null
	else:
		_faction = FactionManager.get_faction(team)
		# AI necromancers raise troops by default; the player toggles per
		# selection via the HUD (inert until the Necromancy research completes).
		if GameManager.is_ai_team(team) and data.id == "wizard":
			_raise_mode = "troops"
	if Constants.SIGNATURE_UNITS.has(data.id):
		signature = UnitSignature.new(self)
	if not avatar:
		if data.is_miner:
			_apply_miner_upgrade()
		# Faction bonuses run first: they capture _base_speed/_base_max_hp that
		# _apply_research_bonuses recomputes from.
		_apply_faction_bonuses()
		_apply_research_bonuses()
	hp = data.max_hp
	add_to_group("units")
	_roster_dirty = true
	_add_hover_area()
	add_to_group(&"fp_avatar" if avatar else StringName(team_name()))
	_movement_offset = Vector2(randf_range(-8, 8), randf_range(-6, 6))
	_post_point = global_position
	_connect_view_mode()
	queue_redraw()
	if GameManager.is_replica:
		return
	# Spawners (the building) are responsible for issuing the first command.
	# This avoids double-ordering a miner before its first _process tick.
	# Deferred safety net: if a surface miner is still idle after spawn, send it in.
	if data.is_scout or avatar:
		# Pigeons are autonomous scouts; no spawn command needed. The player's
		# avatar takes no commands at all.
		return
	if data.is_miner:
		# Any destroyed tile can open a new path or ore pocket; wake up immediately.
		if not _grid.cell_destroyed.is_connected(_mining._on_cell_destroyed):
			_grid.cell_destroyed.connect(_mining._on_cell_destroyed)
		call_deferred("_deferred_enter_mine_check")


func _init_helpers() -> void:
	_commands = UnitCommands.new(self)
	_combat = UnitCombat.new(self)
	_mining = UnitMining.new(self)
	_navigation = UnitNavigation.new(self)
	_abilities = UnitAbilities.new(self)
	_vision = UnitVisionTargeting.new(self)
	_rendering = UnitRendering.new(self)
	_idle = UnitIdle.new(self)
	_repair = UnitRepair.new(self)
	_lumber = UnitLumber.new(self)
	_necromancy = UnitNecromancy.new(self)
	_pigeon = UnitPigeon.new(self)


func _process(delta: float) -> void:
	if _state == State.DEAD:
		_dead_timer -= delta
		modulate.a = max(0, _dead_timer)
		if _dead_timer <= 0:
			queue_free()
		return

	if replica != null:
		replica.process(delta)
		return

	# Fog of War: enemy units are only drawn while inside the player's vision.
	# (Runs before the game_active freeze so the fog state stays correct on the
	# game-over screen too.)
	if team == GameManager.Team.PLAYER:
		modulate.a = 0.55 if concealed else 1.0
	else:
		visible = is_seen_by(GameManager.Team.PLAYER)

	# Match over: freeze all unit AI and movement in place.
	if not GameManager.game_active:
		return

	# Undead (Necromancy): bound to their raising wizard — when the necromancer
	# dies, the binding fails and the undead collapses with it.
	if data.is_undead and (_necro_owner == null or not is_instance_valid(_necro_owner) \
			or _necro_owner._state == State.DEAD):
		_die()
		return

	# Out-of-combat regeneration: a few seconds without taking damage slowly
	# restores HP (rewards retreating wounded units without erasing fights).
	if hp < data.max_hp:
		if _regen_delay > 0.0:
			_regen_delay -= delta
		else:
			_regen_accum += Constants.UNIT_REGEN_PER_SEC * delta
			var whole: int = int(_regen_accum)
			if whole > 0:
				_regen_accum -= whole
				hp = mini(hp + whole, data.max_hp)
				_combat._spawn_heal_popup(whole)
				queue_redraw()

	# Age the incoming-damage window (game time, so it freezes with the match).
	for i in range(_damage_log.size() - 1, -1, -1):
		_damage_log[i][0] += delta
		if _damage_log[i][0] > 3.0:
			_damage_log.remove_at(i)

	# Lingering burn from walking through fire: ticks through stun (damage,
	# not an action) and pauses with the match via the game_active gate above.
	_combat._process_burn(delta)
	_combat._process_poison(delta)

	# Revamp Phase 2 debuffs: the Heavy Bolt slow expires back to full speed;
	# the Crush stun freezes all actions (regen above still ticks).
	if _slow_timer > 0.0:
		_slow_timer -= delta
		if _slow_timer <= 0.0:
			_slow_mult = 1.0
	if _stun_timer > 0.0:
		_stun_timer -= delta
		return

	if _idle_scan_cooldown > 0.0:
		_idle_scan_cooldown -= delta
	if _hit_flash_timer > 0:
		_hit_flash_timer -= delta
		if _hit_flash_timer <= 0:
			queue_redraw()

	# The player's own body: AvatarController does the rest.
	if avatar:
		_abilities.process_mend(delta)
		return

	if _flee_timer > 0:
		_flee_timer -= delta
		if _state == State.IDLE:
			_navigation._continue_flee()
		match _state:
			State.MOVE:
				_navigation._follow_path(delta)
		return

	# Guerrilla (Phase 6): lone-unit speed flag, refreshed on a timer.
	_guerrilla_timer -= delta
	if _guerrilla_timer <= 0.0:
		_guerrilla_timer = 0.25
		_update_guerrilla()
	if data.flight_altitude > 0.0:
		_sync_flight_visuals()
	# Queued waypoints (Shift): an idle unit with pending orders pops the next
	# one BEFORE any idle handler (mining seek, idle auto-engage, return-to-
	# post, the necromancy corpse claim) can grab the tick — idle initiative
	# would otherwise overwrite the queued order. Rally/attack-move hunts are
	# mutually exclusive with a non-empty queue: arming either clears it, and
	# while either flag is set no queue was allowed to form.
	if _state == State.IDLE and not _order_queue.is_empty() \
			and not _rally_active and not _attack_move_active:
		_commands.execute_next_queued_order()
	if data.is_scout:
		if possessed:
			_pigeon.steer(possess_dir, delta)
		else:
			_pigeon._process(delta)
		_apply_research_bonuses()
		if selected or get_flight_altitude() > 0.0:
			queue_redraw()
		return
	if data.is_miner:
		_apply_miner_upgrade()
		# Miner Reveal (Arcane): a personal 4-cell ore scan every 30s while
		# underground — same reveal mechanism as the Ore Sonar research.
		if _faction != null and _faction.miner_reveal and is_underground:
			_reveal_timer -= delta
			if _reveal_timer <= 0.0:
				_reveal_timer = 30.0
				_abilities.miner_reveal_scan()
		if _mine_exhausted:
			_exhausted_retry_timer -= delta
			if _exhausted_retry_timer <= 0.0:
				_mine_exhausted = false
		if _state == State.IDLE and not shelter_in_place and not possessed:
			if trapped:
				_mining.rescue.process_trapped(delta)
			elif job == Job.TIMBER:
				_lumber.handle_idle(delta)
			else:
				_mining._handle_idle_miner()
	elif data.is_fighter:
		_apply_fighter_upgrade()
		# Swarm (Industrial): swordsmen move faster in groups of 3+.
		if _faction != null and _faction.swordsman_swarm and data.id == "swordsman":
			_swarm_timer -= delta
			if _swarm_timer <= 0.0:
				_swarm_timer = 0.25
				_abilities.update_swarm()
		if _faction != null and _faction.swordsman_ambush and data.id == "swordsman":
			_abilities.update_ambush(delta)
		match data.id:
			"wizard":
				_abilities.process_mend(delta)
				# Blink: teleport away from a point-blank melee threat (15s
				# cooldown, 10s for Arcane).
				_blink_timer -= delta
				if _blink_timer <= 0.0:
					_abilities.try_blink()
				# Necromancy: advance any raise channel; the idle claim below
				# starts new ones.
				_necromancy._process_necromancy(delta)
			"oracle", "yeti", "treant":
				signature.process(delta)
			"archer":
				_arcane_shot_timer -= delta
				_volley_timer -= delta
		if _state == State.IDLE and not possessed:
			# Necromancy claims the idle tick first when a wizard is raising
			# (channeling on or moving to a corpse); otherwise the normal idle
			# rules apply.
			if not (data.id == "wizard" and _necromancy._handle_idle_necromancer()):
				_idle._handle_idle_fighter()
		elif (_rally_active or _attack_move_active) and _state == State.MOVE:
			# Attack-move / rally hunt: scan for enemies while travelling.
			_rally_scan_timer -= delta
			if _rally_scan_timer <= 0.0:
				_rally_scan_timer = 0.25
				if _rally_active:
					_idle._engage_rally_target_if_any()
				else:
					_idle._engage_attack_move_target_if_any()
	elif data.is_engineer:
		# Idle engineers auto-seek the nearest damaged friendly structure.
		if _state == State.IDLE and not possessed:
			_repair._handle_idle_engineer()
	elif data.is_crawler:
		# Crawlers are underground-only: idle ones on the surface head for the
		# own mine entry; underground they guard (auto-engage) and return to post.
		if _state == State.IDLE and not possessed:
			_idle._handle_idle_crawler()
	_apply_research_bonuses()
	# Keep the selection ring pulsing and the lantern glow flickering.
	if selected or (data.is_miner and is_underground) or get_flight_altitude() > 0.0:
		queue_redraw()
	match _state:
		State.MOVE:
			_navigation._follow_path(delta)
		State.ATTACK:
			_combat._process_attack(delta)
		State.MINE:
			_mining._process_mine(delta)
		State.CHOP:
			_lumber.process_chop(delta)
		State.DEPOSIT:
			_commands._process_deposit(delta)
		State.ENTER_MINE:
			_commands._process_enter_mine(delta)
		State.EXIT_MINE:
			_commands._process_exit_mine(delta)
		State.CLIMB_UP:
			_commands._process_climb_up(delta)
		State.CLIMB_DOWN:
			_commands._process_climb_down(delta)
		State.REPAIR:
			_repair._process_repair(delta)


## True when `by` can see this unit: inside its vision, and not in hiding.
func is_seen_by(by: GameManager.Team) -> bool:
	return by == team or GameManager.are_allied(by, team) or (not concealed and _grid.is_visible_to(by, global_position))


func _draw() -> void:
	if _rendering != null:
		_rendering.draw()


# ---------- Public command wrappers ----------

func move_to(world_pos: Vector2) -> void:
	_commands.move_to(world_pos)


## Player move order: go there and hold it as a post (fighters engage nearby
## enemies, then walk back). See UnitCommands.station_at.
func station_at(world_pos: Vector2) -> void:
	_commands.station_at(world_pos)


func attack_unit(target) -> void:
	_commands.attack_unit(target)


func attack_building(target: Node2D) -> void:
	_commands.attack_building(target)


## How much gold a miner carries before it goes to bank it.
func bag_size() -> int:
	return data.carry_capacity * (Constants.ROUND_CRATER_GOLD_BAGS if works_surface_gold else 1)


func mine_cell(grid_pos: Vector2i) -> void:
	_commands.mine_cell(grid_pos)


func chop_tree(grid_pos: Vector2i) -> bool:
	return _lumber.chop_tree(grid_pos)


func deposit_coin() -> void:
	_commands.deposit_coin()


func enter_mine() -> void:
	_commands.enter_mine()


func exit_mine() -> void:
	_commands.exit_mine()


func climb_up_ladder() -> void:
	_commands.climb_up_ladder()


func climb_down_ladder() -> void:
	_commands.climb_down_ladder()


func stop() -> void:
	_commands.stop()


func kill() -> void:
	_commands.kill()


func garrison_home() -> void:
	_commands.garrison_home()


func rally_to(world_pos: Vector2) -> void:
	_commands.rally_to(world_pos)


func attack_move_to(world_pos: Vector2) -> void:
	_commands.attack_move_to(world_pos)


## Shift-queued waypoint order (see _order_queue). Only the plain context
## orders are queueable — rally and attack-move are not.
func queue_order(order: Dictionary) -> void:
	_commands.queue_order(order)


func get_order_queue() -> Array:
	return _order_queue


func repair_structure(target: Node2D) -> void:
	_commands.repair_structure(target)


## Necromancy: set the raise toggle ("off"/"troops"/"dragon"). Only meaningful
## on wizards; inert without the team's Necromancy research.
func set_raise_mode(mode: String) -> void:
	_raise_mode = mode


# ---------- Public combat / status wrappers ----------

func take_damage(amount: int, attacker: Node2D = null, environmental: bool = false) -> void:
	_combat.take_damage(amount, attacker, environmental)


## Ignite from burning ground: keeps ticking reduced fire damage for a few
## seconds after the unit leaves the patch (see Constants.BURN_LINGER_*).
func apply_burn(dps: float, duration: float, environmental: bool = false) -> void:
	_combat.apply_burn(dps, duration, environmental)


## True while a lingering burn is still ticking on this unit.
func is_burning() -> bool:
	return _combat._burn_remaining > 0.0


func is_poisoned() -> bool:
	return _combat.poison_left > 0.0


## Revamp Phase 4: lava deaths are instant and drop no cargo — the coin melts.
func die_in_lava() -> void:
	carried_coin = 0
	_die()


func get_incoming_dps() -> float:
	return _combat.get_incoming_dps()


func can_be_damaged_by(attacker: Node2D) -> bool:
	return _combat.can_be_damaged_by(attacker)


func can_damage_unit(target: Node2D) -> bool:
	return _combat.can_damage_unit(target)


func apply_slow(mult: float, duration: float) -> void:
	_abilities.apply_slow(mult, duration)


func apply_stun(duration: float) -> void:
	_abilities.apply_stun(duration)


# ---------- Public vision / mining wrappers ----------

func get_vision_radius() -> int:
	return _vision.get_vision_radius()


func get_vision_layer() -> int:
	return _vision.get_vision_layer()


## Effective mining depth permission (Revamp Phase 6 branches): Deep Delve
## unlocks layers 5-7 immediately (level 3); Surface War caps miners at
## layer 4 (level 2). Used for every miner-level dig gate.
func get_effective_miner_level() -> int:
	if avatar:
		return data.miner_level
	if ResearchManager.has_branch(team, "deep_delve"):
		return 3
	if ResearchManager.has_branch(team, "surface_war"):
		return mini(data.miner_level, 2)
	return data.miner_level


func is_cell_blacklisted(grid_pos: Vector2i) -> bool:
	return _mining.is_cell_blacklisted(grid_pos)


## Surface flight height in pixels (0 underground / non-flyers). Feet stay on
## the ground for pathing; combat and draw use the offset aim point.
func get_flight_altitude() -> float:
	if data == null or data.flight_altitude <= 0.0 or is_underground:
		return 0.0
	return data.flight_altitude


func get_combat_position() -> Vector2:
	return global_position + Vector2(0, -get_flight_altitude())


func combat_distance_squared_to(other: Node2D) -> float:
	if other == null or not is_instance_valid(other):
		return INF
	var other_pos: Vector2 = other.global_position
	if other.has_method("get_combat_position"):
		other_pos = other.get_combat_position()
	return get_combat_position().distance_squared_to(other_pos)


# ---------- Backwards-compatibility wrappers ----------
# The test suite (and a few direct call sites) reach into private Unit helpers
# that now live in the instance-based modules below. Thin wrappers keep the
# public surface identical without exposing helper internals.

func _has_empty_neighbor(grid_pos: Vector2i) -> bool:
	return _mining._has_empty_neighbor(grid_pos)


func _find_and_mine() -> void:
	_mining._find_and_mine()


func _find_auto_attack_target():
	return _vision._find_auto_attack_target()


func _process_attack(delta: float) -> void:
	_combat._process_attack(delta)


func _follow_path(delta: float) -> void:
	_navigation._follow_path(delta)


func _nearest_visible_enemy_structure() -> Node2D:
	return _vision._nearest_visible_enemy_structure()


func _is_walkable_point(world_pos: Vector2) -> bool:
	return _navigation._is_walkable_point(world_pos)


func _find_rally_target() -> Unit:
	return _vision._find_rally_target()


func _engage_rally_target_if_any() -> bool:
	return _idle._engage_rally_target_if_any()


func _try_blink() -> void:
	_abilities.try_blink()


func _handle_idle_fighter() -> void:
	_idle._handle_idle_fighter()


func _repath(world_pos: Vector2) -> void:
	_navigation._repath(world_pos)


# ---------- Core state / lifecycle (kept in Unit) ----------

func _set_state(new_state: State, reason: String = "") -> void:
	if _state == new_state:
		return
	var from: String = State.keys()[_state]
	var to: String = State.keys()[new_state]
	DebugLog.log_state("Unit %d" % get_instance_id(), from, to, reason)
	_state = new_state


func _clear_target() -> void:
	_release_claim()
	march_pace = 1.0
	_rally_active = false
	_auto_engaged = false
	_attack_move_active = false
	_attack_move_point = Vector2.ZERO
	# Rune Blade (Arcane): a new engagement means the first-hit bonus re-arms.
	_has_hit_this_engagement = false
	_target_unit = null
	_target_building = null
	_repair_target = null
	_deposit_target = null
	_target_cell = Vector2i(-9999, -9999)
	_pending_mine_cell = Vector2i(-9999, -9999)
	_target_position = Vector2.ZERO
	_path.clear()
	_path_index = 0
	if not _executing_queued_order:
		_order_queue.clear()


func _release_claim() -> void:
	if _target_cell != Vector2i(-9999, -9999):
		_grid.release_cell(_target_cell, get_instance_id())


func _die() -> void:
	# Idempotent: take_damage already guards, keep a second line of defence so
	# population is never removed twice for the same unit.
	if _state == State.DEAD:
		return
	_set_state(State.DEAD, "death")
	_dead_timer = 1.0
	_release_claim()
	# Miners drop their full cargo where they died (any team, any layer), so
	# the coin is never lost — any miner that walks over the pickup collects it.
	if data.is_miner and carried_coin > 0:
		_spawn_coin_pickup(carried_coin)
	# Necromancy: eligible surface deaths leave a raisable corpse for a short
	# window (undead never leave one — no recursive raising).
	_maybe_spawn_corpse()
	remove_from_group("units")
	_roster_dirty = true
	remove_from_group(team_name())
	if signature != null:
		signature.on_death()
	EconomyManager.remove_population(team, data.population)
	MatchStats.record_unit_death(team)
	died.emit(self)
	queue_redraw()


func _spawn_coin_pickup(amount: int) -> void:
	var pickup: Node2D = _COIN_PICKUP_SCENE.instantiate()
	pickup.global_position = global_position
	pickup.set("coin_value", amount)
	get_tree().current_scene.add_child(pickup)


## Necromancy: leave a raisable corpse where a surface swordsman, archer, or
## dragon fell. Underground deaths leave none (wizards never enter the mine,
## so a corpse down there could never be raised) and undead deaths leave none
## (no recursive raising). The corpse belongs to no team — any wizard with the
## Necromancy branch may raise it.
func _maybe_spawn_corpse() -> void:
	if data.is_undead or is_underground:
		return
	var unit_id: String = data.id
	var category: String = ""
	if unit_id == "dragon":
		category = "dragon"
	elif unit_id == "swordsman" or unit_id == "archer":
		category = "ground"
	else:
		return
	var corpse: Corpse = Corpse.new()
	corpse.setup(data, category, Constants.NECRO_CORPSE_DURATION)
	corpse.global_position = global_position
	get_parent().add_child(corpse)


## Necromancy: raise a corpse into an undead copy on the wizard's team. The
## undead keeps the original's type and sprites but runs at
## NECRO_UNDEAD_* of its HP/damage, costs no population, carries no faction,
## and dies with this wizard (checked every frame in _process).
func _spawn_undead_from(corpse: Corpse) -> void:
	var undead_data: UnitData = corpse.unit_data.duplicate(true)
	undead_data.is_undead = true
	undead_data.population = 0
	undead_data.max_hp = maxi(1, roundi(undead_data.max_hp * Constants.NECRO_UNDEAD_HP_MULT))
	undead_data.damage_per_hit *= Constants.NECRO_UNDEAD_DAMAGE_MULT
	var undead: Unit = load("res://scenes/unit.tscn").instantiate()
	undead.data = undead_data
	undead.team = team
	undead.global_position = corpse.global_position
	undead._necro_owner = self
	get_parent().add_child(undead)
	corpse.consume()
	AudioManager.play("blast", corpse.global_position, -10.0)
	DebugLog.log_command("Unit %d" % get_instance_id(), "necro_raise", "undead=%s" % undead_data.unit_name)


func _deferred_enter_mine_check() -> void:
	if data == null or not data.is_miner:
		return
	if job == Job.MINE and not is_underground and _state == State.IDLE:
		climb_down_ladder()


func _connect_view_mode() -> void:
	var pc: PlayerController = get_node_or_null("/root/Main/PlayerController")
	if pc:
		if not pc.view_mode_changed.is_connected(_on_view_mode_changed):
			pc.view_mode_changed.connect(_on_view_mode_changed)
		_refresh_visibility()


func _refresh_visibility() -> void:
	var pc: PlayerController = get_node_or_null("/root/Main/PlayerController")
	if pc == null:
		return
	_on_view_mode_changed(pc.get_current_view_mode())


func _on_view_mode_changed(mode: PlayerController.ViewMode) -> void:
	# Surface and underground are shown simultaneously; keep the unit visible.
	visible = true


func team_name() -> String:
	return GameManager.team_key(team)


func _nearest_friendly_mine_entry() -> Node2D:
	var best: Node2D = null
	var best_dist: float = INF
	for entry in get_tree().get_nodes_in_group("mine_entries"):
		if entry.get("team") == team:
			var d: float = global_position.distance_squared_to(entry.global_position)
			if d < best_dist:
				best_dist = d
				best = entry
	return best


func _friendly_building() -> Node2D:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.get("team") == team:
			return b
	return null


func _nearest_friendly_tower() -> Node2D:
	var best: Node2D = null
	var best_dist: float = INF
	for tower in get_tree().get_nodes_in_group("towers"):
		if tower.get("team") == team:
			var d: float = global_position.distance_squared_to(tower.global_position)
			if d < best_dist:
				best_dist = d
				best = tower
	return best


## The nearest keep that is not ours.
func _get_enemy_building() -> Node2D:
	var best: Node2D = null
	var best_d: float = INF
	for b: Node2D in get_tree().get_nodes_in_group("buildings"):
		var d: float = global_position.distance_squared_to(b.global_position)
		if not GameManager.are_allied(b.get("team"), team) and d < best_d:
			best_d = d
			best = b
	return best


func _add_hover_area() -> void:
	var area: Area2D = Area2D.new()
	area.name = "HoverArea"
	area.input_pickable = true
	# Coin pickups and the mouse find this area; it never looks for anything
	# itself, so the physics engine need not compare units with each other.
	area.monitoring = false
	area.collision_mask = 0
	area.mouse_entered.connect(func(): hovered = true; queue_redraw())
	area.mouse_exited.connect(func(): hovered = false; queue_redraw())
	var shape: CollisionShape2D = CollisionShape2D.new()
	var rect: RectangleShape2D = RectangleShape2D.new()
	var sprite_texture: Texture2D = _rendering._get_unit_texture()
	var scale_factor: float = data.draw_scale if data != null and data.draw_scale > 0.0 else 1.0
	if sprite_texture != null:
		rect.size = sprite_texture.get_size() * scale_factor
	else:
		rect.size = Vector2(22, 22) * scale_factor
	shape.shape = rect
	area.add_child(shape)
	add_child(area)
	_sync_flight_visuals()


## Keep HoverArea / z_index aligned with surface flight altitude (drops to 0
## underground so tunnel dragons don't float through the ceiling).
func _sync_flight_visuals() -> void:
	var altitude: float = get_flight_altitude()
	if is_equal_approx(altitude, _flight_visual_altitude):
		return
	_flight_visual_altitude = altitude
	z_index = 1 if altitude > 0.0 else 0
	var area: Area2D = get_node_or_null("HoverArea") as Area2D
	if area != null:
		area.position = Vector2(0, -altitude)
	queue_redraw()


## Flashes a red X where a command was rejected. Player-team only: command
## feedback is UI for the player, not noise around AI units.
func _spawn_reject_popup(at: Vector2) -> void:
	if team != GameManager.Team.PLAYER:
		return
	var popup: Node2D = _REJECT_POPUP_SCENE.instantiate()
	popup.global_position = at
	get_tree().current_scene.add_child(popup)


## Team-wide fighter upgrades (swordsman/archer/wizard): applies the
## authoritative per-level stats from Constants.FIGHTER_UPGRADES once per
## level change, healing the max_hp delta like miner upgrades do.
## Faction multipliers (Revamp Phase 2) are folded in here so level-ups
## recompute from the same modified values.
func _apply_fighter_upgrade() -> void:
	if data.is_undead:
		return  # undead keep their raising-time stats — no upgrades, ever
	var unit_id: String = data.id
	if not Constants.FIGHTER_UPGRADES.has(unit_id):
		return
	var level: int = EconomyManager.get_fighter_level(team, unit_id)
	if level == _fighter_level_applied:
		return
	var stats: Dictionary = Constants.FIGHTER_UPGRADES[unit_id][level]
	var hp_mult: float = 1.0
	var dmg_mult: float = 1.0
	if _faction != null:
		hp_mult = _faction.unit_mult(unit_id, "hp")
		dmg_mult = _faction.unit_mult(unit_id, "dmg")
	var new_max_hp: int = roundi(stats.hp * hp_mult)
	var hp_gain: int = new_max_hp - data.max_hp
	data.max_hp = new_max_hp
	# Keep the research recompute base authoritative (unit_hp_mult rides on top).
	_base_max_hp = new_max_hp
	data.damage_per_hit = stats.damage * dmg_mult
	_bonuses_stale = true
	if unit_id == "dragon":
		_base_dragon_damage = data.damage_per_hit
	else:
		_base_fighter_damage = data.damage_per_hit
	hp += hp_gain
	_fighter_level_applied = level
	queue_redraw()


func _apply_miner_upgrade() -> void:
	var level: int = EconomyManager.get_miner_level(team)
	if data.miner_level == level:
		return
	data.miner_level = level
	if level >= 2:
		data.max_dig_layer = 4
		data.carry_capacity += 10
		data.max_hp += 10
		_base_max_hp += 10
	if level >= 3:
		data.max_dig_layer = 7
		data.carry_capacity += 10
		data.max_hp += 15
		_base_max_hp += 15
	# Authoritative per-level stats — no incremental compounding. The faction
	# mining-speed multiplier (Revamp Phase 2) rides on top.
	data.speed = Constants.MINER_STATS[level].speed
	var mining_stats: Dictionary = Constants.MINING_STATS[level]
	data.mining_damage = mining_stats.damage
	data.mining_swings_per_sec = mining_stats.swings * (_faction.miner_mining_mult if _faction != null else 1.0)
	hp += 10
	# New layers unlocked: stale no-path marks and the exhausted flag may now
	# be wrong, so reset the seek state and let the miner re-scan.
	_unreachable_cells.clear()
	_mine_exhausted = false
	queue_redraw()


## Research tree bonuses (ResearchManager): recomputes the team's researched
## stat bonuses into this unit's duplicated UnitData every tick from
## authoritative sources (captured base stats / Constants tables), so the
## result never compounds and survives upgrades rewriting the same stats.
func _apply_research_bonuses() -> void:
	# Same research and same starting numbers as last time: same result.
	var stamp: int = ResearchManager.levels_stamp(team)
	if not _bonuses_stale and stamp == _bonus_stamp and _swarm_active == _bonus_swarm \
			and _base_max_hp == _bonus_base_hp and data.miner_level == _bonus_miner_level:
		return
	_bonuses_stale = false
	_bonus_stamp = stamp
	_bonus_swarm = _swarm_active
	_bonus_base_hp = _base_max_hp
	_bonus_miner_level = data.miner_level
	if not _research_base_captured:
		_research_base_captured = true
		_base_attack_range = data.attack_range
		_base_aoe_radius = data.aoe_radius
		_base_attack_cooldown = data.attack_cooldown
	# Max HP (Revamp Phase 6): unit_hp_mult (Earth Shield) applies to every
	# unit, miner_hp (Reinforced Pack) is a flat miner bonus. Recomputed from
	# _base_max_hp (captured after faction bonuses; 0 until _ready finishes,
	# which is why the first pre-capture tick is skipped). Gains heal the
	# delta; a respec shrinking the max clamps current HP instead.
	if _base_max_hp > 0:
		var miner_hp_bonus: int = int(ResearchManager.get_stat_bonus(team, "miner_hp")) if data.is_miner else 0
		var dragon_hp_bonus: float = ResearchManager.get_stat_bonus(team, "dragon_hp_mult") if data.id == "dragon" else 0.0
		var new_max_hp: int = roundi(_base_max_hp * (1.0 + ResearchManager.get_stat_bonus(team, "unit_hp_mult") + dragon_hp_bonus) + miner_hp_bonus)
		if new_max_hp != data.max_hp:
			var hp_delta: int = new_max_hp - data.max_hp
			data.max_hp = new_max_hp
			if hp_delta > 0:
				hp += hp_delta
			else:
				hp = mini(hp, data.max_hp)
			queue_redraw()
	if data.is_miner:
		var level: int = clampi(data.miner_level, 1, 3)
		# Faction carry bonus (Revamp Phase 2) composes with research here so
		# the per-tick recompute never erases it.
		var carry_bonus: int = _faction.miner_carry_bonus if _faction != null else 0
		data.speed = Constants.MINER_STATS[level].speed
		data.carry_capacity = maxi(1, Constants.MINER_STATS[level].carry + int(ResearchManager.get_stat_bonus(team, "miner_carry")) + carry_bonus)
	elif data.is_fighter:
		# Rapid Fire: attack-cooldown reduction for all fighters.
		data.attack_cooldown = _base_attack_cooldown * (1.0 - ResearchManager.get_stat_bonus(team, "fighter_cdr"))
		match data.id:
			"swordsman":
				# Rapid Fire speed bonus; Swarm (Industrial) composes on top.
				data.speed = _base_speed * (1.0 + ResearchManager.get_stat_bonus(team, "swordsman_speed")) * (1.15 if _swarm_active else 1.0)
				data.damage_per_hit = _base_fighter_damage * (1.0 + ResearchManager.get_stat_bonus(team, "fighter_dmg_mult"))
			"archer":
				data.attack_range = _base_attack_range + ResearchManager.get_stat_bonus(team, "archer_range")
				data.damage_per_hit = _base_fighter_damage * (1.0 + ResearchManager.get_stat_bonus(team, "fighter_dmg_mult"))
			"wizard":
				var aoe_mult: float = 1.0
				# Fortify (Brute): fireballs splash 30% wider.
				if _faction != null and _faction.wizard_fortify:
					aoe_mult += 0.3
				data.aoe_radius = _base_aoe_radius * aoe_mult
				data.damage_per_hit = _base_fighter_damage * (1.0 + ResearchManager.get_stat_bonus(team, "wizard_damage_mult") + ResearchManager.get_stat_bonus(team, "fighter_dmg_mult"))
			"dragon":
				data.damage_per_hit = _base_dragon_damage * (1.0 + ResearchManager.get_stat_bonus(team, "dragon_dmg_mult") + ResearchManager.get_stat_bonus(team, "fighter_dmg_mult"))
				# Tempest Wings: dragons move faster and ignore snowstorm penalties
				# (the weather-immunity part is handled in WeatherManager).
				if ResearchManager.has_branch(team, "tempest_wings"):
					data.speed = _base_speed * (1.0 + Constants.TEMPEST_WINGS_SPEED_MULT)
			_:
				data.damage_per_hit = _base_fighter_damage * (1.0 + ResearchManager.get_stat_bonus(team, "fighter_dmg_mult"))


## Revamp Phase 2: one-shot faction stat modifiers at spawn. Fields that are
## re-derived every tick elsewhere (miner speed/carry, wizard damage/AoE) get
## their faction terms inside those recompute functions instead, so the two
## systems compose without compounding.
func _apply_faction_bonuses() -> void:
	if _faction != null and not data.is_undead:
		if data.is_miner:
			data.max_hp += _faction.miner_hp_bonus
			data.mining_swings_per_sec *= _faction.miner_mining_mult
		elif data.is_fighter:
			match data.id:
				"swordsman":
					data.max_hp = roundi(data.max_hp * _faction.swordsman_hp_mult)
					data.damage_per_hit *= _faction.swordsman_dmg_mult
				"archer":
					data.max_hp = roundi(data.max_hp * _faction.archer_hp_mult)
					data.damage_per_hit *= _faction.archer_dmg_mult
				"wizard":
					data.max_hp = roundi(data.max_hp * _faction.wizard_hp_mult)
					data.damage_per_hit *= _faction.wizard_dmg_mult
				"dragon":
					data.max_hp = roundi(data.max_hp * _faction.dragon_hp_mult)
					data.damage_per_hit *= _faction.dragon_dmg_mult
	_bonuses_stale = true
	_base_speed = data.speed
	_base_max_hp = data.max_hp
	if data.is_fighter and data.id != "dragon":
		_base_fighter_damage = data.damage_per_hit
	if data.id == "dragon":
		_base_dragon_damage = data.damage_per_hit


## Guerrilla (Revamp Phase 6): active while the team has the branch and no
## other living same-team unit is within GUERRILLA_ALLY_RADIUS_CELLS.
func _update_guerrilla() -> void:
	_guerrilla_active = false
	if not ResearchManager.has_branch(team, "guerrilla"):
		return
	var radius: float = Constants.GUERRILLA_ALLY_RADIUS_CELLS * GridWorld.CELL_SIZE
	var radius_sq: float = radius * radius
	for u: Unit in allies(get_tree(), team):
		if u == self or u._state == State.DEAD:
			continue
		if u.global_position.distance_squared_to(global_position) <= radius_sq:
			return
	_guerrilla_active = true
