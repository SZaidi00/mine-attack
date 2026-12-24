class_name FirstPersonReticle
extends Control

## Code-drawn overlay of the first-person HUD: crosshair and hit marker, swing
## cooldown ring, compass strip, on-screen markers for the places that matter,
## glints on gold the player has found, and the damage flash with its
## direction.

const Tokens = preload("res://scripts/ui/ui_theme_tokens.gd")
const COMPASS_WIDTH: float = 620.0
const COMPASS_FOV: float = PI * 0.95
const COMPASS_Y: float = 30.0
const GLINT_RADIUS_CELLS: int = 7

var view: FirstPersonView
var director: FirstPersonDirector
var _hit: float = 0.0
var _hit_kill: bool = false
var _hurt: float = 0.0
var _hurt_from: float = 0.0
var _last_hp: int = -1
var _font: Font


func setup(v: FirstPersonView) -> void:
	view = v
	director = v.director


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = get_theme_default_font()


func on_avatar_changed(b: AvatarController) -> void:
	_last_hp = b.unit.hp
	_hurt = 0.0


func show_hit(kill: bool) -> void:
	_hit = 0.28 if kill else 0.16
	_hit_kill = kill


func _process(delta: float) -> void:
	if get_tree().paused:
		return
	_hit = maxf(0.0, _hit - delta)
	_hurt = maxf(0.0, _hurt - delta * 1.6)
	var b := director.avatar
	if b != null and b.is_alive():
		if b.unit.hp < _last_hp:
			_on_hurt(b, _last_hp - b.unit.hp)
		_last_hp = b.unit.hp
	queue_redraw()


func _on_hurt(b: AvatarController, amount: int) -> void:
	_hurt = clampf(_hurt + 0.25 + amount / 60.0, 0.0, 1.0)
	view.kick(minf(0.03, amount / 900.0))
	var nearest: float = INF
	for other: Unit in Unit.roster(get_tree()):
		if other.team == b.unit.team or other._target_unit != b.unit:
			continue
		var d: float = other.global_position.distance_to(b.unit.global_position)
		if d < nearest:
			nearest = d
			_hurt_from = b.facing.angle_to(other.global_position - b.unit.global_position)


func _draw() -> void:
	var b := director.avatar
	var alive: bool = b != null and b.is_alive()
	if not GameManager.game_active:
		return
	var center: Vector2 = size * 0.5
	if not alive:
		return
	if not view.armory_open:
		_draw_glints(b)
		_draw_markers(b)
		_draw_crosshair(center, b)
	_draw_compass(b)
	_draw_hurt(center, b)


func _draw_crosshair(center: Vector2, b: AvatarController) -> void:
	var color := Color(1, 1, 1, 0.85)
	var spread: float = 4.0 if b.is_aiming() else (9.0 if b.moving else 7.0)
	for dir: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		draw_line(center + dir * spread, center + dir * (spread + 7.0), Color(0, 0, 0, 0.5), 4.0)
		draw_line(center + dir * spread, center + dir * (spread + 7.0), color, 2.0)
	var wait: float = b.cooldown / maxf(0.01, float(b.stats.cooldown))
	if b.is_ranged() and wait > 0.0:
		draw_arc(center, 22.0, -PI * 0.5, -PI * 0.5 + TAU * (1.0 - wait), 24, Color(1, 1, 1, 0.5), 2.0, true)
	if _hit > 0.0:
		var c: Color = Tokens.COLOR_ENEMY.lightened(0.35) if _hit_kill else Color.WHITE
		var r: float = 20.0 if _hit_kill else 14.0
		for dir: Vector2 in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			draw_line(center + dir * 7.0, center + dir * r, c, 3.0 if _hit_kill else 2.0)


