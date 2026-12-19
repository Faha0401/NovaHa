extends SceneTree
##
## Two-process PvP probe for scripts/net/game_mode.gd. Start a local room server
## (ws://127.0.0.1:17777) then run two headless Godot processes:
##
##   NOVAHA_SERVER=ws://127.0.0.1:17777 godot --headless --path . --script tools/pvp_probe.gd -- --role=host --mode=br --code=<file> --out=<json>
##   NOVAHA_SERVER=ws://127.0.0.1:17777 godot --headless --path . --script tools/pvp_probe.gd -- --role=client --mode=br --code=<file> --out=<json>
##
## Modes: br (normal attack 7 dmg, PvP specials verify their table values and
## kill -> ends BR match), brawl (kill -> 3 s respawn, shield blocks an attack
## and consumes a cross), brzone (host leaves the zone after the 15 s grace and
## takes zone damage). The host also checks the exact PVP_DAMAGE table.
##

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
var _ended_result: Dictionary = {}
var _dead_seen := false
var _respawn_seen := false
var _kill_seen := 0
var _zone_sig := 0
var _hp_sig := 0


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
	print("[pvp] ", JSON.stringify(out))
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

	# Wait for the host's countdown and check the local lock.
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "countdown" or str(_gm.call("get_state")) == "active", 10000):
		_ok("countdown", false)
		await _finish()
		return
	_ok("countdown", true)
	_ok("locked_during_countdown", bool(_player_locked()), str(_player_locked()))

	# Wait until active.
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 10000):
		_ok("active", false)
		await _finish()
		return
	_ok("active", true)
	_ok("unlocked_when_active", not bool(_player_locked()), str(_player_locked()))
	_gm.connect("match_ended", func(res: Dictionary) -> void: _ended_result = res.duplicate(true))
	_gm.connect("local_dead_changed", func(dead: bool) -> void:
		if dead:
			_dead_seen = true)

	if _is_host:
		await _host_main()
	else:
		await _client_main()
	_write_out()
	await create_timer(0.1).timeout
	quit(0)


func _player_locked() -> bool:
	var cs := root.get_tree().current_scene
	if cs == null:
		return false
	var pl := cs.get_node_or_null("Player")
	if pl == null:
		return false
	return bool(pl.get("_pvp_locked"))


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


## Exact PvP damage table (2026-12-18 values) and the piercing list; Kaho's
## robot dash must be gone from both (the dash deals no damage at all).
func _check_pvp_table() -> void:
	var consts: Dictionary = _gm.get_script().get_script_constant_map()
	var table: Dictionary = consts.get("PVP_DAMAGE", {})
	var expected := {
		"john_cross": 7.0, "yoga_beer": 7.0, "boatship_comb": 7.0,
		"boatship_comb_spin": 20.0, "fulk_punch": 7.0, "fulk_slam": 12.0,
		"fulk_ult_slam": 40.0, "kaho_laser": 7.0, "kaho_robot_boom": 25.0,
		"paksum_envelope": 17.0, "cyt_slam": 7.0, "police_car": 22.0,
	}
	var ok := table.size() == expected.size()
	var bad := ""
	for w in expected:
		if not table.has(w) or not is_equal_approx(float(table[w]), float(expected[w])):
			ok = false
			bad += "%s=%s " % [str(w), str(table.get(w))]
	for w in table:
		if not expected.has(w):
			ok = false
			bad += "unexpected:%s " % str(w)
	_ok("pvp_damage_table_exact", ok, bad)
	_ok("pvp_robot_dash_removed", not table.has("kaho_robot_dash"))
	var piercing: Array = consts.get("PIERCING_WEAPONS", [])
	_ok("piercing_list_ok", piercing.has("kaho_laser") and piercing.has("kaho_robot_boom") and piercing.has("police_car") and not piercing.has("kaho_robot_dash"), str(piercing))


