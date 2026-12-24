extends Control
class_name HUD

const _Constants = preload("res://scripts/autoload/constants.gd")
const UIThemeTokens = preload("res://scripts/ui/ui_theme_tokens.gd")

const HUDStyling = preload("res://scripts/ui/hud_styling.gd")
const HUDMenus = preload("res://scripts/ui/hud_menus.gd")
const HUDUpdates = preload("res://scripts/ui/hud_updates.gd")
const MatchGraph = preload("res://scripts/ui/match_graph.gd")
const CoachingHints = preload("res://scripts/ui/coaching_hints.gd")

const _ICON_COIN: Texture2D = preload("res://frost_mines_assets/icons/icon_coin.png")
const _ICON_ARCHER: Texture2D = preload("res://frost_mines_assets/icons/icon_archer.png")
const _ICON_HP: Texture2D = preload("res://frost_mines_assets/icons/icon_hp.png")
const _ICON_ATTACK: Texture2D = preload("res://frost_mines_assets/icons/icon_attack.png")
const _ICON_LAVA: Texture2D = preload("res://frost_mines_assets/icons/icon_lava.png")
const _ICON_SNOWSTORM: Texture2D = preload("res://frost_mines_assets/icons/icon_snowstorm.png")

@onready var _coin_label: Label = $TopBar/MarginContainer/VBoxContainer/StatsRow/LeftGroup/CoinLabel
@onready var _miner_level_label: Label = $TopBar/MarginContainer/VBoxContainer/StatsRow/LeftGroup/MinerLevelLabel
@onready var _unit_count_label: Label = $TopBar/MarginContainer/VBoxContainer/StatsRow/CenterGroup/UnitCountLabel
@onready var _unit_count_labels: Dictionary = {
	"Miner": $TopBar/MarginContainer/VBoxContainer/StatsRow/CenterGroup/UnitBreakdown/MinerCountLabel,
	"Swordsman": $TopBar/MarginContainer/VBoxContainer/StatsRow/CenterGroup/UnitBreakdown/SwordsmanCountLabel,
	"Archer": $TopBar/MarginContainer/VBoxContainer/StatsRow/CenterGroup/UnitBreakdown/ArcherCountLabel,
	"Wizard": $TopBar/MarginContainer/VBoxContainer/StatsRow/CenterGroup/UnitBreakdown/WizardCountLabel,
	"Dragon": $TopBar/MarginContainer/VBoxContainer/StatsRow/CenterGroup/UnitBreakdown/DragonCountLabel,
	"Pigeon": $TopBar/MarginContainer/VBoxContainer/StatsRow/CenterGroup/UnitBreakdown/PigeonCountLabel,
	"Engineer": $TopBar/MarginContainer/VBoxContainer/StatsRow/CenterGroup/UnitBreakdown/EngineerCountLabel,
	"Crawler": $TopBar/MarginContainer/VBoxContainer/StatsRow/CenterGroup/UnitBreakdown/CrawlerCountLabel,
}
@onready var _player_hp_label: Label = $TopBar/MarginContainer/VBoxContainer/StatsRow/RightGroup/PlayerHPLabel
@onready var _enemy_hp_label: Label = $TopBar/MarginContainer/VBoxContainer/StatsRow/RightGroup/EnemyHPLabel
@onready var _selection_label: Label = %SelectionLabel
@onready var _surface_button: Button = $TopBar/MarginContainer/VBoxContainer/TabsRow/TabGroup/SurfaceButton
@onready var _underground_button: Button = $TopBar/MarginContainer/VBoxContainer/TabsRow/TabGroup/UndergroundButton
@onready var _pause_button: Button = $TopBar/MarginContainer/VBoxContainer/TabsRow/SpeedGroup/PauseButton
@onready var _speed_buttons: Dictionary = {
	1.0: $TopBar/MarginContainer/VBoxContainer/TabsRow/SpeedGroup/Speed1Button,
	2.0: $TopBar/MarginContainer/VBoxContainer/TabsRow/SpeedGroup/Speed2Button,
	3.0: $TopBar/MarginContainer/VBoxContainer/TabsRow/SpeedGroup/Speed3Button,
	5.0: $TopBar/MarginContainer/VBoxContainer/TabsRow/SpeedGroup/Speed5Button,
	10.0: $TopBar/MarginContainer/VBoxContainer/TabsRow/SpeedGroup/Speed10Button,
}
@onready var _upgrade_button: Button = %UpgradeMinerButton
@onready var _fighter_upgrade_buttons: Dictionary = {
	"swordsman": %UpgradeSwordsmanButton,
	"archer": %UpgradeArcherButton,
	"wizard": %UpgradeWizardButton,
	"dragon": %UpgradeDragonButton,
}
@onready var _signature_button: UnitButton = %SignatureButton
@onready var _signature_upgrade_button: Button = %UpgradeSignatureButton
@onready var _signature_count_label: Label = %SignatureCountLabel
@onready var _attack_button: Button = %AttackButton
@onready var _defend_button: Button = %DefendButton
@onready var _garrison_button: Button = %GarrisonButton
@onready var _rally_button: Button = %RallyButton
@onready var _kill_button: Button = %KillButton
@onready var _research_button: Button = %ResearchButton
@onready var _build_button: Button = %BuildButton
@onready var _command_row: HBoxContainer = $BottomBar/MarginContainer/VBoxContainer/CommandRow
# Necromancy raise toggle: created at runtime (like the build-menu cards)
# because it only appears once the Necromancy research completes.
var _raise_button: Button = null
var _spawn_point_button: Button = null
## Direct control ("play as unit", V): command-row toggle + top banner.
var _possess_button: Button = null
var _possess_banner: PanelContainer = null
var _possess_label: Label = null
var _possess_hp: ProgressBar = null
@onready var _research_panel: Control = $ResearchPanel
@onready var _player_faction_icon: TextureRect = $TopBar/MarginContainer/VBoxContainer/StatsRow/LeftGroup/PlayerFactionIcon
@onready var _enemy_faction_icon: TextureRect = $TopBar/MarginContainer/VBoxContainer/StatsRow/RightGroup/EnemyFactionIcon
@onready var _enemy_faction_label: Label = $TopBar/MarginContainer/VBoxContainer/StatsRow/RightGroup/EnemyFactionLabel
@onready var _stance_buttons: Dictionary = {}
@onready var _game_over_panel: PanelContainer = $GameOverPanel
@onready var _weather_overlay: WeatherOverlayRenderer = $WeatherOverlay

var _styling: HUDStyling
var _menus: HUDMenus
var _updates: HUDUpdates

# Threat alerts (attack/threat notification): active threats reported via
# report_threat() render as fading screen-edge arrows on _threat_layer, with a
# throttled alert ping. One ping per _THREAT_PING_COOLDOWN_MS even when many
# threats land at once (burn ticks, raids).
const _THREAT_LIFETIME: float = 4.0
const _THREAT_PING_COOLDOWN_MS: int = 1750
const _THREAT_MAX: int = 10

var _threats: Array = []  # { pos: Vector2, kind: String, age: float }
## World position of the most recent threat (miner hit / base damage), kept past the arrow's 4s fade so End can jump back to it.
var last_threat_pos: Variant = null
var _threat_layer: ThreatAlertLayer = null
var _last_ping_msec: int = -100000
const _TRAPPED_TOAST_COOLDOWN: float = 20.0
var _last_trapped_toast: float = -1000.0
var _ping_count: int = 0  # test hook: how many pings have actually sounded
var _ui_scale: float = 1.0
# Last seen player-building HP, so hp_changed can tell damage from regen.
var _player_building_hp: int = -1


func _init() -> void:
	_styling = HUDStyling.new(self)
	_menus = HUDMenus.new(self)
	_updates = HUDUpdates.new(self)


