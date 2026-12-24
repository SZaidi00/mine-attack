class_name HUDUpdates
extends RefCounted

var hud: HUD
## Rival -> [faction icon, name, keep hit points].
var _rival_readouts: Dictionary = {}

func _init(h: HUD) -> void:
	hud = h


## Revamp Phase 2: faction icons in the top bar. The player's own faction is
## always shown; the enemy's stays hidden until a scout identifies it (the
## "Enemy: ???" label swaps to the faction name — Revamp Phase 7).
func _setup_faction_icons() -> void:
	if hud._player_faction_icon:
		var player_faction: FactionData = FactionManager.get_faction(GameManager.Team.PLAYER)
		if player_faction != null and player_faction.icon != null:
			hud._player_faction_icon.texture = player_faction.icon
			hud._player_faction_icon.tooltip_text = "Your faction: %s" % player_faction.faction_name
		else:
			hud._player_faction_icon.visible = false
	if hud._enemy_faction_icon:
		if not FactionManager.faction_identified.is_connected(_on_faction_identified):
			FactionManager.faction_identified.connect(_on_faction_identified)
		for team in GameManager.teams:
			_on_faction_identified(team)


## On the round map every further side gets its own copy of the enemy readout.
## They are then told apart by the color of the name.
func build_rival_readouts() -> void:
	_rival_readouts = {GameManager.Team.ENEMY: [hud._enemy_faction_icon, hud._enemy_faction_label, hud._enemy_hp_label]}
	var row: Node = hud._enemy_hp_label.get_parent()
	var last: Node = hud._enemy_hp_label
	for team in GameManager.teams.slice(2):
		var side: String = ["Third", "Fourth"][team - 2]
		var copies: Array = []
		for original: Control in _rival_readouts[GameManager.Team.ENEMY]:
			var copy: Control = original.duplicate()
			copy.name = String(original.name).replace("Enemy", side)
			copy.unique_name_in_owner = false
			copies.append(copy)
			row.add_child(copy)
			row.move_child(copy, last.get_index() + 1)
			last = copy
		copies[2].add_theme_color_override("font_color", UIThemeTokens.team_text_color(team))
		hud._add_icon_before_label(copies[2], hud._ICON_HP)
		_rival_readouts[team] = copies


func show_rival_hp(team: GameManager.Team, hp: int) -> void:
	var label: Label = _rival_readouts[team][2]
	label.text = "%d" % hp if hp > 0 or GameManager.teams.size() < 3 else "fallen"


func _on_faction_identified(team: GameManager.Team) -> void:
	if not _rival_readouts.has(team):
		return
	var icon: TextureRect = _rival_readouts[team][0]
	var label: Label = _rival_readouts[team][1]
	var many_rivals: bool = GameManager.teams.size() > 2
	var faction: FactionData = FactionManager.get_faction(team)
	icon.visible = false
	if many_rivals:
		label.text = UIThemeTokens.rival_name(team)
		if GameManager.are_allied(team, GameManager.Team.PLAYER):
			label.text += " (ally)"
		label.add_theme_color_override("font_color", UIThemeTokens.team_text_color(team))
	if faction == null or not FactionManager.is_faction_identified(team):
		return
	icon.texture = faction.icon
	icon.visible = faction.icon != null
	label.tooltip_text = faction.description
	if not many_rivals:
		label.text = "Enemy: %s" % faction.faction_name
		label.add_theme_color_override("font_color", faction.menu_color)


func _sync_speed_buttons() -> void:
	if hud._pause_button.button_pressed != GameManager.soft_paused:
		hud._pause_button.set_pressed_no_signal(GameManager.soft_paused)
	for speed: float in hud._speed_buttons:
		var btn: Button = hud._speed_buttons[speed]
		var pressed: bool = not GameManager.soft_paused and GameManager.game_speed == speed
		if btn.button_pressed != pressed:
			btn.set_pressed_no_signal(pressed)


