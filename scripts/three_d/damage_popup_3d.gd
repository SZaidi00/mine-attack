## 3D rework Phase 1 (roadmap/3d-rework/phase-1-selection-and-combat-feedback--k3.md §4).
##
## 3D equivalent of effects/damage_popup.gd: billboarded numbers that rise and
## fade over one second. Same content and colors as the 2D popup (damage red,
## heal green, IMMUNE grey, fire orange with a dark outline), same fog honesty
## (a popup at a position the player cannot see stays hidden). Spawned only
## when the 3D shell runs the scene.
##
## One node draws them all: a big battle shows hundreds at once, and as single
## Label3Ds (each rebuilt while it faded) they were the largest cost of a frame.
## Every distinct text is written once into an atlas; a popup is one MultiMesh
## instance that the shader moves and fades by its age, so nothing is touched
## per popup and frame except a fog check now and then.
extends MultiMeshInstance3D
class_name DamagePopup3D

const RISE_SPEED: float = 0.4
const LIFETIME: float = 1.0
const FADE_TIME: float = 0.3
const SPAWN_HEIGHT: float = 0.6
const NODE_NAME := "DamagePopups"

## Popups alive at once; the oldest makes room beyond that.
const CAPACITY: int = 2048
## Each popup asks the fog every this many frames.
const FOG_CHECK_FRAMES: int = 4
const ATLAS_SIZE: int = 1024
const FONT_SIZE: int = 32
const FIRE_FONT_SIZE: int = 26
const OUTLINE_SIZE: int = 8

const _SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;

uniform sampler2D fill_atlas : filter_linear;
uniform sampler2D outline_atlas : filter_linear;
uniform float now = 0.0;
uniform float lifetime = 1.0;
uniform float fade_time = 0.3;
uniform float rise_speed = 0.4;
uniform float atlas_size = 1024.0;

varying flat vec4 fill_color;
varying flat vec4 outline_color;

vec3 to_linear(vec3 c) {
	return mix(pow((c + vec3(0.055)) / 1.055, vec3(2.4)), c / 12.92, lessThan(c, vec3(0.04045)));
}

// The instance basis carries numbers, not a pose: x.x size of a pixel,
// y.y time of birth, z.z 1 for the fire style. INSTANCE_CUSTOM: rect in the atlas.
void vertex() {
	float age = now - MODEL_MATRIX[1].y;
	bool shown = COLOR.a > 0.5 && age >= 0.0 && age < lifetime;
	vec2 size = INSTANCE_CUSTOM.zw * atlas_size * MODEL_MATRIX[0].x;
	vec4 at = VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz + vec3(0.0, rise_speed * age, 0.0), 1.0);
	MODELVIEW_MATRIX = mat4(vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), at);
	VERTEX = shown ? vec3(VERTEX.xy * size, 0.0) : vec3(0.0);
	UV = INSTANCE_CUSTOM.xy + UV * INSTANCE_CUSTOM.zw;
	fill_color = vec4(COLOR.rgb, clamp((lifetime - age) / fade_time, 0.0, 1.0));
	outline_color = MODEL_MATRIX[2].z > 0.5 ? vec4(0.05, 0.02, 0.0, 0.9) : vec4(0.0, 0.0, 0.0, 0.8);
	if (!OUTPUT_IS_SRGB) {
		fill_color.rgb = to_linear(fill_color.rgb);
		outline_color.rgb = to_linear(outline_color.rgb);
	}
}

