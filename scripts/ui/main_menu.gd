extends Control

## Main menu: a live 3D diorama of the frozen front (MenuDiorama3D — the
## game's own keeps, units, lanterns and the smoking volcano at dusk) behind a
## left-aligned title column: display title, primary Play, secondary actions,
## and a compact glass options panel. Play leads into the faction-select card
## (unchanged flow: title → difficulty/mode → faction → Play).

const UIThemeTokens = preload("res://scripts/ui/ui_theme_tokens.gd")
const SettingsPanel = preload("res://scripts/ui/settings_panel.gd")
const TutorialPanel = preload("res://scripts/ui/tutorial_panel.gd")

var _difficulty_option: OptionButton
var _adaptive_check: CheckBox
var _settings_panel: Control
var _tutorial_panel: Control
var _online: OnlineLobby
# Two-step menu — the title column leads into faction select.
var _main_center: Control
var _faction_center: CenterContainer
var _faction_dim: ColorRect
var _selected_faction_id: String = ""
var _faction_cards: Dictionary = {}  # faction_id -> PanelContainer
var _play_button: Button
var _seed_edit: LineEdit
# Faction-themed background particles on the select screen.
var _faction_particles: CPUParticles2D
const _FACTION_PARTICLE_COLORS: Dictionary = {
	"arcane": Color(0.77, 0.52, 0.99, 0.55),  # purple sparks
	"brute": Color(0.97, 0.44, 0.44, 0.55),  # red embers
	"industrial": Color(0.98, 0.79, 0.21, 0.45),  # yellow steam
	"wild": Color(0.62, 0.86, 0.35, 0.5),  # drifting leaves
}
var _diorama: Control
var _title_label: Label
# Endless mode pick: set by the PLAY / ENDLESS MODE buttons before the faction
# screen, committed to GameManager in _on_play.
var _endless_pick: bool = false
var _first_person_pick: bool = false
var _faction_title: Label
var _faction_hint: Label
var _sides_picker: OptionButton
var _time: float = 0.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	resized.connect(_on_resized)
	UIThemeTokens.apply_colorblind_palette(SettingsManager.get_colorblind())
	SettingsManager.setting_changed.connect(_on_setting_changed)
	_build_background()
	_build_card()
	_build_faction_select()
	_settings_panel = SettingsPanel.create()
	add_child(_settings_panel)
	_tutorial_panel = TutorialPanel.create()
	add_child(_tutorial_panel)
	_online = OnlineLobby.create()
	add_child(_online)
	_online.closed.connect(func() -> void: _main_center.visible = true)
	# Back from an online match: straight to the room everybody is still in.
	if Net.in_room():
		_open_online()


func _open_online() -> void:
	_main_center.visible = false
	_online.open()


func _on_setting_changed(what: StringName) -> void:
	if what == &"colorblind":
		UIThemeTokens.apply_colorblind_palette(SettingsManager.get_colorblind())


func _on_resized() -> void:
	if is_instance_valid(_faction_particles):
		_reposition_faction_particles()


func _process(delta: float) -> void:
	_time += delta
	# A slow ember breath on the title so the screen never feels frozen.
	if is_instance_valid(_title_label) and not SettingsManager.get_reduced_motion():
		var glow: float = 0.5 + 0.5 * sin(_time * 1.3)
		_title_label.add_theme_color_override("font_shadow_color", Color(1.0, 0.5, 0.18, 0.22 + 0.18 * glow))


# ─── Background ───