func _sync_view_buttons() -> void:
	var pc: PlayerController = hud._get_player_controller()
	var underground: bool = pc.is_underground_view() if pc else false
	if hud._surface_button.button_pressed != (not underground):
		hud._surface_button.set_pressed_no_signal(not underground)
	if hud._underground_button.button_pressed != underground:
		hud._underground_button.set_pressed_no_signal(underground)


## The Attack/Defend/Garrison buttons are toggles reflecting the persistent
## stance mode: the active mode stays highlighted (radio-style).
func _sync_stance_buttons(pc: PlayerController) -> void:
	var stance: String = pc.get_stance()
	for stance_name: String in hud._stance_buttons:
		var btn: Button = hud._stance_buttons[stance_name]
		if btn.button_pressed != (stance == stance_name):
			btn.set_pressed_no_signal(stance == stance_name)


## Necromancy raise toggle: visible only while the player has the Necromancy
## research and a living (not undead) wizard is selected; the label mirrors
## the first selected wizard's raise mode.
func _sync_raise_button(pc: PlayerController) -> void:
	var btn: Button = hud._raise_button
	if btn == null:
		return
	var visible_now: bool = false
	var mode: String = "off"
	if ResearchManager.has_branch(GameManager.Team.PLAYER, "necromancy"):
		for u in pc.get_selected_units():
			if not is_instance_valid(u):
				continue
			var data = u.get("data")
			if data != null and data.id == "wizard" and not data.is_undead:
				visible_now = true
				mode = u.get("_raise_mode")
				break
	btn.visible = visible_now
	var mode_label: String = {"off": "Off", "troops": "Troops", "dragon": "Dragon"}.get(mode, "Off")
	var text: String = "Raise:\n%s" % mode_label
	if btn.text != text:
		btn.text = text


## Selection readout in the top bar: a count for groups, the unit's name
## plus live HP when exactly one unit is selected, or structure info and the
## demolition refund when structures are selected.
func _update_selection_label(pc: PlayerController) -> void:
	var selected_units: Array = pc.get_selected_units().filter(func(u): return is_instance_valid(u))
	var selected_structures: Array = pc.get_selected_structures().filter(func(s): return is_instance_valid(s))
	if selected_units.size() == 1 and selected_structures.is_empty():
		var unit = selected_units[0]
		var data = unit.get("data")
		if data != null:
			hud._selection_label.text = "%s — HP %d/%d" % [data.unit_name, unit.get("hp"), data.max_hp]
			if data.is_miner:
				hud._selection_label.text += " — Gold %d/%d" % [unit.get("carried_coin"), unit.call("bag_size")]
				if unit.get("job") == Unit.Job.TIMBER or unit.get("carried_timber") > 0:
					hud._selection_label.text += " — Timber %d/%d" % [unit.get("carried_timber"), unit._lumber.capacity()]
			return
	if selected_structures.size() == 1 and selected_units.is_empty():
		var structure = selected_structures[0]
		var name: String = _structure_display_name(structure)
		var hp: int = structure.get("hp") if structure.get("max_hp") != null else 0
		var max_hp: int = structure.get("max_hp") if structure.get("max_hp") != null else 0
		hud._selection_label.text = "%s — HP %d/%d — Demolish for %s" % [name, hp, max_hp, _refund_text(selected_structures)]
		return
	if selected_units.is_empty() and selected_structures.is_empty():
		if pc.is_base_selected():
			hud._selection_label.text = "Your base — HP %d/%d" % [pc._selected_base.get("_hp"), pc._selected_base.get("max_hp")]
			return
		# Enemy inspection: left-clicking an enemy unit shows its name and live
		# HP here until the player selects something else or it dies.
		var inspected = pc._inspected_enemy
		if is_instance_valid(inspected) and inspected.get("hp") > 0:
			var inspected_data = inspected.get("data")
			if inspected_data != null:
				hud._selection_label.text = "Enemy %s — HP %d/%d" % [inspected_data.unit_name, inspected.get("hp"), inspected_data.max_hp]
				return
		hud._selection_label.text = "Selected: 0"
		return
	# Mixed or multi-selection: show counts and total structure refund.
	var refund: String = _refund_text(selected_structures)
	var text: String = "Selected: %d units" % selected_units.size()
	if not selected_structures.is_empty():
		text += ", %d structures" % selected_structures.size()
	if refund != "":
		text += " — Demolish for %s" % refund
	hud._selection_label.text = text


