extends Node

## PLAYER is always the side the human is on. Which sides are in the match is
## `teams`; never assume there are exactly two.
enum Team { PLAYER, ENEMY, THIRD, FOURTH }
enum Difficulty { EASY, NORMAL, HARD, NIGHTMARE, GODLY }

# AI difficulty modifiers, keyed by Difficulty. Fair-play rule (EASY through
# NIGHTMARE): multipliers modify rates, never rules — the AI uses identical
# unit stats and population cap. GODLY deliberately abandons fair play: it
# gets every smart behavior plus openly stacked rates (2.5x income, 55%
# faster training, near-constant aggression) to win by any means.
#   coin:          multiplier on AI deposit income.
#   train_time:    multiplier on AI training durations (lower = faster).
#   upgrade_speed: multiplier on the AI economy decision rate.
#   push_ratio / defend_ratio: fighter-count ratios for the aggression level.
#   retaliation:   chance a damaged AI sieger peels off to fight back.
#   smarts:        behavior tier (0-5) gating the AI's smart behaviors —
#                  1: focus-fire defense + wounded retreat,
#                  (EASY: none of them; also the 1-crawler guard + 1 engineer)
#                  2: + counter-attack windows, miner raids, wave hunting and
#                     retreat, counter-composition army mix, scouting, weather
#                     strikes, crawler raids (NORMAL; no row uses tier 1 — only
#                     adaptive smoothing passes through it),
#                  3: HARD — + a second engineer, bigger/more frequent raids,
#                     snowstorm strikes timed for the storm's end,
#                  4: NIGHTMARE — + threat-priority focus fire, pincer waves,
#                  5: GODLY — + reinforcements stream into live waves, intel
#                     refreshed twice as often (AIEliteTactics owns 3-5).
#   wave:          attack-tempo multiplier (lower = earlier, more frequent
#                  waves); scales the wave size thresholds and the wave tick.
#   snowstorm_speed:   surface movement multiplier during snowstorms (lower on
#                  harder difficulties; the Arctic Training research can raise it).
#   snowstorm_interval: multiplier on the random snowstorm scheduling interval
#                  (lower = more frequent storms on harder difficulties).
#   snowstorm_damage:  multiplier on exposure damage dealt by active snowstorms
#                  (higher on harder difficulties).
const DIFFICULTY_MODIFIERS: Dictionary = {
	Difficulty.EASY: { "coin": 0.9, "train_time": 1.0, "upgrade_speed": 0.8, "push_ratio": 1.8, "defend_ratio": 0.8, "retaliation": 0.35, "smarts": 0, "wave": 1.15, "snowstorm_speed": 0.9, "snowstorm_interval": 1.2, "snowstorm_damage": 0.8, "volcano_interval": 1.25, "volcano_damage": 0.75, "volcano_duration": 0.9, "volcano_meteor_rate": 0.75 },
	Difficulty.NORMAL: { "coin": 1.3, "train_time": 0.95, "upgrade_speed": 1.15, "push_ratio": 1.4, "defend_ratio": 0.5, "retaliation": 0.6, "smarts": 2, "wave": 1.0, "snowstorm_speed": 0.8, "snowstorm_interval": 1.0, "snowstorm_damage": 1.0, "volcano_interval": 1.0, "volcano_damage": 1.0, "volcano_duration": 1.0, "volcano_meteor_rate": 1.0 },
	Difficulty.HARD: { "coin": 1.55, "train_time": 0.8, "upgrade_speed": 1.45, "push_ratio": 1.2, "defend_ratio": 0.35, "retaliation": 0.8, "smarts": 3, "wave": 0.85, "snowstorm_speed": 0.6, "snowstorm_interval": 0.8, "snowstorm_damage": 1.3, "volcano_interval": 0.8, "volcano_damage": 1.3, "volcano_duration": 1.15, "volcano_meteor_rate": 1.25 },
	Difficulty.NIGHTMARE: { "coin": 1.9, "train_time": 0.65, "upgrade_speed": 1.8, "push_ratio": 1.1, "defend_ratio": 0.2, "retaliation": 1.0, "smarts": 4, "wave": 0.7, "snowstorm_speed": 0.5, "snowstorm_interval": 0.65, "snowstorm_damage": 1.6, "volcano_interval": 0.65, "volcano_damage": 1.65, "volcano_duration": 1.25, "volcano_meteor_rate": 1.45 },
	Difficulty.GODLY: { "coin": 2.5, "train_time": 0.45, "upgrade_speed": 2.5, "push_ratio": 1.0, "defend_ratio": 0.15, "retaliation": 1.0, "smarts": 5, "wave": 0.55, "snowstorm_speed": 0.5, "snowstorm_interval": 0.5, "snowstorm_damage": 2.0, "volcano_interval": 0.55, "volcano_damage": 2.0, "volcano_duration": 1.35, "volcano_meteor_rate": 1.6 },
}

