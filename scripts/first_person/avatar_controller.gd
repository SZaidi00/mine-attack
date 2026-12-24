class_name AvatarController
extends RefCounted

## The player's body in first-person mode: movement, mining, fighting and
## abilities for one Unit flagged `avatar`.
##
## Sim side only. It never reads input or the camera: FirstPersonDirector (or
## a test, or a bot) hands it a facing and calls move()/primary()/secondary().
## The Unit itself still owns HP, burns, stuns, regen and death, but its state
## machine and AI are off (see `avatar` in unit.gd).

signal struck(kind: StringName, target: Node2D)  # &"rock", &"unit", &"structure", &"air"
signal fired(kind: StringName)
signal bounty_earned(amount: int, reason: String)
signal bag_full
signal notice(text: String)

const _PROJECTILE_SCENE: PackedScene = preload("res://scenes/projectile.tscn")
const NO_CELL := Vector2i(-9999, -9999)
## Aim help: how far off the crosshair (radians) a shot or a swing still
## counts. Melee is generous; ranged only forgives a body's width.
const MELEE_CONE: float = 0.85
const RANGED_CONE: float = 0.075

var unit: Unit
var class_id: String = "miner"
var stats: Dictionary = {}
var pick_level: int = 1
var weapon_level: int = 1

## Where the player looks: unit vector in the ground plane, plus pitch
## (radians, up positive).
var facing: Vector2 = Vector2.RIGHT
var pitch: float = 0.0

var stamina: float = Constants.FP_STAMINA_SEC
var cooldown: float = 0.0
var alt_cooldown: float = 0.0
var alt_held: bool = false
var moving: bool = false
var sprinting: bool = false
var kills: int = 0
var structure_damage: int = 0
var _winded: bool = false
var _dive_timer: float = 0.0
var _siege_accum: float = 0.0
var _notice_timer: float = 0.0


func setup(u: Unit, id: String, level: int, gear: Dictionary = {}) -> void:
	unit = u
	class_id = id
	stats = Constants.FP_CLASSES[id]
	pick_level = level
	weapon_level = int(gear.get("weapon", 1))


func is_alive() -> bool:
	return unit != null and is_instance_valid(unit) and unit._state != Unit.State.DEAD


func is_miner() -> bool:
	return class_id == "miner"


## Unit data for a class: the shipped resource (so names, art and flags match)
## with the avatar's own numbers on top.
static func build_data(id: String, level: int, gear: Dictionary = {}) -> UnitData:
	var data: UnitData = (load("res://scripts/resources/units/%s.tres" % id) as UnitData).duplicate(true)
	var s: Dictionary = Constants.FP_CLASSES[id]
	data.max_hp = roundi(s.hp * Constants.FP_GEAR_MULT[int(gear.get("armor", 1))])
	data.speed = float(s.speed)
	data.damage_per_hit = float(s.damage) * Constants.FP_GEAR_MULT[int(gear.get("weapon", 1))]
	data.attack_range = float(s.range)
	data.attack_cooldown = float(s.cooldown)
	data.aoe_radius = float(s.aoe)
	data.population = 0
	if data.is_miner:
		apply_pick(data, level)
	return data


## Put on newly bought gear. Stronger armor adds the health it brings and
## heals nothing else.
func wear_gear(gear: Dictionary) -> void:
	var fresh: UnitData = build_data(class_id, pick_level, gear)
	weapon_level = int(gear.get("weapon", 1))
	unit.data.damage_per_hit = fresh.damage_per_hit
	unit.hp += fresh.max_hp - unit.data.max_hp
	unit.data.max_hp = fresh.max_hp


static func apply_pick(data: UnitData, level: int) -> void:
	data.miner_level = level
	data.carry_capacity = Constants.FP_PICK_CARRY[level]
	data.mining_damage = Constants.FP_PICK_DAMAGE[level]


## Per-frame upkeep: cooldowns, stamina, personal space.
func tick(delta: float) -> void:
	if not is_alive():
		return
	cooldown = maxf(0.0, cooldown - delta)
	alt_cooldown = maxf(0.0, alt_cooldown - delta)
	_dive_timer = maxf(0.0, _dive_timer - delta)
	_notice_timer = maxf(0.0, _notice_timer - delta)
	if not sprinting:
		stamina = minf(Constants.FP_STAMINA_SEC, stamina + Constants.FP_STAMINA_REGEN * delta)
		if _winded and stamina > Constants.FP_STAMINA_SEC * 0.35:
			_winded = false
	unit.avatar_damage_mult = Constants.FP_BLOCK_DAMAGE_MULT if is_blocking() else 1.0
	_keep_personal_space(delta)


