class_name OnlineLobby
extends Control

## Online play in the main menu: host a room or type a key, then the room itself
## with its four seats. Shows what the session (autoload Net) knows and passes
## clicks on to it.

signal closed()

const Tokens = preload("res://scripts/ui/ui_theme_tokens.gd")
const _FACTIONS: Array[String] = ["", "arcane", "brute", "industrial", "wild"]

var _title: Label
var _notice: Label
# Before a room.
var _entry: Control
var _name_edit: LineEdit
var _key_edit: LineEdit
var _server_edit: LineEdit
var _host_button: Button
var _join_button: Button
# In a room.
var _room: Control
var _key_label: Label
var _seats: Array[Dictionary] = []
var _line_ups: Control
var _problem: Label
var _go_button: Button
var _seed_edit: LineEdit


static func create() -> OnlineLobby:
	var lobby := OnlineLobby.new()
	lobby.name = "OnlineLobby"
	lobby.visible = false
	return lobby


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.035, 0.06, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", Tokens.make_metal_card_style())
	center.add_child(card)
	var column := _column(card, 14)
	column.custom_minimum_size = Vector2(860, 0)
	_title = _label(column, "PLAY ONLINE", 32)
	Tokens.apply_display_font(_title)
	_build_entry(column)
	_build_room(column)
	_notice = _label(column, "", 15, Tokens.COLOR_TEXT_GOLD)
	_notice.custom_minimum_size = Vector2(0, 22)
	Net.lobby_changed.connect(_refresh)
	Net.phase_changed.connect(func(_phase: int) -> void: _refresh())
	Net.noticed.connect(func(text: String) -> void: _notice.text = text)
	_refresh()


func open() -> void:
	visible = true
	_notice.text = ""
	_refresh()


# ─── Building blocks ───

func _column(parent: Node, gap: int) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", gap)
	parent.add_child(column)
	return column


func _row(parent: Node, gap: int = 12) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", gap)
	parent.add_child(row)
	return row


func _label(parent: Node, text: String, size_px: int, color: Color = Tokens.COLOR_TEXT_PRIMARY) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", size_px)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
	return label


func _button(parent: Node, text: String, pressed: Callable, primary: bool = false, width: float = 160.0) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(width, 42)
	button.add_theme_font_size_override("font_size", 16)
	Tokens.apply_button_theme(button, Tokens.ButtonVariant.PRIMARY if primary else Tokens.ButtonVariant.SECONDARY)
	button.pressed.connect(func() -> void: AudioManager.play("click"))
	button.pressed.connect(pressed)
	parent.add_child(button)
	return button


func _edit(parent: Node, text: String, hint: String, width: float) -> LineEdit:
	var edit := LineEdit.new()
	edit.text = text
	edit.placeholder_text = hint
	edit.custom_minimum_size = Vector2(width, 40)
	edit.add_theme_font_size_override("font_size", 17)
	parent.add_child(edit)
	return edit


func _options(parent: Node, items: Array, width: float, picked: Callable) -> OptionButton:
	var options := OptionButton.new()
	options.custom_minimum_size = Vector2(width, 36)
	for item: String in items:
		options.add_item(item)
	options.item_selected.connect(picked)
	parent.add_child(options)
	return options


# ─── Host or join ───

func _build_entry(parent: Node) -> void:
	_entry = _column(parent, 16)
	_label(_entry, "Up to four players. One hosts and passes on the room key, the others type it.", 14, Tokens.COLOR_TEXT_DIM)
	var name_row := _row(_entry)
	_label(name_row, "Your name", 15)
	_name_edit = _edit(name_row, Net.player_name, "Player", 240)
	_name_edit.max_length = Net.MAX_NAME
	var rows := _row(_entry, 40)
	_host_button = _button(rows, "Host a room", _on_host, true, 240)
	var join_row := _row(rows)
	_key_edit = _edit(join_row, "", "Room key", 150)
	_key_edit.max_length = 8
	_key_edit.text_submitted.connect(func(_text: String) -> void: _on_join())
	_join_button = _button(join_row, "Join", _on_join, true, 120)
	var server_row := _row(_entry)
	_label(server_row, "Room server", 12, Tokens.COLOR_TEXT_DIM)
	_server_edit = _edit(server_row, Net.relay_url(), Net.default_relay_url(), 380)
	_server_edit.add_theme_font_size_override("font_size", 13)
	_server_edit.tooltip_text = "Everybody in a room uses the same server. Leave empty for the built-in one"
	var back := _row(_entry)
	_button(back, "Back", func() -> void:
		if Net.phase == Net.Phase.CONNECTING:
			Net.leave_room()
		visible = false
		closed.emit())


func _save_entry() -> void:
	Net.set_player_name(_name_edit.text)
	if _server_edit.text != Net.relay_url():
		Net.set_relay_url(_server_edit.text)
	_notice.text = ""


func _on_host() -> void:
	_save_entry()
	Net.host_room()


func _on_join() -> void:
	if _key_edit.text.strip_edges() == "":
		_notice.text = "Type the key the host sees"
		return
	_save_entry()
	Net.join_room(_key_edit.text)


# ─── The room ───