# AI openers: one is rolled per real match (main_menu Play, restart, Play
# Again) so two matches never play out identically. Faction-flavored weights
# (Brute rushes, Arcane turtles into tech, Industrial booms) lean the roll
# without making it deterministic. "balanced" is the neutral default tests
# rely on — the opener only changes when roll_ai_opener() runs.
#   wave_threshold_mult: scales the wave size thresholds (rush marches with
#                        smaller armies, boom/turtle mass longer).
#   miner_delta:         shifts the miner training quota (boom expands first).
#   tower_first:         turtle openers build towers before lantern upgrades.
#   logger_share:        part of the crew that chops timber. Rushers want
#                        gold for bodies, turtles want walls and towers.
const AI_OPENERS: Dictionary = {
	"balanced": { "wave_threshold_mult": 1.0, "miner_delta": 0, "tower_first": false, "logger_share": 0.28 },
	"rush": { "wave_threshold_mult": 0.7, "miner_delta": -1, "tower_first": false, "logger_share": 0.18 },
	"boom": { "wave_threshold_mult": 1.2, "miner_delta": 2, "tower_first": false, "logger_share": 0.25 },
	"turtle": { "wave_threshold_mult": 1.3, "miner_delta": 0, "tower_first": true, "logger_share": 0.38 },
}
const _AI_OPENER_WEIGHTS: Dictionary = {
	"": { "balanced": 25, "rush": 25, "boom": 25, "turtle": 25 },
	"brute": { "balanced": 25, "rush": 45, "boom": 10, "turtle": 20 },
	"arcane": { "balanced": 20, "rush": 15, "boom": 25, "turtle": 40 },
	"industrial": { "balanced": 25, "rush": 20, "boom": 45, "turtle": 10 },
	"wild": { "balanced": 35, "rush": 20, "boom": 25, "turtle": 20 },
}

const COLOR_PLAYER: Color = Color("#3B82F6")
const COLOR_ENEMY: Color = Color("#B91C1C")
const COLOR_THIRD: Color = Color("7b3fc4")
const COLOR_FOURTH: Color = Color("2e9e44")
const COLOR_ICE: Color = Color("#DCECF5")
const COLOR_STEEL: Color = Color("#5A6570")
const COLOR_RUST: Color = Color("#C45C26")
const COLOR_DEEP_ICE: Color = Color("#3E5A6E")
const COLOR_SHADOW: Color = Color("#1E252B")
const COLOR_DIRT_1: Color = Color("#8B6F47")
const COLOR_DIRT_2: Color = Color("#6B5637")
const COLOR_DIRT_3: Color = Color("#4A3B26")

signal game_over(winner: Team)

