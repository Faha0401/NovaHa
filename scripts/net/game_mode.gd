extends Node
## PvP phase 2 match controller (host-authoritative), per docs/pvp-spec.md.
##
## The host runs the match: countdown, HP, respawns, zone, health packs, stun
## resolution, kill feed, match end. Clients send hit requests and receive a
## 10 Hz `gm` tick plus one-shot events; the host applies the same state
## locally and emits the same signals so UI code is symmetric on both sides.
##
## UI hookup (read-only contract): connect to the signals below and read getters.
## Signals are emitted on every peer (host and clients) whenever state changes.
## Do not rely on per-frame polling for feed entries — use the signal payloads.

signal match_state_changed(state: String)         # "countdown" | "active" | "ended"
signal countdown_changed(seconds: float)           # during countdown only
signal hp_changed(peer_id: int, hp: float, max_hp: float)
signal stun_changed(peer_id: int, seconds: float)  # 0 when stun ends
signal kill_feed_event(killer: Dictionary, victim: Dictionary, weapon: String)
signal respawn_changed(peer_id: int, seconds_left: float)
signal zone_changed(center: Vector3, radius: float, shrink_left: float)
signal match_ended(result: Dictionary)
signal leaderboard_changed(rows: Array)
signal local_dead_changed(dead: bool)
signal local_respawned()
signal local_protection_changed(seconds_left: float)
signal pickup_changed(active: Array)
## Local (attacker side) confirmation that our attack landed on a player.
signal local_hit_confirmed(victim_id: int, damage: float, weapon: String, killed: bool)
## Local player took damage (victim side): drives screen shake + red flash.
signal local_damaged(amount: float, hp: float, max_hp: float)
## Local player's cross shield absorbed an attack.
signal shield_blocked()

const TITLE_SCENE := "res://scenes/ui/title_screen.tscn"
const TICK_INTERVAL := 0.1
const HIT_REQUEST_MS := 45
const STUN_REQUEST_MS := 120

const MAX_HP := 100.0
const COUNTDOWN_TIME := 3.0
## Loading barrier: the host waits (up to this long) for every player's scene
## to report ready before starting the 3 s countdown.
const LOAD_BARRIER_TIMEOUT := 15.0
## Sudden death: after the final zone hold the ring closes to zero and the
## whole map becomes the outside zone (nobody can outrun it).
const SUDDEN_DEATH_TIME := 20.0
const BR_GRACE := 15.0
const ZONE_TICK := 0.25
const ZONE_DPS := 10.0
## Playable city footprint in world x/z (see scenes/world/city.tscn): the paved
## block grid (x -25..18.3, z -9.3..30.7 = road, pavement, park and court
## tiles). Two road spurs poke out to x=-28.3 (West A, z 14..17.3) and z=34.0
## (Branch03, x -1.7..1.7); they stay walkable but are outside the ring rect.
const WALK_MIN := Vector2(-25.0, -9.3)
const WALK_MAX := Vector2(18.3, 30.7)
## BR ring: the centre is clamped inside WALK_MIN..WALK_MAX and the radius so
## the whole circle stays in the playable rect (<= distance to the nearest
## edge). Start = rect centre, radius = largest inscribed circle (20 m, half
## the 40 m z extent); the old 36 m ring covered ground far outside the city.
const ZONE_START_RADIUS := 20.0
const ZONE_START_CENTER := Vector3((WALK_MIN.x + WALK_MAX.x) * 0.5, 0.0, (WALK_MIN.y + WALK_MAX.y) * 0.5)
const ZONE_MIN_RADIUS := 6.0
const ZONE_HEIGHT := 24.0

const BRAWL_KILL_LIMIT := 15
const BRAWL_TIME_LIMIT := 300.0
const BRAWL_RESPAWN := 3.0
const PROTECT_TIME := 2.0

const PACK_HEAL := 30.0
const PACK_RESPAWN := 20.0
const PACK_PICK_RADIUS := 1.5

const HIT_COOLDOWN := 0.45

# Zone steps: hold (duration only) or shrink (to => radius factor of `from`,
# or abs => absolute radius). Centers move toward the old center first, then
# toward a random point inside the overlap of the new circle and the old one.
const ZONE_STEPS: Array[Dictionary] = [
	{"kind": "hold", "time": BR_GRACE},
	{"kind": "shrink", "time": 30.0, "to": 0.65},
	{"kind": "hold", "time": 10.0},
	{"kind": "shrink", "time": 25.0, "to": 0.38},
	{"kind": "hold", "time": 8.0},
	{"kind": "shrink", "time": 20.0, "to": 0.18},
	{"kind": "hold", "time": 8.0},
	{"kind": "shrink", "time": 15.0, "abs": ZONE_MIN_RADIUS},
	{"kind": "hold", "time": 12.0},
]

# Fixed spawn points on the road network, inside WALK_MIN..WALK_MAX and clear
# of building footprints, parked cars and props (y is above the road surface
# so the CharacterBody3D drops onto it cleanly). All pairs are >= 7 m apart and
# every point is >= 4 m from the map's default spawn at (0, 1.2, 30).
const SPAWN_POINTS: Array[Vector3] = [
	Vector3(-20.0, 1.2, 15.65),  # West A road (z 14..17.3)
	Vector3(-12.0, 1.2, 19.0),   # main road west loop
	Vector3(12.0, 1.2, 19.0),    # main road east
	Vector3(0.0, 1.2, 9.0),      # north loop road
	Vector3(0.0, 1.2, 26.0),     # south branch road (4 m from the default spawn)
	Vector3(0.0, 1.2, -4.35),    # far-north road
	Vector3(0.0, 1.2, 19.0),     # main road centre
]

# Health pack spots on the road surface, inside the walkable bounds and clear
# of building footprints / parked cars (so every pickup is reachable).
const PACK_POINTS: Array[Vector3] = [
	Vector3(-20.0, 0.62, 12.35), # West B road
	Vector3(16.65, 0.62, 15.65), # east loop road
	Vector3(0.0, 0.62, 22.35),   # branch road north
	Vector3(10.0, 0.62, 22.35),  # south road V2
	Vector3(-6.65, 0.62, 19.0),  # main road west
	Vector3(10.0, 0.62, -4.35),  # far-north road east
]

# PvP damage table per attack script (weapon string -> damage).
# Filled answer m13636: normal attacks deal a flat 5 damage to players, and
# Paksum's ult snake strafe does NOT damage players (only its dash/envelope /
# the listed specials keep the numbers below).
# Weapons not in this table (e.g. "john_shield", "yoga_vomit", "paksum_strafe")
# deal no player damage at all.
const PVP_DAMAGE := {
	"john_cross": 5.0,          # normal attack
	"yoga_beer": 5.0,           # normal attack
	"fulk_punch": 5.0,          # normal attack
	"fulk_slam": 140.0,         # special
	"fulk_ult_slam": 230.0,     # ult
	"kaho_laser": 5.0,          # normal attack
	"kaho_robot_dash": 80.0,    # robot charge
	"kaho_robot_boom": 150.0,   # ult explosion
	"paksum_envelope": 5.0,     # normal attack
	"cyt_slam": 5.0,            # normal attack
	"police_car": 150.0,        # special
}

## PvP damage for a weapon; 0 means "this weapon never hurts players".
static func pvp_damage(weapon: String, fallback: float = 0.0) -> float:
	if weapon == "":
		return fallback
	return float(PVP_DAMAGE.get(weapon, 0.0))

var _active := false
var _mode := "br"
var _state := "idle"
var _local_id := 0
var _host_id := 0
var _is_host := false
var _roster: Array = []
var _names := {}
var _chars := {}

var _state_left := 0.0
var _match_time := 0.0
var _tick_accum := 0.0
var _countdown_last := -1.0

# per-player mirrored state
var _hp := {}
var _alive := {}
var _kills := {}
var _deaths := {}
var _stun_left := {}
var _prot_left := {}
var _respawn_left := {}
var _shield_left := {}

