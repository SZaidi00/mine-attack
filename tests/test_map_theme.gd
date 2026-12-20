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


func test_swatch_textures_follow_theme_colors() -> void:
	var tex := MapTheme3D.swatch_texture("ashfall")
	assert_eq(tex.get_size(), Vector2(36, 18))
	var img := tex.get_image()
	assert_true(img.get_pixel(0, 0).is_equal_approx(MapTheme3D.THEMES.ashfall.colors.night), "sky band")
	var random := MapTheme3D.swatch_texture(MapTheme3D.RANDOM_ID).get_image()
	assert_ne(random.get_pixel(0, 17), random.get_pixel(35, 17), "random shows several themes")


func test_theme_ambience_specs_cover_every_theme() -> void:
	for id in MapTheme3D.ids():
		var s: Dictionary = ThemeAmbience3D.spec(id)
		assert_true(int(s.amount) > 0, "%s has ambient air" % id)
	assert_true(ThemeAmbience3D.storm_is_rain("tundra"))
	assert_false(ThemeAmbience3D.storm_is_rain("frostpine"))
	var p := ThemeAmbience3D.build(StandardMaterial3D.new(), GradientTexture1D.new())
	autofree(p)
	assert_eq(p.name, ThemeAmbience3D.NAME)
	assert_false(p.emitting, "built idle; Effects3D decides when it drifts")


func test_snow_overlay_only_on_themed_textured_bodies() -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = PlaceholderTexture2D.new()
	assert_false(ThemeSnowOverlay3D.attach(mat), "default theme keeps the baked snow")
	assert_null(mat.next_pass)
	MapTheme3D.apply("ashfall")
	assert_false(ThemeSnowOverlay3D.attach(StandardMaterial3D.new()), "untextured bodies skip it")
	assert_true(ThemeSnowOverlay3D.attach(mat), "themed textured body gets the overlay")
	var overlay := mat.next_pass as ShaderMaterial
	assert_not_null(overlay)
	assert_eq(overlay.get_shader_parameter("cover"), MapTheme3D.cover(Color.WHITE))
	ThemeSnowOverlay3D.set_tint(mat, Color(0.5, 0.5, 0.5, 0.4))
	assert_eq(overlay.get_shader_parameter("tint"), Color(0.5, 0.5, 0.5, 0.4), "tint follows the body")
