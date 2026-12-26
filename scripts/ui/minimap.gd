extends Control

## Corner minimap: terrain cells, fog of war, unit/building dots, and the
## camera viewport rect, all code-drawn. Clicking (or dragging) jumps the
## player camera. Self-contained: every external reference is resolved with
## get_node_or_null so the scene also loads standalone.
##
## The map geometry mirrors the LIVE GridWorld bounds (the world profile
## applied when the match scene entered the tree), not Constants: Constants
## only carries the wide defaults, while a legacy 2D match runs an 81x1
## board. Fields are computed once in _ready, which runs after main.gd's
## _enter_tree applied the profile.

const UIThemeTokens = preload("res://scripts/ui/ui_theme_tokens.gd")

const _REDRAW_INTERVAL: float = 0.25
## Repainting the terrain texture is spread over the frames between redraws.
const _BAKE_BUDGET_USEC: int = 1000
## Every row is repainted in full once per this many redraws, for changes nobody
## reports (felled trees, refilled ore).
const _SWEEP_REDRAWS: int = 8
const _ROUND_HEIGHT: float = 170.0

const _DIRT_BY_LAYER: Dictionary = {
	1: GameManager.COLOR_DIRT_1,
	2: GameManager.COLOR_DIRT_2,
	3: GameManager.COLOR_DIRT_2,
}
const _COLOR_FOREST := Color(0.2, 0.42, 0.3)
const _COLOR_ORE: Color = Color("#D9A52E")
const _COLOR_FRESH_ORE: Color = Color("#FFD34D")
const _COLOR_LAVA: Color = Color("#D94E12")
const _COLOR_MAGMA_ROCK: Color = Color("#3D221A")
const _COLOR_SOLID_ROCK: Color = Color("#3A3D44")
## Overlay per fog state: hidden, remembered, visible.
const _FOG_TINTS: Array[Color] = [
	Color(0.02, 0.03, 0.06, 0.88), Color(0.02, 0.03, 0.06, 0.45), Color(0.0, 0.0, 0.0, 0.0),
]
const _COLOR_UNKNOWN := Color(0.05, 0.06, 0.09)
var _unknown_abgr: int = _COLOR_UNKNOWN.to_abgr32()
const _PATTERNED_TYPES: Array[int] = [
	GridWorld.CellType.ORE, GridWorld.CellType.FRESH_ORE, GridWorld.CellType.LAVA,
]

# Live map geometry, computed from the GridWorld profile in _ready.
var _cols: int = 0
var _y_top: int = 0
var _rows: int = 0
var _grid: Node2D = null
var _camera: Camera2D = null
var _terrain_texture: ImageTexture = null
## The terrain texture's pixels, and the fog state each of them was painted with.
var _pixels := PackedByteArray()
var _painted_fog := PackedByteArray()
var _fog := PackedByteArray()
var _palette: Dictionary = {}  # base color -> its three fogged pixel values
var _patterned: Dictionary = {}  # colorblind: cells that carry a mark
var _pending_rows: Dictionary = {}  # row -> true to repaint every cell of it
var _sweep_row: int = 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_cols = GridWorld.X_MAX - GridWorld.X_MIN + 1
	_y_top = GridWorld.SURFACE_TOP
	_rows = GridWorld.LAST_ROW - _y_top + 1
	# The long narrow valley gets a flat strip, the round map its true shape.
	if _cols < 2 * _rows:
		custom_minimum_size = Vector2(_ROUND_HEIGHT * _cols / _rows, _ROUND_HEIGHT)
		offset_left = offset_right - custom_minimum_size.x
		offset_bottom = offset_top + custom_minimum_size.y
	_grid = get_node_or_null("/root/Main/World/GridWorld")
	_camera = get_node_or_null("/root/Main/Camera2D")
	var timer := Timer.new()
	timer.wait_time = _REDRAW_INTERVAL
	timer.autostart = true
	timer.timeout.connect(_on_redraw_timer)
	add_child(timer)
	resized.connect(queue_redraw)
	if SettingsManager.has_signal("setting_changed"):
		SettingsManager.setting_changed.connect(_on_setting_changed)
	if _grid != null:
		_grid.cell_destroyed.connect(func(cell: Vector2i) -> void: _pending_rows[cell.y - _y_top] = true)
	queue_redraw()


# ─── Coordinate transforms (world = pixels at TILE_SIZE per cell) ───

func grid_to_map(grid_pos: Vector2i) -> Vector2:
	return Vector2(
		(grid_pos.x - GridWorld.X_MIN) * size.x / _cols,
		(grid_pos.y - _y_top) * size.y / _rows)


