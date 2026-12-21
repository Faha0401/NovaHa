extends Node
##
## NovaHa room server (headless) — WebSocket relay + room registry.
##
## Run (desktop / server, NOT in browser):
##   godot --headless --path . res://scenes/net/room_server.tscn -- --port=7777
##
## The server never simulates gameplay. It owns lobby state (rooms, players,
## ready flags, character picks) and relays opaque `game` packets inside a room.
## One client is marked host (room creator); the host is the gameplay authority
## (see docs/multiplayer-plan.md). JSON messages, one object per WebSocket text.
##
## Client -> server
##   {t:"create", name, char, mode}    -> creates a room (code returned in "room")
##   {t:"mode",   mode}                -> host only, before start: "br" | "brawl"
##   {t:"join",   code, name, char}    -> join by code; empty code = the only open room
##   {t:"leave"}                       -> leave current room (stay connected)
##   {t:"ready",  ready}               -> set ready flag
##   {t:"char",   char}                -> set character id
##   {t:"start"}                       -> host only: start when all players ready
##   {t:"ended"}                       -> host only: match finished — the room stays started
##                                        and is marked ended (unlisted, closed to joins)
##                                        until the last player leaves; leavers on the end
##                                        screen then leave normally (guest keeps the room,
##                                        host leave sends room_closed)
##   {t:"rematch"}                     -> host only, ended room: reset back to the lobby
##                                        (started=false, ended=false, everyone ready=true,
##                                        listed again) and broadcast the room; every client
##                                        still in it returns to the waiting room
##   {t:"rejoin", code, token}         -> non-host whose socket dropped within the 30 s
##                                        rejoin window: same peer id/seat + game state;
##                                        answers {t:"rejoined", id, room}
##   {t:"list"}                        -> ask for rooms list
##   {t:"game",   d}                   -> relayed to other players in the same started room
##   {t:"ping"}                        -> replies {t:"pong"}
## Server -> client
##   {t:"welcome", id, ver}
##   {t:"room", room}                  -> full room state for its members
##   {t:"rooms", rooms}                -> [{code, host, players, max}] (for lobby)
##   {t:"started", room}               -> broadcast when the match starts
##   {t:"left", reason}                -> you are out of the room (stay connected)
##   {t:"room_closed", reason, name}   -> the room master left and the room was dissolved;
##                                        remaining players get this (not "left")
##   {t:"token", token, code}          -> rejoin token sent to a joiner (non-host)
##   {t:"rejoined", id, room}          -> a rejoin succeeded: old peer id + current room
##   {t:"error", message}              -> request was rejected
##   {t:"game", from, d}               -> relayed packet
##   {t:"rtc", from, d}                -> Plan A signaling relay, only to {to}
##

const MAX_PLAYERS := 6
const PROTOCOL_VERSION := 1
const CHARS := ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship", "dustin", "banana"]
const CODE_CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const HANDSHAKE_TIMEOUT := 10.0
const MAX_NAME_LEN := 16
const DEFAULT_PORT := 7777
## A non-host player whose socket drops keeps their seat (peer id, roster slot,
## game state) for this many seconds so they can rejoin with their token.
const REJOIN_WINDOW := 30.0

var _tcp := TCPServer.new()
var _clients: Dictionary = {}   # client_id(int) -> { ws, id, handshake_t, name, char, ready, room }
var _rooms: Dictionary = {}     # code(String) -> { code, host(int), started(bool), players(Array[int]) }
var _seats: Dictionary = {}     # peer id(int) -> { token, id, room, name, char, ready, expires, ord } (dropped non-host)
var _seat_tokens: Dictionary = {}  # token(String) -> peer id(int)
var _client_tokens: Dictionary = {}  # client_id(int) -> token(String) (issued on join)
var _next_id: int = 1
var _port: int = DEFAULT_PORT
var _bind_addr: String = "0.0.0.0"
var _clock: float = 0.0
var _verbose: bool = true
## True when NetSession spawned this server in-process (editor / desktop play).
## An embedded server never quits the game — if the port is already taken it
## just steps aside and the game talks to the server that is already running.
var _embedded: bool = false
var _listen_failed: bool = false


