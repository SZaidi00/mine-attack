## Terrain3D color recipes, split out of terrain_3d.gd: per-cell colors for
## surface snow (theme, drift, roads/regions, storm snow level), underground
## strata, ore richness/depletion, lava/magma, the central wall's damage tint,
## excavated mine floors and the dune relief tint. Pure static functions —
## Terrain3D passes in its grid, map definition and snow level.
class_name TerrainPalette3D
extends RefCounted

const LAVA_COLOR := ArtStyle3D.PALETTE.lava
const MAGMA_ROCK_COLOR := ArtStyle3D.PALETTE.magma
const FRESH_ORE_COLOR := ArtStyle3D.PALETTE.rust
const SOLID_ROCK_COLOR := ArtStyle3D.PALETTE.rock_dark
const DEPLETED_ORE_COLOR := ArtStyle3D.PALETTE.wood_dark
const WALL_DAMAGED_COLOR := Color("#8E3228")
const ORE_TIER_BRIGHT := ArtStyle3D.PALETTE.ore_bright
const ORE_VEIN_MIX: float = 0.2
const FOG_VOID_TINT := ArtStyle3D.PALETTE.fog_void
const FOG_SHADOW_TINT := ArtStyle3D.PALETTE.rock_dark
const FLOOR_COLOR_SALT := 911
const ROCK_SALT := RockMesher3D.ROCK_SALT
const _DUNE_CREST := Color(1.0, 1.0, 1.0)
const _DUNE_TROUGH := Color(0.58, 0.68, 0.88)


## Dune relief tint: crests lift toward white, troughs sink toward the
## theme's trough tone.
static func dune_tint(color: Color, h: float) -> Color:
	var k := h / HeightField3D.DUNE_HEIGHT
	if k >= 0.0:
		return color.lerp(_DUNE_CREST, 0.14 * minf(k, 1.0))
	return color.lerp(MapTheme3D.tone("dune_trough", _DUNE_TROUGH), 0.30 * minf(-k / 0.55, 1.0))


## Plan 13 excavated-floor base color: the seven-layer depth mapping
## ((pos.y - 1) / 3 + 1) picks the shallow/mid/deep mine-floor token, nudged
## by a small deterministic hash so floors stay stable across rebuilds and
## pinned seeds replay identical strata.
static func floor_color(pos: Vector2i) -> Color:
	var layer := (pos.y - 1) / 3 + 1
	var base: Color
	if layer <= 2:
		base = ArtStyle3D.PALETTE.mine_floor_shallow
	elif layer <= 4:
		base = ArtStyle3D.PALETTE.mine_floor_mid
	else:
		base = ArtStyle3D.PALETTE.mine_floor_deep
	return base.lightened(ArtStyle3D.cell_hash(pos, FLOOR_COLOR_SALT) * 0.05)


static func cell_color(cell: GridWorld.Cell, pos: Vector2i, max_ore: int, snow_level: float, grid: GridWorld, map_definition: MapDefinition) -> Color:
	match cell.type:
		GridWorld.CellType.SURFACE_GROUND:
			return surface_color(pos, lerpf(0.32, 1.0, snow_level), snow_level, map_definition)
		GridWorld.CellType.DIRT:
			return dirt_color(cell.layer).lightened(ArtStyle3D.cell_hash(pos, ROCK_SALT + 4) * 0.04)
		GridWorld.CellType.ORE when pos.y < 1:
			return surface_color(pos, lerpf(0.32, 1.0, snow_level), snow_level, map_definition)
		GridWorld.CellType.ORE:
			var tier := ArtStyle3D.PALETTE.rust
			if max_ore > 0:
				tier = tier.lerp(ORE_TIER_BRIGHT, clampf(float(cell.coin_value) / float(max_ore), 0.0, 1.0) * 0.7)
			if cell.coin_value > 0:
				var frac := clampf(1.0 - float(cell.coin_remaining) / float(cell.coin_value), 0.0, 1.0)
				tier = tier.lerp(DEPLETED_ORE_COLOR, frac)
			# Veins run through the host rock; the crystals on top carry the
			# richness read (TerrainDetail3D).
			return dirt_color(cell.layer).lerp(tier, ORE_VEIN_MIX)
		GridWorld.CellType.WALL:
			if grid.is_central_wall(pos):
				return ArtStyle3D.PALETTE.steel.lerp(WALL_DAMAGED_COLOR, 1.0 - grid.get_wall_hp_ratio(pos))
			return MapTheme3D.color("night")
		GridWorld.CellType.LAVA:
			return LAVA_COLOR
		GridWorld.CellType.MAGMA_ROCK:
			return MAGMA_ROCK_COLOR
		GridWorld.CellType.FRESH_ORE:
			return FRESH_ORE_COLOR
		GridWorld.CellType.SOLID_ROCK:
			return SOLID_ROCK_COLOR
	return MapTheme3D.color("night")


## Surface cell color: open snow plus road/region tints from the map.
static func surface_color(pos: Vector2i, snow_mix: float, snow_level: float, map_definition: MapDefinition) -> Color:
	var color := surface_base_color(pos, snow_mix, snow_level)
	if map_definition == null:
		return color
	if map_definition.is_road(pos):
		return color.lerp(MapTheme3D.color("compacted_snow"), 0.6)
	var region := map_definition.region_at(pos)
	if region.is_empty():
		return color
	var tint: Color = ArtStyle3D.PALETTE.rock
	match str(region.get("recipe", "")):
		"trees":
			tint = MapTheme3D.color("pine")
		"low":
			tint = ArtStyle3D.PALETTE.wood_dark
	return color.lerp(tint, 0.12)


## Open-snow color for a surface cell before road/region tints.
static func surface_base_color(pos: Vector2i, snow_mix: float, snow_level: float) -> Color:
	var color := MapTheme3D.color("snow_shadow").lerp(MapTheme3D.color("snow"), snow_mix)
	# Natural tonal drift across the field (wind-packed patches, blue hollows)
	# so the board reads as terrain rather than a flat white plate.
	var drift := 0.5 + 0.5 * sin(pos.x * 0.41 + pos.y * 0.83) * sin(pos.x * 0.17 - pos.y * 0.57 + 1.3)
	color = color.lerp(MapTheme3D.color("snow_shadow").lerp(MapTheme3D.color("night"), 0.25), drift * 0.18 * (1.0 - snow_level))
	return color.lightened((ArtStyle3D.cell_hash(pos, 911) - 0.5) * 0.05)


static func dirt_color(layer: int) -> Color:
	return ArtStyle3D.STRATA[clampi(layer, 1, ArtStyle3D.STRATA.size()) - 1]