func world_to_map(world_pos: Vector2) -> Vector2:
	var fx: float = world_pos.x / Constants.TILE_SIZE - GridWorld.X_MIN
	var fy: float = world_pos.y / Constants.TILE_SIZE - _y_top
	return Vector2(fx * size.x / _cols, fy * size.y / _rows)


func map_to_world(map_pos: Vector2) -> Vector2:
	var gx: float = map_pos.x * _cols / maxf(size.x, 1.0) + GridWorld.X_MIN
	var gy: float = map_pos.y * _rows / maxf(size.y, 1.0) + _y_top
	var world := Vector2((gx + 0.5) * Constants.TILE_SIZE, (gy + 0.5) * Constants.TILE_SIZE)
	var x_min: float = GridWorld.X_MIN * Constants.TILE_SIZE
	var x_max: float = (GridWorld.X_MAX + 1) * Constants.TILE_SIZE
	var y_min: float = _y_top * Constants.TILE_SIZE
	var y_max: float = (GridWorld.LAST_ROW + 1) * Constants.TILE_SIZE
	return Vector2(clampf(world.x, x_min, x_max), clampf(world.y, y_min, y_max))


# ─── Input ───

func _gui_input(event: InputEvent) -> void:
	if _camera == null:
		return
	var map_pos := Vector2.ZERO
	var jump := false
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		map_pos = event.position
		jump = true
		accept_event()
	elif event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		map_pos = event.position
		jump = true
	if jump:
		var world := map_to_world(map_pos)
		# In the 3D shell the hidden Camera2D no longer drives the view: move
		# the 3D rig instead (glide on click, follow directly while dragging).
		var shell: Node = Presentation3D.shell(get_tree())
		if shell != null and shell.has_method("focus_on_world"):
			shell.call("focus_on_world", world, event is InputEventMouseMotion)
		else:
			_camera.global_position = world


# ─── Drawing ───

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), UIThemeTokens.COLOR_RECESSED_BG, true)
	if _grid != null and not _grid._cells.is_empty():
		_draw_terrain()
		_draw_entities()
		_draw_camera_view()
	draw_rect(Rect2(Vector2.ZERO, size), UIThemeTokens.COLOR_RECESSED_BORDER, false, 1.0)


## Terrain and fog are baked into a one-pixel-per-cell texture, and only the
## cells whose fog changed are repainted: a full repaint four times a second was
## a visible hitch on the round map.
func _draw_terrain() -> void:
	if _pixels.is_empty():
		_bake_everything()
	var image := Image.create_from_data(_cols, _rows, false, Image.FORMAT_RGBA8, _pixels)
	if _terrain_texture == null:
		_terrain_texture = ImageTexture.create_from_image(image)
	else:
		_terrain_texture.update(image)
	draw_texture_rect(_terrain_texture, Rect2(Vector2.ZERO, size), false)
	var cell_size := Vector2(size.x / _cols, size.y / _rows)
	for at: Vector2i in _patterned:
		var cell: GridWorld.Cell = _grid._cells[at + Vector2i(GridWorld.X_MIN, _y_top)]
		var strength := 1.0 if _painted_fog[at.y * _cols + at.x] == 2 else 1.0 - _FOG_TINTS[1].a
		_draw_pattern(Rect2(Vector2(at) * cell_size, cell_size), cell.type, strength)


func _on_redraw_timer() -> void:
	queue_redraw()
	if _pixels.is_empty() or not is_visible_in_tree():
		return
	_read_fog()
	for y in range(_rows):
		if not _pending_rows.has(y) and _fog.slice(y * _cols, (y + 1) * _cols) != _painted_fog.slice(y * _cols, (y + 1) * _cols):
			_pending_rows[y] = false
	for _i in range(ceili(float(_rows) / _SWEEP_REDRAWS)):
		_pending_rows[_sweep_row] = true
		_sweep_row = (_sweep_row + 1) % _rows


func _on_setting_changed(_what: StringName) -> void:
	_pixels.clear()  # colors may differ now
	queue_redraw()


func _process(_delta: float) -> void:
	if _pending_rows.is_empty() or _pixels.is_empty():
		return
	var started: int = Time.get_ticks_usec()
	for y: int in _pending_rows.keys():
		_bake_row(y, _pending_rows[y])
		_pending_rows.erase(y)
		if Time.get_ticks_usec() - started >= _BAKE_BUDGET_USEC:
			return


func _read_fog() -> void:
	_fog = _grid.fog_states_rect(GameManager.Team.PLAYER, Vector2i(GridWorld.X_MIN, _y_top), Vector2i(_cols, _rows))


