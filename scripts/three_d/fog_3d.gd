## 3D fog-of-war overlay. Unexplored cells are opaque — a drifting storm-cloud
## bank on the surface, a solid rock void underground — remembered cells sit
## in deep shadow, and visible cells are clear. Presentation only —
## reads GridWorld's fog maps, never writes sim state.
##
## One quad covers the active layer and a one-texel-per-cell texture carries
## the fog states. The shader averages the RGBA colors of the four cells that
## touch each grid corner, feathering both color and opacity at the vision
## boundary, so a refresh only re-uploads the texture (a script-built mesh cost
## ~35 ms twice a second). Shader noise perturbs only transitional alpha values, so
## fully hidden cells never become translucent and visible cells stay clear.
## Lantern OmniLights illuminate visible underground terrain inside the exact
## sim-owned vision cutoff; this overlay does not duplicate vision radii.
class_name Fog3D
extends MeshInstance3D

const WORLD_SCALE: float = 0.01
const REFRESH_INTERVAL: float = 0.15
const SURFACE_LIFT: float = 0.28
## Above the extruded rock tops (Presentation3D.ROCK_HEIGHT plus jitter).
const UNDERGROUND_LIFT: float = 0.27

const ALPHA_VISIBLE: float = 0.0
const ALPHA_REMEMBERED: float = 0.8
const ALPHA_HIDDEN: float = 1.0
const VOID_COLOR := ArtStyle3D.PALETTE.fog_void
const SHADOW_COLOR := ArtStyle3D.PALETTE.rock_dark
## Visible cells carry the void hue at zero alpha: averaging a feathered edge
## against white would paint a bright halo around everything the player sees.
const CLEAR_COLOR := Color(VOID_COLOR, ALPHA_VISIBLE)

const _SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled;

uniform float drift_enabled = 1.0;
uniform float underground = 0.0;

// The state texture carries weights, not colors: R = hidden, G = remembered,
// A = opacity. Corner-averaged, so boundaries blend the looks smoothly.
uniform sampler2D cell_colors : filter_linear, repeat_disable;
uniform vec2 grid_origin;
uniform vec2 grid_size;
uniform float cell_world = 0.32;
uniform vec3 void_color = vec3(0.063, 0.078, 0.11);
uniform vec3 shadow_color = vec3(0.1, 0.1, 0.12);
// sRGB: a dark, cold fog bank sitting on the board — murky enough that the
// unexplored half reads as menace, lighter than the underground rock void.
uniform vec3 cloud_dark = vec3(0.16, 0.19, 0.25);
uniform vec3 cloud_light = vec3(0.35, 0.40, 0.49);
uniform vec3 cloud_rim = vec3(0.58, 0.64, 0.74);
// Snowstorm blend (0..1, eased by Fog3D) and the theme's storm tint. Colors
// only — opacity never depends on it, so a storm hides exactly what calm does.
uniform float storm = 0.0;
uniform vec3 storm_tint = vec3(0.97, 0.98, 1.0);

varying vec3 local_pos;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
float fbm(vec2 p) {
	float v = 0.0; float a = 0.5;
	for (int i = 0; i < 4; i++) { v += a * vnoise(p); p = p * 2.07 + 3.3; a *= 0.5; }
	return v;
}

