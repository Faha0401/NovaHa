extends Node
##
## In-game multiplayer sync — desync-prevention prototype (authoritative host).
##
## Child of scenes/main.tscn, group "net_game". Does nothing in single-player
## or in the lobby. While a started room is active:
##
##   - The HOST is the single source of truth for player state and world
##     damage. It publishes a snapshot at 20 Hz:
##       {k:"s", t:tick, p:[{i:id, p:[x,y,z], y:yaw, s:speed, c:char}, ...]}
##     and applies destructive hits once, in order, broadcasting each hit:
##       {k:"dmg", c:[x,y,z], r:radius, d:damage}
##   - CLIENTS report their local state to the host only (targeted "rtc"
##     relay, 20 Hz, monotonic seq):
##       {k:"r", q:seq, p:[x,y,z], y:yaw, s:speed, c:char}
##     Destructible hits are NOT applied locally: the client asks the host
##       {k:"dreq", c:[x,y,z], r:radius, d:damage}
##     and replays the host's "dmg" broadcast on its own copy of the city.
##   - Every peer applies snapshots: remote avatars buffer the host positions
##     and interpolate ~0.1 s behind the latest snapshot (RemotePlayer), so
##     motion is smooth at any render fps even at 20 Hz snapshots.
##   - The local player is NEVER pulled to the host position when the host
##     merely echoes our own report back (ack `q`): we compare the host's copy
##     against our recorded local position for that seq and only snap when the
##     host overruled it (teleport guard / respawn), i.e. when the two diverge.
##   - Stale / out-of-order packets (tick <= last tick, seq <= last seq,
##     impossible jumps) are dropped.
##   - World damage arrives through WorldDamage.hit(...) once per logical hit
##     (not once per destructible): host applies + broadcasts one "dmg";
##     clients send one throttled "dreq".
##

signal remote_avatar_spawned(peer_id: int, avatar: Node3D)

const RemotePlayerScript := preload("res://scripts/characters/remote_player.gd")
const ThrowCrossScene := preload("res://scenes/characters/throw_cross.tscn")
const BeerCanScene := preload("res://scenes/characters/beer_can.tscn")
const KahoLaserScene := preload("res://scenes/characters/kaho_laser.tscn")
const PoliceCarScene := preload("res://scenes/vehicles/police_car.tscn")
const CrossShieldScript := preload("res://scripts/characters/cross_shield.gd")
const DomainExpansionScript := preload("res://scripts/characters/domain_expansion.gd")
const YogaVomitScript := preload("res://scripts/characters/yoga_vomit.gd")
const YogaVomitGlobScript := preload("res://scripts/characters/yoga_vomit_glob.gd")
const CombProjectileScene := preload("res://scenes/characters/comb_projectile.tscn")
const BananaProjectileScript := preload("res://scripts/characters/banana_projectile.gd")
const BananaPeelScript := preload("res://scripts/characters/banana_peel.gd")
const DustinMissileScript := preload("res://scripts/characters/dustin_missile.gd")
const ColaSpillScript := preload("res://scripts/characters/cola_spill.gd")
const FxWarmupScript := preload("res://scripts/characters/fx_warmup.gd")
const SEND_INTERVAL := 1.0 / 20.0   # client report / host snapshot rate
const SPAWN_ORIGIN := Vector3(0.0, 1.2, 30.0)
const SPAWN_OFFSET_X := 2.2
const RECONCILE_DISTANCE := 1.5     # only snap when the host overruled us (m)
const MAX_REPORT_STEP := 60.0       # reject impossible teleports per report (m)
const MAX_CONSECUTIVE_REJECTS := 5  # then accept as a legitimate teleport
const HISTORY_LIMIT := 64           # local report positions kept for ack checks
const DREQ_INTERVAL_MS := 40        # per-client damage request throttle (ms)
## Caps on simultaneously live REMOTE cosmetic mirrors, per fx kind. The local
## player's own effects are real gameplay nodes (never capped here); these only
## bound what a remote peer's "fx" packets can spawn on this client. Excess is
## dropped (or, for puddles, the oldest remote mirror is retired).
const FX_CAPS := {
	"cross": 12,
	"can": 12,
	"comb": 12,
	"laser": 12,
	"car": 6,
	"shield": 8,
	"puddle": 8,
	"glob": 16,
	"cola": 12,
	"banana": 16,
	"peel": 12,
	"missile": 6,
	"domain": 1,
}

## Overridable for probes (instances of NetSession created outside /root).
var net_session_override: Node = null

var _session: Node = null
var _player: Node3D = null
var _container: Node3D = null
var _avatars: Dictionary = {}   # peer id -> RemotePlayer
var _running: bool = false
var _host: bool = false
var _my_id: int = 0
var _host_id: int = 0

var _send_accum: float = 0.0
var _report_seq: int = 0
var _tick: int = 0
var _last_tick_seen: int = -1

# Host only: authoritative state, id -> {p: Vector3, y: float, s: float, c: String}
var _auth: Dictionary = {}
# Host only: last accepted report seq per client id
var _client_seq: Dictionary = {}
# Host only: consecutive rejected reports per client id
var _rejects: Dictionary = {}
# Host only: client ids whose latest report was rejected (client must snap back)
var _client_rejected: Dictionary = {}

