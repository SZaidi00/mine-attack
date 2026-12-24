class_name NetLink
extends RefCounted

## The connection to the room server (tools/relay/relay.py): opens or enters a
## room, passes messages, and comes back by itself after a dropped connection.

signal room_opened(key: String, back: bool)
signal room_joined(key: String, my_id: int, back: bool)
signal failed(reason: String)              ## no room; see _REASONS for the texts
signal guest_came(id: int, back: bool)     ## host only
signal guest_went(id: int, left: bool)     ## host only
signal message(from: int, data: PackedByteArray)
signal dropped()                           ## lost the server; trying to return
signal host_dropped(back: bool)            ## guests only
signal closed(reason: String)              ## out of the room for good

const HOST: int = 1
const EVERYBODY: int = 0
const CONNECT_TIMEOUT: float = 8.0
## Shorter than the server keeps the room of a lost host.
const RETURN_FOR: float = 50.0
const RETRY_EVERY: float = 2.0
const BUFFER: int = 1 << 22

const _REASONS: Dictionary = {
	"no_room": "No room with that key. Check it with the host",
	"full": "That room is full",
	"locked": "That match has already started",
	"version": "The host plays another version of the game. Both need the same one",
	"busy": "The room server is busy or saw too many wrong keys. Try again in a minute",
}

var url: String
var key: String = ""
var token: String = ""
var my_id: int = 0
var hosting: bool = false

var _socket: WebSocketPeer = null
var _greeting: Dictionary = {}
var _was_open: bool = false
var _in_room: bool = false
var _waited: float = 0.0
var _away: float = -1.0  # seconds since the connection dropped, -1 = connected
var _done: bool = false
## Bytes in and out, for the debug readout and the measurements.
var received: int = 0
var sent: int = 0


func open_room(server: String) -> void:
	url = server
	hosting = true
	_connect({"t": "host", "game": NetProtocol.game_name()})


## `with_token`: from an earlier visit; lets a former guest back in mid-match.
func join_room(server: String, room_key: String, with_token: String = "") -> void:
	url = server
	hosting = false
	var greeting: Dictionary = {"t": "join", "game": NetProtocol.game_name(), "key": room_key.strip_edges().to_upper()}
	if with_token != "":
		greeting["token"] = with_token
	_connect(greeting)


func is_connected_to_room() -> bool:
	return _in_room and _away < 0.0


func leave() -> void:
	_done = true
	if _socket != null:
		_socket.close(1000, "bye")
		_socket.poll()


## True once a link that was left has nothing more to do.
func is_silent() -> bool:
	return _socket == null or _socket.get_ready_state() == WebSocketPeer.STATE_CLOSED


func send(to: int, data: PackedByteArray) -> void:
	if not is_connected_to_room() or _socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	var framed := PackedByteArray([to])
	framed.append_array(data)
	sent += framed.size()
	_socket.send(framed, WebSocketPeer.WRITE_MODE_BINARY)


func tell_server(text: Dictionary) -> void:
	if _socket != null and _socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_socket.send_text(JSON.stringify(text))


## Cuts the connection without a goodbye, as a dead router would (tests).
func cut() -> void:
	if _socket != null:
		_socket.close(-1)


func _connect(greeting: Dictionary) -> void:
	_greeting = greeting
	_was_open = false
	_waited = 0.0
	_socket = WebSocketPeer.new()
	_socket.inbound_buffer_size = BUFFER
	_socket.outbound_buffer_size = BUFFER
	_socket.max_queued_packets = 8192
	_socket.handshake_headers = PackedStringArray(["User-Agent: MineAttack"]) if not OS.has_feature("web") else PackedStringArray()
	if _socket.connect_to_url(url) != OK:
		_socket = null
		_lost("The server address is not valid")


## Call every frame, in real seconds.
func poll(delta: float) -> void:
	if _done:
		if _socket != null:
			_socket.poll()
		return
	if _away >= 0.0:
		_away += delta
		if _away > RETURN_FOR:
			_give_up("The connection to the room was lost")
			return
	if _socket == null:
		_waited += delta
		if _away >= 0.0 and _waited >= RETRY_EVERY:
			_connect(_greeting)
		return
	_socket.poll()
	match _socket.get_ready_state():
		WebSocketPeer.STATE_CONNECTING:
			_waited += delta
			if _waited > CONNECT_TIMEOUT:
				_socket.close(-1)
				_socket = null
				_lost("The room server does not answer")
		WebSocketPeer.STATE_OPEN:
			if not _was_open:
				_was_open = true
				tell_server(_greeting)
			while not _done and _socket != null and _socket.get_available_packet_count() > 0:
				var data: PackedByteArray = _socket.get_packet()
				received += data.size()
				if _socket.was_string_packet():
					_on_server(data.get_string_from_utf8())
				elif data.size() > 1:
					message.emit(data[0], data.slice(1))
		WebSocketPeer.STATE_CLOSED:
			var reached: bool = _was_open
			_socket = null
			_lost("The connection to the room server was lost" if reached else "The room server cannot be reached")


func _lost(reason: String) -> void:
	_waited = 0.0
	if _done:
		return
	if not _in_room:
		_done = true
		failed.emit(reason)
	elif _away < 0.0:
		_away = 0.0
		dropped.emit()


func _give_up(reason: String) -> void:
	_done = true
	_in_room = false
	closed.emit(reason)


func _on_server(text: String) -> void:
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		return
	var said: Dictionary = parsed
	match said.get("t"):
		"room", "joined":
			key = said.key
			token = said.token
			my_id = int(said.id)
			_in_room = true
			_away = -1.0
			# What to say should the connection drop from here on.
			_greeting = {"t": "host" if hosting else "join", "game": NetProtocol.game_name(), "key": key, "token": token}
			if hosting:
				room_opened.emit(key, bool(said.back))
			else:
				room_joined.emit(key, my_id, bool(said.back))
		"error":
			var reason: String = _REASONS.get(said.get("code"), "The room server refused")
			if _in_room:
				_give_up("The room no longer exists")
			else:
				_done = true
				failed.emit(reason)
			_socket.close()
		"peer":
			guest_came.emit(int(said.id), bool(said.back))
		"gone":
			guest_went.emit(int(said.id), bool(said.left))
		"host_lost":
			host_dropped.emit(false)
		"host_back":
			host_dropped.emit(true)
		"closed":
			_give_up("The host closed the room")
