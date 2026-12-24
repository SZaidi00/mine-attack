extends Node

## Display settings: user-selectable window resolution (desktop only).
## The stretch setup (canvas_items/expand + stretch/scale 1.333333) keeps the
## logical layout at 1920x1080 for any 16:9 window size, so switching
## resolution only changes render sharpness, never the UI layout.
## Also persists the SFX bus volume (all platforms) in the same config file.
## Accessibility/gameplay preferences (UI scale, colorblind mode, reduced
## motion/flash, tutorial hints) live in the [access] and [tutorial] sections.

## Emitted after any preference changes, with the setting's key, so live
## UI (HUD scale, camera shake, palettes) can react without polling.
signal setting_changed(what: StringName)

const CONFIG_PATH := "user://settings.cfg"

## 16:9 options, smallest to largest. 2560x1440 is the project default.
const RESOLUTIONS: Array[Vector2i] = [
	Vector2i(1280, 720),
	Vector2i(1600, 900),
	Vector2i(1920, 1080),
	Vector2i(2560, 1440),
	Vector2i(3840, 2160),
]


## Frame cap on phones/tablets: 120 Hz panels would otherwise render twice
## as many frames as the game needs, running the GPU hot and throttling.
const MOBILE_MAX_FPS := 60
## Frame cap while the window is in the background on desktop (another app
## focused): the match keeps simulating, but a laptop (a fanless MacBook Air
## especially) stops spending full GPU power on frames nobody watches.
const BACKGROUND_MAX_FPS := 30
## Off for capture/bench runs, which pin frame timing themselves.
var background_frame_cap := true


func _ready() -> void:
	# Saved hotkey bindings apply before anything else reads the InputMap.
	apply_saved_bindings()
	if PlatformInfo.is_mobile():
		Engine.max_fps = MOBILE_MAX_FPS
	# Audio applies everywhere (web included); AudioManager loads first, so the
	# SFX bus already exists by the time we run.
	_apply_sfx_volume(_load_sfx_volume())
	if not is_supported():
		return
	var available := get_available_resolutions()
	var saved := _load_saved()
	if saved in available:
		_apply(saved)
	elif not available.is_empty() and get_window().size > available[-1]:
		# First boot (or a smaller screen than last time): shrink the project
		# default to the biggest resolution the current screen can hold.
		_apply(available[-1])


## The frame cap while the game has focus: 0 (uncapped, vsync paces it)
## on desktop, MOBILE_MAX_FPS on phones/tablets.
static func foreground_max_fps() -> int:
	return MOBILE_MAX_FPS if PlatformInfo.is_mobile() else 0


func _notification(what: int) -> void:
	if OS.has_feature("web") or PlatformInfo.is_mobile() or not background_frame_cap:
		return
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		Engine.max_fps = BACKGROUND_MAX_FPS
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		Engine.max_fps = foreground_max_fps()



## Window resolution switching only works on desktop; the web canvas is
## full-bleed and follows the browser window, and phones/tablets always run
## fullscreen at the device resolution.
func is_supported() -> bool:
	return not OS.has_feature("web") and not PlatformInfo.is_mobile()


## Resolutions that fit the current screen's usable rect (so the dock /
## taskbar stay clear). Headless reports a zero screen — return everything.
func get_available_resolutions() -> Array[Vector2i]:
	var screen: Vector2i = DisplayServer.screen_get_usable_rect().size
	if screen == Vector2i.ZERO:
		return RESOLUTIONS.duplicate()
	var result: Array[Vector2i] = []
	for res in RESOLUTIONS:
		if res.x <= screen.x and res.y <= screen.y:
			result.append(res)
	if result.is_empty():
		result.append(RESOLUTIONS[0])
	return result


func get_resolution() -> Vector2i:
	return get_window().size


func set_resolution(size: Vector2i) -> void:
	if not is_supported():
		return
	_apply(size)
	_save(size)


func _apply(size: Vector2i) -> void:
	var win := get_window()
	win.size = size
	win.move_to_center()


func _load_saved() -> Vector2i:
	var cfg := _config()
	if not _config_loaded:
		return Vector2i.ZERO
	return cfg.get_value("display", "resolution", Vector2i.ZERO)


func _save(size: Vector2i) -> void:
	var cfg := _config()  # Cached: preserves every other stored setting.
	cfg.set_value("display", "resolution", size)
	cfg.save(CONFIG_PATH)
	_config_loaded = true


# ---------- Audio ----------

## Linear SFX volume, 0.0 (muted) to 1.0 (full).
func get_sfx_volume() -> float:
	return _load_sfx_volume()


func set_sfx_volume(volume: float) -> void:
	volume = clampf(volume, 0.0, 1.0)
	_apply_sfx_volume(volume)
	var cfg := _config()  # Cached: preserves every other stored setting.
	cfg.set_value("audio", "sfx_volume", volume)
	cfg.save(CONFIG_PATH)
	_config_loaded = true


