class_name PlatformInfo
extends RefCounted
## Platform queries shared by input, UI and rendering: whether the game runs
## on a phone/tablet (native Android/iOS export or a mobile browser), whether
## the touch control scheme is on, and the mobile-friendly defaults that
## follow from it. Everything here is static and side-effect free.

## Default UI scale on phones/tablets: the logical 1920x1080 canvas squeezed
## onto a ~6" screen makes desktop-sized buttons too small for a thumb. The
## HUD still caps the scale so its bars fit the window.
const MOBILE_UI_SCALE := 1.35

## Test/override hook: -1 = detect, 0 = force off, 1 = force on.
static var touch_override: int = -1
## Test hook: pretend to run on a mobile platform.
static var mobile_override: int = -1


## Native Android/iOS export, or a browser on a phone/tablet.
static func is_mobile() -> bool:
	if mobile_override >= 0:
		return mobile_override == 1
	return OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")


## GPU/fill-rate constrained targets (web and mobile) share the cheaper
## render defaults: no MSAA, smaller particle budgets, scaled 3D resolution.
static func is_low_power() -> bool:
	return is_mobile() or OS.has_feature("web")


## Whether the touch scheme drives the camera and commands. The persisted
## "touch_controls" setting is "auto" (on for mobile, or any touchscreen
## browser), "on" (e.g. a touchscreen laptop) or "off".
static func touch_controls_enabled() -> bool:
	if touch_override >= 0:
		return touch_override == 1
	# Looked up at runtime (not by the autoload identifier) so this static
	# helper also compiles in tool scripts and the capture harness.
	var tree := Engine.get_main_loop() as SceneTree
	var settings: Node = tree.root.get_node_or_null("SettingsManager") if tree != null else null
	var mode: String = str(settings.call("get_touch_controls")) if settings != null else "auto"
	match mode:
		"on":
			return true
		"off":
			return false
	return is_mobile() or (OS.has_feature("web") and DisplayServer.is_touchscreen_available())


static func default_ui_scale() -> float:
	return MOBILE_UI_SCALE if is_mobile() else 1.0


## Screen-edge insets (notches, rounded corners, the home indicator) in the
## viewport's logical coordinates: x = left, y = top, z = right, w = bottom.
## Zero on desktop, where the safe area is the whole screen.
static func safe_area_insets(viewport: Viewport) -> Vector4:
	if not is_mobile() or viewport == null:
		return Vector4.ZERO
	var win: Vector2i = DisplayServer.window_get_size()
	var safe: Rect2i = DisplayServer.get_display_safe_area()
	if win.x <= 0 or win.y <= 0 or safe.size.x <= 0 or safe.size.y <= 0:
		return Vector4.ZERO
	var logical: Vector2 = viewport.get_visible_rect().size
	var k := Vector2(logical.x / win.x, logical.y / win.y)
	return Vector4(
		maxf(0.0, safe.position.x) * k.x,
		maxf(0.0, safe.position.y) * k.y,
		maxf(0.0, win.x - safe.end.x) * k.x,
		maxf(0.0, win.y - safe.end.y) * k.y)
