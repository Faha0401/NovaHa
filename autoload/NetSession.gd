extends Node
##
## NetSession — WebSocket client for NovaHa's room server.
##
## Autoload ("NetSession"). The browser cannot host sockets, so all lobby/room
## traffic goes through a small authoritative WebSocket room server
## (`scripts/net/room_server.gd`, run headless):
##   godot --headless --path . res://scenes/net/room_server.tscn -- --port=7777
##
## Server URL resolution order:
##   1. `?server=ws(s)://host:port` query parameter on the page (web) / env
##      NOVAHA_SERVER (desktop)
##   2. project setting `network/server_url` (if set)
##   3. the deployed Cloudflare Worker relay
##      `wss://novaha-room-server.novaha.workers.dev` — used by web AND desktop
##      builds so the desktop app cross-plays with browser players.
##      The old desktop default `ws://127.0.0.1:7777` (local / LAN room server)
##      is still available through `NOVAHA_SERVER`, `network/server_url` or
##      `?server=` (see tools/host_multiplayer.ps1).
##
## It drives the existing lobby UI by hooking `title_screen.get_lobby_overlay()`
## (signals: create_room_requested / join_room_requested / leave_room_requested
## / ready_toggled / character_selected / start_match_requested / closed, and
## methods set_room_state / set_available_rooms / set_error) — no UI edits needed.
##
## Public API (core / UI / later in-game netcode):
##   create_room(player_name, char_id)
##   join_room(target, player_name, char_id)  # target = "CODE" | "IP:PORT" | "ws://..."
##   leave_room(), list_rooms(), set_ready(bool), set_character(id)
##   request_start(), send_game(dict), disconnect_server()
##   start_solo(char_id), end_solo(), is_solo()  # offline training, no room
##   is_connected_server(), is_in_room(), is_host(), my_id(), room_code(), my_char()
## Signals:
##   status_changed(status), room_updated(room), rooms_updated(rooms),
##   error_occurred(message), room_left(reason), game_started(room),
##   game_message(from_id, data), room_closed(reason, host_name)
##
##   room_left(reason): YOU are out of the room (you left, or the server
##     dropped you). The connection stays open.
##   room_closed(reason, host_name): the ROOM MASTER left, the room was
##     dissolved and you were kicked out with everyone else. The lobby overlay
##     (on the title) or the PvP HUD (in game / on the end screen) shows a
##     "room master left" popup and then returns to the main menu through the
##     loading screen. If nobody is listening yet (the event arrived during a
##     loading screen) it is kept for `consume_room_closed()`.

signal status_changed(status: String)
signal room_updated(room: Dictionary)
signal rooms_updated(rooms: Array)
signal error_occurred(message: String)
signal room_left(reason: String)
signal room_closed(reason: String, host_name: String)
## A dropped non-host connection re-joined its old seat inside the 30 s window:
## the room carries the same peer id / roster slot and game state as before.
signal rejoined(room: Dictionary)
signal game_started(room: Dictionary)
signal game_message(from_id: int, data: Dictionary)
signal rtc_message(from_id: int, data: Dictionary)

const DEFAULT_SERVER_URL := "ws://127.0.0.1:7777"
const WEB_DEFAULT_SERVER_URL := "wss://novaha-room-server.novaha.workers.dev"
const PROTOCOL_VERSION := 1
const CONNECT_TIMEOUT_MS := 8000
const MAIN_SCENE := "res://scenes/main.tscn"
const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")
const ROOM_SERVER_SCENE := preload("res://scenes/net/room_server.tscn")
const CHARS := ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship", "dustin", "banana"]
const SPAWN_ORIGIN := Vector3(0.0, 1.2, 30.0)
const SPAWN_OFFSET_X := 2.2
## Non-host rejoin: the room server keeps a dropped guest's seat for 30 s; the
## client auto-reconnects with its token until then, retrying every 0.8 s.
const REJOIN_WINDOW_MS := 30000
const REJOIN_RETRY_MS := 800
const REJOIN_MARGIN_MS := 1500

var auto_enter_game: bool = true

