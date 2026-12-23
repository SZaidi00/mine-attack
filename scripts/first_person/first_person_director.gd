class_name FirstPersonDirector
extends Node

## First-person mode (main-menu pick, GameManager.first_person_mode). Both
## sides are run by an AI commander; the player is one body in that war.
##
## main.gd adds this node as Main/FirstPersonDirector when the mode is on. It
## owns the match-level pieces: the second commander, the war clock, and the
## player's avatar.

var commander: AIController
var war: WarClock


func _ready() -> void:
	war = WarClock.new()
	war.name = "WarClock"
	add_child(war)
	commander = AIController.new()
	commander.name = "FriendlyCommander"
	commander.team = GameManager.Team.PLAYER
	add_child(commander)
