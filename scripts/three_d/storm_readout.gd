class_name StormReadout
extends CanvasLayer
## One big focal number while a snowstorm or eruption is coming or underway
## (Frostpunk's temperature dial): "SNOWSTORM INCOMING 4" during the warning,
## then "SNOWSTORM 12" counting down; the volcano reads ERUPTION INCOMING /
## ERUPTION. Hidden otherwise and while underground.
## Sits above the HUD layer but ignores the mouse.

const FONT_SIZE: int = 44
const SUB_FONT_SIZE: int = 18
const TOP_MARGIN: float = 54.0
const COLOR_STORM: Color = Color(0.82, 0.93, 1.0)
const COLOR_WARNING: Color = Color(1.0, 0.78, 0.42)
const COLOR_ERUPTION: Color = Color(1.0, 0.52, 0.22)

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
## No countdown before a snowstorm: in 3D the mist streams rolling off the
## ridges are the warning (Backdrop3D.storm_surge). The storm itself still
## shows how long it lasts.
static func describe(_warning_left: float, storm_left: float) -> Dictionary:
	if storm_left > 0.0:
		return {"show": true, "title": str(ceili(storm_left)), "sub": "SNOWSTORM", "warning": false}
	return {"show": false, "title": "", "sub": "", "warning": false}


## Volcano-aware version: an eruption (warning or active) takes the readout
## over a snowstorm, matching StormOverlay. Adds a "volcano" key.
static func describe_weather(storm_warning: float, storm_left: float,
		volcano_warning: float, volcano_left: float) -> Dictionary:
	if volcano_left > 0.0:
		return {"show": true, "title": str(ceili(volcano_left)), "sub": "ERUPTION", "warning": false, "volcano": true}
	if volcano_warning > 0.0:
		return {"show": true, "title": str(ceili(volcano_warning)), "sub": "ERUPTION INCOMING", "warning": true, "volcano": true}
	var info: Dictionary = describe(storm_warning, storm_left)
	info["volcano"] = false
	return info


func set_underground_view(underground: bool) -> void:
	_underground = underground


func is_showing() -> bool:
	return _box != null and _box.visible


func get_title_text() -> String:
	return _title.text if _title != null else ""


func _process(delta: float) -> void:
	var info: Dictionary = describe_weather(
		WeatherManager.get_snowstorm_warning_remaining(),
		WeatherManager.get_snowstorm_remaining(),
		WeatherManager.get_volcano_warning_remaining(),
		WeatherManager.get_volcano_remaining())
	var want: bool = info.show and not _underground
	_alpha = move_toward(_alpha, 1.0 if want else 0.0, delta * 3.0)
	_box.visible = _alpha > 0.01
	if not _box.visible:
		return
	_box.modulate.a = _alpha
	if want:
		_title.text = info.title
		_sub.text = info.sub
		var tone: Color = COLOR_STORM
		if info.volcano:
			tone = COLOR_WARNING if info.warning else COLOR_ERUPTION
		elif info.warning:
			tone = COLOR_WARNING
		_title.add_theme_color_override("font_color", tone)
		_sub.add_theme_color_override("font_color", tone)
	var scale_f: float = SettingsManager.get_ui_scale()
	_box.scale = Vector2(scale_f, scale_f)
	_box.pivot_offset = Vector2(_box.size.x * 0.5, 0.0)
