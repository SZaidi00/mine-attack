shader_type spatial;
render_mode cull_back;

uniform sampler2D palette_texture : source_color, filter_nearest, repeat_disable;
uniform vec4 team_color : source_color = vec4(1.0);
uniform vec4 accent_color : source_color = vec4(1.0);
uniform vec4 team_region_a = vec4(0.0);
uniform vec4 team_region_b = vec4(0.0);
uniform vec4 accent_region = vec4(0.0);
// Tiles that give off light by themselves (generated units): lamps, magic in the
// faction accent, eyes. Zero = none.
uniform vec4 lamp_region = vec4(0.0);
uniform vec4 magic_region = vec4(0.0);
uniform vec4 eyes_region = vec4(0.0);
uniform vec4 lamp_color : source_color = vec4(1.0);
uniform vec4 eyes_color : source_color = vec4(1.0);
uniform vec4 tint_color : source_color = vec4(1.0);
uniform float tint_weight = 0.0;
// Polish pass: mesh-local -> model-instance transform plus the model's
// feet/height in instance space (UnitModelLoader fills these), so every
// surface of the rig shares one ground-contact gradient.
uniform mat4 to_instance = mat4(1.0);
uniform float foot_y = 0.0;
uniform float body_height = 0.0;
// Team-colored fresnel so friend/foe read at RTS distance without bloom.
uniform float team_rim = 0.22;

varying float v_height;

bool in_region(vec2 uv, vec4 region) {
	return region.z > region.x && region.w > region.y
		&& uv.x >= region.x && uv.x <= region.z
		&& uv.y >= region.y && uv.y <= region.w;
}

void vertex() {
	float y = (to_instance * vec4(VERTEX, 1.0)).y;
	v_height = body_height > 0.0 ? clamp((y - foot_y) / body_height, 0.0, 1.0) : 1.0;
}

void fragment() {
	vec3 painted = texture(palette_texture, UV).rgb;
	float shade = clamp(max(painted.r, max(painted.g, painted.b)), 0.25, 1.0);
	vec3 color = painted;
	bool team_px = in_region(UV, team_region_a) || in_region(UV, team_region_b);
	bool accent_px = !team_px && in_region(UV, accent_region);
	if (team_px) {
		color = team_color.rgb * shade;
	} else if (accent_px) {
		color = accent_color.rgb * shade;
	}
	// Ground-contact occlusion: boots and hems darken toward the snow, the
	// head and shoulders keep full value (reads as grounded, not pasted on).
	float ao = mix(0.62, 1.0, smoothstep(0.0, 0.32, v_height));
	// Gentle top-light lift on the upper body so helmets/hats pop.
	ao *= mix(1.0, 1.08, smoothstep(0.7, 1.0, v_height));
	color *= ao;
	ALBEDO = mix(color, tint_color.rgb, tint_weight);
	METALLIC = 0.0;
	// Accent trims (buckles, gems, blade edges) get a soft sheen; cloth and
	// skin stay matte.
	ROUGHNESS = accent_px ? 0.55 : 0.88;
	SPECULAR = accent_px ? 0.6 : 0.35;
	RIM = 0.35;
	RIM_TINT = 0.5;
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	EMISSION = team_color.rgb * fres * team_rim * (1.0 - tint_weight);
	vec3 glow = vec3(0.0);
	if (in_region(UV, lamp_region)) {
		glow = lamp_color.rgb * 1.8;
	} else if (in_region(UV, magic_region)) {
		glow = accent_color.rgb * 1.6;
	} else if (in_region(UV, eyes_region)) {
		glow = eyes_color.rgb * 1.4;
	}
	EMISSION += mix(glow, tint_color.rgb * dot(glow, vec3(0.33)), tint_weight);
}