func _ready() -> void:
	name = "RoomServer"
	randomize()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--port="):
			_port = int(arg.trim_prefix("--port="))
		elif arg.begins_with("--bind="):
			_bind_addr = arg.trim_prefix("--bind=")
		elif arg == "--quiet":
			_verbose = false
	var env_port := OS.get_environment("NOVAHA_PORT")
	var has_port_arg := false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--port="):
			has_port_arg = true
	if env_port != "" and not has_port_arg:
		_port = int(env_port)
	var err := _tcp.listen(_port, _bind_addr)
	if err != OK:
		if _embedded:
			# Another local server (an instance of the game or a standalone
			# room server) already owns the port — just use that one.
			_listen_failed = true
			_verbose = false
			print("[room_server] embedded server skipped (port %d busy) — using the running server" % _port)
			return
		push_error("[room_server] failed to listen on %s:%d (error %d)" % [_bind_addr, _port, err])
		print("[room_server] FAILED to listen on %s:%d (error %d)" % [_bind_addr, _port, err])
		get_tree().quit(1)
		return
	print("[room_server] listening ws://%s:%d  PROTOCOL=%d  MAX_PLAYERS=%d" % [_bind_addr, _port, PROTOCOL_VERSION, MAX_PLAYERS])


func _process(delta: float) -> void:
	if _listen_failed:
		return
	_clock += delta
	_accept_connections()
	_poll_clients()
	_expire_seats()


func _accept_connections() -> void:
	while _tcp.is_connection_available():
		var stream: StreamPeerTCP = _tcp.take_connection()
		if stream == null:
			break
		var ws := WebSocketPeer.new()
		ws.inbound_buffer_size = 131072
		ws.outbound_buffer_size = 131072
		var err := ws.accept_stream(stream)
		if err != OK:
			_log("accept_stream failed: %d" % err)
			continue
		var id := _next_id
		_next_id += 1
		_clients[id] = {
			"ws": ws,
			"id": id,
			"handshake_t": _clock,
			"name": "Player",
			"char": "cyt",
			"ready": false,
			"room": "",
		}


func _poll_clients() -> void:
	for id in _clients.keys():
		var c: Dictionary = _clients[id]
		var ws: WebSocketPeer = c.ws
		ws.poll()
		var state := ws.get_ready_state()
		if state == WebSocketPeer.STATE_CONNECTING:
			if _clock - float(c.handshake_t) > HANDSHAKE_TIMEOUT:
				_log("client %d handshake timeout" % id)
				_disconnect_client(id, "handshake timeout")
			continue
		if state == WebSocketPeer.STATE_OPEN:
			if not c.has("welcomed"):
				c["welcomed"] = true
				_send(id, {"t": "welcome", "id": id, "ver": PROTOCOL_VERSION})
				_send(id, {"t": "rooms", "rooms": _rooms_wire()})
			while ws.get_available_packet_count() > 0:
				var pkt := ws.get_packet()
				var text := pkt.get_string_from_utf8()
				var parsed: Variant = JSON.parse_string(text)
				if typeof(parsed) != TYPE_DICTIONARY:
					_send(id, {"t": "error", "message": "Bad packet"})
					continue
				_handle_message(id, parsed)
			continue
		if state == WebSocketPeer.STATE_CLOSING:
			continue
		if state == WebSocketPeer.STATE_CLOSED:
			_disconnect_client(id, "connection closed")


func _disconnect_client(id: int, reason: String) -> void:
	if not _clients.has(id):
		return
	var c: Dictionary = _clients[id]
	var code := str(c.room)
	var is_host := false
	if code != "" and _rooms.has(code):
		is_host = int(_rooms[code].host) == id
	if code != "":
		if is_host:
			# Room master left / dropped: no host migration and no host seat —
			# the room is dissolved at once (room_closed to the remaining players).
			_leave_room(id, "disconnected")
		else:
			# Non-host: keep the seat (id, roster slot, game state) for 30 s.
			_seat_player(id)
	var ws: WebSocketPeer = c.ws
	if ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		ws.close(1000, reason)
	_clients.erase(id)
	_client_tokens.erase(id)
	_log("client %d dropped (%s), %d online" % [id, reason, _clients.size()])


func _send(id: int, msg: Dictionary) -> void:
	if not _clients.has(id):
		return
	var ws: WebSocketPeer = _clients[id].ws
	if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	ws.send_text(JSON.stringify(msg))


func _send_error(id: int, message: String) -> void:
	_send(id, {"t": "error", "message": message})