func _build_background() -> void:
	# Solid fallback under the 3D view (first frame / headless).
	var base := ColorRect.new()
	base.color = Color("#0B1220")
	base.set_anchors_preset(Control.PRESET_FULL_RECT)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(base)
	_diorama = MenuDiorama3D.new()
	_diorama.name = "Diorama"
	add_child(_diorama)
	# Legibility: darken the left third (title column) and the bottom edge.
	var side := TextureRect.new()
	side.set_anchors_preset(Control.PRESET_FULL_RECT)
	side.mouse_filter = Control.MOUSE_FILTER_IGNORE
	side.stretch_mode = TextureRect.STRETCH_SCALE
	side.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	side.texture = _gradient_texture(true, [
		[0.0, Color(0.03, 0.05, 0.09, 0.92)], [0.3, Color(0.03, 0.05, 0.09, 0.72)],
		[0.55, Color(0.03, 0.05, 0.09, 0.0)], [1.0, Color(0.03, 0.05, 0.09, 0.0)]])
	add_child(side)
	var bottom := TextureRect.new()
	bottom.set_anchors_preset(Control.PRESET_FULL_RECT)
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.stretch_mode = TextureRect.STRETCH_SCALE
	bottom.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bottom.texture = _gradient_texture(false, [
		[0.0, Color(0.03, 0.05, 0.09, 0.55)], [0.14, Color(0.03, 0.05, 0.09, 0.0)],
		[0.78, Color(0.03, 0.05, 0.09, 0.0)], [1.0, Color(0.03, 0.05, 0.09, 0.8)]])
	add_child(bottom)


func _gradient_texture(horizontal: bool, stops: Array) -> GradientTexture2D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array()
	g.colors = PackedColorArray()
	for stop in stops:
		g.add_point(stop[0], stop[1])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.width = 256 if horizontal else 4
	tex.height = 4 if horizontal else 256
	tex.fill_from = Vector2(0, 0)
	tex.fill_to = Vector2(1, 0) if horizontal else Vector2(0, 1)
	return tex


func _make_soft_dot_texture() -> ImageTexture:
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for x in range(8):
		for y in range(8):
			var d: float = Vector2(x - 3.5, y - 3.5).length()
			if d <= 3.5:
				img.set_pixel(x, y, Color(1, 1, 1, clampf(1.0 - d / 3.5, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


# ─── Title column ───

func _build_card() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	margin.custom_minimum_size = Vector2(560, 0)
	margin.add_theme_constant_override("margin_left", 88)
	margin.add_theme_constant_override("margin_top", 60)
	margin.add_theme_constant_override("margin_bottom", 48)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)
	_main_center = margin

	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 10)
	column.custom_minimum_size = Vector2(420, 0)
	column.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	margin.add_child(column)

	var eyebrow := Label.new()
	eyebrow.text = "F R O S T   M I N E S   ·   R E A L - T I M E   S T R A T E G Y"
	eyebrow.add_theme_font_size_override("font_size", 12)
	eyebrow.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_GOLD)
	UIThemeTokens.apply_display_font(eyebrow)
	column.add_child(eyebrow)

	_title_label = Label.new()
	_title_label.text = "MINE\nATTACK"
	_title_label.add_theme_font_size_override("font_size", 96)
	_title_label.add_theme_constant_override("line_spacing", -26)
	_title_label.add_theme_color_override("font_color", Color("#F2F6FB"))
	_title_label.add_theme_color_override("font_outline_color", Color("#0B1120"))
	_title_label.add_theme_constant_override("outline_size", 12)
	_title_label.add_theme_color_override("font_shadow_color", Color(1.0, 0.5, 0.18, 0.3))
	_title_label.add_theme_constant_override("shadow_offset_x", 0)
	_title_label.add_theme_constant_override("shadow_offset_y", 6)
	_title_label.add_theme_constant_override("shadow_outline_size", 22)
	UIThemeTokens.apply_display_font(_title_label)
	column.add_child(_title_label)

	var tagline := Label.new()
	tagline.text = "Dig deep. Hold the line. Outlast the volcano."
	tagline.add_theme_font_size_override("font_size", 17)
	tagline.add_theme_color_override("font_color", Color("#B8C4D6"))
	column.add_child(tagline)

	var rule := ColorRect.new()
	rule.color = Color(UIThemeTokens.COLOR_TEXT_GOLD, 0.55)
	rule.custom_minimum_size = Vector2(320, 2)
	rule.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	column.add_child(rule)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 10)
	column.add_child(spacer)

	_add_menu_button(column, "PLAY", func(): _choose_mode(false), true)
	_add_menu_button(column, "Play Online", _open_online, false)
	_add_menu_button(column, "Endless Mode", func(): _choose_mode(true), false)
	# Mouse look and WASD: no touch controls for this one yet.
	if not PlatformInfo.touch_controls_enabled():
		_add_menu_button(column, "First Person", func(): _choose_mode(false, true), false)
	_add_menu_button(column, "Tutorial", func(): _tutorial_panel.visible = true, false)
	_add_menu_button(column, "Settings", func(): _settings_panel.visible = true, false)
	# iOS apps must not quit themselves (App Store review); Android uses Back.
	if not PlatformInfo.is_mobile():
		_add_menu_button(column, "Quit", func(): get_tree().quit(), false)

	var spacer2 := Control.new()
	spacer2.custom_minimum_size = Vector2(0, 8)
	column.add_child(spacer2)

	# Compact options panel.
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UIThemeTokens.make_panel_style())
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	panel.custom_minimum_size = Vector2(380, 0)
	column.add_child(panel)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 8)
	panel.add_child(grid)

	_difficulty_option = OptionButton.new()
	_difficulty_option.custom_minimum_size = Vector2(170, 0)
	for diff_name in GameManager.Difficulty.keys():
		_difficulty_option.add_item(diff_name.capitalize())
	_difficulty_option.selected = GameManager.difficulty
	_adaptive_check = CheckBox.new()
	_adaptive_check.text = "Adaptive"
	_adaptive_check.tooltip_text = "AI difficulty adjusts mid-match to keep the game close"
	_adaptive_check.button_pressed = GameManager.adaptive_difficulty
	var diff_row := HBoxContainer.new()
	diff_row.add_theme_constant_override("separation", 8)
	diff_row.add_child(_difficulty_option)
	diff_row.add_child(_adaptive_check)
	_add_option_row(grid, "Difficulty", diff_row)

	var mode_option := OptionButton.new()
	mode_option.custom_minimum_size = Vector2(170, 0)
	mode_option.add_item("3D (recommended)")
	mode_option.add_item("2D legacy")
	mode_option.selected = 0 if SettingsManager.get_play_mode() == "3d" else 1
	mode_option.item_selected.connect(func(index: int): SettingsManager.set_play_mode("3d" if index == 0 else "2d"))
	_add_option_row(grid, "Mode", mode_option)

	if SettingsManager.is_supported():
		var res_option := OptionButton.new()
		res_option.custom_minimum_size = Vector2(170, 0)
		var available := SettingsManager.get_available_resolutions()
		var current := SettingsManager.get_resolution()
		if current not in available:
			available.append(current)  # Show the actual size (e.g. manually resized window).
		for res in available:
			res_option.add_item("%d × %d" % [res.x, res.y])
			if res == current:
				res_option.selected = res_option.item_count - 1
		res_option.item_selected.connect(func(index: int): SettingsManager.set_resolution(available[index]))
		_add_option_row(grid, "Resolution", res_option)

	var hint := Label.new()
	if PlatformInfo.touch_controls_enabled():
		hint.text = "Tap select / order  ·  Drag pan  ·  Pinch zoom  ·  Hold + drag box select"
	else:
		hint.text = "1–8 train  ·  Tab surface / mine  ·  R research  ·  Space pause"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_DIM)
	column.add_child(hint)

	var version := Label.new()
	var ver := str(ProjectSettings.get_setting("application/config/version", ""))
	version.text = ("v" + ver) if ver != "" else ""
	version.add_theme_font_size_override("font_size", 11)
	version.add_theme_color_override("font_color", Color(UIThemeTokens.COLOR_TEXT_DIM, 0.7))
	version.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	version.offset_left = -120
	version.offset_top = -30
	version.offset_right = -18
	version.offset_bottom = -10
	version.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	version.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(version)


func _add_option_row(grid: GridContainer, label_text: String, control: Control) -> void:
	var label := Label.new()
	label.text = label_text.to_upper()
	label.add_theme_font_size_override("font_size", 11)
	label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_DIM)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	grid.add_child(label)
	grid.add_child(control)


func _add_menu_button(parent: Control, text: String, callback: Callable, primary: bool) -> void:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(320, 58 if primary else 42)
	btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT if not primary else HORIZONTAL_ALIGNMENT_CENTER
	btn.add_theme_font_size_override("font_size", 24 if primary else 17)
	UIThemeTokens.apply_button_theme(btn, UIThemeTokens.ButtonVariant.PRIMARY if primary else UIThemeTokens.ButtonVariant.SECONDARY)
	if primary:
		UIThemeTokens.apply_display_font(btn)
	else:
		btn.text = "    " + text
	btn.pressed.connect(func(): AudioManager.play("click"))
	btn.pressed.connect(callback)
	# Subtle slide on hover so the column feels alive.
	btn.mouse_entered.connect(func(): _nudge(btn, 6.0))
	btn.mouse_exited.connect(func(): _nudge(btn, 0.0))
	parent.add_child(btn)


func _nudge(btn: Control, x: float) -> void:
	if SettingsManager.get_reduced_motion():
		return
	var tw := btn.create_tween()
	tw.tween_property(btn, "position:x", x, 0.12).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


# ─── Faction select ───

func _build_faction_select() -> void:
	_faction_dim = ColorRect.new()
	_faction_dim.color = Color(0.02, 0.035, 0.06, 0.62)
	_faction_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_faction_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_faction_dim.visible = false
	add_child(_faction_dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.visible = false
	add_child(center)
	_faction_center = center

	var card := PanelContainer.new()
	var card_style := UIThemeTokens.make_metal_card_style()
	card.add_theme_stylebox_override("panel", card_style)
	center.add_child(card)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 16)
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	card.add_child(vbox)

	var title := Label.new()
	_faction_title = title
	title.text = "CHOOSE YOUR FACTION"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 32)
	title.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_PRIMARY)
	title.add_theme_color_override("font_outline_color", Color("#0b1120"))
	title.add_theme_constant_override("outline_size", 8)
	UIThemeTokens.apply_display_font(title)
	vbox.add_child(title)

	var hint := Label.new()
	_faction_hint = hint
	hint.text = "The enemy's faction is hidden until you see one of its units"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_DIM)
	vbox.add_child(hint)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_child(row)

	for faction_id: String in FactionManager.FACTIONS:
		var faction: FactionData = FactionManager.FACTIONS[faction_id]
		row.add_child(_build_faction_card(faction))

	# Re-select the last pick so returning to the menu keeps the choice.
	if FactionManager.player_faction_id != "":
		_select_faction(FactionManager.player_faction_id)

	_build_faction_particles()

	# Map seed row: empty means "roll a fresh random map every match"; typing a
	# number (or using Reroll) pins that map so Play Again replays it.
	var seed_row := HBoxContainer.new()
	seed_row.add_theme_constant_override("separation", 8)
	seed_row.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_child(seed_row)

	var seed_label := Label.new()
	seed_label.text = "Map seed:"
	seed_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_PRIMARY)
	seed_row.add_child(seed_label)

	_seed_edit = LineEdit.new()
	_seed_edit.custom_minimum_size = Vector2(160, 0)
	_seed_edit.placeholder_text = "Random"
	_seed_edit.text = str(GameManager.map_seed) if GameManager.map_seed >= 0 else ""
	seed_row.add_child(_seed_edit)

	var reroll := Button.new()
	reroll.text = "Reroll"
	reroll.custom_minimum_size = Vector2(90, 0)
	reroll.add_theme_font_size_override("font_size", 14)
	UIThemeTokens.apply_button_theme(reroll, UIThemeTokens.ButtonVariant.SECONDARY)
	reroll.tooltip_text = "Pick a random seed (replay the same map with Play Again)"
	reroll.pressed.connect(func(): AudioManager.play("click"))
	reroll.pressed.connect(func(): _seed_edit.text = str(randi()))
	seed_row.add_child(reroll)
	_build_map_theme_picker(seed_row)
	_sides_picker = OptionButton.new()
	_sides_picker.name = "SidesPicker"
	for sides in range(2, 5):
		_sides_picker.add_item("%d sides" % sides, sides)
	_sides_picker.tooltip_text = "How many keeps are at war. Three and four play on a round map with gold in its crater"
	_sides_picker.item_selected.connect(func(_index: int): _update_faction_hint())
	seed_row.add_child(_sides_picker)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 16)
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_child(buttons)

	var back := Button.new()
	back.text = "Back"
	back.custom_minimum_size = Vector2(160, 40)
	back.add_theme_font_size_override("font_size", 16)
	UIThemeTokens.apply_button_theme(back, UIThemeTokens.ButtonVariant.SECONDARY)
	back.pressed.connect(func(): AudioManager.play("click"))
	back.pressed.connect(_show_main_card)
	buttons.add_child(back)

	_play_button = Button.new()
	_play_button.text = "Play"
	_play_button.custom_minimum_size = Vector2(240, 48)
	_play_button.add_theme_font_size_override("font_size", 20)
	UIThemeTokens.apply_button_theme(_play_button, UIThemeTokens.ButtonVariant.PRIMARY)
	_play_button.disabled = _selected_faction_id == ""
	_play_button.pressed.connect(func(): AudioManager.play("click"))
	_play_button.pressed.connect(_on_play)
	buttons.add_child(_play_button)


## Cosmetic map theme dropdown (persisted). Only the 3D look changes — the
## board, seed and rules are identical across themes.
func _build_map_theme_picker(row: HBoxContainer) -> void:
	var label := Label.new()
	label.text = "  Map:"
	label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_PRIMARY)
	row.add_child(label)
	var picker := OptionButton.new()
	picker.name = "MapThemePicker"
	picker.custom_minimum_size = Vector2(190, 0)
	var ids: Array[String] = [MapTheme3D.RANDOM_ID]
	ids.append_array(MapTheme3D.ids())
	var saved := SettingsManager.get_map_theme()
	for i in range(ids.size()):
		picker.add_icon_item(MapTheme3D.swatch_texture(ids[i]), MapTheme3D.display_name(ids[i]))
		picker.set_item_metadata(i, ids[i])
		if ids[i] != MapTheme3D.RANDOM_ID:
			picker.set_item_tooltip(i, str(MapTheme3D.THEMES[ids[i]]["blurb"]))
		if ids[i] == saved:
			picker.selected = i
	picker.tooltip_text = "Cosmetic map theme (3D mode): colors, foliage and lighting only"
	picker.item_selected.connect(func(index: int): SettingsManager.set_map_theme(str(picker.get_item_metadata(index))))
	row.add_child(picker)


func _build_faction_card(faction: FactionData) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(260, 340)
	panel.add_theme_stylebox_override("panel", UIThemeTokens.make_faction_card_style(faction.menu_color, false))
	_faction_cards[faction.faction_id] = panel

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	panel.add_child(vbox)

	var icon := TextureRect.new()
	icon.texture = faction.icon
	icon.custom_minimum_size = Vector2(64, 64)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(icon)

	var name_label := Label.new()
	name_label.text = faction.faction_name.to_upper()
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.add_theme_font_size_override("font_size", 22)
	name_label.add_theme_color_override("font_color", faction.menu_color)
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(name_label)

	var desc := Label.new()
	desc.text = faction.description
	desc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.add_theme_font_size_override("font_size", 12)
	desc.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_DIM)
	desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(desc)

	var bullets := VBoxContainer.new()
	bullets.add_theme_constant_override("separation", 4)
	bullets.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_child(bullets)

	for highlight: String in faction.highlights:
		var bullet := Label.new()
		bullet.text = "• " + highlight
		bullet.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		bullet.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		bullet.add_theme_font_size_override("font_size", 12)
		bullet.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_PRIMARY)
		bullet.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bullets.add_child(bullet)

	# Push the Select button to the bottom so all cards share the same structure.
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(spacer)

	var select := Button.new()
	select.text = "Select"
	select.custom_minimum_size = Vector2(140, 36)
	select.add_theme_font_size_override("font_size", 15)
	UIThemeTokens.apply_button_theme(select, UIThemeTokens.ButtonVariant.SECONDARY)
	select.pressed.connect(func(): AudioManager.play("click"))
	select.pressed.connect(_select_faction.bind(faction.faction_id))
	vbox.add_child(select)
	return panel


