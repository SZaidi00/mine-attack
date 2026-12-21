class_name StormOverlay
extends CanvasLayer
## Screen-space weather read (Frostpunk-style): frost/whiteout creeping in from
## the screen edges, a faint cold haze, and wind streaks sweeping the same
## direction as the 3D snow particles. Eases in during the warning, peaks while
## the storm rages, and fades over its last seconds. Surface view only.
##
## The same layers serve volcano eruptions with an ash palette: a light soot
## vignette, a faint warm glow from the top (the volcano side), and ash streaks
## falling down the screen. The eruption itself is told in the 3D world
## (fireball meteors, explosions, molten scars, the hot lighting grade). A volcano beats a snowstorm if both are somehow live.
##
## Purely presentational: sits under the HUD, ignores input, and reads
## WeatherManager. Reduced motion freezes the streak scroll; reduced flash
## removes the gust pulsing.

const FADE_OUT_SECONDS: float = 3.0
const WARNING_PEAK: float = 0.3
## Ease rate (1/s) for the displayed intensity chasing its target.
const EASE_RATE: float = 1.6

const _SHADER_CODE: String = """
shader_type canvas_item;
uniform float intensity : hint_range(0.0, 1.0) = 0.0;
uniform float scroll = 0.0;
uniform float gust : hint_range(0.0, 1.0) = 0.0;
uniform vec3 tint = vec3(0.86, 0.94, 1.0);
uniform vec3 glow_color = vec3(1.0, 0.45, 0.12);
uniform float glow : hint_range(0.0, 1.0) = 0.0;
uniform float vertical : hint_range(0.0, 1.0) = 0.0;
// Volcano mode keeps the edges light (the eruption is told in the world, not
// by a frame) and lets the warm glow come from the top, where the volcano is.
uniform float edge_strength : hint_range(0.0, 1.0) = 1.0;
uniform float glow_from_top : hint_range(0.0, 1.0) = 0.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void fragment() {
	vec2 uv = UV;
	vec2 p = uv - vec2(0.5);
	p.x *= 1.1;
	float d = length(p);
	float edge = smoothstep(0.28, 0.75, d);
	// Ragged frost line: break the edge up with low-frequency noise.
	float rag = vnoise(uv * 7.0 + vec2(scroll * 0.05, 0.0));
	edge = clamp(edge + (rag - 0.5) * 0.35 * smoothstep(0.2, 0.6, d), 0.0, 1.0);
	// Wind streaks: noise stretched along x, scrolling toward +x.
	vec2 sp = vec2(uv.x * 3.0 - scroll, uv.y * 70.0);
	if (vertical > 0.5) {
		sp = vec2(uv.x * 60.0, uv.y * 3.0 - scroll * 0.8);
	}
	float s = vnoise(sp) * vnoise(sp * vec2(0.5, 1.7) + 4.0);
	float streak = smoothstep(0.36, 0.62, s);
	float g = 1.0 + gust * 0.25;
	float a = intensity * (edge * 0.80 * edge_strength + 0.07 * edge_strength + streak * 0.11) * g;
	// Eruption glow: warm light from the volcano side (top), soft and low.
	float horizon = mix(smoothstep(0.55, 1.0, uv.y), smoothstep(0.42, 0.0, uv.y), glow_from_top);
	vec3 col = mix(tint, glow_color, glow * horizon);
	a += glow * intensity * horizon * 0.16;
	COLOR = vec4(col, clamp(a, 0.0, 0.92));
}
"""

var _rect: ColorRect
var _material: ShaderMaterial
const _STORM_TINT := Vector3(0.86, 0.94, 1.0)
const _ASH_TINT := Vector3(0.10, 0.045, 0.04)

var _intensity: float = 0.0
var _warning_total: float = 0.0
var _volcano_mode: bool = false
var _scroll: float = 0.0
var _clock: float = 0.0
var _underground: bool = false


func _ready() -> void:
	layer = 0
	_rect = ColorRect.new()
	_rect.name = "StormRect"
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	var shader := Shader.new()
	shader.code = _SHADER_CODE
	_material = ShaderMaterial.new()
	_material.shader = shader
	_rect.material = _material
	_rect.visible = false
	add_child(_rect)


## Target intensity (0..1) for a weather state. Pure for tests.
## warning_left/warning_total: seconds left / total of the pre-storm warning
## (0 when none); storm_left: seconds of storm remaining (0 when none).
static func target_for(warning_left: float, warning_total: float, storm_left: float) -> float:
	if storm_left > 0.0:
		return clampf(storm_left / FADE_OUT_SECONDS, 0.0, 1.0)
	if warning_left > 0.0 and warning_total > 0.0:
		var progress: float = 1.0 - clampf(warning_left / warning_total, 0.0, 1.0)
		return WARNING_PEAK * progress
	return 0.0


func set_underground_view(underground: bool) -> void:
	_underground = underground


func get_intensity() -> float:
	return _intensity


## True when the volcano (not the snowstorm) owns the screen: an eruption
## warning or an active eruption. Pure for tests.
static func volcano_owns_screen(volcano_warning_left: float, volcano_left: float) -> bool:
	return volcano_warning_left > 0.0 or volcano_left > 0.0


func is_volcano_mode() -> bool:
	return _volcano_mode


func _process(delta: float) -> void:
	var vw: float = WeatherManager.get_volcano_warning_remaining()
	var va: float = WeatherManager.get_volcano_remaining()
	var volcano: bool = volcano_owns_screen(vw, va)
	var warning_left: float = vw if volcano else WeatherManager.get_snowstorm_warning_remaining()
	var active_left: float = va if volcano else WeatherManager.get_snowstorm_remaining()
	if volcano != _volcano_mode:
		_volcano_mode = volcano
		_warning_total = 0.0
	if warning_left > _warning_total:
		_warning_total = warning_left
	elif warning_left <= 0.0:
		_warning_total = 0.0
	var target: float = target_for(warning_left, _warning_total, active_left)
	if _underground:
		target = 0.0
	_intensity = move_toward(_intensity, target, EASE_RATE * delta)
	_rect.visible = _intensity > 0.002
	if not _rect.visible:
		return
	var reduced_motion: bool = SettingsManager.get_reduced_motion()
	var reduced_flash: bool = SettingsManager.get_reduced_flash()
	_clock += delta
	if not reduced_motion:
		_scroll += delta * 0.9
	var gust: float = 0.0
	if not reduced_flash and not reduced_motion:
		gust = clampf(0.5 + 0.5 * sin(_clock * 1.9) + 0.25 * sin(_clock * 0.63), 0.0, 1.0)
	_material.set_shader_parameter("intensity", _intensity)
	_material.set_shader_parameter("scroll", _scroll)
	_material.set_shader_parameter("gust", gust)
	var tint: Vector3 = _ASH_TINT if _volcano_mode else _STORM_TINT
	_material.set_shader_parameter("tint", tint)
	_material.set_shader_parameter("glow", 1.0 if _volcano_mode else 0.0)
	_material.set_shader_parameter("edge_strength", 0.38 if _volcano_mode else 1.0)
	_material.set_shader_parameter("glow_from_top", 1.0 if _volcano_mode else 0.0)
	_material.set_shader_parameter("vertical", 1.0 if _volcano_mode else 0.0)