var _ws: WebSocketPeer = null
var _ws_url: String = ""
var _last_state: int = -1
var _pending: Dictionary = {}
var _connecting: bool = false
var _connect_ms: int = 0
var _client_id: int = 0
var _status: String = "idle"
var _room: Dictionary = {}
var _rooms: Array = []
var _local_name: String = "Player"
var _local_char: String = "cyt"
var _apply_char_pending: bool = false
## Solo/training session: main.tscn runs offline for one player, with no room.
var _solo: bool = false
## Set by leave_room() until the server's `left` reply arrives: the room we
## just left must not be re-opened on screen (e.g. the title's waiting-room
## overlay) while that reply is still in flight.
var _leaving: bool = false
## A "room master left" event that arrived while no UI was listening (loading
## screen); the next lobby overlay / PvP HUD consumes it and shows the popup.
var _pending_room_closed: Dictionary = {}
## Unexpected disconnect while in a room (host dropped, worker evicted the
## socket, network blip): the room is gone for us, so the match must not stay
## frozen. The title screen consumes this and shows a "CONNECTION LOST" notice.
var _pending_notice: String = ""
const CONNECTION_LOST_NOTICE := "CONNECTION LOST"
## Rejoin credentials: the room server issues a token to every joiner (never
## the host) and keeps the guest's seat for 30 s after an unexpected drop.
var _rejoin_token: String = ""
var _rejoin_code: String = ""
var _rejoin_active: bool = false
var _rejoin_deadline_ms: int = 0
var _rejoin_retry_ms: int = 0
var _rejoin_url: String = ""
var _overlay: Control = null
var _overlay_hooked: bool = false
var _last_list_ms: int = 0
## PvP mode selection: the host picks "br" (Battle Royale) or "brawl"
## (deathmatch) in the lobby; it travels with `create`/`mode` and comes back
## in the room wire as `room.mode`.
var selected_mode: String = "br"
## In-process local room server, auto-started the first time a desktop build
## (editor play too) connects to ws://127.0.0.1:PORT without an external one.
## Lets single-machine multiplayer tests work without launching a server
## manually; if the port is already served, the embedded copy steps aside.
var _local_room_server: Node = null


func _ready() -> void:
	name = "NetSession"
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(_delta: float) -> void:
	_tick_rejoin()
	_poll_socket()
	_ensure_overlay()
	_poll_join_list()
	_apply_player_selection_if_ready()


# --- public API ------------------------------------------------------------

func default_server_url() -> String:
	var env := OS.get_environment("NOVAHA_SERVER").strip_edges()
	if env != "":
		return _normalize_url(env)
	var query := _web_query_param("server").strip_edges()
	if query != "":
		return _normalize_url(query)
	if ProjectSettings.has_setting("network/server_url"):
		var s := str(ProjectSettings.get_setting("network/server_url")).strip_edges()
		if s != "":
			return _normalize_url(s)
	if OS.has_feature("web"):
		return WEB_DEFAULT_SERVER_URL
	# Desktop builds join the same hosted relay as the browser so the Windows
	# app and the web version see the same rooms (cross-play). A local / LAN
	# room server is still available with NOVAHA_SERVER / network/server_url.
	return WEB_DEFAULT_SERVER_URL


func create_room(player_name: String, char_id: String) -> void:
	_solo = false
	_local_name = _clean_name(player_name)
	_local_char = _clean_char(char_id)
	var url := default_server_url()
	_send_when_connected(url, {"t": "create", "name": _local_name, "char": _local_char, "mode": selected_mode})


## Host only: choose the room's PvP mode (before START). Ignored by the server
## for clients or after the room started.
func set_mode(mode: String) -> void:
	selected_mode = "brawl" if mode == "brawl" else "br"
	if is_in_room() and is_host() and not bool(_room.get("started", false)):
		_send({"t": "mode", "mode": selected_mode})


## Current room's mode ("br" | "brawl"); falls back to the local selection if
## the server is an older build that does not echo `mode` yet.
func room_mode() -> String:
	var m := str(_room.get("mode", ""))
	if m == "brawl":
		return "brawl"
	if m == "br":
		return "br"
	return selected_mode


func join_room(target: String, player_name: String, char_id: String) -> void:
	_solo = false
	_local_name = _clean_name(player_name)
	_local_char = _clean_char(char_id)
	var resolved := resolve_target(target)
	_send_when_connected(str(resolved.url), {"t": "join", "code": str(resolved.code), "name": _local_name, "char": _local_char})


## Plan A (WebRTC): relay a signaling message to one player in the started
## room (via the room server, or the Cloudflare Worker relay on web). The
## payload is opaque to the server; the browser routes it to the right peer.
func send_rtc(to_id: int, data: Dictionary) -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_send({"t": "rtc", "to": int(to_id), "d": data})
	else:
		# Gameplay state/RPC traffic is ephemeral: while the socket is closing
		# or auto-rejoining, drop it instead of tearing the session down for a
		# fresh unauthenticated connection (that would clear the room state and
		# the rejoin token and lose the seat). The rejoin handshake resyncs.
		if _rejoin_active or not _room.is_empty() or _rejoin_token != "":
			return
		_send_when_connected(default_server_url(), {"t": "rtc", "to": int(to_id), "d": data})


