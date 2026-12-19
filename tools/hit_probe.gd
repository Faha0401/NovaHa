extends SceneTree
##
## Two-process probe for swept hit detection / hit dedupe / host timing
## (backlog §3, scripts/net/game_mode.gd). Start a local room server
## (ws://127.0.0.1:17777) then run two headless Godot processes:
##
##   NOVAHA_SERVER=ws://127.0.0.1:17777 godot --headless --path . --script tools/hit_probe.gd -- --role=host --code=<file> --out=<json>
##   NOVAHA_SERVER=ws://127.0.0.1:17777 godot --headless --path . --script tools/hit_probe.gd -- --role=client --code=<file> --out=<json>
##
## Host (cyt) + client (yoga) in a brawl match (respawn keeps the match alive).
## Host health timeline (100 - 7 per accepted john_cross/yoga_beer hit; PvP
## damage table 2026-12-18: every normal attack deals 7 to players):
##   tunnel_dedupe_legacy_hp_79 : client sweeps whose endpoints are 1.5 m from
##       the host (old sphere-at-center test could never hit) still land once
##       (tunnel -> 93), the same action id never hits twice, a new action hits
##       immediately (-> 86, no 0.45 s per-weapon cooldown) and the legacy
##       local_attack_hit(center, radius, dmg, weapon) hreq still lands (-> 79).
##   host_local_sweep_7dmg      : host-side local_sweep_hit() damages the client
##       exactly once (client checks its own HP == 93).
##   occlusion_blocked_hp_79    : two sweeps within reach of the host but behind
##       a wall placed by the host deal no damage.
##   occlusion_cleared_hp_72    : after the wall is removed, a new action hits.
##   rewind_hits_old_pos        : after the host player teleports away, crafted
##       client reports with a host-time echo are rewound (lag compensation) and
##       hit the pre-teleport position twice -> 58.
##   hit_final_51               : the same old-position report sent after the
##       rewind window misses; a report at the new position hits -> 51.
##

var _role := "host"
var _code_path := ""
var _out_path := ""

var _checks: Array = []
var _session: Node = null
var _gm: Node = null
var _player: Node3D = null
var _host_id := 0
var _is_host := false
var _local_id := 0
var _client_id := 0
var _wall: StaticBody3D = null


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--role="):
			_role = s.substr(7)
		elif s.begins_with("--code="):
			_code_path = s.substr(7)
		elif s.begins_with("--out="):
			_out_path = s.substr(6)
	_run.call_deferred()


func _ok(name: String, cond: bool, detail: String = "") -> void:
	_checks.append({"n": name, "ok": cond, "d": detail})


func _write_out() -> void:
	var all_ok := true
	for c in _checks:
		if not bool(c.get("ok", false)):
			all_ok = false
	var out := {"role": _role, "mode": "hit", "ok": all_ok, "checks": _checks}
	print("[hit] ", JSON.stringify(out))
	if _out_path != "":
		var f := FileAccess.open(_out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(out))
			f.close()


func _finish() -> void:
	_write_out()
	await create_timer(0.1).timeout
	quit(0)


func _wait_until(cond: Callable, timeout_ms: int) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		if cond.call():
			return true
		await process_frame
	return false


func _wait_time(sec: float) -> void:
	await create_timer(sec).timeout


