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
static var _melee_foes: Dictionary = {}  # side -> the same, only its melee enemies
static var _frame: int = -1
static var _source: Array = []
static var _counts: Dictionary = {}  # target, shooter's team, radius -> (count, last frame)

## Below this many enemies everyone is looked at afresh.
const CROWD: int = 40
## Game seconds a side's list of exposed enemies is kept.
const EXPOSED_SEC: float = 0.15

static var _exposed: Dictionary = {}  # team -> Array of Unit
static var _exposed_at: Dictionary = {}  # team -> match time
static var _exposed_source: Dictionary = {}  # team -> the foes it was made from


## Units in the squares within `radius` of `pos`: all sides, both layers, in
## no particular order. Read-only.
static func near(tree: SceneTree, pos: Vector2, radius: float) -> Array:
	_refresh(tree)
	return _in_squares(_squares, pos, radius)


## near(), but only enemies of `side` who have to walk up to their target. Every
## ranged unit asks for them every frame, and most of its neighbours are not.
static func near_melee_foes(tree: SceneTree, side: GameManager.Team, pos: Vector2, radius: float) -> Array:
	_refresh(tree)
	if not _melee_foes.has(side):
		_melee_foes[side] = _sort_into_squares(Unit.foes(tree, side).filter(func(u: Unit) -> bool:
			return u.data.is_fighter and u.data.attack_range <= 35.0))
	return _in_squares(_melee_foes[side], pos, radius)


static func _in_squares(squares: Dictionary, pos: Vector2, radius: float) -> Array:
	var x0: int = floori((pos.x - radius) / CELL)
	var x1: int = floori((pos.x + radius) / CELL)
	var y0: int = floori((pos.y - radius) / CELL)
	var y1: int = floori((pos.y + radius) / CELL)
	var found: Array = []
	for x in range(x0, x1 + 1):
		for y in range(y0, y1 + 1):
			var square: Variant = squares.get(Vector2i(x, y))
			if square != null:
				found.append_array(square)
	return found


## How many units a blast at `target` would catch, `target` included: everyone
## hostile to `shooter` on that layer. Every caster asks this about every target,
## so an answer is shared for COUNT_FRAMES.
static func targets_around(target: Unit, shooter: int, radius: float) -> int:
	var frame: int = Engine.get_process_frames()
	# The low bits of an id are unique among living objects; a vector holds 32.
	var key := Vector3i(target.get_instance_id() & 0x7fffffff, shooter, roundi(radius))
	var known: Vector2i = _counts.get(key, Vector2i.ZERO)
	if known.x > 0 and frame <= known.y and known.y - frame < COUNT_FRAMES:
		return known.x
	var count: int = 1
	var at: Vector2 = target.global_position
	for other: Unit in near(target.get_tree(), at, radius):
		if other != target and other.team != shooter and other._state != Unit.State.DEAD \
				and other.is_underground == target.is_underground \
				and other.global_position.distance_squared_to(at) <= radius * radius:
			count += 1
	if _counts.size() > 4096:
		_counts.clear()
	# Not the same shelf life for all, or they would all be counted again in
	# one frame.
	_counts[key] = Vector2i(count, frame + COUNT_FRAMES - 1 - key.x % 3)
	return count


## Enemies `side` may start a fight with: alive, in sight, and (on the surface)
## on its own ground. Every idle fighter asks, so a crowd is sorted once for all
## of them. The list may be EXPOSED_SEC old, and a few enemies are not sorted at
## all, so callers check whoever they pick with is_exposed(). Read-only.
static func exposed(tree: SceneTree, side: GameManager.Team) -> Array:
	var foes: Array = Unit.foes(tree, side)
	if foes.size() < CROWD:
		return foes
	var age: float = GameManager.match_time - float(_exposed_at.get(side, -INF))
	if age < 0.0 or age > EXPOSED_SEC or not is_same(_exposed_source.get(side), foes):
		_exposed_at[side] = GameManager.match_time
		_exposed_source[side] = foes
		_exposed[side] = foes.filter(func(u: Unit) -> bool: return is_exposed(u, side))
	return _exposed[side]


static func is_exposed(u: Unit, side: GameManager.Team) -> bool:
	return u._state != Unit.State.DEAD and u.is_seen_by(side) \
			and (u.is_underground or not GridWorld.is_foreign_ground(side, u.global_position))


static func _refresh(tree: SceneTree) -> void:
	var units: Array = Unit.roster(tree)
	var frame: int = Engine.get_process_frames()
	# The roster is replaced (never edited) when someone joins or leaves.
	if frame == _frame and is_same(units, _source):
		return
	_frame = frame
	_source = units
	_melee_foes.clear()
	_squares = _sort_into_squares(units)


static func _sort_into_squares(units: Array) -> Dictionary:
	var squares: Dictionary = {}
	for u: Unit in units:
		var at: Vector2 = u.global_position
		var key := Vector2i(floori(at.x / CELL), floori(at.y / CELL))
		var square: Variant = squares.get(key)
		if square == null:
			squares[key] = [u]
		else:
			square.append(u)
	return squares
