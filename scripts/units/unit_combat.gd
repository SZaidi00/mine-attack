class_name UnitCombat
extends RefCounted

const _DAMAGE_POPUP_SCENE: PackedScene = preload("res://scenes/effects/damage_popup.tscn")
const _PROJECTILE_SCENE: PackedScene = preload("res://scenes/projectile.tscn")

var unit: Unit

# Lingering burn (ignite): a BurningGround tick lights the unit, and it keeps
# taking reduced fire ticks for Constants.BURN_LINGER_DURATION after leaving
# the patch. _burn_dps is the lingering rate (already ratio-scaled).
var _burn_remaining: float = 0.0
## Seconds of poison left in this unit (0 = healthy).
var poison_left: float = 0.0
var _poison_dps: float = 0.0
var _poison_tick: float = 0.0
var _poisoner: Unit = null
var _burn_dps: float = 0.0
var _burn_tick: float = 0.0

func _init(u: Unit) -> void:
	unit = u


## Ignites the unit or refreshes an active burn. Re-igniting keeps the
## stronger dps and never resets the tick countdown (no refresh exploit).
## Environmental burns (volcano fires) are reduced by Survival research.
func apply_burn(dps: float, duration: float, environmental: bool = false) -> void:
	if unit._state == Unit.State.DEAD:
		return
	var final_dps: float = dps
	if environmental:
		var reduction: float = ResearchManager.get_stat_bonus(unit.team, "environmental_damage_reduction") \
			+ ResearchManager.get_stat_bonus(unit.team, "volcano_damage_reduction")
		final_dps *= maxf(0.0, 1.0 - reduction)
	if _burn_remaining <= 0.0:
		_burn_dps = final_dps
		_burn_tick = Constants.BURN_TICK_INTERVAL
	else:
		_burn_dps = maxf(_burn_dps, final_dps)
	_burn_remaining = duration
	unit.queue_redraw()


## Per-frame burn processing (called from Unit._process, after the
## game_active freeze so burns pause with the match). Ticks are
## environmental: no hit flash, flee, or retaliation — just an orange popup.
func _process_burn(delta: float) -> void:
	if _burn_remaining <= 0.0:
		return
	_burn_remaining -= delta
	_burn_tick -= delta
	if _burn_tick <= 0.0:
		_burn_tick = Constants.BURN_TICK_INTERVAL
		var damage: int = maxi(1, roundi(_burn_dps * Constants.BURN_TICK_INTERVAL))
		take_damage(damage, null, true)
		if unit._state != Unit.State.DEAD:
			_spawn_fire_popup(damage)
	if _burn_remaining <= 0.0:
		_burn_dps = 0.0
	unit.queue_redraw()  # keeps the flame licks animating


## Poison (Wild): like a burn, but the poisoner gets the credit, so an archer's
## poison also works on a dragon. A new dose keeps the stronger rate.
func apply_poison(dps: float, duration: float, by: Unit) -> void:
	if unit._state == Unit.State.DEAD:
		return
	if poison_left <= 0.0:
		_poison_dps = dps
		_poison_tick = Constants.POISON_TICK_SEC
	else:
		_poison_dps = maxf(_poison_dps, dps)
	poison_left = maxf(poison_left, duration)
	_poisoner = by


func _process_poison(delta: float) -> void:
	if poison_left <= 0.0:
		return
	poison_left -= delta
	_poison_tick -= delta
	if _poison_tick > 0.001:  # so that rounding never drops the last tick
		return
	_poison_tick += Constants.POISON_TICK_SEC
	var by: Unit = _poisoner if is_instance_valid(_poisoner) else null
	if can_be_damaged_by(by):
		take_damage(maxi(1, roundi(_poison_dps * Constants.POISON_TICK_SEC)), by, true)
	else:
		poison_left = 0.0  # a flyer outlives its poisoner


func _spawn_fire_popup(amount: int) -> void:
	if DamagePopup3D.spawn_fire(unit.get_tree(), unit.get_combat_position(), amount):
		return
	var popup: DamagePopup = _DAMAGE_POPUP_SCENE.instantiate()
	popup.setup_fire(amount)
	popup.global_position = unit.get_combat_position() + Vector2(0, -20)
	unit.get_tree().current_scene.add_child(popup)