var game_active: bool = true
var match_time: float = 0.0
# AI difficulty for the current match. Set from the debug dropdown (Phase 6)
# or the main menu (Phase 7); survives reset() so Play Again keeps the choice.
var difficulty: Difficulty = Difficulty.NORMAL
# Adaptive difficulty smoothing (opt-in from the main menu): when on, the AI's
# smoothing evaluator nudges _difficulty_offset mid-match to keep the match
# close. Survives reset() like the difficulty pick itself.
var adaptive_difficulty: bool = false
# Mid-match smoothing offset, in tier steps (-1 = one tier easier, +1 = one
# tier harder, fractional = interpolated between adjacent tier rows). Clamped
# to [-1, 1]; 0 = the chosen tier exactly. Reset per match.
var _difficulty_offset: float = 0.0
# Interpolated-modifier cache (get_difficulty_modifiers is called every frame
# for wave/economy ticks); rebuilt only when difficulty or the offset changes.
var _cached_modifiers: Dictionary = {}
var _cached_modifiers_key: String = ""
# Player-chosen game speed (1x/2x/3x/5x/10x). Like difficulty, survives reset()
# so Play Again keeps the choice. The win slow-mo overrides it temporarily.
var game_speed: float = 1.0
# The AI's opener for the current match (key into AI_OPENERS). "balanced" is
# the neutral default; real matches reroll it via roll_ai_opener().
var ai_opener: String:
	get: return openers[Team.ENEMY]
	set(value): openers[Team.ENEMY] = value
## Every side's opener; ai_opener and friendly_opener name two of them.
var openers: Dictionary = {Team.PLAYER: "balanced", Team.ENEMY: "balanced", Team.THIRD: "balanced", Team.FOURTH: "balanced"}
# Map seed for the next/current match. -1 means "roll a fresh seed when the
# match scene loads". A user-typed seed sets map_seed_locked so Play Again
# replays the same map; unlocked matches re-roll per match (see hud.gd).
var map_seed: int = -1
var map_seed_locked: bool = false
# Launch intent for the next scene load, not per-match state: which world
# profile the sim applies in main.gd's _enter_tree — "wide" (the 141x32
# authored 3D mountain valley), "round" (three or four sides, RoundMap) or "legacy" (the
# 81x1 main-style 2D board). The main
# menu's Play flow and the capture driver set it right before changing scene;
# reset() intentionally preserves it so the suite defaults stay wide.
var world_profile_request: String = "wide"
# Launch intent: when true, main.gd rolls each side's HQ and mine entrance
# position from the map seed (MapDefinition.randomized). The main menu's Play
# flow turns it on; the default keeps tests and captures on the fixed layout.
var random_layout_request: bool = false
# Cosmetic 3D map theme for the next 3D shell launch ("random" or a
# MapTheme3D id), same launch-intent rules as world_profile_request. The
# default keeps tests and captures on the stock Frostpine look.
var map_theme_request: String = "frostpine"
# Endless mode (main-menu pick): a grace period with no enemy aggression, then
# endless escalating waves until the player's base falls. Survives reset() like
# the difficulty pick so Play Again replays the same mode.
var endless_mode: bool = false
# Per-match endless state, driven by EndlessDirector and cleared by reset().
var endless_grace_active: bool = false
var endless_wave: int = 0
var endless_survived: float = 0.0
# First-person mode (main-menu pick): the player walks the map as one unit
# while an AI commander runs EACH side (FirstPersonDirector). Survives reset()
# like endless_mode so Play Again replays the same mode.
var first_person_mode: bool = false
# The PLAYER-side commander's opener in first-person mode (ai_opener stays the
# enemy's); rolled together with it by roll_ai_opener().
var friendly_opener: String:
	get: return openers[Team.PLAYER]
	set(value): openers[Team.PLAYER] = value
# War clock level (0-4, WarClock.Phase), driven by FirstPersonDirector and
# cleared by reset(). 0 everywhere else, so other modes never escalate.
var war_level: int = 0
# Soft pause (separate from the tree-pausing pause menu): a temporary 0x speed
# the player can toggle from the HUD without bringing up the exit menu. It is
# cleared on match reset so Play Again does not start paused.
var soft_paused: bool = false
# Slow-mo end time (Time.get_ticks_msec()) after a win; -1 = not in slow-mo.
var _slowmo_end_msec: int = -1
# Hit-stop end time (Time.get_ticks_msec()) after a signature impact (Brute
# dragon Crush); -1 = no hit-stop. Kept separate from the win slow-mo so the
# two never restore over each other.
var _hitstop_end_msec: int = -1


