extends Node

## Procedural audio (Phase 8). The project ships no audio assets, so every SFX
## and ambient loop is synthesized at startup into an AudioStreamWAV.
## Buses: SFX (one-shots) and Ambient (wind / cave drips), both -> Master.
## Usage: AudioManager.play("pickaxe", global_position) for world sounds
## (positional, pooled) or AudioManager.play("click") for flat UI sounds.

const _MIX_RATE: int = 22050
const _POOL_SIZE: int = 12
## Fast-forward smoothing. Game speed (Engine.time_scale) multiplies how often
## the sim triggers sounds but not how long a sample lasts, so at 5x/10x the
## same pickaxe/sword/bow fires several times per real frame. Repeats of one
## sound closer than this many REAL milliseconds (x the speed, capped) are
## dropped instead of stacking or cutting each other off.
const _MIN_GAP_MSEC: int = 35
const _GAP_SPEED_CAP: float = 4.0
## One-shots lose this many dB per doubling of game speed, so a denser stream
## of hits keeps roughly the loudness it has at 1x.
const _SPEED_DUCK_DB_PER_DOUBLING: float = 3.0

var _streams: Dictionary = {}
## Recorded-sample overrides: sound key -> Array[AudioStream] of variants,
## loaded from SAMPLE_DIR (frost_mines_assets/audio/SOURCES.md lists each
## file's source and license). A key with variants plays a random one; keys
## without files keep their synthesized stream.
var _variants: Dictionary = {}
const SAMPLE_DIR: String = "res://frost_mines_assets/audio/"
const _LOOPED_KEYS: Array[String] = ["wind", "drips", "combat_drums", "storm_wind", "volcano_rumble"]
var _pool: Array[AudioStreamPlayer2D] = []
var _pool_idx: int = 0
## 3D shell pool: while main_3d is up the hidden 2D Camera2D no longer
## follows the view, so 2D panning/attenuation would be measured from a
## stale point. World sounds then play through AudioStreamPlayer3D at the
## mirrored 3D position, heard by the rig's AudioListener3D.
var _pool_3d: Array[AudioStreamPlayer3D] = []
var _pool_3d_idx: int = 0
var _last_play_msec: Dictionary = {}  # sound key -> last real start (ms)
var _last_process_usec: int = 0
const _WORLD_SCALE_3D: float = 0.01
## Sim -> 3D world units: the board is ~32 units wide and the camera sits
## ~12 units from its focus, so sounds near the view center play near full
## volume and fade out across roughly two screens.
const _UNIT_SIZE_3D: float = 9.0
const _MAX_DISTANCE_3D: float = 34.0

# Dynamic music layers (all synthesized, no assets): the calm wind/drips loops
# always run; a combat percussion loop fades in with combat intensity (pulsed
# by UnitCombat.take_damage when the player team is involved) and everything
# thins under weather so storms and eruptions still read.
const _COMBAT_DECAY_SEC: float = 4.5

var _wind_player: AudioStreamPlayer = null
var _drips_player: AudioStreamPlayer = null
var _drums_player: AudioStreamPlayer = null
## Underground depth hum: silent until the 3D underground view reports a
## depth (CaveAmbience3D -> set_cave_depth), then lower and louder deeper.
var _hum_player: AudioStreamPlayer = null
var _cave_depth: float = -1.0
var _combat_intensity: float = 0.0


## A sound at a place in the world, whether or not it is played here.
signal heard(sound: String, world_pos: Vector2, volume_db: float)


func _ready() -> void:
	# Keep ambience running while the tree is paused.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_create_buses()
	_build_streams()
	_build_pool()
	_start_ambience()


func _process(_delta: float) -> void:
	# Combat intensity decays over ~COMBAT_DECAY_SEC and every music layer
	# eases toward its (weather-ducked) target. Runs while paused, matching
	# the ambient loops. Real time, not the scaled frame delta: at 10x the
	# scaled delta made the drums pump in and out ten times too fast, and a
	# soft pause (time_scale 0) froze every fade.
	var now := Time.get_ticks_usec()
	var delta: float = 0.0 if _last_process_usec == 0 else minf((now - _last_process_usec) / 1000000.0, 0.1)
	_last_process_usec = now
	_tick_music(delta)