func _ready() -> void:
	# Looked up by unit_combat.gd for threat reports without a hard dependency.
	add_to_group("hud")
	_setup_signature_unit()
	# The HUD must keep processing while the tree is paused so the pause menu
	# stays visible and clickable (the classic pause-menu-pauses-itself bug).
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Accessibility preferences drive scale, palette, and banner animation.
	UIThemeTokens.apply_colorblind_palette(SettingsManager.get_colorblind())
	SettingsManager.setting_changed.connect(_on_setting_changed)
	_apply_ui_scale()
	get_window().size_changed.connect(_apply_ui_scale)
	# A fresh Main scene means a fresh match: GameManager.match_time has been
	# accumulating since boot (through the menu), so the weather schedule must
	# restart here rather than trust any clock that survived the menu.
	WeatherManager.reset()
	# Same for the AI's intel: beliefs reference the previous match's units.
	AIBeliefSystem.reset()
	# Match stats also start at match start: metadata (difficulty, factions,
	# opener) is read here, after the main menu has made its picks.
	MatchStats.reset()
	# The round map's taller minimap pushes the training queue down.
	var below_minimap: float = $Minimap.offset_bottom + 10.0 - $QueuePanel.offset_top
	if below_minimap > 0.0:
		$QueuePanel.offset_top += below_minimap
		$QueuePanel.offset_bottom += below_minimap
	_styling._ignore_mouse_recursive($TopBar)
	_styling._ignore_mouse_recursive($BottomBar)
	_styling._ignore_mouse_recursive(_game_over_panel)
	# QueuePanel keeps default mouse handling: its ScrollContainer needs wheel
	# input and its runtime cancel buttons need clicks.
	_styling._style_panel($TopBar)
	_styling._style_panel($BottomBar)
	_styling._style_panel($QueuePanel)
	_styling._style_panel(_game_over_panel)
	_styling._style_tab_buttons()
	_styling._style_speed_buttons()
	_styling._style_upgrade_button()
	_styling._style_fighter_upgrade_buttons()
	_styling._style_stance_buttons()
	_add_timber_label()
	_style_top_bar()
	_style_game_over_buttons()
	_stance_buttons = {
		"attack": _attack_button,
		"defend": _defend_button,
		"garrison": _garrison_button,
	}
	_add_stat_icons()
	_add_unit_breakdown_icons()
	_add_attack_button_icon()
	_build_raise_button()
	_build_spawn_point_button()
	_build_possess_controls()
	_build_endless_pill()
	_build_worker_row()
	var touch_pc: PlayerController = _get_player_controller()
	if touch_pc != null:
		add_child(TouchBar.create(touch_pc))

	_upgrade_button.pressed.connect(_upgrade_miner)
	for unit_id: String in _fighter_upgrade_buttons:
		_fighter_upgrade_buttons[unit_id].pressed.connect(_upgrade_fighter.bind(unit_id))
	_attack_button.pressed.connect(_stance.bind("attack"))
	_defend_button.pressed.connect(_stance.bind("defend"))
	_garrison_button.pressed.connect(_stance.bind("garrison"))
	_rally_button.pressed.connect(_stance.bind("rally"))
	_kill_button.pressed.connect(_kill_selected)
	_research_button.pressed.connect(toggle_research_panel)
	_build_button.pressed.connect(_menus._toggle_build_menu)
	_surface_button.pressed.connect(_set_view.bind(false))
	_underground_button.pressed.connect(_set_view.bind(true))
	_pause_button.pressed.connect(_toggle_soft_pause)
	for speed: float in _speed_buttons:
		_speed_buttons[speed].pressed.connect(_set_game_speed.bind(speed))
	$GameOverPanel/MarginContainer/VBoxContainer/QuitButton.pressed.connect(_quit_to_menu)
	$GameOverPanel/MarginContainer/VBoxContainer/PlayAgainButton.pressed.connect(_play_again)
	for btn: Button in [_upgrade_button, _attack_button, _defend_button, _garrison_button, _rally_button, _kill_button, _research_button, _build_button, _surface_button, _underground_button, _pause_button]:
		btn.pressed.connect(func(): AudioManager.play("click"))
	for unit_id: String in _fighter_upgrade_buttons:
		_fighter_upgrade_buttons[unit_id].pressed.connect(func(): AudioManager.play("click"))
	for speed: float in _speed_buttons:
		_speed_buttons[speed].pressed.connect(func(): AudioManager.play("click"))

	EconomyManager.coin_changed.connect(_on_economy_changed)
	EconomyManager.timber_changed.connect(_on_economy_changed)
	EconomyManager.population_changed.connect(_on_economy_changed)
	EconomyManager.miner_level_changed.connect(_on_economy_changed)

	var player_building: Node2D = _get_player_building()
	if player_building:
		player_building.hp_changed.connect(_on_building_hp_changed.bind(player_building))
		if not player_building.destroyed.is_connected(_on_player_building_destroyed):
			player_building.destroyed.connect(_on_player_building_destroyed.bind(player_building))
	_updates.build_rival_readouts()
	for keep in get_tree().get_nodes_in_group("buildings"):
		if keep.get("team") != GameManager.Team.PLAYER:
			keep.hp_changed.connect(_on_building_hp_changed.bind(keep))

	GameManager.game_over.connect(_on_game_over)
	if Net.in_match():
		_hide_clock_controls()
		$GameOverPanel/MarginContainer/VBoxContainer/PlayAgainButton.text = "Back to room"
		$GameOverPanel/MarginContainer/VBoxContainer/QuitButton.text = "Leave room"
		for keep in get_tree().get_nodes_in_group("buildings"):
			keep.destroyed.connect(_on_keep_fell_online)
	_updates._setup_faction_icons()
	_menus._build_pause_menu()
	_menus._build_build_menu()
	_build_lava_banner()
	_build_weather_banner()
	_build_volcano_banner()
	_build_faction_popup()
	_build_toast_container()
	_build_formation_label()
	_build_threat_layer()
	_wire_production_toasts()
	_on_economy_changed(GameManager.Team.PLAYER)
	_updates._sync_view_buttons()
	_updates._sync_speed_buttons()
	_updates._initialize_hp_labels()
	# Sync overlay with any weather state that survived from a previous match
	# (should not happen because WeatherManager.reset() runs above, but keeps
	# the overlay honest if signals are already in-flight).
	if _weather_overlay != null:
		_weather_overlay.set_snowstorm_active(WeatherManager.is_snowstorm_active())
		_weather_overlay.set_volcano_active(WeatherManager.is_volcano_active())


func _on_setting_changed(what: StringName) -> void:
	match what:
		&"colorblind":
			UIThemeTokens.apply_colorblind_palette(SettingsManager.get_colorblind())
			# Re-apply the theme color overrides that read the palette.
			_style_top_bar()
		&"ui_scale":
			_apply_ui_scale()


## UI scale (accessibility): the root Control stops using full-rect anchors
## and instead occupies a virtual rect of window/s, scaled by s. Anchor-fraction
## children lay out against the virtual rect and the scale maps them back onto
## the full window, so every HUD element grows/shrinks around the top-left.
## The bars have intrinsic minimum widths (train/command buttons), so the
## effective scale is capped to keep the widest bar inside the window — on the
## 1920x1080 logical canvas a 1.5x bar would not otherwise fit.
func _apply_ui_scale() -> void:
	var s: float = SettingsManager.get_ui_scale()
	var logical: Vector2 = get_viewport_rect().size
	if logical.x <= 0.0 or logical.y <= 0.0:
		return
	# Phones: keep the bars clear of notches and the home indicator.
	var inset: Vector4 = PlatformInfo.safe_area_insets(get_viewport())
	var bottom: Control = $BottomBar
	var bars_min: float = maxf($TopBar.get_combined_minimum_size().x, bottom.get_combined_minimum_size().x)
	var margins: float = bottom.offset_left - bottom.offset_right
	if bars_min + margins > 0.0:
		s = minf(s, (logical.x - inset.x - inset.z) / (bars_min + margins))
	pivot_offset = Vector2.ZERO
	scale = Vector2(s, s)
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	position = Vector2(inset.x, inset.y)
	size = (logical - Vector2(inset.x + inset.z, inset.y + inset.w)) / s
	_ui_scale = s


var _timber_label: Label = null


func _add_timber_label() -> void:
	_timber_label = Label.new()
	_timber_label.name = "TimberLabel"
	_timber_label.tooltip_text = "Timber: pays for towers, walls, lanterns and repairs"
	_timber_label.mouse_filter = Control.MOUSE_FILTER_PASS
	_coin_label.add_sibling(_timber_label)


