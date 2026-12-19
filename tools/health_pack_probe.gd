extends SceneTree
##
## Two-process health-pack probe for scripts/net/game_mode.gd (task-24).
## Start a local room server (scenes/net/room_server.tscn -- --port=<p>), then
## run two headless Godot processes with NOVAHA_SERVER=ws://127.0.0.1:<p>:
##
##   godot --headless --path . --script tools/health_pack_probe.gd -- --role=host --mode=<br|brawl> --code=<file> --out=<json>
##   godot --headless --path . --script tools/health_pack_probe.gd -- --role=client --mode=<br|brawl> --code=<file> --out=<json>
##
## Modes: br, brawl.
## Checks (run on both peers):
##   - Pack nodes exist (6) and are hidden during the countdown for both peers.
##   - All 6 packs are visible once the match is active (host AND client, in
##     both br and brawl).
##   - Host picks a pack (HP 60 -> 90 = +30 heal) and the client observes it
##     (pack hidden + host HP 90); the client picks a different pack in
##     parallel (HP 60 -> 90) and the host observes it.
##   - Both packs respawn after ~20 s and are visible again on both peers.
##

const PACK_TOTAL := 6
const HEAL_FROM := 60.0
const HEAL_TO := 90.0
## Parked spot after the pickup: zone centre (-3.35, 10.7) is inside the ring
## for the whole probe and not within PACK_PICK_RADIUS of any pack.
const PARK_POS := Vector3(-3.35, 0.9, 10.7)

var _role := "host"
var _mode := "br"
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
var _peer_id := 0
var _my_pack := 0
var _peer_pack := 0
var _pickup_events := 0


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--role="):
			_role = s.substr(7)
		elif s.begins_with("--mode="):
			_mode = s.substr(7)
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
	var out := {"role": _role, "mode": _mode, "ok": all_ok, "checks": _checks}
	print("[health-pack] ", JSON.stringify(out))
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


func _wait_file(path: String, timeout_ms: int) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		if FileAccess.file_exists(path) and FileAccess.open(path, FileAccess.READ).get_as_text().strip_edges() != "":
			return true
		await create_timer(0.05).timeout
	return false


func _all_ready() -> bool:
	var room: Dictionary = _session.call("get_room")
	var players: Array = room.get("players", [])
	if players.size() < 2:
		return false
	for p in players:
		if p is Dictionary and not bool((p as Dictionary).get("ready", false)):
			return false
	return true


# ---------------------------------------------------------------- helpers

func _get_player() -> Node3D:
	if _player == null or not is_instance_valid(_player):
		var cs := root.get_tree().current_scene
		if cs != null:
			_player = cs.get_node_or_null("Player") as Node3D
	return _player


func _packs() -> Array:
	return _gm.get("_pack_nodes") if _gm != null else []


func _pack_active() -> Array:
	return _gm.get("_pack_active") if _gm != null else []


func _pack_visible(i: int) -> bool:
	var ns := _packs()
	if i < 0 or i >= ns.size():
		return false
	var n = ns[i]
	return n != null and is_instance_valid(n) and (n as Node3D).visible


func _visible_pack_count() -> int:
	var c := 0
	for n in _packs():
		if n != null and is_instance_valid(n) and (n as Node3D).visible:
			c += 1
	return c


func _pack_point(i: int) -> Vector3:
	var ns := _packs()
	if i >= 0 and i < ns.size() and ns[i] != null and is_instance_valid(ns[i]):
		return (ns[i] as Node3D).global_position
	return Vector3.ZERO


func _all_pack_flags_true() -> bool:
	var flags := _pack_active()
	if flags.size() != PACK_TOTAL:
		return false
	for a in flags:
		if not bool(a):
			return false
	return true


func _hp(pid: int) -> float:
	return float(_gm.call("get_hp", pid))


