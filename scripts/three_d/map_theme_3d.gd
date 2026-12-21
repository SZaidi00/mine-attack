class_name MapTheme3D
extends RefCounted
## Cosmetic map themes for the 3D presentation. A theme only recolors the
## surface world: ground (snow/snow_shadow/compacted_snow), the night sky and
## horizon tone, foliage, and the base "overcast" lighting mood. The grid,
## pathing, economy, weather and AI never read it — every theme plays the
## same board.
##
## Readers ask MapTheme3D.color(key) instead of ArtStyle3D.PALETTE[key] for
## the themed keys; unthemed keys (and the default theme) fall back to the
## palette, so the stock look is unchanged. The shell applies the theme in
## _enter_tree, before any World3D child builds meshes.

const DEFAULT_ID := "frostpine"
const RANDOM_ID := "random"
const THEMED_KEYS: Array[String] = ["snow", "snow_shadow", "compacted_snow", "night", "pine"]

const THEMES: Dictionary = {
	"frostpine": {
		"name": "Frostpine Pass",
		"blurb": "Blue-white snowfields under a cold overcast.",
		"colors": {},
		"mood": {},
	},
	"glacier": {
		"name": "Glacier Shelf",
		"blurb": "Bright, glassy ice with a high pale sun.",
		"colors": {
			"snow": Color("#EAF4FB"), "snow_shadow": Color("#9CC3DA"),
			"compacted_snow": Color("#8BA6B8"), "night": Color("#1E3346"),
			"pine": Color("#3C5F66"), "dune_trough": Color(0.55, 0.72, 0.92),
		},
		"mood": {
			"sun_color": Color("#DDEBFF"), "sun_energy": 1.12,
			"ambient_color": Color("#2C4A63"), "background_color": Color("#2A4560"),
			"fog_color": Color("#3A5874"), "grade_sat": 1.04,
		},
	},
	"ashfall": {
		"name": "Ashfall Barrens",
		"blurb": "Grey ash dunes and charred pines in a smoky dusk.",
		"colors": {
			"snow": Color("#8E8D8E"), "snow_shadow": Color("#4C4B4F"),
			"compacted_snow": Color("#5C5A5C"), "night": Color("#1C1B1E"),
			"pine": Color("#2E2A26"), "dune_trough": Color(0.34, 0.34, 0.37),
		},
		"mood": {
			"sun_color": Color("#D8C2AE"), "sun_energy": 0.9,
			"ambient_color": Color("#333033"), "background_color": Color("#221F22"),
			"fog_color": Color("#3A3536"), "fog_density": 0.026, "grade_sat": 0.82,
		},
	},
	"tundra": {
		"name": "Thawed Tundra",
		"blurb": "Late-season grass and moss breaking through old snow.",
		"colors": {
			"snow": Color("#BDB48E"), "snow_shadow": Color("#6F7454"),
			"compacted_snow": Color("#7E7458"), "night": Color("#262B24"),
			"pine": Color("#3E5232"), "dune_trough": Color(0.42, 0.47, 0.33),
		},
		"mood": {
			"sun_color": Color("#F0DDB8"), "sun_energy": 1.05,
			"ambient_color": Color("#3A4236"), "background_color": Color("#2E3530"),
			"fog_color": Color("#46503F"),
		},
	},
	"aurora": {
		"name": "Aurora Night",
		"blurb": "Moonlit snow under a green-violet polar sky.",
		"colors": {
			"snow": Color("#B8C8EC"), "snow_shadow": Color("#56688F"),
			"compacted_snow": Color("#5D6A8A"), "night": Color("#0F1428"),
			"pine": Color("#1F3640"), "dune_trough": Color(0.38, 0.42, 0.72),
		},
		"mood": {
			"sun_color": Color("#9FD8C8"), "sun_energy": 0.72,
			"ambient_color": Color("#1C2A48"), "ambient_energy": 0.75,
			"background_color": Color("#0C1226"), "fog_color": Color("#182240"),
			"grade_sat": 1.08,
		},
	},
}

static var current: String = DEFAULT_ID


## Theme ids in menu order (default first).
static func ids() -> Array[String]:
	var out: Array[String] = []
	for id: String in THEMES.keys():
		out.append(id)
	return out


static func display_name(id: String) -> String:
	if id == RANDOM_ID:
		return "Random"
	return String(THEMES.get(id, THEMES[DEFAULT_ID])["name"])


## Resolves a request ("random" or an id) into a concrete theme id. Random
## uses the given roll so callers control determinism (e.g. the map seed).
static func resolve(request: String, roll: int) -> String:
	if THEMES.has(request):
		return request
	if request == RANDOM_ID:
		var all := ids()
		return all[posmod(roll, all.size())]
	return DEFAULT_ID


static func apply(id: String) -> void:
	var next := id if THEMES.has(id) else DEFAULT_ID
	if next == current:
		return
	current = next
	# Baked foliage carries theme colors in its vertices.
	Foliage3D.clear_cache()
	TerrainDetail3D.forget_foliage_sources()


## A theme tone that isn't a palette key (e.g. "dune_trough"), with fallback.
static func tone(key: String, fallback: Color) -> Color:
	return THEMES[current]["colors"].get(key, fallback)


## Ground cover lying on structures (roof/crown/rail snow). The default
## theme keeps the stock tone; others swap in their own ground color (ash,
## old grass-flecked snow, moonlit snow).
static func cover(stock: Color) -> Color:
	if current == DEFAULT_ID:
		return stock
	return color("snow").lerp(color("snow_shadow"), 0.2)


## Themed palette lookup; falls back to ArtStyle3D.PALETTE.
static func color(key: String) -> Color:
	var colors: Dictionary = THEMES[current]["colors"]
	if colors.has(key):
		return colors[key]
	return ArtStyle3D.PALETTE[key]


## The overcast mood with this theme's overrides merged on top.
static func surface_mood(base: Dictionary) -> Dictionary:
	var mood: Dictionary = THEMES[current]["mood"]
	if mood.is_empty():
		return base
	var out := base.duplicate()
	for key: String in mood:
		out[key] = mood[key]
	return out


## Small preview swatch for menus: sky band, pines, then snow fading to its
## shadow tone. "random" shows the five themes as vertical stripes.
static func swatch_texture(id: String, size := Vector2i(36, 18)) -> ImageTexture:
	var img := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	var all := ids()
	for x in range(size.x):
		var theme_id := id
		if id == RANDOM_ID:
			theme_id = all[mini(x * all.size() / size.x, all.size() - 1)]
		for y in range(size.y):
			img.set_pixel(x, y, _swatch_pixel(theme_id, float(y) / float(size.y - 1)))
	return ImageTexture.create_from_image(img)


static func _swatch_pixel(id: String, t: float) -> Color:
	var colors: Dictionary = THEMES.get(id, THEMES[DEFAULT_ID])["colors"]
	var pick := func(key: String) -> Color: return colors.get(key, ArtStyle3D.PALETTE[key])
	if t < 0.3:
		return pick.call("night")
	if t < 0.5:
		return pick.call("pine")
	return (pick.call("snow") as Color).lerp(pick.call("snow_shadow"), (t - 0.5) * 1.6)