func _style_top_bar() -> void:
	_timber_label.add_theme_color_override("font_color", Color(0.87, 0.68, 0.42))
	_timber_label.add_theme_font_size_override("font_size", 16)
	# Resource readouts.
	_coin_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_GOLD)
	_coin_label.add_theme_font_size_override("font_size", 16)
	_miner_level_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_PLAYER)
	_miner_level_label.add_theme_font_size_override("font_size", 16)

	# Army readouts.
	_unit_count_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_GOLD)
	_unit_count_label.add_theme_font_size_override("font_size", 16)
	for label in _unit_count_labels.values():
		label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_PRIMARY)
		label.add_theme_font_size_override("font_size", 13)

	# Status readouts.
	_player_hp_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_PLAYER)
	_player_hp_label.add_theme_font_size_override("font_size", 16)
	_enemy_hp_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_ENEMY)
	_enemy_hp_label.add_theme_font_size_override("font_size", 16)
	_enemy_faction_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_DIM)
	_enemy_faction_label.add_theme_font_size_override("font_size", 13)
	_selection_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_DIM)
	_selection_label.add_theme_font_size_override("font_size", 13)

	var display_labels: Array[Label] = [_coin_label, _timber_label, _miner_level_label, _unit_count_label, _player_hp_label, _enemy_hp_label]
	display_labels.append_array(_unit_count_labels.values())
	for label: Label in display_labels:
		UIThemeTokens.apply_display_font(label)


func _style_game_over_buttons() -> void:
	var quit: Button = $GameOverPanel/MarginContainer/VBoxContainer/QuitButton
	var again: Button = $GameOverPanel/MarginContainer/VBoxContainer/PlayAgainButton
	UIThemeTokens.apply_button_theme(quit, UIThemeTokens.ButtonVariant.SECONDARY)
	UIThemeTokens.apply_button_theme(again, UIThemeTokens.ButtonVariant.PRIMARY)


## Necromancy raise toggle: cycles what selected wizards raise from corpses
## (off → troops → dragon). Hidden unless the player has the Necromancy
## research and a living wizard is selected; the per-frame sync lives in
## HUDUpdates._sync_raise_button.
func _build_raise_button() -> void:
	_raise_button = Button.new()
	_raise_button.custom_minimum_size = Vector2(100, 70)
	_raise_button.add_theme_font_size_override("font_size", 12)
	UIThemeTokens.apply_button_theme(_raise_button, UIThemeTokens.ButtonVariant.SECONDARY)
	_raise_button.text = "Raise:\nOff"
	_raise_button.tooltip_text = "Necromancy: choose what selected wizards raise from corpses — troops (up to 5 undead swordsmen/archers) or a dragon (1, needs a dragon corpse). Undead cost no population but die when their wizard does."
	_raise_button.visible = false
	_command_row.add_child(_raise_button)
	# Sit with the stance buttons (before Kill), not at the row's far end.
	_command_row.move_child(_raise_button, _rally_button.get_index() + 1)
	_raise_button.pressed.connect(_cycle_raise_mode)
	_raise_button.pressed.connect(func(): AudioManager.play("click"))
	# The extra button widens the BottomBar's minimum: re-fit the UI scale.
	_apply_ui_scale.call_deferred()


## Spawn-point arm toggle ("Set Spawn"): the next left-click points newly
## trained units there (PlayerCommands.set_rally_at) — the same as selecting
## the base and right-clicking. Sits with the stance buttons, before Kill,
## like the Raise toggle.
func _build_spawn_point_button() -> void:
	_spawn_point_button = Button.new()
	_spawn_point_button.custom_minimum_size = Vector2(100, 70)
	_spawn_point_button.add_theme_font_size_override("font_size", 12)
	_spawn_point_button.toggle_mode = true
	UIThemeTokens.apply_button_theme(_spawn_point_button, UIThemeTokens.ButtonVariant.SECONDARY)
	_spawn_point_button.text = "Set\nSpawn"
	_spawn_point_button.tooltip_text = "Choose where newly trained units go. Click open ground for the army, your mine to send new miners to work, or Shift + ground for a miner waiting spot. Click your base to clear both. Same as selecting your base and right-clicking."
	_command_row.add_child(_spawn_point_button)
	_command_row.move_child(_spawn_point_button, _kill_button.get_index())
	_spawn_point_button.pressed.connect(_toggle_spawn_point_armed)
	_spawn_point_button.pressed.connect(func(): AudioManager.play("click"))
	# The extra button widens the BottomBar's minimum: re-fit the UI scale.
	_apply_ui_scale.call_deferred()


func _toggle_spawn_point_armed() -> void:
	var pc: PlayerController = _get_player_controller()
	if pc == null:
		return
	pc.toggle_spawn_point_armed()


func _cycle_raise_mode() -> void:
	var pc: PlayerController = _get_player_controller()
	if pc == null:
		return
	var modes: Array = ["off", "troops", "dragon"]
	var current: String = "off"
	for u in pc.get_selected_units():
		if is_instance_valid(u):
			var data = u.get("data")
			if data != null and data.id == "wizard":
				current = u.get("_raise_mode")
				break
	var next_mode: String = modes[(modes.find(current) + 1) % modes.size()]
	pc.set_raise_mode(next_mode)


func _process(delta: float) -> void:
	_update_threat_layer(delta)
	var pc: PlayerController = _get_player_controller()
	if pc:
		_updates._update_selection_label(pc)
		_updates._sync_view_buttons()
		# The Rally button is a momentary arm: it stays "pressed" only while
		# the controller waits for the rally-point right-click.
		if _rally_button.button_pressed != pc.is_rally_armed():
			_rally_button.set_pressed_no_signal(pc.is_rally_armed())
		# Same momentary-arm sync for the spawn-point button.
		if _spawn_point_button.button_pressed != pc.is_spawn_point_armed():
			_spawn_point_button.set_pressed_no_signal(pc.is_spawn_point_armed())
		var build_menu_open: bool = _build_menu != null and _build_menu.visible
		if _build_button.button_pressed != build_menu_open:
			_build_button.set_pressed_no_signal(build_menu_open)
		_updates._sync_stance_buttons(pc)
		_updates._sync_raise_button(pc)
		_sync_possession(pc)
	_updates._update_upgrade_button()
	_updates._update_fighter_upgrade_buttons()
	_updates._update_unit_breakdown()
	_update_lava_banner()
	_update_weather_banner()
	_update_volcano_banner()
	_update_endless_pill()
	_update_worker_row(pc)
	# Formation-mode readout: brief label, hidden again after ~2s.
	if _formation_label != null and _formation_label_timer > 0.0:
		_formation_label_timer -= delta
		if _formation_label_timer <= 0.0:
			_formation_label.visible = false
	if _build_menu != null and _build_menu.visible:
		_menus._update_build_menu()
	# If a build card is selected and the placement mode is cancelled (right-click,
	# Esc, or successful placement), close the tray so it does not linger.
	if _menus.is_menu_in_placement_mode():
		pc = _get_player_controller()
		if pc == null or not pc.is_build_mode_active():
			_menus.close_build_menu()
	# Keep the pause menu in sync with the tree state (pause is toggled from
	# PlayerController via Space/Esc) — except when the pause is owned by the
	# research overlay's "Pause game" toggle, which has its own UI on top.
	var pause_menu_wanted: bool = (get_tree().paused and not _research_panel.owns_pause()) or _online_menu_open
	if _pause_panel != null and _pause_panel.visible != pause_menu_wanted:
		_pause_panel.visible = pause_menu_wanted

	# Hide weather overlays once the match ends (the old vignettes did this).
	if not GameManager.game_active and _weather_overlay != null:
		if WeatherManager.is_snowstorm_active():
			_weather_overlay.set_snowstorm_active(false)
		if WeatherManager.is_volcano_active():
			_weather_overlay.set_volcano_active(false)


## Online the menu opens over the running match.
var _online_menu_open: bool = false


func toggle_online_menu() -> void:
	_online_menu_open = not _online_menu_open


## Speed and pause belong to nobody online.
func _hide_clock_controls() -> void:
	_pause_button.visible = false
	for speed: float in _speed_buttons:
		(_speed_buttons[speed] as Button).visible = false


func _on_pause_restart() -> void:
	# Restart the current match. Difficulty (GameManager) and faction picks
	# (FactionManager) intentionally survive reset() so the rematch keeps the
	# same selections; only per-match progress/identification is cleared.
	get_tree().paused = false
	# Defer the reload so the button press callback can finish cleanly.
	get_tree().call_deferred("reload_current_scene")
	# Reset AFTER the switch: resetting while the old scene is still alive emits
	# EconomyManager/ResearchManager signals whose listeners queue deferred
	# calls onto nodes the switch then frees mid-flush — that segfaults the
	# macOS release build.
	GameManager.reset_after_scene_switch()