## environmental = weather/terrain chip damage (Revamp Phase 5 snowstorm
## exposure): no popup, no hit flash, and no combat reflexes (miner flee,
## retaliation, Fight Back) — the storm is an attrition effect, not an
## attacker, so units keep following their current orders through it.
func take_damage(amount: int, attacker: Node2D = null, environmental: bool = false) -> void:
	# Corpses take no damage: a dying unit stays valid for its 1s fade-out and
	# in-flight projectiles can still land on it — without this guard each
	# extra hit re-runs _die() and leaks a population slot (army grows past
	# MAX_UNITS over a long match).
	if unit._state == Unit.State.DEAD:
		return
	if not can_be_damaged_by(attacker):
		_spawn_immune_popup()
		return
	# First-person avatar: blocking soaks most of a hit.
	if unit.avatar and not environmental:
		amount = maxi(1, roundi(amount * unit.avatar_damage_mult))
	if unit.signature != null and not environmental:
		amount = unit.signature.scale_incoming(amount, attacker)
	# Bulwark research: flat damage reduction, but a hit always lands for 1+.
	if unit._armor > 0:
		amount = maxi(1, amount - unit._armor)
	unit._abilities.break_cover()
	unit.hp -= amount
	unit._regen_delay = Constants.UNIT_REGEN_DELAY
	# Match stats: credit the attacker's team with post-armor damage (units,
	# towers, anything with a team property); environmental chip damage passes
	# no attacker and is not credited to anyone.
	if attacker != null:
		var attacker_team = attacker.get("team")
		if attacker_team != null:
			MatchStats.record_damage(attacker_team, amount)
			AIBeliefSystem.note_damage(unit.team, attacker_team, amount)
	_notify_player_threat(attacker, amount, environmental)
	if not environmental:
		# Only combat damage feeds the incoming-DPS window — cave-ins and lava
		# must not read as an attack to the AI (crawler distress, retreats).
		unit._damage_log.append([0.0, amount])
		unit._hit_flash_timer = 0.15
		_spawn_damage_popup(amount)
		# Fight Back (Brute): miners hit back when a fighter strikes them in melee.
		unit._abilities.on_take_damage_fight_back(attacker)
	unit.queue_redraw()
	if unit.hp <= 0:
		# Supply Drop (Industrial): a dragon kill generates coin for its team.
		unit._abilities.on_kill_supply_drop(attacker)
		unit._die()
	elif not environmental and not unit.avatar:
		if unit.data.is_miner:
			unit._navigation._start_flee()
		else:
			_maybe_retaliate(attacker)


## Player-facing threat notification + dynamic music. Only real attacks count:
## environmental chip damage (burns, storms, cave-ins) has no attacker and is
## attrition, not a threat. Combat involving the player team pulses the combat
## music; a player MINER taking attacker damage reports an edge arrow (fighters
## fighting is normal — a miner or the base being hit is the alarm).
func _notify_player_threat(attacker: Node2D, amount: int, environmental: bool) -> void:
	if environmental or attacker == null:
		return
	if not GameManager.game_active:
		return
	var attacker_team = attacker.get("team")
	if unit.team == GameManager.Team.PLAYER or attacker_team == GameManager.Team.PLAYER:
		AudioManager.combat_pulse(clampf(amount / 40.0, 0.2, 1.0))
	if unit.team == GameManager.Team.PLAYER and unit.data != null and unit.data.is_miner:
		var hud: Node = unit.get_tree().get_first_node_in_group("hud")
		if hud == null:
			hud = unit.get_node_or_null("/root/Main/UI/HUD")
		if hud != null:
			hud.report_threat(unit.global_position, "miner")


## Damage per second taken over the rolling 3s window (0 when untouched).
## The window span is measured from the oldest entry still in it, floored at
## 0.5s so a single fresh hit doesn't spike to infinity.
func get_incoming_dps() -> float:
	if unit._damage_log.is_empty():
		return 0.0
	var total: float = 0.0
	var span: float = 0.0
	for entry in unit._damage_log:
		total += entry[1]
		span = maxf(span, entry[0])
	return total / maxf(span, 0.5)