func is_blocking() -> bool:
	return alt_held and class_id == "swordsman"


func is_aiming() -> bool:
	return alt_held and class_id == "archer"


func is_diving() -> bool:
	return _dive_timer > 0.0


# ---------- Movement ----------

## Walk toward `dir` (ground plane, length 0-1) for this frame.
func move(dir: Vector2, sprint: bool, delta: float) -> void:
	moving = false
	sprinting = false
	if not is_alive() or unit._stun_timer > 0.0 or not GameManager.game_active:
		return
	if is_diving():
		dir = facing
	if dir.length_squared() < 0.0001:
		return
	moving = true
	var speed: float = float(stats.speed) * unit._slow_mult
	if is_diving():
		speed *= Constants.FP_DIVE_SPEED_MULT
	elif is_blocking():
		speed *= Constants.FP_BLOCK_SPEED_MULT
	elif is_aiming():
		speed *= Constants.FP_AIM_SPEED_MULT
	elif sprint and not _winded and stamina > 0.0:
		sprinting = true
		speed *= Constants.FP_SPRINT_MULT
		stamina -= delta
		if stamina <= 0.0:
			stamina = 0.0
			_winded = true
	_slide(dir.limit_length(1.0) * speed * delta)


## Move with wall sliding: each axis is tried on its own, in steps short
## enough that a slow frame cannot tunnel through a wall.
func _slide(motion: Vector2) -> void:
	var steps: int = maxi(1, ceili(motion.length() / (Constants.FP_BODY_RADIUS * 0.8)))
	var part: Vector2 = motion / float(steps)
	for i in range(steps):
		var at: Vector2 = unit.global_position
		if can_stand(at + part):
			unit.global_position = at + part
		elif can_stand(at + Vector2(part.x, 0.0)):
			unit.global_position = at + Vector2(part.x, 0.0)
		elif can_stand(at + Vector2(0.0, part.y)):
			unit.global_position = at + Vector2(0.0, part.y)
		else:
			return


## True when the body fits at `pos` on the layer the avatar is on. A body
## that is already stuck (a wall was built on top of it) may always move, so
## nothing can trap the player.
func can_stand(pos: Vector2) -> bool:
	return _fits(pos) or not _fits(unit.global_position)


func _fits(pos: Vector2) -> bool:
	var r: float = Constants.FP_BODY_RADIUS
	for off: Vector2 in [Vector2(-r, -r), Vector2(r, -r), Vector2(-r, r), Vector2(r, r)]:
		var cell: Vector2i = unit._grid.world_to_grid(pos + off)
		if (cell.y > GridWorld.Y_MIN) != unit.is_underground or not unit._grid.is_walkable(cell):
			return false
	return true


## Bodies push the avatar out instead of standing inside the camera.
func _keep_personal_space(delta: float) -> void:
	if unit.get_flight_altitude() > 0.0:
		return
	var push := Vector2.ZERO
	for other: Unit in Unit.roster(unit.get_tree()):
		if other == unit or other._state == Unit.State.DEAD or other.is_underground != unit.is_underground \
				or other.get_flight_altitude() > 0.0:
			continue
		var gap: Vector2 = unit.global_position - other.global_position
		var d: float = gap.length()
		if d < 17.0:
			push += (gap / d if d > 0.01 else -facing) * (1.0 - d / 17.0)
	if push != Vector2.ZERO:
		_slide(push.limit_length(1.0) * 90.0 * delta)


# ---------- Primary action (left mouse) ----------

## Swing or shoot. Hold-friendly: does nothing while cooling down. Returns
## true when an action happened.
func primary() -> bool:
	if not is_alive() or cooldown > 0.0 or unit._stun_timer > 0.0 or is_blocking() \
			or not GameManager.game_active:
		return false
	if is_ranged():
		_shoot()
		return true
	var target: Node2D = find_target(float(stats.range), MELEE_CONE)
	if target != null:
		cooldown = float(stats.cooldown)
		_strike(target)
		return true
	if is_miner():
		var tree: Vector2i = aim_tree()
		return _chop(tree) if tree != NO_CELL else _dig()
	cooldown = float(stats.cooldown)
	struck.emit(&"air", null)
	return true


func is_ranged() -> bool:
	return float(stats.range) > 60.0


func _hit_damage() -> int:
	var damage: float = float(stats.damage) * Constants.FP_GEAR_MULT[weapon_level] * unit._abilities.consume_mana_burn()
	# The commander's fighter upgrades are the whole army's, the player's too.
	if not is_miner():
		damage *= 1.0 + 0.15 * float(maxi(0, EconomyManager.get_fighter_level(unit.team, class_id) - 1))
	return maxi(1, roundi(damage))