func _structure_display_name(structure: Node) -> String:
	if structure.is_in_group("lanterns"):
		if structure.get("is_underground_lantern"):
			return "Mine Lantern"
		return "Lantern T%d" % structure.get("tier")
	if structure.is_in_group("towers"):
		return "Sentry Tower"
	if structure.is_in_group("walls"):
		return "Wall"
	if structure.is_in_group("traps"):
		return "Trap"
	if structure.is_in_group("lumber_camps"):
		return "Lumber Camp"
	return "Structure"


## "75 timber", "38 gold" or both: camps and traps pay back in gold, the wooden
## structures in timber.
func _refund_text(structures: Array) -> String:
	var gold: int = 0
	var timber: int = 0
	for s in structures:
		if not is_instance_valid(s):
			continue
		var refund: int = s.get_demolish_refund()
		if s is Structure and s.pays_in_timber():
			timber += refund
		else:
			gold += refund
	var parts: PackedStringArray = []
	if timber > 0:
		parts.append("%d timber" % timber)
	if gold > 0:
		parts.append("%d gold" % gold)
	return " + ".join(parts)


func _update_unit_breakdown() -> void:
	var counts: Dictionary = {}
	for unit_name: String in hud._unit_count_labels:
		counts[unit_name] = 0
	for unit in hud.get_tree().get_nodes_in_group("player"):
		var data = unit.get("data")
		if data == null:
			continue
		var unit_name: String = data.unit_name
		if counts.has(unit_name):
			counts[unit_name] += 1
	for unit_name: String in hud._unit_count_labels:
		hud._unit_count_labels[unit_name].text = "%d" % counts.get(unit_name, 0)


func _update_upgrade_button() -> void:
	var level: int = EconomyManager.get_miner_level(GameManager.Team.PLAYER)
	var cost: int = EconomyManager.get_miner_upgrade_cost(GameManager.Team.PLAYER)
	if cost < 0:
		hud._upgrade_button.text = "Upgrade Miner\nMax Level"
		hud._upgrade_button.disabled = true
		hud._upgrade_button.tooltip_text = "Miners are fully upgraded"
	else:
		hud._upgrade_button.text = "Upgrade Miner\nLv %d → %d | %d" % [level, level + 1, cost]
		var affordable: bool = EconomyManager.can_afford(GameManager.Team.PLAYER, cost)
		hud._upgrade_button.disabled = not affordable
		hud._upgrade_button.tooltip_text = "" if affordable else "Not enough coin (%d needed)" % cost


func _update_fighter_upgrade_buttons() -> void:
	for unit_id: String in hud._fighter_upgrade_buttons:
		var btn: Button = hud._fighter_upgrade_buttons[unit_id]
		var level: int = EconomyManager.get_fighter_level(GameManager.Team.PLAYER, unit_id)
		var cost: int = EconomyManager.get_fighter_upgrade_cost(GameManager.Team.PLAYER, unit_id)
		if cost < 0:
			btn.text = "%s\nMax Level" % unit_id.capitalize()
			btn.disabled = true
			btn.tooltip_text = "%s is fully upgraded" % unit_id.capitalize()
		else:
			btn.text = "%s\nLv %d → %d | %d" % [unit_id.capitalize(), level, level + 1, cost]
			var affordable: bool = EconomyManager.can_afford(GameManager.Team.PLAYER, cost)
			btn.disabled = not affordable
			btn.tooltip_text = "" if affordable else "Not enough coin (%d needed)" % cost


func _initialize_hp_labels() -> void:
	var player_building: Node2D = hud._get_player_building()
	if player_building:
		hud._player_hp_label.text = "%d" % player_building.get("_hp")
	for keep in hud.get_tree().get_nodes_in_group("buildings"):
		if keep.get("team") != GameManager.Team.PLAYER:
			show_rival_hp(keep.get("team"), keep.get("_hp"))