func _host_main() -> void:
	_check_pvp_table()
	var target := _client_id
	if _mode == "brzone":
		await _host_zone()
		return
	# 1) normal attack = 7 damage
	await _wait_time(0.35)
	var center := _peer_pos(target)
	_gm.call("local_attack_hit", center, 1.5, 60.0, "john_cross")
	await _wait_time(0.45)
	_ok("normal_attack_7dmg_host", is_equal_approx(float(_gm.call("get_hp", target)), 93.0), str(_gm.call("get_hp", target)))
	# 2) special (Fulk Q ground slam) = 15 damage (balance.json pvp.damage)
	center = _peer_pos(target)
	_gm.call("local_attack_hit", center, 2.0, 100.0, "fulk_slam")
	await _wait_time(0.3)
	_ok("fulk_slam_12dmg_host", is_equal_approx(float(_gm.call("get_hp", target)), 78.0), str(_gm.call("get_hp", target)))
	# 3) finish the target with the other PvP specials: Fulk R ult 33, police
	# car 30, Boatship ult spin 30 -> 78 - 33 - 30 - 30 < 0 (kill).
	center = _peer_pos(target)
	_gm.call("local_attack_hit", center, 2.0, 100.0, "fulk_ult_slam")
	await _wait_time(0.25)
	_ok("fulk_ult_slam_40dmg_host", is_equal_approx(float(_gm.call("get_hp", target)), 45.0), str(_gm.call("get_hp", target)))
	center = _peer_pos(target)
	_gm.call("local_attack_hit", center, 2.0, 100.0, "police_car")
	await _wait_time(0.25)
	_ok("police_car_22dmg_host", is_equal_approx(float(_gm.call("get_hp", target)), 15.0), str(_gm.call("get_hp", target)))
	center = _peer_pos(target)
	_gm.call("local_attack_hit", center, 2.0, 100.0, "boatship_comb_spin")
	await _wait_time(0.4)
	if _mode == "brawl":
		_ok("killed_not_alive", not bool(_gm.call("is_alive", target)))
		_ok("kills_count_1", int(_gm.call("get_kills", _host_id)) == 1, str(_gm.call("get_kills", _host_id)))
		# wait respawn (~3 s)
		var rt := await _wait_until(func() -> bool: return bool(_gm.call("is_alive", target)), 5000)
		_ok("brawl_respawned", rt)
		_ok("respawn_hp_100", is_equal_approx(float(_gm.call("get_hp", target)), 100.0), str(_gm.call("get_hp", target)))
		_ok("respawn_protected", float(_gm.call("get_protection_left", target)) > 0.0, str(_gm.call("get_protection_left", target)))
		await _wait_time(0.3)
		_gm.call("local_shield_started", 5.0, 5)
		_ok("shield_armed", float(_gm.get("_shield_left").get(_host_id, 0.0)) == 5.0)
		# G2 (task-17): the client first fires a hit request at the host from
		# its far respawn point (rejected: beyond 4 m of the sender), then walks
		# up and attacks in range (consumes one cross).
		await _wait_time(0.6)
		_ok("far_hreq_denied_shield_5", float(_gm.get("_shield_left").get(_host_id, 0.0)) == 5.0 and is_equal_approx(float(_gm.call("get_hp", _host_id)), 100.0), "shield=%s hp=%s" % [str(_gm.get("_shield_left").get(_host_id, 0.0)), str(_gm.call("get_hp", _host_id))])
		await _wait_time(0.8)
		_ok("shield_blocked_damage", is_equal_approx(float(_gm.call("get_hp", _host_id)), 100.0), str(_gm.call("get_hp", _host_id)))
		_ok("shield_consumed_one", float(_gm.get("_shield_left").get(_host_id, 0.0)) == 4.0, str(_gm.get("_shield_left").get(_host_id, 0.0)))
	else:
		_ok("br_killed", not bool(_gm.call("is_alive", target)))
		await _wait_time(0.5)
		_ok("match_ended", str(_gm.call("get_state")) == "ended", str(_gm.call("get_state")))
		var res: Dictionary = _gm.call("get_result")
		var winner: Dictionary = res.get("winner", {})
		_ok("br_winner_is_host", int(winner.get("id", 0)) == _host_id, str(winner))