# host-only match state
var _zone_step := 0
var _zone_step_t := 0.0
var _zone_center := ZONE_START_CENTER
var _zone_radius := ZONE_START_RADIUS
var _zone_from_center := ZONE_START_CENTER
var _zone_from_radius := ZONE_START_RADIUS
var _zone_to_center := ZONE_START_CENTER
var _zone_to_radius := ZONE_START_RADIUS
var _zone_tick_accum := 0.0
var _hit_cd := {}
var _stun_seen := {}
var _puddles: Array = []
var _pack_active: Array = []
var _pack_respawn: Array = []
var _death_order: Array = []
var _shield_expire := {}
var _result := {}
var _rng := RandomNumberGenerator.new()

# local helpers
var _player: Node3D = null
var _net_game: Node = null
var _last_hreq_ms := -9999
var _last_sreq_ms := -9999
var _local_dead := false
var _local_shield_node: Node = null
var _spectate_id := 0
var _spectate_angle := 0.0
var _zone_mesh: MeshInstance3D = null
var _zone_mesh_radius := -1.0
var _zone_mesh_center := Vector3.INF
var _pack_nodes: Array = []
var _pack_had_active: Array = []
var _last_zone_signal_key := ""
# Match-start spawn assignment (host picks distinct points, broadcast in the
# countdown ticks: [[id, x, y, z], ...]); clients apply theirs once.
var _spawn_pack: Array = []
var _spawn_done := false
var _client_spawn_target := Vector3.ZERO

# Lifecycle: match id (stale packet filter), loading barrier, sudden death.
var _match_id := 0
var _start_count := 0
var _ready_peers := {}
var _waiting_for_loaders := false
var _barrier_time := 0.0
var _client_rdy_sent := -1
var _sudden_death := false
var _sd_left := 0.0
var _sd_from_radius := 0.0

func _ready() -> void:
	add_to_group("game_mode")
	_audit_city_tables()
	_rng.randomize()
	_player = get_parent().get_node_or_null("Player") as Node3D
	_net_game = get_tree().get_first_node_in_group("net_game")
	if not _session_valid():
		return
	var room: Dictionary = NetSession.get_room()
	if not bool(room.get("started", false)):
		return
	_active = true
	_is_host = bool(NetSession.is_host())
	_local_id = int(NetSession.my_id())
	_host_id = int(room.get("host", 0))
	_roster.clear()
	for p in room.get("players", []):
		_roster.append({"id": int(p.get("id", 0)), "name": str(p.get("name", "?")), "char": str(p.get("char", "cyt"))})
	for p in _roster:
		_names[p.id] = p.name
		_chars[p.id] = p.char
	_mode = str(NetSession.call("room_mode")) if NetSession.has_method("room_mode") else "br"
	if _mode != "brawl":
		_mode = "br"
	_connect_session()
	_setup_zone_mesh()
	_setup_pack_nodes()
	if _is_host:
		_host_begin_match()
	else:
		# Wait for the host's first tick; lock controls right away.
		_lock_local(true)

# ---------------------------------------------------------------- public API

func is_active() -> bool:
	return _active


func get_mode() -> String:
	return _mode


func get_state() -> String:
	return _state


func get_player_count() -> int:
	return _roster.size()


func get_roster() -> Array:
	return _roster.duplicate(true)


func get_hp(peer_id: int) -> float:
	return float(_hp.get(peer_id, MAX_HP))


func get_max_hp() -> float:
	return MAX_HP


func is_alive(peer_id: int) -> bool:
	# A player who left the match has their stats erased: they are not alive.
	# Roster members who have not taken damage yet default to alive.
	if _alive.has(peer_id):
		return bool(_alive[peer_id])
	return _roster_has(peer_id)


func get_kills(peer_id: int) -> int:
	return int(_kills.get(peer_id, 0))


func get_deaths(peer_id: int) -> int:
	return int(_deaths.get(peer_id, 0))


func get_stun_left(peer_id: int) -> float:
	return float(_stun_left.get(peer_id, 0.0))


func get_respawn_left(peer_id: int) -> float:
	return float(_respawn_left.get(peer_id, 0.0))


func get_protection_left(peer_id: int) -> float:
	return float(_prot_left.get(peer_id, 0.0))


func get_zone_center() -> Vector3:
	return _zone_center


func get_zone_radius() -> float:
	return _zone_radius


func get_zone_shrink_left() -> float:
	if not _active or _state != "active" or _mode != "br":
		return 0.0
	if _sudden_death:
		return maxf(0.0, _sd_left)
	if _zone_step < 0 or _zone_step >= ZONE_STEPS.size():
		return 0.0
	return maxf(0.0, float(ZONE_STEPS[_zone_step].get("time", 0.0)) - _zone_step_t)


func is_local_dead() -> bool:
	return _local_dead


func get_result() -> Dictionary:
	return _result.duplicate(true)


func get_local_id() -> int:
	return _local_id


func is_host() -> bool:
	return _is_host


func get_leaderboard() -> Array:
	return _build_leaderboard()


func get_state_left() -> float:
	return _state_left


func get_match_time() -> float:
	return _match_time


func get_shield_left(peer_id: int) -> float:
	return float(_shield_left.get(peer_id, 0.0))


## Leave the match back to the title screen (also used by the pause menu).
func leave_to_title() -> void:
	if _session_valid():
		NetSession.leave_room()
	_go_title()


func leave_to_title_keep_room() -> void:
	_go_title()


# ------------------------------------------------- hit/stun/shield requests

## Called by local attack scripts through WorldDamage (see world_damage.gd).
## `center`/`radius` are the world-space hit sphere, `damage` the PvP damage.
func local_attack_hit(center: Vector3, radius: float, damage: float, weapon: String) -> void:
	if not _active or _state != "active" or not is_alive(_local_id):
		return
	var dmg: float = pvp_damage(weapon, damage)
	if dmg <= 0.0:
		return
	if _is_host:
		_host_apply_hit(_local_id, center, radius, dmg, weapon)
		return
	var now := Time.get_ticks_msec()
	if now - _last_hreq_ms < HIT_REQUEST_MS:
		return
	_last_hreq_ms = now
	NetSession.send_game({
		"k": "hreq",
		"c": [center.x, center.y, center.z],
		"r": radius,
		"d": dmg,
		"w": weapon,
	})


## Kaho robot lasers (3D rays). The robot reports a ray; the host tests the ray
## against every other player's capsule.
func local_laser_hit(origin: Vector3, direction: Vector3, length: float, damage: float, weapon: String) -> void:
	if not _active or _state != "active" or not is_alive(_local_id):
		return
	var dmg: float = pvp_damage(weapon, damage)
	if dmg <= 0.0:
		return
	if _is_host:
		for pid in _all_ids():
			if pid == _local_id or not is_alive(pid):
				continue
			if _point_hits_player(pid, origin + direction * _ray_hit_t(pid, origin, direction, length), 0.35):
				_host_player_damage(pid, dmg, _local_id, weapon)
		return
	NetSession.send_game({
		"k": "lreq",
		"o": [origin.x, origin.y, origin.z],
		"d": [direction.x, direction.y, direction.z],
		"l": length,
		"dam": dmg,
		"w": weapon,
	})


## Client (or host locally) tells the match the local cross shield spawned.
func local_shield_started(duration: float, cross_count: int) -> void:
	if not _active:
		return
	_shield_left[_local_id] = cross_count
	if _is_host:
		# Host-local shield also needs an expiry row, otherwise a shield that
		# still has crosses left would never expire.
		_shield_expire[_local_id] = _match_time + duration
		_broadcast({"k": "sh", "i": _local_id, "n": cross_count, "dur": duration})
	else:
		NetSession.send_game({"k": "shreq", "n": cross_count, "dur": duration})


## Yoga vomit puddles call this with the owning client id; host dedupes by uid.
func local_puddle_stun(center: Vector3, radius: float, seconds: float, uid: int) -> void:
	if not _active or _state != "active":
		return
	if _is_host:
		_host_apply_puddle(_local_id, center, radius, seconds, uid)
		return
	var now := Time.get_ticks_msec()
	if now - _last_sreq_ms < STUN_REQUEST_MS:
		return
	_last_sreq_ms = now
	NetSession.send_game({
		"k": "sreq",
		"c": [center.x, center.y, center.z],
		"r": radius,
		"s": seconds,
		"u": uid,
	})