// A linear sample exactly on a grid corner is the mean of its four cells.
vec4 corner(vec2 at) {
	return textureLod(cell_colors, (at - grid_origin) / grid_size, 0.0);
}

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	float t = TIME * drift_enabled;
	float n = sin(local_pos.x * 1.7 + t * 0.33) * sin(local_pos.z * 2.3 - t * 0.21)
		+ 0.5 * sin(local_pos.x * 3.1 - t * 0.12 + local_pos.z * 1.3);
	vec2 cell_pos = local_pos.xz / cell_world;
	vec2 base = floor(cell_pos);
	vec2 f = cell_pos - base;
	vec4 fog = mix(
		mix(corner(base), corner(base + vec2(1.0, 0.0)), f.x),
		mix(corner(base + vec2(0.0, 1.0)), corner(base + vec2(1.0, 1.0)), f.x),
		f.y);
	float base_alpha = clamp(fog.a, 0.0, 1.0);
	// Creeping gloom (surface): a wide blur of the opacity pushes a soft
	// shadow a cell or two into the vision area, so sight fades out into the
	// murk instead of ending on a crisp edge. max() keeps every hidden cell
	// at least as opaque as before — the blur can only add cover.
	float spread = 1.6;
	float wide = 0.25 * (
		texture(cell_colors, (cell_pos + vec2(spread, 0.0) - grid_origin) / grid_size).a
		+ texture(cell_colors, (cell_pos - vec2(spread, 0.0) - grid_origin) / grid_size).a
		+ texture(cell_colors, (cell_pos + vec2(0.0, spread) - grid_origin) / grid_size).a
		+ texture(cell_colors, (cell_pos - vec2(0.0, spread) - grid_origin) / grid_size).a);
	float gloom = wide * wide * 0.7 * (1.0 - underground);
	if (gloom > base_alpha) {
		fog.r = max(fog.r, gloom);
	}
	base_alpha = max(base_alpha, gloom);
	float edge_weight = sin(PI * base_alpha);
	float drift = n * 0.09 * edge_weight * drift_enabled;
	// Unexplored surface = a rolling bank of storm cloud: domain-warped fbm,
	// lit tops and darker troughs, a pale rim where it thins toward vision.
	vec2 q = local_pos.xz * 0.9;
	vec2 warp = vec2(fbm(q + vec2(t * 0.02, 0.0)), fbm(q + vec2(5.2, 1.3) - t * 0.015));
	vec2 cq = q * 1.4 + warp * 1.6 + vec2(t * 0.035, t * 0.01);
	float c = fbm(cq);
	// Fake volumetric light: sample the density a step toward the sun
	// (upper-left of the board) — denser there means this point sits in the
	// billow's shadow, thinner means a sunlit top.
	float c_sun = fbm(cq + vec2(-0.22, -0.16));
	float lit = clamp(0.55 + (c - c_sun) * 3.2, 0.0, 1.0);
	float billow = smoothstep(0.24, 0.80, c);
	vec3 cloud = mix(cloud_dark, cloud_light, billow);
	cloud = mix(cloud * 0.78, cloud * 1.12 + vec3(0.02, 0.025, 0.035), lit);
	// Large-scale banks: slow broad modulation so the cover reads as weather
	// systems, not a uniform texture.
	float bank = fbm(local_pos.xz * 0.18 + vec2(t * 0.008, 0.0));
	cloud *= 0.86 + 0.28 * bank;
	// Eerie drifting shadows: slow dark shapes wander through the bank on
	// their own noise field. Pure shader noise — never tied to sim state, so
	// they suggest movement without revealing any.
	float lurk = fbm(local_pos.xz * 0.55 + vec2(t * 0.06, -t * 0.025) + warp * 0.8);
	cloud *= 1.0 - 0.3 * smoothstep(0.58, 0.74, lurk);
	// Snowstorm: the dark bank becomes a wind-driven whiteout — grey-white
	// snow sheets streaming sideways, matching the bleached world around it.
	float sheet = fbm(vec2(local_pos.x * 0.45 - t * 0.85, local_pos.z * 2.6 + t * 0.05) + warp * 0.5);
	vec3 white = mix(vec3(0.56, 0.61, 0.68), vec3(0.86, 0.89, 0.93), smoothstep(0.28, 0.78, sheet));
	white *= storm_tint * (0.9 + 0.2 * bank);
	float storm_g = storm * (1.0 - underground);
	cloud = mix(cloud, white, storm_g * 0.88);
	float thin = clamp(1.0 - fog.r, 0.0, 1.0) * fog.r * 4.0;  // peaks mid-boundary
	cloud = mix(cloud, cloud_rim, clamp(thin * 0.45 * (0.6 + 0.4 * c), 0.0, 1.0));
	// Underground keeps the solid-rock void (lightly mottled) so the mine
	// still sits in unexplored rock.
	vec3 rock = void_color * (0.85 + 0.3 * vnoise(local_pos.xz * 6.0));
	vec3 hidden_col = mix(cloud, rock, underground);
	// Remembered surface ground: a cool, thin low mist with wisps, so known
	// terrain shows through dimmed (never darker than the unexplored bank).
	float wisp = fbm(local_pos.xz * 1.3 + vec2(t * 0.05, -t * 0.02));
	vec3 mist = mix(cloud_dark * 0.82, cloud_light * 0.9, wisp * 0.7);
	mist = mix(mist, white * 0.82, storm_g * 0.7);
	vec3 memory_col = mix(mist, shadow_color, underground);
	float w = fog.r + fog.g;
	vec3 col = w > 0.001 ? (hidden_col * fog.r + memory_col * fog.g) / w : void_color;
	// The state colors are authored sRGB; spatial shaders work in linear.
	ALBEDO = pow(col, vec3(2.2));
	float memory_lift = fog.g * (0.12 + 0.08 * wisp) * (1.0 - underground);
	ALPHA = clamp(base_alpha + drift - memory_lift, 0.0, 1.0);
}
"""

var _grid: GridWorld
var _mat: ShaderMaterial
var _texture: ImageTexture
var _underground_view := false
var _accum := 0.0
## Eased snowstorm blend fed to the shader's `storm` uniform (colors only).
var storm_blend := 0.0
const STORM_FADE_PER_SEC: float = 0.5
var _mesh_underground := false
## Per-cell fog states (0 hidden / 1 remembered / 2 visible) from the last
## rebuild, stored as per-column Arrays indexed [x - (X_MIN-1)][y - (SURFACE_TOP-1)]
## (the one-cell skirt included, off-map reads hidden) — the corner-averaging
## pass used to do ~28k Dictionary lookups per rebuild against a color map;
## these are plain array reads and the three states map to three constants.
var _states: Array = []
## Last player_fog_revision consumed; the refresh tick only rebuilds when the
## sim's fog recompute actually changed something (vision moves, memory
## expiry, reveal-all flips) instead of committing a new mesh every 0.5s.
var _seen_revision := -1
## Lazily-filled corner-color table keyed by state counts (n2*100 + n1*10 +
## n0): all four corner colors are constants, so an average depends only on
## how many of each state the four touching cells are in.
var _corner_colors: Dictionary = {}


func setup(grid: GridWorld) -> void:
	_grid = grid
	var sh := Shader.new()
	sh.code = _SHADER_CODE
	_mat = ShaderMaterial.new()
	_mat.shader = sh
	_mat.set_shader_parameter("drift_enabled", 0.0 if ArtStyle3D.quality == ArtStyle3D.Quality.POTATO else 1.0)
	_mat.set_shader_parameter("grid_origin", Vector2(GridWorld.X_MIN - 1, GridWorld.SURFACE_TOP - 1))
	_mat.set_shader_parameter("grid_size", Vector2(_state_size()))
	_mat.set_shader_parameter("cell_world", GridWorld.CELL_SIZE * WORLD_SCALE)
	_mat.set_shader_parameter("void_color", Vector3(VOID_COLOR.r, VOID_COLOR.g, VOID_COLOR.b))
	_mat.set_shader_parameter("shadow_color", Vector3(SHADOW_COLOR.r, SHADOW_COLOR.g, SHADOW_COLOR.b))
	_mat.set_shader_parameter("underground", 0.0)
	# Hue only: the particle tints are dim (they ride on alpha), but the
	# whiteout must stay as bright as the bleached world around the board.
	var tint := ThemeAmbience3D.storm_tint(MapTheme3D.current)
	var peak := maxf(tint.r, maxf(tint.g, tint.b))
	var hue := Vector3(tint.r, tint.g, tint.b) / maxf(peak, 0.01)
	_mat.set_shader_parameter("storm_tint", Vector3.ONE.lerp(hue, 0.5))
	set_material_override(_mat)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rebuild()
	_seen_revision = _grid.player_fog_revision


func is_underground_view() -> bool:
	return _underground_view


## Quality flip (live settings switch): Potato turns the edge-drift shader
## noise off; the rebuild-driven state already follows ArtStyle3D elsewhere.
func apply_quality() -> void:
	_mat.set_shader_parameter("drift_enabled", 0.0 if ArtStyle3D.quality == ArtStyle3D.Quality.POTATO else 1.0)


func set_underground_view(underground: bool) -> void:
	if _underground_view == underground:
		return
	_underground_view = underground
	if _mat != null:
		_mat.set_shader_parameter("underground", 1.0 if underground else 0.0)
	_rebuild()


func alpha_at_cell(pos: Vector2i) -> float:
	return color_at_cell(pos).a


func color_at_cell(pos: Vector2i) -> Color:
	match _state_at(pos.x, pos.y):
		2:
			return CLEAR_COLOR
		1:
			return Color(SHADOW_COLOR, ALPHA_REMEMBERED)
	return Color(VOID_COLOR, ALPHA_HIDDEN)


func _process(delta: float) -> void:
	_update_storm_blend(delta)
	# Real-time cadence (Presentation3D.real_delta): at high game speed the
	# overlay still re-meshes at most every REFRESH_INTERVAL real seconds.
	_accum += Presentation3D.real_delta(delta)
	if _accum < REFRESH_INTERVAL:
		return
	_accum = 0.0
	# Rebuild only when the sim's per-frame fog recompute detected an actual
	# state change (GridFogOfWar bumps player_fog_revision). The old 0.5s
	# unconditional rebuild committed a brand-new mesh twice a second for the
	# whole match, changed or not.
	if _grid == null or _grid.player_fog_revision == _seen_revision:
		return
	_seen_revision = _grid.player_fog_revision
	# Overflow recovery: the diff pass that bumped this revision dropped changed
	# cells past the sim's accumulator cap, so any change-list-driven consumer
	# is incomplete. This overlay's refresh is already the full rebuild (it
	# re-reads fog_state_at for every cell), which is exactly the fallback the
	# overflow calls for — draining the flag here guarantees one full refresh
	# lands per overflowed revision instead of letting stale tint linger.
	_grid.consume_player_fog_overflow()
	_rebuild()


func _update_storm_blend(delta: float) -> void:
	if _mat == null:
		return
	var target := 1.0 if WeatherManager.is_snowstorm_active() else 0.0
	if is_equal_approx(storm_blend, target):
		return
	storm_blend = move_toward(storm_blend, target, delta * STORM_FADE_PER_SEC)
	_mat.set_shader_parameter("storm", storm_blend)


## Fog state at grid-space corner coordinates; off-map counts hidden (the old
## _colors default) so the feathered edge fades into the void.
func _state_at(vx: int, vy: int) -> int:
	var ix: int = vx - (GridWorld.X_MIN - 1)
	var iy: int = vy - (GridWorld.SURFACE_TOP - 1)
	if ix < 0 or ix >= _states.size() or iy < 0:
		return 0
	var col: Array = _states[ix]
	if iy >= col.size():
		return 0
	return col[iy]


func _average_corner_color(n0: int, n1: int, n2: int) -> Color:
	var key := n2 * 100 + n1 * 10 + n0
	var cached: Variant = _corner_colors.get(key)
	if cached != null:
		return cached
	var c := (Color(VOID_COLOR, ALPHA_HIDDEN) * n0 \
		+ Color(SHADOW_COLOR, ALPHA_REMEMBERED) * n1 \
		+ CLEAR_COLOR * n2) * 0.25
	_corner_colors[key] = c
	return c


## Average the RGBA of the four touching cells. Every per-state color is a
## constant, so the average is a pure function of the state counts — table
## lookup instead of four Color adds per corner.
func _vertex_color(vx: int, vy: int) -> Color:
	var s00 := _state_at(vx - 1, vy - 1)
	var s10 := _state_at(vx, vy - 1)
	var s01 := _state_at(vx - 1, vy)
	var s11 := _state_at(vx, vy)
	var n2 := int(s00 == 2) + int(s10 == 2) + int(s01 == 2) + int(s11 == 2)
	var n1 := int(s00 == 1) + int(s10 == 1) + int(s01 == 1) + int(s11 == 1)
	return _average_corner_color(4 - n2 - n1, n1, n2)


func _vertex_alpha(vx: int, vy: int) -> float:
	return _vertex_color(vx, vy).a


func _rebuild() -> void:
	if _grid == null:
		return
	var probe_start := Time.get_ticks_usec() if Probe3D.enabled else 0
	if _grid._reveal_all.get(GameManager.Team.PLAYER, false):
		mesh = null
		_states.clear()
		if Probe3D.enabled:
			Probe3D.add("fog_rebuild", (Time.get_ticks_usec() - probe_start) / 1000.0)
		return
	var size := _state_size()
	var flat := _grid.fog_states_rect(GameManager.Team.PLAYER,
		Vector2i(GridWorld.X_MIN - 1, GridWorld.SURFACE_TOP - 1), size)
	# GPU texture = state weights (R hidden, G remembered, A opacity); the
	# shader picks the look per state (cloud bank / rock void / shadow).
	var palette: Array[int] = [
		Color(1.0, 0.0, 0.0, ALPHA_HIDDEN).to_abgr32(),
		Color(0.0, 1.0, 0.0, ALPHA_REMEMBERED).to_abgr32(),
		Color(0.0, 0.0, 0.0, ALPHA_VISIBLE).to_abgr32(),
	]
	var pixels := PackedByteArray()
	pixels.resize(flat.size() * 4)
	_states.clear()
	for x in range(size.x):
		var col: Array = []
		col.resize(size.y)
		for y in range(size.y):
			var index := y * size.x + x
			var state: int = flat[index]
			col[y] = state
			pixels.encode_u32(index * 4, palette[state])
		_states.append(col)
	var image := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, pixels)
	if _texture == null:
		_texture = ImageTexture.create_from_image(image)
		_mat.set_shader_parameter("cell_colors", _texture)
	else:
		_texture.update(image)
	if mesh == null or _mesh_underground != _underground_view:
		_mesh_underground = _underground_view
		mesh = _layer_quad()
	if Probe3D.enabled:
		Probe3D.add("fog_rebuild", (Time.get_ticks_usec() - probe_start) / 1000.0)


## Cells covered by the state texture: the board plus a one-cell skirt.
func _state_size() -> Vector2i:
	return Vector2i(GridWorld.X_MAX - GridWorld.X_MIN + 3, GridWorld.Y_MAX - GridWorld.SURFACE_TOP + 3)


## Flat quad over the active layer's rows (skirt columns included).
func _layer_quad() -> ArrayMesh:
	var cell_world: float = GridWorld.CELL_SIZE * WORLD_SCALE
	var lift: float = UNDERGROUND_LIFT if _underground_view else SURFACE_LIFT
	var x0 := (GridWorld.X_MIN - 1) * cell_world
	var x1 := (GridWorld.X_MAX + 2) * cell_world
	var z0 := (GridWorld.Y_MIN + 1 if _underground_view else GridWorld.SURFACE_TOP) * cell_world
	var z1 := ((GridWorld.Y_MAX if _underground_view else GridWorld.Y_MIN) + 1) * cell_world
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(x0, lift, z0), Vector3(x1, lift, z0), Vector3(x1, lift, z1),
		Vector3(x0, lift, z0), Vector3(x1, lift, z1), Vector3(x0, lift, z1)])
	var quad := ArrayMesh.new()
	quad.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return quad