## Flying units are only vulnerable to anti-air attackers. Dragons are only
## hurt by Constants.ANTI_AIR_UNITS; pigeon scouts are also vulnerable to dragons
## and sentry towers. Environmental damage with no explicit attacker does not
## affect flyers (they are above the snowstorm / ground hazards).
func can_be_damaged_by(attacker: Node2D) -> bool:
	if unit.data == null:
		return true
	var is_dragon: bool = unit.data.id == "dragon"
	var is_scout: bool = unit.data.is_scout
	if not is_dragon and not is_scout:
		return true
	# Flyers ignore environmental/null-attacker damage.
	if attacker == null or not is_instance_valid(attacker):
		return false
	# Sentry towers can shoot down pigeons but not dragons.
	if attacker.is_in_group("towers"):
		return is_scout
	if not (attacker is Unit):
		return false
	var atk_data: UnitData = attacker.data
	if atk_data == null:
		return false
	var unit_id: String = atk_data.id
	# Pigeon scouts: dragons too, and towers (handled above).
	return Constants.ANTI_AIR_UNITS.has(unit_id) or (is_scout and unit_id == "dragon")


## Combat never crosses the surface/underground boundary — flying dragons
## included. A* can't path between layers, so cross-layer locks only ever
## produced free hits on units (e.g. dragons sniping miners in the mine).
func can_damage_unit(target: Node2D) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if target is Unit and target.is_underground != unit.is_underground:
		return false
	if target.has_method("can_be_damaged_by"):
		return target.can_be_damaged_by(unit)
	return true


## Target re-evaluation while sieging: a fighter locked onto a building
## ignores nothing forever — when an enemy fighter damages it, it peels off
## to fight back, so a siege under fire turns into a real battle instead of a
## shooting gallery. Player units always retaliate; AI units roll per hit
## against the difficulty's retaliation chance. Units already engaging units
## are left alone, so a retaliate decision never flip-flops mid-duel.
func _maybe_retaliate(attacker: Node2D) -> void:
	if unit._state != Unit.State.ATTACK or unit._target_building == null:
		return
	if GameManager.is_ai_team(unit.team) and randf() > GameManager.get_ai_retaliation_chance(unit.team):
		return
	var target: Unit = _pick_retaliation_target(attacker)
	if target != null:
		DebugLog.log_command("Unit %d" % unit.get_instance_id(), "retaliate", "target=%d" % target.get_instance_id())
		unit._commands.attack_unit(target)
		return
	# Structures shoot too: a tower is not a Unit, so the normal pick never
	# returns it and sieging units would eat tower fire forever without
	# reacting. Peel off and attack the tower itself.
	if attacker != null and is_instance_valid(attacker) and attacker.is_in_group("towers") \
			and attacker.has_method("is_built") and attacker.is_built():
		DebugLog.log_command("Unit %d" % unit.get_instance_id(), "retaliate", "tower=%d" % attacker.get_instance_id())
		unit._commands.attack_building(attacker)


## Best unit to fight back against: the attacker itself when it is a reachable
## fighter nearby, otherwise the closest enemy fighter in sight on the same
## level (A* can't cross the surface/underground boundary).
func _pick_retaliation_target(attacker: Node2D) -> Unit:
	if is_instance_valid(attacker) and attacker is Unit and attacker._state != Unit.State.DEAD \
			and attacker.data.is_fighter and attacker.is_underground == unit.is_underground \
			and attacker.is_seen_by(unit.team) \
			and unit.combat_distance_squared_to(attacker) <= (unit.data.sight_range * 1.5) * (unit.data.sight_range * 1.5):
		return attacker
	var best: Unit = null
	var best_dist: float = unit.data.sight_range * unit.data.sight_range
	for u: Unit in Unit.foes(unit.get_tree(), unit.team):
		if u._state == Unit.State.DEAD:
			continue
		if not u.data.is_fighter or u.is_underground != unit.is_underground:
			continue
		if not u.is_seen_by(unit.team):
			continue
		var d: float = unit.combat_distance_squared_to(u)
		if d <= best_dist:
			best_dist = d
			best = u
	return best