## Notified when the local cross shield blocks one incoming attack.
func on_local_shield_blocked() -> void:
	if _local_shield_node == null or not is_instance_valid(_local_shield_node):
		_local_shield_node = get_tree().get_first_node_in_group("john_shield")
	if _local_shield_node != null and is_instance_valid(_local_shield_node) and _local_shield_node.has_method("consume_one"):
		_local_shield_node.call("consume_one")
	shield_blocked_emit()


# ---------------------------------------------------------------- session io

func _session_valid() -> bool:
	if not has_node("/root/NetSession"):
		return false
	return bool(NetSession.is_in_room())


func _connect_session() -> void:
	if not _session_valid():
		return
	NetSession.game_message.connect(_on_game_message)
	NetSession.room_left.connect(_on_room_left)
	NetSession.room_updated.connect(_on_room_updated)


## Server/worker room wire no longer carries a mode in older deploys; fall back
## to the host's local selection (tick grants it to everyone anyway).
func _initial_mode() -> String:
	if _session_valid() and NetSession.has_method("room_mode"):
		var m := str(NetSession.call("room_mode"))
		if m == "brawl" or m == "br":
			return m
	return "br"


func _on_room_left(_reason: String) -> void:
	if not _active:
		return
	# Host left / we were disconnected: back to the title screen (no lobby).
	_active = false
	_go_title()


func _on_room_updated(room: Dictionary) -> void:
	if _active and _state != "idle":
		_sync_roster_from_room(room)
	var m := str(room.get("mode", ""))
	if _state == "idle" and (m == "brawl" or m == "br"):
		_mode = m


## Track roster changes during a match: a player who leaves / disconnects is
## removed from the stats, their world entities are dropped, and the host
## re-checks the end condition (a BR win / brawl top score may now be decided).
func _sync_roster_from_room(room: Dictionary) -> void:
	var players: Array = room.get("players", [])
	var incoming := {}
	for p in players:
		incoming[int(p.get("id", 0))] = true
	var removed: Array = []
	for p in _roster:
		if not incoming.has(int(p.id)):
			removed.append(int(p.id))
	if removed.is_empty():
		return
	for id in removed:
		_remove_player(id)
	if _is_host and _state == "active":
		_host_check_end()
		_host_broadcast_tick()
	_update_remote_visibilities()


func _roster_has(id: int) -> bool:
	for p in _roster:
		if int(p.id) == id:
			return true
	return false


func _remove_player(id: int) -> void:
	# A player left mid-match: drop them from the roster, all per-player stats,
	# owned puddles and hit cooldowns; NetGame removes their avatar itself.
	var new_roster: Array = []
	for p in _roster:
		if int(p.id) != id:
			new_roster.append(p)
	_roster = new_roster
	for dict in [_hp, _alive, _kills, _deaths, _stun_left, _prot_left, _respawn_left, _shield_left, _shield_expire, _names, _chars]:
		dict.erase(id)
	_death_order.erase(id)
	var kept_puddles: Array = []
	for pd in _puddles:
		if int(pd.get("owner", 0)) == id:
			continue
		kept_puddles.append(pd)
	_puddles = kept_puddles
	var kept_cd := {}
	for key in _hit_cd.keys():
		var s := str(key)
		if s.begins_with("%d:" % id) or s.contains(":%d:" % id):
			continue
		kept_cd[key] = _hit_cd[key]
	_hit_cd = kept_cd
	if _spectate_id == id:
		_spectate_id = 0


func _go_title() -> void:
	_active = false
	Music.play_menu()
	var tree := get_tree()
	if tree.current_scene != null and tree.current_scene.scene_file_path == TITLE_SCENE:
		return
	tree.call_deferred("change_scene_to_file", TITLE_SCENE)


# --------------------------------------------------------------- host start

func _host_begin_match() -> void:
	_hp.clear()
	_alive.clear()
	_kills.clear()
	_deaths.clear()
	_stun_left.clear()
	_prot_left.clear()
	_respawn_left.clear()
	_shield_left.clear()
	_shield_expire.clear()
	_death_order.clear()
	_result = {}
	_match_time = 0.0
	_start_count = _roster.size()
	_match_id += 1
	_ready_peers.clear()
	_ready_peers[_local_id] = true
	_waiting_for_loaders = true
	_barrier_time = 0.0
	_sudden_death = false
	_sd_left = 0.0
	_sd_from_radius = 0.0
	_state = "countdown"
	_state_left = 0.0
	_countdown_last = -1.0
	for p in _roster:
		_hp[p.id] = MAX_HP
		_alive[p.id] = true
		_kills[p.id] = 0
		_deaths[p.id] = 0
		_stun_left[p.id] = 0.0
		_prot_left[p.id] = 0.0
		_respawn_left[p.id] = 0.0
	_zone_step = 0
	_zone_step_t = 0.0
	_set_zone(ZONE_START_CENTER, ZONE_START_RADIUS)
	_zone_from_center = _zone_center
	_zone_from_radius = _zone_radius
	_zone_to_center = _zone_center
	_zone_to_radius = _zone_radius
	_zone_tick_accum = 0.0
	_hit_cd.clear()
	_stun_seen.clear()
	_puddles.clear()
	_pack_active.clear()
	_pack_respawn.clear()
	for i in range(PACK_POINTS.size()):
		_pack_active.append(true)
		_pack_respawn.append(0.0)
	_local_dead = false
	_lock_local(true)
	_state = "countdown"
	_assign_spawns()
	_host_place_own_spawn()
	match_state_changed.emit(_state)
	Music.play_combat()
	UpdateHudState()
	_update_remote_visibilities()
	_host_broadcast_tick()


func _all_ids() -> Array:
	var ids: Array = []
	for p in _roster:
		ids.append(int(p.id))
	return ids


func _host_broadcast_tick() -> void:
	if not _is_host or not _active:
		return
	_broadcast(_build_state_packet())


func _build_state_packet() -> Dictionary:
	var rows: Array = []
	for p in _roster:
		var id: int = int(p.id)
		rows.append([
			id,
			float(_hp.get(id, MAX_HP)),
			1 if bool(_alive.get(id, true)) else 0,
			int(_kills.get(id, 0)),
			int(_deaths.get(id, 0)),
			float(_stun_left.get(id, 0.0)),
			float(_prot_left.get(id, 0.0)),
			float(_respawn_left.get(id, 0.0)),
		])
	var pack_mask: Array = []
	for i in range(_pack_active.size()):
		pack_mask.append(1 if bool(_pack_active[i]) else 0)
	var pkt := {
		"k": "gm",
		"st": _state,
		"l": _state_left,
		"md": _mode,
		"t": _match_time,
		"z": [_zone_center.x, _zone_center.y, _zone_center.z, _zone_radius, get_zone_shrink_left()],
		"p": rows,
		"pk": pack_mask,
	}
	if _state == "countdown" and _spawn_pack.size() > 0:
		pkt["s"] = _spawn_pack
	return pkt


func _broadcast(data: Dictionary) -> void:
	if not _session_valid():
		return
	if _match_id > 0:
		data["mid"] = _match_id
	NetSession.send_game(data)


# ------------------------------------------------------------ host update

func _physics_process(delta: float) -> void:
	if not _active:
		return
	if _is_host:
		_host_update(delta)
	_update_local_effects()


func _host_update(delta: float) -> void:
	if _state == "countdown":
		if _waiting_for_loaders:
			# Loading barrier: every player's scene must report ready before
			# the 3 s countdown starts (timeout so a stuck client can't block).
			_barrier_time += delta
			var all_ready := true
			for p in _roster:
				if not _ready_peers.has(int(p.id)):
					all_ready = false
					break
			if all_ready or _barrier_time >= LOAD_BARRIER_TIMEOUT:
				_waiting_for_loaders = false
				_state_left = COUNTDOWN_TIME
				_countdown_last = -1.0
				_countdown_push(COUNTDOWN_TIME)
				_host_broadcast_tick()
			else:
				_countdown_push(0.0)
		else:
			_state_left -= delta
			if _state_left <= 0.0:
				_state_left = 0.0
				_state = "active"
				_match_time = 0.0
				_zone_step = 0
				_zone_step_t = 0.0
				_zone_tick_accum = 0.0
				_start_active()
				_countdown_push(0.0)
				match_state_changed.emit("active")
				_state = "active"
				UpdateHudState()
				_host_broadcast_tick()
				_tick_accum = 0.0
			else:
				_countdown_push(_state_left)
	elif _state == "active":
		_match_time += delta
		_host_update_zone(delta)
		_host_update_timers(delta)
		_host_update_puddles()
		_host_update_packs(delta)
		_host_check_end()
	_tick_accum += delta
	if _tick_accum >= TICK_INTERVAL:
		_tick_accum = 0.0
		_host_broadcast_tick()


