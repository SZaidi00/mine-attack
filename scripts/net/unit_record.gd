class_name UnitRecord
extends RefCounted

## How one unit travels from the host to the guests: 28 bytes with everything
## there is to see of it, or 8 when it only moved. Written once per network
## tick whoever is watching; HostSync decides who gets it.

const SIZE: int = 28
const MOVE_SIZE: int = 8
## Positions travel in eighths of a pixel, counted from beyond the map's corner.
const STEP: float = 8.0
const ORIGIN := Vector2(4000.0, 5000.0)

const KINDS: Array[String] = ["miner", "swordsman", "archer", "wizard", "dragon", "pigeon", "engineer", "crawler",
	"oracle", "yeti", "steambot", "treant"]

enum Flag { UNDERGROUND = 1, CONCEALED = 2, POISONED = 4, UNDEAD = 8, TRAPPED = 16, WALKING = 32,
	STRUCK = 64, CHARGING = 128, TIMBER_JOB = 256, HAS_TIMBER = 512 }

## The last bytes written, without the position.
var body := PackedByteArray()
var x: int = 0
var y: int = 0
## Network tick of the last change of either.
var changed_at: int = 0
var moved_at: int = 0
var strikes: int = 0
var _last_attack_timer: float = 0.0


## Reads the unit. Call once per network tick.
func update(id: int, unit: Unit, tick: int) -> void:
	if unit._attack_timer > _last_attack_timer + 0.001:
		strikes = (strikes + 1) & 0xFF
	_last_attack_timer = unit._attack_timer
	var flags: int = 0
	if unit.is_underground:
		flags |= Flag.UNDERGROUND
	if unit.concealed:
		flags |= Flag.CONCEALED
	if unit.is_poisoned():
		flags |= Flag.POISONED
	if unit.data.is_undead:
		flags |= Flag.UNDEAD
	if unit.trapped:
		flags |= Flag.TRAPPED
	if unit._path_index < unit._path.size():
		flags |= Flag.WALKING
	if unit._hit_flash_timer > 0.0:
		flags |= Flag.STRUCK
	if unit.signature != null and unit.signature.charge_left > 0.0:
		flags |= Flag.CHARGING
	if unit.data.is_miner:
		if unit.job == Unit.Job.TIMBER:
			flags |= Flag.TIMBER_JOB
		if unit.carried_timber > 0:
			flags |= Flag.HAS_TIMBER
	var target: int = 0
	if unit._state == Unit.State.ATTACK:
		if is_instance_valid(unit._target_unit):
			target = EntityIds.id_of(unit._target_unit)
		elif is_instance_valid(unit._target_building):
			target = EntityIds.id_of(unit._target_building)
	elif unit._state == Unit.State.REPAIR and is_instance_valid(unit._repair_target):
		target = EntityIds.id_of(unit._repair_target)
	var now := PackedByteArray()
	now.resize(SIZE - 4)
	now.encode_u32(0, id)
	now.encode_u8(4, maxi(0, KINDS.find(unit.data.id)))
	now.encode_u8(5, unit.team)
	now.encode_u16(6, flags)
	now.encode_u8(8, unit._state)
	now.encode_u8(9, strikes)
	now.encode_u16(10, clampi(unit.hp, 0, 65535))
	now.encode_u16(12, clampi(unit.data.max_hp, 0, 65535))
	now.encode_u32(14, target)
	now.encode_u8(18, int(fposmod(unit._mine_target_angle, TAU) / TAU * 255.0))
	now.encode_u8(19, unit.data.miner_level if unit.data.is_miner else unit._fighter_level_applied)
	now.encode_u16(20, clampi(roundi(unit.data.attack_cooldown * 1000.0), 0, 65535))
	now.encode_u16(22, clampi(roundi(unit.data.speed * 10.0), 0, 65535))
	var at_x: int = to_step(unit.global_position.x + ORIGIN.x)
	var at_y: int = to_step(unit.global_position.y + ORIGIN.y)
	if now != body:
		body = now
		changed_at = tick
	if at_x != x or at_y != y:
		x = at_x
		y = at_y
		moved_at = tick


static func to_step(value: float) -> int:
	return clampi(roundi(value * STEP), 0, 0xFFFF)


## Adds this unit to a guest's packet: all of it, or only where it is now.
func write(out: StreamPeerBuffer, whole: bool) -> void:
	if whole:
		out.put_data(body)
	else:
		out.put_u32(body.decode_u32(0))
	out.put_u16(x)
	out.put_u16(y)


static func position_at(data: PackedByteArray, offset: int) -> Vector2:
	return Vector2(data.decode_u16(offset), data.decode_u16(offset + 2)) / STEP - ORIGIN