func leave_room() -> void:
	if _rejoin_active:
		# A self-requested leave while auto-rejoining: no seat to return to.
		_clear_rejoin()
		_reset_connection()
		_set_status("idle")
		return
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_leaving = true
		_send({"t": "leave"})


## Host only, on the end screen: ask the room server to reset the room back to
## the lobby (started=false, ended=false, everyone ready) and broadcast it.
## Every client still in the room returns to the waiting room; the host then
## presses START again as usual.
func request_rematch() -> void:
	if is_in_room() and is_host():
		_send({"t": "rematch"})


## True while the room on the server is in the "match ended" state (still
## started, unlisted, closed to joins — until a host rematch or the room ends).
func room_ended() -> bool:
	return bool(_room.get("ended", false))


func is_rejoining() -> bool:
	return _rejoin_active


## Host only: the match on the end screen is over. Tell the room server to
## mark the room as ended (it stays unlisted and closed to joins until every
## player leaves), so a player leaving through RETURN TO TITLE behaves like a
## normal room leave: a guest leaving keeps the room open for the host and the
## remaining players, and the room master leaving closes the room with a
## `room_closed` event for everyone still on the end screen.
func notify_match_ended() -> void:
	if is_in_room() and is_host() and bool(_room.get("started", false)):
		_send({"t": "ended"})


## "Room master left" event that arrived while no UI was listening (loading
## screen, or a script-driven session). Returns {reason, host} or {} when
## there is none; the pending event is cleared once returned.
func consume_room_closed() -> Dictionary:
	var pending := _pending_room_closed
	_pending_room_closed = {}
	return pending


## "CONNECTION LOST" notice waiting for the title screen's lobby overlay.
## Returns "" when there is none; the pending notice is cleared once returned.
func consume_notice() -> String:
	var notice := _pending_notice
	_pending_notice = ""
	return notice


func has_notice() -> bool:
	return _pending_notice != ""


func list_rooms() -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_send({"t": "list"})
	else:
		if _rejoin_active or not _room.is_empty() or _rejoin_token != "":
			return
		_send_when_connected(default_server_url(), {"t": "list"})


func set_ready(is_ready: bool) -> void:
	if is_in_room():
		_send({"t": "ready", "ready": is_ready})


func set_character(char_id: String) -> void:
	var cid := _clean_char(char_id)
	_local_char = cid
	if is_in_room():
		_send({"t": "char", "char": cid})


func request_start() -> void:
	if is_in_room():
		_send({"t": "start"})


func send_game(data: Dictionary) -> void:
	if is_in_room() and bool(_room.get("started", false)):
		_send({"t": "game", "d": data})


func disconnect_server() -> void:
	_clear_rejoin()
	_reset_connection()
	_pending_room_closed = {}
	_set_status("idle")


func _reset_connection() -> void:
	if _ws != null:
		var st := _ws.get_ready_state()
		if st == WebSocketPeer.STATE_OPEN or st == WebSocketPeer.STATE_CONNECTING:
			_ws.close(1000, "bye")
		_ws = null
	_ws_url = ""
	_pending = {}
	_connecting = false
	_last_state = -1
	_client_id = 0
	_room = {}
	_apply_char_pending = false
	_leaving = false


func _clear_rejoin() -> void:
	_rejoin_active = false
	_rejoin_token = ""
	_rejoin_code = ""
	_rejoin_url = ""
	_rejoin_deadline_ms = 0
	_rejoin_retry_ms = 0


## Solo / training: play main.tscn offline for one player. No server is
## contacted and no room exists, so GameMode / NetGame stay idle (their
## session checks require `is_in_room()`); the local player can move, use
## skills and break the world on their own. `char_id` (when given) is applied
## to the Player once main.tscn is up.
func start_solo(char_id: String = "") -> void:
	disconnect_server()
	_solo = true
	if char_id != "":
		_local_char = _clean_char(char_id)
	_apply_char_pending = true


## Leave solo training (back on the title screen, or when entering a real room).
func end_solo() -> void:
	_solo = false
	_apply_char_pending = false


func is_solo() -> bool:
	return _solo


func is_connected_server() -> bool:
	return _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN


func is_in_room() -> bool:
	return not _room.is_empty()


