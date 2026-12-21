## Themes the snow baked into imported structure textures (the keep's roof,
## tower caps). Non-default map themes give each textured body material a
## next_pass that re-reads the same albedo texture and paints only its
## near-white, unsaturated texels (snow) in the theme's ground-cover tone —
## ash in the Barrens, old grassy snow on the Tundra. The base material is
## untouched, so construction alpha, fog dimming and damage darkening still
## work; StructureProxy3D forwards its tint through set_tint().
class_name ThemeSnowOverlay3D
extends RefCounted

const _SHADER_CODE := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform vec4 cover : source_color = vec4(1.0);
uniform vec4 tint = vec4(1.0);
uniform vec3 uv_scale = vec3(1.0);
uniform vec3 uv_offset = vec3(0.0);

void fragment() {
	vec3 t = texture(albedo_tex, UV * uv_scale.xy + uv_offset.xy).rgb;
	float lo = min(t.r, min(t.g, t.b));
	float hi = max(t.r, max(t.g, t.b));
	float sat = (hi - lo) / max(hi, 0.0001);
	// Linear-space snow: bright and nearly grey-white.
	float snow = smoothstep(0.36, 0.58, lo) * (1.0 - smoothstep(0.1, 0.24, sat));
	float shade = dot(t, vec3(0.3, 0.59, 0.11));
	ALBEDO = cover.rgb * tint.rgb * (0.7 + 0.45 * shade);
	ROUGHNESS = 0.95;
	ALPHA = snow * tint.a;
}
"""

static var _shader: Shader


## Adds the overlay to mat when the current theme recolors ground cover and
## the material carries an albedo texture. Returns true when attached.
static func attach(mat: StandardMaterial3D) -> bool:
	if MapTheme3D.current == MapTheme3D.DEFAULT_ID or mat.albedo_texture == null:
		return false
	if _shader == null:
		_shader = Shader.new()
		_shader.code = _SHADER_CODE
	var overlay := ShaderMaterial.new()
	overlay.shader = _shader
	overlay.set_shader_parameter("albedo_tex", mat.albedo_texture)
	overlay.set_shader_parameter("cover", MapTheme3D.cover(Color.WHITE))
	overlay.set_shader_parameter("uv_scale", mat.uv1_scale)
	overlay.set_shader_parameter("uv_offset", mat.uv1_offset)
	overlay.set_shader_parameter("tint", mat.albedo_color)
	mat.next_pass = overlay
	return true


## Mirrors the body tint (fog memory, damage, construction alpha) onto the
## overlay so the recolored snow fades and dims with the rest of the model.
static func set_tint(mat: StandardMaterial3D, tint: Color) -> void:
	var overlay := mat.next_pass as ShaderMaterial
	if overlay != null:
		overlay.set_shader_parameter("tint", tint)
