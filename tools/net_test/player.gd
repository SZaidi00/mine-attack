extends Node

## Puts the scripted player beside the scenes, which come and go under it.

func _ready() -> void:
	var bot: Node = preload("res://tools/net_test/bot.gd").new()
	bot.name = "NetTestBot"
	get_tree().root.add_child.call_deferred(bot)