func _build_room(parent: Node) -> void:
	_room = _column(parent, 12)
	var key_row := _row(_room)
	_label(key_row, "Room key", 15, Tokens.COLOR_TEXT_DIM)
	_key_label = _label(key_row, "", 34, Tokens.COLOR_TEXT_GOLD)
	Tokens.apply_display_font(_key_label)
	_button(key_row, "Copy", func() -> void:
		DisplayServer.clipboard_set(Net.room_key())
		_notice.text = "Key copied", false, 90)
	for seat in range(Net.SEATS):
		_build_seat(seat)
	_line_ups = _row(_room)
	_label(_line_ups, "Line-up", 13, Tokens.COLOR_TEXT_DIM)
	_button(_line_ups, "Everybody alone", func() -> void: Net.arrange("ffa"), false, 170)
	_button(_line_ups, "Players against AI", func() -> void: Net.arrange("people"), false, 170)
	_button(_line_ups, "Two against two", func() -> void: Net.arrange("pairs"), false, 170)
	_label(_line_ups, "Map seed", 13, Tokens.COLOR_TEXT_DIM)
	_seed_edit = _edit(_line_ups, "", "Random", 110)
	_problem = _label(_room, "", 14, Tokens.COLOR_TEXT_DIM)
	var buttons := _row(_room, 16)
	_button(buttons, "Leave room", Net.leave_room)
	_go_button = _button(buttons, "Start", _on_go, true, 240)


func _build_seat(seat: int) -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Tokens.make_recessed_panel_style())
	_room.add_child(panel)
	var margin := MarginContainer.new()
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	for side: String in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 5)
	panel.add_child(margin)
	var row := _row(margin)
	row.alignment = BoxContainer.ALIGNMENT_BEGIN
	var who := _label(row, "", 18)
	who.custom_minimum_size = Vector2(230, 0)
	who.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	who.clip_text = true
	# What fills a seat without a person: nobody, or an AI of some difficulty.
	var kinds: Array = ["Empty"]
	for level: String in GameManager.Difficulty.keys():
		kinds.append("%s AI" % level.capitalize())
	var kind := _options(row, kinds, 150, func(index: int) -> void:
		Net.set_slot(seat, "empty" if index == 0 else "ai", index - 1))
	var factions: Array = ["Random faction"]
	for id in _FACTIONS.slice(1):
		factions.append((FactionManager.FACTIONS[id] as FactionData).faction_name)
	var choose := func(_index: int) -> void: _choose(seat)
	var faction := _options(row, factions, 170, choose)
	var team := _options(row, range(1, Net.SEATS + 1).map(func(n: int) -> String: return "Team %d" % n), 110, choose)
	team.tooltip_text = "Same team: you share what you see, cannot hurt each other and win together"
	var state := _label(row, "", 14, Tokens.COLOR_TEXT_DIM)
	state.custom_minimum_size = Vector2(90, 0)
	_seats.append({"who": who, "kind": kind, "faction": faction, "team": team, "state": state})


func _choose(seat: int) -> void:
	Net.choose(seat, _FACTIONS[_seats[seat].faction.selected], _seats[seat].team.selected)


func _on_go() -> void:
	if Net.hosting:
		var typed: String = _seed_edit.text.strip_edges()
		_notice.text = Net.start_match(typed.to_int() if typed.is_valid_int() and typed.to_int() >= 0 else -1)
	else:
		Net.set_ready(not Net.slots[Net.my_slot].ready)


# ─── Showing it ───

func _refresh() -> void:
	var in_room: bool = Net.in_room() and not Net.slots.is_empty()
	_entry.visible = not in_room
	_room.visible = in_room
	_title.text = "ROOM" if in_room else "PLAY ONLINE"
	var connecting: bool = Net.phase == Net.Phase.CONNECTING
	_host_button.disabled = connecting
	_join_button.disabled = connecting
	if connecting:
		_notice.text = "Connecting..."
	elif _notice.text == "Connecting...":
		_notice.text = ""
	if not in_room:
		return
	_key_label.text = Net.room_key()
	for seat in range(Net.SEATS):
		_refresh_seat(seat)
	_line_ups.visible = Net.hosting
	if Net.hosting:
		_problem.text = Net.start_problem()
		_go_button.text = "Start the match"
		_go_button.disabled = _problem.text != ""
	else:
		var ready: bool = Net.slots[Net.my_slot].ready
		_problem.text = "The host starts the match once everybody is ready" if ready else "Say when you are ready"
		_go_button.text = "Not ready" if ready else "Ready"
		_go_button.disabled = false


func _refresh_seat(seat: int) -> void:
	var slot: Dictionary = Net.slots[seat]
	var parts: Dictionary = _seats[seat]
	var human: bool = slot.kind == "human"
	var mine: bool = seat == Net.my_slot
	parts.who.text = slot.name + ("  (you)" if mine else "") if human else ("AI commander" if slot.kind == "ai" else "Free seat")
	parts.who.add_theme_color_override("font_color", Tokens.COLOR_TEXT_PRIMARY if slot.kind != "empty" else Tokens.COLOR_TEXT_DIM)
	# Hidden but still taking its place, so that the columns line up.
	parts.kind.modulate.a = 0.0 if human else 1.0
	parts.kind.disabled = human or not Net.hosting
	parts.kind.select(0 if slot.kind == "empty" else int(slot.difficulty) + 1)
	var playing: bool = slot.kind != "empty"
	var may_change: bool = mine or (Net.hosting and slot.kind == "ai")
	parts.faction.visible = playing
	parts.faction.disabled = not may_change
	parts.faction.select(maxi(0, _FACTIONS.find(slot.faction)))
	parts.team.visible = playing
	parts.team.disabled = not may_change
	parts.team.select(int(slot.alliance))
	parts.state.text = ""
	if human:
		parts.state.text = "Host" if seat == 0 else ("Ready" if slot.ready else "Not ready")
		parts.state.add_theme_color_override("font_color",
			Tokens.COLOR_SUCCESS.lightened(0.3) if seat == 0 or slot.ready else Tokens.COLOR_TEXT_DIM)
