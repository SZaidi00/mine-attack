extends GutTest

# Smoothness perf pass: the caches and throttles added to cut frame time must
# stay correct — the shared unit roster tracks spawns and deaths, research
# stat bonuses follow level changes (including direct _levels writes), the
# height-field corner memo follows revision bumps, idle scans still engage,
# and the 3D pixel budget only scales down oversized (Retina/4K) windows.

const PLAYER: int = 0
const ENEMY: int = 1

var _main: Node
var _units: Node
var _grid: GridWorld


func before_all() -> void:
	seed(12345)
	_main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_units = _main.get_node("Units")
	_grid = _main.get_node("World/GridWorld")
	_grid.set_reveal_all(PLAYER, true)
	_grid.set_reveal_all(ENEMY, true)


func after_all() -> void:
	ResearchManager.reset()
	ArtStyle3D.apply_quality(ArtStyle3D.auto_detect_quality())
	_main.free()


func _spawn(team: int, pos: Vector2, id := "swordsman") -> Unit:
	var unit: Unit = load("res://scenes/unit.tscn").instantiate()
	unit.data = load("res://scripts/resources/units/%s.tres" % id).duplicate(true)
	unit.team = team
	unit.position = pos
	_units.add_child(unit)
	return unit


# ─── Shared unit roster ───

func test_roster_tracks_spawn_and_free() -> void:
	var before: int = Unit.roster(get_tree()).size()
	var unit := _spawn(PLAYER, Vector2(-200, -40))
	assert_true(Unit.roster(get_tree()).has(unit), "a spawned unit joins the roster")
	assert_eq(Unit.roster(get_tree()).size(), before + 1)
	unit.free()
	assert_eq(Unit.roster(get_tree()).size(), before, "a freed unit leaves the roster at once")
	for u in Unit.roster(get_tree()):
		assert_true(is_instance_valid(u), "the roster never holds freed units")


func test_roster_drops_dying_units() -> void:
	var unit := _spawn(ENEMY, Vector2(200, -40))
	unit.take_damage(99999, null)
	assert_false(Unit.roster(get_tree()).has(unit), "_die() leaves the units group and the roster")
	unit.free()


func test_roster_matches_group() -> void:
	var a := _spawn(PLAYER, Vector2(-220, -40))
	var b := _spawn(ENEMY, Vector2(220, -40))
	var group := get_tree().get_nodes_in_group("units")
	assert_eq(Unit.roster(get_tree()).size(), group.size())
	for u in group:
		assert_true(Unit.roster(get_tree()).has(u))
	a.free()
	b.free()


# ─── Idle scan throttle ───

func test_idle_fighter_still_engages_after_empty_scan() -> void:
	var holder := _spawn(PLAYER, Vector2(-300, -40))
	holder._idle_scan_cooldown = 0.0
	holder._handle_idle_fighter()
	assert_gt(holder._idle_scan_cooldown, 0.0, "an empty scan arms the retry interval")
	var enemy := _spawn(ENEMY, Vector2(-290, -40))
	# Within the interval the scan is skipped...
	holder._handle_idle_fighter()
	assert_ne(holder._state, Unit.State.ATTACK, "no rescan inside the retry interval")
	# ...and once it elapses (game time, via _process) the enemy is engaged.
	for i in range(20):
		holder._process(0.02)
		if holder._state == Unit.State.ATTACK:
			break
	assert_eq(holder._target_unit, enemy, "the idle fighter engages after the interval")
	holder.free()
	enemy.free()


# ─── Research stat memo ───

func test_stat_bonus_follows_direct_level_writes() -> void:
	ResearchManager.reset()
	var base: float = ResearchManager.get_stat_bonus(PLAYER, "fighter_cdr")
	var tech_id := ""
	for id in Constants.RESEARCH_TECHS:
		var levels: Dictionary = Constants.RESEARCH_TECHS[id].levels
		if levels.get(1, {}).has("fighter_cdr"):
			tech_id = id
			break
	if tech_id == "":
		pass_test("no tech grants fighter_cdr")
		return
	ResearchManager._levels[PLAYER][tech_id] = 1
	assert_gt(ResearchManager.get_stat_bonus(PLAYER, "fighter_cdr"), base,
		"a direct _levels write invalidates the memo")
	ResearchManager._levels[PLAYER][tech_id] = 0
	assert_almost_eq(ResearchManager.get_stat_bonus(PLAYER, "fighter_cdr"), base, 0.0001)
	ResearchManager.reset()


