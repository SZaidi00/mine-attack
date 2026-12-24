extends GutTest

# The room as the host runs it, without a connection.

func before_each() -> void:
	Net.hosting = true
	Net.player_name = "Ada"
	Net.phase = Net.Phase.CONNECTING
	Net._on_room_opened("ABCDE", false)


func after_each() -> void:
	Net.slots.clear()
	Net._players.clear()
	Net.hosting = false
	Net.player_name = ""
	Net.phase = Net.Phase.OFF


func _join(peer: int, who: String = "Bo") -> int:
	Net._on_hello(peer, {"name": who, "faction": "wild"})
	return Net.slot_of(peer)


func test_a_new_room_has_the_host_and_three_free_seats() -> void:
	assert_eq(Net.phase, Net.Phase.LOBBY)
	assert_eq(Net.slots.map(func(s: Dictionary) -> String: return s.kind), ["human", "empty", "empty", "empty"])
	assert_ne(Net.start_problem(), "", "nobody to play against")


func test_two_players_start_when_the_guest_is_ready() -> void:
	var seat: int = _join(2)
	assert_eq(seat, 1)
	assert_eq(Net.slots[1].faction, "wild")
	assert_string_contains(Net.start_problem(), "Bo")
	Net._on_choice(2, {"faction": "brute", "alliance": 1, "ready": true})
	assert_eq(Net.start_problem(), "")
	assert_eq(Net.slots[1].faction, "brute")


func test_everybody_on_one_team_is_no_match() -> void:
	_join(2)
	Net._on_choice(2, {"faction": "", "alliance": 0, "ready": false})
	Net._on_choice(2, {"faction": "", "alliance": 0, "ready": true})
	assert_string_contains(Net.start_problem(), "same team")
	Net.set_slot(2, "ai", GameManager.Difficulty.HARD)
	assert_eq(Net.start_problem(), "", "two allies against one AI")
	assert_eq(Net.slots[2].difficulty, GameManager.Difficulty.HARD)


func test_line_ups() -> void:
	_join(2)
	Net.arrange("people")
	assert_eq(Net.slots.map(func(s: Dictionary) -> int: return s.alliance), [0, 0, 1, 1])
	assert_eq(Net.slots[3].kind, "ai", "free seats are filled")
	Net._on_choice(2, {"faction": "", "alliance": 0, "ready": true})
	Net.arrange("ffa")
	assert_eq(Net.slots.map(func(s: Dictionary) -> int: return s.alliance), [0, 1, 2, 3])
	assert_false(Net.slots[1].ready, "other teams have to be agreed to again")


func test_ai_makes_room_for_people() -> void:
	for seat in range(1, 4):
		Net.set_slot(seat, "ai", 1)
	assert_eq(_join(2), 1)
	assert_eq(_join(3, "Bo"), 2)
	assert_eq(Net.slots[2].name, "Bo 2", "two of the same name can be told apart")


func test_nobody_decides_for_others() -> void:
	_join(2)
	Net.choose(1, "brute", 3)
	assert_eq(Net.slots[1].faction, "wild", "the host picks for itself and the AI only")
	Net.set_slot(1, "empty")
	assert_eq(Net.slots[1].kind, "human")
	Net._on_choice(9, {"faction": "brute", "alliance": 2, "ready": true})
	assert_eq(Net.slots[0].alliance, 0, "a stranger changes nothing")


func test_rubbish_from_a_guest_is_harmless() -> void:
	Net._on_hello(2, {"name": 5, "faction": []})
	assert_eq(Net.slots[1].name, "Player")
	Net._on_choice(2, {"faction": 7, "alliance": "x", "ready": 1})
	assert_eq(Net.slots[1].faction, "")
	assert_eq(Net.slots[1].alliance, 1)
	assert_false(Net.slots[1].ready)
	assert_eq(Net.clean_name("  [b]Bo[/b]\nthe very long name of somebody"), "bBo/bthe very lo")


func test_leaving_frees_the_seat() -> void:
	_join(2)
	Net._on_guest_went(2, true)
	assert_eq(Net.slots[1].kind, "empty")


func test_the_lobby_screen_shows_the_room() -> void:
	var lobby: OnlineLobby = OnlineLobby.create()
	add_child_autofree(lobby)
	lobby.open()
	assert_true(lobby._room.visible)
	assert_true(lobby._go_button.disabled)
	_join(2)
	Net._on_choice(2, {"faction": "wild", "alliance": 1, "ready": true})
	assert_string_contains(lobby._seats[1].who.text, "Bo")
	assert_eq(lobby._seats[1].faction.get_item_text(lobby._seats[1].faction.selected), "Wild")
	assert_true(lobby._seats[1].faction.disabled, "that is Bo's choice")
	assert_false(lobby._go_button.disabled)