func _handle_message(id: int, msg: Dictionary) -> void:
	if not _clients.has(id):
		return
	var c: Dictionary = _clients[id]
	var t := str(msg.get("t", ""))
	match t:
		"ping":
			_send(id, {"t": "pong"})
		"list":
			_send(id, {"t": "rooms", "rooms": _rooms_wire()})
		"create":
			if str(c.room) != "":
				_send_error(id, "Already in a room")
				return
			c.name = _clean_name(str(msg.get("name", "Player")))
			c.char = _clean_char(str(msg.get("char", "cyt")))
			c.ready = true
			_create_room(id, _clean_mode(str(msg.get("mode", "br"))))
		"join":
			if str(c.room) != "":
				_send_error(id, "Already in a room")
				return
			c.name = _clean_name(str(msg.get("name", "Player")))
			c.char = _clean_char(str(msg.get("char", "cyt")))
			c.ready = false
			_join_room(id, str(msg.get("code", "")).to_upper())
		"rejoin":
			_rejoin(id, str(msg.get("code", "")).to_upper(), str(msg.get("token", "")))
		"leave":
			if str(c.room) == "":
				_send(id, {"t": "left", "reason": "You are not in a room"})
				return
			_leave_room(id, "You left the room")
		"ready":
			if str(c.room) == "":
				return
			c.ready = bool(msg.get("ready", false))
			_broadcast_room(str(c.room))
		"char":
			c.char = _clean_char(str(msg.get("char", "cyt")))
			if str(c.room) != "":
				_broadcast_room(str(c.room))
		"start":
			_start_room(id)
		"ended":
			_end_match(id)
		"rematch":
			_rematch(id)
		"mode":
			_set_room_mode(id, _clean_mode(str(msg.get("mode", "br"))))
		"game":
			_relay_game(id, msg)
		"rtc":
			_relay_rtc(id, msg)
		_:
			_send_error(id, "Unknown message type: " + t)


# --- rooms -----------------------------------------------------------------

func _new_code() -> String:
	for _attempt in 200:
		var code := ""
		for _i in 6:
			code += CODE_CHARS[randi() % CODE_CHARS.length()]
		if not _rooms.has(code):
			return code
	return "ROOM%02d" % (Time.get_ticks_msec() % 100)


func _clean_mode(raw: String) -> String:
	return "brawl" if raw == "brawl" else "br"


func _set_room_mode(id: int, mode: String) -> void:
	var c: Dictionary = _clients[id]
	var code := str(c.room)
	if code == "" or not _rooms.has(code):
		return
	var room: Dictionary = _rooms[code]
	if int(room.host) != id or bool(room.started):
		return
	room["mode"] = mode
	_broadcast_room(code)
	_broadcast_rooms()


func _create_room(host_id: int, mode: String = "br") -> void:
	var code := _new_code()
	_rooms[code] = {
		"code": code,
		"host": host_id,
		"started": false,
		"ended": false,
		"mode": _clean_mode(mode),
		"players": [host_id],
	}
	_clients[host_id].room = code
	_log("room %s created by client %d (%s)" % [code, host_id, str(_clients[host_id].name)])
	_broadcast_room(code)
	_broadcast_rooms()


func _join_room(id: int, raw_code: String) -> void:
	var code := raw_code.strip_edges()
	if code == "":
		# "IP:PORT" without a room code: join the only open room if there is one.
		var open: Array = []
		for k in _rooms:
			if not bool(_rooms[k].started) and not bool(_rooms[k].get("ended", false)) and _rooms[k].players.size() < MAX_PLAYERS:
				open.append(k)
		if open.size() == 1:
			code = str(open[0])
		elif open.is_empty():
			_send_error(id, "No open room on that server")
			return
		else:
			_send_error(id, "Type the room code (%d open rooms)" % open.size())
			return
	if not _rooms.has(code):
		_send_error(id, "Room %s not found" % code)
		return
	var room: Dictionary = _rooms[code]
	if bool(room.get("ended", false)):
		_send_error(id, "Room %s has ended" % code)
		return
	if bool(room.started):
		_send_error(id, "Room %s already started" % code)
		return
	if room.players.size() >= MAX_PLAYERS:
		_send_error(id, "Room %s is full" % code)
		return
	room.players.append(id)
	_clients[id].room = code
	# Every joiner (never the host) gets a rejoin token so a dropped socket can
	# reconnect into the same seat within REJOIN_WINDOW seconds.
	var token := _new_token()
	_client_tokens[id] = token
	_log("client %d (%s) joined room %s (%d/%d)" % [id, str(_clients[id].name), code, room.players.size(), MAX_PLAYERS])
	_broadcast_room(code)
	_broadcast_rooms()
	_send(id, {"t": "token", "token": token, "code": code})