func _host_zone() -> void:
	var me := _get_player()
	_ok("player_found", me != null)
	if me == null:
		return
	await _wait_time(0.3)
	var before: float = float(_gm.call("get_hp", _host_id))
	me.global_position = Vector3(0.0, 1.0, 80.0)
	await _wait_time(17.0)
	var after: float = float(_gm.call("get_hp", _host_id))
	_ok("zone_damaged_host", after < before, "%f -> %f" % [before, after])
	_ok("zone_radius_shrinking", float(_gm.call("get_zone_radius")) < 35.9 or float(_gm.call("get_zone_shrink_left")) < 10.0, "r=%f left=%f" % [float(_gm.call("get_zone_radius")), float(_gm.call("get_zone_shrink_left"))])


func _client_main() -> void:
	if _mode == "brzone":
		await _wait_time(16.6)
		if not is_instance_valid(_gm):
			_ok("zone_damaged_seen_client", false, "game_mode freed")
			return
		var hp: float = float(_gm.call("get_hp", _host_id))
		_ok("zone_damaged_seen_client", hp < 100.0, str(hp))
		return
	await _wait_time(0.62)
	_ok("normal_attack_7dmg_client", is_equal_approx(float(_gm.call("get_hp", _local_id)), 93.0), str(_gm.call("get_hp", _local_id)))
	if _mode == "brawl":
		var dt := await _wait_until(func() -> bool: return not bool(_gm.call("is_alive", _local_id)), 3000)
		_ok("client_dead_seen", dt and _dead_seen, str(_dead_seen))
		var rt := await _wait_until(func() -> bool: return bool(_gm.call("is_alive", _local_id)), 5000)
		_ok("client_respawn_seen", rt)
		await _wait_time(0.75)
		# G2 (task-17): a hit request is only accepted within 4.0 m (XZ) of the
		# sender's reported position. First fire at the shielded host from the
		# far respawn point -> rejected, shield stays at 5 and HP at 100.
		var hpos := _peer_pos(_host_id)
		_gm.call("local_attack_hit", hpos, 2.0, 60.0, "john_cross")
		await _wait_time(0.35)
		_ok("client_far_hreq_denied_shield_5", float(_gm.get("_shield_left").get(_host_id, 0.0)) == 5.0, str(_gm.get("_shield_left").get(_host_id, 0.0)))
		# Now step next to the host (position report every 1/20 s), then attack
		# with a normal in-range cross throw -> the shield consumes one cross.
		var me := _get_player()
		if me != null:
			me.global_position = hpos + Vector3(1.2, 0.0, 0.0)
		await _wait_time(0.3)
		_gm.call("local_attack_hit", hpos, 2.0, 60.0, "john_cross")
		await _wait_time(0.6)
		_ok("host_hp_unchanged_by_shield", is_equal_approx(float(_gm.call("get_hp", _host_id)), 100.0), str(_gm.call("get_hp", _host_id)))
		var sl: Dictionary = _gm.get("_shield_left")
		_ok("client_sees_shield_4", float(sl.get(_host_id, 0.0)) == 4.0, str(sl.get(_host_id, 0.0)))
	else:
		var dt := await _wait_until(func() -> bool: return not bool(_gm.call("is_alive", _local_id)), 3500)
		_ok("client_dead_seen", dt and _dead_seen, str(_dead_seen))
		var et := await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "ended", 4000)
		_ok("client_match_end_seen", et, str(_gm.call("get_state")))
		_ok("client_dead_when_ended", bool(_gm.call("is_local_dead")))
		var winner: Dictionary = _ended_result.get("winner", {})
		_ok("client_winner_is_host", int(winner.get("id", 0)) == _host_id, str(_ended_result))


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
