class_name UnitGuide
extends RefCounted

## "Unit guide" in the pause menu: every unit with its purpose, current numbers
## and matchups (UnitCard.facts). create() returns a hidden overlay to toggle
## with `visible`, same as SettingsPanel and TutorialPanel. The numbers are
## read again each time it opens.

const Tokens = preload("res://scripts/ui/ui_theme_tokens.gd")
const UNITS: Array[String] = ["miner", "swordsman", "archer", "wizard", "dragon", "pigeon", "engineer", "crawler"]


## Every unit the player can train, plus the ones only rivals bring.
static func units() -> Array[String]:
	var own: String = FactionManager.get_signature_unit(GameManager.Team.PLAYER)
	var all: Array[String] = UNITS.duplicate()
	if own != "":
		all.append(own)
	for id: String in Constants.SIGNATURE_UNITS:
		if id != own:
			all.append(id)
	return all


static func create() -> Control:
	var root := Control.new()
	root.name = "UnitGuide"
	root.process_mode = Node.PROCESS_MODE_ALWAYS
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.visible = false
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.06, 0.75)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			root.visible = false)
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", Tokens.make_metal_card_style())
	center.add_child(card)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	card.add_child(box)
	var title := Label.new()
	title.text = "UNIT GUIDE"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", Tokens.FONT_SIZE_TITLE)
	title.add_theme_color_override("font_color", Tokens.COLOR_TEXT_PRIMARY)
	box.add_child(title)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var grid := GridContainer.new()
	grid.name = "Units"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	scroll.add_child(grid)
	var close := Button.new()
	close.text = "Close"
	close.custom_minimum_size = Vector2(140, 40)
	close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	Tokens.apply_button_theme(close, Tokens.ButtonVariant.SECONDARY)
	close.pressed.connect(func() -> void:
		AudioManager.play("click")
		root.visible = false)
	box.add_child(close)
	root.visibility_changed.connect(func() -> void:
		if root.visible:
			scroll.custom_minimum_size = Vector2(800, clampf(root.get_viewport_rect().size.y - 190.0, 260.0, 720.0))
			_fill(grid))
	return root


static func _fill(grid: GridContainer) -> void:
	for child in grid.get_children():
		child.free()
	for id: String in units():
		var panel := PanelContainer.new()
		panel.name = id.capitalize()
		panel.add_theme_stylebox_override("panel", Tokens.make_recessed_panel_style())
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(panel)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		var margin := MarginContainer.new()
		for side in ["left", "right", "top", "bottom"]:
			margin.add_theme_constant_override("margin_" + side, 8)
		panel.add_child(margin)
		margin.add_child(row)
		var icon := TextureRect.new()
		icon.texture = UnitCard.icon(id)
		icon.custom_minimum_size = Vector2(48, 48)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(icon)
		row.add_child(UnitCard.facts(id))