## Places worth walking to: label, 2D position, color.
func _places(b: AvatarController) -> Array:
	var out: Array = []
	var entry := director.mine_entry()
	if b.unit.is_underground:
		if entry != null:
			out.append(["Ladder", entry.call("get_ladder_bottom"), Tokens.COLOR_TEXT_GOLD])
		return out
	var home := director.keep()
	if home != null:
		out.append(["Keep", home.call("get_deposit_point"), Tokens.COLOR_PLAYER.lightened(0.25)])
	if entry != null and b.is_miner():
		out.append(["Mine", entry.call("get_ladder_top"), Tokens.COLOR_TEXT_GOLD])
	if b.unit.carried_timber > 0:
		for camp in LumberCamp.of_team(director.get_tree(), GameManager.Team.PLAYER):
			if camp.is_built():
				out.append(["Lumber camp", camp.global_position, Tokens.COLOR_TEXT_GOLD])
	for rival in GameManager.enemies_of(GameManager.Team.PLAYER):
		var foe := director.keep(rival)
		if foe != null:
			out.append(["%s keep" % Tokens.rival_name(rival), foe.global_position, Tokens.team_color(rival).lightened(0.25)])
	var crater: Array[Vector2i] = GridWorld.layout.surface_gold()
	if b.is_miner() and not crater.is_empty():
		var rock: Vector2i = b.unit._grid.nearest_surface_gold(b.unit._grid.world_to_grid(b.unit.global_position))
		if rock != AvatarController.NO_CELL:
			out.append(["Crater gold", b.unit._grid.grid_to_world(rock), Tokens.COLOR_TEXT_GOLD])
	var front := director.front_point()
	if front != Vector2.INF:
		out.append(["Front", front, Tokens.COLOR_LAVA_WARNING])
	return out


func _draw_markers(b: AvatarController) -> void:
	for place: Array in _places(b):
		var at: Vector2 = place[1]
		var cells: int = roundi(at.distance_to(b.unit.global_position) / GridWorld.CELL_SIZE)
		if cells < 5:
			continue
		var lift: float = 45.0 if b.unit.is_underground else 110.0
		var p: Vector2 = Presentation3D.screen_position(get_tree(), at, lift)
		if p == Vector2.INF or not get_rect().grow(-30.0).has_point(p) or p.y < 150.0:
			continue
		var c: Color = place[2]
		draw_colored_polygon(PackedVector2Array([p + Vector2(0, 7), p + Vector2(-6, -3), p + Vector2(6, -3)]), c)
		_text(p + Vector2(0, -10), "%s %dm" % [place[0], cells], 14, c)


