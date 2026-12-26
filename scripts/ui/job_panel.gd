class_name JobPanel
extends PanelContainer

## Who works where: gold and timber crews with plus/minus buttons, and the
## switch for where newly trained miners go. Clicking a crew selects it.

const _JOBS: Array[Unit.Job] = [Unit.Job.MINE, Unit.Job.TIMBER]
const _NAMES: Dictionary = {Unit.Job.MINE: "Gold", Unit.Job.TIMBER: "Timber"}

var count_buttons: Dictionary = {}  # Job -> Button
var plus_buttons: Dictionary = {}
var minus_buttons: Dictionary = {}
var new_miners_button: Button

var _hud: CanvasItem


static func create(hud: CanvasItem) -> JobPanel:
	var panel := JobPanel.new()
	panel.name = "JobPanel"
	panel._hud = hud
	panel._build()
	return panel


func _build() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var style := UIThemeTokens.make_panel_style()
	style.set_content_margin_all(8)
	add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 4)
	add_child(column)
	for job in _JOBS:
		if job == Unit.Job.TIMBER and not EconomyManager.has_timber():
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		column.add_child(row)
		var count := _button("", 104)
		count.alignment = HORIZONTAL_ALIGNMENT_LEFT
		count.tooltip_text = "Select the %s crew" % String(_NAMES[job]).to_lower()
		count.pressed.connect(func() -> void: _workers().select_job(job))
		row.add_child(count)
		count_buttons[job] = count
		var minus := _button("−", 32)
		minus.tooltip_text = "Take one miner off"
		minus.pressed.connect(func() -> void: _workers().remove_from(job))
		row.add_child(minus)
		minus_buttons[job] = minus
		var plus := _button("+", 32)
		plus.tooltip_text = "Put one more miner on: waiting ones first, then from the other crew"
		plus.pressed.connect(func() -> void: _say(_workers().add_to(job)))
		row.add_child(plus)
		plus_buttons[job] = plus
	new_miners_button = _button("", 176)
	new_miners_button.tooltip_text = "Where newly trained miners go. Click to change"
	new_miners_button.pressed.connect(func() -> void: _say(_workers().cycle_new_miners()))
	column.add_child(new_miners_button)


func _button(text: String, width: float) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(width, 32)
	button.focus_mode = Control.FOCUS_NONE
	UIThemeTokens.apply_button_theme(button, UIThemeTokens.ButtonVariant.SECONDARY)
	button.pressed.connect(func() -> void: AudioManager.play("click"))
	return button


func _workers() -> PlayerWorkers:
	return (_hud.call("_get_player_controller") as PlayerController).workers


func _say(problem: String) -> void:
	if problem != "":
		_hud.call("show_toast", problem, "TIMBER" if problem != "No free miner" else "")


func refresh(pc: PlayerController) -> void:
	for job: Unit.Job in count_buttons:
		var crew: int = pc.workers.on_job(job).size()
		(count_buttons[job] as Button).text = "%s  %d" % [_NAMES[job], crew]
		(minus_buttons[job] as Button).disabled = crew == 0
	var base: Node2D = pc._commands._player_building()
	if base != null:
		new_miners_button.text = "New miners: " + ["wait", "gold", "at the flag", "timber"][base.call("get_miner_rally")]