## Advances the combat decay and the layer fades by `delta` REAL seconds.
func _tick_music(delta: float) -> void:
	_combat_intensity = maxf(0.0, _combat_intensity - delta / _COMBAT_DECAY_SEC)
	var ease: float = 1.0 - exp(-delta * 5.0)
	if _drums_player != null:
		_drums_player.volume_db = lerpf(_drums_player.volume_db, get_combat_drum_target_db(), ease)
	if _drips_player != null:
		_drips_player.volume_db = lerpf(_drips_player.volume_db, get_drips_target_db(), ease)
	if _hum_player != null:
		_hum_player.volume_db = lerpf(_hum_player.volume_db, get_hum_target_db(), 1.0 - exp(-delta * 2.0))
		if _cave_depth >= 0.0:
			_hum_player.pitch_scale = lerpf(1.0, 0.78, _cave_depth)


# ---------- Dynamic music ----------


## Combat intensity driver: raises the intensity (0..1) toward `strength`.
## Called from combat code whenever damage involves the player team.
func combat_pulse(strength: float) -> void:
	_combat_intensity = clampf(maxf(_combat_intensity, strength), 0.0, 1.0)


func get_combat_intensity() -> float:
	return _combat_intensity


## Target volume for the combat percussion layer: full at intensity 1, silent
## floor at 0, ducked under a snowstorm so the howling wind stays on top.
func get_combat_drum_target_db() -> float:
	var db: float = lerpf(-36.0, -8.0, _combat_intensity)
	if WeatherManager.is_snowstorm_active():
		db -= 9.0
	return db


## Target volume for the cave-drips layer: thinned under both weather events —
## a snowstorm and, especially, the volcano rumble, which owns the low end.
func get_drips_target_db() -> float:
	var db: float = 0.0
	if WeatherManager.is_snowstorm_active():
		db -= 10.0
	if WeatherManager.is_volcano_active():
		db -= 12.0
	return db


## 0 (top of the mine) .. 1 (deepest layer) while the underground view is up;
## negative silences the hum.
func set_cave_depth(depth: float) -> void:
	_cave_depth = depth


## Target volume for the depth hum: silent on the surface, swelling with depth.
func get_hum_target_db() -> float:
	if _cave_depth < 0.0:
		return -60.0
	return lerpf(-24.0, -11.0, clampf(_cave_depth, 0.0, 1.0))


# ---------- Playback ----------

## Plays a one-shot. With world_pos omitted/INF the sound is flat (UI);
## otherwise it plays positionally through the rotating 2D player pool.
func play(sound: String, world_pos: Vector2 = Vector2.INF, volume_db: float = 0.0) -> void:
	if not _streams.has(sound):
		return
	if world_pos != Vector2.INF:
		heard.emit(sound, world_pos, volume_db)
	if not _rate_allows(sound):
		return
	volume_db += speed_duck_db()
	_streams[sound] = _pick_variant(sound)
	if world_pos == Vector2.INF:
		var player: AudioStreamPlayer = AudioStreamPlayer.new()
		player.stream = _streams[sound]
		player.bus = &"SFX"
		player.volume_db = volume_db
		player.finished.connect(player.queue_free)
		add_child(player)
		player.play()
		return
	if _shell_active():
		var slot3 := _free_voice(_pool_3d, _pool_3d_idx)
		var p3: AudioStreamPlayer3D = _pool_3d[slot3]
		_pool_3d_idx = (slot3 + 1) % _POOL_SIZE
		p3.stream = _streams[sound]
		p3.volume_db = volume_db
		p3.global_position = Vector3(world_pos.x * _WORLD_SCALE_3D, 0.25, world_pos.y * _WORLD_SCALE_3D)
		p3.play()
		return
	var slot := _free_voice(_pool, _pool_idx)
	var pooled: AudioStreamPlayer2D = _pool[slot]
	_pool_idx = (slot + 1) % _POOL_SIZE
	pooled.stream = _streams[sound]
	pooled.volume_db = volume_db
	pooled.global_position = world_pos
	pooled.play()


