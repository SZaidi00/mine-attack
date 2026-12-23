class_name UnitSignature
extends RefCounted

## What makes each faction's signature unit special (Constants.SIGNATURE_UNITS):
##   Prism (Arcane)      a beam that burns hotter the longer it stays on a target
##   Mammoth (Brute)     charges, then slams everyone around it
##   Mortar (Industrial) shells aimed ahead of moving targets; min_range
##   Treant (Wild)       roots enemies, heals near trees, becomes trees

var unit: Unit

## Prism: hits in a row on `_heat_target` (instance id), and what the 3D model
## draws: the beam's end while `beam_left` runs.
var heat: int = 0
var beam_to: Vector2 = Vector2.ZERO
var beam_left: float = 0.0
var _heat_target: int = 0
## Mammoth: seconds left of the running charge (0 = none), and until the next.
var charge_left: float = 0.0
var _charge_wait: float = 0.0
## Treant.
var _root_wait: float = 0.0
var _heal_clock: float = 0.0


func _init(u: Unit) -> void:
	unit = u


func process(delta: float) -> void:
	match unit.data.id:
		"prism":
			beam_left = maxf(0.0, beam_left - delta)
			if unit._state != Unit.State.ATTACK:
				heat = 0
		"mammoth":
			_process_charge(delta)
		"treant":
			_process_treant(delta)


func scale_incoming(amount: int, attacker: Node2D) -> int:
	if unit.data.id != "treant" or not (attacker is Unit) or attacker.data == null:
		return amount
	var dragon: bool = attacker.data.id == "dragon"
	var burns: bool = attacker.data.id == "wizard" or (dragon and not (attacker._faction != null and attacker._faction.dragon_poison_breath))
	return roundi(amount * Constants.TREANT_FIRE_MULT) if burns else amount


func on_death() -> void:
	if unit.data.id == "treant" and not unit.is_underground:
		unit._grid.forest.sprout_around(unit._grid.world_to_grid(unit.global_position), Constants.TREANT_SPROUTS)


# ─── Prism ───

func heat_mult() -> float:
	return minf(1.0 + Constants.PRISM_HEAT_STEP * heat, Constants.PRISM_HEAT_MAX)


## One beat of the beam: hits at once, whatever stands between.
func fire_beam(to: Vector2, hit_damage: int) -> void:
	var target: Node2D = unit._target_unit if unit._target_unit != null else unit._target_building
	if target.get_instance_id() != _heat_target:
		_heat_target = target.get_instance_id()
		heat = 0
		AudioManager.play("blast", unit.get_combat_position(), -12.0)
	var damage: int = roundi(hit_damage * heat_mult())
	heat += 1
	beam_to = to
	beam_left = unit.data.attack_cooldown + 0.1
	if target is Unit:
		target.take_damage(damage, unit)
	else:
		target.call("take_damage", damage)


# ─── Mammoth ───

func _process_charge(delta: float) -> void:
	_charge_wait -= delta
	var target: Vector2 = _target_point()
	if charge_left > 0.0:
		charge_left -= delta
		var gap: float = unit.get_combat_position().distance_to(target) if target != Vector2.INF else INF
		if gap <= unit.data.attack_range:
			_end_charge()
			_slam()
		elif charge_left <= 0.0 or target == Vector2.INF:
			_end_charge()
		return
	if _charge_wait > 0.0 or target == Vector2.INF or unit._slow_timer > 0.0 or unit.is_underground:
		return
	var dist: float = unit.get_combat_position().distance_to(target)
	if dist >= Constants.MAMMOTH_CHARGE_MIN_PX and dist <= Constants.MAMMOTH_CHARGE_MAX_PX:
		charge_left = Constants.MAMMOTH_CHARGE_SEC
		_charge_wait = Constants.MAMMOTH_CHARGE_COOLDOWN
		unit.data.speed = unit._base_speed * Constants.MAMMOTH_CHARGE_SPEED


func _end_charge() -> void:
	charge_left = 0.0
	unit.data.speed = unit._base_speed


