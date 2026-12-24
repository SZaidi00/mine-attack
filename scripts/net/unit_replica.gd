class_name UnitReplica
extends RefCounted

## A guest's copy of a unit. The host's reports (UnitRecord) come ten times a
## second; between them the copy glides on, its timers run, and what the reports
## imply is played: blows, wounds, the player's alarm. It decides nothing.

## Further than this between two reports is a jump (blink, a remote shaft).
const JUMP: float = GridWorld.CELL_SIZE * 4.0
## Reports are a tick apart; a little slack hides uneven arrival.
const GLIDE_SEC: float = 0.13

var unit: Unit
var _from: Vector2
var _to: Vector2
var _glide: float = 1.0
var _strikes: int = -1
var _charging: bool = false


func _init(u: Unit) -> void:
	unit = u
	_from = u.global_position
	_to = u.global_position


func process(delta: float) -> void:
	unit.visible = true
	unit.modulate.a = 0.55 if unit.concealed else 1.0
	if not GameManager.game_active:
		return
	if _glide < 1.0:
		_glide = minf(1.0, _glide + delta / GLIDE_SEC)
		unit.global_position = _from.lerp(_to, _glide)
	unit._hit_flash_timer = maxf(0.0, unit._hit_flash_timer - delta)
	# Never past zero: the next blow, and with it the timer, is the host's call.
	unit._attack_timer = maxf(0.0, unit._attack_timer - delta)
	if unit._state == Unit.State.MINE or unit._state == Unit.State.CHOP:
		unit._mine_timer -= delta
		if unit._mine_timer <= 0.0:
			unit._mine_timer = UnitModel3D._swing_period(unit)
	if unit.signature != null:
		unit.signature.beam_left = maxf(0.0, unit.signature.beam_left - delta)
		unit.signature.charge_left = 0.1 if _charging else 0.0
	if unit.data.flight_altitude > 0.0:
		unit._sync_flight_visuals()


func move_to(at: Vector2) -> void:
	if unit.global_position.distance_to(at) > JUMP:
		_glide = 1.0
		unit.global_position = at
	else:
		_from = unit.global_position
		_glide = 0.0
	_to = at


## A whole record; `data` holds it from `offset` on.
func read(data: PackedByteArray, offset: int) -> void:
	var flags: int = data.decode_u16(offset + 6)
	var first: bool = _strikes < 0
	unit.is_underground = flags & UnitRecord.Flag.UNDERGROUND != 0
	unit.concealed = flags & UnitRecord.Flag.CONCEALED != 0
	unit._combat.poison_left = 1.0 if flags & UnitRecord.Flag.POISONED else 0.0
	_charging = flags & UnitRecord.Flag.CHARGING != 0
	_set_trapped(flags & UnitRecord.Flag.TRAPPED != 0)
	_set_walking(flags & UnitRecord.Flag.WALKING != 0)
	if unit.data.is_miner:
		if unit.team != GameManager.Team.PLAYER:  # the own ones come in more detail
			unit.job = Unit.Job.TIMBER if flags & UnitRecord.Flag.TIMBER_JOB else Unit.Job.MINE
			unit.carried_timber = 1 if flags & UnitRecord.Flag.HAS_TIMBER else 0
		unit.data.miner_level = data.decode_u8(offset + 19)
		var mining: Dictionary = Constants.MINING_STATS.get(unit.data.miner_level, {})
		if not mining.is_empty():
			unit.data.mining_swings_per_sec = mining.swings * (unit._faction.miner_mining_mult if unit._faction != null else 1.0)
	unit._fighter_level_applied = data.decode_u8(offset + 19)
	unit.data.attack_cooldown = data.decode_u16(offset + 20) / 1000.0
	unit.data.speed = data.decode_u16(offset + 22) / 10.0
	unit._mine_target_angle = data.decode_u8(offset + 18) / 255.0 * TAU
	unit._set_state(clampi(data.decode_u8(offset + 8), 0, Unit.State.size() - 1) as Unit.State, "host")
	_aim(EntityIds.node(data.decode_u32(offset + 14)))
	_wound(data.decode_u16(offset + 10), data.decode_u16(offset + 12), flags & UnitRecord.Flag.STRUCK != 0, first)
	var strikes: int = data.decode_u8(offset + 9)
	if strikes != _strikes:
		_strikes = strikes
		unit._attack_timer = unit.data.attack_cooldown
		if not first and unit._state == Unit.State.ATTACK:
			_strike()
	move_to(UnitRecord.position_at(data, offset + UnitRecord.SIZE - 4))
	unit.queue_redraw()