## Damage/heal popups: in 3D mode (main_3d shell running the scene) they are
## billboarded Label3Ds over the unit; the 2D Label stays for the standalone
## scene and tests.
func _spawn_damage_popup(amount: int) -> void:
	if DamagePopup3D.spawn_damage(unit.get_tree(), unit.get_combat_position(), amount):
		return
	var popup: DamagePopup = _DAMAGE_POPUP_SCENE.instantiate()
	popup.setup(amount)
	popup.global_position = unit.get_combat_position() + Vector2(0, -20)
	unit.get_tree().current_scene.add_child(popup)


func _spawn_immune_popup() -> void:
	if DamagePopup3D.spawn_immune(unit.get_tree(), unit.get_combat_position()):
		return
	var popup: DamagePopup = _DAMAGE_POPUP_SCENE.instantiate()
	popup.setup_immune()
	popup.global_position = unit.get_combat_position() + Vector2(0, -20)
	unit.get_tree().current_scene.add_child(popup)


func _spawn_heal_popup(amount: int) -> void:
	if DamagePopup3D.spawn_damage(unit.get_tree(), unit.get_combat_position(), amount, true):
		return
	var popup: DamagePopup = _DAMAGE_POPUP_SCENE.instantiate()
	popup.setup(amount, true)
	popup.global_position = unit.get_combat_position() + Vector2(0, -20)
	unit.get_tree().current_scene.add_child(popup)


func _uses_fireball() -> bool:
	if unit.data == null:
		return false
	var unit_id: String = unit.data.id
	return unit_id == "wizard" or unit_id == "dragon" or unit_id == "steambot"