# Client only: report seq -> local position, to compare against the host's ack.
var _local_history: Dictionary = {}
var _last_dreq_ms: int = -100000

# Desync diagnostics (probes / debug HUD).
var _reconciles: int = 0
var _last_reconcile_error: float = 0.0
var _dropped_packets: int = 0
var _dreq_sent: int = 0
var _dmg_sent: int = 0
var _dmg_received: int = 0
var _fx_sent: int = 0
var _fx_received: int = 0
var _fx_dropped: int = 0
# Live remote cosmetic mirrors per kind (oldest first). Pruned lazily.
var _fx_live: Dictionary = {}
# v1.4.4 Dustin Q homing: the in-flight missiles of the latest volley per
# caster, so "dustin_q_track" updates can retarget them while they fly.
var _q_missiles: Dictionary = {}
# Remote shields currently mirrored, one per sender peer: a new "shield"
# packet replaces that sender's previous ring instead of stacking rings.
var _remote_shields: Dictionary = {}
# v1.5 Justsome clones (paksum R): live clone visuals kept in sync by the
# host's justsome_clone_* fx packets, keyed by the host clone id.
var _clones: Dictionary = {}


func _ready() -> void:
	add_to_group("net_game")
	_session = net_session_override if net_session_override != null else get_node_or_null("/root/NetSession")
	_player = get_parent().get_node_or_null("Player") as Node3D
	_container = Node3D.new()
	_container.name = "RemotePlayers"
	add_child(_container)
	if _session != null:
		_hook("game_message", _on_game_message)
		_hook("rtc_message", _on_rtc_message)
		_hook("room_updated", _on_room_updated)
		_hook("room_left", _on_room_left)
	warm_up_cosmetics()
	_start_if_needed()


## Pre-build the shared cosmetic resource caches at load / match start instead
## of on first use. `fx_warmup.gd` builds every ability FX cache and then draws
## one inert preview of each effect in a tiny off-screen SubViewport, so the
## WebGL shader compile happens here instead of freezing the browser on the
## first cast (task-19).
func warm_up_cosmetics() -> void:
	FxWarmupScript.run(self)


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
		clear_clones()
		return
	_send_accum += delta
	if _send_accum < SEND_INTERVAL:
		return
	_send_accum = 0.0
	if _player == null or not is_instance_valid(_player):
		return
	if _host:
		_host_publish()
	else:
		_client_report()


# --- role / lifecycle -------------------------------------------------------

func _start_if_needed() -> void:
	if _running or _session == null or _player == null:
		return
	if not bool(_session.call("is_in_room")):
		return
	var room: Dictionary = _session.call("get_room")
	if not bool(room.get("started", false)):
		return
	_running = true
	_my_id = int(_session.call("my_id"))
	_host = bool(_session.call("is_host"))
	_host_id = int(room.get("host", _my_id))
	_tick = 0
	_last_tick_seen = -1
	_report_seq = 0
	_send_accum = 0.0
	_reconciles = 0
	_last_reconcile_error = 0.0
	_dropped_packets = 0
	_dreq_sent = 0
	_dmg_sent = 0
	_dmg_received = 0
	_auth.clear()
	_client_seq.clear()
	_rejects.clear()
	_client_rejected.clear()
	_local_history.clear()
	_last_dreq_ms = -100000
	_sync_roster(room)


func _on_room_updated(room: Dictionary) -> void:
	if not _running:
		_start_if_needed()
		return
	if _session != null:
		_my_id = int(_session.call("my_id"))
	_host_id = int(room.get("host", _host_id))
	_sync_roster(room)


func _on_room_left(_reason: String) -> void:
	_running = false
	_host = false
	_auth.clear()
	_client_seq.clear()
	_rejects.clear()
	_client_rejected.clear()
	_local_history.clear()
	_clear_avatars()
	clear_clones()


# --- state sampling ---------------------------------------------------------

func _sample_local() -> Dictionary:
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
	return {"p": pos, "y": yaw, "s": speed, "c": cid}


func _client_report() -> void:
	_report_seq += 1
	var st := _sample_local()
	var p: Vector3 = st["p"]
	# Remember what we reported so the host's ack (q) can be checked against
	# the position we generated locally: an echo that matches is not a correction.
	_local_history[_report_seq] = p
	var cutoff := _report_seq - HISTORY_LIMIT
	for key in _local_history.keys():
		if int(key) < cutoff:
			_local_history.erase(key)
	_session.call("send_rtc", _host_id, {
		"k": "r",
		"q": _report_seq,
		"p": [p.x, p.y, p.z],
		"y": st["y"],
		"s": st["s"],
		"c": st["c"],
	})


func _host_publish() -> void:
	var st := _sample_local()
	_auth[_my_id] = {"p": st["p"], "y": st["y"], "s": st["s"], "c": st["c"]}
	_tick += 1
	var entries: Array = []
	for pid in _auth.keys():
		var a: Dictionary = _auth[pid]
		var p: Vector3 = a["p"]
		var is_other := int(pid) != _my_id
		var ack := int(_client_seq.get(int(pid), 0)) if is_other else 0
		var rejected := 1 if is_other and bool(_client_rejected.get(int(pid), false)) else 0
		entries.append({
			"i": int(pid),
			"p": [p.x, p.y, p.z],
			"y": a["y"],
			"s": a["s"],
			"c": a["c"],
			"q": ack,
			"x": rejected,
		})
	_session.call("send_game", {"k": "s", "t": _tick, "p": entries})
	# Host view: apply the same authoritative state to its remote avatars.
	for pid in _auth.keys():
		if int(pid) == _my_id:
			continue
		var a: Dictionary = _auth[pid]
		_apply_remote_state(int(pid), a["p"], float(a["y"]), float(a["s"]), str(a["c"]))