## Real-time repeat guard for one sound key; the gap widens with game speed
## (capped) because fast-forward multiplies the trigger rate.
func _rate_allows(sound: String) -> bool:
	var now := Time.get_ticks_msec()
	var speed := clampf(Engine.time_scale, 1.0, _GAP_SPEED_CAP)
	var gap := int(_MIN_GAP_MSEC * speed)
	if now - int(_last_play_msec.get(sound, -100000)) < gap:
		return false
	_last_play_msec[sound] = now
	return true


## Loudness compensation for fast-forward (0 at or below 1x).
func speed_duck_db() -> float:
	var speed := Engine.time_scale
	if speed <= 1.0:
		return 0.0
	return -_SPEED_DUCK_DB_PER_DOUBLING * log(speed) / log(2.0)


## Pool slot to use: the next idle voice from `start`, else the voice that has
## played longest (the one nearest its end), so a busy pool trims the stalest
## sound instead of restarting whichever slot round-robin lands on.
func _free_voice(pool: Array, start: int) -> int:
	var oldest := start
	var oldest_pos := -1.0
	for i in range(pool.size()):
		var idx := (start + i) % pool.size()
		var voice = pool[idx]
		if not voice.playing:
			return idx
		var pos: float = voice.get_playback_position()
		if pos > oldest_pos:
			oldest_pos = pos
			oldest = idx
	return oldest


## True while the 3D shell (main_3d) is the running scene.
func _shell_active() -> bool:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return false
	var scene := tree.current_scene
	return scene is Node3D and scene.has_node("World3D")


func _create_buses() -> void:
	for bus_name in ["SFX", "Ambient"]:
		if AudioServer.get_bus_index(bus_name) != -1:
			continue
		var idx: int = AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_send(idx, "Master")
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Ambient"), -14.0)


func _build_pool() -> void:
	for i in range(_POOL_SIZE):
		var player: AudioStreamPlayer2D = AudioStreamPlayer2D.new()
		player.bus = &"SFX"
		player.max_distance = 900.0
		add_child(player)
		_pool.append(player)
		var p3 := AudioStreamPlayer3D.new()
		p3.bus = &"SFX"
		p3.unit_size = _UNIT_SIZE_3D
		p3.max_distance = _MAX_DISTANCE_3D
		p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p3.panning_strength = 0.7
		add_child(p3)
		_pool_3d.append(p3)


func _start_ambience() -> void:
	for sound in ["wind", "drips"]:
		var player: AudioStreamPlayer = AudioStreamPlayer.new()
		player.stream = _streams[sound]
		player.bus = &"Ambient"
		add_child(player)
		player.play()
		if sound == "wind":
			_wind_player = player
		else:
			_drips_player = player
	# Combat percussion: starts inaudible and fades in with combat intensity.
	_drums_player = AudioStreamPlayer.new()
	_drums_player.stream = _streams["combat_drums"]
	_drums_player.bus = &"Ambient"
	_drums_player.volume_db = -36.0
	add_child(_drums_player)
	_drums_player.play()
	_hum_player = AudioStreamPlayer.new()
	_hum_player.stream = _streams["cave_hum"]
	_hum_player.bus = &"Ambient"
	_hum_player.volume_db = -60.0
	add_child(_hum_player)
	_hum_player.play()


# ---------- Synthesis ----------

