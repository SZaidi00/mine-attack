class_name StormReadout
extends CanvasLayer
## One big focal number while a snowstorm is coming or raging (Frostpunk's
## temperature dial): "SNOWSTORM INCOMING 4" during the warning, then
## "SNOWSTORM 12" counting down. Hidden otherwise and while underground.
## Sits above the HUD layer but ignores the mouse.

const FONT_SIZE: int = 44
const SUB_FONT_SIZE: int = 18
const TOP_MARGIN: float = 54.0
const COLOR_STORM: Color = Color(0.82, 0.93, 1.0)
const COLOR_WARNING: Color = Color(1.0, 0.78, 0.42)

var _box: VBoxContainer
var _title: Label
var _sub: Label
var _alpha: float = 0.0
var _underground: bool = false


func _ready() -> void:
	layer = 2
	_box = VBoxContainer.new()
	_box.name = "ReadoutBox"
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_box.position.y = TOP_MARGIN
	_box.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(_box)
	_title = _make_label(FONT_SIZE)
	_sub = _make_label(SUB_FONT_SIZE)
	_box.add_child(_title)
	_box.add_child(_sub)
	_box.modulate.a = 0.0
	_box.visible = false


func _make_label(size: int) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_outline_color", Color(0.02, 0.05, 0.1, 0.9))
	label.add_theme_constant_override("outline_size", maxi(4, size / 6))
	return label


## Text for a weather state. Returns {"show": bool, "title": String, "sub": String, "warning": bool}.
static func describe(warning_left: float, storm_left: float) -> Dictionary:
	if storm_left > 0.0:
		return {"show": true, "title": str(ceili(storm_left)), "sub": "SNOWSTORM", "warning": false}
	if warning_left > 0.0:
		return {"show": true, "title": str(ceili(warning_left)), "sub": "SNOWSTORM INCOMING", "warning": true}
	return {"show": false, "title": "", "sub": "", "warning": false}


func set_underground_view(underground: bool) -> void:
	_underground = underground


func is_showing() -> bool:
	return _box != null and _box.visible


func get_title_text() -> String:
	return _title.text if _title != null else ""


func _process(delta: float) -> void:
	var info: Dictionary = describe(
		WeatherManager.get_snowstorm_warning_remaining(),
		WeatherManager.get_snowstorm_remaining())
	var want: bool = info.show and not _underground
	_alpha = move_toward(_alpha, 1.0 if want else 0.0, delta * 3.0)
	_box.visible = _alpha > 0.01
	if not _box.visible:
		return
	_box.modulate.a = _alpha
	if want:
		_title.text = info.title
		_sub.text = info.sub
		var tone: Color = COLOR_WARNING if info.warning else COLOR_STORM
		_title.add_theme_color_override("font_color", tone)
		_sub.add_theme_color_override("font_color", tone)
	var scale_f: float = SettingsManager.get_ui_scale()
	_box.scale = Vector2(scale_f, scale_f)
	_box.pivot_offset = Vector2(_box.size.x * 0.5, 0.0)
