## Underground depth cue: a ruler down the left edge that tracks the camera and
## names each mining layer beside the rock it belongs to, plus a line across
## the mine at the deepest layer the player's miners can dig. Locked layers say
## what opens them. Sits below the HUD, never takes input.
class_name DepthRuler
extends CanvasLayer

const LEFT: float = 22.0
const TICK: float = 14.0
const FONT_SIZE: int = 15
const SUB_FONT_SIZE: int = 12
const OPEN_COLOR := Color(1.0, 0.82, 0.5, 0.95)
const LOCKED_COLOR := Color(0.58, 0.65, 0.76, 0.75)
const LIMIT_COLOR := Color(1.0, 0.62, 0.26, 0.6)

var _camera: Camera3D
var _canvas: Control
var _last_view := Transform3D()
var _last_reach := -1


func _ready() -> void:
	layer = 0
	visible = false
	_canvas = Control.new()
	_canvas.name = "RulerCanvas"
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.draw.connect(_draw_ruler)
	_canvas.resized.connect(_canvas.queue_redraw)
	add_child(_canvas)


func setup(camera: Camera3D) -> void:
	_camera = camera


func set_underground_view(underground: bool) -> void:
	visible = underground


func _process(_delta: float) -> void:
	if not visible or _camera == null:
		return
	var reach := LayerIndicator.max_layer()
	if reach == _last_reach and _camera.global_transform.is_equal_approx(_last_view):
		return
	_last_reach = reach
	_last_view = _camera.global_transform
	_canvas.queue_redraw()


## What the player needs for a layer, or "" when miners can already dig it.
static func lock_text(layer_index: int, reach: int) -> String:
	if layer_index <= reach:
		return ""
	if layer_index > 4 and ResearchManager.has_branch(GameManager.Team.PLAYER, "surface_war"):
		return "Sealed by Surface Warfare"
	for level: int in Constants.MINER_STATS:
		if int(Constants.MINER_STATS[level].max_layer) >= layer_index:
			return "Needs Miner Lv %d" % level
	return "Locked"


## Screen y of the top edge of a layer (1-based; LAYERS + 1 = mine floor).
func _edge_y(layer_index: int) -> float:
	var row := 1 + (layer_index - 1) * Constants.ROWS_PER_LAYER
	var point := Vector3(_camera.global_position.x, Presentation3D.rock_height,
		row * GridWorld.CELL_SIZE * Presentation3D.WORLD_SCALE)
	if _camera.is_position_behind(point):
		return -INF
	return _camera.unproject_position(point).y


func _draw_ruler() -> void:
	if _camera == null or not _camera.is_inside_tree():
		return
	var font := _canvas.get_theme_font("font", "Label")
	var zoom: float = SettingsManager.get_ui_scale()
	var reach := LayerIndicator.max_layer()
	var shown := ""
	# Soft backing strip keeps the labels readable over bright ore.
	var first := maxf(_edge_y(1), 0.0)
	var strip := Rect2(0.0, first, 190.0 * zoom, maxf(_edge_y(Constants.LAYERS + 1) - first, 0.0))
	for step in range(4):
		_canvas.draw_rect(Rect2(strip.position, Vector2(strip.size.x * (1.0 - step * 0.22), strip.size.y)), Color(0.04, 0.05, 0.08, 0.2))
	for index in range(1, Constants.LAYERS + 1):
		var top := _edge_y(index)
		var bottom := _edge_y(index + 1)
		if top == -INF or bottom == -INF:
			continue
		var locked := lock_text(index, reach)
		var color := OPEN_COLOR if locked.is_empty() else LOCKED_COLOR
		_canvas.draw_line(Vector2(LEFT, top + 2.0), Vector2(LEFT, bottom - 2.0), color, 3.0)
		_canvas.draw_line(Vector2(LEFT, top + 2.0), Vector2(LEFT + TICK, top + 2.0), color, 2.0)
		var text_at := Vector2(LEFT + TICK, (top + bottom) * 0.5 + FONT_SIZE * 0.35 * zoom)
		_draw_label(font, text_at, "L%d" % index, int(FONT_SIZE * zoom), color)
		# Neighboring layers behind the same lock say it once.
		if not locked.is_empty() and locked != shown:
			shown = locked
			_draw_label(font, text_at + Vector2(30.0 * zoom, 0.0), locked, int(SUB_FONT_SIZE * zoom), color)
	if reach < Constants.LAYERS:
		var y := _edge_y(reach + 1)
		if y != -INF:
			_canvas.draw_dashed_line(Vector2(LEFT, y), Vector2(_canvas.size.x, y), LIMIT_COLOR, 2.0, 10.0)


func _draw_label(font: Font, at: Vector2, text: String, size: int, color: Color) -> void:
	_canvas.draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 5, Color(0.03, 0.04, 0.07, 0.9))
	_canvas.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
