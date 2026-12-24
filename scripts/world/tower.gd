class_name Tower
extends Structure

## Sentry tower (Revamp Phase 3): a static surface defense that auto-attacks
## the highest-priority enemy in range (fighters > miners > buildings).
## Built towers also lift surface fog within vision_radius (TOWER_VISION —
## deliberately shorter than attack range so a lone tower out-shoots its own
## sight; spotting far targets is the lanterns'/pigeons'/units' job, and range
## research widens attack range only).
## Towers are invulnerable while under construction; a destroyed tower drops
## half its build cost as a coin pickup. Faction variants (Arcane cheaper-HP
## magic missiles, Brute heavy bolts, Industrial fast build) come from
## FactionData.

const _Constants = preload("res://scripts/autoload/constants.gd")

const _TEXTURES: Dictionary = {
	GameManager.Team.PLAYER: preload("res://frost_mines_assets/props/tower_player.png"),
	GameManager.Team.ENEMY: preload("res://frost_mines_assets/props/tower_enemy.png"),
}

const _PIGEON_DATA: UnitData = preload("res://scripts/resources/units/pigeon.tres")

var vision_radius: int = _Constants.TOWER_VISION
var attack_range: float = _Constants.TOWER_RANGE_CELLS * GridWorld.CELL_SIZE
var damage: int = _Constants.TOWER_DAMAGE
var attack_cooldown: float = _Constants.TOWER_COOLDOWN
# Pigeon scout training queue: each entry is the remaining train time.
var _pigeon_queue: Array = []

@export var unit_scene: PackedScene

var _attack_timer: float = 0.0
var _scan_timer: float = 0.0
var _target: Node2D = null
# Scan-beam angle (purely cosmetic). Idle towers point outward; when they
# have a target the beam snaps to face it, so it can aim behind the building.
var _scan_angle: float = 0.0
# Post-faction base stats; research bonuses recompute from these so already-
# placed towers update on research changes without compounding.
var _base_attack_range: float = 0.0
var _base_damage: int = 0
var _base_attack_cooldown: float = 0.0


func _ready() -> void:
	max_hp = _Constants.TOWER_HP
	build_time = _Constants.TOWER_BUILD_TIME
	# Faction variant stats (Revamp Phase 2 hooks; neutral without a pick).
	var faction: FactionData = FactionManager.get_faction(team)
	if faction != null:
		max_hp = faction.tower_hp
		damage = faction.tower_damage
		attack_cooldown = faction.tower_cooldown
		build_time *= faction.tower_build_time_mult
	_base_attack_range = attack_range
	_base_damage = damage
	_base_attack_cooldown = attack_cooldown
	_scan_angle = (-GridWorld.layout.home_direction(team)).angle()
	super()


func _group() -> StringName:
	return &"towers"


func _half_width() -> float:
	return 24.0


## Apply all research-derived bonuses (Surface War range, Fortification HP/damage/
## build-time/cooldown, Artillery splash). Recomputed from post-faction bases so
## respecs and new research update already-placed towers.
func _apply_research_bonuses() -> void:
	# Range: Surface War + Sentry Network stack multiplicatively.
	var range_mult: float = 1.0
	if ResearchManager.has_branch(team, "surface_war"):
		range_mult *= _Constants.SURFACE_WAR_TOWER_RANGE_MULT
	range_mult *= (1.0 + ResearchManager.get_stat_bonus(team, "tower_range_mult"))
	attack_range = _base_attack_range * range_mult

	# Max HP: Fortification root + structure_hp_mult.
	_set_max_hp(roundi(_base_max_hp * (1.0 + ResearchManager.get_stat_bonus(team, "structure_hp_mult"))))

	# Damage: Artillery tower damage mult.
	damage = roundi(_base_damage * (1.0 + ResearchManager.get_stat_bonus(team, "tower_damage_mult")))

	# Attack cooldown / scan cadence: Sentry Network target-acquisition mult.
	attack_cooldown = _base_attack_cooldown * (1.0 - ResearchManager.get_stat_bonus(team, "tower_target_acquisition_mult"))

	# Build time: Fortification root build-time reduction.
	build_time = _base_build_time * maxf(0.1, 1.0 - ResearchManager.get_stat_bonus(team, "structure_build_time_mult"))
	queue_redraw()