## Match time in milliseconds. Units time their retries with this, not with the
## real clock, so they behave the same at every game speed and while paused.
func game_msec() -> int:
	return roundi(match_time * 1000.0)


func _process(delta: float) -> void:
	if game_active:
		match_time += delta
	if _slowmo_end_msec >= 0 and Time.get_ticks_msec() >= _slowmo_end_msec:
		_slowmo_end_msec = -1
		Engine.time_scale = 0.0 if soft_paused else game_speed
	elif _hitstop_end_msec >= 0 and Time.get_ticks_msec() >= _hitstop_end_msec:
		_hitstop_end_msec = -1
		# A kill can land mid-hit-stop and hand the time scale to the win
		# slow-mo — never restore over it.
		if _slowmo_end_msec < 0:
			Engine.time_scale = 0.0 if soft_paused else game_speed


## Brief hit-stop juice for a signature impact (Brute dragon Crush): drops
## Engine.time_scale to `scale` for `duration_sec` REAL seconds, mirroring the
## win slow-mo's wall-clock pattern. Yields to the win slow-mo entirely (a
## hit-stop during the collapse is a no-op), and an active hit-stop is only
## tightened by a new one — earliest expiry wins, so spammed Crushes can't
## stretch the freeze. Skipped under the reduced-motion accessibility setting.
func hit_stop(scale: float, duration_sec: float) -> void:
	if not game_active or Net.in_match():
		return  # online the host's clock is everybody's
	if SettingsManager.get_reduced_motion():
		return
	if _slowmo_end_msec >= 0:
		return
	var end_msec: int = Time.get_ticks_msec() + int(duration_sec * 1000.0)
	if _hitstop_end_msec >= 0 and end_msec >= _hitstop_end_msec:
		return
	_hitstop_end_msec = end_msec
	Engine.time_scale = scale


## The sides playing this match, and those already knocked out of it.
var teams: Array[Team] = [Team.PLAYER, Team.ENEMY]
var fallen_teams: Array[Team] = []
var _rivals: Dictionary = {}

# ─── Online matches (scripts/net/) ───
# All empty or default outside of one, which leaves every rule below as it is
# in single player: one human on the PLAYER side, and everybody for themselves.

## The sides people play. Everything else is run by an AI commander.
var human_teams: Array[Team] = [Team.PLAYER]
## Team -> alliance number. Sides that share a number share sight, never fight
## and win together. Empty: everybody for themselves.
var alliances: Dictionary = {}
## Team -> Difficulty of its AI commander; `difficulty` where nothing is set.
var side_difficulty: Dictionary = {}
## Team -> name shown for it ("" or missing: the side's color).
var side_names: Dictionary = {}
## The layout for the next "round" match, instead of rolling one from the seed.
## Online: four places whoever plays, handed out by the host.
var round_map_request: RoundMap = null
## True on a machine that only shows a match simulated elsewhere (NetReplica):
## units, keeps, weather and money then follow the host and decide nothing.
var is_replica: bool = false


## True for a side and itself, and for sides in one alliance.
func are_allied(a: int, b: int) -> bool:
	return a == b or (not alliances.is_empty() and alliances.has(a) and alliances.get(a) == alliances.get(b, -1))


## `team` and everybody allied with it, itself first, fallen sides included.
func allies_of(team: Team) -> Array[Team]:
	var out: Array[Team] = [team]
	if not alliances.is_empty():
		for other in teams:
			if other != team and are_allied(team, other):
				out.append(other)
	return out


## Sets who plays the next match. `count` sides, numbered from 0 (PLAYER).
func set_online_sides(count: int) -> void:
	world_profile_request = "round"
	teams = []
	for side in range(clampi(count, 2, 4)):
		teams.append(side as Team)
	_reset_match_state()


