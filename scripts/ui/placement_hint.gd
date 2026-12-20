## Cursor-side placement readout: while a build ghost is armed, a small label
## next to the mouse says why the cell is invalid (red) or what a wall drag
## will cost (gold). Screen-space (its own CanvasLayer), so it works the same
## under the 3D shell and the standalone 2D scene. Owned by
## PlayerBuildPlacement, freed with the build ghost.
class_name PlacementHint
extends CanvasLayer

const OFFSET := Vector2(22.0, 18.0)
const ERROR_COLOR := Color(1.0, 0.45, 0.4)
const INFO_COLOR := Color(1.0, 0.86, 0.5)

var _label: Label


func _init() -> void:
	name = "PlacementHint"
	layer = 20
	_label = Label.new()
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_size_override("font_size", 15)
	_label.add_theme_color_override("font_outline_color", Color(0.04, 0.05, 0.08, 0.95))
	_label.add_theme_constant_override("outline_size", 5)
	_label.visible = false
	add_child(_label)


## Shows text beside the cursor; an empty text hides the hint.
func show_at(text: String, screen_pos: Vector2, is_error: bool) -> void:
	_label.visible = text != ""
	if text == "":
		return
	_label.text = text
	_label.add_theme_color_override("font_color", ERROR_COLOR if is_error else INFO_COLOR)
	_label.reset_size()
	_label.position = screen_pos + OFFSET


func get_text() -> String:
	return _label.text if _label.visible else ""