func _process_attack(delta: float) -> void:
	unit._attack_timer -= delta
	var path_pos: Vector2 = Vector2.ZERO  # Ground feet / stand point for A*.
	var range_pos: Vector2 = Vector2.ZERO  # Combat aim point for range + shots.
	var target_alive: bool = false

	if unit._target_unit != null and is_instance_valid(unit._target_unit) and unit._target_unit._state != Unit.State.DEAD:
		if unit._target_unit.is_underground != unit.is_underground:
			# The target crossed the surface/underground boundary mid-chase
			# (a miner escaped down the shaft) — the chase can't follow.
			unit._clear_target()
			unit._set_state(Unit.State.IDLE, "target crossed layers")
			return
		path_pos = unit._target_unit.global_position
		range_pos = unit._target_unit.get_combat_position() if unit._target_unit.has_method("get_combat_position") else path_pos
		target_alive = true
	elif unit._target_building != null and is_instance_valid(unit._target_building) \
			and (unit._target_building.is_in_group("buildings") or unit._target_building.is_in_group("lanterns") \
			or unit._target_building.is_in_group("towers") or unit._target_building.is_in_group("walls") \
			or unit._target_building.is_in_group("lumber_camps")):
		# Measure range to the closest point on the building's body rect, not
		# its center, so melee units engage at the edge of the footprint.
		var rect: Rect2 = unit._target_building.call("get_bounds_rect")
		range_pos = unit._navigation._closest_point_on_rect(rect, unit.get_combat_position())
		path_pos = unit._navigation._building_stand_point(unit._target_building)
		target_alive = true
	else:
		unit._set_state(Unit.State.IDLE, "target lost")
		return

	# Fog of War: a unit target that slipped out of the team's vision breaks
	# the lock — you cannot chase what you cannot see (Revamp Phase 1).
	# Longbow archers (Revamp Phase 6) keep the lock and blind-fire into fog.
	if unit._target_unit != null and target_alive and not unit._vision._has_blind_fire() and not unit._target_unit.is_seen_by(unit.team):
		unit._clear_target()
		unit._set_state(Unit.State.IDLE, "target lost to fog")
		return

	# Defend leash: an auto-engaged holder that chased too far from its
	# standing point lets go and heads home. Explicit orders are never
	# leashed (_auto_engaged is only set by the idle auto-attack scan).
	if unit._auto_engaged and unit._hold_post and not unit.is_underground and unit._post_point != Vector2.ZERO:
		if unit.global_position.distance_to(unit._post_point) > unit._vision._defend_leash_range():
			unit._clear_target()
			unit._set_state(Unit.State.IDLE, "defend leash reached")
			return

	if unit.get_combat_position().distance_to(range_pos) > unit.data.attack_range:
		# Midfield leash: an auto-engaged chase ends at the central line —
		# the unit lets go and walks home instead of pursuing a fleeing enemy
		# into the enemy half. Only applies while actually chasing (in-range
		# fights at the line are not interrupted) and never to explicit
		# orders, stance marches, or rally hunts (_auto_engaged is only set
		# by the idle auto-attack scan).
		if unit._auto_engaged and unit._target_unit != null and not unit.is_underground \
				and unit._vision._is_enemy_half(unit.global_position):
			unit._clear_target()
			unit._set_state(Unit.State.IDLE, "midfield leash reached")
			return
		# Re-path only when there is no path or the destination has moved
		# significantly (moving unit targets), not every physics frame.
		if unit._path.is_empty() or unit._path[unit._path.size() - 1].distance_to(path_pos) > GridWorld.CELL_SIZE * 0.75:
			unit._navigation._repath(path_pos)
		if unit._path.is_empty():
			# A wall finished mid-march seals the route to a building target:
			# breach the wall instead of freezing. Unit chases just drop.
			if unit._target_building != null and unit._commands._breach_nearest_enemy_wall(unit._target_building):
				return
			unit._set_state(Unit.State.IDLE, "attack target unreachable")
			return
		unit._navigation._follow_path(delta)
		return

	unit._path.clear()
	# Ranged standoff: step back to re-establish distance before the next shot
	# whenever a threat slips inside the kite fraction of the attack range —
	# the current target, or any enemy melee unit closing in (so ranged units
	# never let melee reach them while firing at something else). Melee units
	# (attack_range <= 35) and building sieges are unaffected. Undead
	# (Necromancy) never kite — they shamble straight in. Gaps use combat
	# positions (air vs ground); kite steering still moves feet on the ground.
	if unit.data.attack_range > 35.0 and not unit.data.is_undead:
		# A steambot only minds what gets under its minimum range.
		var kite_limit: float = unit.data.min_range if unit.data.min_range > 0.0 \
			else unit.data.attack_range * Constants.UNIT_KITE_RANGE_FRACTION
		var threat_pos: Vector2 = Vector2.INF
		var threat_d2: float = INF
		if unit._target_unit != null:
			var target_d2: float = unit.combat_distance_squared_to(unit._target_unit)
			if target_d2 < kite_limit * kite_limit:
				threat_pos = path_pos
				threat_d2 = target_d2
		var melee: Unit = unit._vision._nearest_melee_threat(kite_limit)
		if melee != null and unit.combat_distance_squared_to(melee) < threat_d2:
			threat_pos = melee.global_position
		elif unit._target_building != null and unit.get_combat_position().distance_to(range_pos) < unit.data.min_range:
			threat_pos = range_pos
		if threat_pos != Vector2.INF:
			unit._navigation._kite_away_from(threat_pos, delta)
	if unit._attack_timer <= 0 and unit.data.min_range > 0.0 and unit._target_unit != null \
			and unit.get_combat_position().distance_to(range_pos) < unit.data.min_range:
		# Too close for a steambot: shell somebody further off meanwhile.
		var other: Unit = unit._vision._pick_splash_target(unit.data.attack_range)
		if other != null:
			unit._target_unit = other
			range_pos = other.get_combat_position()
	if unit._attack_timer <= 0 and unit.get_combat_position().distance_to(range_pos) >= unit.data.min_range:
		var cooldown: float = unit.data.attack_cooldown
		# Berserk (Brute): a wounded swordsman attacks 40% faster.
		cooldown = unit._abilities.apply_berserk_cdr(cooldown)
		unit._attack_timer = cooldown
		# Mana Burn debuff (Arcane dragon) dampens this hit, then wears off.
		var hit_damage: int = roundi(unit.data.damage_per_hit * unit._abilities.consume_mana_burn())
		# Rune Blade (Arcane): the first hit of each engagement deals +50%.
		hit_damage = unit._abilities.apply_rune_blade(hit_damage)
		# Ambush (Wild): the first strike out of hiding hits harder.
		if unit._target_unit != null:
			hit_damage = unit._abilities.apply_ambush(hit_damage)
		unit._has_hit_this_engagement = true
		# Surface War (Revamp Phase 6): fighters deal bonus damage on the surface.
		if unit.data.is_fighter and not unit.is_underground and ResearchManager.has_branch(unit.team, "surface_war"):
			hit_damage = roundi(hit_damage * Constants.SURFACE_WAR_DMG_MULT)
		# Siege Master (Revamp Phase 6): swordsmen deal bonus damage to buildings.
		if unit._target_building != null and unit.data.id == "swordsman" and ResearchManager.has_branch(unit.team, "siege_master"):
			hit_damage = roundi(hit_damage * Constants.SIEGE_MASTER_BUILDING_DMG_MULT)
		if unit._target_building != null:
			hit_damage = roundi(hit_damage * unit.data.structure_damage_mult)
		if unit.data.id == "oracle":
			unit.signature.fire_beam(range_pos, hit_damage)
		elif unit.data.attack_range <= 35.0:
			# Melee
			AudioManager.play("sword", unit.global_position, -8.0)
			# 3D shell: slash arc + sparks at the struck point (no-op in 2D).
			ProjectileProxies3D.melee_hit(unit.get_tree(), unit.get_combat_position(), range_pos)
			if unit._target_unit != null:
				unit._target_unit.take_damage(hit_damage, unit)
			elif unit._target_building != null:
				unit._target_building.call("take_damage", hit_damage)
		else:
			# Ranged projectile: aim at the point the range was measured to
			# (the enemy unit, or the closest point on the building's rect).
			_spawn_projectile(range_pos, hit_damage)
			# Volley (Industrial archer): nearby archers join the shot.
			unit._abilities.try_volley(range_pos)