func _build_streams() -> void:
	# Combat.
	_streams["pickaxe"] = _noise(0.07, 0.55)
	_streams["sword"] = _noise(0.09, 0.45)
	_streams["bow"] = _tone(900.0, 300.0, 0.12, 0.4, "sine")
	_streams["blast"] = _noise(0.4, 0.7)
	# Economy / UI.
	_streams["coin"] = _coin_chime()
	_streams["click"] = _tone(1400.0, 1000.0, 0.04, 0.3, "sine")
	_streams["alarm"] = _tone(620.0, 620.0, 0.18, 0.3, "square")
	_streams["sonar"] = _sonar_ping()
	# Threat alert: two bright urgent notes — sharper and higher than the
	# snowstorm "alarm" so an attack reads differently from weather.
	_streams["alert_ping"] = _alert_ping()
	# Revamp Phase 4: low rolling rumble for lava warnings and the rise.
	_streams["rumble"] = _rumble(1.6)
	# Revamp Phase 5: howling storm wind (looped while a snowstorm rages) and
	# a sharp ice crack one-shot.
	_streams["storm_wind"] = _storm_wind_loop(5.0)
	_streams["ice_crack"] = _ice_crack()
	# Volcano event: deep warning alarm, looping eruption rumble, and meteor impacts.
	_streams["volcano_warning"] = _volcano_warning()
	_streams["volcano_rumble"] = _volcano_rumble_loop(4.0)
	_streams["meteor_impact"] = _meteor_impact()
	# Ambience (looping).
	_streams["wind"] = _wind_loop(4.0)
	_streams["drips"] = _drip_loop(5.0)
	_streams["cave_hum"] = _cave_hum_loop(4.0)
	_streams["combat_drums"] = _combat_drum_loop(2.0)
	_load_sample_overrides()


## Load recorded samples over the synthesized defaults: for key "sword" the
## files sword.ogg/.wav and sword_1.ogg .. sword_9.ogg (or .wav) are variants.
func _load_sample_overrides() -> void:
	for key: String in _streams.keys():
		var found: Array[AudioStream] = []
		for suffix in [""] + range(1, 10).map(func(i: int) -> String: return "_%d" % i):
			for ext in [".ogg", ".wav"]:
				var path: String = SAMPLE_DIR + key + str(suffix) + str(ext)
				if not ResourceLoader.exists(path):
					continue
				var stream := load(path) as AudioStream
				if stream == null:
					continue
				if _LOOPED_KEYS.has(key):
					if stream is AudioStreamOggVorbis:
						(stream as AudioStreamOggVorbis).loop = true
					elif stream is AudioStreamWAV:
						var wav := stream as AudioStreamWAV
						wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
						wav.loop_begin = 0
						wav.loop_end = int(wav.get_length() * wav.mix_rate)
				found.append(stream)
		if not found.is_empty():
			_variants[key] = found
			_streams[key] = found[0]


func has_sample(sound: String) -> bool:
	return _variants.has(sound)


func _pick_variant(sound: String) -> AudioStream:
	var list: Array = _variants.get(sound, [])
	if list.size() <= 1:
		return _streams[sound]
	return list[randi() % list.size()]


func _make_stream(frames: int, bytes: PackedByteArray) -> AudioStreamWAV:
	# PackedByteArray is copy-on-write: mutating stream.data through the
	# property getter silently detaches, leaving an EMPTY buffer (which made
	# every sound silent on desktop and threw createBuffer(0 frames) on Web).
	# Always fill a local array and assign it here, exactly once.
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = _MIX_RATE
	stream.stereo = false
	stream.data = bytes
	return stream


func _new_buffer(frames: int) -> PackedByteArray:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(frames * 2)
	return bytes


func _tone(freq_start: float, freq_end: float, duration: float, volume: float, shape: String) -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * duration)
	var bytes: PackedByteArray = _new_buffer(frames)
	var phase: float = 0.0
	for i in range(frames):
		var t: float = float(i) / frames
		phase += lerpf(freq_start, freq_end, t) / _MIX_RATE
		var env: float = (1.0 - t) * (1.0 - t)
		var v: float = sin(phase * TAU)
		if shape == "square":
			v = signf(v) * 0.6
		_write_sample(bytes, i, v * env * volume)
	return _make_stream(frames, bytes)


