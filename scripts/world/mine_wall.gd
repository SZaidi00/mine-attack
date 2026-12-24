class_name MineWall
extends RefCounted
## A wall between two mines. All its cells share one pool of hit points and
## fall together; after that tunnels can run from one mine into the other.

## The two sides it keeps apart.
var teams: Array[int] = []
var cells: Array[Vector2i] = []
var hp: int = 0
var max_hp: int = 0


func stands() -> bool:
	return hp > 0
