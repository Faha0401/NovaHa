extends SceneTree
##
## Two-process desync probe for the authoritative-host prototype in
## scripts/net/net_game.gd. Start a local room server (tools/room_server.gd)
## on ws://127.0.0.1:7777, then run two headless Godot processes:
##
##   godot --headless --path . --script tools/_desync_peer.gd -- --role=host --out=<json> --code=<file>
##   godot --headless --path . --script tools/_desync_peer.gd -- --role=client --out=<json> --code=<file>
##
## One process per peer so that groups ("destructible", "net_game") belong to
## that peer only, matching the real multiplayer layout.
##

class FakePlayer extends Node3D:
	var _char_id: String = "cyt"
	var velocity: Vector3 = Vector3.ZERO
	func _init() -> void:
		var v := Node3D.new()
		v.name = "Visual"
		add_child(v)

const BUILDING_SCENE := "res://scenes/world/buildings/building_A.tscn"
const NET_GAME_SCRIPT := "res://scripts/net/net_game.gd"
const NET_SESSION_SCRIPT := "res://autoload/NetSession.gd"

var _role := "host"
var _out_path := ""
var _code_path := ""


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--role="):
			_role = s.substr(7)
		elif s.begins_with("--out="):
			_out_path = s.substr(6)
		elif s.begins_with("--code="):
			_code_path = s.substr(7)
	_run.call_deferred()


func _run() -> void:
	var world := Node3D.new()
	world.name = "World"
	root.add_child(world)
	var session: Node = load(NET_SESSION_SCRIPT).new()
	session.name = "NetSession"
	session.auto_enter_game = false
	world.add_child(session)
	var is_host := _role == "host"

	if is_host:
		session.call("create_room", "Host", "cyt")
		if not await _wait_until(func() -> bool: return bool(session.call("is_in_room")), 8000):
			_fail("host: room not created")
			return
		_write_text(_code_path, str((session.call("get_room") as Dictionary).get("code", "")))
		session.call("set_ready", true)
		if not await _wait_until(func() -> bool: return _all_ready(session), 15000):
			_fail("host: guest never became ready")
			return
		session.call("request_start")
		if not await _wait_until(func() -> bool: return bool((session.call("get_room") as Dictionary).get("started", false)), 20000):
			_fail("host: match never started")
			return
	else:
		if not await _wait_file(_code_path, 15000):
			_fail("client: code file never appeared")
			return
		var code := _read_text(_code_path).strip_edges()
		session.call("join_room", code, "Client", "cyt")
		if not await _wait_until(func() -> bool: return bool(session.call("is_in_room")), 15000):
			_fail("client: join failed")
			return
		session.call("set_ready", true)
		if not await _wait_until(func() -> bool: return bool((session.call("get_room") as Dictionary).get("started", false)), 20000):
			_fail("client: match never started")
			return

	var building: Node3D = (load(BUILDING_SCENE) as PackedScene).instantiate()
	world.add_child(building)
	var player := FakePlayer.new()
	player.name = "Player"
	world.add_child(player)
	player.position = Vector3(0.0, 1.2, 30.0) if is_host else Vector3(2.2, 1.2, 30.0)
	var net_game: Node = load(NET_GAME_SCRIPT).new()
	net_game.set("net_session_override", session)
	world.add_child(net_game)

	await create_timer(0.6).timeout
	var standing_before: int = int(building.call("shards_standing"))
	var room: Dictionary = session.call("get_room")
	var host_id := int(room.get("host", 0))
	var my_id := int(session.call("my_id"))

	if is_host:
		await _move_over(player, Vector3(5.0, 0.5, 20.0), 0.9)
		await _move_over(player, Vector3(-4.0, 0.5, 22.0), 0.9)
		await create_timer(0.2).timeout
		WorldDamage.hit(building, Vector3(0.0, 1.0, 0.0), 4.0, 100.0)
		await create_timer(0.5).timeout
		await _storm(building)
		await _move_over(player, Vector3(1.0, 0.5, 18.0), 0.5)
		await create_timer(0.5).timeout
	else:
		await _move_over(player, Vector3(9.0, 0.5, 25.0), 0.9)
		await _move_over(player, Vector3(11.0, 0.5, 27.0), 0.9)
		await create_timer(0.2).timeout
		WorldDamage.hit(building, Vector3(0.0, 1.0, 0.0), 4.0, 100.0)
		await create_timer(0.5).timeout
		await _storm(building)
		# Local desync: teleport 100+ m ahead; the host snapshot must snap us back.
		player.global_position = Vector3(100.0, 0.5, 100.0)
		await create_timer(0.3).timeout
		await create_timer(0.7).timeout

	var stats: Dictionary = net_game.call("desync_stats")
	var other_id := host_id if not is_host else _other_player_id(room, my_id)
	var av: Node3D = null
	if other_id > 0:
		av = net_game.call("get_avatar", other_id) as Node3D
	var my_pos := player.global_position
	var out := {
		"role": _role,
		"my_id": my_id,
		"host_id": host_id,
		"standing_before": standing_before,
		"standing_after": int(building.call("shards_standing")),
		"avatars": int(net_game.call("avatar_count")),
		"my_pos": _vec(my_pos),
		"remote_avatar_id": other_id,
		"remote_avatar_pos": _vec(av.global_position) if av != null and is_instance_valid(av) else null,
		"reconciles": int(stats.get("reconciles", 0)),
		"last_error": float(stats.get("last_error", 0.0)),
		"dropped": int(stats.get("dropped", 0)),
		"tick": int(stats.get("tick", 0)),
		"dreq": int(stats.get("dreq", 0)),
		"dmg_sent": int(stats.get("dmg_sent", 0)),
		"dmg_received": int(stats.get("dmg_received", 0)),
	}
	print("[dp] ", JSON.stringify(out))
	_write_text(_out_path, JSON.stringify(out))
	await create_timer(0.1).timeout
	quit(0)