# --- incoming network packets ------------------------------------------------

func _on_game_message(from_id: int, data: Dictionary) -> void:
	if not _running:
		_start_if_needed()
	if not _running or _session == null:
		return
	match str(data.get("k", "")):
		"s":
			if _host:
				return
			_on_snapshot(from_id, data)
		"dmg":
			if from_id != _host_id:
				return
			_dmg_received += 1
			_apply_world_damage_dict(data)
		"fx":
			if from_id == _my_id:
				return
			_fx_received += 1
			var fx_args: Dictionary = data.get("a", {}) if data.get("a", {}) is Dictionary else {}
			_apply_fx(from_id, str(data.get("f", "")), fx_args)
		_:
			pass


func _on_rtc_message(from_id: int, data: Dictionary) -> void:
	if not _running or not _host or _session == null:
		return
	if from_id == _my_id:
		return
	match str(data.get("k", "")):
		"r":
			_on_client_report(from_id, data)
		"dreq":
			_host_apply_damage_dict(data)


func _on_client_report(from_id: int, data: Dictionary) -> void:
	# Ignore reports from a peer that already left the room (its "r" may still
	# be in flight while the room update is being processed).
	if from_id == _my_id or not _in_room_roster(from_id):
		return
	var q := int(data.get("q", -1))
	var last := int(_client_seq.get(from_id, -1))
	if q <= last:
		_dropped_packets += 1
		return
	var pv: Variant = data.get("p", null)
	if not (pv is Array) or (pv as Array).size() != 3:
		return
	var arr: Array = pv
	var pos := Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	if _auth.has(from_id):
		var old: Vector3 = _auth[from_id]["p"]
		if pos.distance_to(old) > MAX_REPORT_STEP:
			var n := int(_rejects.get(from_id, 0)) + 1
			if n < MAX_CONSECUTIVE_REJECTS:
				# Ignore a teleport-sized jump; wait for the next report. Tell the
				# client so it snaps back to our authoritative position.
				_rejects[from_id] = n
				_client_rejected[from_id] = true
				_dropped_packets += 1
				return
			# Legit teleport repeated in several reports -> accept.
			_rejects[from_id] = 0
		else:
			_rejects[from_id] = 0
	_client_rejected.erase(from_id)
	_client_seq[from_id] = q
	_auth[from_id] = {
		"p": pos,
		"y": float(data.get("y", 0.0)),
		"s": float(data.get("s", 0.0)),
		"c": str(data.get("c", "cyt")),
	}


func _on_snapshot(from_id: int, data: Dictionary) -> void:
	if from_id != _host_id:
		return
	var tick := int(data.get("t", 0))
	if tick <= _last_tick_seen:
		_dropped_packets += 1
		return
	_last_tick_seen = tick
	var entries: Variant = data.get("p", [])
	if not (entries is Array):
		return
	for e in entries:
		if not (e is Dictionary):
			continue
		var d: Dictionary = e
		var pid := int(d.get("i", -1))
		var pv: Variant = d.get("p", null)
		if pid <= 0 or not (pv is Array) or (pv as Array).size() != 3:
			continue
		var arr: Array = pv
		var pos := Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
		var yaw := float(d.get("y", 0.0))
		var speed := float(d.get("s", 0.0))
		var cid := str(d.get("c", "cyt"))
		if pid == _my_id:
			if int(d.get("x", 0)) != 0:
				_snap_local_back(pos)
			else:
				_reconcile_local(pos, int(d.get("q", 0)))
		else:
			_apply_remote_state(pid, pos, yaw, speed, cid)


# --- snapshot application ----------------------------------------------------

## Reconciles the local player against the host's copy. The host usually just
## echoes the position we reported for seq `ack`; comparing against the
## position we actually had at that seq means a plain echo never snaps (it
## would otherwise pull us back by our own movement latency every 50 ms). Only
## a real override — teleport guard, respawn, server-side correction — is
## applied.
func _reconcile_local(host_pos: Vector3, ack: int) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	if ack <= 0:
		return
	var hist: Variant = _local_history.get(ack, null)
	if not (hist is Vector3):
		return
	var predicted: Vector3 = hist
	var err := predicted.distance_to(host_pos)
	if err <= RECONCILE_DISTANCE:
		return
	_reconciles += 1
	_last_reconcile_error = err
	_player.global_position = host_pos
	var v: Variant = _player.get("velocity")
	if v is Vector3:
		_player.set("velocity", Vector3.ZERO)


## The host rejected our last report (impossible teleport): snap to its copy.
func _snap_local_back(host_pos: Vector3) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var err := _player.global_position.distance_to(host_pos)
	if err <= 0.05:
		return
	_reconciles += 1
	_last_reconcile_error = err
	_player.global_position = host_pos
	var v: Variant = _player.get("velocity")
	if v is Vector3:
		_player.set("velocity", Vector3.ZERO)