func _leave_room(id: int, reason: String) -> void:
	if not _clients.has(id):
		return
	var c: Dictionary = _clients[id]
	var code := str(c.room)
	if code == "" or not _rooms.has(code):
		c.room = ""
		_client_tokens.erase(id)
		return
	var room: Dictionary = _rooms[code]
	var was_host: bool = int(room.host) == id
	room.players.erase(id)
	c.room = ""
	c.ready = false
	_client_tokens.erase(id)
	_send(id, {"t": "left", "reason": reason})
	if was_host:
		# v1: no host migration — the room closes when the room master leaves.
		# Remaining players get a dedicated event so the client can show the
		# "room master left" popup and return to the main menu. Any rejoin seats
		# of the room die with it.
		var host_name := str(c.name)
		for pid in room.players.duplicate():
			if _clients.has(pid):
				_clients[pid].room = ""
				_clients[pid].ready = false
				_client_tokens.erase(int(pid))
				_send(int(pid), {"t": "room_closed", "reason": "Room master left", "name": host_name})
		_rooms.erase(code)
		for sid in _seats.keys():
			if str(_seats[sid].room) == code:
				_seat_tokens.erase(str(_seats[sid].token))
				_seats.erase(sid)
		_log("room %s closed (room master %d left)" % [code, id])
	else:
		_seats.erase(id)
		if room.players.is_empty():
			_rooms.erase(code)
			_log("room %s closed (empty)" % code)
		else:
			_broadcast_room(code)
			_log("client %d left room %s (%d left)" % [id, code, room.players.size()])
	_broadcast_rooms()


func _new_token() -> String:
	for _attempt in 50:
		var token := "%08x%08x%08x%08x" % [randi(), randi(), randi(), randi()]
		if not _seat_tokens.has(token) and token != "":
			return token
	return "%d-%d" % [Time.get_ticks_usec(), randi()]


## Non-host socket dropped: keep the seat (peer id, roster slot, ready flag and
## therefore the whole in-match state) for REJOIN_WINDOW seconds. The old id
## stays in room.players; _room_wire serves the seat so the host still sees the
## player until the window expires.
func _seat_player(id: int) -> void:
	if not _clients.has(id):
		return
	var c: Dictionary = _clients[id]
	var code := str(c.room)
	if code == "" or not _rooms.has(code):
		return
	var room: Dictionary = _rooms[code]
	if int(room.host) == id:
		return
	var token := str(_client_tokens.get(id, ""))
	if token == "":
		token = _new_token()
		_client_tokens[id] = token
	var seat := {
		"token": token,
		"id": id,
		"room": code,
		"name": str(c.name),
		"char": str(c.char),
		"ready": bool(c.ready),
		"expires": _clock + REJOIN_WINDOW,
		"ord": maxi(0, room.players.find(id)),
	}
	_seats[id] = seat
	_seat_tokens[token] = id
	_log("seat kept for %s (client %d, %d s rejoin window)" % [str(seat.name), id, int(REJOIN_WINDOW)])


## Drop seats whose 30 s rejoin window ran out: remove the player from the room
## roster and re-broadcast so the host sees the roster shrink.
func _expire_seats() -> void:
	if _seats.is_empty():
		return
	for sid in _seats.keys():
		var seat: Dictionary = _seats[sid]
		if float(seat.expires) > _clock:
			continue
		_seat_tokens.erase(str(seat.token))
		_seats.erase(sid)
		var code := str(seat.room)
		if _rooms.has(code):
			var room: Dictionary = _rooms[code]
			room.players.erase(int(sid))
			if room.players.is_empty():
				_rooms.erase(code)
			else:
				_broadcast_room(code)
		_log("rejoin window expired for %s (client %d) in room %s" % [str(seat.name), int(sid), code])


