class_name WaveHelpers
extends RefCounted
## Shared wave assertions. A launched wave fighter is "marching on" a
## building when it attacks it now, or has the attack queued behind its lane
## muster move (AIWaveTactics) or pincer waypoint (AIEliteTactics).


static func marching_on(unit: Node, building: Node) -> bool:
	if unit.get("_target_building") == building:
		return true
	for order: Dictionary in unit.get("_order_queue"):
		if String(order.get("type", "")) == "attack_building" and order.get("target") == building:
			return true
	return false