func _apply_sfx_volume(volume: float) -> void:
	var bus := AudioServer.get_bus_index("SFX")
	if bus == -1:
		return
	AudioServer.set_bus_mute(bus, volume <= 0.0)
	AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(volume, 0.0001)))


func _load_sfx_volume() -> float:
	var cfg := _config()
	if not _config_loaded:
		return 1.0
	return clampf(cfg.get_value("audio", "sfx_volume", 1.0), 0.0, 1.0)


# ---------- Graphics quality ----------

## Settings-panel override for the 3D presentation presets: "auto" (platform
## detect: web -> Standard, desktop -> Fancy) or a preset name. The 3D shell
## reads this at startup and reacts live via the setting_changed signal;
## non-3D scenes (standalone 2D, tests) ignore it.
const GRAPHICS_QUALITY_VALUES: Array[String] = ["auto", "potato", "standard", "fancy"]


func get_graphics_quality() -> String:
	var value := str(_load_value("video", "graphics_quality", "auto"))
	return value if value in GRAPHICS_QUALITY_VALUES else "auto"


func set_graphics_quality(value: String) -> void:
	if value not in GRAPHICS_QUALITY_VALUES:
		value = "auto"
	_save_value("video", "graphics_quality", value)
	setting_changed.emit(&"graphics_quality")


# ---------- Play mode ----------

## Main-menu Play target: "3d" (default) enters the main_3d shell, which mounts
## the untouched main.tscn sim; "2d" loads main.tscn directly (the legacy 2D
## presentation). Takes effect on the next Play.
const PLAY_MODE_VALUES: Array[String] = ["3d", "2d"]


func get_play_mode() -> String:
	var value := str(_load_value("video", "play_mode", "3d"))
	return value if value in PLAY_MODE_VALUES else "3d"


func set_play_mode(value: String) -> void:
	if value not in PLAY_MODE_VALUES:
		value = "3d"
	_save_value("video", "play_mode", value)
	setting_changed.emit(&"play_mode")


## Cosmetic 3D map theme pick ("random" or a MapTheme3D id). Purely visual.
func get_map_theme() -> String:
	var value := str(_load_value("video", "map_theme", MapTheme3D.RANDOM_ID))
	return value if value == MapTheme3D.RANDOM_ID or MapTheme3D.THEMES.has(value) else MapTheme3D.RANDOM_ID


func set_map_theme(value: String) -> void:
	if value != MapTheme3D.RANDOM_ID and not MapTheme3D.THEMES.has(value):
		value = MapTheme3D.RANDOM_ID
	_save_value("video", "map_theme", value)
	setting_changed.emit(&"map_theme")


# ---------- Touch controls ----------

const TOUCH_CONTROLS_VALUES: Array[String] = ["auto", "on", "off"]


## Touch scheme (tap/drag/pinch, on-screen action bar): "auto" turns it on for
## phones/tablets and touchscreen browsers; "on"/"off" force it. Read through
## PlatformInfo.touch_controls_enabled().
func get_touch_controls() -> String:
	var value := str(_load_value("controls", "touch_controls", "auto"))
	return value if value in TOUCH_CONTROLS_VALUES else "auto"


func set_touch_controls(value: String) -> void:
	if value not in TOUCH_CONTROLS_VALUES:
		value = "auto"
	_save_value("controls", "touch_controls", value)
	setting_changed.emit(&"touch_controls")


# ---------- Accessibility / gameplay preferences ----------

## HUD scale, 0.75 (smallest) to 1.5 (largest). 1.0 leaves the 1920x1080
## logical layout untouched; phones/tablets default larger for thumbs.
func get_ui_scale() -> float:
	return _load_value("access", "ui_scale", PlatformInfo.default_ui_scale())


func set_ui_scale(scale: float) -> void:
	scale = clampf(scale, 0.75, 1.5)
	_save_value("access", "ui_scale", scale)
	setting_changed.emit(&"ui_scale")


## Colorblind mode: swaps hue-only semantic colors (enemy red, lava/ore) for
## a redundant palette + shape cues.
func get_colorblind() -> bool:
	return _load_value("access", "colorblind", false)


func set_colorblind(enabled: bool) -> void:
	_save_value("access", "colorblind", enabled)
	setting_changed.emit(&"colorblind")


## Reduced motion: disables camera shake from combat and terrain events.
func get_reduced_motion() -> bool:
	return _load_value("access", "reduced_motion", false)


func set_reduced_motion(enabled: bool) -> void:
	_save_value("access", "reduced_motion", enabled)
	setting_changed.emit(&"reduced_motion")


## Reduced flash: keeps warning banners static instead of pulsing.
func get_reduced_flash() -> bool:
	return _load_value("access", "reduced_flash", false)


func set_reduced_flash(enabled: bool) -> void:
	_save_value("access", "reduced_flash", enabled)
	setting_changed.emit(&"reduced_flash")


## First-person mouse sensitivity (1 = default).
func get_look_sensitivity() -> float:
	return clampf(float(_load_value("control", "look_sensitivity", 1.0)), 0.2, 3.0)


