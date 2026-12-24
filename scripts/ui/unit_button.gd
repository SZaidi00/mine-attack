class_name UnitButton
extends Button

const UIThemeTokens = preload("res://scripts/ui/ui_theme_tokens.gd")
const _Constants = preload("res://scripts/autoload/constants.gd")

@export var unit_id: String = "miner"
@export var player_controller: NodePath

@onready var _cost_label: Label = $CostLabel
@onready var _time_label: Label = $TimeLabel
@onready var _icon: TextureRect = $Icon
@onready var _key_label: Label = $KeyLabel

const _SIZE := Vector2(132, 70)

var _pc: PlayerController = null
var _name_label: Label
## "3" living units of this kind, "+2" in training.
var _count_label: Label
var _count_timer: float = 0.0
## Why the unit cannot be trained right now; "" when it can.
var _problem: String = ""
var _styled: int = -1


func _ready() -> void:
	custom_minimum_size = _SIZE
	pressed.connect(_on_pressed)
	_update_display()
	_refresh_controller()
	_setup_icon()
	_add_labels()
	_layout_labels()
	UIThemeTokens.apply_button_theme(self, UIThemeTokens.ButtonVariant.SECONDARY)
	_update_state()
	_update_counts()
	_ignore_child_mouse(_cost_label)
	_ignore_child_mouse(_time_label)
	_ignore_child_mouse(_icon)

	EconomyManager.coin_changed.connect(_on_economy_changed)
	EconomyManager.population_changed.connect(_on_economy_changed)

	# Research discounts (e.g. Broodmother's dragon cost/train-time reduction)
	# change the displayed price mid-match; refresh on completion and respec.
	ResearchManager.research_completed.connect(_on_research_changed)
	ResearchManager.research_changed.connect(_on_research_changed)

	# Re-check state whenever the building queue changes.
	var building: Node2D = _get_player_building()
	if building:
		building.queue_changed.connect(_on_queue_changed)


## Shows another unit on this button (the signature unit of the faction played).
func set_unit(id: String) -> void:
	unit_id = id
	_icon.texture = UnitCard.icon(id)
	_name_label.text = id.capitalize()
	_styled = -1
	_update_display()
	_update_state()
	_update_counts()


func _refresh_controller() -> void:
	if player_controller:
		_pc = get_node_or_null(player_controller) as PlayerController
	else:
		_pc = get_node_or_null("/root/Main/PlayerController") as PlayerController


func _update_display() -> void:
	if not _Constants.COSTS.has(unit_id):
		push_error("UnitButton: unknown unit_id '%s'" % unit_id)
		return
	text = ""  # child labels only
	if _cost_label:
		_cost_label.text = "%d" % _train_cost()
	if _time_label:
		_time_label.text = "%.1fs" % _train_time()


## The price actually charged for this unit: the building's final train cost
## (faction pricing + research discounts), falling back to the faction price
## when no building is available (e.g. in isolation tests).
func _train_cost() -> int:
	var building: Node2D = _get_player_building()
	if building:
		var cost: int = building.get_train_cost(unit_id)
		if cost >= 0:
			return cost
	return FactionManager.get_unit_cost(GameManager.Team.PLAYER, unit_id)


## The train time actually applied, including research reductions.
func _train_time() -> float:
	var building: Node2D = _get_player_building()
	if building:
		var t: float = building.get_train_time(unit_id)
		if t >= 0.0:
			return t
	return _Constants.TRAIN_TIMES[unit_id]


## Handles both research_completed (team, tech_id) and research_changed (team).
func _on_research_changed(team: GameManager.Team, _tech_id: String = "") -> void:
	if team == GameManager.Team.PLAYER:
		_update_display()
		_update_state()


func _on_pressed() -> void:
	_refresh_controller()
	if _pc == null:
		return
	var success: bool = _pc.train_unit(unit_id)
	if success:
		AudioManager.play("click")
	else:
		_shake()


func _on_economy_changed(team: GameManager.Team) -> void:
	if team == GameManager.Team.PLAYER:
		_update_state()