func _spawn_projectile(target_pos: Vector2, hit_damage: int = -1) -> void:
	var fireball: bool = _uses_fireball()
	var spawn_pos: Vector2 = unit.get_combat_position()
	AudioManager.play("blast" if fireball else "bow", spawn_pos, -6.0)
	if fireball:
		# 3D shell: cast flare at the caster's hands (no-op in 2D).
		var dragon: bool = unit.data.id == "dragon"
		var flare := Color(1.0, 0.45, 0.1) if dragon else Color(1.0, 0.62, 0.22)
		if dragon and unit._faction != null and unit._faction.dragon_poison_breath:
			flare = ProjectileProxies3D.POISON_COLOR
		if unit.data.id == "steambot":
			flare = ProjectileProxies3D.SHELL_COLOR
		ProjectileProxies3D.cast_flash(unit.get_tree(), spawn_pos, flare)
	var proj: Node2D = _PROJECTILE_SCENE.instantiate()
	proj.position = spawn_pos
	proj.set("team", unit.team)
	proj.set("damage", hit_damage if hit_damage >= 0 else roundi(unit.data.damage_per_hit))
	proj.set("is_fireball", fireball)
	# Dragons breathe fire: same splash as a fireball, flame-breath visuals.
	proj.set("is_dragon_flame", unit.data.id == "dragon")
	proj.set("is_shell", unit.data.id == "steambot")
	proj.set("speed", unit.data.projectile_speed)
	proj.set("aoe_radius", unit.data.aoe_radius)
	proj.set("target_position", target_pos)
	proj.set("source", unit)
	# Arcane Shot (Arcane archer): every 8s an arrow pierces through the first
	# target and strikes a second enemy behind it.
	unit._abilities.apply_arcane_shot_to_projectile(proj)
	# Try to find the actual target node for homing.
	if unit.data.id == "steambot" and unit._target_unit != null:
		# A shell does not turn: it goes where the target is heading.
		proj.set("target_position", unit.signature.lead(unit._target_unit))
	elif unit._target_unit != null and is_instance_valid(unit._target_unit):
		proj.set("homing_target", unit._target_unit)
	elif unit._target_building != null and is_instance_valid(unit._target_building):
		proj.set("homing_building", unit._target_building)
	unit.get_node("/root/Main/Projectiles").add_child(proj)
