extends SceneTree
## Headless end-to-end probe for room_server.gd + NetSession.gd (no UI).

const PORT := 17777
const URL := "ws://127.0.0.1:17777"

var server: Node
var a: Node
var b: Node
var c: Node
var d: Node
var fails: Array = []
var log_a: Array = []
var log_b: Array = []
var log_c: Array = []
var log_d: Array = []


func _initialize() -> void:
	_run()


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[netprobe] ok   " + label)
	else:
		fails.append(label)
		print("[netprobe] FAIL " + label)


func _wait(seconds: float) -> void:
	await create_timer(seconds).timeout


func _make_client(events: Array) -> Node:
	var n: Node = load("res://autoload/NetSession.gd").new()
	n.auto_enter_game = false
	n.status_changed.connect(func(s: String) -> void: events.append("status:" + s))
	n.room_updated.connect(func(r: Dictionary) -> void: events.append("room:" + str(r.get("code", "")) + ":" + str(r.get("players", []).size())))
	n.rooms_updated.connect(func(rs: Array) -> void: events.append("rooms:" + str(rs.size())))
	n.error_occurred.connect(func(m: String) -> void: events.append("error:" + m))
	n.room_left.connect(func(r: String) -> void: events.append("left:" + r))
	if n.has_signal("room_closed"):
		n.room_closed.connect(func(r: String, h: String) -> void: events.append("closed:" + r + ":" + h))
	n.game_started.connect(func(_r: Dictionary) -> void: events.append("started"))
	n.game_message.connect(func(from: int, db: Dictionary) -> void: events.append("game:" + str(from) + ":" + str(int(db.get("n", -1)))))
	return n


func _has(events: Array, prefix: String) -> bool:
	for e in events:
		if str(e).begins_with(prefix):
			return true
	return false


func _has_suffix(events: Array, suffix: String) -> bool:
	for e in events:
		if str(e).ends_with(suffix):
			return true
	return false


func _run() -> void:
	OS.set_environment("NOVAHA_SERVER", URL)
	OS.set_environment("NOVAHA_PORT", str(PORT))
	server = load("res://scripts/net/room_server.gd").new()
	root.add_child(server)
	await _wait(0.3)
	a = _make_client(log_a)
	b = _make_client(log_b)
	root.add_child(a)
	root.add_child(b)
	await _wait(0.2)

	# --- create room ---
	a.create_room("Host", "john")
	await _wait(0.5)
	_check(a.is_in_room(), "A in room after create")
	_check(a.is_host(), "A is host")
	_check(a.room_code().length() == 6, "room code length 6 (" + a.room_code() + ")")
	_check(a.my_char() == "john", "A char john")
	var code: String = a.room_code()

	# --- list rooms from a fresh client (auto-connects) ---
	d = _make_client(log_d)
	root.add_child(d)
	await _wait(0.2)
	d.list_rooms()
	await _wait(0.5)
	_check(_has(log_d, "rooms:1"), "list shows 1 open room")
	_check(server._rooms_wire().size() == 1 and str(server._rooms_wire()[0].get("code", "")) == code, "server rooms wire has code")

	# --- join by room code ---
	b.join_room(code, "Guest", "kaho")
	await _wait(0.5)
	_check(b.is_in_room() and not b.is_host(), "B joined, not host")
	_check(a.get_room().get("players", []).size() == 2, "A sees 2 players")
	_check(b.get_room().get("players", []).size() == 2, "B sees 2 players")
	_check(b.my_char() == "kaho", "B char kaho")

	# --- ready toggle ---
	b.set_ready(true)
	await _wait(0.3)
	var b_ready := false
	for p in a.get_room().get("players", []):
		if str(p.get("name", "")) == "Guest":
			b_ready = bool(p.get("ready", false))
	_check(b_ready, "B ready visible to A")

	# --- character change ---
	b.set_character("yoga")
	await _wait(0.3)
	_check(b.my_char() == "yoga", "B char yoga")
	var a_sees_yoga := false
	for p in a.get_room().get("players", []):
		if str(p.get("name", "")) == "Guest":
			a_sees_yoga = str(p.get("char", "")) == "yoga"
	_check(a_sees_yoga, "A sees B char yoga")

	# --- non-host start rejected ---
	b.request_start()
	await _wait(0.3)
	_check(_has(log_b, "error:Only the host"), "non-host start rejected")

	# --- leave, then re-join via IP:PORT with empty code (auto-join only open room) ---
	b.leave_room()
	await _wait(0.4)
	_check(not b.is_in_room(), "B left room")
	_check(_has(log_b, "left:You left the room"), "B got left reason")
	_check(a.get_room().get("players", []).size() == 1, "A sees 1 player after B leaves")

	b.join_room("127.0.0.1:17777", "Guest2", "cyt")
	await _wait(0.5)
	_check(b.is_in_room() and b.room_code() == code, "B re-joined by IP:PORT auto-code")
	_check(a.get_room().get("players", []).size() == 2, "A sees 2 again")
	b.set_ready(true)
	await _wait(0.2)

	# --- host start ---
	a.request_start()
	await _wait(0.5)
	_check(_has(log_a, "started") and _has(log_b, "started"), "both get game_started")

	# --- game relay ---
	a.send_game({"n": 7})
	await _wait(0.4)
	_check(_has(log_b, "game:") and _has_suffix(log_b, ":7"), "B receives relayed game packet")
	_check(not _has(log_a, "game:"), "A does not receive its own relay")

	# --- bad code error ---
	c = _make_client(log_c)
	root.add_child(c)
	await _wait(0.2)
	c.join_room("ZZZZZZ", "Nobody", "fulk")
	await _wait(0.5)
	_check(_has(log_c, "error:Room ZZZZZZ not found"), "bad code error")

	# --- host leaves -> room closes, member gets room_closed (not room_left) ---
	var left_before := log_b.filter(func(e: String) -> bool: return e.begins_with("left:")).size()
	a.leave_room()
	await _wait(0.5)
	_check(not a.is_in_room(), "A left")
	_check(_has(log_b, "closed:Room master left:Host"), "B told room master left (room_closed)")
	_check(log_b.filter(func(e: String) -> bool: return e.begins_with("left:")).size() == left_before, "B got no plain left event on host leave")
	_check(not b.is_in_room(), "B room cleared on host leave")
	_check(server._rooms_wire().is_empty(), "server has no open rooms")

	# --- disconnect ---
	d.disconnect_server()
	await _wait(0.3)
	_check(not d.is_connected_server(), "D disconnected cleanly")

	print("[netprobe] " + ("ALL PASS" if fails.is_empty() else ("FAILED: " + str(fails))))
	quit(0 if fails.is_empty() else 1)