func _apply_remote_state(pid: int, pos: Vector3, yaw: float, speed: float, cid: String) -> void:
	# Spawn guard: never spawn an avatar for someone who is not in the room
	# roster (a snapshot published before the room update can still carry a
	# leaver for a few milliseconds).
	if pid == _my_id or not _in_room_roster(pid):
		return
	var av: Node3D = _avatars.get(pid)
	if av == null:
		var room: Dictionary = _session.call("get_room") if _session != null else {}
		var players: Array = room.get("players", [])
		var idx := 0
		var pname := "Player"
		for i in players.size():
			var p: Dictionary = players[i]
			if int(p.get("id", -1)) == pid:
				idx = i
				pname = str(p.get("name", "Player"))
				break
		av = _spawn_avatar(pid, cid, pname, pos)
	elif str(av.get("char_id")) != cid:
		av.call("setup", pid, cid)
	if is_instance_valid(av):
		av.call("apply_authoritative", pos, yaw, speed)


# --- world damage authority --------------------------------------------------

## Called by WorldDamage.hit(...) once per logical hit when a networked room is
## running. Returns true when the network owns the hit (no local apply).
## Host: apply immediately and broadcast one "dmg" (only if something broke).
## Client: send ONE throttled "dreq"; the host's "dmg" broadcast comes back.
func submit_world_damage(center: Vector3, radius: float, damage: float) -> bool:
	if not _running or _session == null:
		return false
	if _host:
		_host_apply_damage(center, radius, damage)
		return true
	var now_ms := Time.get_ticks_msec()
	if now_ms - _last_dreq_ms < DREQ_INTERVAL_MS:
		return true
	_last_dreq_ms = now_ms
	_dreq_sent += 1
	_session.call("send_rtc", _host_id, {
		"k": "dreq",
		"c": [center.x, center.y, center.z],
		"r": radius,
		"d": damage,
	})
	return true


func _host_apply_damage(center: Vector3, radius: float, damage: float) -> void:
	var broke := _apply_world_damage(center, radius, damage)
	if broke > 0 and _session != null:
		_dmg_sent += 1
		_session.call("send_game", {
			"k": "dmg",
			"c": [center.x, center.y, center.z],
			"r": radius,
			"d": damage,
		})


func _host_apply_damage_dict(data: Dictionary) -> void:
	var cv: Variant = data.get("c", null)
	if not (cv is Array) or (cv as Array).size() != 3:
		return
	var c: Array = cv
	_host_apply_damage(Vector3(float(c[0]), float(c[1]), float(c[2])), float(data.get("r", 0.0)), float(data.get("d", 0.0)))


func _apply_world_damage_dict(data: Dictionary) -> void:
	var cv: Variant = data.get("c", null)
	if not (cv is Array) or (cv as Array).size() != 3:
		return
	var c: Array = cv
	_apply_world_damage(Vector3(float(c[0]), float(c[1]), float(c[2])), float(data.get("r", 0.0)), float(data.get("d", 0.0)))


func _apply_world_damage(center: Vector3, radius: float, damage: float) -> int:
	var broke := 0
	for node in get_tree().get_nodes_in_group("destructible"):
		if node.has_method("apply_damage"):
			broke += int(node.call("apply_damage", center, radius, damage))
	return broke


# --- roster / avatars ---------------------------------------------------------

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
	# Host authority: drop every per-peer record of players no longer in the
	# room roster so _host_publish stops publishing them and a late report or
	# rejoin with the same id never resurrects a ghost avatar.
	if _host:
		for pid in _auth.keys():
			if int(pid) != my_id and not alive.has(pid):
				_auth.erase(pid)
		for pid in _client_seq.keys():
			if not alive.has(pid):
				_client_seq.erase(pid)
		for pid in _rejects.keys():
			if not alive.has(pid):
				_rejects.erase(pid)
		for pid in _client_rejected.keys():
			if not alive.has(pid):
				_client_rejected.erase(pid)


func _in_room_roster(pid: int) -> bool:
	if _session == null:
		return false
	var room: Dictionary = _session.call("get_room")
	var players: Variant = room.get("players", [])
	if not (players is Array):
		return false
	for p in players:
		if p is Dictionary and int((p as Dictionary).get("id", -1)) == pid:
			return true
	return false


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


## PvP: authoritative position of a peer (host: last accepted report; client:
## remote avatar position) for hit/zone tests. Null when unknown.
func pvp_peer_position(pid: int) -> Variant:
	if _host and _auth.has(pid):
		var a: Variant = _auth[pid]
		if a is Dictionary:
			return (a as Dictionary).get("p", null)
	var av: Variant = _avatars.get(pid)
	if av != null and is_instance_valid(av) and av is Node3D:
		return (av as Node3D).global_position
	return null


# --- cosmetic action / effect mirroring --------------------------------------
#
# Gameplay results (damage, kicks, PvP hits) are decided by the host and by
# each player's own controller; what the other clients lacked was the *visual*
# of what a remote player was doing: the throw animation + flying cross, the
# envelope swing, the shield ring, the domain dome, the vomit puddles, etc.
# The acting player's client broadcasts a tiny "fx" packet and everyone else
# spawns a purely cosmetic copy (damage disabled) for that peer.

