class_name LanternModel3D
extends RefCounted
## Procedural caged lamp for StructureProxy3D (underground lanterns on every
## preset, surface lanterns on Potato) and the mine portal's lamp post.
##
## The old recipe was a bare 0.15 emissive cube at energy 1.4: bloom blew it
## out to a flat white tile, and underground its 0.6 post towered over the
## 0.22 rock blocks. This one is a small iron cage (cap, base plate, corner
## bars) around a warm glass core, plus an additive halo sprite that carries
## the glow instead of raw emission. Underground lamps hang from a short
## timber stake that stays under the rock tops.

const GLASS_SIZE := Vector3(0.055, 0.07, 0.055)
const HALO_SIZE := 0.26
const IRON := Color(0.16, 0.15, 0.14)

const _HALO_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec4 glow_color : source_color = vec4(1.0, 0.7, 0.35, 1.0);
uniform float strength = 0.55;
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1],
		INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
	float d = length(UV - vec2(0.5)) * 2.0;
	float a = pow(clamp(1.0 - d, 0.0, 1.0), 2.2) * strength;
	ALBEDO = glow_color.rgb * a;
	ALPHA = a;
}
"""

static var _halo_shader: Shader


## Post height and head center for a lantern kind, in proxy-local units.
static func head_position(underground: bool) -> Vector3:
	return Vector3(0.1, 0.2, 0.0) if underground else Vector3(0.13, 0.52, 0.0)


## Builds the post, arm and cage into proxy p and returns the glass "Head"
## (a direct child of p, the material-swap target for construction state).
static func build(p: Node3D, underground: bool) -> MeshInstance3D:
	var wood: Color = ArtStyle3D.PALETTE.wood_dark
	var head_at := head_position(underground)
	var post_h: float = head_at.y + 0.08
	var post_r: float = 0.028 if underground else 0.03
	p._add_body(ArtStyle3D.make_cylinder(post_r, post_h, wood, 5, Vector3(0.0, post_h * 0.5, 0.0)), wood)
	if underground:
		# Splayed foot block: the stake is wedged into the tunnel floor.
		p._add_body(ArtStyle3D.make_box(Vector3(0.09, 0.03, 0.09), wood.darkened(0.2),
			Vector3(0.0, 0.015, 0.0)), wood)
	# Arm out to the hook, then the cage hangs under it.
	p._add_body(ArtStyle3D.make_box(Vector3(head_at.x + 0.03, 0.022, 0.022), wood,
		Vector3(head_at.x * 0.5, head_at.y + 0.06, 0.0)), wood)
	build_cage(p, head_at)
	var head := ArtStyle3D.make_box(GLASS_SIZE, Color.WHITE, head_at)
	head.name = "Head"
	p.add_child(head)
	return head


## Iron cage (cap, plate, four corner bars) centered on at.
static func build_cage(p: Node3D, at: Vector3) -> void:
	var half := GLASS_SIZE * 0.5
	p._add_body(ArtStyle3D.make_box(Vector3(0.085, 0.018, 0.085), IRON, at + Vector3(0.0, half.y + 0.01, 0.0)), IRON)
	p._add_body(ArtStyle3D.make_cone(0.05, 0.03, IRON, 4, at + Vector3(0.0, half.y + 0.033, 0.0)), IRON)
	p._add_body(ArtStyle3D.make_box(Vector3(0.075, 0.014, 0.075), IRON, at - Vector3(0.0, half.y + 0.007, 0.0)), IRON)
	for x: float in [-1.0, 1.0]:
		for z: float in [-1.0, 1.0]:
			p._add_body(ArtStyle3D.make_box(Vector3(0.008, GLASS_SIZE.y, 0.008), IRON,
				at + Vector3(x * (half.x + 0.004), 0.0, z * (half.z + 0.004))), IRON)


## Additive camera-facing glow; parent it under the lamp's light so it hides
## whenever the light does (unbuilt lanterns, fog).
static func make_halo(color: Color, size: float = HALO_SIZE, strength: float = 0.55) -> MeshInstance3D:
	if _halo_shader == null:
		_halo_shader = Shader.new()
		_halo_shader.code = _HALO_SHADER
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * size
	var mat := ShaderMaterial.new()
	mat.shader = _halo_shader
	mat.set_shader_parameter("glow_color", color)
	mat.set_shader_parameter("strength", strength)
	var halo := MeshInstance3D.new()
	halo.name = "Halo"
	halo.mesh = quad
	halo.material_override = mat
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return halo