func is_host() -> bool:
	return is_in_room() and int(_room.get("host", -1)) == _client_id


func my_id() -> int:
	return _client_id


func room_code() -> String:
	return str(_room.get("code", ""))


func my_char() -> String:
	var p := _my_player()
	if not p.is_empty():
		return _clean_char(str(p.get("char", _local_char)))
	return _local_char


func my_name() -> String:
	var p := _my_player()
	if not p.is_empty():
		return str(p.get("name", _local_name))
	return _local_name


## Peer ids currently in the lobby room (empty when not in a room).
func _room_player_ids() -> Array:
	var ids: Array = []
	for p in _room.get("players", []):
		if p is Dictionary:
			ids.append(int(p.get("id", -1)))
	return ids


func get_room() -> Dictionary:
	return _room


func get_rooms() -> Array:
	return _rooms


func get_status() -> String:
	return _status


## Resolve what the player typed in "ROOM CODE OR IP:PORT" (or a full ws URL).
## Returns {"url": String, "code": String}.
func resolve_target(target: String) -> Dictionary:
	var t := target.strip_edges()
	var url := default_server_url()
	var code := ""
	if t == "":
		return {"url": url, "code": code}
	if t.contains("://"):
		var scheme_end := t.find("://") + 3
		var slash := t.find("/", scheme_end)
		if slash != -1:
			code = t.substr(slash + 1).strip_edges().to_upper()
			url = t.substr(0, slash)
		else:
			url = t
		url = _normalize_url(url)
	elif t.contains(":") and not _looks_like_code(t):
		# IP:PORT (server address, no room code — server picks the only open room)
		url = _normalize_url("ws://" + t)
	elif _looks_like_code(t):
		code = t.to_upper()
	else:
		# hostname or unknown token: treat as server address
		url = _normalize_url("ws://" + t)
	return {"url": url, "code": code}


# --- socket plumbing -------------------------------------------------------

## Desktop/editor convenience: when the game is about to connect to a
## loopback room server (the default `ws://127.0.0.1:7777`) and none is
## running yet, start one in-process so Create Room / Join Room just work
## from a single machine. A second game instance (or a standalone
## `room_server.tscn`) already listening on that port is used as-is.
func _ensure_local_server(url: String) -> void:
	if OS.has_feature("web"):
		return
	if _local_room_server != null and is_instance_valid(_local_room_server):
		return
	# Only the plain desktop default: when the server was chosen explicitly
	# (NOVAHA_SERVER, network/server_url, ?server=, IP:PORT target, or the
	# gate/probes which start their own server on a custom port) never
	# auto-start a second one — two binds on the same port would race.
	if url != DEFAULT_SERVER_URL:
		return
	if OS.get_environment("NOVAHA_SERVER").strip_edges() != "":
		return
	if ProjectSettings.has_setting("network/server_url") and str(ProjectSettings.get_setting("network/server_url")).strip_edges() != "":
		return
	var srv: Node = ROOM_SERVER_SCENE.instantiate()
	srv.name = "LocalRoomServer"
	srv.set("_embedded", true)
	srv.set("_port", 7777)
	srv.set("_bind_addr", "127.0.0.1")
	srv.set("_verbose", false)
	_local_room_server = srv
	add_child(srv)


func _send_when_connected(url: String, msg: Dictionary) -> void:
	_ensure_local_server(url)
	var mtype := str(msg.get("t", ""))
	if mtype != "create" and mtype != "join":
		# Never tear down an in-room / auto-rejoining session for an incidental
		# message (rtc state, room list): drop it instead. Only an explicit
		# create/join request may switch servers.
		if _rejoin_active or not _room.is_empty() or _rejoin_token != "":
			return
	if _ws != null and _ws_url == url and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_room = {}
		_leaving = false
		_pending_room_closed = {}
		_send(msg)
		return
	if _ws != null and _ws_url == url and _ws.get_ready_state() == WebSocketPeer.STATE_CONNECTING:
		_pending = msg
		return
	disconnect_server()
	_pending = msg
	_ws_url = url
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 131072
	_ws.outbound_buffer_size = 131072
	_last_state = -1
	_connecting = true
	_connect_ms = Time.get_ticks_msec()
	_set_status("connecting")
	var err := _ws.connect_to_url(url)
	if err != OK:
		_fail("Cannot open connection to %s (error %d)" % [url, err])