## Rejoin with the token issued at join: the new connection takes over the old
## peer id / seat (same roster slot and game state — dead stays dead, stats are
## not reset) and gets {t:"rejoined", id, room}. The host resyncs the match
## state when the client asks for it (GameMode sends a sync request).
##
## The seat may not be booked yet when the new connection asks: a client can
## detect its own socket's death and reconnect before the server has polled and
## processed the old socket's close (the local loopback makes this common). In
## that case the token still maps to the old, still-registered connection in
## _client_tokens; the token proves ownership, so that stale connection is
## evicted and the new one takes the seat over. Without this the first rejoin
## attempt could be rejected with "seat expired" and the client would lose its
## seat even though it reconnected in time.
func _rejoin(id: int, code: String, token: String) -> void:
	if not _clients.has(id):
		return
	var c: Dictionary = _clients[id]
	if str(c.room) != "":
		_send_error(id, "Already in a room")
		return
	if token == "":
		_send_error(id, "Rejoin failed — room is gone or the seat expired")
		return
	var old_id := int(_seat_tokens.get(token, 0))
	var seat: Dictionary = {}
	if old_id != 0 and _seats.has(old_id):
		seat = _seats[old_id]
	else:
		# No booked seat (yet): look for the token on a still-registered old
		# connection whose close has not been processed.
		old_id = 0
		for cid in _client_tokens.keys():
			if str(_client_tokens[cid]) == token and _clients.has(int(cid)):
				old_id = int(cid)
				break
		if old_id == 0 or not _rooms.has(code):
			_send_error(id, "Rejoin failed — room is gone or the seat expired")
			return
		var old: Dictionary = _clients[old_id]
		if str(old.room) != code:
			_send_error(id, "Rejoin failed — room is gone or the seat expired")
			return
		seat = {
			"token": token,
			"id": old_id,
			"room": code,
			"name": str(old.name),
			"char": str(old.char),
			"ready": bool(old.ready),
			"expires": _clock + REJOIN_WINDOW,
			"ord": maxi(0, (_rooms[code].players as Array).find(old_id)),
		}
		_seats[old_id] = seat
		_seat_tokens[token] = old_id
	if not _rooms.has(code):
		_send_error(id, "Rejoin failed — room is gone or the seat expired")
		return
	var room: Dictionary = _rooms[code]
	if str(seat.room) != code or float(seat.expires) <= _clock:
		_send_error(id, "Rejoin failed — room is gone or the seat expired")
		return
	if _clients.has(old_id):
		# The old socket is still registered (close not processed yet, or it
		# lingered): evict it without booking a seat so the new connection can
		# take the seat over.
		var stale: Dictionary = _clients[old_id]
		var stale_ws: WebSocketPeer = stale.ws
		_clients.erase(old_id)
		_client_tokens.erase(old_id)
		if stale_ws != null and stale_ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
			stale_ws.close(1000, "replaced by rejoin")
	# Rebind the new connection to the old peer id/seat.
	_clients.erase(id)
	_client_tokens.erase(id)
	c.id = old_id
	c.name = str(seat.name)
	c.char = str(seat.char)
	c.ready = bool(seat.ready)
	c.room = code
	_clients[old_id] = c
	_client_tokens[old_id] = token
	_seats.erase(old_id)
	if not room.players.has(old_id):
		room.players.insert(mini(int(seat.ord), room.players.size()), old_id)
	_send(old_id, {"t": "rejoined", "id": old_id, "room": _room_wire(code)})
	_broadcast_room(code)
	_log("client %d rejoined room %s as peer %d (%s)" % [id, code, old_id, str(seat.name)])


## Host only, ended room: reset back to the lobby (started=false, ended=false,
## everyone ready=true, listed again) and broadcast. Every client still in the
## room returns to the waiting room; the host then presses START.
func _rematch(id: int) -> void:
	if not _clients.has(id):
		return
	var code := str(_clients[id].room)
	if code == "" or not _rooms.has(code):
		_send_error(id, "You are not in a room")
		return
	var room: Dictionary = _rooms[code]
	if int(room.host) != id:
		_send_error(id, "Only the host can request a rematch")
		return
	if not bool(room.started) or not bool(room.get("ended", false)):
		return
	room.started = false
	room["ended"] = false
	for pid in room.players:
		var p: int = int(pid)
		if _clients.has(p):
			_clients[p].ready = true
		if _seats.has(p):
			_seats[p].ready = true
	_log("room %s reset for rematch by host %d (%d player(s))" % [code, id, room.players.size()])
	_broadcast_room(code)
	_broadcast_rooms()


func _start_room(id: int) -> void:
	var c: Dictionary = _clients[id]
	var code := str(c.room)
	if code == "" or not _rooms.has(code):
		_send_error(id, "You are not in a room")
		return
	var room: Dictionary = _rooms[code]
	if int(room.host) != id:
		_send_error(id, "Only the host can start the game")
		return
	if bool(room.started):
		return
	var not_ready: Array = []
	for pid in room.players:
		# A disconnected seat (30 s rejoin window) never blocks the start.
		if _clients.has(int(pid)) and not bool(_clients[int(pid)].ready):
			not_ready.append(str(_clients[int(pid)].name))
	if not_ready.is_empty() == false:
		_send_error(id, "Waiting for %s to be ready" % ", ".join(not_ready))
		return
	room.started = true
	_log("room %s started with %d player(s)" % [code, room.players.size()])
	var wire := _room_wire(code)
	for pid in room.players:
		_send(int(pid), {"t": "started", "room": wire})
	_broadcast_rooms()