func _strike(target: Node2D) -> void:
	var damage: int = _hit_damage()
	AudioManager.play("sword", unit.global_position, -6.0)
	if target is Unit:
		var victim := target as Unit
		victim.take_damage(damage, unit)
		struck.emit(&"unit", victim)
		_credit_kill(victim)
	else:
		hit_structure(target, damage if class_id == "swordsman" else roundi(damage * Constants.FP_STRUCTURE_DAMAGE_MULT))
		struck.emit(&"structure", target)


## Damage a structure and pay for it. Also called when an arrow lands.
func hit_structure(target: Node2D, damage: int) -> void:
	if target == null or not is_instance_valid(target) or not target.has_method("take_damage"):
		return
	var before: float = _structure_hp(target)
	target.call("take_damage", maxi(1, damage))
	var dealt: float = before - _structure_hp(target)
	if target.is_in_group("buildings") or dealt > 0.0:
		structure_damage += int(maxf(0.0, dealt))
	if target.is_in_group("buildings"):
		_siege_accum += maxf(0.0, dealt) * Constants.FP_SIEGE_COIN_PER_DAMAGE
		if _siege_accum >= 1.0:
			var whole: int = int(_siege_accum)
			_siege_accum -= whole
			bounty_earned.emit(whole, "")
	elif before > 0.0 and _structure_hp(target) <= 0.0:
		bounty_earned.emit(Constants.FP_STRUCTURE_BOUNTY, "Structure destroyed")


static func _structure_hp(target: Node2D) -> float:
	if not is_instance_valid(target):
		return 0.0
	var value: Variant = target.get("_hp")
	if value == null:
		value = target.get("hp")
	return float(value) if value != null else 0.0


## Pay the bounty when `victim` just died to the avatar.
func _credit_kill(victim: Unit) -> void:
	if victim._state != Unit.State.DEAD:
		return
	kills += 1
	var id: String = victim.data.id
	bounty_earned.emit(int(Constants.FP_BOUNTY.get(id, 8)), "%s down" % id.capitalize())


func _shoot() -> void:
	cooldown = float(stats.cooldown)
	var reach: float = float(stats.range)
	var target: Node2D = find_target(reach, RANGED_CONE)
	var damage: int = _hit_damage()
	if is_aiming():
		damage = roundi(damage * Constants.FP_AIM_DAMAGE_MULT)
	var fireball: bool = class_id != "archer"
	var from: Vector2 = unit.get_combat_position()
	AudioManager.play("blast" if fireball else "bow", from, -6.0)
	var proj: Node2D = _PROJECTILE_SCENE.instantiate()
	proj.position = from
	proj.set("team", unit.team)
	proj.set("damage", damage)
	proj.set("is_fireball", fireball)
	proj.set("is_dragon_flame", class_id == "dragon")
	proj.set("speed", maxf(unit.data.projectile_speed, 420.0))
	proj.set("aoe_radius", float(stats.aoe))
	proj.set("source", unit)
	proj.set("target_position", _shot_landing(reach))
	if target is Unit:
		proj.set("homing_target", target)
	elif target != null:
		proj.set("target_position", _closest_point(target))
		proj.set("struck_structure", target)
	proj.connect("landed", _on_shot_landed)
	unit.get_node("/root/Main/Projectiles").add_child(proj)
	fired.emit(&"arrow" if not fireball else (&"flame" if class_id == "dragon" else &"fireball"))


## Where an unaimed shot comes down: along the look direction, closer when
## the player looks at the ground.
func _shot_landing(reach: float) -> Vector2:
	var distance: float = reach
	if pitch < -0.02:
		var eye_px: float = float(stats.eye) * 100.0 + unit.get_flight_altitude()
		distance = minf(reach, eye_px / tan(-pitch))
	return unit.global_position + facing * distance


## The projectile reports what it hit (see projectile.gd `landed`).
func _on_shot_landed(victims: Array, structure: Node2D, damage: int) -> void:
	if unit == null or not is_instance_valid(unit):
		return
	for victim in victims:
		if is_instance_valid(victim) and victim is Unit:
			struck.emit(&"unit", victim)
			_credit_kill(victim)
	if structure != null and is_instance_valid(structure):
		hit_structure(structure, roundi(damage * Constants.FP_STRUCTURE_DAMAGE_MULT))
		struck.emit(&"structure", structure)


# ---------- Targeting ----------