func _poll_socket() -> void:
	if _ws == null:
		return
	_ws.poll()
	var st := _ws.get_ready_state()
	if st == WebSocketPeer.STATE_CONNECTING:
		if _connecting and Time.get_ticks_msec() - _connect_ms > CONNECT_TIMEOUT_MS:
			if _rejoin_active:
				_retry_rejoin_later()
			else:
				_fail("Server not reachable at %s" % _ws_url)
		_last_state = st
		return
	if st == WebSocketPeer.STATE_OPEN:
		if _last_state != WebSocketPeer.STATE_OPEN:
			_last_state = st
			_connecting = false
			if not _rejoin_active:
				_set_status("connected")
			if not _pending.is_empty():
				var p := _pending.duplicate()
				_pending = {}
				_send(p)
		while _ws != null and _ws.get_available_packet_count() > 0:
			var text := _ws.get_packet().get_string_from_utf8()
			var parsed: Variant = JSON.parse_string(text)
			if typeof(parsed) == TYPE_DICTIONARY:
				_handle_message(parsed)
		return
	if st == WebSocketPeer.STATE_CLOSING:
		return
	# STATE_CLOSED
	var was_open := _last_state == WebSocketPeer.STATE_OPEN
	var was_connecting := _connecting
	var old_url := _ws_url
	var had_room := not _room.is_empty()
	var was_leaving := _leaving
	var was_host := is_host()
	var was_rejoin := _rejoin_active
	_ws = null
	_ws_url = ""
	_pending = {}
	_connecting = false
	_last_state = -1
	_client_id = 0
	_apply_char_pending = false
	_leaving = false
	if was_rejoin:
		# A socket attempt during auto-rejoin died (network still down, or the
		# server rejected it and closed): keep the seat attempt alive and retry
		# until the 30 s window deadline.
		if _room.is_empty():
			_fail_rejoin()
		else:
			_retry_rejoin_later()
		return
	_room = {}
	if was_open:
		_set_status("idle")
		# An unexpected close while we were in a room. A host (or a guest with
		# no rejoin token) is gone: the server dissolves the room on the host's
		# drop, so tell the match to bail out instead of freezing with a dead
		# connection. A non-host with a rejoin token silently re-connects into
		# the same seat within the 30 s window instead (no room_left, no
		# CONNECTION LOST notice) — the match keeps running in place.
		# A self-requested leave (was_leaving) is not an error: the "left"
		# reply usually already handled it.
		if had_room and not was_leaving:
			if not was_host and _can_rejoin(old_url):
				_start_rejoin(old_url)
				return
			_clear_rejoin()
			_pending_notice = CONNECTION_LOST_NOTICE
			room_left.emit("Connection lost")
			_error("Connection lost — disconnected from the server")
		else:
			_clear_rejoin()
			_error("Disconnected from server")
	elif was_connecting:
		_fail("Could not connect to server %s" % old_url)


# --- non-host auto-rejoin (30 s window) -------------------------------------

func _can_rejoin(old_url: String) -> bool:
	return _rejoin_token != "" and _rejoin_code != "" and old_url != ""


func _start_rejoin(old_url: String) -> void:
	_rejoin_active = true
	_rejoin_url = old_url
	_rejoin_deadline_ms = Time.get_ticks_msec() + REJOIN_WINDOW_MS - REJOIN_MARGIN_MS
	_rejoin_retry_ms = 0
	_set_status("connecting")
	_reconnect_rejoin()


func _reconnect_rejoin() -> void:
	_pending = {"t": "rejoin", "code": _rejoin_code, "token": _rejoin_token}
	_ws_url = _rejoin_url
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 131072
	_ws.outbound_buffer_size = 131072
	_last_state = -1
	_connecting = true
	_connect_ms = Time.get_ticks_msec()
	var err := _ws.connect_to_url(_rejoin_url)
	if err != OK:
		_retry_rejoin_later()


func _retry_rejoin_later() -> void:
	_ws = null
	_ws_url = ""
	_pending = {}
	_connecting = false
	_last_state = -1
	_rejoin_retry_ms = Time.get_ticks_msec() + REJOIN_RETRY_MS


func _tick_rejoin() -> void:
	if not _rejoin_active:
		return
	var now := Time.get_ticks_msec()
	if now >= _rejoin_deadline_ms:
		_fail_rejoin()
		return
	if _ws == null and now >= _rejoin_retry_ms:
		_reconnect_rejoin()


## The 30 s rejoin window ran out (or the server rejected the token): give up
## and take the normal "connection lost" path — notice for the title screen,
## room_left so the match bails out to the title, error for the lobby.
func _fail_rejoin() -> void:
	_clear_rejoin()
	if _ws != null:
		_ws.close()
	_reset_connection()
	_set_status("idle")
	_pending_notice = CONNECTION_LOST_NOTICE
	room_left.emit("Connection lost")
	_error("Connection lost — disconnected from the server")