func _text(at: Vector2, text: String, font_size: int, color: Color) -> void:
	var w: float = _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var pos := at - Vector2(w * 0.5, 0.0)
	draw_string_outline(_font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 5, Color(0.02, 0.03, 0.05, 0.85))
	draw_string(_font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _draw_compass(b: AvatarController) -> void:
	var mid := Vector2(size.x * 0.5, COMPASS_Y)
	draw_rect(Rect2(mid.x - COMPASS_WIDTH * 0.5, COMPASS_Y - 14, COMPASS_WIDTH, 28), Color(0.03, 0.05, 0.08, 0.5))
	draw_line(mid + Vector2(0, -14), mid + Vector2(0, 14), Color(1, 1, 1, 0.5), 2.0)
	for mark: Array in [["N", Vector2.UP], ["E", Vector2.RIGHT], ["S", Vector2.DOWN], ["W", Vector2.LEFT]]:
		var x: float = compass_x(b.facing, mark[1])
		if absf(x) <= 1.0:
			_text(mid + Vector2(x * COMPASS_WIDTH * 0.5, 5), mark[0], 14, Tokens.COLOR_TEXT_DIM)
	for place: Array in _places(b):
		var x: float = clampf(compass_x(b.facing, (place[1] as Vector2) - b.unit.global_position), -1.0, 1.0)
		var at := mid + Vector2(x * (COMPASS_WIDTH * 0.5 - 8.0), 0.0)
		draw_colored_polygon(PackedVector2Array([at + Vector2(0, 12), at + Vector2(-7, 0), at + Vector2(0, -12), at + Vector2(7, 0)]), place[2])


## Compass offset of a direction: 0 straight ahead, -1..1 across the strip.
static func compass_x(facing: Vector2, to: Vector2) -> float:
	return facing.angle_to(to) / (COMPASS_FOV * 0.5)


## Gold the player has found but may not have a face on yet.
func _draw_glints(b: AvatarController) -> void:
	if not b.unit.is_underground or not b.is_miner():
		return
	var grid: GridWorld = b.unit._grid
	var here: Vector2i = grid.world_to_grid(b.unit.global_position)
	var pulse: float = 0.6 + 0.4 * sin(Time.get_ticks_msec() * 0.005)
	for dx in range(-GLINT_RADIUS_CELLS, GLINT_RADIUS_CELLS + 1):
		for dy in range(-GLINT_RADIUS_CELLS, GLINT_RADIUS_CELLS + 1):
			var pos := here + Vector2i(dx, dy)
			var cell: GridWorld.Cell = grid.get_cell(pos)
			if cell == null or cell.coin_remaining <= 0 or not grid.is_ore_revealed(pos, b.unit.team):
				continue
			var p: Vector2 = Presentation3D.screen_position(get_tree(), grid.grid_to_world(pos), -30.0)
			if p == Vector2.INF or not get_rect().has_point(p):
				continue
			var d: float = Vector2(dx, dy).length()
			var c := Color(Tokens.COLOR_TEXT_GOLD, (1.0 - d / (GLINT_RADIUS_CELLS + 3.0)) * pulse)
			var s: float = clampf(16.0 / maxf(1.0, d), 3.0, 9.0)
			draw_colored_polygon(PackedVector2Array([p + Vector2(0, -s), p + Vector2(s, 0), p + Vector2(0, s), p + Vector2(-s, 0)]), c)


func _draw_hurt(center: Vector2, b: AvatarController) -> void:
	var low: float = 1.0 - clampf(float(b.unit.hp) / maxf(1.0, b.unit.data.max_hp * 0.35), 0.0, 1.0)
	var alpha: float = maxf(_hurt * 0.55, low * 0.3)
	if alpha > 0.01:
		var red := Color(0.6, 0.05, 0.04, alpha)
		var clear := Color(red, 0.0)
		var m: float = size.y * 0.22
		_band([Vector2.ZERO, Vector2(size.x, 0), Vector2(size.x, m), Vector2(0, m)], [red, red, clear, clear])
		_band([Vector2(0, size.y), size, Vector2(size.x, size.y - m), Vector2(0, size.y - m)], [red, red, clear, clear])
		_band([Vector2.ZERO, Vector2(0, size.y), Vector2(m, size.y), Vector2(m, 0)], [red, red, clear, clear])
		_band([Vector2(size.x, 0), size, Vector2(size.x - m, size.y), Vector2(size.x - m, 0)], [red, red, clear, clear])
	if _hurt > 0.05:
		var a: float = -PI * 0.5 + _hurt_from
		draw_arc(center, 92.0, a - 0.35, a + 0.35, 16, Color(1.0, 0.25, 0.2, _hurt), 6.0, true)


func _band(points: Array, colors: Array) -> void:
	draw_polygon(PackedVector2Array(points), PackedColorArray(colors))


## "You are here" arrow on the minimap.
class MapPin:
	extends Control

	var _director: FirstPersonDirector
	var _map: Control

	func setup(d: FirstPersonDirector, map: Control) -> void:
		_director = d
		_map = map
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _process(_delta: float) -> void:
		queue_redraw()

	func _draw() -> void:
		var b := _director.avatar
		if b == null or not b.is_alive():
			return
		var at: Vector2 = _map.call("world_to_map", b.unit.global_position)
		var f: Vector2 = b.facing * 8.0
		var side: Vector2 = b.facing.orthogonal() * 5.0
		draw_colored_polygon(PackedVector2Array([at + f, at - f * 0.6 + side, at - f * 0.6 - side]), Color.WHITE)
