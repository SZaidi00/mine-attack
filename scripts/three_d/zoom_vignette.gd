class_name ZoomVignette
extends CanvasLayer
## Screen-edge darkening that fades in as the camera dollies out, so a far zoom
## reads as "map view" (They Are Billions does the same). Purely presentational:
## sits below the HUD layer and never takes input.

const MAX_ALPHA: float = 0.55
## Dolly range over which the vignette ramps from 0 to full strength.
const RAMP_START: float = 9.0
const RAMP_END: float = 16.0

const _SHADER_CODE: String = """
shader_type canvas_item;
uniform float strength : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	vec2 p = UV - vec2(0.5);
	p.x *= 1.15;
	float d = length(p);
	float v = smoothstep(0.32, 0.78, d);
	COLOR = vec4(0.02, 0.03, 0.05, v * strength);
}
"""

var _rect: ColorRect
var _material: ShaderMaterial
var _strength: float = 0.0


func _ready() -> void:
	layer = 0
	_rect = ColorRect.new()
	_rect.name = "VignetteRect"
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	var shader := Shader.new()
	shader.code = _SHADER_CODE
	_material = ShaderMaterial.new()
	_material.shader = shader
	_rect.material = _material
	add_child(_rect)
	_apply()


## Vignette strength (0..1) for a camera dolly distance.
static func strength_for_dolly(dolly: float) -> float:
	return clampf(inverse_lerp(RAMP_START, RAMP_END, dolly), 0.0, 1.0)


func set_dolly(dolly: float) -> void:
	_strength = strength_for_dolly(dolly) * MAX_ALPHA
	_apply()


func get_strength() -> float:
	return _strength


func _apply() -> void:
	if _material != null:
		_material.set_shader_parameter("strength", _strength)