func _noise(duration: float, volume: float) -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * duration)
	var bytes: PackedByteArray = _new_buffer(frames)
	for i in range(frames):
		var t: float = float(i) / frames
		var env: float = (1.0 - t) * (1.0 - t)
		_write_sample(bytes, i, (randf() * 2.0 - 1.0) * env * volume)
	return _make_stream(frames, bytes)


## Lava rumble (Revamp Phase 4): heavily smoothed brown noise, fading in and
## out so the one-shot doesn't click at either end.
func _rumble(duration: float) -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * duration)
	var bytes: PackedByteArray = _new_buffer(frames)
	var smoothed: float = 0.0
	for i in range(frames):
		smoothed = lerpf(smoothed, randf() * 2.0 - 1.0, 0.01)
		var env: float = minf(1.0, minf(i, frames - i) / (_MIX_RATE * 0.3))
		_write_sample(bytes, i, smoothed * 0.9 * env)
	return _make_stream(frames, bytes)


## Sonar ping (Ore Sonar scan): a bright chirp plus a softer delayed echo.
func _sonar_ping() -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * 0.7)
	var bytes: PackedByteArray = _new_buffer(frames)
	for ping in [[0.0, 0.4], [0.28, 0.18]]:
		var start_frame: int = int(_MIX_RATE * ping[0])
		var ping_frames: int = int(_MIX_RATE * 0.25)
		var phase: float = 0.0
		for i in range(ping_frames):
			var t: float = float(i) / ping_frames
			phase += lerpf(1500.0, 900.0, t) / _MIX_RATE
			_write_sample(bytes, start_frame + i, sin(phase * TAU) * (1.0 - t) * ping[1])
	return _make_stream(frames, bytes)


## Threat alert ping: two bright, urgent notes in sequence — sharper and
## higher than the snowstorm alarm so an attack on the player reads instantly
## as "under fire", not "weather coming".
func _alert_ping() -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * 0.4)
	var bytes: PackedByteArray = _new_buffer(frames)
	for ping in [[0.0, 1250.0, 0.14], [0.16, 1660.0, 0.2]]:
		var start_frame: int = int(_MIX_RATE * ping[0])
		var ping_frames: int = int(_MIX_RATE * ping[2])
		var phase: float = 0.0
		for i in range(ping_frames):
			var t: float = float(i) / ping_frames
			phase += ping[1] / _MIX_RATE
			_write_sample(bytes, start_frame + i, sin(phase * TAU) * (1.0 - t) * 0.45)
	return _make_stream(frames, bytes)


## Combat percussion loop: deep synthesized drum hits (a decaying low sine
## plus a noise thump) on a driving pattern. Fades in with combat intensity.
func _combat_drum_loop(duration: float) -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * duration)
	var bytes: PackedByteArray = _new_buffer(frames)
	# [beat offset (s), accent]: four on-beats plus two ghost off-beats.
	for hit in [[0.0, 1.0], [0.5, 0.6], [0.75, 0.45], [1.0, 0.7], [1.25, 0.45], [1.5, 0.6]]:
		_render_drum_hit(bytes, int(_MIX_RATE * hit[0]), hit[1])
	# Fade the loop seam so the wrap-around doesn't click.
	var fade_frames: int = int(_MIX_RATE * 0.08)
	for i in range(mini(fade_frames, frames / 2)):
		var g: float = float(i) / fade_frames
		bytes.encode_s16(i * 2, int(bytes.decode_s16(i * 2) * g))
		var tail_idx: int = frames - 1 - i
		bytes.encode_s16(tail_idx * 2, int(bytes.decode_s16(tail_idx * 2) * g))
	var stream: AudioStreamWAV = _make_stream(frames, bytes)
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = frames
	return stream