func _send(msg: Dictionary) -> void:
	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	_ws.send_text(JSON.stringify(msg))


func _handle_message(msg: Dictionary) -> void:
	match str(msg.get("t", "")):
		"welcome":
			_client_id = int(msg.get("id", 0))
		"room":
			_solo = false
			_leaving = false
			var old_ids: Array = _room_player_ids()
			_room = msg.get("room", {})
			var new_ids: Array = _room_player_ids()
			# Someone else joined / left the lobby while we were already in it.
			# (Joining a room yourself has old_ids == [] -> no sound.)
			if not old_ids.is_empty() and old_ids != new_ids:
				for pid in new_ids:
					if int(pid) != _client_id and not old_ids.has(pid):
						Sfx.play_ui("sfx_room_join", -4.0)
						break
				for pid in old_ids:
					if int(pid) != _client_id and not new_ids.has(pid):
						Sfx.play_ui("sfx_room_leave", -4.0)
						break
			_set_status("in_room")
			_update_overlay_room()
			room_updated.emit(_room)
		"rooms":
			_rooms = msg.get("rooms", [])
			rooms_updated.emit(_rooms)
			_overlay_call("set_available_rooms", [_rooms])
		"started":
			_solo = false
			_leaving = false
			_room = msg.get("room", {})
			_room["started"] = true
			_update_overlay_room()
			game_started.emit(_room)
			_enter_game()
		"left":
			var reason := str(msg.get("reason", "Left room"))
			var self_leave := _leaving
			# Older worker/room-server builds dissolved the room by sending
			# `left` with this reason to the remaining players; treat it as the
			# dedicated `room_closed` event so they still get the popup.
			if not self_leave and _is_room_master_left_reason(reason):
				_handle_room_closed(reason, "")
				return
			var was_in_room := is_in_room()
			_room = {}
			_leaving = false
			if self_leave:
				_clear_rejoin()
			if is_connected_server():
				_set_status("connected")
			room_left.emit(reason)
			if was_in_room and not self_leave and _overlay_valid():
				_overlay.call("set_error", reason)
		"room_closed":
			_handle_room_closed(
				str(msg.get("reason", "Room master left")),
				str(msg.get("name", ""))
			)
		"token":
			_apply_rejoin_token(msg)
		"rejoined":
			_handle_rejoined(msg)
		"error":
			if _rejoin_active:
				# A rejected rejoin attempt is usually transient: our new
				# socket can reach the server before it has processed the old
				# socket's close, so the seat is not bookable for an instant.
				# Drop this socket and retry until the 30 s deadline instead of
				# losing the seat on the first rejection.
				if _ws != null:
					_ws.close()
				_retry_rejoin_later()
			else:
				_error(str(msg.get("message", "Server error")))
		"game":
			game_message.emit(int(msg.get("from", 0)), msg.get("d", {}))
		"rtc":
			rtc_message.emit(int(msg.get("from", 0)), msg.get("d", {}))
		"pong":
			pass
		_:
			pass


func _enter_game() -> void:
	if not auto_enter_game:
		return
	_apply_char_pending = true
	var cs := get_tree().current_scene
	if cs != null and cs.scene_file_path == MAIN_SCENE:
		return
	# Enter the match through the loading screen (it loads main.tscn and swaps
	# it in once the city is built), so host start and joined-game start both
	# get the same loading transition as boot.
	LoadingScreenScript.load_scene(get_tree(), MAIN_SCENE)


func _apply_player_selection_if_ready() -> void:
	if not _apply_char_pending:
		return
	var cs := get_tree().current_scene
	if cs == null or cs.scene_file_path != MAIN_SCENE:
		return
	var pl: Node = cs.get_node_or_null("Player")
	if pl == null:
		pl = cs.find_child("Player", true, false)
	if pl == null:
		return
	_apply_char_pending = false
	if pl.has_method("select_character"):
		pl.call("select_character", my_char())
	# Spread players at spawn by roster order (host stays at the default spot).
	var idx := 0
	var players: Array = _room.get("players", [])
	for i in players.size():
		if int(players[i].get("id", -1)) == _client_id:
			idx = i
			break
	if idx > 0 and pl is Node3D:
		var off := _spawn_offset(idx)
		(pl as Node3D).global_position = SPAWN_ORIGIN + off


# --- lobby UI hookup (no UI files edited) ----------------------------------