func _bake_everything() -> void:
	_read_fog()
	_pixels.resize(_cols * _rows * 4)
	_pixels.fill(0)
	_painted_fog = _fog.duplicate()
	_palette.clear()
	_patterned.clear()
	_pending_rows.clear()
	for y in range(_rows):
		_bake_row(y, true)


func _bake_row(y: int, every_cell: bool) -> void:
	var colorblind: bool = SettingsManager.get_colorblind()
	for x in range(_cols):
		var index: int = y * _cols + x
		var fog: int = _fog[index]
		if not every_cell and fog == _painted_fog[index]:
			continue
		_painted_fog[index] = fog
		var pos := Vector2i(x + GridWorld.X_MIN, y + _y_top)
		var cell: GridWorld.Cell = _grid._cells.get(pos)
		if colorblind:
			_patterned.erase(Vector2i(x, y))
		if cell == null or cell.type == GridWorld.CellType.EMPTY:
			_pixels.encode_u32(index * 4, 0)
			continue
		if fog == 0:
			# Unexplored: a flat unknown tone — no faint ore/terrain hints.
			_pixels.encode_u32(index * 4, _unknown_abgr)
			continue
		var base := _cell_color(cell, colorblind)
		if _grid.forest.trees.has(pos):
			base = _COLOR_FOREST
		if not _palette.has(base):
			_palette[base] = _FOG_TINTS.map(func(tint: Color) -> int: return base.blend(tint).to_abgr32())
		_pixels.encode_u32(index * 4, _palette[base][fog])
		if colorblind and cell.type in _PATTERNED_TYPES:
			_patterned[Vector2i(x, y)] = true


func _cell_color(cell: GridWorld.Cell, colorblind: bool) -> Color:
	match cell.type:
		GridWorld.CellType.SURFACE_GROUND:
			# Cosmetic map themes recolor the surface strip to match the board.
			if MapTheme3D.current == MapTheme3D.DEFAULT_ID:
				return GameManager.COLOR_ICE
			return MapTheme3D.color("snow")
		GridWorld.CellType.DIRT:
			return _DIRT_BY_LAYER.get(cell.layer, GameManager.COLOR_DIRT_3)
		GridWorld.CellType.ORE:
			return Color(0.42, 0.40, 0.38) if colorblind else _COLOR_ORE
		GridWorld.CellType.WALL:
			return GameManager.COLOR_STEEL
		GridWorld.CellType.LAVA:
			return Color(0.16, 0.10, 0.09) if colorblind else _COLOR_LAVA
		GridWorld.CellType.MAGMA_ROCK:
			return _COLOR_MAGMA_ROCK
		GridWorld.CellType.FRESH_ORE:
			return _COLOR_FRESH_ORE
		GridWorld.CellType.SOLID_ROCK:
			return _COLOR_SOLID_ROCK
	return Color.TRANSPARENT


## Colorblind-safe marks, so ore and lava never rely on hue alone: dark dots
## for ore, a dark outline for fresh ore, a bright diagonal stripe for lava.
func _draw_pattern(rect: Rect2, type: GridWorld.CellType, strength: float) -> void:
	match type:
		GridWorld.CellType.ORE:
			var dot := Color(0.08, 0.08, 0.09, strength)
			draw_rect(Rect2(rect.get_center() - Vector2.ONE * 0.8, Vector2(1.6, 1.6)), dot, true)
			draw_rect(Rect2(rect.position + rect.size * 0.2 - Vector2.ONE * 0.6, Vector2(1.2, 1.2)), dot, true)
			draw_rect(Rect2(rect.end - rect.size * 0.2 - Vector2.ONE * 0.6, Vector2(1.2, 1.2)), dot, true)
		GridWorld.CellType.FRESH_ORE:
			draw_rect(rect, Color(0.0, 0.0, 0.0, 0.7 * strength), false, 1.0)
		GridWorld.CellType.LAVA:
			draw_line(rect.position + Vector2(rect.size.x * 0.25, 0.0),
				rect.position + Vector2(rect.size.x * 0.75, rect.size.y), Color(_COLOR_LAVA, strength), 1.2, true)


func _draw_entities() -> void:
	for b in get_tree().get_nodes_in_group("buildings"):
		if not (b is Node2D):
			continue
		if not is_entity_shown(b, false):
			continue
		_draw_dot(world_to_map(b.global_position), b.get("team"), 4.0)
	for camp in get_tree().get_nodes_in_group("lumber_camps"):
		if is_entity_shown(camp, false):
			_draw_dot(world_to_map(camp.global_position), camp.get("team"), 3.0)
	for unit in get_tree().get_nodes_in_group("units"):
		if not (unit is Node2D):
			continue
		if not is_entity_shown(unit, true):
			continue
		if unit.get("trapped") == true and unit.team == GameManager.Team.PLAYER:
			draw_arc(world_to_map(unit.global_position), 4.0, 0.0, TAU, 12, Color(1.0, 0.45, 0.2), 1.5, true)
		_draw_dot(world_to_map(unit.global_position), unit.team, 2.5)


