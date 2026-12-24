extends GutTest

# What online matches add to the shared rules: allies, more than one human side,
# a difficulty per AI side. And that none of it shows when it is not used.

const A := GameManager.Team.PLAYER
const B := GameManager.Team.ENEMY
const C := GameManager.Team.THIRD
const D := GameManager.Team.FOURTH

var _winner: int = -1


func before_each() -> void:
	_winner = -1
	GameManager.game_over.connect(_on_game_over)
	GameManager.set_online_sides(4)


func after_each() -> void:
	GameManager.game_over.disconnect(_on_game_over)
	GameManager.clear_online()
	GameManager.set_world_profile_request("wide")
	GameManager._reset_match_state()


func _on_game_over(winner: GameManager.Team) -> void:
	_winner = winner


func test_without_alliances_everybody_is_alone() -> void:
	assert_eq(GameManager.enemies_of(A), [B, C, D] as Array[GameManager.Team])
	assert_eq(GameManager.allies_of(A), [A] as Array[GameManager.Team])
	assert_false(GameManager.are_allied(B, C))
	assert_true(GameManager.are_allied(B, B))
	assert_false(GameManager.is_ai_team(A))
	assert_true(GameManager.is_ai_team(B), "in single player the others are AI")


func test_allies_do_not_fight() -> void:
	GameManager.alliances = {A: 0, B: 0, C: 1, D: 1}
	assert_eq(GameManager.enemies_of(A), [C, D] as Array[GameManager.Team])
	assert_eq(GameManager.allies_of(D), [D, C] as Array[GameManager.Team])
	assert_eq(GameManager.rival_of(B), C)
	assert_false(GameManager.are_allied(A, -1), "nobody's wall is no ally's")


func test_allies_win_together() -> void:
	GameManager.alliances = {A: 0, B: 0, C: 1, D: 1}
	GameManager.eliminate(C)
	assert_eq(_winner, -1)
	GameManager.eliminate(A)
	assert_eq(_winner, -1, "two enemies still stand")
	GameManager.eliminate(D)
	assert_eq(_winner, B)
	assert_true(GameManager.are_allied(_winner, A), "a fallen ally has won too")


func test_every_commander_has_its_own_difficulty() -> void:
	GameManager.human_teams = [A, B] as Array[GameManager.Team]
	GameManager.side_difficulty = {C: GameManager.Difficulty.EASY, D: GameManager.Difficulty.GODLY}
	assert_false(GameManager.is_ai_team(B))
	assert_eq(GameManager.get_ai_smarts(C), 0)
	assert_eq(GameManager.get_ai_smarts(D), 5)
	assert_almost_eq(GameManager.get_ai_coin_multiplier(C), 0.9, 0.001)
	assert_almost_eq(GameManager.get_ai_coin_multiplier(D), 2.5, 0.001)
	assert_lt(GameManager.get_ai_train_time_multiplier(D), GameManager.get_ai_train_time_multiplier(C))
	assert_eq(AIEliteTactics.tier(D), 5)
	var weather: Dictionary = GameManager.DIFFICULTY_MODIFIERS[GameManager.difficulty]
	assert_eq(GameManager.get_snowstorm_interval_multiplier(), weather.snowstorm_interval, "weather keeps the match's own")


func test_clear_online_leaves_nothing_behind() -> void:
	GameManager.alliances = {A: 0, B: 0}
	GameManager.human_teams = [A, B] as Array[GameManager.Team]
	GameManager.side_difficulty = {C: 0}
	GameManager.side_names = {B: "Bo"}
	GameManager.is_replica = true
	assert_eq(UIThemeTokens.rival_name(B), "Bo")
	GameManager.clear_online()
	assert_eq(GameManager.human_teams, [A] as Array[GameManager.Team])
	assert_eq(GameManager.enemies_of(A).size(), 3)
	assert_false(GameManager.is_replica)
	assert_ne(UIThemeTokens.rival_name(B), "Bo")
	assert_eq(GameManager.get_ai_smarts(C), GameManager.get_ai_smarts(B))
