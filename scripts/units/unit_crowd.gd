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

static var _squares: Dictionary = {}  # Vector2i -> Array of Unit
static var _frame: int = -1
static var _source: Array = []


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