func _countdown_push(seconds: float) -> void:
	var rounded := snappedf(seconds, 0.1)
	if rounded != _countdown_last:
		_countdown_last = rounded
		countdown_changed.emit(seconds)


func _host_update_timers(delta: float) -> void:
	for id in _all_ids():
		if float(_respawn_left.get(id, 0.0)) > 0.0:
			var left: float = maxf(0.0, float(_respawn_left[id]) - delta)
			_respawn_left[id] = left
			if left <= 0.0:
				_host_respawn(id)
		var stun: float = maxf(0.0, float(_stun_left.get(id, 0.0)) - delta)
		if stun != float(_stun_left.get(id, 0.0)):
			_set_stun(id, stun)
		var prot: float = maxf(0.0, float(_prot_left.get(id, 0.0)) - delta)
		if prot != float(_prot_left.get(id, 0.0)):
			_prot_left[id] = prot
			if id == _local_id:
				local_protection_changed.emit(prot)
		# Shield expiry: drop it at its deadline regardless of how many crosses
		# are left (previously a shield with crosses left never expired).
		if _shield_expire.has(id) and _match_time >= float(_shield_expire[id]):
			_shield_expire.erase(id)
			_shield_left.erase(id)
			_broadcast({"k": "sh", "i": id, "n": 0})


func _start_active() -> void:
	# Host local: unlock + kaho robot for everyone happens via sync_state on clients.
	_lock_local(false)
	if _local_kaho():
		_grant_kaho_robot()


func _local_kaho() -> bool:
	return str(_chars.get(_local_id, "")) == "kaho"


func _grant_kaho_robot() -> void:
	if _player != null and _player.has_method("pvp_grant_kaho_robot"):
		_player.call("pvp_grant_kaho_robot")


# ----------------------------------------------------------------- zone

func _host_update_zone(delta: float) -> void:
	if _mode != "br":
		return
	if _sudden_death:
		# Sudden death: the ring keeps closing to zero, then the whole map is
		# outside the zone so the round always ends. Bounds are re-applied every
		# tick so the ring can never leave the city while it closes.
		_sd_left = maxf(0.0, _sd_left - delta)
		var sd_radius: float = _sd_from_radius * (_sd_left / SUDDEN_DEATH_TIME)
		if _sd_left <= 0.0:
			sd_radius = 0.0
		_set_zone(_zone_center, sd_radius)
		_zone_damage(delta)
		return
	if _zone_step >= ZONE_STEPS.size():
		return
	var step: Dictionary = ZONE_STEPS[_zone_step]
	var dur: float = float(step.get("time", 0.0))
	_zone_step_t += delta
	var kind := str(step.get("kind", "hold"))
	if kind == "shrink":
		var u: float = clampf(_zone_step_t / maxf(dur, 0.001), 0.0, 1.0)
		_set_zone(_zone_from_center.lerp(_zone_to_center, u), lerpf(_zone_from_radius, _zone_to_radius, u))
	if _zone_step_t >= dur:
		if _zone_step < ZONE_STEPS.size() - 1:
			_zone_step += 1
			_zone_step_t = 0.0
			_enter_zone_step()
		elif not _sudden_death:
			# End of the final hold: enter sudden death.
			_sudden_death = true
			_sd_left = SUDDEN_DEATH_TIME
			_sd_from_radius = _zone_radius
			_zone_from_radius = _zone_radius
	# Outside-zone damage after the grace hold.
	if _match_time > BR_GRACE:
		_zone_damage(delta)


func _zone_damage(delta: float) -> void:
	if _match_time <= BR_GRACE:
		return
	_zone_tick_accum += delta
	if _zone_tick_accum < ZONE_TICK:
		return
	_zone_tick_accum = 0.0
	var zero_zone: bool = _sudden_death and _zone_radius <= 0.05
	for id in _all_ids():
		if not is_alive(id):
			continue
		var pos = _peer_position(id)
		if pos == null:
			continue
		var p: Vector3 = pos
		var dx: float = p.x - _zone_center.x
		var dz: float = p.z - _zone_center.z
		if zero_zone or dx * dx + dz * dz > _zone_radius * _zone_radius:
			_host_player_damage(id, ZONE_DPS * ZONE_TICK, 0, "zone")


func _enter_zone_step() -> void:
	var step: Dictionary = ZONE_STEPS[_zone_step]
	_zone_from_center = _zone_center
	_zone_from_radius = _zone_radius
	_zone_to_center = _zone_center
	_zone_to_radius = _zone_radius
	if str(step.get("kind", "hold")) == "shrink":
		var new_radius: float = _zone_from_radius * float(step.get("to", 1.0))
		if step.has("abs"):
			new_radius = float(step["abs"])
		new_radius = clampf(new_radius, ZONE_MIN_RADIUS, _zone_from_radius)
		_zone_to_radius = new_radius
		# Next center must lie inside both circles (old and new) so the zone
		# never jumps; pick a random point within the overlap, then clamp it
		# into the walkable rect (clamping shrinks the offset, so the centre
		# stays inside the old circle as well).
		var max_off: float = maxf(0.0, _zone_from_radius - new_radius)
		if max_off > 0.01:
			var ang: float = _rng.randf() * TAU
			var dist: float = sqrt(_rng.randf()) * max_off
			_zone_to_center = _zone_from_center + Vector3(cos(ang) * dist, 0.0, sin(ang) * dist)
		var target2 := _clamp_to_walk(_zone_to_center.x, _zone_to_center.z)
		_zone_to_center = Vector3(target2.x, 0.0, target2.y)
		# The whole new circle must stay inside the city: also bound the radius
		# by the distance from the chosen centre to the nearest walkable edge.
		var max_target_r: float = _zone_max_radius(target2.x, target2.y)
		if new_radius > max_target_r:
			new_radius = max_target_r
		if new_radius < ZONE_MIN_RADIUS:
			# Too close to an edge for the minimum ring: stay at the old centre.
			_zone_to_center = Vector3(_zone_from_center.x, 0.0, _zone_from_center.z)
			new_radius = minf(new_radius, _zone_max_radius(_zone_from_center.x, _zone_from_center.z))
		_zone_to_radius = maxf(0.0, new_radius)
	_zone_tick_accum = 0.0


# ------------------------------------------------------------ health packs

func _host_update_packs(delta: float) -> void:
	for i in range(PACK_POINTS.size()):
		if bool(_pack_active[i]):
			for id in _all_ids():
				if not is_alive(id):
					continue
				var pos = _peer_position(id)
				if pos == null:
					continue
				var p: Vector3 = pos
				var pp: Vector3 = _validate_pack_point(PACK_POINTS[i])
				var dx: float = p.x - pp.x
				var dz: float = p.z - pp.z
				var dy: float = p.y - pp.y
				if dx * dx + dz * dz <= PACK_PICK_RADIUS * PACK_PICK_RADIUS and absf(dy) <= 2.2:
					if float(_hp.get(id, MAX_HP)) < MAX_HP - 0.01:
						_set_hp(id, minf(MAX_HP, float(_hp.get(id, MAX_HP)) + PACK_HEAL))
						if id == _local_id:
							Sfx.play_ui("sfx_pickup_heal", -2.0)
						_pack_active[i] = false
						_pack_respawn[i] = PACK_RESPAWN
						_broadcast({"k": "pk", "i": i, "a": 0, "n": PACK_RESPAWN})
						break
		else:
			_pack_respawn[i] = maxf(0.0, float(_pack_respawn[i]) - delta)
			if float(_pack_respawn[i]) <= 0.0:
				_pack_active[i] = true
				_broadcast({"k": "pk", "i": i, "a": 1, "n": 0.0})


# --------------------------------------------------------------- damage

func _set_hp(id: int, hp: float) -> void:
	var old: float = float(_hp.get(id, MAX_HP))
	_hp[id] = hp
	if _is_host and hp != old:
		hp_changed.emit(id, hp, MAX_HP)


