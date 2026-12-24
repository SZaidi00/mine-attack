class_name NetOverlay
extends CanvasLayer

## A line over the match while it cannot go on (loading, reconnecting), with a
## way out.

const Tokens = preload("res://scripts/ui/ui_theme_tokens.gd")

signal pressed()

var _label: Label
var _button: Button


func _init() -> void:
	layer = 90
	process_mode = Node.PROCESS_MODE_ALWAYS
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.035, 0.06, 0.8)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 18)
	center.add_child(column)
	_label = Label.new()
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", 24)
	_label.add_theme_color_override("font_color", Tokens.COLOR_TEXT_PRIMARY)
	column.add_child(_label)
	_button = Button.new()
	_button.custom_minimum_size = Vector2(180, 40)
	_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	Tokens.apply_button_theme(_button, Tokens.ButtonVariant.SECONDARY)
	_button.pressed.connect(pressed.emit)
	column.add_child(_button)


func show_text(text: String, button: String) -> void:
	_label.text = text
	_button.text = button