## Back to single player.
func clear_online() -> void:
	human_teams = [Team.PLAYER]
	alliances.clear()
	side_difficulty.clear()
	side_names.clear()
	round_map_request = null
	is_replica = false


## Everyone `team` fights: all sides still standing that are not its allies.
func enemies_of(team: Team) -> Array[Team]:
	var out: Array[Team] = []
	for other in teams:
		if not are_allied(other, team) and not other in fallen_teams:
			out.append(other)
	return out


## The one opponent an AI marches on and measures itself against. With more than
## one that is its commander's choice (AIRival).
func rival_of(team: Team) -> Team:
	var enemies: Array[Team] = enemies_of(team)
	if _rivals.get(team, team) in enemies:
		return _rivals[team]
	return enemies[0] if not enemies.is_empty() else team


func set_rival(team: Team, rival: Team) -> void:
	_rivals[team] = rival


func team_color(team: Team) -> Color:
	return [COLOR_PLAYER, COLOR_ENEMY, COLOR_THIRD, COLOR_FOURTH][team]


## Whose 2D drawings a side uses. Only two sets exist; every side but the
## player's looks hostile, and the 3D view recolors the others.
func art_side(team: Team) -> Team:
	return Team.PLAYER if team == Team.PLAYER else Team.ENEMY


## Scene-tree group of a side's units, also its key in match logs.
func team_key(team: Team) -> String:
	return ["player", "enemy", "third", "fourth"][team]


## All units hostile to `team`, dead ones included.
func get_enemy_units(team: Team) -> Array[Node]:
	var out: Array[Node] = []
	for other in teams:
		if not are_allied(other, team):
			out.append_array(get_tree().get_nodes_in_group(team_key(other)))
	return out


## How many units one side may have at once.
func unit_limit() -> int:
	return Constants.MAX_UNITS if teams.size() < 4 else Constants.MAX_UNITS_FOUR_SIDES


## A fresh dictionary holding `value` for every side; containers are copied.
func per_team(value: Variant) -> Dictionary:
	var out: Dictionary = {}
	for team in teams:
		out[team] = value.duplicate(true) if value is Array or value is Dictionary else value
	return out


## A keep fell: that side is out, and the last one standing wins. Allies win
## together; the side named as the winner is one that still stands.
func eliminate(team: Team) -> void:
	if not game_active or team in fallen_teams:
		return
	fallen_teams.append(team)
	var standing: Array[Team] = teams.filter(func(t: Team) -> bool: return not t in fallen_teams)
	if not standing.is_empty() and standing.all(func(t: Team) -> bool: return are_allied(t, standing[0])):
		declare_winner(standing[0])


func declare_winner(winner: Team) -> void:
	if not game_active:
		return
	game_active = false
	# Cinematic slow-mo under the building collapse; restored after 1 real
	# second (wall clock, so it is independent of the time scale itself).
	Engine.time_scale = 0.3
	_slowmo_end_msec = Time.get_ticks_msec() + 1000
	game_over.emit(winner)


## Resets all per-match autoload state two frames after the caller's scene
## switch has completed. Resetting BEFORE the switch (while the old scene is
## still alive) emits EconomyManager/ResearchManager signals whose listeners
## queue deferred calls onto nodes the switch then frees mid-flush — which
## segfaulted macOS release builds on Quit to Menu / Restart.
## Difficulty and faction picks survive, as with the individual resets.
func reset_after_scene_switch() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	_reset_match_state()
	roll_ai_opener()


func _reset_match_state() -> void:
	reset()
	FactionManager.reset()
	EconomyManager.reset()
	ResearchManager.reset()
	WeatherManager.reset()
	AIBeliefSystem.reset()


## Rolls the AI's opener for a new match, weighted by the enemy faction's
## personality (Brute rushes, Arcane turtles, Industrial booms). Called from
## the main menu's Play flow and after every restart/quit scene switch, so no
## two matches play out identically; tests keep the "balanced" default.
func roll_ai_opener() -> void:
	for team in teams:
		if is_ai_team(team):
			openers[team] = _roll_opener_for(team)
	DebugLog.log_command("GameManager", "roll_ai_opener", ai_opener)


