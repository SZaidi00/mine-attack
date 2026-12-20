## Phase 2 structure models (roadmap/3d-conversion/phase-2-art-pass.md §2.3),
## with the R4 visual-revamp import layer on top
## (roadmap/3d-visual-revamp/02-asset-pipeline.md).
##
## Standard/Fancy quality builds the imported textured GLBs from
## frost_mines_assets/models/ (manifest: model_manifest.json, loaded via
## ModelManifest/StructureModelLoader) for bases, towers, surface lanterns,
## and mine entries; Potato and any broken import fall back to the procedural
## flat-shaded low-poly stand-ins, composed from ArtStyle3D primitives: the
## building as a multi-tier faction-trimmed keep (accent colors re-tint when
## the enemy faction is identified), squat towers and chunky walls with
## damage states (tilt + darkening + rubble), lanterns as dynamic-light
## heroes (tier-scaled OmniLight3D), a modeled mine-entry headframe,
## rail-and-rung ladders, and a low trap plate. The starter GLBs ship a
## single material with window glow baked into the albedo texture, so the
## pre-reveal "???" read damps the imported enemy base's body color instead
## of killing an emissive (glow-slot toggling activates on models that ship
## named glow materials). The Phase 1 contract is unchanged: fog mirroring
## via the grid's fog map, construction alpha from is_built(), layer (Tab)
## visibility, and death via the destroyed signal / tree_exiting. The proxy
## never writes to the sim.
extends Node3D
class_name StructureProxy3D

const WORLD_SCALE: float = 0.01
const CELL: float = 32.0 * WORLD_SCALE
const CONSTRUCTION_ALPHA: float = 0.55
const REMEMBERED_COLOR := Color(0.3, 0.3, 0.32)
## 3D rework Phase 2: proxy-root scale-up, capped by the wall footprint —
## the widest wall part (the capstone at 0.92*CELL) must stay inside its
## CELL, so PROXY_SCALE <= 1/0.92 ~= 1.087. World-absolute parts stay honest
## under the root scale on their own: the lantern OmniLight3D range is a
## world-unit light property (Godot ignores node scale for lights) and the
## tower range disc is counter-scaled in _build_tower. Ladders skip the
## scale entirely (their rail endpoints are exact world positions).
const PROXY_SCALE: float = 1.08

enum _Kind { GENERIC, BUILDING, TOWER, LANTERN, WALL, TRAP, MINE_ENTRY, LADDER }

