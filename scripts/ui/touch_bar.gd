class_name TouchBar
extends VBoxContainer
## On-screen buttons for the keyboard-only actions on phones/tablets: select
## the army (Ctrl+F), attack-move (Q), formation (F), direct-control strike
## (Space) and Cancel (right-click / Esc: backs out of an armed mode, else
## clears the selection). Docked to the HUD's right edge, inside the safe
## area; shown only while PlatformInfo.touch_controls_enabled(). The HUD
## already has buttons for view, research, build and pause.

const BUTTON_SIZE := Vector2(112, 64)
const EDGE_MARGIN := 12.0

var _pc: PlayerController
var _army: Button
var _attack_move: Button
var _formation: Button
var _strike: Button
var _cancel: Button


static func create(pc: PlayerController) -> TouchBar:
	var bar := TouchBar.new()
	bar.name = "TouchBar"
	bar._pc = pc
	return bar


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 8)
	_army = _add("Army", "Select every fighter", func(): _pc.select_all_fighters())
	_attack_move = _add("Attack\nMove", "Then tap the ground: fighters attack anything on the way", func(): _pc.toggle_attack_move())
	_attack_move.toggle_mode = true
	_formation = _add("Line", "Cycle the group formation: line, column, spread", func(): _pc.cycle_formation())
	_strike = _add("Strike", "Attack with the unit you control", func(): _pc.possession_strike())
	_cancel = _add("Deselect", "Cancel the current mode, or clear the selection", func(): _pc.touch_cancel())
	_dock.call_deferred()
	get_viewport().size_changed.connect(_dock.call_deferred)
	refresh()


func _process(_delta: float) -> void:
	refresh()


## Sync visibility and labels with the controller state.
func refresh() -> void:
	visible = PlatformInfo.touch_controls_enabled() and _pc != null and is_instance_valid(_pc)
	if not visible:
		return
	var possessing: bool = _pc.possession.is_active()
	_strike.visible = possessing
	_attack_move.visible = not possessing
	_formation.visible = not possessing
	_attack_move.set_pressed_no_signal(_pc._attack_move_armed)
	_formation.text = _pc.get_formation_mode().capitalize()
	if possessing:
		_cancel.text = "Release"
	elif _pc.is_touch_armed():
		_cancel.text = "Cancel"
	else:
		_cancel.text = "Deselect"


func _add(label: String, tip: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = label
	b.tooltip_text = tip
	b.custom_minimum_size = BUTTON_SIZE
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 16)
	UIThemeTokens.apply_button_theme(b, UIThemeTokens.ButtonVariant.SECONDARY)
	b.pressed.connect(action)
	b.pressed.connect(func(): AudioManager.play("click"))
	add_child(b)
	return b


## Right edge, stacked up from just above the HUD's bottom bar (clear of the
## training-queue panel that grows down from the top), inside the safe area.
## The parent is the HUD root, whose rect is the UI-scaled logical canvas.
func _dock() -> void:
	set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	var inset: Vector4 = PlatformInfo.safe_area_insets(get_viewport())
	var parent := get_parent() as Control
	var parent_scale: float = maxf(0.01, parent.scale.x) if parent != null else 1.0
	var right: float = EDGE_MARGIN + inset.z / parent_scale
	var bottom: float = EDGE_MARGIN
	var bar: Control = parent.get_node_or_null("BottomBar") if parent != null else null
	if bar != null:
		bottom += maxf(0.0, parent.size.y - bar.position.y)
	var h: float = get_combined_minimum_size().y
	offset_left = -BUTTON_SIZE.x - right
	offset_right = -right
	offset_bottom = -bottom
	offset_top = -bottom - h
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN
