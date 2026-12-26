class_name FirstPersonHud
extends CanvasLayer

## HUD for first-person mode. Sits under the RTS HUD's layer, whose panels are
## hidden except for the ones this mode shares (pause menu, results screen,
## weather/lava banners). Labels and bars are nodes; the crosshair, compass,
## damage flash and world markers are drawn by FirstPersonReticle.

const Tokens = preload("res://scripts/ui/ui_theme_tokens.gd")
const _MINIMAP_SCENE: PackedScene = preload("res://scenes/ui/minimap.tscn")
const _RADIO_SEC: float = 6.0
## RTS HUD children that stay usable here.
const _KEPT_RTS_NODES: Array[String] = ["GameOverPanel", "PauseMenu"]

var view: FirstPersonView
var director: FirstPersonDirector
var reticle: FirstPersonReticle

var _root: Control
var _vitals: Control
var _purse_label: Label
var _purse_delta: Label
var _next_label: Label
var _class_label: Label
var _hp_bar: ProgressBar
var _hp_label: Label
var _stamina_bar: ProgressBar
var _pack_bar: ProgressBar
var _pack_label: Label
var _ability_label: Label
var _phase_label: Label
var _phase_time: Label
var _our_keep: ProgressBar
var _their_keep: ProgressBar
## By team, the rivals beyond the first one.
var _more_keeps: Dictionary = {}
var _prompt: Label
var _target_label: Label
var _goal_label: Label
var _notice_label: Label
var _radio_box: VBoxContainer
var _down_panel: VBoxContainer
var _down_title: Label
var _down_detail: Label
var _armory: PanelContainer
var _armory_rows: Array[Dictionary] = []
var _pick_row: Dictionary = {}
var _gear_rows: Dictionary = {}  # "weapon" / "armor" -> row
var _armory_purse: Label
var _fade: ColorRect
var _fade_tween: Tween
var _notice_left: float = 0.0
var _delta_left: float = 0.0
var _slow_tick: float = 0.0
var _rts_hud: Control
var _lost_class: String = ""


func setup(v: FirstPersonView) -> void:
	view = v
	director = v.director


func _ready() -> void:
	layer = 0
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rts_hud = get_node_or_null("/root/Main/UI/HUD")
	_root = Control.new()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	reticle = FirstPersonReticle.new()
	reticle.setup(view)
	_root.add_child(reticle)
	_build_top()
	_build_vitals()
	_build_purse()
	_build_center()
	_build_down_panel()
	_build_armory()
	_fade = ColorRect.new()
	_fade.color = Color(0.02, 0.03, 0.05, 0.0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_fade)
	_fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	director.purse_changed.connect(_on_purse_changed)
	director.radio.connect(show_radio)
	director.notice.connect(show_notice)
	director.avatar_died.connect(_on_avatar_died)
	GameManager.game_over.connect(_on_game_over)
	_refresh_purse()
	show_radio("Commander here. Dig gold, buy a class, then come and fight", false)


func _exit_tree() -> void:
	if GameManager.game_over.is_connected(_on_game_over):
		GameManager.game_over.disconnect(_on_game_over)


# ---------- Construction ----------

func _label(parent: Control, size: int, color: Color, align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0.02, 0.03, 0.05, 0.85))
	l.add_theme_constant_override("outline_size", 5)
	l.horizontal_alignment = align
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l


func _bar(parent: Control, width: float, height: float, color: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(width, height)
	bar.show_percentage = false
	bar.max_value = 1.0
	bar.step = 0.0
	bar.value = 1.0
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.03, 0.05, 0.08, 0.72)
	bg.set_corner_radius_all(3)
	var fill := StyleBoxFlat.new()
	fill.bg_color = color
	fill.set_corner_radius_all(3)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fill)
	parent.add_child(bar)
	return bar


func _corner_box(preset: Control.LayoutPreset, offset: Vector2, backed: bool = false) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 6)
	var outer: Control = box
	if backed:
		# Labels sit on snow and lamplight; a dark plate keeps them readable.
		var plate := PanelContainer.new()
		plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.03, 0.05, 0.08, 0.55)
		style.set_corner_radius_all(8)
		style.set_content_margin_all(14)
		plate.add_theme_stylebox_override("panel", style)
		plate.add_child(box)
		outer = plate
	_root.add_child(outer)
	_place(outer, preset, offset)
	return box


func _place(box: Control, preset: Control.LayoutPreset, offset: Vector2) -> void:
	box.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	if preset in [Control.PRESET_BOTTOM_LEFT, Control.PRESET_TOP_LEFT]:
		box.grow_horizontal = Control.GROW_DIRECTION_END
	elif preset in [Control.PRESET_BOTTOM_RIGHT, Control.PRESET_TOP_RIGHT]:
		box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	if preset in [Control.PRESET_BOTTOM_LEFT, Control.PRESET_BOTTOM_RIGHT, Control.PRESET_CENTER_BOTTOM]:
		box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	box.position += offset


func _build_top() -> void:
	var top := _corner_box(Control.PRESET_CENTER_TOP, Vector2(0, 58))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(row)
	_label(row, 15, Tokens.COLOR_TEXT_PRIMARY).text = "Our keep"
	_our_keep = _bar(row, 170, 10, Tokens.COLOR_PLAYER)
	_our_keep.fill_mode = ProgressBar.FILL_END_TO_BEGIN
	_phase_label = _label(row, 20, Tokens.COLOR_TEXT_GOLD, HORIZONTAL_ALIGNMENT_CENTER)
	_phase_label.custom_minimum_size.x = 150
	_their_keep = _bar(row, 170, 10, Tokens.COLOR_ENEMY)
	_label(row, 15, Tokens.COLOR_TEXT_PRIMARY).text = "Their keep"
	if GameManager.teams.size() > 2:
		# Bars above each other, told apart by color.
		var stack := VBoxContainer.new()
		stack.add_theme_constant_override("separation", 4)
		stack.alignment = BoxContainer.ALIGNMENT_CENTER
		stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(stack)
		row.move_child(stack, _their_keep.get_index())
		_their_keep.reparent(stack)
		for team in GameManager.teams.slice(2):
			_more_keeps[team] = _bar(stack, 170, 10, Tokens.team_color(team))
		(row.get_child(-1) as Label).text = "Their keeps"
	_phase_time = _label(top, 14, Tokens.COLOR_TEXT_DIM, HORIZONTAL_ALIGNMENT_CENTER)
	_radio_box = VBoxContainer.new()
	_radio_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_radio_box.alignment = BoxContainer.ALIGNMENT_BEGIN
	top.add_child(_radio_box)
	var map_box := _corner_box(Control.PRESET_TOP_RIGHT, Vector2(-24, 24))
	var minimap: Control = _MINIMAP_SCENE.instantiate()
	map_box.add_child(minimap)  # its _ready sets the RTS size
	if GameManager.teams.size() > 2:
		minimap.custom_minimum_size *= 1.35  # the round map keeps its true shape
	else:
		minimap.custom_minimum_size = Vector2(340, 124)
	minimap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var you := FirstPersonReticle.MapPin.new()
	you.setup(director, minimap)
	minimap.add_child(you)


func _build_vitals() -> void:
	var box := _corner_box(Control.PRESET_BOTTOM_LEFT, Vector2(24, -24), true)
	_vitals = box.get_parent()
	_goal_label = _label(box, 17, Tokens.COLOR_TEXT_GOLD)
	_class_label = _label(box, 26, Tokens.COLOR_TEXT_PRIMARY)
	Tokens.apply_display_font(_class_label)
	var hp_row := HBoxContainer.new()
	hp_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_row.add_theme_constant_override("separation", 10)
	box.add_child(hp_row)
	_hp_bar = _bar(hp_row, 300, 18, Color("#4FA36B"))
	_hp_label = _label(hp_row, 17, Tokens.COLOR_TEXT_PRIMARY)
	_stamina_bar = _bar(box, 300, 5, Color("#D9DEE6"))
	_stamina_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var pack_row := HBoxContainer.new()
	pack_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pack_row.add_theme_constant_override("separation", 10)
	box.add_child(pack_row)
	_pack_bar = _bar(pack_row, 300, 12, Tokens.COLOR_TEXT_GOLD)
	_pack_label = _label(pack_row, 15, Tokens.COLOR_TEXT_GOLD)


func _build_purse() -> void:
	var box := _corner_box(Control.PRESET_BOTTOM_RIGHT, Vector2(-24, -24), true)
	_purse_delta = _label(box, 18, Tokens.COLOR_TEXT_GOLD, HORIZONTAL_ALIGNMENT_RIGHT)
	_purse_label = _label(box, 34, Tokens.COLOR_TEXT_GOLD, HORIZONTAL_ALIGNMENT_RIGHT)
	Tokens.apply_display_font(_purse_label)
	_next_label = _label(box, 15, Tokens.COLOR_TEXT_DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	_ability_label = _label(box, 15, Tokens.COLOR_TEXT_PRIMARY, HORIZONTAL_ALIGNMENT_RIGHT)


func _build_center() -> void:
	var box := _corner_box(Control.PRESET_CENTER, Vector2(0, 92))
	_target_label = _label(box, 15, Tokens.COLOR_TEXT_PRIMARY, HORIZONTAL_ALIGNMENT_CENTER)
	_prompt = _label(box, 20, Tokens.COLOR_TEXT_PRIMARY, HORIZONTAL_ALIGNMENT_CENTER)
	_notice_label = _label(box, 18, Tokens.COLOR_LAVA_WARNING, HORIZONTAL_ALIGNMENT_CENTER)


func _build_down_panel() -> void:
	_down_panel = _corner_box(Control.PRESET_CENTER_BOTTOM, Vector2(0, -150))
	_down_title = _label(_down_panel, 40, Tokens.COLOR_TEXT_PRIMARY, HORIZONTAL_ALIGNMENT_CENTER)
	Tokens.apply_display_font(_down_title)
	_down_detail = _label(_down_panel, 19, Tokens.COLOR_TEXT_PRIMARY, HORIZONTAL_ALIGNMENT_CENTER)
	_down_panel.visible = false


func _build_armory() -> void:
	_armory = PanelContainer.new()
	var style: StyleBoxFlat = Tokens.make_panel_style()
	style.set_content_margin_all(24)
	_armory.add_theme_stylebox_override("panel", style)
	_root.add_child(_armory)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	_armory.add_child(column)
	var head := HBoxContainer.new()
	column.add_child(head)
	var title := _label(head, 28, Tokens.COLOR_TEXT_PRIMARY)
	title.text = "Armory"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Tokens.apply_display_font(title)
	_armory_purse = _label(head, 24, Tokens.COLOR_TEXT_GOLD)
	for i in range(Constants.FP_CLASS_ORDER.size()):
		var id: String = Constants.FP_CLASS_ORDER[i]
		var info: Dictionary = Constants.FP_CLASSES[id]
		var row := _armory_row(column, "%d  %s" % [i + 1, info.name],
			"%s Right mouse: %s." % [info.role, info.alt_text], view.pick_armory_slot.bind(i))
		row["id"] = id
		_armory_rows.append(row)
	column.add_child(HSeparator.new())
	_pick_row = _armory_row(column, "6  Better pick", "", func() -> void: director.buy_pick())
	_gear_rows["weapon"] = _armory_row(column, "7  Better weapon", "", func() -> void: director.buy_gear("weapon"))
	_gear_rows["armor"] = _armory_row(column, "8  Better armor", "", func() -> void: director.buy_gear("armor"))
	var foot := _label(column, 14, Tokens.COLOR_TEXT_DIM)
	foot.text = "A class is yours until you die in it. Switching between classes you own is free. Picks, weapons and armor are never lost. E closes."
	_armory.visible = false
	_center_armory()


func _center_armory() -> void:
	_armory.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	_armory.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_armory.grow_vertical = Control.GROW_DIRECTION_BOTH


func _armory_row(parent: Control, title: String, detail: String, action: Callable) -> Dictionary:
	var button := Button.new()
	button.custom_minimum_size = Vector2(700, 62)
	button.focus_mode = Control.FOCUS_NONE
	Tokens.apply_button_theme(button, Tokens.ButtonVariant.SECONDARY)
	button.pressed.connect(action)
	parent.add_child(button)
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(row)
	var texts := VBoxContainer.new()
	texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.add_theme_constant_override("separation", 0)
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(texts)
	_label(texts, 18, Tokens.COLOR_TEXT_PRIMARY).text = title
	var sub := _label(texts, 14, Tokens.COLOR_TEXT_DIM)
	sub.text = detail
	var price := _label(row, 18, Tokens.COLOR_TEXT_GOLD, HORIZONTAL_ALIGNMENT_RIGHT)
	price.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return { "button": button, "price": price, "detail": sub, "title": texts.get_child(0) }


# ---------- Frame ----------

func _process(delta: float) -> void:
	var playing: bool = GameManager.game_active
	_root.visible = playing
	# Paused or over, the RTS HUD's own panels (settings, results) are in use.
	if not playing or get_tree().paused:
		return
	_hide_rts_hud()
	_notice_left -= delta
	_notice_label.modulate.a = clampf(_notice_left * 2.0, 0.0, 1.0)
	_delta_left -= delta
	_purse_delta.modulate.a = clampf(_delta_left, 0.0, 1.0)
	var b := director.avatar
	var alive: bool = b != null and b.is_alive()
	reticle.visible = true
	_down_panel.visible = not alive
	_vitals.visible = alive
	if alive:
		_update_vitals(b)
	else:
		_update_down()
	_slow_tick -= delta
	if _slow_tick <= 0.0:
		_slow_tick = 0.1
		_update_war()
		_update_center(b if alive else null)
		_goal_label.text = goal_text()
		_goal_label.visible = _goal_label.text != ""
		if _armory.visible:
			_refresh_armory()


## The RTS HUD keeps running (it owns pause and results), so its own refresh
## may show a panel again; put it away every frame.
func _hide_rts_hud() -> void:
	if _rts_hud == null or not is_instance_valid(_rts_hud):
		return
	for child in _rts_hud.get_children():
		if child is CanvasItem and child.visible and not _KEPT_RTS_NODES.has(String(child.name)) \
				and not _is_banner(child):
			child.visible = false


func _is_banner(node: Node) -> bool:
	return node == _rts_hud.get("_lava_banner") or node == _rts_hud.get("_weather_banner") \
		or node == _rts_hud.get("_volcano_banner")


func _update_vitals(b: AvatarController) -> void:
	var unit := b.unit
	_hp_bar.value = clampf(float(unit.hp) / maxf(1.0, float(unit.data.max_hp)), 0.0, 1.0)
	_hp_label.text = "%d" % maxi(0, unit.hp)
	_stamina_bar.value = b.stamina / Constants.FP_STAMINA_SEC
	_stamina_bar.modulate.a = 0.25 if b.stamina >= Constants.FP_STAMINA_SEC else 0.9
	_pack_bar.get_parent().visible = b.is_miner()
	if b.is_miner():
		_pack_bar.value = float(b.pack_load()) / maxf(1.0, float(b.pack_size()))
		var load_text: String = "%d gold" % unit.carried_coin
		if unit.carried_timber > 0:
			load_text = "%d wood" % unit.carried_timber if unit.carried_coin == 0 else "%d gold, %d wood" % [unit.carried_coin, unit.carried_timber]
		_pack_label.text = "%s / %d" % [load_text, b.pack_size()]
	var ready: String = "ready" if b.alt_cooldown <= 0.0 else "%.0fs" % ceilf(b.alt_cooldown)
	if float(b.stats.alt_cooldown) <= 0.0:
		ready = "hold"
	_ability_label.text = "Right mouse: %s (%s)" % [b.stats.alt, ready]


func _update_down() -> void:
	_target_label.text = ""
	_prompt.text = ""
	if _lost_class != "" and _lost_class != "miner":
		_down_title.text = "%s lost" % Constants.FP_CLASSES[_lost_class].name
		_down_detail.text = "Back as a miner in %d" % ceili(director.respawn_left)
	else:
		_down_title.text = "You are down"
		_down_detail.text = "Back in the mine in %d" % ceili(director.respawn_left)


func _update_war() -> void:
	_phase_label.text = WarClock.phase_name(GameManager.war_level)
	var left: float = director.war.time_to_next()
	_phase_time.text = "%s in %d:%02d" % [WarClock.phase_name(GameManager.war_level + 1), int(left) / 60, int(left) % 60] \
		if left > 0.0 else "All keeps are crumbling" if not _more_keeps.is_empty() else "Both keeps are crumbling"
	var bars: Dictionary = {GameManager.Team.PLAYER: _our_keep, GameManager.Team.ENEMY: _their_keep}
	bars.merge(_more_keeps)
	for team: GameManager.Team in bars:
		var building := director.keep(team)
		(bars[team] as ProgressBar).value = 0.0 if building == null else \
			clampf(float(building.get("_hp")) / maxf(1.0, float(building.get("max_hp"))), 0.0, 1.0)


func _update_center(b: AvatarController) -> void:
	if b == null:
		return
	_prompt.text = _prompt_text(b)
	_target_label.text = _target_text(b)


func _prompt_text(b: AvatarController) -> String:
	if _armory.visible:
		return ""
	match director.ladder_action():
		&"up":
			return "E  Climb out"
		&"down":
			return "E  Climb down into the mine" if b.is_miner() else "Only miners fit down the shaft"
	if director.near_keep(Constants.FP_ARMORY_RADIUS):
		return "E  Armory"
	return ""


func _target_text(b: AvatarController) -> String:
	var cell: Vector2i = b.aim_cell()
	if cell != AvatarController.NO_CELL:
		return rock_text(b, cell)
	var tree: Vector2i = b.aim_tree()
	if tree != AvatarController.NO_CELL:
		return "Burning tree" if b.unit._grid.forest.is_burning(tree) else "Pine  %d wood" % b.unit._grid.forest.wood_at(tree)
	var target := b.find_target(float(b.stats.range), AvatarController.RANGED_CONE if b.is_ranged() else AvatarController.MELEE_CONE)
	if target is Unit:
		return "%s  %d" % [String((target as Unit).data.unit_name).capitalize(), (target as Unit).hp]
	if target != null:
		if target.is_in_group("buildings"):
			return "Enemy keep"
		return "Enemy tower" if target.is_in_group("towers") else ("Enemy wall" if target.is_in_group("walls") else ("Enemy lumber camp" if target.is_in_group("lumber_camps") else "Enemy lantern"))
	return ""


static func rock_text(b: AvatarController, cell_pos: Vector2i) -> String:
	var cell: GridWorld.Cell = b.unit._grid.get_cell(cell_pos)
	if cell == null:
		return ""
	var problem: String = b.dig_problem(cell_pos)
	if problem != "":
		return problem
	if cell.type == GridWorld.CellType.WALL:
		return "The great wall. Breaking it opens their mine"
	if cell.coin_remaining > 0:
		return "Gold vein  %d" % cell.coin_remaining
	return "Rock"


## One line on what to do next. Follows the career, not a script, so it is
## still right after a death or a class change.
func goal_text() -> String:
	var b := director.avatar
	if b == null or not b.is_alive():
		return ""
	if not b.is_miner():
		if director.near_keep(Constants.FP_ARMORY_RADIUS):
			for kind: String in ["weapon", "armor"]:
				var price: int = director.next_gear_price(kind)
				if price > 0 and director.purse >= price:
					return "You can afford better gear: %s. Press E" % Constants.FP_GEAR[b.class_id][kind]
			return "Follow the front marker and fight. Kills pay coin"
		return ""
	var unit := b.unit
	var full: bool = b.pack_load() >= b.pack_size()
	if unit.is_underground:
		if full:
			return "Pack full. Climb out and take it to the keep"
		return "Hold left mouse on the rock. Gold shines" if director.mined == 0 and unit.carried_coin < 10 else ""
	if unit.works_surface_gold and not full:
		return ""
	if unit.carried_coin > 0:
		return "Carry the gold to your keep"
	if unit.carried_timber > 0:
		return "Pack full. Take the wood to a lumber camp or your keep" if full else ""
	var cheapest: String = cheapest_unowned()
	if cheapest != "" and director.purse >= FirstPersonDirector.class_price(cheapest):
		return "You can afford the %s. Press E at your keep" % Constants.FP_CLASSES[cheapest].name
	if director.mined > 0:
		return ""
	if not GridWorld.layout.surface_gold().is_empty():
		return "Dig in the mine, or fetch big loads from the crater"
	return "Go to the mine and climb down"


func cheapest_unowned() -> String:
	for id: String in Constants.FP_CLASS_ORDER:
		if not director.owns(id):
			return id
	return ""


# ---------- Events ----------

func on_avatar_changed(b: AvatarController) -> void:
	if _class_label == null:
		return
	_class_label.text = Constants.FP_CLASSES[b.class_id].name
	_lost_class = ""
	reticle.on_avatar_changed(b)
	_refresh_purse()


func on_struck(kind: StringName, target: Node2D) -> void:
	if kind == &"unit" or kind == &"structure":
		reticle.show_hit(target is Unit and (target as Unit)._state == Unit.State.DEAD)


func show_notice(text: String) -> void:
	_notice_label.text = text
	_notice_left = 2.4


func show_radio(text: String, urgent: bool) -> void:
	var line := _label(_radio_box, 18, Tokens.COLOR_LAVA_WARNING if urgent else Tokens.COLOR_TEXT_PRIMARY, HORIZONTAL_ALIGNMENT_CENTER)
	line.text = text
	while _radio_box.get_child_count() > 3:
		var oldest := _radio_box.get_child(0)
		_radio_box.remove_child(oldest)
		oldest.queue_free()
	var tween := line.create_tween()
	tween.tween_interval(_RADIO_SEC)
	tween.tween_property(line, "modulate:a", 0.0, 0.8)
	tween.tween_callback(line.queue_free)
	if urgent:
		AudioManager.play("alarm", Vector2.INF, -14.0)


func _on_purse_changed(_coin: int, delta: int, reason: String) -> void:
	_purse_delta.text = "%+d  %s" % [delta, reason]
	_delta_left = 2.6
	_refresh_purse()


func _refresh_purse() -> void:
	_purse_label.text = "%d coins" % director.purse
	var id := cheapest_unowned()
	_next_label.text = "" if id == "" else "%s costs %d" % [Constants.FP_CLASSES[id].name, FirstPersonDirector.class_price(id)]


func set_armory_visible(on: bool) -> void:
	_armory.visible = on
	if on:
		_refresh_armory()
		_center_armory()


func _refresh_armory() -> void:
	_armory_purse.text = "%d coins" % director.purse
	for row: Dictionary in _armory_rows:
		var id: String = row.id
		var price: int = FirstPersonDirector.class_price(id)
		var current: bool = director.avatar != null and director.avatar.class_id == id
		(row.price as Label).text = "Current" if current else ("Owned" if director.owns(id) else str(price))
		(row.button as Button).disabled = current or (not director.owns(id) and director.purse < price)
		(row.button as Button).modulate.a = 0.55 if (row.button as Button).disabled and not current else 1.0
	var best: bool = director.has_best_pick()
	var next: int = director.next_pick_price()
	(_pick_row.price as Label).text = "Best" if best else (str(next) if next > 0 else "Free")
	(_pick_row.button as Button).disabled = best or director.purse < next
	if best:
		(_pick_row.detail as Label).text = "Level %d. Digs every layer." % director.pick_level
	elif director.commander_pays_pick():
		(_pick_row.detail as Label).text = "Level %d now. Your layers are dug out, so the commander pays the rest." % director.pick_level
	else:
		(_pick_row.detail as Label).text = "Level %d now. The next one digs faster, deeper and carries more." % director.pick_level
	for kind: String in _gear_rows:
		_refresh_gear_row(kind)


## Weapon and armor of the class being worn, with what the next level brings.
func _refresh_gear_row(kind: String) -> void:
	var row: Dictionary = _gear_rows[kind]
	var b := director.avatar
	if b == null:
		return
	(row.button as Button).visible = Constants.FP_GEAR[b.class_id].has(kind)
	if not (row.button as Button).visible:
		return
	var level: int = director.gear_level(b.class_id, kind)
	var price: int = director.next_gear_price(kind)
	var base: float = float(b.stats.damage if kind == "weapon" else b.stats.hp)
	var unit_name: String = "damage" if kind == "weapon" else "health"
	(row.title as Label).text = "%s  Better %s" % ["7" if kind == "weapon" else "8", Constants.FP_GEAR[b.class_id][kind]]
	(row.price as Label).text = str(price) if price > 0 else "Best"
	(row.button as Button).disabled = price <= 0 or director.purse < price
	(row.button as Button).modulate.a = 0.55 if (row.button as Button).disabled else 1.0
	var now: int = roundi(base * Constants.FP_GEAR_MULT[level])
	(row.detail as Label).text = "%s, level %d. %d %s." % [Constants.FP_CLASSES[b.class_id].name, level, now, unit_name] if price <= 0 \
		else "%s, level %d. %d %s now, %d with the next one." % [Constants.FP_CLASSES[b.class_id].name, level, now, unit_name,
			roundi(base * Constants.FP_GEAR_MULT[level + 1])]


func fade_to(alpha: float, seconds: float) -> void:
	if is_instance_valid(_fade_tween):
		_fade_tween.kill()
	_fade_tween = create_tween()
	_fade_tween.tween_property(_fade, "color:a", alpha, seconds)


func _on_avatar_died(class_id: String, _wait: float) -> void:
	_lost_class = class_id
	set_armory_visible(false)
	fade_to(0.0, 0.1)


## The player's own line on the results screen.
func _on_game_over(_winner: GameManager.Team) -> void:
	var text := "You: %d gold mined, %d kills, %d damage to structures, %d deaths" % [
		director.mined, director.total_kills(), director.total_structure_damage(), director.deaths]
	await get_tree().create_timer(1.5, true, false, true).timeout
	if not is_inside_tree() or _rts_hud == null or not is_instance_valid(_rts_hud):
		return
	var container: Node = _rts_hud.get_node_or_null("GameOverPanel/MarginContainer/VBoxContainer")
	if container == null:
		return
	var line := Label.new()
	line.name = "FirstPersonCareer"
	line.text = text
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	line.add_theme_font_size_override("font_size", 17)
	line.add_theme_color_override("font_color", Tokens.COLOR_TEXT_GOLD)
	container.add_child(line)
	container.move_child(line, 1)