func _apply_rejoin_token(msg: Dictionary) -> void:
	var token := str(msg.get("token", ""))
	var code := str(msg.get("code", ""))
	if token == "" or code == "":
		return
	if not is_in_room() or is_host():
		return
	_rejoin_token = token
	_rejoin_code = code


func _handle_rejoined(msg: Dictionary) -> void:
	_rejoin_active = false
	_rejoin_deadline_ms = 0
	_rejoin_retry_ms = 0
	_rejoin_url = ""
	_solo = false
	_leaving = false
	_client_id = int(msg.get("id", _client_id))
	_room = msg.get("room", {})
	_set_status("in_room")
	_update_overlay_room()
	rejoined.emit(_room)
	room_updated.emit(_room)
	# Already in the match: keep the player where they are (the host resyncs
	# hp/kills/position; GameMode listens to `rejoined` and sends a sync
	# request). Only enter the game when the scene is not up yet.
	var cs := get_tree().current_scene
	if cs == null or cs.scene_file_path != MAIN_SCENE:
		_enter_game()


func _handle_room_closed(reason: String, host_name: String) -> void:
	var self_leave := _leaving
	_clear_rejoin()
	_room = {}
	_leaving = false
	if is_connected_server():
		_set_status("connected")
	if self_leave:
		# We had already asked to leave (RETURN TO TITLE / LEAVE ROOM) when the
		# room master's leave dissolved the room: no popup for us, it's just our
		# own leave arriving.
		room_left.emit(reason)
		return
	var overlay_handles := _overlay_valid() and _overlay.has_method("show_room_master_left")
	if overlay_handles:
		_overlay.call("show_room_master_left", reason, host_name)
	else:
		# The lobby overlay is not on screen (in game, or the event arrived
		# while the loading screen was up): keep the event until the PvP HUD
		# (consume_room_closed in _ready / _on_net_room_closed) or the next
		# title's lobby overlay asks for it.
		_pending_room_closed = {"reason": reason, "host": host_name}
	room_closed.emit(reason, host_name)


func _is_room_master_left_reason(reason: String) -> bool:
	var r := reason.to_lower()
	return r.contains("host left") or r.contains("room master left")


func _ensure_overlay() -> void:
	var cs := get_tree().current_scene
	if cs == null or not cs.has_method("get_lobby_overlay"):
		if _overlay_valid():
			_overlay = null
			_overlay_hooked = false
		return
	var ov: Variant = cs.call("get_lobby_overlay")
	if ov == null or not is_instance_valid(ov):
		return
	if _overlay_valid() and _overlay == ov and _overlay_hooked:
		return
	_overlay = ov
	_overlay_hooked = true
	_hook("create_room_requested", _on_ui_create_room)
	_hook("join_room_requested", _on_ui_join_room)
	_hook("leave_room_requested", _on_ui_leave_room)
	_hook("ready_toggled", _on_ui_ready_toggled)
	_hook("character_selected", _on_ui_character_selected)
	_hook("start_match_requested", _on_ui_start_match)
	_hook("mode_selected", _on_ui_mode_selected)
	_hook("closed", _on_ui_closed)
	if is_in_room():
		_update_overlay_room()
	_overlay_call("set_room_mode", [selected_mode])
	_overlay_call("set_available_rooms", [_rooms])
	if not _pending_room_closed.is_empty():
		var pending := _pending_room_closed
		_pending_room_closed = {}
		_overlay_call("show_room_master_left", [str(pending.get("reason", "")), str(pending.get("host", ""))])
	if _pending_notice != "":
		var notice := _pending_notice
		_pending_notice = ""
		_overlay_call("show_notice", [notice])


func _overlay_valid() -> bool:
	return _overlay != null and is_instance_valid(_overlay)


## While the Join Room panel is open, keep a connection to the default server
## and refresh the listed rooms (2 s) so `set_available_rooms` has data to show.
func _poll_join_list() -> void:
	if not _overlay_valid() or is_in_room():
		return
	if not _overlay.visible:
		return
	var join_panel: Variant = _overlay.get("_join_panel")
	if join_panel == null or not (join_panel is CanvasItem):
		return
	if not (join_panel as CanvasItem).visible:
		return
	var url := default_server_url()
	if _ws == null or _ws_url != url:
		_send_when_connected(url, {"t": "list"})
		_last_list_ms = Time.get_ticks_msec()
		return
	if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN and Time.get_ticks_msec() - _last_list_ms >= 2000:
		_last_list_ms = Time.get_ticks_msec()
		_send({"t": "list"})