func _set_stun(id: int, seconds: float) -> void:
	var old: float = float(_stun_left.get(id, 0.0))
	if seconds == old:
		return
	_stun_left[id] = seconds
	if _is_host:
		stun_changed.emit(id, seconds)


func _host_apply_hit(attacker_id: int, center: Vector3, radius: float, damage: float, weapon: String) -> void:
	if not is_alive(attacker_id):
		return
	if weapon == "police_car":
		# vehicle is moved by the host/holder: use the caller's centre.
		pass
	for id in _all_ids():
		if id == attacker_id or not is_alive(id):
			continue
		if not _point_hits_player(id, center, radius):
			continue
		if float(_prot_left.get(id, 0.0)) > 0.0:
			continue
		if _hit_cd_ready(attacker_id, id, weapon):
			_host_player_damage(id, damage, attacker_id, weapon)


func _hit_cd_ready(attacker_id: int, target_id: int, weapon: String) -> bool:
	var key := "%d:%d:%s" % [attacker_id, target_id, weapon]
	var last: float = float(_hit_cd.get(key, -999.0))
	if _match_time - last < HIT_COOLDOWN:
		return false
	_hit_cd[key] = _match_time
	return true


func _point_hits_player(id: int, center: Vector3, radius: float) -> bool:
	var pos = _peer_position(id)
	if pos == null:
		return false
	var p: Vector3 = pos
	var lo: float = p.y + 0.25
	var hi: float = p.y + 1.55
	var cy: float = clampf(center.y, lo, hi)
	var dx: float = center.x - p.x
	var dy: float = center.y - cy
	var dz: float = center.z - p.z
	var reach: float = radius + 0.42
	return dx * dx + dy * dy + dz * dz <= reach * reach


func _ray_hit_t(id: int, origin: Vector3, direction: Vector3, length: float) -> float:
	var pos = _peer_position(id)
	if pos == null:
		return length + 1.0
	var p: Vector3 = pos + Vector3(0.0, 0.9, 0.0)
	var oc: Vector3 = origin - p
	var b: float = oc.dot(direction)
	var c: float = oc.dot(oc) - 0.42 * 0.42
	var disc: float = b * b - c
	if disc < 0.0:
		return length + 1.0
	var t: float = -b - sqrt(disc)
	if t < 0.0:
		t = -b + sqrt(disc)
	if t < 0.0 or t > length:
		return length + 1.0
	return t


## Host applies damage to a player. `attacker_id` 0 means environment/zone.
func _host_player_damage(victim: int, damage: float, attacker_id: int, weapon: String) -> void:
	if not is_alive(victim) or damage <= 0.0:
		return
	# Respawn protection applies to every damage source (zone included).
	if float(_prot_left.get(victim, 0.0)) > 0.0:
		return
	# Cross shield blocks attacks from other players and loses one cross.
	if attacker_id != victim and attacker_id != 0 and weapon != "zone":
		if float(_shield_left.get(victim, 0.0)) > 0.0:
			_shield_left[victim] = float(_shield_left[victim]) - 1.0
			_broadcast({"k": "sh", "i": victim, "n": _shield_left[victim]})
			if victim == _local_id:
				# on_local_shield_blocked() already emits shield_blocked once.
				on_local_shield_blocked()
			return
	var hp: float = maxf(0.0, float(_hp.get(victim, MAX_HP)) - damage)
	_set_hp(victim, hp)
	var killed: bool = hp <= 0.0
	if victim == _local_id:
		local_damaged.emit(damage, hp, MAX_HP)
	if attacker_id == _local_id:
		local_hit_confirmed.emit(victim, damage, weapon, killed)
	elif attacker_id != 0:
		_broadcast({"k": "hc", "a": attacker_id, "v": victim, "d": damage, "w": weapon, "kl": 1 if killed else 0})
	if killed:
		_host_kill(victim, attacker_id, weapon)


func shield_blocked_emit() -> void:
	shield_blocked.emit()


func _host_kill(victim: int, attacker_id: int, weapon: String) -> void:
	_alive[victim] = false
	_deaths[victim] = int(_deaths.get(victim, 0)) + 1
	_death_order.append(victim)
	var killer_id := 0
	if attacker_id != 0 and attacker_id != victim and _names.has(attacker_id):
		killer_id = attacker_id
		_kills[killer_id] = int(_kills.get(killer_id, 0)) + 1
	var killer_info: Dictionary = _player_info(killer_id) if killer_id != 0 else {}
	var victim_info: Dictionary = _player_info(victim)
	kill_feed_event.emit(killer_info, victim_info, weapon)
	_broadcast({"k": "kf", "kl": killer_id, "v": victim, "w": weapon})
	if _mode == "brawl":
		_respawn_left[victim] = BRAWL_RESPAWN
	else:
		_respawn_left[victim] = 0.0
	if victim == _local_id:
		_on_local_killed()
	_update_remote_visibilities()
	# Immediate state so clients see the death without waiting a tick.
	_host_broadcast_tick()
	_host_check_end()


func _host_respawn(id: int) -> void:
	_alive[id] = true
	_hp[id] = MAX_HP
	_prot_left[id] = PROTECT_TIME
	_respawn_left[id] = 0.0
	_stun_left[id] = 0.0
	var pos: Vector3 = _validate_spawn_point(_pick_spawn(id))
	_broadcast({"k": "sp", "i": id, "p": [pos.x, pos.y, pos.z], "n": PROTECT_TIME})
	if id == _local_id:
		_apply_local_respawn(pos)
		local_respawned.emit()
	_update_remote_visibilities()
	_host_broadcast_tick()


## Host: give every player a distinct spawn point at match start. Broadcast in
## the countdown ticks ("s") so clients that load the scene late still get it.
func _assign_spawns() -> void:
	_spawn_pack.clear()
	var order: Array = []
	for i in range(SPAWN_POINTS.size()):
		order.append(i)
	order.shuffle()
	var slot := 0
	for p in _roster:
		var idx: int = int(order[slot % order.size()])
		slot += 1
		var pos: Vector3 = _validate_spawn_point(SPAWN_POINTS[idx])
		_spawn_pack.append([int(p.id), pos.x, pos.y, pos.z])


func _host_place_own_spawn() -> void:
	for e in _spawn_pack:
		if int(e[0]) == _local_id:
			_apply_local_respawn(_validate_spawn_point(Vector3(float(e[1]), float(e[2]), float(e[3]))))
			return


func _pick_spawn(id: int) -> Vector3:
	if _spawn_pack.size() > 0 and _state == "countdown":
		for e in _spawn_pack:
			if int(e[0]) == id:
				return Vector3(float(e[1]), float(e[2]), float(e[3]))
	# Brawl respawn: prefer the point farthest from other living players.
	var best: Vector3 = _validate_spawn_point(SPAWN_POINTS[_rng.randi_range(0, SPAWN_POINTS.size() - 1)])
	if _mode == "brawl":
		var best_score := -1.0
		for cand in SPAWN_POINTS:
			var mn := 9999.0
			for other in _all_ids():
				if other == id or not is_alive(other):
					continue
				var pos = _peer_position(other)
				if pos == null:
					continue
				var d: float = (Vector3(pos) - cand).length()
				mn = minf(mn, d)
			if mn > best_score:
				best_score = mn
				best = _validate_spawn_point(cand)
	return _validate_spawn_point(best)


const PUDDLE_LIFETIME := 14.5

## Yoga puddles stay on the floor for a while: the host keeps each reported
## puddle around and stuns (once per puddle per player) anyone stepping into it.
func _host_apply_puddle(owner_id: int, center: Vector3, radius: float, seconds: float, uid: int) -> void:
	var key := "%d:%d" % [owner_id, uid]
	if _stun_seen.has(key):
		return
	_stun_seen[key] = true
	_puddles.append({
		"owner": owner_id,
		"c": center,
		"r": radius,
		"s": seconds,
		"hit": {},
		"until": _match_time + PUDDLE_LIFETIME,
	})
	_host_update_puddles()