const _DAMAGE_TILTS: Array[float] = [0.0, 0.07, 0.17]
const _DAMAGE_DARKEN: Array[float] = [0.0, 0.25, 0.45]
const _LANTERN_POOL_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled;
uniform vec4 pool_color : source_color;
uniform float strength = 0.55;
uniform float curve = 1.0;
void fragment() {
	float falloff = clamp(1.0 - length((UV - vec2(0.5)) * 2.0), 0.0, 1.0);
	ALBEDO = pool_color.rgb;
	ALPHA = pow(falloff, curve) * strength;
}
"""

var entity: Node2D
var dead := false
var source_id: int = 0

var _kind: int = _Kind.GENERIC
var _underground_structure := false
var _grid: GridWorld
var _cell: Vector2i
var _enemy := false
var _team: int = GameManager.Team.PLAYER

# Parts that follow construction alpha, fog-memory lerp and damage darkening
# (one per-proxy material each, tinted in refresh()).
var _body_meshes: Array[MeshInstance3D] = []
var _body_mats: Array[StandardMaterial3D] = []
var _body_colors: Array[Color] = []
# Faction-accent parts (building trims/ridge, re-tinted on identification).
var _accent_meshes: Array[MeshInstance3D] = []
var _accent_mats: Array[StandardMaterial3D] = []
var _faction_connected := false

# R4 imported-model state: the "Model" wrapper from StructureModelLoader plus
# its per-proxy material copies. The starter GLBs bake their window glow into
# the albedo texture (no emissive slot), so the pre-reveal "???" read damps
# the whole body toward grey via _reveal_mult instead of killing an emissive.
var _model_wrapper: Node3D = null
var _glow_mats: Array[StandardMaterial3D] = []
var _reveal_mult := Color.WHITE
var _procedural_lantern_head := true

var _damage_darken := 0.0
var _damage_pivot: Node3D
var _rubble: Node3D
var _tilt_sign := 1.0
var _last_remembered := false
var _last_built := true

# Chained walls (plan 16): link meshes between posts, rebuilt at reconcile
# time when the sim wall's connection set changes.
var _wall_links: Node3D = null
var _wall_conns: Dictionary = {}
var _wall_body_base: int = 0

var _lantern_light: OmniLight3D
var _lantern_flicker: LanternFlicker3D = null
var _lantern_pool: MeshInstance3D
# Node3D (not MeshInstance3D): the procedural head box or, on the imported
# surface lamp, the whole "Model" wrapper that the tier scaling grows.
var _lantern_head: Node3D
var _lantern_underground := false

## R3: surface-only structures ground-snap to the dune field (two-layer
## fixtures — mine entries, ladders — and underground structures stay on the
## flat floor; ladder rail endpoints are exact world positions).
var _ground_snap := false
var _ground_terrain: Node = null

## Construction grow: while the sim structure is still building (towers,
## walls, lanterns), the model rises out of the ground on a per-frame
## y-scale instead of standing full height at CONSTRUCTION_ALPHA — a static
## translucent team-colored model read as a finished "hologram", while the
## 2D sprites at least draw a progress bar. _root_scale remembers the
## proxy-root scale (ladders stay 1x) so the grow can restore it.
var _root_scale: float = PROXY_SCALE
var _growing := false

## Selected-tower attack-range disc (3D rework Phase 1): the 2D gold disc in
## Tower._draw is on the hidden canvas layer, so the proxy shows its own.
var _range_disc: RangeDisc3D


static func create(s: Node2D, grid: GridWorld) -> StructureProxy3D:
	var p := StructureProxy3D.new()
	p.entity = s

	var team_v: Variant = s.get("team")
	p._team = GameManager.Team.ENEMY if team_v == GameManager.Team.ENEMY else GameManager.Team.PLAYER
	p._enemy = p._team == GameManager.Team.ENEMY

	# Local position: the proxy is not inside the tree yet, and the parent
	# container sits at the origin, so local == global here.
	var pos: Vector2 = s.global_position
	p.position = Vector3(pos.x * WORLD_SCALE, 0.0, pos.y * WORLD_SCALE)

	# Fog mirror inputs: the sim only flips .visible on enemy buildings/traps,
	# so refresh() checks the fog map itself for every enemy structure.
	p._grid = grid
	p._cell = grid.world_to_grid(pos)

	if s.is_in_group("buildings"):
		p._kind = _Kind.BUILDING
		if p._try_build_glb("building_enemy" if p._enemy else "building_player"):
			p._apply_glb_reveal_state()
		else:
			p._build_keep()
		p._connect_faction_reveal()
	elif s.is_in_group("towers"):
		p._kind = _Kind.TOWER
		p._build_tower()
	elif s.is_in_group("lanterns"):
		p._kind = _Kind.LANTERN
		p._build_lantern(s)
	elif s.is_in_group("walls"):
		p._kind = _Kind.WALL
		p._underground_structure = _is_underground_cell(s, grid)
		p._build_wall()
	elif s.is_in_group("traps"):
		p._kind = _Kind.TRAP
		p._underground_structure = grid.world_to_grid(s.global_position).y >= 1
		p._build_trap()
	elif s.is_in_group("mine_entries"):
		p._kind = _Kind.MINE_ENTRY
		p._build_mine_entry()
	elif s.is_in_group("ladders"):
		# The portal tells the surface half of the story; the ladder only
		# exists in the shaft below the crust.
		p._kind = _Kind.LADDER
		p._underground_structure = true
		p._build_ladder(s)
	else:
		p._kind = _Kind.GENERIC
		p._add_body(ArtStyle3D.make_box(Vector3(CELL, 0.5, CELL), Color(0.5, 0.5, 0.55)), Color(0.5, 0.5, 0.55))

	# Phase 2 scale-up at the proxy root (see PROXY_SCALE); ladders keep
	# scale 1 so their rail endpoints stay on the exact world positions.
	if p._kind != _Kind.LADDER:
		p.scale = Vector3.ONE * PROXY_SCALE
	p._root_scale = 1.0 if p._kind == _Kind.LADDER else PROXY_SCALE
	if s.has_method("is_built") and not bool(s.call("is_built")):
		p._set_growing(true)
	else:
		p.set_process(false)

	if p._kind == _Kind.TOWER or p._kind == _Kind.WALL:
		p._tilt_sign = -1.0 if p._enemy else 1.0
		if s.has_signal("hp_changed"):
			s.connect("hp_changed", p._on_hp_changed)
		p._read_damage()
	if p._kind == _Kind.LANTERN and s.has_signal("upgraded"):
		s.connect("upgraded", p._on_lantern_upgraded)

	if s.has_signal("destroyed"):
		s.connect("destroyed", p._on_destroyed)
	s.tree_exiting.connect(p._on_destroyed)
	p._ground_snap = not p._underground_structure
	return p


static func _is_underground_cell(s: Node2D, grid: GridWorld) -> bool:
	if s.has_method("get_cell"):
		return (s.call("get_cell") as Vector2i).y >= 1
	return false


# ─── Part helpers ───


## Register a mesh whose material is tinted per refresh() (construction
## alpha, fog-memory lerp, damage darkening). Entity materials carry the
## ArtStyle3D rim so structures separate from the darker terrain (phase 4).
func _add_body(part: MeshInstance3D, base: Color, parent: Node3D = null) -> MeshInstance3D:
	var mat := StandardMaterial3D.new()
	mat.roughness = ArtStyle3D.MATERIAL_ROUGHNESS
	mat.rim_enabled = true
	mat.rim = ArtStyle3D.RIM_STRENGTH
	mat.rim_tint = ArtStyle3D.RIM_TINT
	mat.albedo_color = base
	part.name = "Body"
	part.set_material_override(mat)
	_body_meshes.append(part)
	_body_mats.append(mat)
	_body_colors.append(base)
	if parent == null:
		add_child(part)
	else:
		parent.add_child(part)
	return part


## Register a faction-accent part (re-tinted when the enemy faction is
## identified; neutral "???" grey until then).
func _add_accent(part: MeshInstance3D, parent: Node3D = null) -> MeshInstance3D:
	var mat := StandardMaterial3D.new()
	mat.roughness = ArtStyle3D.MATERIAL_ROUGHNESS
	mat.rim_enabled = true
	mat.rim = ArtStyle3D.RIM_STRENGTH
	mat.rim_tint = ArtStyle3D.RIM_TINT
	mat.albedo_color = ArtStyle3D.faction_accent_color(_team, false)
	part.name = "Accent"
	part.set_material_override(mat)
	_accent_meshes.append(part)
	_accent_mats.append(mat)
	if parent == null:
		add_child(part)
	else:
		parent.add_child(part)
	return part


func _tint_accents() -> void:
	var accent := ArtStyle3D.faction_accent_color(_team, false)
	for mat in _accent_mats:
		mat.albedo_color = accent


func _connect_faction_reveal() -> void:
	if not FactionManager.faction_identified.is_connected(_on_faction_identified):
		FactionManager.faction_identified.connect(_on_faction_identified)
	_faction_connected = true


func _on_faction_identified(team: GameManager.Team) -> void:
	if team == _team:
		_tint_accents()
		# R4 reveal for imported models: restore full body color and flip on
		# whatever glow materials the model ships.
		_reveal_mult = Color.WHITE
		for mat in _glow_mats:
			mat.emission_enabled = true
		_tint_bodies(_last_remembered, _last_built)


# ─── R4 imported GLB models ───


## Build the imported model for a manifest key in place of the procedural
## recipe. No-op (false) on Potato, missing entries, or a broken import —
## callers fall back to the procedural build, keeping every preset alive.
func _try_build_glb(key: String) -> bool:
	if not ArtStyle3D.detail_enabled():
		return false
	if ModelManifest.entry_for(key).is_empty():
		return false
	var result := StructureModelLoader.instantiate(key, _team)
	if result.is_empty():
		return false
	_model_wrapper = result["root"]
	add_child(_model_wrapper)
	# The imported body materials join the per-proxy tint sets so refresh()
	# applies construction alpha, fog-memory lerp and damage darkening to the
	# textured model exactly like the procedural parts.
	var mats: Array = result["body_mats"]
	var colors: Array = result["body_colors"]
	for i in range(mats.size()):
		_body_mats.append(mats[i])
		_body_colors.append(colors[i])
	for mat in result["accent_mats"]:
		_accent_mats.append(mat)
	_glow_mats = result["glow_mats"]
	return true


## Pre-reveal look for an imported enemy structure: the starter fortress
## bakes its witch-glow windows into the albedo texture (single material, no
## emissive slot), so the unidentified read damps the whole body toward grey
## until FactionManager fires; models that do ship glow materials start dark.
func _apply_glb_reveal_state() -> void:
	if not _enemy or _model_wrapper == null:
		return
	if FactionManager.is_faction_identified(GameManager.Team.ENEMY):
		return
	_reveal_mult = Color(0.5, 0.56, 0.56)
	for mat in _glow_mats:
		mat.emission_enabled = false


# ─── Building: multi-tier faction keep ───


func _build_keep() -> void:
	var stone: Color = ArtStyle3D.PALETTE.rock
	var wood: Color = ArtStyle3D.PALETTE.wood
	var wood_dark: Color = ArtStyle3D.PALETTE.wood_dark
	var team := ArtStyle3D.team_color(_team)
	var w := CELL * 6.0
	var d := CELL * 5.0

	# Stone base tier.
	_add_body(ArtStyle3D.make_box(Vector3(w, 0.7, d), stone, Vector3(0.0, 0.35, 0.0)), stone)
	# Faction trim ring where the stone meets the timber.
	_add_accent(ArtStyle3D.make_box(Vector3(w + 0.04, 0.07, d + 0.04), Color.WHITE, Vector3(0.0, 0.72, 0.0)))
	# Timber upper tier, set toward the back of the footprint.
	var upper_h := 0.55
	var upper_pos := Vector3(-w * 0.08, 0.7 + upper_h * 0.5, -d * 0.05)
	_add_body(ArtStyle3D.make_box(Vector3(w * 0.62, upper_h, d * 0.62), wood, upper_pos), wood)
	# Pitched pyramid roof.
	var roof := ArtStyle3D.make_cone(CELL * 2.2, 0.5, wood_dark, 4, upper_pos + Vector3(0.0, upper_h * 0.5 + 0.25, 0.0))
	roof.rotation.y = PI * 0.25
	_add_body(roof, wood_dark)
	# Faction roof ridge along the apex.
	_add_accent(ArtStyle3D.make_box(Vector3(0.06, 0.07, CELL * 2.6), Color.WHITE,
		upper_pos + Vector3(0.0, upper_h * 0.5 + 0.5, 0.0)))
	# Corner finials pick up the accent on the base tier's front corners.
	for side in [-1.0, 1.0]:
		_add_accent(ArtStyle3D.make_cone(0.09, 0.22, Color.WHITE, 4,
			Vector3(side * (w * 0.5 - 0.06), 0.7 + 0.11, d * 0.5 - 0.06)))
	# Team-colored banner planes hanging off the timber tier's front face.
	for side in [-1.0, 1.0]:
		var pole := ArtStyle3D.make_cylinder(0.015, 0.5, wood_dark, 4,
			Vector3(side * w * 0.18, 0.7 + upper_h + 0.1, d * 0.26))
		_add_body(pole, wood_dark)
		_add_body(ArtStyle3D.make_box(Vector3(0.16, 0.3, 0.02), team,
			Vector3(side * w * 0.18, 0.7 + upper_h - 0.05, d * 0.26 + 0.06)), team)


# ─── Tower: squat cylinder + crenellated cap, damage states ───


func _build_tower() -> void:
	var team := ArtStyle3D.team_color(_team)
	var accent := team.lightened(0.15)
	var r := CELL * 0.8

	# Crenellated cap on a damage pivot (tilts as HP drops). The pivot exists
	# in both recipes: the procedural cap hangs off it, and the imported GLB
	# model parents under it whole so the existing tilt logic drives either.
	_damage_pivot = Node3D.new()
	_damage_pivot.name = "CapPivot"
	add_child(_damage_pivot)

	if _try_build_glb("tower"):
		# Imported watchtower: pivot at the base so the whole tower leans as
		# it loses HP; rubble and the range disc stay procedural.
		remove_child(_model_wrapper)
		_damage_pivot.add_child(_model_wrapper)
		_build_tower_rubble(r)
		_build_tower_range_disc()
		return
	_damage_pivot.position.y = 0.9

	# Shaft.
	_add_body(ArtStyle3D.make_cylinder(r, 0.9, team, 8, Vector3(0.0, 0.45, 0.0)), team)
	# Doorway accent strip at the base.
	_add_body(ArtStyle3D.make_box(Vector3(r * 0.7, 0.3, 0.05), accent, Vector3(0.0, 0.15, r - 0.01)), accent)

	_add_body(ArtStyle3D.make_box(Vector3(r * 2.4, 0.12, r * 2.4), accent, Vector3(0.0, 0.06, 0.0)), accent, _damage_pivot)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_body(ArtStyle3D.make_box(Vector3(0.1, 0.14, 0.1), accent,
				Vector3(sx * r * 0.95, 0.19, sz * r * 0.95)), accent, _damage_pivot)

	_build_tower_rubble(r)
	_build_tower_range_disc()


func _build_tower_rubble(r: float) -> void:
	# Broken rubble, hidden until the lowest damage state.
	_rubble = Node3D.new()
	_rubble.name = "Rubble"
	_rubble.visible = false
	add_child(_rubble)
	for i in range(4):
		var h := ArtStyle3D.cell_hash(_cell, 40 + i)
		var off := Vector3((h - 0.5) * r * 2.4, 0.0, (ArtStyle3D.cell_hash(_cell, 50 + i) - 0.5) * r * 2.4)
		var rock := ArtStyle3D.make_box(Vector3(0.12 + h * 0.1, 0.08 + h * 0.08, 0.1 + h * 0.08),
			ArtStyle3D.PALETTE.rock_dark, off + Vector3(0.0, 0.05, 0.0))
		rock.rotation.y = h * PI
		_rubble.add_child(rock)


func _build_tower_range_disc() -> void:
	# Attack-range disc, shown while the sim tower is selected. The radius is
	# authored in world units; counter the proxy-root scale so the world
	# radius still matches Tower.attack_range exactly.
	_range_disc = RangeDisc3D.create(1.0)
	_range_disc.scale = Vector3.ONE / PROXY_SCALE
	_range_disc.visible = false
	add_child(_range_disc)


# ─── Wall: chunky stone segment, damage states ───


func _build_wall() -> void:
	var team := ArtStyle3D.team_color(_team)
	var sink := -0.14 if _underground_structure else 0.0

	# Lean pivot for the low-HP tilt.
	_damage_pivot = Node3D.new()
	_damage_pivot.name = "WallPivot"
	add_child(_damage_pivot)

	# Chained-wall look (plan 16): a masonry post at the cell center and
	# crenellated rails to each connected neighbor (WallModel3D).
	WallModel3D.build_post(self, _damage_pivot, _cell, team, sink)

	# Link meshes live in their own container so a connection change can
	# rebuild them without touching the post. Registered via _add_body like
	# the post (construction alpha, fog memory, damage darkening all apply);
	# _wall_body_base remembers the post-only array length for truncation.
	_wall_links = Node3D.new()
	_wall_links.name = "WallLinks"
	_wall_links.position.y = sink
	_damage_pivot.add_child(_wall_links)
	_wall_body_base = _body_meshes.size()
	if entity != null and entity.get("_connections") is Dictionary:
		_wall_conns = (entity.get("_connections") as Dictionary).duplicate()
	_rebuild_wall_links(_wall_conns)

	_rubble = Node3D.new()
	_rubble.name = "Rubble"
	_rubble.visible = false
	add_child(_rubble)
	for i in range(3):
		var h := ArtStyle3D.cell_hash(_cell, 70 + i)
		var rock := ArtStyle3D.make_box(Vector3(0.1 + h * 0.08, 0.06 + h * 0.06, 0.08 + h * 0.06),
			ArtStyle3D.PALETTE.rock_dark,
			Vector3((h - 0.5) * CELL * 0.8, 0.04, (ArtStyle3D.cell_hash(_cell, 80 + i) - 0.5) * CELL * 0.4))
		rock.rotation.y = h * TAU
		_rubble.add_child(rock)


## Rebuilds the rail meshes from a connection dict (same shape as
## WallSegment._connections). Each connected side gets a half-rail reaching
## the cell boundary to meet the neighbor's half; unconnected x-sides keep a
## short stub so a lone wall still reads as a barrier. Rails are deliberately
## shorter and thinner than the post ("post + link" read).
func _rebuild_wall_links(conns: Dictionary) -> void:
	# free(), not queue_free(): refresh() may rebuild several times per frame
	# (place + destroy between reconciles) and stale links must not linger.
	for child in _wall_links.get_children():
		child.free()
	_body_meshes.resize(_wall_body_base)
	_body_mats.resize(_wall_body_base)
	_body_colors.resize(_wall_body_base)
	var half: float = CELL * 0.5
	var post_edge: float = CELL * 0.17
	for side: String in ["left", "right"]:
		var dir: float = -1.0 if side == "left" else 1.0
		var length: float = (half - post_edge) if conns.get(side, false) else CELL * 0.2
		WallModel3D.build_rail(self, _wall_links, true, dir, length, post_edge, _cell)
	for side: String in ["up", "down"]:
		if not conns.get(side, false):
			continue
		var dir: float = -1.0 if side == "up" else 1.0
		WallModel3D.build_rail(self, _wall_links, false, dir, half - post_edge, post_edge, _cell)


# ─── Lantern: the dynamic-light hero ───


func _build_lantern(s: Node2D) -> void:
	_lantern_underground = bool(s.get("is_underground_lantern"))
	_underground_structure = _lantern_underground

	# Surface lanterns use the imported lamp post on Standard/Fancy; the
	# underground bracket keeps the procedural recipe (no GLB exists for it).
	# R4 asset table: T2/T3 are scale variants of the imported mesh, so the
	# tier scaling that used to grow the procedural "Head" now scales the
	# whole imported model — _lantern_head points at the wrapper.
	_lantern_head = null
	if not _lantern_underground and _try_build_glb("lantern_surface"):
		_procedural_lantern_head = false
		_lantern_head = _model_wrapper
	else:
		_procedural_lantern_head = true
		# Caged lamp on a post (underground: a short stake under the rock
		# tops); the glass core is the "Head" material-swap target.
		_lantern_head = LanternModel3D.build(self, _lantern_underground)

	_lantern_light = OmniLight3D.new()
	_lantern_light.name = "LanternLight"
	_lantern_light.light_color = ArtStyle3D.PALETTE.lamp_warm
	# Imported lamp: hang the light in the cage at the top of the post.
	if _procedural_lantern_head:
		_lantern_light.position = LanternModel3D.head_position(_lantern_underground)
		# The glow lives on a halo under the light (hidden with it) rather
		# than in raw emission, which bloomed the old head to a white tile.
		_lantern_light.add_child(LanternModel3D.make_halo(ArtStyle3D.PALETTE.lamp_warm))
	else:
		_lantern_light.position = Vector3(0.0,
			float(ModelManifest.entry_for("lantern_surface").get("height", 0.8)) * 0.7, 0.0)
	add_child(_lantern_light)
	_lantern_flicker = LanternFlicker3D.new()
	_lantern_light.add_child(_lantern_flicker)

	# Warm ground pool: underground it makes the vision radius readable over
	# empty tunnels; on the surface a smaller, fainter one marks the lamp as a
	# warm island in the gloom.
	_lantern_pool = MeshInstance3D.new()
	_lantern_pool.name = "LanternPool"
	_lantern_pool.mesh = QuadMesh.new()
	_lantern_pool.rotation_degrees.x = -90.0
	_lantern_pool.position.y = 0.018
	_lantern_pool.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var shader := Shader.new()
	shader.code = _LANTERN_POOL_SHADER
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("pool_color", ArtStyle3D.PALETTE.lamp_warm)
	material.set_shader_parameter("strength", 0.55 if _lantern_underground else 0.5)
	material.set_shader_parameter("curve", 1.0 if _lantern_underground else 2.0)
	_lantern_pool.set_material_override(material)
	add_child(_lantern_pool)

	_apply_lantern_tier(clampi(int(s.get("tier")), 1, 3))


static func _lantern_head_material(built: bool) -> StandardMaterial3D:
	if built:
		return ArtStyle3D.get_material(ArtStyle3D.PALETTE.lamp_warm, ArtStyle3D.PALETTE.lamp_warm, 0.75)
	return ArtStyle3D.get_material(Color(0.3, 0.26, 0.2), ArtStyle3D.PALETTE.lamp_warm, 0.05)


## Tier drives light radius/energy: the vision upgrade now looks like an
## upgrade. Underground lanterns burn tighter, warmer, and never cast shadows.
func _apply_lantern_tier(tier: int) -> void:
	if _lantern_light == null:
		return
	var cells: int
	var energy: float
	if _lantern_underground:
		cells = Constants.UNDERGROUND_LANTERN_VISION
		energy = 0.9
	else:
		# Surface lamps light bright snow: modest energies with a steep falloff
		# (attenuation below) keep a warm pool instead of a blown-out white disc.
		match tier:
			1:
				cells = Constants.LANTERN_T1_VISION
				energy = 0.6
			2:
				cells = Constants.LANTERN_T2_VISION
				energy = 0.8
			_:
				cells = Constants.LANTERN_T3_VISION
				energy = 1.0
	_lantern_light.omni_range = cells * GridWorld.CELL_SIZE * WORLD_SCALE
	_lantern_light.omni_attenuation = 1.0 if _lantern_underground else 2.2
	_lantern_light.light_energy = energy
	if _lantern_flicker != null:
		_lantern_flicker.base_energy = energy
	_lantern_light.shadow_enabled = ArtStyle3D.shadows_enabled() and not _lantern_underground
	if _lantern_pool != null:
		var diameter: float = cells * GridWorld.CELL_SIZE * WORLD_SCALE * 2.0 / PROXY_SCALE
		if not _lantern_underground:
			diameter *= 0.5
		(_lantern_pool.mesh as QuadMesh).size = Vector2.ONE * diameter
	if _lantern_head != null and not _lantern_underground:
		_lantern_head.scale = Vector3.ONE * (1.0 + 0.18 * float(tier - 1))


func _on_lantern_upgraded(tier: int) -> void:
	_apply_lantern_tier(clampi(tier, 1, 3))


# ─── Mine entry: timbered portal in a snowy rock mound ───

## The portal leans back so its dark mouth faces the 55-degree RTS camera.
const PORTAL_LEAN: float = 0.5
const PORTAL_FOOT := Vector3(0.0, 0.0, 0.2)


func _build_mine_entry() -> void:
	var wood: Color = ArtStyle3D.PALETTE.wood
	var wood_dark: Color = ArtStyle3D.PALETTE.wood_dark
	var rock: Color = ArtStyle3D.PALETTE.steel
	var snow: Color = MapTheme3D.cover(ArtStyle3D.PALETTE.snow_shadow.lerp(ArtStyle3D.PALETTE.snow, 0.35))
	var team := ArtStyle3D.team_color(_team)

	# Rock outcrop behind the mouth, with snow lying on its crown.
	_add_body(_make_outcrop(1.0, 0.0), rock)
	_add_body(_make_outcrop(0.66, 0.05), snow)
	for boulder: Vector3 in [Vector3(-0.42, 0.11, 0.2), Vector3(0.44, 0.09, 0.16), Vector3(0.36, 0.06, 0.34)]:
		var stone := ArtStyle3D.make_cylinder(boulder.y * 1.5, boulder.y * 1.5, rock, 5,
			Vector3(boulder.x, boulder.y * 0.6, boulder.z))
		(stone.mesh as CylinderMesh).top_radius = boulder.y * 0.6
		stone.rotation = Vector3(0.2, boulder.x * 9.0, 0.15)
		_add_body(stone, rock.darkened(0.12))

	# Everything on the portal plane shares the leaning frame.
	var frame := Node3D.new()
	frame.name = "PortalFrame"
	frame.position = PORTAL_FOOT
	frame.rotation.x = -PORTAL_LEAN
	add_child(frame)
	_add_body(ArtStyle3D.make_box(Vector3(0.36, 0.46, 0.03), Color.BLACK,
		Vector3(0.0, 0.23, -0.01)), Color("#06080C"), frame)
	for side: float in [-1.0, 1.0]:
		_add_body(ArtStyle3D.make_box(Vector3(0.075, 0.52, 0.09), wood, Vector3(side * 0.2, 0.25, 0.03)), wood, frame)
		# Second timber set, receding into the dark.
		_add_body(ArtStyle3D.make_box(Vector3(0.035, 0.38, 0.02), wood_dark, Vector3(side * 0.125, 0.19, 0.012)), wood_dark, frame)
		# Diagonal knee braces.
		var brace := ArtStyle3D.make_box(Vector3(0.035, 0.17, 0.045), wood_dark, Vector3(side * 0.13, 0.42, 0.03))
		brace.rotation.z = -side * 0.8
		_add_body(brace, wood_dark, frame)
	_add_body(ArtStyle3D.make_box(Vector3(0.25, 0.03, 0.02), wood_dark, Vector3(0.0, 0.37, 0.012)), wood_dark, frame)
	_add_body(ArtStyle3D.make_box(Vector3(0.58, 0.09, 0.11), wood, Vector3(0.0, 0.52, 0.035)), wood, frame)
	_add_body(ArtStyle3D.make_box(Vector3(0.54, 0.035, 0.1), snow, Vector3(0.0, 0.575, 0.03)), snow, frame)
	# Team nameboard across the lintel, the ownership read at any zoom.
	_add_body(ArtStyle3D.make_box(Vector3(0.26, 0.075, 0.03), team, Vector3(0.0, 0.52, 0.1)), team, frame)

	_build_portal_rails(wood_dark)
	if ArtStyle3D.detail_enabled():
		_build_minecart(Vector3(0.0, 0.0, 0.5))
		_build_portal_lamp(Vector3(0.3, 0.0, 0.3))


func _build_portal_rails(wood_dark: Color) -> void:
	for i in range(5):
		_add_body(ArtStyle3D.make_box(Vector3(0.24, 0.02, 0.035), wood_dark,
			Vector3(0.0, 0.012, 0.22 + i * 0.1)), wood_dark)
	for side: float in [-1.0, 1.0]:
		_add_body(ArtStyle3D.make_box(Vector3(0.018, 0.025, 0.5), ArtStyle3D.PALETTE.steel,
			Vector3(side * 0.075, 0.032, 0.42)), ArtStyle3D.PALETTE.steel)


func _build_minecart(at: Vector3) -> void:
	var steel: Color = ArtStyle3D.PALETTE.steel
	var coal: Color = ArtStyle3D.PALETTE.coal
	var ore: Color = ArtStyle3D.PALETTE.ore_bright
	_add_body(ArtStyle3D.make_box(Vector3(0.17, 0.1, 0.22), steel, at + Vector3(0.0, 0.12, 0.0)), steel.darkened(0.25))
	_add_body(ArtStyle3D.make_box(Vector3(0.19, 0.022, 0.24), steel, at + Vector3(0.0, 0.175, 0.0)), steel)
	for x: float in [-1.0, 1.0]:
		for z: float in [-1.0, 1.0]:
			var wheel := ArtStyle3D.make_cylinder(0.034, 0.02, coal, 8, at + Vector3(x * 0.08, 0.055, z * 0.065))
			wheel.rotation.z = PI * 0.5
			_add_body(wheel, coal)
	# Heaped ore.
	for i in range(5):
		var chunk := ArtStyle3D.make_cone(0.045, 0.07, ore, 5,
			at + Vector3((i % 3 - 1) * 0.045, 0.205, (i / 3) * 0.08 - 0.045))
		chunk.rotation = Vector3(0.3 * (i - 2), i * 1.3, 0.2)
		_add_body(chunk, ore)


func _build_portal_lamp(at: Vector3) -> void:
	var wood_dark: Color = ArtStyle3D.PALETTE.wood_dark
	_add_body(ArtStyle3D.make_cylinder(0.018, 0.4, wood_dark, 5, at + Vector3(0.0, 0.2, 0.0)), wood_dark)
	var head_at := at + Vector3(0.0, 0.43, 0.0)
	LanternModel3D.build_cage(self, head_at)
	var head := ArtStyle3D.make_box(LanternModel3D.GLASS_SIZE, Color.WHITE, head_at)
	head.name = "PortalLamp"
	head.set_material_override(_lantern_head_material(true))
	add_child(head)
	var light := OmniLight3D.new()
	light.name = "PortalLight"
	light.light_color = ArtStyle3D.PALETTE.lamp_warm
	light.light_energy = 0.35
	light.omni_range = 1.1
	light.position = at + Vector3(-0.08, 0.42, 0.08)
	add_child(light)
	var halo := LanternModel3D.make_halo(ArtStyle3D.PALETTE.lamp_warm, 0.2, 0.45)
	halo.position = head_at
	add_child(halo)


## Faceted half-dome of rock; `reach` trims it to the crown for the snow cap.
static func _make_outcrop(reach: float, lift: float) -> MeshInstance3D:
	const RINGS := 5
	const SIDES := 11
	var rings: Array[PackedVector3Array] = []
	for ring in range(RINGS + 1):
		var r := reach * ring / RINGS
		var line := PackedVector3Array()
		for side in range(SIDES):
			var id := Vector2i(side, roundi(r * 10.0))
			var angle := TAU * (side + (ArtStyle3D.cell_hash(id, 941) - 0.5) * 0.5) / SIDES
			var wobble := 1.0 + (ArtStyle3D.cell_hash(id, 942) - 0.5) * 0.2 * r
			var rough := 1.0 if ring == 0 else 0.93 + 0.14 * ArtStyle3D.cell_hash(id, 943)
			var height := 0.56 * pow(maxf(0.0, 1.0 - r * r), 0.7) * rough
			var y := height + lift * (1.0 - r * 0.6)
			# The rock stops short of the leaning portal plane, so nothing
			# grows through the mouth.
			var front := PORTAL_FOOT.z - 0.06 + lift * 0.6 - y * tan(PORTAL_LEAN)
			line.append(Vector3(cos(angle) * r * wobble * 0.5, y, minf(sin(angle) * r * wobble * 0.42 - 0.2, front)))
		rings.append(line)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	for ring in range(RINGS):
		for side in range(SIDES):
			var next := (side + 1) % SIDES
			for v: Vector3 in [rings[ring][side], rings[ring + 1][side], rings[ring + 1][next],
					rings[ring][side], rings[ring + 1][next], rings[ring][next]]:
				st.add_vertex(v)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	return mi


# ─── Ladder: two rails + detail-gated rungs ───


func _build_ladder(s: Node2D) -> void:
	var top: Vector2 = s.get("top_position")
	var bottom: Vector2 = s.get("bottom_position")
	if bottom.y > GridWorld.CELL_SIZE:
		top.y = maxf(top.y, GridWorld.CELL_SIZE)
	var top3 := Vector3(top.x * WORLD_SCALE, 0.0, top.y * WORLD_SCALE)
	var bottom3 := Vector3(bottom.x * WORLD_SCALE, 0.0, bottom.y * WORLD_SCALE)
	var dir := bottom3 - top3
	var length := maxf(dir.length(), 0.1)
	var dir_n := dir / length if dir.length() > 0.0001 else Vector3.FORWARD
	var yaw := atan2(dir_n.x, dir_n.z)
	var wood_dark: Color = ArtStyle3D.PALETTE.wood_dark

	for side: float in [-1.0, 1.0]:
		var perp := Vector3(dir_n.z, 0.0, -dir_n.x) * side * 0.1
		var rail := ArtStyle3D.make_box(Vector3(0.05, 0.06, length + 0.08), wood_dark,
			(top3 + bottom3) * 0.5 + perp)
		rail.rotation.y = yaw
		_add_body(rail, wood_dark)
	if ArtStyle3D.detail_enabled():
		var t := 0.18
		while t < length - 0.1:
			var rung := ArtStyle3D.make_box(Vector3(0.24, 0.03, 0.03), wood_dark, top3 + dir_n * t)
			rung.rotation.y = yaw
			_add_body(rung, wood_dark)
			t += 0.3


# ─── Trap: low dark plate with a pressure-spikes hint ───


func _build_trap() -> void:
	var coal: Color = ArtStyle3D.PALETTE.coal
	_add_body(ArtStyle3D.make_box(Vector3(CELL * 0.8, 0.05, CELL * 0.8), coal, Vector3(0.0, -0.005, 0.0)), coal)
	if ArtStyle3D.detail_enabled():
		for i in range(4):
			var off := Vector2((i % 2) - 0.5, (i / 2) - 0.5) * CELL * 0.4
			_add_body(ArtStyle3D.make_cone(0.025, 0.06, ArtStyle3D.PALETTE.rock_dark, 4,
				Vector3(off.x, 0.03, off.y)), ArtStyle3D.PALETTE.rock_dark)


# ─── Damage states (towers and walls) ───


func _read_damage() -> void:
	if entity == null or not is_instance_valid(entity):
		return
	var hp_v: Variant = entity.get("hp")
	var max_v: Variant = entity.get("max_hp")
	if hp_v == null or max_v == null:
		return
	var max_hp := maxf(float(max_v), 1.0)
	var ratio := clampf(float(hp_v) / max_hp, 0.0, 1.0)
	var state := 0
	if ratio < 0.3:
		state = 2
	elif ratio < 0.6:
		state = 1
	_damage_darken = _DAMAGE_DARKEN[state]
	if _damage_pivot != null:
		_damage_pivot.rotation.z = _DAMAGE_TILTS[state] * _tilt_sign
	if _rubble != null:
		_rubble.visible = state == 2


func _on_hp_changed(_current: int, _maximum: int) -> void:
	_read_damage()
	_tint_bodies(_last_remembered, _last_built)


# ─── Construction grow ───


func _set_growing(growing: bool) -> void:
	_growing = growing
	set_process(growing)
	scale.y = _root_scale * (0.15 if growing else 1.0)


## Per-frame while unbuilt (processing is off otherwise): rise from the
## ground with the sim's build progress. Reads sim state only.
func _process(_delta: float) -> void:
	if entity == null or not is_instance_valid(entity) or not entity.has_method("is_built"):
		_set_growing(false)
		return
	if bool(entity.call("is_built")):
		_set_growing(false)
		return
	var build_time := maxf(float(entity.get("build_time")), 0.01)
	var t := clampf(float(entity.get("_build_progress")) / build_time, 0.0, 1.0)
	scale.y = _root_scale * lerpf(0.15, 1.0, t)


# ─── Refresh ───


func _tint_bodies(remembered: bool, built: bool) -> void:
	_last_remembered = remembered
	_last_built = built
	var alpha := 1.0 if built else CONSTRUCTION_ALPHA
	# _body_mats outlives _body_meshes on imported models (GLB surfaces have
	# no per-part MeshInstance3D entry here), so the material array is the loop
	# authority. albedo_color multiplies the albedo texture — tinting never
	# overwrites it.
	for i in range(_body_mats.size()):
		var c: Color = _body_colors[i]
		if remembered:
			c = c.lerp(REMEMBERED_COLOR, 0.7)
		c = c.darkened(_damage_darken)
		c = c * _reveal_mult
		c.a = alpha
		var mat := _body_mats[i]
		# refresh() runs at reconcile time (5Hz) for every structure; the
		# inputs above only change on damage/fog/construction flips, so skip
		# the writes (and the transparency shader-variant rebind) when the
		# computed state already matches.
		if mat.albedo_color != c:
			mat.albedo_color = c
		var want_transparency := BaseMaterial3D.TRANSPARENCY_DISABLED if built else BaseMaterial3D.TRANSPARENCY_ALPHA
		if mat.transparency != want_transparency:
			mat.transparency = want_transparency


## Reconcile-time refresh: fog visibility, layer visibility, construction
## alpha, damage states. underground_view is the rig's current Tab layer.
func refresh(underground_view: bool) -> void:
	if dead or entity == null or not is_instance_valid(entity):
		return
	# R3: surface structures ride the dune field (re-sampled at reconcile
	# time so a structure placed onto fresh ground follows the re-stamped
	# clearance); the stamp keeps their footing flat anyway.
	if _ground_snap and is_inside_tree():
		if _ground_terrain == null or not is_instance_valid(_ground_terrain):
			_ground_terrain = Presentation3D.terrain(get_tree())
		if _ground_terrain != null:
			var gp: Vector2 = entity.global_position
			position.y = float(_ground_terrain.call("world_height_at", gp.x * WORLD_SCALE, gp.y * WORLD_SCALE))
	var layer_ok := _underground_structure == underground_view
	# The 2D sim only flips .visible per fog on enemy buildings/traps; every
	# other enemy structure stays visible and is merely covered by the fog
	# overlay. Mirror the fog honestly here: unexplored hides, remembered
	# dims (like building.gd's gray modulate), visible shows.
	var fog_ok := true
	var remembered := false
	if _enemy and _grid != null and is_instance_valid(_grid):
		match _grid.fog_state_at(GameManager.Team.PLAYER, _cell):
			0:
				fog_ok = false
			1:
				remembered = true
	visible = layer_ok and fog_ok and entity.visible
	var built := true
	if entity.has_method("is_built"):
		built = bool(entity.call("is_built"))
		# Lantern upgrades rebuild in place: re-run the construction grow.
		if not built and not _growing:
			_set_growing(true)
	if _kind == _Kind.TOWER or _kind == _Kind.WALL:
		_read_damage()
	if _kind == _Kind.WALL and entity.has_method("get_connections"):
		# Chain change: a neighboring wall spawned or died since the last
		# reconcile — rebuild the rails; _tint_bodies below re-tints them.
		var conns: Dictionary = entity.call("get_connections")
		if conns != _wall_conns:
			_wall_conns = conns
			_rebuild_wall_links(conns)
	_tint_bodies(remembered, built)
	if _range_disc != null:
		# Live read: selection toggles and research range bonuses arrive
		# between reconciles; the radius always matches Tower.attack_range.
		_range_disc.visible = built and entity.get("selected") == true
		if _range_disc.visible:
			_range_disc.set_radius(float(entity.get("attack_range")) * WORLD_SCALE)
	if _kind == _Kind.LANTERN and _lantern_light != null:
		# Unbuilt lanterns give no light and wear a dim head. The imported
		# lamp has no separate head mesh — construction alpha from
		# _tint_bodies already fades the whole model, so only the procedural
		# head swaps its override material.
		# A remembered enemy lamp goes dark: the player knows where it stood,
		# not whether it still burns.
		var lit: bool = built and not remembered
		_lantern_light.visible = lit
		if _lantern_pool != null:
			_lantern_pool.visible = lit
		if _procedural_lantern_head and _lantern_head != null:
			(_lantern_head as MeshInstance3D).set_material_override(_lantern_head_material(built))


func _on_destroyed(_arg: Variant = null) -> void:
	dead = true
	if _faction_connected and is_instance_valid(FactionManager) \
			and FactionManager.faction_identified.is_connected(_on_faction_identified):
		FactionManager.faction_identified.disconnect(_on_faction_identified)
	_faction_connected = false
