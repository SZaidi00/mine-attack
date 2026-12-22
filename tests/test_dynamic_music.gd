extends GutTest

# Dynamic music: a synthesized combat percussion layer fades with a 0..1 combat
# intensity that combat pulses raise and that decays over ~4.5s; snowstorms
# duck the drums and the cave drips, and a volcano eruption ducks the drips so
# the rumble owns the low end.

const DECAY: float = 4.5


func before_each() -> void:
	WeatherManager.force_snowstorm_end()
	WeatherManager.force_volcano_end()
	AudioManager.combat_pulse(0.0)
	AudioManager._combat_intensity = 0.0


func after_all() -> void:
	WeatherManager.force_snowstorm_end()
	WeatherManager.force_volcano_end()
	AudioManager._combat_intensity = 0.0


func test_combat_pulse_raises_intensity() -> void:
	AudioManager.combat_pulse(0.7)
	assert_almost_eq(AudioManager.get_combat_intensity(), 0.7, 0.001)
	AudioManager.combat_pulse(0.4)
	assert_almost_eq(AudioManager.get_combat_intensity(), 0.7, 0.001,
		"a weaker pulse does not lower the intensity")
	AudioManager.combat_pulse(1.2)
	assert_almost_eq(AudioManager.get_combat_intensity(), 1.0, 0.001, "clamped to 1")


func test_intensity_decays_over_time() -> void:
	AudioManager.combat_pulse(1.0)
	AudioManager._tick_music(1.0)
	assert_almost_eq(AudioManager.get_combat_intensity(), 1.0 - 1.0 / DECAY, 0.01,
		"one second decays one DECAY-th")
	for i in range(10):
		AudioManager._tick_music(1.0)
	assert_almost_eq(AudioManager.get_combat_intensity(), 0.0, 0.001, "decays to zero")


func test_drum_volume_follows_intensity() -> void:
	var quiet: float = AudioManager.get_combat_drum_target_db()
	AudioManager.combat_pulse(1.0)
	var loud: float = AudioManager.get_combat_drum_target_db()
	assert_gt(loud, quiet, "full intensity targets a louder drum layer")


func test_snowstorm_ducks_drums_and_drips() -> void:
	AudioManager.combat_pulse(1.0)
	var drums_clear: float = AudioManager.get_combat_drum_target_db()
	var drips_clear: float = AudioManager.get_drips_target_db()
	WeatherManager.force_snowstorm_start()
	assert_lt(AudioManager.get_combat_drum_target_db(), drums_clear, "storm thins the drums")
	assert_lt(AudioManager.get_drips_target_db(), drips_clear, "storm thins the drips")
	WeatherManager.force_snowstorm_end()
	assert_almost_eq(AudioManager.get_combat_drum_target_db(), drums_clear, 0.001,
		"drums return when the storm passes")
	assert_almost_eq(AudioManager.get_drips_target_db(), drips_clear, 0.001,
		"drips return when the storm passes")


func test_volcano_ducks_drips_but_not_drums() -> void:
	AudioManager.combat_pulse(1.0)
	var drums_clear: float = AudioManager.get_combat_drum_target_db()
	var drips_clear: float = AudioManager.get_drips_target_db()
	WeatherManager.force_volcano_start()
	assert_lt(AudioManager.get_drips_target_db(), drips_clear, "eruption thins the drips")
	assert_almost_eq(AudioManager.get_combat_drum_target_db(), drums_clear, 0.001,
		"the drums do not fight the rumble layer-wise (drips duck instead)")
	WeatherManager.force_volcano_end()
	assert_almost_eq(AudioManager.get_drips_target_db(), drips_clear, 0.001,
		"drips return when the eruption ends")


func test_layer_volumes_ease_toward_targets() -> void:
	# The drums player exists and moves toward the target as _process runs.
	assert_not_null(AudioManager._drums_player, "combat drum layer is playing")
	for i in range(30):
		AudioManager.combat_pulse(1.0)  # pin intensity: the target itself decays
		AudioManager._tick_music(0.1)
	var target: float = AudioManager.get_combat_drum_target_db()
	assert_almost_eq(AudioManager._drums_player.volume_db, target, 1.0,
		"the drum layer eases to its target volume")


# ─── Fast-forward smoothing ───

func test_repeats_of_one_sound_are_spaced_in_real_time() -> void:
	var saved_scale := Engine.time_scale
	Engine.time_scale = 1.0
	AudioManager._last_play_msec.erase("pickaxe")
	assert_true(AudioManager._rate_allows("pickaxe"), "first swing plays")
	assert_false(AudioManager._rate_allows("pickaxe"), "an instant repeat is dropped")
	assert_true(AudioManager._rate_allows("sword"), "other sounds are unaffected")
	# 80ms ago clears the 1x gap but not the wider fast-forward gap.
	AudioManager._last_play_msec["pickaxe"] = Time.get_ticks_msec() - 80
	Engine.time_scale = 4.0
	assert_false(AudioManager._rate_allows("pickaxe"), "4x spaces repeats further apart")
	Engine.time_scale = 1.0
	assert_true(AudioManager._rate_allows("pickaxe"), "1x allows it")
	Engine.time_scale = saved_scale


func test_one_shots_duck_with_game_speed() -> void:
	var saved_scale := Engine.time_scale
	Engine.time_scale = 1.0
	assert_eq(AudioManager.speed_duck_db(), 0.0, "no duck at 1x")
	Engine.time_scale = 0.3
	assert_eq(AudioManager.speed_duck_db(), 0.0, "slow-mo is never ducked")
	Engine.time_scale = 2.0
	assert_almost_eq(AudioManager.speed_duck_db(), -3.0, 0.01)
	Engine.time_scale = 10.0
	assert_almost_eq(AudioManager.speed_duck_db(), -9.97, 0.05)
	Engine.time_scale = saved_scale


func test_voice_pool_prefers_idle_voices() -> void:
	for voice in AudioManager._pool:
		voice.stop()
	assert_eq(AudioManager._free_voice(AudioManager._pool, 5), 5, "an idle voice at the cursor is used")


func test_music_fades_ignore_time_scale() -> void:
	var saved_scale := Engine.time_scale
	Engine.time_scale = 10.0
	AudioManager.combat_pulse(1.0)
	AudioManager._last_process_usec = Time.get_ticks_usec() - 16000
	AudioManager._process(0.16)  # a 10x frame's scaled delta
	assert_gt(AudioManager.get_combat_intensity(), 0.98,
		"one real frame barely decays the combat layer, whatever the game speed")
	Engine.time_scale = saved_scale