## In-game Quit returns to the main menu (the home screen) instead of closing
## the app — quitting is a no-op in the web export, and desktop players get a
## consistent "back to menu" flow. Global state is reset so the menu and the
## next match start clean.
func _quit_to_menu() -> void:
	if Net.in_match():
		Net.leave_room()
		return
	get_tree().paused = false
	# Defer the scene switch so the button press callback finishes before the
	# current scene is freed; this avoids crashes on some builds when the UI
	# node that emitted the signal is destroyed mid-callback.
	get_tree().call_deferred("change_scene_to_file", "res://scenes/ui/main_menu.tscn")
	# See _on_pause_restart: the resets must run after the switch, not before.
	GameManager.reset_after_scene_switch()


func _set_game_speed(speed: float) -> void:
	GameManager.set_game_speed(speed)
	_updates._sync_speed_buttons()


func _toggle_soft_pause() -> void:
	GameManager.set_soft_paused(not GameManager.soft_paused)
	_updates._sync_speed_buttons()


func _add_stat_icons() -> void:
	_add_icon_before_label(_coin_label, _ICON_COIN)
	_add_icon_before_label(_timber_label, HUDMenus.timber_icon())
	_add_icon_before_label(_miner_level_label, UnitCard.icon("miner"))
	_add_icon_before_label(_unit_count_label, UnitCard.icon("swordsman"))
	_add_icon_before_label(_player_hp_label, _ICON_HP)
	_add_icon_before_label(_enemy_hp_label, _ICON_HP)


func _add_icon_before_label(label: Label, texture: Texture2D) -> void:
	var parent: Node = label.get_parent()
	if not (parent is HBoxContainer):
		return
	var icon: TextureRect = TextureRect.new()
	icon.name = label.name + "Icon"
	icon.texture = texture
	icon.custom_minimum_size = Vector2(18, 18)
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.expand_mode = TextureRect.EXPAND_FIT_HEIGHT
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(icon)
	parent.move_child(icon, label.get_index())


## The train button, upgrade button and counter of the player's own faction
## unit. Matches without factions have none.
func _setup_signature_unit() -> void:
	var id: String = FactionManager.get_signature_unit(GameManager.Team.PLAYER)
	for node: Control in [_signature_button, _signature_upgrade_button, _signature_count_label]:
		node.visible = id != ""
	if id != "":
		_signature_button.set_unit(id)
		_fighter_upgrade_buttons[id] = _signature_upgrade_button
		_unit_count_labels[id.capitalize()] = _signature_count_label


func _add_unit_breakdown_icons() -> void:
	var icons: Dictionary = {
		"Miner": UnitCard.icon("miner"),
		"Swordsman": UnitCard.icon("swordsman"),
		"Archer": _ICON_ARCHER,
		"Wizard": UnitCard.icon("wizard"),
		"Dragon": UnitCard.icon("dragon"),
		# No sprite asset exists for the pigeon; reuse the build menu's
		# generated pixel-art bird so the trailing count reads as the pigeon.
		"Pigeon": HUDMenus.pigeon_icon(),
	}
	for id: String in _Constants.SIGNATURE_UNITS:
		icons[id.capitalize()] = UnitCard.ICONS[id]
	for unit_name: String in _unit_count_labels:
		var label: Label = _unit_count_labels[unit_name]
		if icons.has(unit_name):
			_add_icon_before_label(label, icons[unit_name])
		label.tooltip_text = "%s count" % unit_name


func _add_attack_button_icon() -> void:
	var icon: TextureRect = TextureRect.new()
	icon.name = "AttackIcon"
	icon.texture = _ICON_ATTACK
	icon.custom_minimum_size = Vector2(24, 24)
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.expand_mode = TextureRect.EXPAND_FIT_HEIGHT
	icon.position = Vector2(38, 6)
	icon.size = Vector2(24, 24)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_attack_button.add_child(icon)
	_attack_button.move_child(icon, 0)


func _upgrade_fighter(unit_id: String) -> void:
	var pc: PlayerController = _get_player_controller()
	if pc:
		pc.upgrade_fighter(unit_id)


func _upgrade_miner() -> void:
	var pc: PlayerController = _get_player_controller()
	if pc:
		pc.upgrade_miner()


func _stance(stance: String) -> void:
	var pc: PlayerController = _get_player_controller()
	if pc:
		pc.set_stance(stance)


func _kill_selected() -> void:
	var pc: PlayerController = _get_player_controller()
	if pc:
		pc.kill_selected()


## BottomBar Research button / R hotkey: shows or hides the research panel.
func toggle_research_panel() -> void:
	_research_panel.visible = not _research_panel.visible


func is_research_panel_open() -> bool:
	return _research_panel.visible


func _set_view(underground: bool) -> void:
	var pc: PlayerController = _get_player_controller()
	if pc:
		pc.set_view(underground)
	_updates._sync_view_buttons()


func _on_economy_changed(team: GameManager.Team) -> void:
	if team != GameManager.Team.PLAYER:
		return
	_coin_label.text = "%d" % EconomyManager.get_coin(team)
	_timber_label.text = "%d" % EconomyManager.get_timber(team)
	_miner_level_label.text = "L%d" % EconomyManager.get_miner_level(team)
	_unit_count_label.text = "%d/%d" % [EconomyManager.get_population(team), GameManager.unit_limit()]


func _on_building_hp_changed(current: int, maximum: int, building: Node2D) -> void:
	if building == null:
		return
	if building.get("team") == GameManager.Team.PLAYER:
		_player_hp_label.text = "%d" % current
		_on_player_building_damaged(current, maximum, building)
	else:
		_updates.show_rival_hp(building.get("team"), current)


## Threat alerts: a DROP in the player building's HP is an attack (regen and
## Earth Shield heals raise it). Report an edge arrow at the base and push the
## combat music to full intensity — the base being hit is the loudest signal.
func _on_player_building_damaged(current: int, maximum: int, building: Node2D) -> void:
	# First sighting (no baseline yet): the building sits at full HP, so any
	# current below max is damage.
	var prev: int = _player_building_hp if _player_building_hp >= 0 else maximum
	if current < prev and GameManager.game_active:
		report_threat(building.global_position, "base")
		AudioManager.combat_pulse(1.0)
	_player_building_hp = current


func _on_keep_fell_online(team: GameManager.Team) -> void:
	if team == GameManager.Team.PLAYER:
		show_toast("Your keep has fallen. You can stay and watch", "ONLINE")
	else:
		show_toast("%s has lost the keep" % UIThemeTokens.rival_name(team), "ONLINE")


func _on_player_building_destroyed(_team: GameManager.Team, building: Node2D) -> void:
	if building != null and is_instance_valid(building):
		report_threat(building.global_position, "base")


# ─── Threat alerts ───

func _build_threat_layer() -> void:
	_threat_layer = ThreatAlertLayer.new()
	_threat_layer.hud = self
	add_child(_threat_layer)


## Player-facing threat notification: called from unit combat (player miners
## under attack) and the player-building damage handlers. Adds a fading edge
## arrow at the threat's world position; the ping is globally throttled so
## chip damage never machine-guns the player.
func report_threat(world_pos: Vector2, kind: String) -> void:
	if not GameManager.game_active:
		return
	if _threat_layer == null:
		return
	last_threat_pos = world_pos
	if _threats.size() >= _THREAT_MAX:
		_threats.pop_front()
	_threats.append({"pos": world_pos, "kind": kind, "age": 0.0})
	var now: int = Time.get_ticks_msec()
	if now - _last_ping_msec >= _THREAT_PING_COOLDOWN_MS:
		_last_ping_msec = now
		_ping_count += 1
		AudioManager.play("alert_ping", Vector2.INF, -2.0)
	_threat_layer.queue_redraw()


## Distress call from the mine (MineRescue): an edge arrow to every trapped
## miner, one toast per incident.
func _on_miner_trapped(unit: Unit) -> void:
	if unit.team != GameManager.Team.PLAYER:
		return
	report_threat(unit.global_position, "trapped")
	if GameManager.match_time - _last_trapped_toast >= _TRAPPED_TOAST_COOLDOWN:
		_last_trapped_toast = GameManager.match_time
		show_toast("Miners trapped! Digging them out", "Mine")