func _run() -> void:
	_session = root.get_node("NetSession")
	_session.set("auto_enter_game", true)
	_is_host = _role == "host"

	if _is_host:
		_session.call("set_mode", "brawl")
		_session.call("create_room", "Host", "cyt")
		if not await _wait_until(func() -> bool: return bool(_session.call("is_in_room")), 8000):
			_ok("host_room_created", false)
			await _finish()
			return
		var code := str((_session.call("get_room") as Dictionary).get("code", ""))
		var f := FileAccess.open(_code_path, FileAccess.WRITE)
		if f != null:
			f.store_string(code)
			f.close()
		_session.call("set_ready", true)
		if not await _wait_until(func() -> bool: return _all_ready(), 15000):
			_ok("all_ready", false)
			await _finish()
			return
		_ok("all_ready", true)
		_session.call("request_start")
	else:
		if not await _wait_file(_code_path, 15000):
			_ok("code_file", false)
			await _finish()
			return
		var code := FileAccess.open(_code_path, FileAccess.READ).get_as_text().strip_edges()
		_session.call("join_room", code, "Client", "yoga")
		if not await _wait_until(func() -> bool: return bool(_session.call("is_in_room")), 15000):
			_ok("client_joined", false)
			await _finish()
			return
		_ok("client_joined", true)
		_session.call("set_ready", true)

	if not await _wait_until(func() -> bool: return bool((_session.call("get_room") as Dictionary).get("started", false)), 20000):
		_ok("match_started", false)
		await _finish()
		return
	_ok("match_started", true)

	if not await _wait_until(func() -> bool:
		return get_first_node_in_group("game_mode") != null, 20000):
		_ok("game_mode_node", false)
		await _finish()
		return
	_ok("game_mode_node", true)
	_gm = get_first_node_in_group("game_mode")
	_local_id = int(_session.call("my_id"))
	var room: Dictionary = _session.call("get_room")
	_host_id = int(room.get("host", 0))
	for p in room.get("players", []):
		var pid := int((p as Dictionary).get("id", -1))
		if pid > 0 and pid != _local_id:
			_client_id = pid

	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 15000):
		_ok("active", false)
		await _finish()
		return
	_ok("active", true)

	if _is_host:
		await _host_main()
	else:
		await _client_main()
	_write_out()
	await create_timer(0.1).timeout
	quit(0)


func _get_player() -> Node3D:
	if _player == null or not is_instance_valid(_player):
		var cs := root.get_tree().current_scene
		if cs != null:
			_player = cs.get_node_or_null("Player") as Node3D
	return _player


func _peer_pos(pid: int) -> Vector3:
	var ng: Node = get_first_node_in_group("net_game")
	if ng == null:
		return Vector3.ZERO
	var p: Variant = ng.call("pvp_peer_position", pid)
	if p is Vector3:
		return p
	return Vector3.ZERO


func _host_hp() -> float:
	return float(_gm.call("get_hp", _host_id))


func _my_hp() -> float:
	return float(_gm.call("get_hp", _local_id))


## Client: swept report through `target` along z (endpoints 1.5 m away from it,
## so the old sphere-at-center test could never reach the target).
func _sweep_z(target: Vector3, radius: float, weapon: String, action_id: int) -> void:
	var from := target + Vector3(0.0, 1.0, -1.5)
	var to := target + Vector3(0.0, 1.0, 1.5)
	_gm.call("local_sweep_hit", from, to, radius, 60.0, weapon, action_id)


## Client: sweep line parallel to the wall plane (z = target.z - 0.8) that is
## within reach of the target capsule but behind the wall the host placed.
func _sweep_behind_wall(target: Vector3, radius: float, weapon: String, action_id: int) -> void:
	var from := target + Vector3(-1.5, 1.0, -0.8)
	var to := target + Vector3(1.5, 1.0, -0.8)
	_gm.call("local_sweep_hit", from, to, radius, 60.0, weapon, action_id)


## Client: hand-crafted swept report with a host-time echo that makes the host
## rewind its evaluation by REWIND_MAX (0.5 s). `gt` = last host match time we
## know minus 0.8 s -> host measures rtt >= 0.8 s -> rewind clamps to 0.5 s.
func _send_crafted(target: Vector3, radius: float, weapon: String) -> void:
	var a := int(_gm.call("next_action_id"))
	var from := target + Vector3(0.0, 1.0, -1.5)
	var to := target + Vector3(0.0, 1.0, 1.5)
	var gt: float = float(_gm.get("_match_time")) - 0.8
	_session.call("send_game", {
		"k": "hsw",
		"a": a,
		"f": [from.x, from.y, from.z],
		"t": [to.x, to.y, to.z],
		"r": radius,
		"d": 60.0,
		"w": weapon,
		"gt": gt,
		"ga": 0,
	})