func _process(delta: float) -> void:
	if not GameManager.game_active or GameManager.is_replica:
		return
	if not _construct(delta):
		return
	# Pigeon scout training: advance queue and spawn when ready.
	_process_pigeon_queue(delta)
	queue_redraw()
	_attack_timer -= delta
	_scan_timer -= delta
	if _scan_timer <= 0.0:
		_scan_timer = 0.25
		_target = _pick_target()
	_update_scan_angle()
	if _target != null and _attack_timer <= 0.0:
		_fire_at(_target)


## Aim the cosmetic scan beam at the current target; idle towers point outward.
func _update_scan_angle() -> void:
	if _target != null and is_instance_valid(_target):
		var aim: Vector2 = _target.global_position
		if _target.has_method("get_combat_position"):
			aim = _target.get_combat_position()
		_scan_angle = (aim - global_position).angle()
	else:
		_scan_angle = (-GridWorld.layout.home_direction(team)).angle()


## Target priority: flying scouts > fighters > miners/engineers > buildings. Only what
## the team can currently see (Fog of War), surface targets only.
func _pick_target() -> Node2D:
	var best_scout: Unit = null
	var best_scout_d2: float = INF
	var best_fighter: Unit = null
	var best_fighter_d2: float = INF
	var best_miner: Unit = null
	var best_miner_d2: float = INF
	var range_sq: float = attack_range * attack_range
	for unit in get_tree().get_nodes_in_group("units"):
		if GameManager.are_allied(unit.team, team) or unit._state == Unit.State.DEAD or unit.is_underground:
			continue
		if not unit.is_seen_by(team):
			continue
		var d2: float = global_position.distance_squared_to(unit.get_combat_position())
		if d2 > range_sq:
			continue
		if unit.data.is_scout and d2 < best_scout_d2:
			best_scout_d2 = d2
			best_scout = unit
		elif unit.data.is_fighter and d2 < best_fighter_d2:
			best_fighter_d2 = d2
			best_fighter = unit
		elif (unit.data.is_miner or unit.data.is_engineer) and d2 < best_miner_d2:
			best_miner_d2 = d2
			best_miner = unit
	if best_scout != null:
		return best_scout
	if best_fighter != null:
		return best_fighter
	if best_miner != null:
		return best_miner
	# Buildings: only the enemy base, and only once the team remembers it.
	for building in get_tree().get_nodes_in_group("buildings"):
		if GameManager.are_allied(building.team, team):
			continue
		if not _grid.is_remembered_by(team, building.global_position):
			continue
		if global_position.distance_squared_to(building.global_position) <= range_sq:
			return building
	return null


func _fire_at(target: Node2D) -> void:
	_attack_timer = attack_cooldown
	var proj: Node2D = preload("res://scenes/projectile.tscn").instantiate()
	# The muzzle sits near the top of the tower sprite.
	proj.position = global_position + Vector2(0, -56.0)
	proj.set("team", team)
	proj.set("damage", damage)
	proj.set("speed", 300.0)
	proj.set("source", self)
	# Artillery: tower shots splash in a radius.
	var splash_radius: float = ResearchManager.get_stat_bonus(team, "tower_splash_radius_cells") * GridWorld.CELL_SIZE
	if splash_radius > 0.0:
		proj.set("splash_radius", splash_radius)
		proj.set("splash_damage_pct", _Constants.ARTILLERY_SPLASH_DAMAGE_PCT)
	var aim: Vector2 = target.global_position
	if target.has_method("get_combat_position"):
		aim = target.get_combat_position()
	proj.set("target_position", aim)
	if target is Unit:
		proj.set("homing_target", target)
	else:
		proj.set("homing_building", target)
	# Arcane variant: homing magic missiles.
	var faction: FactionData = FactionManager.get_faction(team)
	if faction != null and faction.faction_id == "arcane":
		proj.set("tint", Color(0.75, 0.55, 1.0))
	AudioManager.play("bow", global_position, -10.0)
	get_node("/root/Main/Projectiles").add_child(proj)


## The host's word on this guest's own tower: pigeons in training.
func show_pigeon_queue(count: int) -> void:
	_pigeon_queue.resize(count)
	_pigeon_queue.fill(1.0)