void fragment() {
	float fill = texture(fill_atlas, UV).a * fill_color.a;
	float outline = texture(outline_atlas, UV).a * outline_color.a * (1.0 - fill);
	ALPHA = fill + outline;
	ALBEDO = (fill_color.rgb * fill + outline_color.rgb * outline) / max(ALPHA, 0.0001);
}
"""

var _clock: float = 0.0
var _grid: GridWorld
var _material: ShaderMaterial
# Popups sit in a ring: all live equally long, so the oldest is always at _first.
var _first: int = 0
var _live: int = 0
var _births := PackedFloat32Array()
var _places := PackedVector2Array()
var _colors := PackedColorArray()  # alpha 0 = hidden by fog
var _texts := PackedStringArray()
# The atlas: texts in rows, one image for the letters and one for the outlines.
var _fill := Image.create(ATLAS_SIZE, ATLAS_SIZE, false, Image.FORMAT_RGBA8)
var _outline := Image.create(ATLAS_SIZE, ATLAS_SIZE, false, Image.FORMAT_RGBA8)
var _fill_texture: ImageTexture
var _outline_texture: ImageTexture
var _rects: Dictionary = {}  # [text, font size] -> Rect2i
var _pen := Vector2i.ZERO
var _row_height: int = 0
var _upload_queued: bool = false


## Shows a 3D popup. Returns false when the 3D shell is not running the scene
## — callers keep their 2D path.
static func spawn(tree: SceneTree, at: Vector2, text: String, color: Color, fire_style: bool = false) -> bool:
	var parent := Presentation3D.effects_parent(tree)
	if parent == null:
		return false
	var popups := parent.get_node_or_null(NODE_NAME) as DamagePopup3D
	if popups == null:
		popups = DamagePopup3D.new()
		popups.name = NODE_NAME
		parent.add_child(popups)
	popups.show_text(at, text, color, fire_style)
	return true


static func spawn_damage(tree: SceneTree, at: Vector2, amount: int, is_healing: bool = false) -> bool:
	return spawn(tree, at, ("+" if is_healing else "-") + str(amount),
		Color.GREEN if is_healing else Color.RED)


static func spawn_immune(tree: SceneTree, at: Vector2) -> bool:
	return spawn(tree, at, "IMMUNE", Color(0.75, 0.78, 0.85, 1.0))


static func spawn_fire(tree: SceneTree, at: Vector2, amount: int) -> bool:
	return spawn(tree, at, "-" + str(amount), Color(1.0, 0.55, 0.15, 1.0), true)


func _init() -> void:
	_births.resize(CAPACITY)
	_places.resize(CAPACITY)
	_colors.resize(CAPACITY)
	_texts.resize(CAPACITY)
	_fill_texture = ImageTexture.create_from_image(_fill)
	_outline_texture = ImageTexture.create_from_image(_outline)
	var shader := Shader.new()
	shader.code = _SHADER
	_material = ShaderMaterial.new()
	_material.shader = shader
	_material.set_shader_parameter("fill_atlas", _fill_texture)
	_material.set_shader_parameter("outline_atlas", _outline_texture)
	_material.set_shader_parameter("lifetime", LIFETIME)
	_material.set_shader_parameter("fade_time", FADE_TIME)
	_material.set_shader_parameter("rise_speed", RISE_SPEED)
	_material.set_shader_parameter("atlas_size", float(ATLAS_SIZE))
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	multimesh.mesh = QuadMesh.new()
	multimesh.instance_count = CAPACITY
	multimesh.visible_instance_count = 0
	material_override = _material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The basis holds numbers, so the engine cannot work out the bounds.
	custom_aabb = AABB(Vector3(-500, -50, -500), Vector3(1000, 100, 1000))


func _ready() -> void:
	_grid = get_node_or_null("/root/Main/World/GridWorld") as GridWorld


func live_count() -> int:
	return _live


## The texts on show, oldest first (fog-hidden ones left out).
func shown_texts() -> PackedStringArray:
	var found := PackedStringArray()
	for i in range(_live):
		var slot: int = (_first + i) % CAPACITY
		if _colors[slot].a > 0.5:
			found.append(_texts[slot])
	return found


func show_text(at: Vector2, text: String, color: Color, fire_style: bool = false) -> void:
	var rect: Rect2i = _rect_of(text, FIRE_FONT_SIZE if fire_style else FONT_SIZE)
	if _live == CAPACITY:
		_first = (_first + 1) % CAPACITY
		_live -= 1
	var slot: int = (_first + _live) % CAPACITY
	_live += 1
	_births[slot] = _clock
	_places[slot] = at
	_texts[slot] = text
	color.a = 1.0 if _in_sight(at) else 0.0
	_colors[slot] = color
	# At eye level the overhead size fills the screen.
	var pixel: float = 0.0028 if Presentation3D.first_person else 0.01
	multimesh.set_instance_transform(slot, Transform3D(
		Basis(Vector3(pixel, 0, 0), Vector3(0, _clock, 0), Vector3(0, 0, 1.0 if fire_style else 0.0)),
		Presentation3D.to_3d(at, SPAWN_HEIGHT)))
	multimesh.set_instance_color(slot, color)
	multimesh.set_instance_custom_data(slot, Color(
		float(rect.position.x) / ATLAS_SIZE, float(rect.position.y) / ATLAS_SIZE,
		float(rect.size.x) / ATLAS_SIZE, float(rect.size.y) / ATLAS_SIZE))
	multimesh.visible_instance_count = maxi(multimesh.visible_instance_count, slot + 1)


func _process(delta: float) -> void:
	_clock += delta
	while _live > 0 and _clock - _births[_first] >= LIFETIME:
		_first = (_first + 1) % CAPACITY
		_live -= 1
	if _live == 0:
		# Quiet: start over, so the clock stays small and exact.
		_first = 0
		_clock = 0.0
		multimesh.visible_instance_count = 0
		return
	_material.set_shader_parameter("now", _clock)
	# Fog of War: a popup at a position the player cannot see must not leak
	# enemy combat (or healing) activity — same rule as the 2D popup.
	for i in range(Engine.get_process_frames() % FOG_CHECK_FRAMES, _live, FOG_CHECK_FRAMES):
		var slot: int = (_first + i) % CAPACITY
		var alpha: float = 1.0 if _in_sight(_places[slot]) else 0.0
		if _colors[slot].a != alpha:
			_colors[slot].a = alpha
			multimesh.set_instance_color(slot, _colors[slot])


func _in_sight(at: Vector2) -> bool:
	return _grid == null or _grid.is_visible_to(GameManager.Team.PLAYER, at)


## Where a text sits in the atlas; new ones are written in first.
func _rect_of(text: String, font_size: int) -> Rect2i:
	var key: Array = [text, font_size]
	if _rects.has(key):
		return _rects[key]
	var line := TextLine.new()
	line.add_string(text, ThemeDB.fallback_font, font_size)
	var size := Vector2i(line.get_size().ceil()) + Vector2i.ONE * OUTLINE_SIZE * 2
	if _pen.x + size.x > ATLAS_SIZE:
		_pen = Vector2i(0, _pen.y + _row_height)
		_row_height = 0
	if _pen.y + size.y > ATLAS_SIZE:
		_clear_atlas()
	var rect := Rect2i(_pen, size)
	_pen.x += size.x
	_row_height = maxi(_row_height, size.y)
	_write(line, _fill, rect, 0)
	_write(line, _outline, rect, OUTLINE_SIZE)
	_rects[key] = rect
	if not _upload_queued:
		_upload_queued = true
		_upload.call_deferred()
	return rect


## Full (hundreds of different texts): start again. What is on show would
## point at the wrong place, so it goes.
func _clear_atlas() -> void:
	_rects.clear()
	_pen = Vector2i.ZERO
	_row_height = 0
	_fill.fill(Color.TRANSPARENT)
	_outline.fill(Color.TRANSPARENT)
	_live = 0
	_first = 0
	multimesh.visible_instance_count = 0


func _write(line: TextLine, into: Image, rect: Rect2i, outline: int) -> void:
	var server: TextServer = TextServerManager.get_primary_interface()
	var pen := Vector2(rect.position) + Vector2(OUTLINE_SIZE, OUTLINE_SIZE + line.get_line_ascent())
	for glyph: Dictionary in server.shaped_text_get_glyphs(line.get_rid()):
		var font: RID = glyph["font_rid"]
		var index: int = glyph["index"]
		var size := Vector2i(int(glyph["font_size"]), outline)
		if font.is_valid():
			server.font_render_glyph(font, size, index)
			var page: int = server.font_get_glyph_texture_idx(font, size, index)
			if page >= 0:
				var letters: Image = server.font_get_texture_image(font, size, page)
				letters.convert(Image.FORMAT_RGBA8)
				var from := Rect2i(server.font_get_glyph_uv_rect(font, size, index))
				var to: Vector2 = pen + (glyph["offset"] as Vector2) + server.font_get_glyph_offset(font, size, index)
				into.blend_rect(letters, from, Vector2i(to.round()))
		pen.x += float(glyph["advance"])


func _upload() -> void:
	_upload_queued = false
	_fill_texture.update(_fill)
	_outline_texture.update(_outline)
