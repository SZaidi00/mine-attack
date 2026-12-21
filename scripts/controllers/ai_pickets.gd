class_name AIPickets
extends RefCounted
## Spread-out sentries for vision: instead of the whole idle army bunching up
## at the HQ, the AI posts a few fighters across the surface band on a line
## ENEMY_PICKET_DEPTH of the way from its base to midfield — one per lane,
## top to bottom. Each picket holds its post like a stationed unit (engages
## what comes near, leashed, then walks back), so the AI sees attacks coming
## on every lane, and spots structures being built in its half.
##
## Count per smarts tier comes from ENEMY_PICKET_COUNT; nothing is posted
## until ENEMY_PICKET_HOME_GUARD fighters stay home, while defending, or on
## the single-row legacy board. Pickets are ordinary free fighters: a wave
## launch or the base-defense split can take them; the next tick re-posts.

const _Constants = preload("res://scripts/autoload/constants.gd")

var ai: AIController
## Picket unit per post index (null when the post is open).
var posts: Array = []


func _init(a: AIController) -> void:
	ai = a


static func wanted() -> int:
	var tier: int = clampi(GameManager.get_ai_smarts(), 0, _Constants.ENEMY_PICKET_COUNT.size() - 1)
	return _Constants.ENEMY_PICKET_COUNT[tier]


## 1s tactics tick.
func run() -> void:
	var n: int = wanted()
	if n <= 0 or GridWorld.SURFACE_ROWS < 3 or ai._base_threatened:
		return
	var home: Node2D = ai._combat._get_building()
	if home == null:
		return
	posts.resize(n)
	# Drop pickets that died or were given another job (a wave order, base
	# defense, a raid...). A picket on its post is IDLE/MOVE with _hold_post.
	for k in range(n):
		var u: Variant = posts[k]
		if u == null:
			continue
		if not is_instance_valid(u) or u._state == Unit.State.DEAD or not u._hold_post \
				or ai._raiders.has(u) or u == ai._scout:
			posts[k] = null
	var free: Array = _free_home_fighters(home)
	for k in range(n):
		if posts[k] != null or free.size() <= _Constants.ENEMY_PICKET_HOME_GUARD:
			continue
		var point: Vector2 = post_point(k, n, home)
		if point == Vector2.INF:
			continue
		var unit: Unit = _closest(free, point)
		unit.station_at(point)
		if unit._state == Unit.State.MOVE:
			posts[k] = unit
			free.erase(unit)


## Post k of n: rows spread over the band (2 rows margin), on the column
## ENEMY_PICKET_DEPTH of the way from the base to midfield.
func post_point(k: int, n: int, home: Node2D) -> Vector2:
	var home_cell: Vector2i = ai._grid.world_to_grid(home.global_position)
	var x: int = roundi(home_cell.x * (1.0 - _Constants.ENEMY_PICKET_DEPTH))
	var top: int = GridWorld.SURFACE_TOP + 2
	var bottom: int = GridWorld.Y_MIN - 2
	var t: float = 0.5 if n <= 1 else float(k) / float(n - 1)
	var cell := Vector2i(x, roundi(lerpf(top, bottom, t)))
	cell = ai._grid.nearest_walkable_cell(cell, 3)
	if not ai._grid.is_walkable(cell):
		return Vector2.INF
	return ai._grid.grid_to_world(cell)


func is_picket(unit: Unit) -> bool:
	return posts.has(unit)


## Idle surface fighters at home that no other job holds.
func _free_home_fighters(home: Node2D) -> Array:
	var out: Array = []
	for unit in ai.get_tree().get_nodes_in_group(ai._combat.team_name()):
		if not unit.data.is_fighter or unit._state != Unit.State.IDLE or unit.is_underground:
			continue
		if posts.has(unit) or unit == ai._scout or ai._raiders.has(unit) \
				or ai._defense.defenders.has(unit) or ai._waves.members.has(unit):
			continue
		if unit._vision._is_enemy_half(unit.global_position):
			continue
		if unit.global_position.distance_to(home.global_position) > _Constants.ENEMY_DEFENSE_RECALL_RADIUS:
			continue
		out.append(unit)
	return out


static func _closest(units: Array, point: Vector2) -> Unit:
	var best: Unit = null
	var best_d2: float = INF
	for u: Unit in units:
		var d2: float = u.global_position.distance_squared_to(point)
		if d2 < best_d2:
			best_d2 = d2
			best = u
	return best