func _roll_opener_for(team: Team) -> String:
	var faction: FactionData = FactionManager.get_faction(team)
	var faction_id: String = faction.faction_id if faction != null else ""
	var weights: Dictionary = _AI_OPENER_WEIGHTS.get(faction_id, _AI_OPENER_WEIGHTS[""])
	var total: int = 0
	for w in weights.values():
		total += int(w)
	var roll: int = randi() % total
	for opener_id in weights:
		roll -= int(weights[opener_id])
		if roll < 0:
			return opener_id
	return "balanced"


## The opener a team's commander is playing.
func get_ai_opener(team: Team = Team.ENEMY) -> String:
	return openers[team]


## The active opener's effect table (see AI_OPENERS).
func get_ai_opener_data(team: Team = Team.ENEMY) -> Dictionary:
	return AI_OPENERS.get(get_ai_opener(team), AI_OPENERS["balanced"])


## True when an AI commander runs this team: every side no person plays, and
## the player's own side too in first-person mode. Rate scaling (income, training,
## retaliation) keys off this so two commanders fight on equal terms.
func is_ai_team(team: Team) -> bool:
	return not team in human_teams or first_person_mode


func reset() -> void:
	game_active = true
	fallen_teams.clear()
	_rivals.clear()
	match_time = 0.0
	_slowmo_end_msec = -1
	_hitstop_end_msec = -1
	soft_paused = false
	Engine.time_scale = game_speed
	_difficulty_offset = 0.0
	_cached_modifiers_key = ""
	endless_grace_active = false
	endless_wave = 0
	endless_survived = 0.0
	war_level = 0
	# Note: difficulty, adaptive_difficulty and game_speed are intentionally
	# kept so Play Again preserves all three choices. soft_paused is cleared so
	# Play Again never starts in a paused state. world_profile_request is launch
	# intent (set by the menu/capture entry points), likewise not per-match
	# state, so reset() leaves it alone too.


## Sets the player-chosen game speed. The value is always stored (so the win
## slow-mo and reset() restore it), but only applied live outside the slow-mo.
## Selecting a speed also clears a temporary soft pause.
func set_game_speed(speed: float) -> void:
	game_speed = speed
	DebugLog.log_command("GameManager", "set_game_speed", "%.2fx" % speed)
	if game_active and _slowmo_end_msec < 0:
		soft_paused = false
		Engine.time_scale = speed


## Toggles a temporary 0x pause without showing the pause menu. Cleared by
## selecting any speed, by reset(), or by toggling it off again.
func set_soft_paused(paused: bool) -> void:
	soft_paused = paused
	DebugLog.log_command("GameManager", "set_soft_paused", str(soft_paused))
	if game_active and _slowmo_end_msec < 0:
		Engine.time_scale = 0.0 if soft_paused else game_speed


func set_difficulty(d: Difficulty) -> void:
	difficulty = d
	DebugLog.log_command("GameManager", "set_difficulty", Difficulty.keys()[d])


## Enables/disables adaptive difficulty smoothing for the match (main-menu
## checkbox). When on, the AI's smoothing evaluator nudges the difficulty
## offset mid-match; when off the offset stays 0 and tiers behave as before.
func set_adaptive_difficulty(on: bool) -> void:
	adaptive_difficulty = on
	DebugLog.log_command("GameManager", "set_adaptive_difficulty", str(on))


## Pins the map seed for the next match (main-menu seed field). Locked seeds
## replay the same map on Play Again; unlocked matches re-roll per match.
func set_map_seed(s: int) -> void:
	map_seed = s
	map_seed_locked = true
	DebugLog.log_command("GameManager", "set_map_seed", str(s))


## Back to rolling a fresh, randomly generated map per match.
func clear_map_seed() -> void:
	map_seed = -1
	map_seed_locked = false
	DebugLog.log_command("GameManager", "clear_map_seed", "random")