## Train a pigeon scout from this tower. Returns true if the order was accepted.
func queue_pigeon() -> bool:
	if not _is_built:
		return false
	var team_pigeons: int = _count_team_pigeons()
	if team_pigeons >= _Constants.PIGEON_MAX_COUNT:
		DebugLog.log_reject("Tower %d" % get_instance_id(), "queue_pigeon", "max pigeons reached")
		return false
	if not EconomyManager.can_add_population(team, _PIGEON_DATA.population):
		DebugLog.log_reject("Tower %d" % get_instance_id(), "queue_pigeon", "population cap")
		return false
	var cost: int = FactionManager.get_unit_cost(team, "pigeon")
	if not EconomyManager.can_afford(team, cost):
		DebugLog.log_reject("Tower %d" % get_instance_id(), "queue_pigeon", "cannot afford")
		return false
	if not EconomyManager.spend_coin(team, cost):
		return false
	_pigeon_queue.append(_Constants.TRAIN_TIMES["pigeon"])
	DebugLog.log_command("Tower %d" % get_instance_id(), "queue_pigeon", "count=%d" % _pigeon_queue.size())
	return true


func get_pigeon_queue_count() -> int:
	return _pigeon_queue.size()


func _process_pigeon_queue(delta: float) -> void:
	if _pigeon_queue.is_empty():
		return
	_pigeon_queue[0] -= delta
	if _pigeon_queue[0] <= 0.0:
		_pigeon_queue.pop_front()
		_spawn_pigeon()


func _spawn_pigeon() -> void:
	if not EconomyManager.can_add_population(team, _PIGEON_DATA.population):
		# Population cap reached: refund the cost and drop the order.
		var cost: int = FactionManager.get_unit_cost(team, "pigeon")
		EconomyManager.add_coin(team, cost)
		return
	EconomyManager.add_population(team, _PIGEON_DATA.population)
	EconomyManager.train_unit(team)
	var pigeon: Node2D = unit_scene.instantiate()
	var data_copy: UnitData = _PIGEON_DATA.duplicate(true)
	pigeon.set("data", data_copy)
	pigeon.set("team", team)
	pigeon.position = _spawn_position()
	get_node("/root/Main/Units").add_child(pigeon)
	DebugLog.log_command("Tower %d" % get_instance_id(), "spawn_pigeon", "unit=%d" % pigeon.get_instance_id())


func _spawn_position() -> Vector2:
	var dir: float = GridWorld.layout.gate_direction(team)
	return global_position + Vector2(dir * 24.0, 0.0) + Vector2(randf_range(-8, 8), randf_range(-6, 6))


func _count_team_pigeons() -> int:
	var n: int = 0
	for u in get_tree().get_nodes_in_group("units"):
		if u.team == team and u.data != null and u.data.is_scout and u.get("_state") != null and u.get("_state") != Unit.State.DEAD:
			n += 1
	# Count pigeons already queued at any friendly tower so the cap is not
	# exceeded by simultaneous production.
	for tower in get_tree().get_nodes_in_group("towers"):
		if tower.team == team:
			n += tower.call("get_pigeon_queue_count")
	return n


func _draw() -> void:
	# Attack-range preview while selected (same gold disc as the placement
	# ghost), drawn first so the tower and its bars render on top.
	if selected and _is_built:
		draw_circle(Vector2.ZERO, attack_range, Color(1.0, 0.85, 0.4, 0.08))
		draw_arc(Vector2.ZERO, attack_range, 0, TAU, 48, Color(1.0, 0.85, 0.4, 0.45), 2.0, true)

	var texture: Texture2D = _TEXTURES[GameManager.art_side(team)]
	var tex_size: Vector2 = texture.get_size()
	var alpha: float = 1.0 if _is_built else 0.55
	# The tower stands on the ground line at the bottom of the surface row.
	var dest := Rect2(Vector2(-tex_size.x / 2.0, 16.0 - tex_size.y), tex_size)
	draw_texture_rect(texture, dest, false, Color(1, 1, 1, alpha))

	# Rotating scan beam once built (a slim sweeping wedge from the top).
	if _is_built:
		var origin := Vector2(0, 16.0 - tex_size.y + 8.0)
		var beam := Vector2.RIGHT.rotated(_scan_angle) * 26.0
		draw_line(origin, origin + beam, Color(1.0, 0.85, 0.4, 0.35), 3.0)

	# Team marker ring at the base.
	draw_arc(Vector2(0, 14.0), 10.0, 0, TAU, 14, _team_color(), 2.0)

	# Selection highlight ring.
	if selected:
		draw_arc(Vector2(0, 14.0), 13.0, 0, TAU, 16, Color(1.0, 0.9, 0.25), 2.0)

	_draw_status_bar(dest.position.y - 10.0, 28.0)