# ─── Height-field corner memo ───

func test_height_memo_matches_uncached_and_follows_revision() -> void:
	var field := HeightField3D.new()
	field.setup(_grid)
	var cell := Vector2i(-10, GridWorld.SURFACE_TOP + 2)
	var first: float = field.height_at_cell(cell.x, cell.y)
	assert_eq(field.height_at_cell(cell.x, cell.y), first, "memoized corner is stable")
	field.set_storm_level(1.0)
	var stormy: float = field.height_at_cell(cell.x, cell.y)
	var fresh := HeightField3D.new()
	fresh.setup(_grid)
	fresh.set_storm_level(1.0)
	assert_almost_eq(stormy, fresh.height_at_cell(cell.x, cell.y), 0.000001,
		"a revision bump recomputes the corner")


# ─── 3D pixel budget ───

func test_pixel_budget_only_scales_oversized_windows() -> void:
	ArtStyle3D.apply_quality(ArtStyle3D.Quality.FANCY)
	assert_eq(ArtStyle3D.render_scale_for(Vector2i(1920, 1080)), 1.0, "1080p Fancy renders native")
	var retina: float = ArtStyle3D.render_scale_for(Vector2i(3024, 1964))
	assert_lt(retina, 1.0, "a Retina window is scaled down")
	assert_almost_eq(3024.0 * 1964.0 * retina * retina, 2560.0 * 1440.0, 2560.0 * 1440.0 * 0.01,
		"to the Fancy budget")
	ArtStyle3D.apply_quality(ArtStyle3D.Quality.POTATO)
	assert_almost_eq(ArtStyle3D.render_scale_for(Vector2i(1920, 1080)), ArtStyle3D.render_scale(), 0.0001,
		"1080p Potato keeps its preset scale")
	assert_gte(ArtStyle3D.render_scale_for(Vector2i(7680, 4320)), ArtStyle3D.MIN_RENDER_SCALE,
		"never below the readability floor")


func test_mobile_pixel_budget_is_tighter() -> void:
	var prev_quality := ArtStyle3D.quality
	ArtStyle3D.apply_quality(ArtStyle3D.Quality.STANDARD)
	PlatformInfo.mobile_override = 1
	var phone: float = ArtStyle3D.render_scale_for(Vector2i(2532, 1170))
	assert_almost_eq(2532.0 * 1170.0 * phone * phone, 1600.0 * 900.0, 1600.0 * 900.0 * 0.01,
		"a phone panel renders 3D at the mobile Standard budget")
	PlatformInfo.mobile_override = 0
	assert_gt(ArtStyle3D.render_scale_for(Vector2i(2532, 1170)), phone,
		"desktop keeps the roomier budget for the same window")
	PlatformInfo.mobile_override = -1
	ArtStyle3D.apply_quality(prev_quality)


func test_frame_caps() -> void:
	PlatformInfo.mobile_override = 1
	assert_eq(SettingsManager.foreground_max_fps(), SettingsManager.MOBILE_MAX_FPS, "phones cap at 60")
	PlatformInfo.mobile_override = 0
	assert_eq(SettingsManager.foreground_max_fps(), 0, "desktop stays uncapped (vsync paces it)")
	PlatformInfo.mobile_override = -1
	var prev_fps := Engine.max_fps
	var prev_cap: bool = SettingsManager.background_frame_cap
	SettingsManager.background_frame_cap = true
	SettingsManager._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert_eq(Engine.max_fps, SettingsManager.BACKGROUND_MAX_FPS, "background window caps at 30")
	SettingsManager._notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	assert_eq(Engine.max_fps, 0, "focus restores the uncapped rate")
	SettingsManager.background_frame_cap = false
	SettingsManager._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert_eq(Engine.max_fps, 0, "bench runs opt out")
	SettingsManager.background_frame_cap = prev_cap
	Engine.max_fps = prev_fps