## Where the unit or structure under attack can be hit (INF: not attacking).
func _target_point() -> Vector2:
	if unit._state != Unit.State.ATTACK:
		return Vector2.INF
	if is_instance_valid(unit._target_unit):
		return unit._target_unit.get_combat_position()
	if is_instance_valid(unit._target_building):
		return unit._navigation._closest_point_on_rect(unit._target_building.call("get_bounds_rect"), unit.get_combat_position())
	return Vector2.INF


func _slam() -> void:
	var at: Vector2 = unit.global_position
	var damage: int = roundi(unit.data.damage_per_hit * Constants.MAMMOTH_SLAM_DAMAGE_MULT)
	AudioManager.play("blast", at, -4.0)
	ProjectileProxies3D.cast_flash(unit.get_tree(), at, Color(0.9, 0.8, 0.65))
	for foe: Unit in Unit.foes(unit.get_tree(), unit.team).duplicate():
		if foe._state == Unit.State.DEAD or foe.is_underground != unit.is_underground or foe.get_flight_altitude() > 0.0 \
				or foe.global_position.distance_to(at) > Constants.MAMMOTH_SLAM_RADIUS_PX:
			continue
		foe.take_damage(damage, unit)
		if foe._state == Unit.State.DEAD:
			continue
		foe._stun_timer = maxf(foe._stun_timer, Constants.MAMMOTH_SLAM_STUN_SEC)
		var away: Vector2 = (foe.global_position - at).normalized() * Constants.MAMMOTH_SLAM_PUSH_PX
		if foe._navigation._is_walkable_point(foe.global_position + away):
			foe.global_position += away
	if is_instance_valid(unit._target_building):
		unit._target_building.call("take_damage", roundi(damage * unit.data.structure_damage_mult))


# ─── Mortar ───

## Where a target will be when a shell gets there, if it keeps walking its way.
## Turning aside in time dodges the shell.
func lead(target: Unit) -> Vector2:
	var at: Vector2 = target.get_combat_position()
	var steps: float = target.data.speed * target._slow_mult * target.march_pace \
			* unit.get_combat_position().distance_to(at) / unit.data.projectile_speed
	if target._stun_timer > 0.0:
		return at
	for i in range(target._path_index, target._path.size()):
		var leg: float = at.distance_to(target._path[i])
		if leg >= steps:
			return at.move_toward(target._path[i], steps)
		at = target._path[i]
		steps -= leg
	return at


# ─── Treant ───

func _process_treant(delta: float) -> void:
	_root_wait -= delta
	if _root_wait <= 0.0 and unit._state == Unit.State.ATTACK:
		_root_wait = Constants.TREANT_ROOT_COOLDOWN if grow_roots() > 0 else 0.5
	_heal_clock += delta
	if _heal_clock < 1.0:
		return
	_heal_clock = 0.0
	if unit.hp < unit.data.max_hp and not unit.is_poisoned() and not unit.is_underground \
			and unit._grid.forest.gives_cover(unit._grid.world_to_grid(unit.global_position)):
		unit.hp = mini(unit.hp + Constants.TREANT_HEAL_PER_SEC, unit.data.max_hp)
		unit.queue_redraw()


## Holds the closest enemies in place; they can still fight. Returns how many.
func grow_roots() -> int:
	var near: Array[Unit] = []
	var at: Vector2 = unit.global_position
	for foe: Unit in Unit.foes(unit.get_tree(), unit.team):
		if foe._state != Unit.State.DEAD and foe.is_underground == unit.is_underground and foe.get_flight_altitude() <= 0.0 \
				and foe.global_position.distance_to(at) <= Constants.TREANT_ROOT_RADIUS_PX and foe.is_seen_by(unit.team):
			near.append(foe)
	near.sort_custom(func(a: Unit, b: Unit) -> bool:
		return a.global_position.distance_squared_to(at) < b.global_position.distance_squared_to(at))
	for foe: Unit in near.slice(0, Constants.TREANT_ROOT_TARGETS):
		foe.apply_slow(0.0, Constants.TREANT_ROOT_SEC)
		ProjectileProxies3D.cast_flash(unit.get_tree(), foe.global_position, Color(0.45, 0.75, 0.25))
	return mini(near.size(), Constants.TREANT_ROOT_TARGETS)