## Sets the world-profile launch intent for the next scene load (main menu
## Play, capture driver). Only "wide"/"legacy" are meaningful; anything else
## falls back to "wide" so a bad request can never select a nonexistent map.
## Picks Endless mode (true) or a standard match (false) for the next Play.
func set_endless_mode(on: bool) -> void:
	endless_mode = on
	DebugLog.log_command("GameManager", "set_endless_mode", str(on))


## Picks first-person mode (true) for the next Play.
func set_first_person_mode(on: bool) -> void:
	first_person_mode = on
	DebugLog.log_command("GameManager", "set_first_person_mode", str(on))


func set_map_theme_request(request: String) -> void:
	map_theme_request = request
	DebugLog.log_command("GameManager", "set_map_theme_request", request)


func set_random_layout_request(on: bool) -> void:
	random_layout_request = on
	DebugLog.log_command("GameManager", "set_random_layout_request", str(on))


## `side_count` only matters for "round".
func set_world_profile_request(request: String, side_count: int = 3) -> void:
	world_profile_request = request if request in ["legacy", "round"] else "wide"
	var sides: int = teams.size()
	teams = [Team.PLAYER, Team.ENEMY]
	if world_profile_request == "round":
		for side in range(2, clampi(side_count, 3, 4)):
			teams.append(side as Team)
	if teams.size() != sides:
		_reset_match_state()  # every manager keeps books per side
	DebugLog.log_command("GameManager", "set_world_profile_request", world_profile_request)


## Mid-match smoothing offset in tier steps (see _difficulty_offset).
func get_difficulty_offset() -> float:
	return _difficulty_offset


## Nudges the smoothing offset by `delta` tier steps, clamped to [-1, 1]
## (one tier either side of the chosen difficulty). Called by the AI's
## smoothing evaluator (ai_difficulty_smoothing.gd) when adaptive difficulty
## is on; no-ops at the clamp so spamming nudges can't escape the bounds.
func nudge_difficulty(delta: float) -> void:
	var clamped: float = clampf(_difficulty_offset + delta, -1.0, 1.0)
	if is_equal_approx(clamped, _difficulty_offset):
		return
	_difficulty_offset = clamped
	DebugLog.log_command(
		"GameManager",
		"nudge_difficulty",
		"%+.2f -> %.2f (%s)" % [delta, _difficulty_offset, Difficulty.keys()[difficulty].capitalize()]
	)


## `team`: the AI side asked about; without one, the match's own difficulty
## (weather). Only online matches give sides a difficulty of their own.
func get_difficulty_modifiers(team: int = -1) -> Dictionary:
	if side_difficulty.has(team):
		return DIFFICULTY_MODIFIERS[side_difficulty[team]]
	if _difficulty_offset == 0.0:
		return DIFFICULTY_MODIFIERS[difficulty]
	var key: String = "%d:%.4f" % [difficulty, _difficulty_offset]
	if key != _cached_modifiers_key:
		_cached_modifiers = _interpolate_modifiers(difficulty, _difficulty_offset)
		_cached_modifiers_key = key
	return _cached_modifiers


## Interpolates a modifier table between the rows adjacent to
## base + offset: every numeric key lerps across the fraction, so e.g. an
## offset of 0.5 on Normal halves the gap to Hard on coin, train time, wave
## tempo, and the aggression ratios. The "smarts" behavior tier is an
## integer: it lerps between the two rows' tiers and rounds, so behaviors flip
## at discrete points, never "partially". Rounding the interpolated tier (not
## the row) means the Easy(0) -> Normal(2) gap passes through tier 1 — a
## rubber-banded Normal AI sheds its advanced tactics before its basic ones
## instead of losing every behavior at once.
func _interpolate_modifiers(base: Difficulty, offset: float) -> Dictionary:
	var eff: float = clampf(float(base) + offset, 0.0, float(Difficulty.size() - 1))
	var lo: int = int(floor(eff))
	var hi: int = mini(lo + 1, Difficulty.size() - 1)
	var t: float = eff - float(lo)
	var lower: Dictionary = DIFFICULTY_MODIFIERS[lo]
	var upper: Dictionary = DIFFICULTY_MODIFIERS[hi]
	var result: Dictionary = {}
	for key in lower:
		if key == "smarts":
			continue
		result[key] = lerpf(float(lower[key]), float(upper[key]), t)
	result["smarts"] = int(round(lerpf(float(lower["smarts"]), float(upper["smarts"]), t)))
	return result