## Best enemy unit or structure in reach near the crosshair, or null.
func find_target(reach: float, cone: float) -> Node2D:
	var best: Node2D = null
	var best_score: float = INF
	var from: Vector2 = unit.global_position
	var eye: float = float(stats.eye) * 100.0 + unit.get_flight_altitude()
	var melee: bool = not is_ranged()
	for other: Unit in Unit.roster(unit.get_tree()):
		if other.team == unit.team or other._state == Unit.State.DEAD or other.is_underground != unit.is_underground:
			continue
		if not other.can_be_damaged_by(unit) or not other.is_seen_by(unit.team):
			continue
		var gap: Vector2 = other.global_position - from
		var d: float = gap.length()
		if d > reach:
			continue
		var yaw_off: float = absf(facing.angle_to(gap)) if d > 1.0 else 0.0
		# A body covers a wider angle up close.
		var slack: float = cone + atan2(11.0, maxf(d, 11.0))
		if yaw_off > slack:
			continue
		var off: float = yaw_off
		if not melee:
			var body: float = 24.0 + other.get_flight_altitude()
			var pitch_off: float = absf(pitch - atan2(body - eye, maxf(d, 1.0)))
			if pitch_off > cone + atan2(26.0, maxf(d, 26.0)):
				continue
			off = maxf(off, pitch_off)
		var score: float = off * 3.0 + d / reach
		if score < best_score:
			best_score = score
			best = other
	if best != null:
		return best
	return _structure_ahead(reach)


## First enemy structure the look ray crosses within `reach`.
func _structure_ahead(reach: float) -> Node2D:
	if unit.is_underground:
		return null
	var best: Node2D = null
	var best_d: float = INF
	for group: StringName in Structure.GROUPS + [&"buildings"]:
		for s: Node2D in unit.get_tree().get_nodes_in_group(group):
			if s.get("team") == unit.team or not s.has_method("take_damage"):
				continue
			if s.has_method("is_built") and not s.call("is_built"):
				continue
			var rect: Rect2 = (s.call("get_bounds_rect") as Rect2) if s.has_method("get_bounds_rect") \
				else Rect2(s.global_position - Vector2(16, 16), Vector2(32, 32))
			var d: float = ray_to_rect(unit.global_position, facing, rect.grow(8.0))
			if d <= reach and d < best_d:
				best_d = d
				best = s
	return best


## Distance along a ray to a rect (0 inside it, INF on a miss).
static func ray_to_rect(from: Vector2, dir: Vector2, rect: Rect2) -> float:
	var near: float = 0.0
	var far: float = INF
	for axis in range(2):
		if absf(dir[axis]) < 0.0001:
			if from[axis] < rect.position[axis] or from[axis] > rect.end[axis]:
				return INF
			continue
		var a: float = (rect.position[axis] - from[axis]) / dir[axis]
		var b: float = (rect.end[axis] - from[axis]) / dir[axis]
		near = maxf(near, minf(a, b))
		far = minf(far, maxf(a, b))
	return near if near <= far else INF


func _closest_point(structure: Node2D) -> Vector2:
	if not structure.has_method("get_bounds_rect"):
		return structure.global_position
	var rect: Rect2 = structure.call("get_bounds_rect")
	return unit.global_position + facing * minf(ray_to_rect(unit.global_position, facing, rect.grow(4.0)), float(stats.range))


# ---------- Mining ----------

## The rock cell in front of the miner, or NO_CELL.
func aim_cell() -> Vector2i:
	if not is_alive() or not is_miner():
		return NO_CELL
	if not unit.is_underground:
		return _aim_crater_rock()
	var d: float = 0.0
	while d <= Constants.FP_MINE_REACH_PX:
		var cell: Vector2i = unit._grid.world_to_grid(unit.global_position + facing * d)
		if cell.y <= GridWorld.Y_MIN:
			return NO_CELL
		if unit._grid.has_cell(cell) and unit._grid.is_solid(cell):
			return cell
		d += 3.0
	return NO_CELL


## Gold rocks lie on the ground only in the round map's crater.
func _aim_crater_rock() -> Vector2i:
	var rocks: Array[Vector2i] = GridWorld.layout.surface_gold()
	var d: float = 0.0
	while d <= Constants.FP_MINE_REACH_PX and not rocks.is_empty():
		var cell: Vector2i = unit._grid.world_to_grid(unit.global_position + facing * d)
		if cell in rocks and unit._grid.get_cell(cell).type == GridWorld.CellType.ORE:
			return cell
		d += 3.0
	return NO_CELL