## Broadcast a cosmetic mirror of an action/effect to every other peer.
func broadcast_fx(fx_kind: String, fx_data: Dictionary = {}) -> void:
	if _session == null:
		return
	if not bool(_session.call("is_in_room")):
		return
	var room: Dictionary = _session.call("get_room")
	if not bool(room.get("started", false)):
		return
	_session.call("send_game", {"k": "fx", "f": fx_kind, "a": fx_data})
	_fx_sent += 1


func _apply_fx(from_id: int, fx_kind: String, a: Dictionary) -> void:
	match fx_kind:
		"cross", "can", "comb", "laser", "car", "puddle", "glob", "cola", "banana", "peel", "missile":
			# Remote cosmetic cap: drop the new mirror once too many of this
			# kind are alive (puddles instead retire the oldest remote one so
			# the freshest puddle stays visible).
			if not _fx_room(fx_kind, fx_kind == "puddle"):
				_fx_dropped += 1
				return
	match fx_kind:
		"act":
			var av: Node3D = get_avatar(from_id)
			if av != null and av.has_method("play_action"):
				av.call("play_action", a)
		"cross":
			var cross := ThrowCrossScene.instantiate() as Node3D
			if cross == null:
				return
			cross.set("cosmetic", true)
			if not _add_fx_node(cross, _fx_vec3(a.get("p", null))):
				return
			_fx_track("cross", cross)
			cross.call("launch", _fx_vec3(a.get("d", null), Vector3.FORWARD))
		"can":
			var can := BeerCanScene.instantiate() as Node3D
			if can == null:
				return
			can.set("cosmetic", true)
			if not _add_fx_node(can, _fx_vec3(a.get("p", null))):
				return
			_fx_track("can", can)
			can.call("launch", _fx_vec3(a.get("d", null), Vector3.FORWARD), float(a.get("s", 1.0)))
		"comb":
			var comb := CombProjectileScene.instantiate() as Node3D
			if comb == null:
				return
			comb.set("cosmetic", true)
			if not _add_fx_node(comb, _fx_vec3(a.get("p", null))):
				return
			_fx_track("comb", comb)
			comb.call("launch", _fx_vec3(a.get("d", null), Vector3.FORWARD))
		"banana":
			var banana: Node3D = BananaProjectileScript.new()
			if banana == null:
				return
			banana.set("cosmetic", true)
			if not _add_fx_node(banana, _fx_vec3(a.get("p", null))):
				return
			_fx_track("banana", banana)
			banana.call("launch", _fx_vec3(a.get("d", null), Vector3.FORWARD))
		"missile":
			var missile: Node3D = DustinMissileScript.new()
			if missile == null:
				return
			missile.set("cosmetic", true)
			if not _add_fx_node(missile, _fx_vec3(a.get("p", null))):
				return
			_fx_track("missile", missile)
			missile.call("launch", _fx_vec3(a.get("p", null)))
		"dustin_q_missiles":
			# Dustin's Q (v1.4.3): the host answers a cast with the target
			# points, launch points (Dustin's shoulder) and fan sides. Every
			# client flies one composite-Bezier missile per target (launch pop
			# -> banked turn -> steep dive), staggered by `stagger` seconds
			# and landing at `dur` (0.8 s); the caster's own client keeps PvE
			# damage on (PvP is host-side).
			var caster_id: int = int(a.get("id", from_id))
			var q_targets: Array = a.get("ts", []) if a.get("ts", []) is Array else []
			var q_froms: Array = a.get("froms", []) if a.get("froms", []) is Array else []
			var q_sides: Array = a.get("sides", []) if a.get("sides", []) is Array else []
			var q_dur: float = maxf(0.08, float(a.get("dur", 0.8)))
			var q_stagger: float = clampf(float(a.get("stagger", 0.0)), 0.0, 0.3)
			var q_idx: int = 0
			var q_spawned: Array = []
			for tgt in q_targets:
				var target: Vector3 = _fx_vec3(tgt, Vector3.ZERO)
				if not _fx_room("missile", false):
					_fx_dropped += 1
					break
				var q_missile: Node3D = DustinMissileScript.new()
				if q_missile == null:
					break
				q_missile.set("cosmetic", caster_id != _my_id)
				q_missile.set("blast_radius", maxf(0.2, float(a.get("r", 1.7))))
				if q_idx < q_froms.size():
					var q_from: Vector3 = _fx_vec3(q_froms[q_idx], target + Vector3(0.0, 1.15, 0.0))
					var q_side: float = float(q_sides[q_idx]) if q_idx < q_sides.size() else 0.0
					if not _add_fx_node(q_missile, q_from):
						break
					_fx_track("missile", q_missile)
					q_missile.call("launch_composite", q_from, target, q_side, q_dur, q_stagger * float(q_idx))
				else:
					if not _add_fx_node(q_missile, target):
						break
					_fx_track("missile", q_missile)
					q_missile.call("launch", target)
				q_spawned.append(q_missile)
				q_idx += 1
			# v1.4.4: remember the volley so "dustin_q_track" can retarget the
			# missiles while they fly (homing).
			if not q_spawned.is_empty():
				_q_missiles[caster_id] = q_spawned
		"dustin_q_track":
			# Host (v1.4.4): targets moved during the Q volley — bend the
			# in-flight missiles toward their enemies' current positions.
			var track_caster: int = int(a.get("id", from_id))
			var track_ts: Array = a.get("ts", []) if a.get("ts", []) is Array else []
			var track_nodes: Array = _q_missiles.get(track_caster, [])
			for i in range(mini(track_ts.size(), track_nodes.size())):
				var n: Variant = track_nodes[i]
				if n != null and is_instance_valid(n) and n is Node3D:
					(n as Node3D).call("set_track_target", _fx_vec3(track_ts[i], Vector3.ZERO))
		"tank_shot":
			# Tank cannon blast visual + loud boom + camera shake on every
			# other client (the caster plays its own sound/shake in tank_fire).
			var parent_ts := get_parent()
			if parent_ts == null:
				return
			var ts_pos: Vector3 = _fx_vec3(a.get("p", null))
			DustinMissileScript.spawn_explosion(parent_ts, ts_pos, float(a.get("r", 2.5)))
			Sfx.play_at("sfx_dustin_tank_shot", ts_pos + Vector3(0.0, 1.2, 0.0), 4.0, 1.0, 12.0, 60.0)
			Sfx.play_at("sfx_fulk_slam_impact", ts_pos, 2.0, 1.0, 9.0, 40.0)
			get_tree().call_group("playable", "add_camera_shake", 0.30, 0.6)
		"tank_hp":
			# Host: tank health for peer `id` (0 = tank gone / exited).
			var tank_peer: int = int(a.get("id", from_id))
			var tank_hp_now: float = float(a.get("hp", 0.0))
			var tank_hp_max: float = float(a.get("mx", 0.0))
			if tank_peer == _my_id:
				if _player != null and is_instance_valid(_player) and _player.has_method("on_tank_hp"):
					_player.call("on_tank_hp", tank_hp_now, tank_hp_max)
			else:
				var tank_av: Node3D = get_avatar(tank_peer)
				if tank_av != null and tank_av.has_method("set_tank_hp"):
					tank_av.call("set_tank_hp", tank_hp_now)
		"tank_destroy":
			# Host: tank was destroyed (eject + explosion). Damage/stun are
			# host-applied; clients only mirror the visuals.
			var td_peer: int = int(a.get("id", from_id))
			var td_pos: Vector3 = _fx_vec3(a.get("p", null))
			var parent_td := get_parent()
			if parent_td != null:
				DustinMissileScript.spawn_explosion(parent_td, td_pos, 3.0)
			Sfx.play_at("sfx_fulk_slam_impact", td_pos + Vector3(0.0, 0.3, 0.0), 0.0, 1.0, 10.0, 48.0)
			if td_peer == _my_id:
				if _player != null and is_instance_valid(_player) and _player.has_method("on_tank_destroy"):
					_player.call("on_tank_destroy")
			else:
				var td_av: Node3D = get_avatar(td_peer)
				if td_av != null and td_av.has_method("on_tank_destroy"):
					td_av.call("on_tank_destroy")
		"peel":
			# Banana Man's Q peel (host broadcasts after accepting the act).
			var parent_peel := get_parent()
			if parent_peel == null:
				return
			var peel: Node3D = BananaPeelScript.new()
			if peel == null:
				return
			var peel_owner: int = int(a.get("id", from_id))
			peel.call("place", peel_owner, float(a.get("t", 8.0)))
			if not _add_fx_node(peel, _fx_vec3(a.get("p", null))):
				return
			_fx_track("peel", peel)
		"peel_remove":
			_remove_peel_at(_fx_vec3(a.get("p", null)), int(a.get("id", from_id)))
		"peel_slip":
			var slip_pos: Vector3 = _fx_vec3(a.get("p", null))
			var slip_peer: int = int(a.get("id", from_id))
			_remove_peel_at(slip_pos, 0)
			Sfx.play_at("sfx_land", slip_pos + Vector3(0.0, 0.2, 0.0), 2.0, 1.15, 6.0, 24.0)
			if slip_peer == _my_id:
				if _player != null and is_instance_valid(_player) and _player.has_method("on_peel_slip"):
					_player.call("on_peel_slip")
			else:
				var slip_av: Node3D = get_avatar(slip_peer)
				if slip_av != null and slip_av.has_method("play_action"):
					slip_av.call("play_action", {"n": "peel_slip"})
		"banana_stain":
			# Banana Man's stain stacks: 1..5 little bananas over the target's
			# head (0 clears).
			var stain_peer: int = int(a.get("id", from_id))
			var stain_n: int = int(a.get("n", 0))
			if stain_peer == _my_id:
				if _player != null and is_instance_valid(_player) and _player.has_method("set_stain"):
					_player.call("set_stain", stain_n)
			else:
				var stain_av: Node3D = get_avatar(stain_peer)
				if stain_av != null and stain_av.has_method("set_stain"):
					stain_av.call("set_stain", stain_n)
		"invis":
			# Banana Man's R stealth: hide the caster's avatar for `t` seconds
			# on every OTHER client (the caster has its own ghost/blue filter).
			var inv_peer: int = int(a.get("id", from_id))
			if inv_peer == _my_id:
				return
			var inv_av: Node3D = get_avatar(inv_peer)
			if inv_av != null and inv_av.has_method("set_invisible"):
				inv_av.call("set_invisible", float(a.get("t", 1.5)))
		"laser":
			var laser := KahoLaserScene.instantiate() as Node3D
			if laser == null:
				return
			laser.set("cosmetic", true)
			if not _add_fx_node(laser, _fx_vec3(a.get("p", null))):
				return
			_fx_track("laser", laser)
			laser.call("launch", _fx_vec3(a.get("d", null), Vector3.FORWARD))
		"car":
			var car := PoliceCarScene.instantiate() as Node3D
			if car == null:
				return
			car.set("cosmetic", true)
			if not _add_fx_node(car, _fx_vec3(a.get("p", null))):
				return
			_fx_track("car", car)
			car.call("launch", _fx_vec3(a.get("d", null), Vector3.FORWARD))
		"boom":
			if _player != null and is_instance_valid(_player) and _player.has_method("kaho_boom"):
				_player.call("kaho_boom", _fx_vec3(a.get("p", null)), float(a.get("r", 4.0)))
		"shield":
			var av2: Node3D = get_avatar(from_id)
			var parent := get_parent()
			if av2 == null or parent == null:
				return
			# One mirrored ring per sender: a repeated "shield" packet replaces
			# that sender's previous ring (and frees its slot before the cap is
			# checked) instead of stacking rings on the avatar.
			var prev: Variant = _remote_shields.get(from_id)
			if prev != null and is_instance_valid(prev) and prev is Node:
				(prev as Node).queue_free()
				_remote_shields.erase(from_id)
			if not _fx_room("shield", false):
				_fx_dropped += 1
				return
			var sh := CrossShieldScript.new() as Node3D
			sh.set("cosmetic", true)
			sh.set("duration", float(a.get("t", 5.0)))
			sh.set("radius", float(a.get("r", 1.15)))
			sh.set("cross_count", int(a.get("n", 5)))
			sh.set("holder", av2)
			parent.add_child(sh)
			sh.global_position = av2.global_position
			_remote_shields[from_id] = sh
			_fx_track("shield", sh)
		"domain":
			if get_tree().get_nodes_in_group("domain_zone").size() > 0:
				return
			var parent2 := get_parent()
			if parent2 == null:
				return
			var dome := DomainExpansionScript.new() as Node3D
			dome.set("radius", float(a.get("r", 8.0)))
			dome.set("duration", float(a.get("t", 8.0)))
			# The host hit pipeline lets the domain owner's own attacks through
			# the dome wall, so the mirrored dome remembers whose it is.
			dome.set_meta("owner_id", from_id)
			parent2.add_child(dome)
			dome.global_position = _fx_vec3(a.get("p", null))
			_fx_track("domain", dome)
		"glob":
			# Yoga's ultimate throw-up (v1.3): a lobbed liquid glob that splashes
			# on contact. Purely visual mirror: it flies the same ballistic arc
			# and splashes, without damage or stun.
			var parent_g := get_parent()
			if parent_g == null:
				return
			var glob := YogaVomitGlobScript.new() as Node3D
			if glob == null:
				return
			glob.set("cosmetic", true)
			glob.set("radius", float(a.get("r", 0.22)))
			glob.set("splash_radius", float(a.get("sr", 2.0)))
			glob.set("splash_time", float(a.get("st", 0.75)))
			glob.set("gravity", float(a.get("g", 16.0)))
			glob.set("lifetime", float(a.get("l", 3.0)))
			var origin := _fx_vec3(a.get("p", null))
			if not _add_fx_node(glob, origin):
				return
			_fx_track("glob", glob)
			glob.call("launch", origin, _fx_vec3(a.get("v", null)))
		"puddle":
			var parent3 := get_parent()
			if parent3 == null:
				return
			var puddle := YogaVomitScript.new() as Node3D
			puddle.set("cosmetic", true)
			puddle.set("radius", float(a.get("r", 1.0)))
			parent3.add_child(puddle)
			puddle.global_position = _fx_vec3(a.get("p", null))
			_fx_track("puddle", puddle)
		"cola":
			# Boatship's spilled cola. The mirror blinds any local player who
			# steps into it (each peer checks its own playable nodes).
			var parent4 := get_parent()
			if parent4 == null:
				return
			var cola: Node3D = ColaSpillScript.new() as Node3D
			if cola == null:
				return
			cola.set("cosmetic", true)
			cola.set("radius", float(a.get("r", 1.4)))
			parent4.add_child(cola)
			cola.global_position = _fx_vec3(a.get("p", null))
			_fx_track("cola", cola)
		"justsome_clone_spawn":
			# v1.5 Justsome clones (paksum R): each row carries its own id,
			# owner, position, yaw, hp and remaining TTL. Re-sent on "sync".
			if _container == null:
				return
			for row_v in a.get("c", []):
				if not (row_v is Dictionary):
					continue
				var row: Dictionary = row_v
				var cid: int = int(row.get("id", 0))
				if cid <= 0 or _clones.has(cid):
					continue
				var existing: Variant = _clones.get(cid)
				if existing != null and is_instance_valid(existing):
					(existing as Node).queue_free()
				var clone: Node3D = RemotePlayerScript.new() as Node3D
				if clone == null:
					continue
				_container.add_child(clone)
				clone.call("setup", 0, "paksum", "Justsome Clone")
				clone.call("set_clone", true, {"hp": float(row.get("hp", 35.0))})
				clone.call("apply_authoritative", _fx_vec3(row.get("p", null)), float(row.get("y", 0.0)), 0.0)
				_clones[cid] = clone
		"justsome_clone_state":
			# Compact host tick: s = [[clone_id, x, y, z, yaw, speed], ...].
			for row_v in a.get("s", []):
				if not (row_v is Array) or (row_v as Array).size() < 6:
					continue
				var row: Array = row_v
				var node: Variant = _clones.get(int(row[0]))
				if node == null or not is_instance_valid(node):
					continue
				(node as Node).call("apply_state",
					Vector3(float(row[1]), float(row[2]), float(row[3])),
					float(row[4]), float(row[5]))
		"justsome_clone_attack":
			var atk: Variant = _clones.get(int(a.get("id", 0)))
			if atk != null and is_instance_valid(atk):
				(atk as Node).call("play_action", {"n": "paksum_attack"})
		"justsome_clone_hit":
			var hit: Variant = _clones.get(int(a.get("id", 0)))
			if hit != null and is_instance_valid(hit):
				(hit as Node).call("clone_hit_flash", float(a.get("hp", -1.0)))
		"justsome_clone_die":
			var did: int = int(a.get("id", 0))
			var dead: Variant = _clones.get(did)
			_clones.erase(did)
			if dead != null and is_instance_valid(dead):
				(dead as Node).queue_free()
		_:
			pass


