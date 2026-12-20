class_name StormOverlay
extends CanvasLayer
## Screen-space snowstorm read (Frostpunk-style): frost/whiteout creeping in from
## the screen edges, a faint cold haze, and wind streaks sweeping the same
## direction as the 3D snow particles. Eases in during the warning, peaks while
## the storm rages, and fades over its last seconds. Surface view only.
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
	float s = vnoise(sp) * vnoise(sp * vec2(0.5, 1.7) + 4.0);
	float streak = smoothstep(0.36, 0.62, s);
	float g = 1.0 + gust * 0.25;
	float a = intensity * (edge * 0.80 + 0.07 + streak * 0.11) * g;
	COLOR = vec4(tint, clamp(a, 0.0, 0.92));
}
"""

var _rect: ColorRect
var _material: ShaderMaterial
var _intensity: float = 0.0
var _warning_total: float = 0.0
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


func _process(delta: float) -> void:
	var warning_left: float = WeatherManager.get_snowstorm_warning_remaining()
	if warning_left > _warning_total:
		_warning_total = warning_left
	elif warning_left <= 0.0:
		_warning_total = 0.0
	var target: float = target_for(warning_left, _warning_total, WeatherManager.get_snowstorm_remaining())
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