func _add_wall(center: Vector3) -> void:
	var cs := root.get_tree().current_scene
	if cs == null:
		return
	var w := StaticBody3D.new()
	w.name = "ProbeWall"
	w.collision_layer = 1
	w.collision_mask = 0
	var shape_node := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.4, 3.0, 0.12)
	shape_node.shape = box
	w.add_child(shape_node)
	cs.add_child(w)
	w.global_position = Vector3(center.x, center.y + 1.0, center.z - 0.5)
	_wall = w


func _remove_wall() -> void:
	if _wall != null and is_instance_valid(_wall):
		_wall.queue_free()
	_wall = null


func _wait_peer_stable(pid: int, eps: float, timeout_ms: int) -> Vector3:
	var start := Time.get_ticks_msec()
	var last := _peer_pos(pid)
	var stable := 0
	while Time.get_ticks_msec() - start < timeout_ms:
		await create_timer(0.05).timeout
		var p := _peer_pos(pid)
		if p.distance_to(last) < eps:
			stable += 1
			if stable >= 3:
				return p
		else:
			stable = 0
		last = p
	return last


func _pick_far_spawn(avoid_a: Vector3, avoid_b: Vector3) -> Vector3:
	var pts: Array = _gm.get_script().get_script_constant_map().get("SPAWN_POINTS", [])
	var best := avoid_a
	var best_d := 0.0
	for p in pts:
		var v: Vector3 = p
		var d: float = minf(v.distance_to(avoid_a), v.distance_to(avoid_b))
		if d > best_d:
			best_d = d
			best = v
	return best


func _host_main() -> void:
	await _wait_time(0.9)
	# --- Phase 1: client-driven tunnel / dedupe / legacy / new-action (t 0.9..1.7)
	# host-local sweep vs the client at t ~ 1.9 (endpoints 1.5 m away).
	await _wait_time(1.0)
	var cpos := _peer_pos(_client_id)
	_gm.call("local_sweep_hit", cpos + Vector3(0.0, 1.0, -1.5), cpos + Vector3(0.0, 1.0, 1.5), 0.3, 60.0, "yoga_beer", int(_gm.call("next_action_id")))
	# Client's swept actions landed at ~0.9 (tunnel hit 93), 1.1 (same action ->
	# deduped), 1.3 (new action -> 86), 1.5 (legacy hreq -> 79), 1.7 (old action ->
	# still deduped).
	_ok("tunnel_dedupe_legacy_hp_79", is_equal_approx(_host_hp(), 79.0), str(_host_hp()))
	# Wall for the occlusion phase: 0.5 m in front of the host's player, up from ~1.9
	# until ~2.75; the client blocked sweeps are at ~2.2 and ~2.5, the hit sweep at ~3.1.
	var H := _get_player().global_position
	_add_wall(H)
	await _wait_time(0.85)
	_remove_wall()
	await _wait_time(0.15)
	_ok("occlusion_blocked_hp_79", is_equal_approx(_host_hp(), 79.0), str(_host_hp()))
	await _wait_time(1.0)
	_ok("occlusion_cleared_hp_72", is_equal_approx(_host_hp(), 72.0), str(_host_hp()))

	# --- Phase 3: lag-comp rewind. Teleport the host player far away; the client
	# detects the move and sends crafted reports that the host must evaluate
	# against the rewound (pre-teleport) position while inside the window.
	var A := _get_player().global_position
	var cpos2 := _peer_pos(_client_id)
	var B := _pick_far_spawn(A, cpos2)
	_ok("teleport_away", B.distance_to(A) > 3.0, "A=%s B=%s" % [str(A), str(B)])
	_get_player().global_position = B
	var hit2 := await _wait_until(func() -> bool: return _host_hp() <= 58.0, 3500)
	_ok("rewind_hits_old_pos", hit2 and is_equal_approx(_host_hp(), 58.0), str(_host_hp()))
	var hit4 := await _wait_until(func() -> bool: return _host_hp() <= 51.0, 3500)
	await _wait_time(0.35)
	_ok("hit_final_51", hit4 and is_equal_approx(_host_hp(), 51.0), str(_host_hp()))
	await _wait_time(0.3)