## v1.5: drop every mirrored Justsome clone (leave room / match end / reset).
func clear_clones() -> void:
	for cid in _clones.keys():
		var n: Variant = _clones[cid]
		if n != null and is_instance_valid(n):
			(n as Node).queue_free()
	_clones.clear()


## Caps on simultaneously live remote mirrors of `kind` (0 = not tracked).
func fx_cap(kind: String) -> int:
	return int(FX_CAPS.get(kind, 0))


## Number of live remote cosmetic mirrors of `kind` (diagnostics / probes).
func fx_live_count(kind: String) -> int:
	var list: Array = _fx_live.get(kind, [])
	_fx_live_prune(list)
	_fx_live[kind] = list
	return list.size()


## Returns true when one more remote mirror of `kind` may spawn. With `retire`
## the oldest live mirror is freed to make room (freshest effect wins);
## otherwise the incoming packet is refused.
func _fx_room(kind: String, retire: bool = false) -> bool:
	var cap := fx_cap(kind)
	if cap <= 0:
		return false
	var list: Array = _fx_live.get(kind, [])
	_fx_live_prune(list)
	_fx_live[kind] = list
	if list.size() < cap:
		return true
	if not retire:
		return false
	while list.size() >= cap:
		var oldest: Variant = list.pop_front()
		if oldest != null and is_instance_valid(oldest):
			(oldest as Node).queue_free()
	return true


