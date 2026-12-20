extends GutTest

# Cosmetic map themes (MapTheme3D): five selectable looks that only recolor
# the 3D surface (palette keys, foliage, overcast mood). Gameplay never reads
# them, so these tests cover resolution, lookups, cache invalidation and the
# persisted menu pick.

var _saved_theme_setting: String


func before_all() -> void:
	_saved_theme_setting = SettingsManager.get_map_theme()


func after_each() -> void:
	MapTheme3D.apply(MapTheme3D.DEFAULT_ID)


func after_all() -> void:
	SettingsManager.set_map_theme(_saved_theme_setting)


func test_five_themes_default_first() -> void:
	var ids := MapTheme3D.ids()
	assert_eq(ids.size(), 5)
	assert_eq(ids[0], MapTheme3D.DEFAULT_ID)
	for id in ids:
		assert_ne(MapTheme3D.display_name(id), "", "%s has a menu name" % id)


func test_resolve() -> void:
	assert_eq(MapTheme3D.resolve("ashfall", 7), "ashfall", "explicit ids pass through")
	assert_eq(MapTheme3D.resolve("nonsense", 7), MapTheme3D.DEFAULT_ID, "unknown ids fall back")
	var a := MapTheme3D.resolve(MapTheme3D.RANDOM_ID, 12345)
	assert_true(MapTheme3D.THEMES.has(a), "random resolves to a real theme")
	assert_eq(MapTheme3D.resolve(MapTheme3D.RANDOM_ID, 12345), a, "same roll, same theme")
	assert_true(MapTheme3D.THEMES.has(MapTheme3D.resolve(MapTheme3D.RANDOM_ID, -3)), "negative rolls are safe")


func test_default_theme_matches_palette() -> void:
	for key in MapTheme3D.THEMED_KEYS:
		assert_eq(MapTheme3D.color(key), ArtStyle3D.PALETTE[key], "%s unchanged by default" % key)


func test_every_theme_overrides_every_themed_key() -> void:
	for id in MapTheme3D.ids():
		if id == MapTheme3D.DEFAULT_ID:
			continue
		MapTheme3D.apply(id)
		for key in MapTheme3D.THEMED_KEYS:
			assert_ne(MapTheme3D.color(key), ArtStyle3D.PALETTE[key], "%s recolors %s" % [id, key])
	MapTheme3D.apply("aurora")
	assert_eq(MapTheme3D.color("rock"), ArtStyle3D.PALETTE.rock, "unthemed keys fall back")


func test_surface_mood_merges_overrides() -> void:
	var base := {"sun_color": Color.WHITE, "sun_energy": 1.0, "grade_con": 1.0}
	assert_eq(MapTheme3D.surface_mood(base), base, "default theme keeps the stock mood")
	MapTheme3D.apply("ashfall")
	var mood := MapTheme3D.surface_mood(base)
	assert_ne(mood["sun_color"], Color.WHITE)
	assert_eq(mood["grade_con"], 1.0, "keys the theme leaves alone survive")
	assert_eq(base["sun_color"], Color.WHITE, "the shared base mood is not mutated")


func test_apply_rebakes_foliage() -> void:
	var before := Foliage3D.mesh("foliage_pine")
	MapTheme3D.apply("tundra")
	var after := Foliage3D.mesh("foliage_pine")
	assert_ne(before, after, "theme change drops the baked foliage meshes")
	assert_eq(Foliage3D.mesh("foliage_pine"), after, "and caches the rebaked one")


func test_settings_pick_is_validated() -> void:
	SettingsManager.set_map_theme("glacier")
	assert_eq(SettingsManager.get_map_theme(), "glacier")
	SettingsManager.set_map_theme("bogus")
	assert_eq(SettingsManager.get_map_theme(), MapTheme3D.RANDOM_ID)
