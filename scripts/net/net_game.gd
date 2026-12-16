extends Node
##
## In-game multiplayer sync (Phase 1). Child of scenes/main.tscn.
##
## Does nothing in single-player or in the lobby. While a started room is active:
##   - spawns a RemotePlayer avatar for every other room member (roster order
##     gives the same spawn spread NetSession uses for the local player),
##   - broadcasts the local player's position / facing / horizontal speed at
##     15 Hz through NetSession.send_game() (relayed by room_server to the
##     other members),
##   - feeds incoming state packets into the matching avatar, which
##     interpolates between packets.
##
## Packet: {"k":"p", "p":[x,y,z], "y": facing yaw, "s": horizontal speed, "c": char id}
##

signal remote_avatar_spawned(peer_id: int, avatar: Node3D)

const RemotePlayerScript := preload("res://scripts/characters/remote_player.gd")
const SEND_INTERVAL := 1.0 / 15.0
const SPAWN_ORIGIN := Vector3(0.0, 1.2, 30.0)
const SPAWN_OFFSET_X := 2.2

## Overridable for probes (instances of NetSession created outside /root).
var net_session_override: Node = null

var _session: Node = null
var _player: Node3D = null
var _container: Node3D = null
var _avatars: Dictionary = {}   # peer id -> RemotePlayer
var _running: bool = false
var _send_accum: float = 0.0


func _ready() -> void:
	_session = net_session_override if net_session_override != null else get_node_or_null("/root/NetSession")
	_player = get_parent().get_node_or_null("Player") as Node3D
	_container = Node3D.new()
	_container.name = "RemotePlayers"
	add_child(_container)
	if _session != null:
		_hook("game_message", _on_game_message)
		_hook("room_updated", _on_room_updated)
		_hook("room_left", _on_room_left)
	_start_if_needed()


func _hook(sig: String, cb: Callable) -> void:
	if _session != null and _session.has_signal(sig) and not _session.is_connected(sig, cb):
		_session.connect(sig, cb)


func _physics_process(delta: float) -> void:
	if not _running:
		_start_if_needed()
		if not _running:
			return
	if _session == null or not bool(_session.call("is_in_room")):
		_running = false
		_clear_avatars()
		return
	_send_accum += delta
	if _send_accum < SEND_INTERVAL:
		return
	_send_accum = 0.0
	if _player == null or not is_instance_valid(_player):
		return
	var pos := _player.global_position
	var visual := _player.get_node_or_null("Visual") as Node3D
	var yaw := 0.0
	if visual != null:
		yaw = visual.rotation.y
	var speed := 0.0
	var v: Variant = _player.get("velocity")
	if v is Vector3:
		speed = Vector2((v as Vector3).x, (v as Vector3).z).length()
	var cid := str(_player.get("_char_id"))
	_session.call("send_game", {
		"k": "p",
		"p": [pos.x, pos.y, pos.z],
		"y": yaw,
		"s": speed,
		"c": cid,
	})


func _start_if_needed() -> void:
	if _running or _session == null or _player == null:
		return
	if not bool(_session.call("is_in_room")):
		return
	var room: Dictionary = _session.call("get_room")
	if not bool(room.get("started", false)):
		return
	_running = true
	_sync_roster(room)


func _sync_roster(room: Dictionary) -> void:
	var my_id := int(_session.call("my_id"))
	var alive: Dictionary = {}
	var players: Array = room.get("players", [])
	for i in players.size():
		var p: Dictionary = players[i]
		var pid := int(p.get("id", -1))
		if pid == my_id or pid < 0:
			continue
		alive[pid] = true
		var cid := str(p.get("char", "cyt"))
		var pname := str(p.get("name", "Player"))
		if not _avatars.has(pid):
			_spawn_avatar(pid, cid, pname, _spawn_position(i))
		else:
			var av: Node3D = _avatars[pid]
			if is_instance_valid(av) and str(av.get("char_id")) != cid:
				av.call("setup", pid, cid, pname)
	for pid in _avatars.keys():
		if not alive.has(pid):
			var old: Node3D = _avatars[pid]
			_avatars.erase(pid)
			if is_instance_valid(old):
				old.queue_free()


func _spawn_position(idx: int) -> Vector3:
	if idx <= 0:
		return SPAWN_ORIGIN
	var side := 1.0 if idx % 2 == 1 else -1.0
	var slot := int((idx + 1) / 2)
	return SPAWN_ORIGIN + Vector3(side * float(slot) * SPAWN_OFFSET_X, 0.0, 0.0)


func _spawn_avatar(pid: int, cid: String, pname: String, pos: Vector3) -> Node3D:
	var av: Node3D = RemotePlayerScript.new()
	av.name = "Remote_%d" % pid
	_container.add_child(av)
	av.global_position = pos
	av.call("setup", pid, cid, pname)
	_avatars[pid] = av
	remote_avatar_spawned.emit(pid, av)
	return av


func _on_game_message(from_id: int, data: Dictionary) -> void:
	if not _running:
		_start_if_needed()
	if not _running or _session == null:
		return
	if str(data.get("k", "")) != "p":
		return
	var pv: Variant = data.get("p", null)
	if not (pv is Array) or (pv as Array).size() != 3:
		return
	var arr: Array = pv
	var cid := str(data.get("c", "cyt"))
	var av: Node3D = _avatars.get(from_id)
	if av == null:
		var room: Dictionary = _session.call("get_room")
		var players: Array = room.get("players", [])
		var idx := 0
		var pname := "Player"
		for i in players.size():
			var p: Dictionary = players[i]
			if int(p.get("id", -1)) == from_id:
				idx = i
				pname = str(p.get("name", "Player"))
				break
		av = _spawn_avatar(from_id, cid, pname, _spawn_position(idx))
	elif str(av.get("char_id")) != cid:
		av.call("setup", from_id, cid)
	if is_instance_valid(av):
		av.call("apply_state",
			Vector3(float(arr[0]), float(arr[1]), float(arr[2])),
			float(data.get("y", 0.0)),
			float(data.get("s", 0.0)))


func _on_room_updated(room: Dictionary) -> void:
	if _running:
		_sync_roster(room)


func _on_room_left(_reason: String) -> void:
	_running = false
	_clear_avatars()


func _clear_avatars() -> void:
	for pid in _avatars.keys():
		var av: Variant = _avatars[pid]
		if av != null and is_instance_valid(av):
			(av as Node).queue_free()
	_avatars.clear()


## Probe / future HUD helpers.
func get_avatar(peer_id: int) -> Node3D:
	return _avatars.get(peer_id, null) as Node3D


func avatar_count() -> int:
	return _avatars.size()


func is_running() -> bool:
	return _running