func _update_threat_layer(delta: float) -> void:
	if _threat_layer == null:
		return
	var alive: Array = []
	for threat in _threats:
		threat.age += delta
		if threat.age < _THREAT_LIFETIME:
			alive.append(threat)
	_threats = alive
	if not _threats.is_empty():
		_threat_layer.queue_redraw()


func _get_player_controller() -> PlayerController:
	# Explicit cast: during scene teardown the node may already be scriptless,
	# and an implicit downcast would throw a return-type error every frame.
	return get_node_or_null("/root/Main/PlayerController") as PlayerController


func _get_player_building() -> Node2D:
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.get("team") == GameManager.Team.PLAYER:
			return b
	return null


var _pause_panel: PanelContainer = null
# Blueprint tray build menu (Revamp Phase 5 / 7): bottom-centered panel of
# build cards. Picking a structure hides the tray until placement is
# confirmed or cancelled (a visible tray would eat the placement click).
var _build_menu: Control = null
var _build_lantern_button: Button = null
var _build_mine_lantern_button: Button = null
var _build_tower_button: Button = null
var _build_wall_button: Button = null
var _build_pigeon_button: Button = null

# Lava warning banner (Revamp Phase 4): flashing countdown above the bottom
# bar while a lava rise is imminent. Driven entirely by GridWorld signals and
# its live countdown, so it stays correct through pauses and speed changes.
var _lava_banner: PanelContainer = null
var _lava_banner_label: Label = null

# Weather banner (Revamp Phase 5 + Phase 01 revamp): flashing countdown at the
# top center while a snowstorm is imminent. The layered overlay is handled by
# the WeatherOverlay node; this banner is just the warning readout.
var _weather_banner: PanelContainer = null
var _weather_banner_label: Label = null

# Volcano banner: flashing countdown below the snowstorm banner while a volcano
# eruption is imminent. The layered overlay is handled by WeatherOverlay.
var _volcano_banner: PanelContainer = null
var _volcano_banner_label: Label = null


func _build_lava_banner() -> void:
	_lava_banner = PanelContainer.new()
	_lava_banner.name = "LavaWarningBanner"
	_lava_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lava_banner.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_lava_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_lava_banner.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_lava_banner.position.y = -236.0
	_lava_banner.add_theme_stylebox_override("panel", UIThemeTokens.make_warning_banner_style(UIThemeTokens.WarningVariant.LAVA))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lava_banner.add_child(row)
	var icon: TextureRect = TextureRect.new()
	icon.texture = _ICON_LAVA
	icon.custom_minimum_size = Vector2(26, 26)
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.expand_mode = TextureRect.EXPAND_FIT_HEIGHT
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)
	_lava_banner_label = Label.new()
	_lava_banner_label.add_theme_color_override("font_color", UIThemeTokens.warning_text_color(UIThemeTokens.WarningVariant.LAVA))
	_lava_banner_label.add_theme_font_size_override("font_size", 28)
	_lava_banner_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_lava_banner_label)
	_lava_banner.visible = false
	add_child(_lava_banner)
	var grid: GridWorld = get_node_or_null("/root/Main/World/GridWorld")
	if grid != null:
		grid.lava_warning_started.connect(_on_lava_warning_started)
		grid.miner_trapped.connect(_on_miner_trapped)
		grid.lava_risen.connect(_on_lava_risen)


func _on_lava_warning_started(_seconds: float, _layers: int) -> void:
	_lava_banner.visible = true


func _on_lava_risen(_layers: int) -> void:
	_lava_banner.visible = false


func _update_lava_banner() -> void:
	if _lava_banner == null or not _lava_banner.visible:
		return
	var grid: GridWorld = get_node_or_null("/root/Main/World/GridWorld")
	if grid == null:
		_lava_banner.visible = false
		return
	var remaining: float = grid.get_lava_warning_remaining()
	if remaining <= 0.0 or not GameManager.game_active:
		_lava_banner.visible = false
		return
	_lava_banner_label.text = "LAVA RISING IN %ds" % ceili(remaining)
	_pulse_banner(_lava_banner)


## Warning-banner flash (0.6..1.0 alpha sine pulse). Skipped — banner held
## static — when the reduced-flash accessibility setting is on.
func _pulse_banner(banner: PanelContainer) -> void:
	if SettingsManager.get_reduced_flash():
		banner.modulate = Color(1.0, 1.0, 1.0, 1.0)
		return
	var pulse: float = 0.6 + 0.4 * sin(Time.get_ticks_msec() / 120.0)
	banner.modulate = Color(1.0, 1.0, 1.0, pulse)


func _build_weather_banner() -> void:
	_weather_banner = PanelContainer.new()
	_weather_banner.name = "WeatherWarningBanner"
	_weather_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weather_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_weather_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_weather_banner.grow_vertical = Control.GROW_DIRECTION_END
	_weather_banner.position.y = 120.0
	_weather_banner.add_theme_stylebox_override("panel", UIThemeTokens.make_warning_banner_style(UIThemeTokens.WarningVariant.SNOWSTORM))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weather_banner.add_child(row)
	var icon: TextureRect = TextureRect.new()
	icon.texture = _ICON_SNOWSTORM
	icon.custom_minimum_size = Vector2(26, 26)
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.expand_mode = TextureRect.EXPAND_FIT_HEIGHT
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)
	_weather_banner_label = Label.new()
	# Revamp Phase 7: the warning flashes red (the storm itself stays icy).
	_weather_banner_label.add_theme_color_override("font_color", UIThemeTokens.warning_text_color(UIThemeTokens.WarningVariant.SNOWSTORM))
	_weather_banner_label.add_theme_font_size_override("font_size", 28)
	_weather_banner_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_weather_banner_label)
	_weather_banner.visible = false
	add_child(_weather_banner)

	WeatherManager.weather_warning_started.connect(_on_weather_warning_started)
	WeatherManager.snowstorm_started.connect(_on_snowstorm_started)
	WeatherManager.snowstorm_ended.connect(_on_snowstorm_ended)


func _on_weather_warning_started(_seconds: float) -> void:
	# In 3D the mist streams rolling off the ridges are the warning; the
	# countdown banner stays for the 2D legacy board, which has no streams.
	if Presentation3D.shell(get_tree()) != null:
		return
	_weather_banner.visible = true


func _on_snowstorm_started() -> void:
	_weather_banner.visible = false
	if _weather_overlay != null:
		_weather_overlay.set_snowstorm_active(true)


func _on_snowstorm_ended() -> void:
	if _weather_overlay != null:
		_weather_overlay.set_snowstorm_active(false)


func _update_weather_banner() -> void:
	if _weather_banner == null:
		return
	if _weather_banner.visible:
		var remaining: float = WeatherManager.get_snowstorm_warning_remaining()
		if remaining <= 0.0 or not GameManager.game_active:
			_weather_banner.visible = false
		else:
			_weather_banner_label.text = "SNOWSTORM IN %ds" % ceili(remaining)
			_pulse_banner(_weather_banner)


func _build_volcano_banner() -> void:
	_volcano_banner = PanelContainer.new()
	_volcano_banner.name = "VolcanoWarningBanner"
	_volcano_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_volcano_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_volcano_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_volcano_banner.grow_vertical = Control.GROW_DIRECTION_END
	_volcano_banner.position.y = 170.0
	_volcano_banner.add_theme_stylebox_override("panel", UIThemeTokens.make_warning_banner_style(UIThemeTokens.WarningVariant.VOLCANO))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_volcano_banner.add_child(row)
	var icon: TextureRect = TextureRect.new()
	icon.texture = _ICON_LAVA
	icon.custom_minimum_size = Vector2(26, 26)
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.expand_mode = TextureRect.EXPAND_FIT_HEIGHT
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)
	_volcano_banner_label = Label.new()
	_volcano_banner_label.add_theme_color_override("font_color", UIThemeTokens.warning_text_color(UIThemeTokens.WarningVariant.VOLCANO))
	_volcano_banner_label.add_theme_font_size_override("font_size", 28)
	_volcano_banner_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_volcano_banner_label)
	_volcano_banner.visible = false
	add_child(_volcano_banner)

	WeatherManager.volcano_warning_started.connect(_on_volcano_warning_started)
	WeatherManager.volcano_started.connect(_on_volcano_started)
	WeatherManager.volcano_ended.connect(_on_volcano_ended)


func _on_volcano_warning_started(_seconds: float) -> void:
	_volcano_banner.visible = true


func _on_volcano_started() -> void:
	_volcano_banner.visible = false
	if _weather_overlay != null:
		_weather_overlay.set_volcano_active(true)