## First-person mouse look (the - and = keys in that mode).
func set_look_sensitivity(value: float) -> void:
	_save_value("control", "look_sensitivity", clampf(value, 0.2, 3.0))
	setting_changed.emit(&"look_sensitivity")


## Whether first-match tutorial hints may show at all.
func get_show_tutorial() -> bool:
	return _load_value("tutorial", "show", true)


func set_show_tutorial(enabled: bool) -> void:
	_save_value("tutorial", "show", enabled)
	setting_changed.emit(&"show_tutorial")


## Hint ids the player has already dismissed (never shown again).
func get_tutorial_seen() -> Array[String]:
	var raw: Array = _load_value("tutorial", "seen", [])
	var seen: Array[String] = []
	for id in raw:
		seen.append(str(id))
	return seen


func mark_tutorial_seen(id: String) -> void:
	var seen := get_tutorial_seen()
	if id in seen:
		return
	seen.append(id)
	_save_value("tutorial", "seen", seen)
	setting_changed.emit(&"tutorial_seen")


func reset_tutorial_seen() -> void:
	_save_value("tutorial", "seen", [])
	setting_changed.emit(&"tutorial_seen")


# ---------- Key bindings ----------

## Current binding for a remappable action: {keycode, ctrl, alt, shift}.
## Falls back to the first key event registered in the InputMap when nothing
## is stored. Mouse-button actions (lmb/rmb) are not remappable and return {}.
func get_key_binding(action: String) -> Dictionary:
	var stored: Variant = _load_value("input", action, {})
	if stored is Dictionary and not (stored as Dictionary).is_empty():
		return stored
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			var key := event as InputEventKey
			return {
				"keycode": key.keycode,
				"ctrl": key.ctrl_pressed,
				"alt": key.alt_pressed,
				"shift": key.shift_pressed,
			}
	return {}


## Persist a binding and apply it to the InputMap immediately.
func set_key_binding(action: String, keycode: int, ctrl: bool, alt: bool, shift: bool) -> void:
	var binding := {"keycode": keycode, "ctrl": ctrl, "alt": alt, "shift": shift}
	_save_value("input", action, binding)
	_apply_key_binding(action, binding)
	setting_changed.emit(StringName(action))


## Re-apply every stored binding (called in _ready, before gameplay systems
## read the InputMap; InputMap edits also work on the web export).
func apply_saved_bindings() -> void:
	var cfg := _config()
	if not _config_loaded:
		return
	if not cfg.has_section("input"):
		return
	for action in cfg.get_section_keys("input"):
		var binding: Dictionary = cfg.get_value("input", action, {})
		if binding.is_empty():
			continue
		_apply_key_binding(action, binding)


## Replace only the KEY events of an action; mouse buttons are untouched.
func _apply_key_binding(action: String, binding: Dictionary) -> void:
	if not InputMap.has_action(action):
		return
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			InputMap.action_erase_event(action, event)
	var key := InputEventKey.new()
	key.keycode = int(binding.get("keycode", 0))
	key.ctrl_pressed = bool(binding.get("ctrl", false))
	key.alt_pressed = bool(binding.get("alt", false))
	key.shift_pressed = bool(binding.get("shift", false))
	InputMap.action_add_event(action, key)


# ─── Endless mode records ───

## Best endless survival time (seconds past the grace period) for a
## difficulty key (str(GameManager.Difficulty)); 0 when never played.
func get_endless_best(difficulty_key: String) -> float:
	return float(_load_value("endless", "best_" + difficulty_key, 0.0))


func get_endless_best_wave(difficulty_key: String) -> int:
	return int(_load_value("endless", "wave_" + difficulty_key, 0))


func set_endless_best(difficulty_key: String, seconds: float, wave: int) -> void:
	_save_value("endless", "best_" + difficulty_key, seconds)
	_save_value("endless", "wave_" + difficulty_key, wave)


## Perf pass: settings used to be re-read from disk on every getter call —
## and some getters run per frame / per input event (touch-mode checks in
## edge pan, the touch bar, PlayerController input). The file is parsed once
## and kept in memory; every setter writes through to disk. Anything that
## edits CONFIG_PATH behind SettingsManager's back must call reload_from_disk().
var _cfg: ConfigFile = null
var _config_loaded := false


func _config() -> ConfigFile:
	if _cfg == null:
		_cfg = ConfigFile.new()
		_config_loaded = _cfg.load(CONFIG_PATH) == OK
	return _cfg


## Drop the in-memory copy so the next read re-parses CONFIG_PATH.
func reload_from_disk() -> void:
	_cfg = null
	_config_loaded = false


func _load_value(section: String, key: String, default: Variant) -> Variant:
	var cfg := _config()
	if not _config_loaded:
		return default
	return cfg.get_value(section, key, default)


func _save_value(section: String, key: String, value: Variant) -> void:
	var cfg := _config()  # Cached: preserves every other stored setting.
	cfg.set_value(section, key, value)
	cfg.save(CONFIG_PATH)
	_config_loaded = true
