class_name UnitCard
extends RefCounted

## Facts about a trainable unit for the HUD: what it is for, its numbers for
## the player's side right now (level, faction and research included), and the
## tooltip card on the train buttons.

const Tokens = preload("res://scripts/ui/ui_theme_tokens.gd")
const PLAYER := GameManager.Team.PLAYER

const ICONS: Dictionary = {
	"miner": preload("res://frost_mines_assets/icons/icon_miner.png"),
	"swordsman": preload("res://frost_mines_assets/icons/icon_swordsman.png"),
	"archer": preload("res://frost_mines_assets/icons/icon_archer.png"),
	"wizard": preload("res://frost_mines_assets/icons/icon_wizard.png"),
	"dragon": preload("res://frost_mines_assets/icons/icon_dragon.png"),
	"engineer": preload("res://frost_mines_assets/icons/icon_engineer.png"),
	"crawler": preload("res://frost_mines_assets/icons/icon_crawler.png"),
	"oracle": preload("res://frost_mines_assets/icons/icon_oracle.png"),
	"yeti": preload("res://frost_mines_assets/icons/icon_yeti.png"),
	"steambot": preload("res://frost_mines_assets/icons/icon_steambot.png"),
	"treant": preload("res://frost_mines_assets/icons/icon_treant.png"),
}
const ROLES: Dictionary = {
	"miner": "Digs gold, or chops timber near a lumber camp.",
	"swordsman": "Front line. Cheap and tough, shields the archers behind it.",
	"archer": "Steady ranged damage. Keep it behind swordsmen.",
	"wizard": "Fireballs hit a whole group. Slow and frail.",
	"dragon": "Flies. Its breath burns groups, structures and forests.",
	"engineer": "Repairs walls, towers, lanterns and the keep with timber.",
	"crawler": "Underground fighter. Guards your mine from raiders and hunts enemy miners in theirs.",
	"oracle": "Floating seer. Its beam burns hotter the longer it stays on one target.",
	"yeti": "Beast of the ice. Charges in, throws enemies back and breaks walls, towers and keeps.",
	"steambot": "Walking boiler. Its shoulder cannon shells groups and structures from very far away.",
	"treant": "Walking tree. Holds enemies in place with its roots while the others shoot.",
	"pigeon": "Flying scout. Lights up the map so towers and archers can see far targets.",
}
const TIPS: Dictionary = {
	"swordsman": "Cannot reach dragons.",
	"archer": "Your cheapest answer to dragons.",
	"wizard": "Can hit dragons. Dies fast to anything that reaches it.",
	"dragon": "Only archers, wizards and oracles can hurt it. Not even towers can.",
	"oracle": "Can hit dragons. Frail, and slow to deal with a crowd.",
	"yeti": "Slow between charges: archers wear it down. Cannot reach dragons.",
	"steambot": "Cannot hit dragons or anything close to it. Turning aside dodges its shells.",
	"treant": "Dragon fire and fireballs hurt it half as much again. Cannot reach dragons.",
	"pigeon": "Trained at a tower. Fragile: archers, wizards, oracles, dragons and towers shoot it down.",
	"crawler": "Never comes to the surface and cannot dig. The way into the enemy mine is the central wall, once it is breached.",
}


static func icon(id: String) -> Texture2D:
	var faction: FactionData = FactionManager.get_faction(PLAYER)
	if faction != null and faction.unit_icons.has(id):
		return faction.unit_icons[id]
	return ICONS[id] if ICONS.has(id) else HUDMenus.pigeon_icon()


## What the unit is for. Without forests nobody chops, and repairs cost gold.
static func role(id: String) -> String:
	if not EconomyManager.has_timber():
		if id == "miner":
			return "Digs gold in the mine."
		if id == "engineer":
			return "Repairs walls, towers, lanterns and the keep with gold."
	return ROLES.get(id, "")


static func data_for(id: String) -> UnitData:
	return load("res://scripts/resources/units/%s.tres" % id)