func _hook(sig: String, cb: Callable) -> void:
	if not _overlay_valid():
		return
	if not _overlay.has_signal(sig):
		return
	if not _overlay.is_connected(sig, cb):
		_overlay.connect(sig, cb)


func _overlay_call(method: String, args: Array) -> void:
	if _overlay_valid() and _overlay.has_method(method):
		_overlay.callv(method, args)


func _overlay_selected_char() -> String:
	if _overlay_valid():
		var c: Variant = _overlay.get("_selected_char")
		if c != null and str(c) != "":
			return _clean_char(str(c))
	return _local_char


func _on_ui_create_room(player_name: String) -> void:
	create_room(player_name, _overlay_selected_char())


func _on_ui_join_room(room_code_or_addr: String, player_name: String) -> void:
	join_room(room_code_or_addr, player_name, _overlay_selected_char())


func _on_ui_leave_room() -> void:
	leave_room()


func _on_ui_ready_toggled(is_ready: bool) -> void:
	set_ready(is_ready)


func _on_ui_character_selected(char_id: String) -> void:
	set_character(char_id)


func _on_ui_start_match() -> void:
	request_start()


func _on_ui_mode_selected(mode: String) -> void:
	set_mode(mode)


func _on_ui_closed() -> void:
	if not is_in_room():
		disconnect_server()


func _update_overlay_room() -> void:
	if not is_in_room() or _leaving:
		return
	if not _overlay_valid():
		return
	var players_ui: Array = []
	for p in _room.get("players", []):
		players_ui.append({
			"name": str(p.get("name", "Player")),
			"char_id": str(p.get("char", "cyt")),
			"is_host": bool(p.get("host", false)),
			"ready": bool(p.get("ready", false)),
		})
	var status_text := ""
	if is_host():
		status_text = "HOSTING • %d/6 PLAYERS" % players_ui.size()
	else:
		status_text = "JOINED • %d/6 PLAYERS" % players_ui.size()
	_overlay_call("set_room_state", [room_code(), is_host(), players_ui, status_text, room_mode()])


# --- helpers ---------------------------------------------------------------

func _set_status(s: String) -> void:
	if _status != s:
		_status = s
		status_changed.emit(_status)


func _error(message: String) -> void:
	error_occurred.emit(message)
	_overlay_call("set_error", [message])


func _fail(message: String) -> void:
	if _ws != null:
		_ws.close()
	_clear_rejoin()
	_reset_connection()
	_pending_room_closed = {}
	_set_status("idle")
	_error(message)


func _normalize_url(raw: String) -> String:
	var s := raw.strip_edges()
	if s == "":
		return DEFAULT_SERVER_URL
	if not s.contains("://"):
		s = "ws://" + s
	if s.begins_with("http://"):
		s = "ws://" + s.substr(7)
	elif s.begins_with("https://"):
		s = "wss://" + s.substr(8)
	var scheme_end := s.find("://")
	if scheme_end == -1 or s.length() <= scheme_end + 3:
		return DEFAULT_SERVER_URL
	return s


func _looks_like_code(t: String) -> bool:
	if t.length() != 6:
		return false
	for i in 6:
		var ch := t[i]
		if not ((ch >= "A" and ch <= "Z") or (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9")):
			return false
	return true


func _clean_name(raw: String) -> String:
	var n := raw.strip_edges()
	if n == "":
		n = "Player"
	if n.length() > 16:
		n = n.substr(0, 16)
	return n


func _clean_char(raw: String) -> String:
	var c := raw.strip_edges().to_lower()
	return c if CHARS.has(c) else "cyt"


func _my_player() -> Dictionary:
	if not is_in_room():
		return {}
	for p in _room.get("players", []):
		if int(p.get("id", -1)) == _client_id:
			return p
	return {}


## Spawn spread: host at origin, others alternating left/right along X.
func _spawn_offset(idx: int) -> Vector3:
	if idx <= 0:
		return Vector3.ZERO
	var side := 1.0 if idx % 2 == 1 else -1.0
	var slot := int((idx + 1) / 2)
	return Vector3(side * float(slot) * SPAWN_OFFSET_X, 0.0, 0.0)


func _web_query_param(param_name: String) -> String:
	if not OS.has_feature("web"):
		return ""
	var js := "(() => { try { return new URLSearchParams(window.location.search).get('%s') || ''; } catch (e) { return ''; } })()" % param_name
	var v: Variant = JavaScriptBridge.eval(js, true)
	return str(v) if v != null else ""