## One drum hit written into a loop buffer at `offset` frames: a pitch-dropping
## low sine body with a short noise snap on top, fast exponential decay.
func _render_drum_hit(bytes: PackedByteArray, offset: int, accent: float) -> void:
	var hit_frames: int = int(_MIX_RATE * 0.22)
	var phase: float = 0.0
	var noise_smoothed: float = 0.0
	for i in range(hit_frames):
		var t: float = float(i) / hit_frames
		var env: float = exp(-t * 9.0) * accent
		phase += lerpf(85.0, 48.0, t) / _MIX_RATE
		noise_smoothed = lerpf(noise_smoothed, randf() * 2.0 - 1.0, 0.3)
		_write_sample(bytes, offset + i, (sin(phase * TAU) * 0.8 + noise_smoothed * 0.25) * env * 0.5)


## Two bright sine notes in sequence (deposit chime).
func _coin_chime() -> AudioStreamWAV:
	var notes: Array = [[990.0, 0.07], [1485.0, 0.1]]
	var frames: int = int(_MIX_RATE * 0.2)
	var bytes: PackedByteArray = _new_buffer(frames)
	var offset: int = 0
	for note in notes:
		var note_frames: int = int(_MIX_RATE * note[1])
		var phase: float = 0.0
		for i in range(note_frames):
			var t: float = float(i) / note_frames
			phase += note[0] / _MIX_RATE
			_write_sample(bytes, offset + i, sin(phase * TAU) * (1.0 - t) * 0.4)
		offset += note_frames
	return _make_stream(frames, bytes)


## Storm wind (Revamp Phase 5): louder, faster-filtered noise with a slow
## howling swell, looped while a snowstorm rages.
func _storm_wind_loop(duration: float) -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * duration)
	var bytes: PackedByteArray = _new_buffer(frames)
	var smoothed: float = 0.0
	for i in range(frames):
		smoothed = lerpf(smoothed, randf() * 2.0 - 1.0, 0.008)
		var t: float = float(i) / frames
		# Two detuned slow swells read as gusting howls rather than flat noise.
		var howl: float = 0.6 + 0.25 * sin(t * TAU * 2.0) + 0.15 * sin(t * TAU * 3.7)
		# Fade the loop seam so the wrap-around doesn't click.
		var seam: float = minf(1.0, minf(i, frames - i) / (_MIX_RATE * 0.2))
		_write_sample(bytes, i, smoothed * howl * 0.9 * seam)
	var stream: AudioStreamWAV = _make_stream(frames, bytes)
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = frames
	return stream


## Ice crack (Revamp Phase 5): a sharp bright snap — a fast-decaying burst of
## high-passed noise with a falling ping on top.
func _ice_crack() -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * 0.2)
	var bytes: PackedByteArray = _new_buffer(frames)
	var prev: float = 0.0
	var phase: float = 0.0
	for i in range(frames):
		var t: float = float(i) / frames
		var env: float = (1.0 - t) * (1.0 - t)
		var white: float = randf() * 2.0 - 1.0
		var high: float = white - prev  # crude high-pass: keeps the snap bright
		prev = white
		phase += lerpf(2400.0, 500.0, t) / _MIX_RATE
		_write_sample(bytes, i, (high * 0.5 + sin(phase * TAU) * 0.35) * env * 0.6)
	return _make_stream(frames, bytes)


## Volcano warning: a deep, pulsing alarm tone — lower and more menacing than
## the snowstorm alarm.
func _volcano_warning() -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * 0.9)
	var bytes: PackedByteArray = _new_buffer(frames)
	var phase: float = 0.0
	for i in range(frames):
		var t: float = float(i) / frames
		var pulse: float = 0.5 + 0.5 * sin(t * TAU * 3.0)
		var env: float = (1.0 - t) * (1.0 - t)
		phase += lerpf(180.0, 120.0, t) / _MIX_RATE
		var v: float = sin(phase * TAU) * pulse
		_write_sample(bytes, i, v * env * 0.55)
	return _make_stream(frames, bytes)