func _on_volcano_ended() -> void:
	if _weather_overlay != null:
		_weather_overlay.set_volcano_active(false)


func _update_volcano_banner() -> void:
	if _volcano_banner == null:
		return
	if _volcano_banner.visible:
		var remaining: float = WeatherManager.get_volcano_warning_remaining()
		if remaining <= 0.0 or not GameManager.game_active:
			_volcano_banner.visible = false
		else:
			_volcano_banner_label.text = "VOLCANO ERUPTION IN %ds" % ceili(remaining)
			_pulse_banner(_volcano_banner)


# Faction identified popup (Revamp Phase 7): a brief center-screen banner
# with the enemy faction's icon when a scout reaches their base.
var _faction_popup: PanelContainer = null
var _faction_popup_icon: TextureRect = null
var _faction_popup_label: Label = null
var _faction_popup_tween: Tween = null


func _build_faction_popup() -> void:
	_faction_popup = PanelContainer.new()
	_faction_popup.name = "FactionIdentifiedPopup"
	_faction_popup.visible = false
	_faction_popup.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_styling._style_panel(_faction_popup)
	_faction_popup.set_anchors_preset(Control.PRESET_CENTER)
	_faction_popup.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_faction_popup.grow_vertical = Control.GROW_DIRECTION_BOTH
	_faction_popup.position.y = -160.0
	var hbox: HBoxContainer = HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_faction_popup.add_child(hbox)
	_faction_popup_icon = TextureRect.new()
	_faction_popup_icon.custom_minimum_size = Vector2(40, 40)
	_faction_popup_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_faction_popup_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_faction_popup_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(_faction_popup_icon)
	_faction_popup_label = Label.new()
	_faction_popup_label.add_theme_font_size_override("font_size", 24)
	_faction_popup_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(_faction_popup_label)
	add_child(_faction_popup)
	FactionManager.faction_identified.connect(_on_faction_identified_popup)


func _on_faction_identified_popup(team: GameManager.Team) -> void:
	# Only the player learning the ENEMY faction warrants a popup (the AI
	# scouting the player's base is its own business).
	if team == GameManager.Team.PLAYER:
		return
	var faction: FactionData = FactionManager.get_faction(team)
	if faction == null:
		return
	_faction_popup_icon.texture = faction.icon
	_faction_popup_label.text = "ENEMY FACTION IDENTIFIED: %s" % faction.faction_name.to_upper()
	_faction_popup_label.add_theme_color_override("font_color", faction.menu_color)
	if _faction_popup_tween != null and _faction_popup_tween.is_valid():
		_faction_popup_tween.kill()
	_faction_popup.visible = true
	_faction_popup.modulate.a = 0.0
	_faction_popup_tween = create_tween()
	_faction_popup_tween.tween_property(_faction_popup, "modulate:a", 1.0, 0.3)
	_faction_popup_tween.tween_interval(3.5)
	_faction_popup_tween.tween_property(_faction_popup, "modulate:a", 0.0, 0.6)
	_faction_popup_tween.tween_callback(func(): _faction_popup.visible = false)


# Toast notifications: transient cards stacked in the top-left corner below
# the top bar (research completions, etc.). Each toast fades in, holds, fades
# out.
var _toast_container: VBoxContainer = null
const _TOAST_MAX_VISIBLE: int = 4

# Formation-mode readout (F cycles line/column/spread): a brief label above
# the bottom bar, shown by PlayerController on change and faded out in _process.
var _formation_label: Label = null
var _formation_label_timer: float = 0.0


func _build_possess_controls() -> void:
	_possess_button = Button.new()
	_possess_button.name = "PossessButton"
	_possess_button.custom_minimum_size = Vector2(100, 70)
	_possess_button.add_theme_font_size_override("font_size", 12)
	_possess_button.toggle_mode = true
	UIThemeTokens.apply_button_theme(_possess_button, UIThemeTokens.ButtonVariant.SECONDARY)
	_possess_button.text = "Take\nControl (V)"
	_possess_button.tooltip_text = "Play as the selected unit: WASD/arrows move it (miners dig into rock), left-click acts at the cursor, Space strikes the nearest enemy, V or Esc hands control back."
	_command_row.add_child(_possess_button)
	_command_row.move_child(_possess_button, _kill_button.get_index())
	_possess_button.pressed.connect(func() -> void:
		var pc: PlayerController = _get_player_controller()
		if pc != null:
			pc.toggle_possession()
		AudioManager.play("click"))
	# Banner: who you are playing + controls + the unit's health.
	_possess_banner = PanelContainer.new()
	_possess_banner.name = "PossessBanner"
	_possess_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := UIThemeTokens.make_panel_style()
	style.border_color = UIThemeTokens.COLOR_TEXT_GOLD
	style.content_margin_left = 18
	style.content_margin_right = 18
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	_possess_banner.add_theme_stylebox_override("panel", style)
	_possess_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_possess_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_possess_banner.position.y = 112
	_possess_banner.visible = false
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 4)
	_possess_banner.add_child(box)
	_possess_label = Label.new()
	_possess_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_possess_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_possess_label.add_theme_font_size_override("font_size", 18)
	_possess_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_GOLD)
	UIThemeTokens.apply_display_font(_possess_label)
	box.add_child(_possess_label)
	var hint := Label.new()
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.text = "WASD move  ·  Left-click act  ·  Space strike  ·  V / Esc release"
	hint.add_theme_font_size_override("font_size", UIThemeTokens.FONT_SIZE_SMALL)
	hint.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_PRIMARY)
	box.add_child(hint)
	_possess_hp = ProgressBar.new()
	_possess_hp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_possess_hp.show_percentage = false
	_possess_hp.custom_minimum_size = Vector2(320, 8)
	_possess_hp.max_value = 1.0
	UIThemeTokens.apply_progress_bar_theme(_possess_hp, UIThemeTokens.ProgressVariant.GOLD)
	box.add_child(_possess_hp)
	add_child(_possess_banner)


func _sync_possession(pc: PlayerController) -> void:
	if _possess_button == null:
		return
	var unit: Unit = pc.get_possessed_unit()
	var can_take: bool = false
	for u in pc.get_selected_units():
		if PlayerPossession.can_possess(u):
			can_take = true
			break
	_possess_button.visible = unit != null or can_take
	if _possess_button.button_pressed != (unit != null):
		_possess_button.set_pressed_no_signal(unit != null)
	_possess_banner.visible = unit != null
	if unit != null:
		_possess_label.text = "Playing as %s" % unit.data.unit_name
		_possess_hp.value = clampf(float(unit.hp) / float(maxi(unit.data.max_hp, 1)), 0.0, 1.0)


# ─── Endless mode status ───

var _endless_pill: PanelContainer = null
var _endless_label: Label = null


func _build_endless_pill() -> void:
	_endless_pill = PanelContainer.new()
	_endless_pill.name = "EndlessPill"
	_endless_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := UIThemeTokens.make_panel_style()
	style.border_color = UIThemeTokens.COLOR_ENEMY
	style.content_margin_left = 16
	style.content_margin_right = 16
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	_endless_pill.add_theme_stylebox_override("panel", style)
	_endless_pill.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_endless_pill.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_endless_pill.position.y = 100
	_endless_pill.visible = false
	_endless_label = Label.new()
	_endless_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_endless_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_endless_label.add_theme_font_size_override("font_size", 17)
	_endless_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_GOLD)
	UIThemeTokens.apply_display_font(_endless_label)
	_endless_pill.add_child(_endless_label)
	add_child(_endless_pill)


## Workers, under the top bar: how many miners are waiting for an order
## (click or I selects them), and what a right-click does while the base is
## selected.
var _job_panel: JobPanel = null
var _idle_miner_button: Button = null
var _base_hint: Label = null