## AI deposit income multiplier (applied at the AI building's deposit point).
## First-person mode: both commanders share the tier's rate, the enemy with a
## per-difficulty edge on top, and the war clock raises both.
func get_ai_coin_multiplier(team: Team = Team.ENEMY) -> float:
	var mult: float = get_difficulty_modifiers(team).coin
	if first_person_mode:
		mult *= float(Constants.FP_WAR_INCOME_MULT[war_level])
		if team != Team.PLAYER:
			mult *= float(Constants.FP_ENEMY_INCOME_EDGE[difficulty])
	return mult


## Damage multiplier on the two keeps (first-person war clock; 1.0 elsewhere).
func get_siege_multiplier() -> float:
	return float(Constants.FP_WAR_SIEGE_MULT[war_level]) if first_person_mode else 1.0


## AI training duration multiplier (lower = faster training).
func get_ai_train_time_multiplier(team: int = Team.ENEMY) -> float:
	return get_difficulty_modifiers(team).train_time


## AI economy decision-rate multiplier (higher = faster decisions/upgrades).
func get_ai_upgrade_speed(team: int = Team.ENEMY) -> float:
	return get_difficulty_modifiers(team).upgrade_speed


## Aggression thresholds: x = push ratio, y = defend ratio (fighter counts).
func get_aggression_thresholds(team: int = Team.ENEMY) -> Vector2:
	var mods: Dictionary = get_difficulty_modifiers(team)
	return Vector2(mods.push_ratio, mods.defend_ratio)


## Per-hit chance a damaged AI sieger retaliates (see unit._maybe_retaliate).
func get_ai_retaliation_chance(team: int = Team.ENEMY) -> float:
	return get_difficulty_modifiers(team).retaliation


## AI behavior tier (0-5) gating the smart behaviors in AIController.
func get_ai_smarts(team: int = Team.ENEMY) -> int:
	return int(get_difficulty_modifiers(team).smarts)


## Attack-tempo multiplier: scales the AI's wave size thresholds and wave
## tick (lower = smaller, more frequent waves).
func get_ai_wave_multiplier(team: int = Team.ENEMY) -> float:
	return get_difficulty_modifiers(team).wave


## Surface movement multiplier during snowstorms (lower on harder difficulties).
func get_snowstorm_speed_multiplier() -> float:
	return get_difficulty_modifiers().snowstorm_speed


## Snowstorm scheduling-interval multiplier (lower = more frequent storms).
func get_snowstorm_interval_multiplier() -> float:
	return get_difficulty_modifiers().snowstorm_interval


## Snowstorm exposure-damage multiplier (higher = more damage per second).
func get_snowstorm_damage_multiplier() -> float:
	return get_difficulty_modifiers().snowstorm_damage


## Volcano scheduling-interval multiplier (lower = more frequent eruptions).
func get_volcano_interval_multiplier() -> float:
	return get_difficulty_modifiers().volcano_interval


## Volcano meteor impact and burn-damage multiplier (higher = deadlier).
func get_volcano_damage_multiplier() -> float:
	return get_difficulty_modifiers().volcano_damage


## Volcano active-duration multiplier (higher = longer eruptions).
func get_volcano_duration_multiplier() -> float:
	return get_difficulty_modifiers().volcano_duration


## Volcano meteor spawn-rate multiplier (higher = more meteors per second).
func get_volcano_meteor_rate_multiplier() -> float:
	return get_difficulty_modifiers().volcano_meteor_rate