func _on_queue_changed(_entries: Array) -> void:
	_update_state()
	_update_counts()


func _process(delta: float) -> void:
	_count_timer -= delta
	if _count_timer <= 0.0:
		_count_timer = 0.5
		_update_counts()


func _update_counts() -> void:
	var living: int = 0
	for unit: Node in get_tree().get_nodes_in_group("player"):
		if unit is Unit and unit.data != null and unit.data.id == unit_id and unit._state != Unit.State.DEAD:
			living += 1
	var queued: int = 0
	var building: Node2D = _get_player_building()
	if building:
		for entry: Dictionary in building.get_queue():
			queued += int(entry.id == unit_id)
	_key_label.text = UnitCard.hotkey(unit_id)  # follows rebinding
	_count_label.text = ("%d" % living if living > 0 else "") + (" +%d" % queued if queued > 0 else "")


func _update_state() -> void:
	var cost: int = _train_cost()
	var broke: bool = EconomyManager.get_coin(GameManager.Team.PLAYER) < cost
	_problem = ""
	if EconomyManager.get_population(GameManager.Team.PLAYER) >= GameManager.unit_limit():
		_problem = "Population full (%d/%d)" % [EconomyManager.get_population(GameManager.Team.PLAYER), GameManager.unit_limit()]
	elif broke:
		_problem = "Not enough gold (%d needed)" % cost
	elif _get_player_building() == null:
		_problem = "No base to train at"
	disabled = _problem != ""
	# Godot only asks for the hover card while there is some tooltip text.
	tooltip_text = _problem if disabled else "Train %s [%s]" % [unit_id.capitalize(), UnitCard.hotkey(unit_id)]
	# Gold ticks up many times a second: restyle only when something changed.
	var look: int = int(disabled) + 2 * int(broke)
	if look == _styled:
		return
	_styled = look
	_icon.modulate.a = 0.45 if disabled else 1.0
	_name_label.modulate.a = 0.55 if disabled else 1.0
	_time_label.modulate.a = 0.55 if disabled else 1.0
	_cost_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_SNOWSTORM_WARNING if broke else UIThemeTokens.COLOR_TEXT_GOLD)


func _make_custom_tooltip(_for_text: String) -> Object:
	return UnitCard.build(unit_id, _problem)


func _setup_icon() -> void:
	_icon.texture = UnitCard.icon(unit_id)
	_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon.position = Vector2(6, 18)
	_icon.size = Vector2(38, 38)


func _add_labels() -> void:
	_name_label = Label.new()
	_name_label.text = unit_id.capitalize()
	_count_label = Label.new()
	for label: Label in [_name_label, _count_label]:
		label.mouse_filter = MOUSE_FILTER_IGNORE
		add_child(label)
	_name_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_PRIMARY)
	_count_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_DIM)
	_count_label.add_theme_font_size_override("font_size", UIThemeTokens.FONT_SIZE_SMALL)


## Icon on the left; name, price and train time on the right; how many you
## have in the top right corner.
func _layout_labels() -> void:
	var rows: Array = [[_name_label, 18.0, 13], [_cost_label, 34.0, 14], [_time_label, 51.0, 10]]
	for row: Array in rows:
		var label: Label = row[0]
		label.add_theme_font_size_override("font_size", row[2])
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		label.position = Vector2(48, row[1])
		label.size = Vector2(_SIZE.x - 52, 16)
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_count_label.position = Vector2(48, 2)
	_count_label.size = Vector2(_SIZE.x - 54, 14)


func _shake() -> void:
	var tween: Tween = create_tween()
	var base_x: float = position.x
	tween.tween_property(self, "position:x", base_x + 5, 0.05)
	tween.tween_property(self, "position:x", base_x - 5, 0.05)
	tween.tween_property(self, "position:x", base_x, 0.05)


func _ignore_child_mouse(node: Control) -> void:
	if node:
		node.mouse_filter = MOUSE_FILTER_IGNORE


func _get_player_building() -> Node2D:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.get("team") == GameManager.Team.PLAYER:
			return b
	return null