## Volcano rumble: heavier, slower brown noise for the active eruption, looped.
func _volcano_rumble_loop(duration: float) -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * duration)
	var bytes: PackedByteArray = _new_buffer(frames)
	var smoothed: float = 0.0
	for i in range(frames):
		smoothed = lerpf(smoothed, randf() * 2.0 - 1.0, 0.005)
		var t: float = float(i) / frames
		# Slow, heavy swell so the rumble feels like a vast distant eruption.
		var swell: float = 0.7 + 0.3 * sin(t * TAU * 1.3)
		var seam: float = minf(1.0, minf(i, frames - i) / (_MIX_RATE * 0.25))
		_write_sample(bytes, i, smoothed * swell * 1.0 * seam)
	var stream: AudioStreamWAV = _make_stream(frames, bytes)
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = frames
	return stream


## Meteor impact: a short, bright explosion burst.
func _meteor_impact() -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * 0.35)
	var bytes: PackedByteArray = _new_buffer(frames)
	for i in range(frames):
		var t: float = float(i) / frames
		var env: float = (1.0 - t) * (1.0 - t)
		_write_sample(bytes, i, (randf() * 2.0 - 1.0) * env * 0.9)
	return _make_stream(frames, bytes)


## Smoothed brown-ish noise, looped: low rumbling cave wind.
func _wind_loop(duration: float) -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * duration)
	var bytes: PackedByteArray = _new_buffer(frames)
	var smoothed: float = 0.0
	for i in range(frames):
		smoothed = lerpf(smoothed, randf() * 2.0 - 1.0, 0.02)
		# Fade the loop seam so the wrap-around doesn't click.
		var seam: float = minf(1.0, minf(i, frames - i) / (_MIX_RATE * 0.2))
		_write_sample(bytes, i, smoothed * 0.5 * seam)
	var stream: AudioStreamWAV = _make_stream(frames, bytes)
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = frames
	return stream


## Mostly silence with a few bright water drips, looped.
func _drip_loop(duration: float) -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * duration)
	var bytes: PackedByteArray = _new_buffer(frames)
	var drip_times: Array = [0.4, 1.9, 3.6]
	for start_t in drip_times:
		var start_frame: int = int(_MIX_RATE * start_t)
		var drip_frames: int = int(_MIX_RATE * 0.12)
		var phase: float = 0.0
		for i in range(drip_frames):
			var t: float = float(i) / drip_frames
			phase += lerpf(1600.0, 700.0, t) / _MIX_RATE
			_write_sample(bytes, start_frame + i, sin(phase * TAU) * (1.0 - t) * 0.35)
	var stream: AudioStreamWAV = _make_stream(frames, bytes)
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = frames
	return stream


## Deep cave drone, looped: two low partials (whole cycles per loop, so the
## seam is click-free) under a slow breathing swell and a breath of rumble.
func _cave_hum_loop(duration: float) -> AudioStreamWAV:
	var frames: int = int(_MIX_RATE * duration)
	var bytes: PackedByteArray = _new_buffer(frames)
	var smoothed: float = 0.0
	for i in range(frames):
		var t: float = float(i) / _MIX_RATE
		var swell: float = 0.75 + 0.25 * sin(TAU * 0.5 * t)
		var tone: float = sin(TAU * 55.0 * t) * 0.55 + sin(TAU * 82.5 * t) * 0.25
		smoothed = lerpf(smoothed, randf() * 2.0 - 1.0, 0.006)
		var seam: float = minf(1.0, minf(i, frames - i) / (_MIX_RATE * 0.05))
		_write_sample(bytes, i, (tone * swell * 0.5 + smoothed * 0.6 * seam) * 0.8)
	var stream: AudioStreamWAV = _make_stream(frames, bytes)
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = frames
	return stream


func _write_sample(bytes: PackedByteArray, frame: int, value: float) -> void:
	if frame < 0 or frame * 2 + 1 >= bytes.size():
		return
	bytes.encode_s16(frame * 2, int(clampf(value, -1.0, 1.0) * 32767.0))