## Faction-colored motes rising from the bottom edge while the faction select
## screen is open; tinted by the current pick.
func _build_faction_particles() -> void:
	_faction_particles = CPUParticles2D.new()
	_faction_particles.name = "FactionParticles"
	_faction_particles.amount = 60
	_faction_particles.lifetime = 5.0
	_faction_particles.preprocess = 5.0  # Already drifting when the screen opens.
	_faction_particles.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	_faction_particles.emission_rect_extents = Vector2(960, 8)
	_faction_particles.direction = Vector2(0, -1)
	_faction_particles.spread = 15.0
	_faction_particles.initial_velocity_min = 12.0
	_faction_particles.initial_velocity_max = 35.0
	_faction_particles.gravity = Vector2(0, -6)
	_faction_particles.scale_amount_min = 0.6
	_faction_particles.scale_amount_max = 1.8
	_faction_particles.texture = _make_soft_dot_texture()
	_faction_particles.emitting = _selected_faction_id != ""
	if _selected_faction_id != "":
		_faction_particles.color = _FACTION_PARTICLE_COLORS[_selected_faction_id]
	add_child(_faction_particles)
	# Behind the faction cards, in front of the backdrop.
	move_child(_faction_particles, _faction_center.get_index())
	_reposition_faction_particles.call_deferred()


func _reposition_faction_particles() -> void:
	if not is_instance_valid(_faction_particles):
		return
	_faction_particles.position = Vector2(size.x * 0.5, size.y + 10.0)
	_faction_particles.emission_rect_extents = Vector2(size.x * 0.55, 8.0)


func _select_faction(faction_id: String) -> void:
	_selected_faction_id = faction_id
	for id: String in _faction_cards:
		var faction: FactionData = FactionManager.FACTIONS[id]
		var selected := id == faction_id
		_faction_cards[id].add_theme_stylebox_override("panel", UIThemeTokens.make_faction_card_style(faction.menu_color, selected))
		# Dim unselected cards so the active choice pops.
		var contents: VBoxContainer = _faction_cards[id].get_child(0)
		contents.modulate = Color.WHITE if selected else Color(0.80, 0.80, 0.84, 1.0)
	if _play_button != null:
		_play_button.disabled = false
	if _faction_particles != null:
		_faction_particles.color = _FACTION_PARTICLE_COLORS[faction_id]
		_faction_particles.emitting = _faction_center.visible


## PLAY (standard) or ENDLESS MODE: remembers the pick and opens the
## faction screen, retitled for the mode.
func _choose_mode(endless: bool, first_person: bool = false) -> void:
	_endless_pick = endless
	_first_person_pick = first_person
	if _faction_title != null:
		_faction_title.text = "ENDLESS MODE — CHOOSE YOUR FACTION" if endless else "CHOOSE YOUR FACTION"
		if first_person:
			_faction_title.text = "FIRST PERSON — CHOOSE YOUR SIDE"
	if _sides_picker != null:
		# The round map exists in 3D only, and endless mode is built for one enemy.
		_sides_picker.visible = not endless and _play_scene_path().ends_with("main_3d.tscn")
	_update_faction_hint()
	_show_faction_select()


func _side_count() -> int:
	return _sides_picker.get_selected_id() if _sides_picker != null and _sides_picker.visible else 2