func _fx_track(kind: String, node: Node3D) -> void:
	var list: Array = _fx_live.get(kind, [])
	list.append(node)
	_fx_live[kind] = list


func _fx_live_prune(list: Array) -> void:
	var i := 0
	while i < list.size():
		var n: Variant = list[i]
		if n == null or not is_instance_valid(n):
			list.remove_at(i)
			continue
		var nd := n as Node
		if nd == null or not nd.is_inside_tree() or nd.is_queued_for_deletion():
			list.remove_at(i)
		else:
			i += 1


## Removes the peel mirror at `pos` (owner filter 0 = any owner).
func _remove_peel_at(pos: Vector3, owner_filter: int) -> void:
	if not is_inside_tree():
		return
	for nd in get_tree().get_nodes_in_group("banana_peel"):
		var n3 := nd as Node3D
		if n3 == null or n3.is_queued_for_deletion():
			continue
		if owner_filter > 0 and int(n3.get("owner_id")) != owner_filter:
			continue
		if Vector2(n3.global_position.x - pos.x, n3.global_position.z - pos.z).length() <= 0.8:
			n3.call("remove_now")
			return


func _add_fx_node(node: Node3D, pos: Vector3) -> bool:
	var parent := get_parent()
	if parent == null:
		node.queue_free()
		return false
	parent.add_child(node)
	node.global_position = pos
	return true


func _fx_vec3(v: Variant, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	if v is Vector3:
		return v
	if v is Array and (v as Array).size() >= 3:
		var arr: Array = v
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return fallback


func is_running() -> bool:
	return _running


func is_host_authority() -> bool:
	return _host


func desync_stats() -> Dictionary:
	return {
		"reconciles": _reconciles,
		"last_error": _last_reconcile_error,
		"dropped": _dropped_packets,
		"tick": _tick if _host else _last_tick_seen,
		"dreq": _dreq_sent,
		"dmg_sent": _dmg_sent,
		"dmg_received": _dmg_received,
		"fx_sent": _fx_sent,
		"fx_received": _fx_received,
		"fx_dropped": _fx_dropped,
	}