## The tree in front of the miner on the surface, or NO_CELL.
func aim_tree(reach: float = Constants.FP_MINE_REACH_PX) -> Vector2i:
	if not is_alive() or not is_miner() or unit.is_underground:
		return NO_CELL
	var d: float = 0.0
	while d <= reach:
		var cell: Vector2i = unit._grid.world_to_grid(unit.global_position + facing * d)
		if unit._grid.forest.has_tree(cell):
			return cell
		d += 6.0
	return NO_CELL


## Gold and wood share the pack.
func pack_load() -> int:
	return unit.carried_coin + unit.carried_timber


func pack_size() -> int:
	return unit.bag_size()


func _chop(cell: Vector2i) -> bool:
	unit.works_surface_gold = false
	cooldown = 1.0 / Constants.FP_SWINGS_PER_SEC
	var problem: String = ""
	if unit._grid.forest.is_burning(cell):
		problem = "Too hot. Wait until the fire is out"
	elif pack_load() >= pack_size():
		bag_full.emit()
		problem = "Your pack is full. Take it to the keep"
	if problem != "":
		_say(problem)
		struck.emit(&"air", null)
		return true
	var room: int = pack_size() - pack_load()
	unit.carried_timber += unit._grid.forest.chop(cell, mini(room, Constants.FP_CHOP_WOOD[unit.data.miner_level]))
	AudioManager.play("pickaxe", unit.global_position, -10.0)
	struck.emit(&"wood", null)
	return true


## Why a cell cannot be dug ("" when it can).
func dig_problem(cell_pos: Vector2i) -> String:
	var cell: GridWorld.Cell = unit._grid.get_cell(cell_pos)
	if cell == null:
		return "Nothing to dig"
	if cell.type == GridWorld.CellType.LAVA:
		return "Lava"
	if not GridMining._is_diggable_type(cell.type) and not unit._grid.is_central_wall(cell_pos):
		return "Too hard to dig"
	if unit.data.miner_level < cell.miner_level_required:
		return "Needs a level %d pick" % cell.miner_level_required if cell.miner_level_required <= 3 else "Too hard to dig"
	return ""


func _dig() -> bool:
	cooldown = 1.0 / Constants.FP_SWINGS_PER_SEC
	var target: Vector2i = aim_cell()
	if target == NO_CELL:
		struck.emit(&"air", null)
		return true
	var problem: String = dig_problem(target)
	if problem != "":
		_say(problem)
		struck.emit(&"air", null)
		return true
	unit.works_surface_gold = not unit.is_underground
	if pack_load() >= pack_size():
		bag_full.emit()
		# Keep digging for the tunnel, but the gold would be lost: refuse ore.
		var cell: GridWorld.Cell = unit._grid.get_cell(target)
		if cell.coin_remaining > 0:
			_say("Your pack is full. Take it to the keep")
			struck.emit(&"air", null)
			return true
	var coin: int = unit._grid.damage_cell(target, unit.data.mining_damage, unit.data.miner_level)
	AudioManager.play("pickaxe", unit.global_position, -8.0)
	unit.carried_coin += clampi(coin, 0, maxi(0, pack_size() - pack_load()))
	unit._mine_hit_flash = 0.08
	struck.emit(&"rock", null)
	return true


func _say(text: String) -> void:
	if _notice_timer > 0.0:
		return
	_notice_timer = 1.6
	notice.emit(text)


# ---------- Secondary action (right mouse) ----------

## Press of the class ability. Block and Steady aim are holds (alt_held);
## the others fire once and go on cooldown.
func secondary() -> bool:
	if not is_alive() or alt_cooldown > 0.0 or unit._stun_timer > 0.0 or not GameManager.game_active:
		return false
	match class_id:
		"miner":
			if not unit.is_underground:
				_say("Prospect only works in the mine")
				return false
			var found: int = unit._grid.reveal_ore_in_radius(
				unit._grid.world_to_grid(unit.global_position), Constants.FP_PROSPECT_RADIUS, unit.team)
			_say("Gold nearby" if found > 0 else "No new gold nearby")
			AudioManager.play("click", unit.global_position)
		"wizard":
			if not _blink():
				return false
		"dragon":
			_dive_timer = Constants.FP_DIVE_SEC
			AudioManager.play("bow", unit.global_position, -4.0)
		_:
			return false
	alt_cooldown = float(stats.alt_cooldown)
	return true


func _blink() -> bool:
	var d: float = Constants.FP_BLINK_PX
	while d >= 32.0:
		if _fits(unit.global_position + facing * d):
			unit.global_position += facing * d
			AudioManager.play("blast", unit.global_position, -12.0)
			return true
		d -= 16.0
	return false