func _run() -> void:
	_session = root.get_node("NetSession")
	_session.set("auto_enter_game", true)
	_is_host = _role == "host"

	if _is_host:
		_session.call("set_mode", "brawl" if _mode == "brawl" else "br")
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

	if not await _wait_until(func() -> bool: return get_first_node_in_group("game_mode") != null, 20000):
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
	_peer_id = _client_id if _is_host else _host_id
	_my_pack = 0 if _is_host else 2
	_peer_pack = 2 if _is_host else 0
	var want_mode := "brawl" if _mode == "brawl" else "br"
	_gm.connect("pickup_changed", func(_active: Array) -> void: _pickup_events += 1)
	_ok("mode_" + _mode, str(_gm.call("get_mode")) == want_mode, str(_gm.call("get_mode")))
	_ok("pack_nodes_six", _packs().size() == PACK_TOTAL, "_pack_nodes=%d" % _packs().size())

	# ---- 1. Countdown: every pack node must be hidden on both peers ----
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "countdown", 10000):
		_ok("countdown", false, "state=%s" % str(_gm.call("get_state")))
		await _finish()
		return
	_ok("countdown", true)
	await _wait_time(0.25)
	_ok("countdown_packs_hidden", _visible_pack_count() == 0, "visible=%d/%d state=%s" % [_visible_pack_count(), _packs().size(), str(_gm.call("get_state"))])
	_ok("countdown_pack_flags_all_true", _all_pack_flags_true(), str(_pack_active()))

	# ---- 2. Active: all six packs visible on both peers (both modes) ----
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 20000):
		_ok("active_state", false, "state=%s" % str(_gm.call("get_state")))
		await _finish()
		return
	_ok("active_state", true)
	await _wait_time(0.35)
	var vis_names: Array = []
	for i in range(_packs().size()):
		if _pack_visible(i):
			vis_names.append((_packs()[i] as Node3D).name)
	_ok("active_packs_all_visible", _visible_pack_count() == PACK_TOTAL and _packs().size() == PACK_TOTAL, "visible=%d/%d %s" % [_visible_pack_count(), _packs().size(), str(vis_names)])
	_ok("active_pack_flags_all_true", _all_pack_flags_true(), str(_pack_active()))

	# ---- 3. Both peers drop to 60 HP so one pack each heals exactly +30 ----
	if _is_host:
		_gm.call("_set_hp", _local_id, HEAL_FROM)
		_gm.call("_set_hp", _client_id, HEAL_FROM)
	var hp_ready := await _wait_until(func() -> bool:
		return is_equal_approx(_hp(_local_id), HEAL_FROM) and is_equal_approx(_hp(_peer_id), HEAL_FROM), 4000)
	_ok("both_hp_60", hp_ready, "local=%.1f peer=%.1f" % [_hp(_local_id), _hp(_peer_id)])
	if _is_host and hp_ready:
		# Give the 60 HP state a few state ticks to reach the client before the
		# host picks its pack (otherwise the client may only ever see host=90).
		await _wait_time(0.45)
	else:
		await _wait_time(0.1)

	# ---- 4. Parallel pickups: host takes pack 0, client takes pack 2 ----
	var pl := _get_player()
	if pl != null and is_instance_valid(pl):
		pl.set_physics_process(false)
	var pp := _pack_point(_my_pack)
	var picked := false
	var pin_start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - pin_start < 4000:
		if pl != null and is_instance_valid(pl):
			pl.global_position = Vector3(pp.x, pp.y + 0.3, pp.z)
		if not bool(_pack_active()[_my_pack]):
			picked = true
			break
		await physics_frame
	var t_local_hide_ms := Time.get_ticks_msec()
	# Move off the pack point immediately so the 20 s respawn is not re-picked.
	if pl != null and is_instance_valid(pl):
		pl.global_position = PARK_POS
	_ok("local_pack_picked_up", picked, "pack=%d hp=%.1f flags=%s" % [_my_pack, _hp(_local_id), str(_pack_active())])
	# The client learns the heal from the next state tick (the "pk" broadcast
	# can arrive first), so wait for the HP value before asserting it.
	var local_hp_ok := await _wait_until(func() -> bool: return is_equal_approx(_hp(_local_id), HEAL_TO), 2500)
	_ok("local_pickup_hp_plus_30", local_hp_ok, "hp=%.2f (%.0f + 30)" % [_hp(_local_id), HEAL_FROM])
	await _wait_time(0.25)
	_ok("local_pickup_pack_hidden", not bool(_pack_active()[_my_pack]) and not _pack_visible(_my_pack), "flag=%s visible=%s" % [str(_pack_active()[_my_pack]), str(_pack_visible(_my_pack))])

	# Peer's pickup observed from this side: peer pack hidden + peer HP 90.
	var peer_seen := await _wait_until(func() -> bool:
		return not bool(_pack_active()[_peer_pack]) and not _pack_visible(_peer_pack) and is_equal_approx(_hp(_peer_id), HEAL_TO), 4000)
	var t_peer_seen_ms := Time.get_ticks_msec()
	_ok("peer_pickup_seen", peer_seen, "peer_pack=%d flag=%s visible=%s peer_hp=%.2f" % [_peer_pack, str(_pack_active()[_peer_pack]), str(_pack_visible(_peer_pack)), _hp(_peer_id)])
	# Host emits pickup_changed on its own pickups/respawns too (client parity).
	await _wait_until(func() -> bool: return _pickup_events >= 2, 1500)
	_ok("pickup_changed_signal", _pickup_events >= 2, "events=%d" % _pickup_events)

	# ---- 5. Respawn after ~20 s: both packs visible again on both peers ----
	var respawned := await _wait_until(func() -> bool:
		return bool(_pack_active()[_my_pack]) and _pack_visible(_my_pack) and bool(_pack_active()[_peer_pack]) and _pack_visible(_peer_pack), 24000)
	var dt_local := (Time.get_ticks_msec() - t_local_hide_ms) / 1000.0
	var dt_peer := (Time.get_ticks_msec() - t_peer_seen_ms) / 1000.0
	_ok("packs_respawned_visible", respawned, "local_pack=%d peer_pack=%d flags=%s vis_local=%s vis_peer=%s (%.2f s)" % [_my_pack, _peer_pack, str(_pack_active()), str(_pack_visible(_my_pack)), str(_pack_visible(_peer_pack)), dt_local])
	if _is_host:
		_ok("respawn_delay_about_20s", dt_local >= 18.5 and dt_local <= 22.5, "dt=%.2f s after host pickup" % dt_local)
		_ok("respawn_config", is_equal_approx(float(_gm.get("_pack_respawn_time")), 20.0) and is_equal_approx(float(_gm.get("_pack_heal")), 30.0), "respawn=%.1f heal=%.1f" % [float(_gm.get("_pack_respawn_time")), float(_gm.get("_pack_heal"))])
	else:
		_ok("respawn_visible_client", respawned and dt_peer <= 23.0, "dt_from_peer_seen=%.2f s" % dt_peer)

	_write_out()
	await create_timer(0.1).timeout
	quit(0)