## Simulates a projectile calling WorldDamage.hit every physics frame for about
## 1.2 s (36 calls). The network layer must throttle this to at most one "dreq"
## per client per DREQ_INTERVAL_MS and a single "dmg" broadcast.
func _storm(building: Node3D) -> void:
	for i in 36:
		WorldDamage.hit(building, Vector3(0.0, 1.0, 0.0), 4.0, 100.0)
		await create_timer(0.033).timeout


func _other_player_id(room: Dictionary, my_id: int) -> int:
	var players: Array = room.get("players", [])
	for p in players:
		if p is Dictionary:
			var pid := int((p as Dictionary).get("id", -1))
			if pid > 0 and pid != my_id:
				return pid
	return -1


func _move_over(player: Node3D, target: Vector3, seconds: float) -> void:
	var from := player.global_position
	var start := Time.get_ticks_msec()
	while true:
		var t := float(Time.get_ticks_msec() - start) / 1000.0
		if t >= seconds:
			break
		player.global_position = from.lerp(target, t / seconds)
		await process_frame
	player.global_position = target


func _all_ready(session: Node) -> bool:
	var room: Dictionary = session.call("get_room")
	var players: Array = room.get("players", [])
	if players.size() < 2:
		return false
	for p in players:
		if p is Dictionary and not bool((p as Dictionary).get("ready", false)):
			return false
	return true


func _vec(v: Vector3) -> Array:
	return [snappedf(v.x, 0.001), snappedf(v.y, 0.001), snappedf(v.z, 0.001)]


func _wait_until(cond: Callable, timeout_ms: int) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		if cond.call():
			return true
		await process_frame
	return false


func _wait_file(path: String, timeout_ms: int) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		if FileAccess.file_exists(path):
			return true
		await create_timer(0.05).timeout
	return false


func _write_text(path: String, text: String) -> void:
	if path == "":
		return
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()


func _read_text(path: String) -> String:
	if path == "" or not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text() if f != null else ""


func _fail(msg: String) -> void:
	print("[dp] FAIL ", msg)
	_write_text(_out_path, JSON.stringify({"role": _role, "error": msg}))
	quit(1)