func _host_update_puddles() -> void:
	if _puddles.is_empty():
		return
	var alive_puddles: Array = []
	for e in _puddles:
		var d: Dictionary = e
		if _match_time > float(d.get("until", 0.0)):
			continue
		alive_puddles.append(d)
		var owner_id: int = int(d.get("owner", 0))
		var center: Vector3 = d.get("c", Vector3.ZERO)
		var radius: float = float(d.get("r", 1.0))
		var seconds: float = float(d.get("s", 1.0))
		var hit_map: Dictionary = d.get("hit", {})
		for id in _all_ids():
			if id == owner_id or not is_alive(id) or hit_map.has(id):
				continue
			var pos = _peer_position(id)
			if pos == null:
				continue
			var p: Vector3 = pos
			var dx: float = p.x - center.x
			var dz: float = p.z - center.z
			if dx * dx + dz * dz <= radius * radius and absf(p.y - center.y) <= 1.6:
				hit_map[id] = true
				_host_set_stun(id, maxf(float(_stun_left.get(id, 0.0)), seconds))
		d["hit"] = hit_map
	_puddles = alive_puddles


func _host_set_stun(id: int, seconds: float) -> void:
	_set_stun(id, maxf(0.0, seconds))


# --------------------------------------------------------------- match end

func _host_check_end() -> void:
	if _state != "active":
		return
	if _mode == "br":
		var alive_count := 0
		for id in _all_ids():
			if is_alive(id):
				alive_count += 1
		# A player who leaves mid-round also ends the round (roster drops);
		# a match that started with a single player keeps going.
		if alive_count <= 1 and (_roster.size() >= 2 or _start_count >= 2):
			_host_finish()
	elif _mode == "brawl":
		var top: int = 0
		for id in _all_ids():
			top = maxi(top, int(_kills.get(id, 0)))
		if top >= BRAWL_KILL_LIMIT or _match_time >= BRAWL_TIME_LIMIT:
			_host_finish()


func _host_finish() -> void:
	if _state == "ended":
		return
	_state = "ended"
	_state_left = 0.0
	_result = _build_result()
	_broadcast({"k": "end", "res": _result})
	_apply_match_end(_result)


func _build_leaderboard() -> Array:
	var rows: Array = []
	for p in _roster:
		rows.append({
			"id": int(p.id),
			"name": str(p.name),
			"char": str(p.char),
			"kills": int(_kills.get(p.id, 0)),
			"deaths": int(_deaths.get(p.id, 0)),
			"hp": float(_hp.get(p.id, MAX_HP)),
			"alive": is_alive(p.id),
		})
	if _mode == "brawl":
		rows.sort_custom(func(a, b):
			if a.kills != b.kills:
				return a.kills > b.kills
			return a.deaths < b.deaths)
	else:
		rows.sort_custom(func(a, b):
			if a.alive != b.alive:
				return bool(a.alive)
			if a.alive:
				return a.kills > b.kills
			return _death_order.find(a.id) > _death_order.find(b.id))
	var placed: Array = []
	var place := 1
	for r in rows:
		r["place"] = place
		place += 1
		placed.append(r)
	return placed


func _build_result() -> Dictionary:
	var rows: Array = _build_leaderboard()
	var winner: Dictionary = rows[0] if rows.size() > 0 else {}
	return {
		"mode": _mode,
		"duration": _match_time,
		"winner": winner,
		"rows": rows,
	}


func _apply_match_end(result: Dictionary) -> void:
	_result = result.duplicate(true)
	_state = "ended"
	_state_left = 0.0
	_lock_local(true)
	var rows: Array = result.get("rows", [])
	leaderboard_changed.emit(rows.duplicate(true))
	match_state_changed.emit("ended")
	match_ended.emit(_result)
	var winner: Dictionary = result.get("winner", {})
	var wid: int = int(winner.get("id", 0))
	# End-screen music: winners get the victory track, everyone else silence.
	if wid != 0 and wid == _local_id:
		Music.play_victory()
	else:
		Music.stop_music()
	if wid != 0:
		_spectate_id = wid
		_spectate_angle = 0.0
		if wid != _local_id:
			_set_local_dead(true)


# ------------------------------------------------------------ local apply

func _on_local_killed() -> void:
	# Dead in both modes: hide the body and spectate the first alive player.
	# (BR: dead for the round; brawl: dead until the 3 s respawn.)
	_set_local_dead(true)
	_spectate_id = _pick_spectate_target()
	_spectate_angle = 0.0


## Spectator target: first alive player that is neither us nor `exclude`.
func _pick_spectate_target(exclude: int = 0) -> int:
	for id in _all_ids():
		if id == _local_id or id == exclude or not is_alive(id):
			continue
		return id
	return 0


func _apply_local_respawn(pos: Vector3) -> void:
	_local_dead = false
	if _player != null and _player.has_method("pvp_respawn"):
		_player.call("pvp_respawn", pos)
	if _player != null and _player.has_method("pvp_set_dead"):
		_player.call("pvp_set_dead", false)
	_lock_local(false if _state == "active" else true)
	local_protection_changed.emit(PROTECT_TIME)
	_spectate_id = 0
	local_dead_changed.emit(false)


func _set_local_dead(dead: bool) -> void:
	if _local_dead == dead:
		return
	_local_dead = dead
	if _player != null and _player.has_method("pvp_set_dead"):
		_player.call("pvp_set_dead", dead)
	local_dead_changed.emit(dead)


func _lock_local(locked: bool) -> void:
	if _player != null and _player.has_method("pvp_set_controls_locked"):
		_player.call("pvp_set_controls_locked", locked)


## Remote avatars of dead players are hidden until they respawn (only the
## local body is hidden through player_controller.pvp_set_dead).
func _update_remote_visibilities() -> void:
	var ng := get_tree().get_first_node_in_group("net_game")
	if ng == null or not ng.has_method("get_avatar"):
		return
	for id in _all_ids():
		if id == _local_id:
			continue
		var av: Node3D = ng.call("get_avatar", id)
		if av != null and is_instance_valid(av):
			av.visible = is_alive(id)


func _update_local_effects() -> void:
	if _player == null:
		return
	if _state == "active" and not _local_dead and bool(_alive.get(_local_id, true)) == false and _last_local_alive:
		_on_local_killed()
	_last_local_alive = bool(_alive.get(_local_id, true))
	if _state == "active" and _local_dead == false:
		var stun: float = float(_stun_left.get(_local_id, 0.0))
		if stun > 0.02 and _player.has_method("apply_stun"):
			_player.call("apply_stun", stun)
	var _unused := 0.0

var _last_local_alive := true


# ---------------------------------------------------------- client message

