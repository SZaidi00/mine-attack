extends GutTest

# Recorded CC0 samples (frost_mines_assets/audio, see SOURCES.md) override
# the synthesized defaults, with random variants per key.


func test_recorded_samples_override_synth() -> void:
	for key in ["pickaxe", "sword", "coin", "click", "alarm", "ice_crack"]:
		assert_true(AudioManager.has_sample(key), "%s plays a recorded sample" % key)
		assert_false(AudioManager._streams[key] is AudioStreamWAV, "%s is no longer the synth buffer" % key)


func test_variants_are_picked() -> void:
	assert_eq((AudioManager._variants["pickaxe"] as Array).size(), 5, "five mining impacts rotate")
	var seen := {}
	for i in range(40):
		seen[AudioManager._pick_variant("pickaxe")] = true
	assert_gt(seen.size(), 1, "repeated swings don't play the identical clip")


func test_keys_without_samples_keep_synth() -> void:
	assert_false(AudioManager.has_sample("wind"), "ambience stays synthesized")
	assert_true(AudioManager._streams["wind"] is AudioStreamWAV)


func test_play_is_safe_for_every_key() -> void:
	for key in AudioManager._streams.keys():
		AudioManager.play(key, Vector2(100, -100), -40.0)
	AudioManager.play("click", Vector2.INF, -40.0)
	assert_true(true, "playing every key positionally and flat does not error")


func test_looped_ambience_sample_loops() -> void:
	assert_true(AudioManager.has_sample("volcano_rumble"), "eruption rumble is a recorded bed")
	var stream := AudioManager._streams["volcano_rumble"] as AudioStreamOggVorbis
	assert_not_null(stream)
	assert_true(stream.loop, "looped keys loop their recorded sample")