func _build_worker_row() -> void:
	var column := VBoxContainer.new()
	column.name = "WorkerRow"
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.position = Vector2(12, 104)
	column.add_theme_constant_override("separation", 6)
	_job_panel = JobPanel.create(self)
	column.add_child(_job_panel)
	_idle_miner_button = Button.new()
	_idle_miner_button.icon = UnitCard.icon("miner")
	_idle_miner_button.expand_icon = true
	_idle_miner_button.custom_minimum_size = Vector2(176, 40)
	_idle_miner_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_idle_miner_button.focus_mode = Control.FOCUS_NONE
	_idle_miner_button.tooltip_text = "Miners waiting for an order. Click (or press I) to select them, then right-click your mine or a forest."
	UIThemeTokens.apply_button_theme(_idle_miner_button, UIThemeTokens.ButtonVariant.PRIMARY)
	_idle_miner_button.visible = false
	_idle_miner_button.pressed.connect(func() -> void:
		AudioManager.play("click")
		var pc: PlayerController = _get_player_controller()
		if pc != null:
			pc.select_idle_miners())
	column.add_child(_idle_miner_button)
	_base_hint = Label.new()
	_base_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_base_hint.add_theme_font_size_override("font_size", UIThemeTokens.FONT_SIZE_BODY)
	_base_hint.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_PRIMARY)
	var hint_style := UIThemeTokens.make_panel_style()
	hint_style.set_content_margin_all(10)
	_base_hint.add_theme_stylebox_override("normal", hint_style)
	_base_hint.visible = false
	column.add_child(_base_hint)
	add_child(column)


func _update_worker_row(pc: PlayerController) -> void:
	if _idle_miner_button == null or pc == null:
		return
	var playing: bool = GameManager.game_active and not GameManager.is_ai_team(GameManager.Team.PLAYER)
	_job_panel.visible = playing
	if playing:
		_job_panel.refresh(pc)
	var waiting: int = pc.idle_miners().size() if playing else 0
	_idle_miner_button.visible = waiting > 0
	if waiting > 0:
		_idle_miner_button.text = "%d idle miner%s" % [waiting, "" if waiting == 1 else "s"]
	_base_hint.visible = playing and pc.is_base_selected()
	# The base panel opens over the tip card's corner.
	var tips := get_node_or_null("TutorialHints") as Control
	if tips != null:
		tips.visible = not _base_hint.visible
	if _base_hint.visible:
		_base_hint.text = _base_rally_text(pc._selected_base)


func _base_rally_text(base: Node2D) -> String:
	var verb: String = "Tap" if PlatformInfo.touch_controls_enabled() else "Right-click"
	var miners: String = ["wait at the base", "go to the mine", "wait at the green flag", "chop timber"][base.call("get_miner_rally")]
	var army: String = "gathers at the gold flag" if base.call("has_spawn_point") else "waits at the base"
	return "New miners %s\nNew army %s\n\n%s your mine: send new miners to dig\n%s a forest by your lumber camp: send them to chop\n%s open ground: gather the army there" % [miners, army, verb, verb, verb] \
		+ ("" if PlatformInfo.touch_controls_enabled() else "\nShift + right-click ground: miners wait there\nRight-click your base: clear both")


func _endless_director() -> EndlessDirector:
	return get_node_or_null("/root/Main/EndlessDirector") as EndlessDirector


static func _clock(seconds: float) -> String:
	var t: int = int(seconds)
	return "%d:%02d" % [t / 60, t % 60]


func _update_endless_pill() -> void:
	if _endless_pill == null:
		return
	var director := _endless_director()
	_endless_pill.visible = director != null
	if director == null:
		return
	if GameManager.endless_grace_active:
		_endless_label.text = "ENDLESS  ·  Calm before the storm  %s" % _clock(director.grace_left())
	else:
		_endless_label.text = "ENDLESS  ·  Survived %s  ·  Wave %d" % [_clock(GameManager.endless_survived), GameManager.endless_wave]
	# Keep the possession banner clear of the pill.
	if _possess_banner != null:
		_possess_banner.position.y = 148


func _build_formation_label() -> void:
	_formation_label = Label.new()
	_formation_label.name = "FormationLabel"
	_formation_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_formation_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_formation_label.position = Vector2(-70, -140)
	_formation_label.add_theme_font_size_override("font_size", UIThemeTokens.FONT_SIZE_SMALL)
	_formation_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_GOLD)
	_formation_label.visible = false
	add_child(_formation_label)


## Brief formation-mode readout above the bottom bar (PlayerController, F key).
func show_formation_mode(mode: String) -> void:
	if _formation_label == null:
		return
	_formation_label.text = "Formation: %s" % mode.capitalize()
	_formation_label.visible = true
	_formation_label.modulate.a = 1.0
	_formation_label_timer = 2.0


func _build_toast_container() -> void:
	_toast_container = VBoxContainer.new()
	_toast_container.name = "ToastContainer"
	_toast_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_container.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_toast_container.grow_horizontal = Control.GROW_DIRECTION_END
	_toast_container.grow_vertical = Control.GROW_DIRECTION_END
	_toast_container.position = Vector2(16.0, 120.0)
	_toast_container.add_theme_constant_override("separation", 8)
	add_child(_toast_container)
	ResearchManager.research_completed.connect(_on_research_completed_toast)
	var grid: GridWorld = get_node_or_null("/root/Main/World/GridWorld")
	if grid != null and not grid.cave_opened.is_connected(_on_cave_opened_toast):
		grid.cave_opened.connect(_on_cave_opened_toast)


## Treasure caves: only the player's own breakthroughs are announced.
func _on_cave_opened_toast(cave: Dictionary, team: int) -> void:
	if team != GameManager.Team.PLAYER:
		return
	var gem: bool = cave.kind == GridCaves.Treasure.GEM
	show_toast("Gem vein found!" if gem else "Treasure cache found!", "CAVE DISCOVERED")
	AudioManager.play("coin", Vector2.INF, -2.0)


func _on_research_completed_toast(team: GameManager.Team, tech_id: String) -> void:
	# Only the player's own research warrants a toast.
	if team != GameManager.Team.PLAYER:
		return
	var tech: Dictionary = _Constants.RESEARCH_TECHS.get(tech_id, {})
	var tech_name: String = tech.get("name", tech_id.capitalize())
	if ResearchManager.get_max_level(tech_id) > 1:
		tech_name += " L%d" % ResearchManager.get_level(team, tech_id)
	show_toast(tech_name, "RESEARCH COMPLETE")


## Production/structure toast wiring. The two base buildings are static scene
## nodes (World precedes UI in tree order), so their unit_spawned signals are
## connected directly in _ready. Lanterns are placed at runtime at any point in
## the match, so they are caught via SceneTree.node_added — group membership
## would miss them because add_to_group runs in _ready, after node_added fires.
func _wire_production_toasts() -> void:
	for building in get_tree().get_nodes_in_group("buildings"):
		if not building.unit_spawned.is_connected(_on_unit_spawned_toast):
			building.unit_spawned.connect(_on_unit_spawned_toast)
	for lantern in get_tree().get_nodes_in_group("lanterns"):
		_wire_lantern_toast(lantern)
	get_tree().node_added.connect(_on_node_added_toast_wiring)


func _on_node_added_toast_wiring(node: Node) -> void:
	if node is Lantern:
		_wire_lantern_toast(node)
	elif node is LumberCamp and (node as LumberCamp).team == GameManager.Team.PLAYER:
		node.construction_complete.connect(func(_camp: LumberCamp) -> void:
			show_toast("Lumber camp ready. Send miners to its trees", "STRUCTURE"))
		node.destroyed.connect(func(camp: LumberCamp) -> void:
			if camp.hp <= 0:
				show_toast("Lumber camp lost. Its loggers have stopped", "TIMBER"))


func _wire_lantern_toast(lantern: Lantern) -> void:
	if not lantern.upgraded.is_connected(_on_lantern_upgraded_toast):
		lantern.upgraded.connect(_on_lantern_upgraded_toast.bind(lantern))


func _on_unit_spawned_toast(unit: Node2D) -> void:
	if unit.get("team") != GameManager.Team.PLAYER:
		return
	var data: UnitData = unit.get("data") as UnitData
	if data == null:
		return
	# Miners train in a constant trickle; toasting each one drowns the signal.
	if data.is_miner:
		return
	show_toast("%s ready" % data.unit_name, "TRAINING COMPLETE")


func _on_lantern_upgraded_toast(tier: int, lantern: Lantern) -> void:
	if lantern.team != GameManager.Team.PLAYER:
		return
	show_toast("Lantern upgraded to T%d" % tier, "STRUCTURE")


## Frosted card with a gold accent bar on the left edge.
func _make_toast_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = UIThemeTokens.COLOR_PANEL_BG
	style.border_color = UIThemeTokens.COLOR_TEXT_GOLD
	style.border_width_left = 3
	style.set_corner_radius_all(UIThemeTokens.RADIUS_BUTTON)
	style.content_margin_left = 12
	style.content_margin_top = 8
	style.content_margin_right = 14
	style.content_margin_bottom = 8
	style.shadow_color = Color(0, 0, 0, 0.4)
	style.shadow_size = 6
	style.shadow_offset = Vector2(0, 2)
	return style