func _on_game_message(from_id: int, data: Dictionary) -> void:
	var kind := str(data.get("k", ""))
	if _is_host:
		# Loading barrier: clients report when their scene is ready. Accepted
		# during the countdown (before "active").
		if kind == "rdy":
			_ready_peers[from_id] = true
			return
		# Only accept combat requests while the round is actually running.
		if _state != "active":
			return
		match kind:
			"hreq":
				if not is_alive(from_id):
					return
				var c: Array = data.get("c", [])
				if c.size() != 3:
					return
				var center := Vector3(float(c[0]), float(c[1]), float(c[2]))
				var radius: float = clampf(float(data.get("r", 1.0)), 0.1, 8.0)
				var dmg: float = clampf(float(data.get("d", 0.0)), 0.0, 500.0)
				var wname := str(data.get("w", ""))
				_host_apply_hit(from_id, center, radius, pvp_damage(wname, dmg), wname)
			"lreq":
				if not is_alive(from_id):
					return
				var o: Array = data.get("o", [])
				var d: Array = data.get("d", [])
				if o.size() != 3 or d.size() != 3:
					return
				var origin := Vector3(float(o[0]), float(o[1]), float(o[2]))
				var dir := Vector3(float(d[0]), float(d[1]), float(d[2])).normalized()
				var length: float = clampf(float(data.get("l", 60.0)), 1.0, 120.0)
				var ldam: float = clampf(float(data.get("dam", 0.0)), 0.0, 500.0)
				var lw := str(data.get("w", "kaho_laser"))
				var ldmg: float = pvp_damage(lw, ldam)
				if ldmg <= 0.0:
					return
				for pid in _all_ids():
					if pid == from_id or not is_alive(pid):
						continue
					if float(_prot_left.get(pid, 0.0)) > 0.0:
						continue
					if _ray_hit_t(pid, origin, dir, length) <= length:
						_host_player_damage(pid, ldmg, from_id, lw)
			"shreq":
				if not is_alive(from_id):
					return
				_shield_left[from_id] = maxf(0.0, float(data.get("n", 0.0)))
				_shield_expire[from_id] = _match_time + float(data.get("dur", 5.0))
				_broadcast({"k": "sh", "i": from_id, "n": _shield_left[from_id]})
			"sreq":
				if is_alive(from_id):
					var cc: Array = data.get("c", [])
					if cc.size() == 3:
						_host_apply_puddle(from_id, Vector3(float(cc[0]), float(cc[1]), float(cc[2])), clampf(float(data.get("r", 1.0)), 0.1, 8.0), clampf(float(data.get("s", 1.0)), 0.0, 10.0), int(data.get("u", 0)))
		return
	# Clients: only the host is authoritative for match state and events.
	if from_id != _host_id:
		return
	# Match id: ignore packets from a previous match; a newer match starts
	# with a countdown state packet.
	var mid := int(data.get("mid", 0))
	if mid != 0:
		var new_match: bool = kind == "gm" and str(data.get("st", "")) == "countdown" and mid > _match_id
		if _match_id == 0 or new_match:
			if mid != _match_id:
				_match_id = mid
				if _state != "idle":
					_reset_client_match_state()
		elif mid != _match_id:
			return
	match kind:
		"gm":
			_client_apply_state(data)
		"kf":
			var ki: int = int(data.get("kl", 0))
			kill_feed_event.emit(_player_info(ki) if ki != 0 else {}, _player_info(int(data.get("v", 0))), str(data.get("w", "")))
		"hc":
			if int(data.get("a", 0)) == _local_id:
				local_hit_confirmed.emit(int(data.get("v", 0)), float(data.get("d", 0.0)), str(data.get("w", "")), int(data.get("kl", 0)) == 1)
		"sp":
			var pid: int = int(data.get("i", 0))
			var p: Array = data.get("p", [])
			if p.size() == 3:
				var pos := Vector3(float(p[0]), float(p[1]), float(p[2]))
				if pid == _local_id:
					_apply_local_respawn(pos)
		"sh":
			var sid: int = int(data.get("i", 0))
			var n: float = float(data.get("n", 0.0))
			var old_n: float = float(_shield_left.get(sid, 0.0))
			if n <= 0.0:
				_shield_left.erase(sid)
			else:
				_shield_left[sid] = n
			if sid == _local_id and n < old_n:
				on_local_shield_blocked()
		"pk":
			var idx: int = int(data.get("i", -1))
			if idx >= 0 and idx < _pack_active.size():
				_pack_active[idx] = int(data.get("a", 1)) == 1
				_pack_respawn[idx] = float(data.get("n", 0.0))
				if idx < _pack_nodes.size():
					(_pack_nodes[idx] as Node3D).visible = bool(_pack_active[idx])
				pickup_changed.emit(_pack_active.duplicate())
		"end":
			_apply_match_end(data.get("res", {}))


func _client_apply_state(data: Dictionary) -> void:
	var old_state := _state
	_state = str(data.get("st", _state))
	_state_left = float(data.get("l", 0.0))
	var new_mode := str(data.get("md", _mode))
	if new_mode == "brawl" or new_mode == "br":
		_mode = new_mode
	_match_time = float(data.get("t", _match_time))
	var z: Array = data.get("z", [])
	if z.size() >= 5:
		var zc := Vector3(float(z[0]), float(z[1]), float(z[2]))
		var zr: float = float(z[3])
		var zleft: float = float(z[4])
		var key := "%d:%d:%d" % [int(round(zc.x * 10.0)), int(round(zc.z * 10.0)), int(round(zr * 10.0))]
		if key != _last_zone_signal_key:
			_last_zone_signal_key = key
			_zone_center = zc
			_zone_radius = zr
			zone_changed.emit(zc, zr, zleft)
		_zone_center = zc
		_zone_radius = zr
	# players
	var rows: Array = data.get("p", [])
	for row in rows:
		if row.size() < 8:
			continue
		var id: int = int(row[0])
		var hp: float = float(row[1])
		var alive: bool = int(row[2]) == 1
		var kills: int = int(row[3])
		var deaths: int = int(row[4])
		var stun: float = float(row[5])
		var prot: float = float(row[6])
		var resp: float = float(row[7])
		if hp != float(_hp.get(id, -1.0)):
			var old_hp: float = float(_hp.get(id, MAX_HP))
			_hp[id] = hp
			hp_changed.emit(id, hp, MAX_HP)
			if id == _local_id and hp < old_hp:
				local_damaged.emit(old_hp - hp, hp, MAX_HP)
			elif id == _local_id and hp > old_hp and old_hp > 0.0:
				# Healed by a health pack (a 0 -> full jump is a respawn).
				Sfx.play_ui("sfx_pickup_heal", -2.0)
		var was_alive: bool = bool(_alive.get(id, true))
		_alive[id] = alive
		_kills[id] = kills
		_deaths[id] = deaths
		if stun != float(_stun_left.get(id, 0.0)):
			_stun_left[id] = stun
			stun_changed.emit(id, stun)
		_prot_left[id] = prot
		if resp != float(_respawn_left.get(id, 0.0)):
			_respawn_left[id] = resp
			respawn_changed.emit(id, resp)
		if id == _local_id:
			if prot != float(_last_local_prot):
				_last_local_prot = prot
				local_protection_changed.emit(prot)
			if was_alive and not alive:
				if _mode == "brawl":
					_lock_local(true)
				_on_local_killed()
			elif not was_alive and alive and _local_dead:
				_lock_local(true if _state != "active" else false)
	# packs
	var pk: Array = data.get("pk", [])
	for i in range(mini(pk.size(), _pack_active.size())):
		var act: bool = int(pk[i]) == 1
		if act != bool(_pack_active[i]):
			_pack_active[i] = act
			if i < _pack_nodes.size():
				(_pack_nodes[i] as Node3D).visible = act
			pickup_changed.emit(_pack_active.duplicate())
	# state transitions
	if _state != old_state:
		if _state == "countdown":
			_lock_local(true)
			_spawn_done = false
			_client_spawn_target = Vector3.ZERO
			_local_dead = false
			_spectate_id = 0
		elif _state == "active":
			_apply_countdown_end()
		match_state_changed.emit(_state)
		if _state == "countdown" or _state == "active":
			Music.play_combat()
		_last_local_alive = bool(_alive.get(_local_id, true))
	if _state == "countdown":
		_countdown_push(_state_left)
		# Tell the host our scene is loaded (loading barrier) once per match.
		if _client_rdy_sent != _match_id:
			_client_rdy_sent = _match_id
			_broadcast({"k": "rdy"})
		# The host sends one spawn row per player; remember ours so a late
		# NetSession placement (legacy roster offset) cannot pull us back while
		# the countdown is running.
		var spawn_rows: Array = data.get("s", [])
		for e in spawn_rows:
			if e.size() >= 4 and int(e[0]) == _local_id:
				_client_spawn_target = Vector3(float(e[1]), float(e[2]), float(e[3]))
				break
		if not _spawn_done and _client_spawn_target != Vector3.ZERO:
			_apply_local_respawn(_client_spawn_target)
			_spawn_done = true
		elif _spawn_done and _player != null and _client_spawn_target != Vector3.ZERO:
			if _player.global_position.distance_to(_client_spawn_target) > 0.6:
				_player.call("pvp_respawn", _client_spawn_target)
	if _state == "active" and _local_dead and bool(_alive.get(_local_id, true)):
		_lock_local(false)
	_update_remote_visibilities()


var _last_local_prot := -1.0


## Client: clear per-match local state when a new match (new match id) starts.
func _reset_client_match_state() -> void:
	_local_dead = false
	_result = {}
	_spectate_id = 0
	_spawn_done = false
	_client_spawn_target = Vector3.ZERO
	_last_local_alive = true
	_last_local_prot = -1.0
	_puddles.clear()
	_death_order.clear()
	_hit_cd.clear()
	_stun_seen.clear()


func _apply_countdown_end() -> void:
	_lock_local(false)
	if _local_kaho():
		_grant_kaho_robot()