func _update_faction_hint() -> void:
	if _faction_hint == null:
		return
	if _first_person_pick:
		_faction_hint.text = "%s AI commanders run the war. You are one miner in it: dig gold, buy a class, and tip the balance" \
				% ["Two", "Three", "Four"][_side_count() - 2]
	elif _endless_pick:
		var key := str(_difficulty_option.selected)
		var best: float = SettingsManager.get_endless_best(key)
		var text := "5 quiet minutes to build up, then the enemy attacks without end. How long can you last?"
		if best > 0.0:
			text += "   Best: %d:%02d (wave %d)" % [int(best) / 60, int(best) % 60, SettingsManager.get_endless_best_wave(key)]
		_faction_hint.text = text
	elif _side_count() > 2:
		_faction_hint.text = "You against %s rivals, and they against each other. The last keep standing wins. Brute earns %d%% more gold here" \
				% [["two", "three"][_side_count() - 3], roundi((Constants.ROUND_FACTION_INCOME["brute"] - 1.0) * 100.0)]
	else:
		_faction_hint.text = "The enemy's faction is hidden until you see one of its units"


## Android Back (quit_on_go_back is off): close the open overlay or step
## back to the title card; only Back on the title card leaves the app.
func _notification(what: int) -> void:
	if what != NOTIFICATION_WM_GO_BACK_REQUEST or not is_inside_tree():
		return
	if _settings_panel != null and _settings_panel.visible:
		_settings_panel.visible = false
	elif _online != null and _online.visible:
		if Net.phase != Net.Phase.OFF:
			Net.leave_room()
		else:
			_online.visible = false
			_main_center.visible = true
	elif _faction_center != null and _faction_center.visible:
		_show_main_card()
	else:
		get_tree().quit()


func _show_faction_select() -> void:
	_main_center.visible = false
	_faction_dim.visible = true
	_faction_center.visible = true
	_reposition_faction_particles()
	_faction_particles.emitting = _selected_faction_id != ""


func _show_main_card() -> void:
	_faction_center.visible = false
	_faction_dim.visible = false
	_faction_particles.emitting = false
	_main_center.visible = true


func _on_play() -> void:
	GameManager.set_difficulty(_difficulty_option.selected as GameManager.Difficulty)
	GameManager.set_adaptive_difficulty(_adaptive_check.button_pressed)
	GameManager.set_endless_mode(_endless_pick)
	GameManager.set_first_person_mode(_first_person_pick)
	# First of all: a different number of sides starts every manager's books
	# afresh, factions and openers included.
	GameManager.set_world_profile_request(_play_world_profile(), _side_count())
	_commit_map_seed()
	FactionManager.set_player_faction(_selected_faction_id)
	FactionManager.pick_random_enemy_faction()
	GameManager.roll_ai_opener()
	# The Play target comes from the persisted Mode setting: "3d" enters the
	# main_3d shell, which mounts the untouched main.tscn sim itself; "2d"
	# loads main.tscn directly (the legacy 2D presentation). The matching
	# world profile (requested above) is the launch intent: main.gd's _enter_tree
	# resolves the MapDefinition (wide authored board vs. the 81x1 legacy
	# resource) and applies it before the grid initializes.
	# Each side's HQ and mine entrance land somewhere new every match.
	GameManager.set_random_layout_request(true)
	GameManager.set_map_theme_request(SettingsManager.get_map_theme())
	get_tree().change_scene_to_file(_play_scene_path())


## World profile the Play button requests alongside the scene, from the
## persisted play-mode setting: the legacy 81x1 main-style board for "2d",
## the wide authored board for "3d". main.gd's _enter_tree resolves the
## matching MapDefinition from this launch intent.
func _play_world_profile() -> String:
	if _side_count() > 2:
		return "round"
	return "legacy" if SettingsManager.get_play_mode() == "2d" and not _first_person_pick else "wide"


## Scene the Play button loads, from the persisted play-mode setting: the 3D
## shell by default, the standalone 2D sim for the legacy mode.
func _play_scene_path() -> String:
	return "res://scenes/main_3d.tscn" if SettingsManager.get_play_mode() == "3d" or _first_person_pick \
			else "res://scenes/main.tscn"


## Empty or non-numeric seed field = fresh random map every match; a parsed
## non-negative integer pins that map (locked so Play Again replays it).
func _commit_map_seed() -> void:
	var text: String = _seed_edit.text.strip_edges()
	if text != "" and text.is_valid_int() and text.to_int() >= 0:
		GameManager.set_map_seed(text.to_int())
	else:
		GameManager.clear_map_seed()
