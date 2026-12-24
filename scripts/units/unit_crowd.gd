class_name UnitCrowd
extends RefCounted
## "Who is near here?" for crowds, without asking every unit on the map.
##
## Living units are sorted into squares once per frame. near() returns
## everyone in the squares a circle touches, so callers still check the exact
## distance (against live positions). Someone who moved during this frame may
## sit just outside, which is fine for steering and for scoring targets. Hits
## and target locks use Unit.foes()/Unit.roster() instead: those are exact.

const CELL: float = 48.0
const COUNT_FRAMES: int = 6

static var _squares: Dictionary = {}  # Vector2i -> Array of Unit
static var _frame: int = -1
static var _source: Array = []
static var _counts: Dictionary = {}  # target, shooter's team, radius -> count
static var _counted_at: int = 0


## Units in the squares within `radius` of `pos`: all sides, both layers, in
## no particular order. Read-only.
static func near(tree: SceneTree, pos: Vector2, radius: float) -> Array:
	_refresh(tree)
	var x0: int = floori((pos.x - radius) / CELL)
	var x1: int = floori((pos.x + radius) / CELL)
	var y0: int = floori((pos.y - radius) / CELL)
	var y1: int = floori((pos.y + radius) / CELL)
	var found: Array = []
	for x in range(x0, x1 + 1):
		for y in range(y0, y1 + 1):
			var square: Variant = _squares.get(Vector2i(x, y))
			if square != null:
				found.append_array(square)
	return found


## How many units a blast at `target` would catch, `target` included: everyone
## hostile to `shooter` on that layer. Every caster asks this about every target,
## so an answer is shared for COUNT_FRAMES.
static func targets_around(target: Unit, shooter: int, radius: float) -> int:
	var frame: int = Engine.get_process_frames()
	if frame - _counted_at >= COUNT_FRAMES or frame < _counted_at:
		_counted_at = frame
		_counts.clear()
	# The low bits of an id are unique among living objects; a vector holds 32.
	var key := Vector3i(target.get_instance_id() & 0x7fffffff, shooter, roundi(radius))
	var known: int = _counts.get(key, 0)
	if known > 0:
		return known
	var count: int = 1
	var at: Vector2 = target.global_position
	for other: Unit in near(target.get_tree(), at, radius):
		if other != target and not GameManager.are_allied(other.team, shooter) and other._state != Unit.State.DEAD \
				and other.is_underground == target.is_underground \
				and other.global_position.distance_squared_to(at) <= radius * radius:
			count += 1
	_counts[key] = count
	return count


static func _refresh(tree: SceneTree) -> void:
	var units: Array = Unit.roster(tree)
	var frame: int = Engine.get_process_frames()
	# The roster is replaced (never edited) when someone joins or leaves.
	if frame == _frame and is_same(units, _source):
		return
	_frame = frame
	_source = units
	_squares.clear()
	for u: Unit in units:
		var at: Vector2 = u.global_position
		var key := Vector2i(floori(at.x / CELL), floori(at.y / CELL))
		var square: Variant = _squares.get(key)
		if square == null:
			_squares[key] = [u]
		else:
			square.append(u)