## What only its owner is told: see HostSync._own_details.
func read_own(coin: int, timber: int, bag: int, job: int, raise_mode: int) -> void:
	unit.carried_coin = coin
	unit.data.carry_capacity = bag
	unit.carried_timber = timber
	unit.job = clampi(job, 0, Unit.Job.size() - 1) as Unit.Job
	unit._raise_mode = ["off", "troops", "dragon"][clampi(raise_mode, 0, 2)]


## The unit died in sight: the usual second of falling over, with none of the
## bookkeeping, which the host has done.
func die() -> void:
	unit._set_state(Unit.State.DEAD, "host")
	unit._dead_timer = 1.0
	_leave()
	unit.died.emit(unit)


## The unit is out of sight.
func vanish() -> void:
	var grid: GridWorld = unit._grid
	if grid != null and unit.team != GameManager.Team.PLAYER:
		grid._unit_ghosts[unit.get_instance_id()] = {"pos": unit.global_position, "unit_name": unit.data.unit_name,
			"expires": GameManager.match_time + Constants.FOG_MEMORY_DURATION}
	_leave()
	unit.queue_free()


func _leave() -> void:
	unit.remove_from_group("units")
	unit.remove_from_group(unit.team_name())
	Unit.mark_roster_dirty()


func _aim(target: Node2D) -> void:
	unit._target_unit = target as Unit
	unit._target_building = target if not target is Unit and unit._state == Unit.State.ATTACK else null
	unit._repair_target = target if unit._state == Unit.State.REPAIR else null


## The 3D model asks for a path to tell walking to work from working.
func _set_walking(on: bool) -> void:
	if on != not unit._path.is_empty():
		unit._path = PackedVector2Array([_to]) if on else PackedVector2Array()
		unit._path_index = 0


func _set_trapped(on: bool) -> void:
	if on == unit.trapped:
		return
	unit.trapped = on
	if unit._grid != null:
		(unit._grid.miner_trapped if on else unit._grid.miner_freed).emit(unit)


func _wound(hp: int, max_hp: int, struck: bool, first: bool) -> void:
	var lost: int = unit.hp - hp
	unit.hp = hp
	unit.data.max_hp = max_hp
	if first or lost <= 0 or not struck:
		return
	unit._hit_flash_timer = 0.15
	unit._combat._spawn_damage_popup(lost)
	if unit.team != GameManager.Team.PLAYER:
		return
	AudioManager.combat_pulse(clampf(lost / 40.0, 0.2, 1.0))
	if unit.data.is_miner:
		var hud: Node = unit.get_tree().get_first_node_in_group("hud")
		if hud != null:
			hud.report_threat(unit.global_position, "miner")


func _strike() -> void:
	var target: Node2D = unit._target_unit if unit._target_unit != null else unit._target_building
	if target == null:
		return
	var at: Vector2 = target.global_position
	if target is Unit:
		at = (target as Unit).get_combat_position()
	elif target.has_method("get_bounds_rect"):
		at = unit._navigation._closest_point_on_rect(target.call("get_bounds_rect"), unit.get_combat_position())
	if unit.data.id == "oracle":
		unit.signature.beam_to = at
		unit.signature.beam_left = unit.data.attack_cooldown + 0.1
	elif unit.data.attack_range <= 35.0:
		ProjectileProxies3D.melee_hit(unit.get_tree(), unit.get_combat_position(), at)