## Fog gate for minimap dots: player-team entities always show; enemy units
## only while the player currently sees their cell, and enemy buildings once
## scouted (remembered or visible). The minimap never leaks hidden activity.
func is_entity_shown(entity: Node2D, is_unit: bool) -> bool:
	if entity.get("team") == GameManager.Team.PLAYER:
		return true
	if entity.get("concealed") == true:
		return false
	var fog: int = _player_fog_at(entity.global_position)
	return fog >= 2 if is_unit else fog >= 1


## The player's fog state (0 hidden, 1 remembered, 2 visible) at a world point.
func _player_fog_at(world_pos: Vector2) -> int:
	if _grid == null:
		return 0
	return _grid.fog_state_at(GameManager.Team.PLAYER, _grid.world_to_grid(world_pos))


func _draw_dot(map_pos: Vector2, team: Variant, radius: float) -> void:
	var color: Color = UIThemeTokens.team_color(team)
	draw_rect(Rect2(map_pos - Vector2.ONE * radius * 0.5, Vector2.ONE * radius), color, true)


## What the player is looking at, in sim/world pixels: the 3D camera's
## ground trapezoid while the 3D shell runs (the hidden Camera2D does not
## follow the 3D rig), else empty and the 2D camera rect is drawn instead.
func view_outline() -> PackedVector2Array:
	var shell: Node = Presentation3D.shell(get_tree())
	if shell == null or not shell.has_method("view_footprint"):
		return PackedVector2Array()
	var pc: Node = get_node_or_null("/root/Main/PlayerController")
	var underground: bool = pc != null and pc.has_method("is_underground_view") \
		and bool(pc.call("is_underground_view"))
	return clip_to_layer(shell.call("view_footprint"), underground)


## Trims the camera trapezoid to the band the current view shows: the
## surface view never draws below row 0 (the snowfield in front of the board
## is not the mine), and the underground view never draws above row 1. The
## footprint's top and bottom edges are horizontal (the rig has no yaw or
## roll), so trimming moves each side's end point along that side.
static func clip_to_layer(footprint: PackedVector2Array, underground: bool) -> PackedVector2Array:
	if footprint.size() != 4:
		return footprint
	var ts := float(GridWorld.CELL_SIZE)
	var band_top: float = ts if underground else GridWorld.SURFACE_TOP * ts
	var band_bottom: float = (GridWorld.LAST_ROW + 1) * ts if underground else ts
	var tl := footprint[0]
	var tr := footprint[1]
	var br := footprint[2]
	var bl := footprint[3]
	var top := clampf(tl.y, band_top, band_bottom)
	var bottom := clampf(bl.y, band_top, band_bottom)
	var span := bl.y - tl.y
	if absf(span) < 0.001:
		return footprint
	var at_top := (top - tl.y) / span
	var at_bottom := (bottom - tl.y) / span
	return PackedVector2Array([
		Vector2(lerpf(tl.x, bl.x, at_top), top),
		Vector2(lerpf(tr.x, br.x, at_top), top),
		Vector2(lerpf(tr.x, br.x, at_bottom), bottom),
		Vector2(lerpf(tl.x, bl.x, at_bottom), bottom)])


func _draw_camera_view() -> void:
	var footprint := view_outline()
	if footprint.size() == 4:
		var pts := PackedVector2Array()
		for p in footprint:
			pts.append(world_to_map(p).clamp(Vector2.ZERO, size))
		pts.append(pts[0])
		draw_polyline(pts, Color(1.0, 1.0, 1.0, 0.7), 1.0)
		return
	if _camera != null:
		draw_rect(view_frame(), Color(1.0, 1.0, 1.0, 0.55), false, 1.0)


## What the 2D camera shows, in minimap pixels. The view can be larger than the
## map (sky, wide windows), so it is clipped: the frame would be drawn over the
## HUD next to the minimap.
func view_frame() -> Rect2:
	var view_size: Vector2 = _camera.get_viewport_rect().size / _camera.zoom
	var tl := world_to_map(_camera.global_position - view_size * 0.5)
	var br := world_to_map(_camera.global_position + view_size * 0.5)
	return Rect2(tl, (br - tl).max(Vector2(4.0, 4.0))).intersection(Rect2(Vector2.ZERO, size))