## Host only: the match just ended on the end screen. The room stays joined
## and started=true (so it is unlisted and closed to joins); it is only marked
## ended. Leaving the end screen is then a normal room leave: a guest leaving
## keeps the room for the host + remaining players, the room master leaving
## closes it with room_closed. The room is deleted when its last player leaves.
func _end_match(id: int) -> void:
	if not _clients.has(id):
		return
	var code := str(_clients[id].room)
	if code == "" or not _rooms.has(code):
		return
	var room: Dictionary = _rooms[code]
	if int(room.host) != id or not bool(room.started) or bool(room.get("ended", false)):
		return
	room["ended"] = true
	_log("room %s match ended (%d player(s) on the end screen)" % [code, room.players.size()])
	_broadcast_room(code)


func _relay_game(id: int, msg: Dictionary) -> void:
	var c: Dictionary = _clients[id]
	var code := str(c.room)
	if code == "" or not _rooms.has(code) or not bool(_rooms[code].started):
		return
	var data: Variant = msg.get("d", {})
	for pid in _rooms[code].players:
		if int(pid) == id:
			continue
		_send(int(pid), {"t": "game", "from": id, "d": data})


func _relay_rtc(id: int, msg: Dictionary) -> void:
	var c: Dictionary = _clients[id]
	var code := str(c.room)
	if code == "" or not _rooms.has(code) or not bool(_rooms[code].started):
		return
	var to := int(msg.get("to", 0))
	if to <= 0 or to == id or not _rooms[code].players.has(to) or not _clients.has(to):
		return
	_send(to, {"t": "rtc", "from": id, "d": msg.get("d", {})})


func _room_wire(code: String) -> Dictionary:
	var room: Dictionary = _rooms[code]
	var players: Array = []
	for pid in room.players:
		var p: int = int(pid)
		if _clients.has(p):
			var c: Dictionary = _clients[p]
			players.append({
				"id": p,
				"name": str(c.name),
				"char": str(c.char),
				"host": p == int(room.host),
				"ready": bool(c.ready),
			})
			continue
		# Disconnected non-host with a rejoin seat: stays in the roster (same
		# id/seat) until the 30 s rejoin window expires.
		if _seats.has(p):
			var s: Dictionary = _seats[p]
			players.append({
				"id": p,
				"name": str(s.name),
				"char": str(s.char),
				"host": false,
				"ready": bool(s.ready),
			})
	return {
		"code": code,
		"host": int(room.host),
		"started": bool(room.started),
		"ended": bool(room.get("ended", false)),
		"mode": str(room.get("mode", "br")),
		"max": MAX_PLAYERS,
		"players": players,
	}


func _rooms_wire() -> Array:
	var out: Array = []
	for code in _rooms:
		var room: Dictionary = _rooms[code]
		if bool(room.started):
			continue
		var wire := _room_wire(code)
		var host_name := "Host"
		for p in wire.players:
			if bool(p.host):
				host_name = str(p.name)
				break
		out.append({
			"code": code,
			"host": host_name,
			"players": wire.players.size(),
			"max": MAX_PLAYERS,
		})
	return out


func _broadcast_room(code: String) -> void:
	if not _rooms.has(code):
		return
	var wire := _room_wire(code)
	for pid in _rooms[code].players:
		_send(int(pid), {"t": "room", "room": wire})


func _broadcast_rooms() -> void:
	var rooms := _rooms_wire()
	for id in _clients:
		if str(_clients[id].room) == "":
			_send(int(id), {"t": "rooms", "rooms": rooms})


func _clean_name(raw: String) -> String:
	var n := raw.strip_edges().replace("\n", " ").replace("\r", " ")
	if n == "":
		n = "Player"
	if n.length() > MAX_NAME_LEN:
		n = n.substr(0, MAX_NAME_LEN)
	return n


func _clean_char(raw: String) -> String:
	var c := raw.strip_edges().to_lower()
	return c if CHARS.has(c) else "cyt"


func _log(text: String) -> void:
	if _verbose:
		print("[room_server] " + text)