func _client_main() -> void:
	# G2 (task-17): a client's hit request (`hreq`) is only accepted within
	# HIT_REQUEST_MAX_DIST = 4.0 m (XZ) of the sender's host-authoritative
	# position. Stand next to the host first so the legacy hreq at H below is a
	# realistic in-range melee hit; the 20 Hz position report reaches the host
	# long before t ~ 1.5 (the host's own sweep at t ~ 1.9 follows the client).
	var host0 := _peer_pos(_host_id)
	var me := _get_player()
	if me != null:
		me.global_position = host0 + Vector3(1.0, 0.0, 0.0)
	await _wait_time(0.9)
	var H := _peer_pos(_host_id)
	var a1 := int(_gm.call("next_action_id"))
	_sweep_z(H, 0.3, "john_cross", a1)            # t ~ 0.9 tunnel hit -> 93
	await _wait_time(0.2)
	_sweep_z(H, 0.3, "john_cross", a1)            # t ~ 1.1 same action -> deduped
	await _wait_time(0.2)
	var a2 := int(_gm.call("next_action_id"))
	_sweep_z(H, 0.3, "john_cross", a2)            # t ~ 1.3 new action -> 86
	await _wait_time(0.2)
	_gm.call("local_attack_hit", H, 1.0, 60.0, "john_cross")  # t ~ 1.5 legacy hreq -> 79
	await _wait_time(0.2)
	_sweep_z(H, 0.3, "john_cross", a1)            # t ~ 1.7 old action still deduped
	# host-local sweep sent by the host at ~1.9 -> client should take 7 dmg once
	var hs := await _wait_until(func() -> bool: return _my_hp() <= 93.0, 2500)
	_ok("host_local_sweep_7dmg", hs and is_equal_approx(_my_hp(), 93.0), str(_my_hp()))
	# --- Phase 2: occlusion. Wall is up ~1.9..2.75 on the host clock.
	await _wait_time(0.2)
	var Hc := _peer_pos(_host_id)
	var a3 := int(_gm.call("next_action_id"))
	_sweep_behind_wall(Hc, 0.55, "john_cross", a3)  # t ~ 2.2 blocked
	await _wait_time(0.3)
	var a4 := int(_gm.call("next_action_id"))
	_sweep_behind_wall(Hc, 0.55, "john_cross", a4)  # t ~ 2.5 blocked
	await _wait_time(0.6)
	var a5 := int(_gm.call("next_action_id"))
	_sweep_behind_wall(Hc, 0.55, "john_cross", a5)  # t ~ 3.1 wall gone -> hit (72)
	# --- Phase 3: wait for the host teleport, then send the crafted reports.
	var moved := await _wait_until(func() -> bool: return _peer_pos(_host_id).distance_to(H) > 3.0, 4000)
	_ok("host_teleport_seen", moved, str(_peer_pos(_host_id)))
	if moved:
		var Bc := await _wait_peer_stable(_host_id, 0.12, 1500)
		_send_crafted(H, 0.3, "john_cross")          # old pos, inside window -> 65
		_send_crafted(H, 0.3, "john_cross")          # old pos, 2nd action -> 58
		await _wait_time(0.85)
		_send_crafted(H, 0.3, "john_cross")          # old pos, after window -> miss
		await _wait_time(0.3)
		_send_crafted(Bc, 0.3, "john_cross")         # new pos -> 51
		await _wait_time(0.9)
	_ok("client_done", true)


func _all_ready() -> bool:
	var room: Dictionary = _session.call("get_room")
	var players: Array = room.get("players", [])
	if players.size() < 2:
		return false
	for p in players:
		if p is Dictionary and not bool((p as Dictionary).get("ready", false)):
			return false
	return true


func _wait_file(path: String, timeout_ms: int) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		if FileAccess.file_exists(path) and FileAccess.open(path, FileAccess.READ).get_as_text().strip_edges() != "":
			return true
		await create_timer(0.05).timeout
	return false
