class_name NetProtocol
extends RefCounted

## What host and guests say to each other: one byte for the kind of message,
## then Godot values (never objects). Large ones are compressed.

## Machines only play together when this matches. Raise it with every change to
## the messages, the records, the map generation or the units' numbers.
const VERSION: int = 1
const GAME: String = "MineAttack/%d"

enum Message {
	# guest -> host
	HELLO,    # {name, faction, version}: right after joining
	CHOICE,   # {faction, alliance, ready}: a change in the lobby
	LOADED,   # {ground}: the match scene is up; hash of the generated ground
	ORDER,    # one order, see SideOrders
	# host -> guest
	LOBBY,    # {slots, you, notice}: the whole lobby
	START,    # {setup, you}: load this match
	GO,       # {}: everybody is there
	STATE,    # one network tick, see HostSync
	NOTICE,   # text to show
	OVER,     # {winner, summary}
	BACK,     # {}: the match is over for everybody, back to the lobby
}

const _COMPRESS_FROM: int = 256
const _MAX_UNPACKED: int = 1 << 23


static func game_name() -> String:
	return GAME % VERSION


static func pack(kind: Message, content: Variant = {}) -> PackedByteArray:
	var body: PackedByteArray = var_to_bytes(content)
	var head := PackedByteArray([kind, 0])
	if body.size() >= _COMPRESS_FROM:
		var small: PackedByteArray = body.compress(FileAccess.COMPRESSION_ZSTD)
		if small.size() + 4 < body.size():
			head[1] = 1
			head.resize(6)
			head.encode_u32(2, body.size())
			body = small
	head.append_array(body)
	return head


## [kind, content], or [] when it is not a message.
static func unpack(data: PackedByteArray) -> Array:
	if data.size() < 6 or data[0] >= Message.size():
		return []
	var body: PackedByteArray
	if data[1] == 1:
		var size: int = data.decode_u32(2)
		if size > _MAX_UNPACKED or data.size() < 7:
			return []
		body = data.slice(6).decompress(size, FileAccess.COMPRESSION_ZSTD)
	else:
		body = data.slice(2)
	if body.size() < 4:
		return []
	return [data[0], bytes_to_var(body)]