## Stacks a transient toast in the top-left corner; it fades in, holds a few
## seconds, then fades out and frees itself. The oldest toast is dropped early
## when the stack is full. eyebrow is an optional small caption above the title.
func show_toast(title: String, eyebrow: String = "") -> void:
	if _toast_container == null:
		return
	while true:
		var live: Array[Node] = []
		for child in _toast_container.get_children():
			if not child.is_queued_for_deletion():
				live.append(child)
		if live.size() < _TOAST_MAX_VISIBLE:
			break
		live[0].queue_free()
	var toast := PanelContainer.new()
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast.add_theme_stylebox_override("panel", _make_toast_style())
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 1)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast.add_child(vbox)
	if eyebrow != "":
		var eyebrow_label := Label.new()
		eyebrow_label.text = eyebrow
		eyebrow_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		eyebrow_label.add_theme_font_size_override("font_size", UIThemeTokens.FONT_SIZE_SMALL)
		eyebrow_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_DIM)
		vbox.add_child(eyebrow_label)
	var title_label := Label.new()
	title_label.text = title
	title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_label.add_theme_font_size_override("font_size", UIThemeTokens.FONT_SIZE_BODY)
	title_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_GOLD)
	vbox.add_child(title_label)
	# Below the worker panel, however tall that is right now.
	var column: Control = _job_panel.get_parent() as Control if _job_panel != null else null
	if column != null:
		_toast_container.position.y = column.position.y + column.get_combined_minimum_size().y + 12.0
		# Below the tutorial tip too while one is up.
		var tips := get_node_or_null("TutorialHints") as Control
		if tips != null and tips.call("has_active_hint"):
			_toast_container.position.y = tips.position.y + float(tips.call("card_height")) + 12.0
	_toast_container.add_child(toast)
	toast.modulate.a = 0.0
	var tween := create_tween()
	tween.tween_property(toast, "modulate:a", 1.0, 0.25)
	tween.tween_interval(3.5)
	tween.tween_property(toast, "modulate:a", 0.0, 0.5)
	tween.tween_callback(toast.queue_free)


func _on_game_over(winner: GameManager.Team) -> void:
	# Let the slow-mo collapse play out before the panel fades in (real-time
	# delay, independent of the 0.3 time scale).
	await get_tree().create_timer(1.4, true, false, true).timeout
	_game_over_panel.visible = true
	_game_over_panel.modulate.a = 0.0
	var container: VBoxContainer = $GameOverPanel/MarginContainer/VBoxContainer
	var label: Label = $GameOverPanel/MarginContainer/VBoxContainer/ResultLabel
	UIThemeTokens.apply_display_font(label)
	label.add_theme_font_size_override("font_size", UIThemeTokens.FONT_SIZE_TITLE)
	var director := _endless_director()
	if director != null:
		label.text = "SURVIVED %s" % _clock(GameManager.endless_survived)
		label.modulate = UIThemeTokens.COLOR_TEXT_GOLD
		var record := Label.new()
		record.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		record.add_theme_font_size_override("font_size", 18)
		if director.new_best:
			record.text = "Wave %d reached  ·  NEW BEST!" % GameManager.endless_wave
			record.add_theme_color_override("font_color", UIThemeTokens.COLOR_VICTORY)
		else:
			record.text = "Wave %d reached  ·  Best %s" % [GameManager.endless_wave, _clock(director.previous_best)]
			record.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_PRIMARY)
		container.add_child(record)
		container.move_child(record, 1)
	elif GameManager.are_allied(winner, GameManager.Team.PLAYER):
		label.text = "VICTORY"
		label.modulate = UIThemeTokens.COLOR_VICTORY
	else:
		label.text = "DEFEAT"
		label.modulate = UIThemeTokens.COLOR_ENEMY

	var stats: Control = _build_game_over_stats()
	container.add_child(stats)
	container.move_child(stats, 1)
	# Coin/population graphs from the MatchStats timeline (needs at least the
	# t=0 baseline plus one more point to draw a line).
	var timeline: Array = MatchStats.last_summary.get("timeline", [])
	if timeline.size() >= 2:
		var graph := MatchGraph.new(timeline)
		container.add_child(graph)
		container.move_child(graph, 2)
	var fade: Tween = create_tween()
	fade.tween_property(_game_over_panel, "modulate:a", 1.0, 0.5)


## Post-match summary table for the game-over panel, built from MatchStats'
## finalized summary (written to user://match_logs/ on game over) so the panel
## and the JSON log always agree. Real container columns keep the numbers
## aligned under their headers — a space-padded plain-text table drifts
## because the default UI font is proportional, not monospace.
func _build_game_over_stats() -> Control:
	var summary: Dictionary = MatchStats.last_summary
	var total_seconds: int = int(summary.get("duration_sec", GameManager.match_time))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)

	var time := Label.new()
	time.text = "Time: %d:%02d" % [total_seconds / 60, total_seconds % 60]
	time.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	time.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_GOLD)
	box.add_child(time)

	var teams: Dictionary = summary.get("teams", {})
	if not teams.is_empty():
		var grid := GridContainer.new()
		grid.columns = 1 + teams.size()
		grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		grid.add_theme_constant_override("h_separation", 24)
		grid.add_theme_constant_override("v_separation", 3)
		_stat_cell(grid, "", HORIZONTAL_ALIGNMENT_LEFT, UIThemeTokens.COLOR_TEXT_DIM)
		_stat_cell(grid, "You", HORIZONTAL_ALIGNMENT_RIGHT, UIThemeTokens.COLOR_PLAYER)
		for rival in GameManager.teams:
			if rival != GameManager.Team.PLAYER:
				_stat_cell(grid, UIThemeTokens.rival_name(rival), HORIZONTAL_ALIGNMENT_RIGHT, UIThemeTokens.team_text_color(rival))
		for row: Array in [["Units trained", "units_trained"], ["Units lost", "units_lost"],
				["Coin mined", "coin_mined"], ["Damage dealt", "damage_dealt"]]:
			_stat_cell(grid, row[0], HORIZONTAL_ALIGNMENT_LEFT, UIThemeTokens.COLOR_TEXT_PRIMARY)
			for side in GameManager.teams:
				_stat_cell(grid, str(teams[GameManager.team_key(side)][row[1]]), HORIZONTAL_ALIGNMENT_RIGHT, UIThemeTokens.COLOR_TEXT_PRIMARY)
		box.add_child(grid)

	# Coaching hints: dim, small observations under the table (above the log line).
	var hints: Array[String] = CoachingHints.generate(summary)
	if not hints.is_empty():
		var spacer := Control.new()
		spacer.custom_minimum_size = Vector2(0, 4)
		box.add_child(spacer)
	for hint: String in hints:
		var hint_label := Label.new()
		hint_label.text = hint
		hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint_label.custom_minimum_size = Vector2(520, 0)
		hint_label.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_DIM)
		hint_label.add_theme_font_size_override("font_size", UIThemeTokens.FONT_SIZE_SMALL)
		box.add_child(hint_label)

	if MatchStats.last_log_path != "":
		var log := Label.new()
		log.text = "Match log: %s" % ProjectSettings.globalize_path(MatchStats.last_log_path)
		log.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		log.add_theme_color_override("font_color", UIThemeTokens.COLOR_TEXT_DIM)
		log.add_theme_font_size_override("font_size", UIThemeTokens.FONT_SIZE_SMALL)
		box.add_child(log)
	return box


func _stat_cell(grid: GridContainer, text: String, align: HorizontalAlignment, color: Color) -> void:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = align
	label.add_theme_color_override("font_color", color)
	grid.add_child(label)


func _play_again() -> void:
	if Net.in_match():
		Net.back_to_room()
		return
	# Return to the main menu so the player can pick difficulty/faction again.
	# Global state is reset, but difficulty and faction selections survive
	# (FactionManager keeps the ids; GameManager keeps the difficulty).
	# An unlocked (rolled) map seed is cleared so the next match generates a
	# fresh map; a user-pinned seed survives so the rematch replays it.
	if not GameManager.map_seed_locked:
		GameManager.map_seed = -1
	_quit_to_menu()