## { cost, hp, dps, damage, cooldown, range (cells, 0 = melee), speed, pop }. Same
## formulas as Unit's upgrade, faction and research steps.
static func stats(id: String) -> Dictionary:
	var data: UnitData = data_for(id)
	var faction: FactionData = FactionManager.get_faction(PLAYER)
	var hp: float = data.max_hp
	var damage: float = data.damage_per_hit
	var speed: float = data.speed
	var reach: float = data.attack_range
	var cooldown: float = data.attack_cooldown
	var hp_bonus: float = ResearchManager.get_stat_bonus(PLAYER, "unit_hp_mult")
	if data.is_miner:
		var level: int = EconomyManager.get_miner_level(PLAYER)
		speed = Constants.MINER_STATS[level].speed
		hp += [0, 0, 10, 25][level] + (faction.miner_hp_bonus if faction else 0)
	elif Constants.FIGHTER_UPGRADES.has(id):
		var row: Dictionary = Constants.FIGHTER_UPGRADES[id][EconomyManager.get_fighter_level(PLAYER, id)]
		hp = row.hp * (faction.unit_mult(id, "hp") if faction else 1.0)
		damage = row.damage * (faction.unit_mult(id, "dmg") if faction else 1.0)
		var bonus: float = ResearchManager.get_stat_bonus(PLAYER, "fighter_dmg_mult")
		cooldown *= 1.0 - ResearchManager.get_stat_bonus(PLAYER, "fighter_cdr")
		match id:
			"swordsman":
				speed *= 1.0 + ResearchManager.get_stat_bonus(PLAYER, "swordsman_speed")
			"archer":
				reach += ResearchManager.get_stat_bonus(PLAYER, "archer_range")
			"wizard":
				bonus += ResearchManager.get_stat_bonus(PLAYER, "wizard_damage_mult")
			"dragon":
				bonus += ResearchManager.get_stat_bonus(PLAYER, "dragon_dmg_mult")
				hp_bonus += ResearchManager.get_stat_bonus(PLAYER, "dragon_hp_mult")
		damage *= 1.0 + bonus
	hp = roundf(hp) * (1.0 + hp_bonus)
	if data.is_miner:
		hp += ResearchManager.get_stat_bonus(PLAYER, "miner_hp")
	return {
		"hp": roundi(hp), "damage": damage, "cooldown": cooldown, "dps": damage / cooldown, "speed": speed,
		"cost": _price(id), "range": 0 if reach < GridWorld.CELL_SIZE * 1.5 else roundi(reach / GridWorld.CELL_SIZE), "pop": data.population,
	}


static func _price(id: String) -> int:
	for building in (Engine.get_main_loop() as SceneTree).get_nodes_in_group("buildings"):
		if building.get("team") == PLAYER and building.get_train_cost(id) >= 0:
			return building.get_train_cost(id)
	return FactionManager.get_unit_cost(PLAYER, id)


## The key that trains this unit, as the player has it bound.
static func hotkey(id: String) -> String:
	return SettingsPanel.format_binding(SettingsManager.get_key_binding("train_signature" if Constants.SIGNATURE_UNITS.has(id) else "train_" + id))


static func _label(text: String, color: Color, size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", color)
	label.add_theme_font_size_override("font_size", size)
	return label


## Hover card. `problem` says why the unit cannot be trained ("" = it can).
static func build(id: String, problem: String = "") -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Tokens.make_panel_style())
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	panel.add_child(margin)
	var box: VBoxContainer = facts(id)
	margin.add_child(box)
	if problem != "":
		box.add_child(_label(problem, Tokens.COLOR_SNOWSTORM_WARNING, Tokens.FONT_SIZE_SMALL + 1))
	return panel


## Name, numbers, purpose and matchups. Shared by the hover card and the unit
## guide in the pause menu.
static func facts(id: String) -> VBoxContainer:
	var s: Dictionary = stats(id)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	var faction: FactionData = FactionManager.get_faction(PLAYER)
	var title: String = id.capitalize()
	if faction != null and faction.unit_names.has(id):
		title = "%s (%s)" % [faction.unit_names[id], title]
	if id == "miner":
		title += "  ·  Level %d" % EconomyManager.get_miner_level(PLAYER)
	elif Constants.FIGHTER_UPGRADES.has(id):
		title += "  ·  Level %d" % EconomyManager.get_fighter_level(PLAYER, id)
	var key: String = "[%s]" % hotkey(id)
	if Constants.SIGNATURE_UNITS.has(id) and FactionManager.get_signature_unit(PLAYER) != id:
		title = id.capitalize()
		key = "(%s only)" % Constants.SIGNATURE_UNITS[id].capitalize()
	box.add_child(_label("%s  %s" % [title, key], Tokens.COLOR_TEXT_GOLD, Tokens.FONT_SIZE_BODY + 1))
	var rows: Array = [["Price", str(s.cost)], ["Health", str(s.hp)]]
	if s.damage > 0.0:
		rows.append(["Damage/s", "%.0f" % s.dps])
		rows.append(["Range", "melee" if s.range == 0 else "%d cells" % s.range])
	rows.append(["Speed", "%.0f" % s.speed])
	rows.append(["Population", str(s.pop)])
	var grid := GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", 8)
	box.add_child(grid)
	for row: Array in rows:
		grid.add_child(_label(row[0], Tokens.COLOR_TEXT_DIM, Tokens.FONT_SIZE_SMALL))
		grid.add_child(_label(row[1], Tokens.COLOR_TEXT_PRIMARY, Tokens.FONT_SIZE_SMALL))
	var special: String = faction.unit_notes.get(id, "") if faction != null else ""
	for line: String in [role(id), TIPS.get(id, ""), special]:
		if line != "":
			var text: Label = _label(line, faction.menu_color if line == special else Tokens.COLOR_TEXT_PRIMARY, Tokens.FONT_SIZE_SMALL + 1)
			text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			text.custom_minimum_size.x = 310.0
			box.add_child(text)
	return box