# -------------------------------------------------------------- visuals

func _process(delta: float) -> void:
	if not _active:
		return
	if _state == "active" or _state == "countdown":
		if _mode == "br" or _state == "countdown":
			_update_zone_visual()
			_spin_packs(delta)
	if _state == "ended" or _local_dead:
		_update_spectate(delta)


func _update_spectate(delta: float) -> void:
	if not _local_dead and _state != "ended":
		return
	if _player == null:
		return
	# Re-pick when we have no target, the target left the match, or (during
	# the round) the player we were following just died — keep following
	# somebody alive instead of freezing on a corpse.
	if _spectate_id == 0 or not _roster_has(_spectate_id) or (_state == "active" and not is_alive(_spectate_id)):
		var next_id := _pick_spectate_target(_spectate_id)
		if next_id != 0:
			_spectate_id = next_id
			_spectate_angle = 0.0
		elif _state == "active" or _spectate_id == 0:
			return
	if _spectate_id == 0:
		return
	# The orbit camera is used while dead, for spectators, and after the match
	# ends for *everyone* including the local winner (their own character).
	var pos = _peer_position(_spectate_id)
	if pos == null:
		return
	var tp: Vector3 = pos
	_spectate_angle += delta * 0.45
	var eye: Vector3 = tp + Vector3(sin(_spectate_angle) * 5.5, 3.0, cos(_spectate_angle) * 5.5)
	if _player.has_method("pvp_camera_follow"):
		_player.call("pvp_camera_follow", eye, tp + Vector3(0.0, 1.1, 0.0))


func _setup_zone_mesh() -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 1.0
	mesh.bottom_radius = 1.0
	mesh.height = 1.0
	mesh.radial_segments = 48
	mesh.rings = 1
	mesh.cap_top = false
	mesh.cap_bottom = false
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.64, 0.30, 0.95, 0.22)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.disable_receive_shadows = true
	_zone_mesh = MeshInstance3D.new()
	_zone_mesh.name = "ZoneRing"
	_zone_mesh.mesh = mesh
	_zone_mesh.material_override = mat
	_zone_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_zone_mesh.visible = false
	add_child(_zone_mesh)


func _update_zone_visual() -> void:
	if _zone_mesh == null:
		return
	if not _active or _mode != "br" or _state == "idle":
		_zone_mesh.visible = false
		return
	_zone_mesh.visible = _state == "active"
	_zone_mesh.global_position = Vector3(_zone_center.x, ZONE_HEIGHT * 0.5, _zone_center.z)
	if _zone_mesh_radius != _zone_radius or _zone_mesh_center != _zone_center:
		_zone_mesh_radius = _zone_radius
		_zone_mesh_center = _zone_center
		_zone_mesh.scale = Vector3(_zone_radius, ZONE_HEIGHT, _zone_radius)


func _setup_pack_nodes() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.30, 0.85, 0.35)
	for i in range(PACK_POINTS.size()):
		var holder := Node3D.new()
		holder.name = "Pack%d" % i
		holder.position = _validate_pack_point(PACK_POINTS[i])
		var a := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.55, 0.18, 0.18)
		a.mesh = box
		a.material_override = mat
		a.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var b := MeshInstance3D.new()
		var box2 := BoxMesh.new()
		box2.size = Vector3(0.18, 0.55, 0.18)
		b.mesh = box2
		b.material_override = mat
		b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(a)
		holder.add_child(b)
		holder.visible = false
		add_child(holder)
		_pack_nodes.append(holder)
		_pack_active.append(false)
		_pack_respawn.append(0.0)


func _spin_packs(delta: float) -> void:
	for i in range(_pack_nodes.size()):
		var n: Node3D = _pack_nodes[i]
		n.rotate_y(delta * 1.6)
		n.visible = bool(_pack_active[i]) and _state == "active"


# ------------------------------------------------------------ city bounds
# Lightweight safety net around the city footprint (WALK_MIN..WALK_MAX): every
# spawn/pack/zone value is clamped into the walkable rect at use time, so a
# stale or bad table value can never drop a player outside the map or push the
# BR ring past the city edge. Host-side data stays authoritative and
# deterministic (same inputs -> same clamped result).

## Clamp a ground position (x, z) into the walkable rectangle.
func _clamp_to_walk(x: float, z: float) -> Vector2:
	return Vector2(clampf(x, WALK_MIN.x, WALK_MAX.x), clampf(z, WALK_MIN.y, WALK_MAX.y))


## Largest ring radius whose whole circle stays inside the walkable rect when
## centred at (x, z). Zero if the centre is on the rect boundary.
func _zone_max_radius(x: float, z: float) -> float:
	var c: Vector2 = _clamp_to_walk(x, z)
	return maxf(0.0, minf(minf(c.x - WALK_MIN.x, WALK_MAX.x - c.x), minf(c.y - WALK_MIN.y, WALK_MAX.y - c.y)))


## Validate a ring: centre clamped into the walkable rect, radius non-negative
## and small enough that the circle never leaves the city.
func _validate_zone(center: Vector3, radius: float) -> Dictionary:
	var c: Vector2 = _clamp_to_walk(center.x, center.z)
	return {
		"center": Vector3(c.x, 0.0, c.y),
		"radius": clampf(radius, 0.0, _zone_max_radius(c.x, c.y)),
	}


## Assign the zone through validation (single write point for the host ring).
func _set_zone(center: Vector3, radius: float) -> void:
	var z: Dictionary = _validate_zone(center, radius)
	_zone_center = z["center"]
	_zone_radius = z["radius"]


## Validate a spawn point: ground position inside the walkable rect and a safe
## height above the road surface (spawns are authored at y = 1.2).
func _validate_spawn_point(p: Vector3) -> Vector3:
	var c: Vector2 = _clamp_to_walk(p.x, p.z)
	return Vector3(c.x, clampf(p.y, 1.2, 6.0), c.y)


## Validate a health-pack spot: ground position inside the walkable rect and a
## sane pickup height (packs are authored at y = 0.62, just above the road).
func _validate_pack_point(p: Vector3) -> Vector3:
	var c: Vector2 = _clamp_to_walk(p.x, p.z)
	return Vector3(c.x, clampf(p.y, 0.3, 3.0), c.y)


## Startup sanity check: warn (without failing) when a const table holds a point
## outside the walkable rect or the zone constants exceed the city bounds; the
## runtime clamps above already protect the match.
func _audit_city_tables() -> void:
	for i in range(SPAWN_POINTS.size()):
		if _validate_spawn_point(SPAWN_POINTS[i]) != SPAWN_POINTS[i]:
			push_warning("[GameMode] SPAWN_POINTS[%d] %s is outside the walkable bounds; clamped at use time." % [i, str(SPAWN_POINTS[i])])
	for i in range(PACK_POINTS.size()):
		if _validate_pack_point(PACK_POINTS[i]) != PACK_POINTS[i]:
			push_warning("[GameMode] PACK_POINTS[%d] %s is outside the walkable bounds; clamped at use time." % [i, str(PACK_POINTS[i])])
	var z0: Dictionary = _validate_zone(ZONE_START_CENTER, ZONE_START_RADIUS)
	if z0["center"] != ZONE_START_CENTER or not is_equal_approx(float(z0["radius"]), ZONE_START_RADIUS):
		push_warning("[GameMode] Zone start constants exceed the city bounds; clamped at use time.")


# --------------------------------------------------------------- helpers

func _peer_position(pid: int) -> Variant:
	if pid == _local_id:
		if _player != null and is_instance_valid(_player):
			return _player.global_position
		return null
	if _net_game != null and is_instance_valid(_net_game):
		if _net_game.has_method("pvp_peer_position"):
			var av = _net_game.call("pvp_peer_position", pid)
			if av != null:
				return av
	return null


func _player_info(pid: int) -> Dictionary:
	if pid == 0:
		return {}
	return {
		"id": pid,
		"name": str(_names.get(pid, "?")),
		"char": str(_chars.get(pid, "")),
	}


## Kept for tests / future UI. Called after state changes to allow a hook.
func UpdateHudState() -> void:
	pass


func _force_reset_for_test() -> void:
	_active = false
	_state = "idle"
	_local_dead = false
	_zone_mesh.visible = false if _zone_mesh != null else false
