extends SceneTree
##
## Temporary two-process probe for the PvP UI / spawn / winner-camera work:
## - countdown HUD label visible, spawn points spread apart
## - local_hit_confirmed fires for the attacking host
## - HUD score panel visible at match end
## - the local winner's camera orbits after the match ends
##
##   NOVAHA_SERVER=ws://127.0.0.1:17777 godot --headless --path . --script tools/pvp2_probe.gd -- --role=host --code=<file> --out=<json>
##   NOVAHA_SERVER=ws://127.0.0.1:17777 godot --headless --path . --script tools/pvp2_probe.gd -- --role=client --code=<file> --out=<json>
##

var _role := "host"
var _code_path := ""
var _out_path := ""
var _checks: Array = []
var _session: Node = null
var _gm: Node = null
var _hit_confirmed := false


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
	var out := {"role": _role, "ok": all_ok, "checks": _checks}
	print("[pvp2] ", JSON.stringify(out))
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


func _wait_file(path: String, timeout_ms: int) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		if FileAccess.file_exists(path):
			var f := FileAccess.open(path, FileAccess.READ)
			if f != null and f.get_as_text().strip_edges() != "":
				return true
		await process_frame
	return false


func _get_player() -> Node3D:
	var cs := root.get_tree().current_scene
	if cs == null:
		return null
	return cs.get_node_or_null("Player") as Node3D


func _hud():
	var pl := _get_player()
	if pl == null:
		return null
	var h: Variant = pl.get("_pvp_hud")
	if h == null or not is_instance_valid(h):
		return null
	return h


func _cam_pos() -> Vector3:
	var pl := _get_player()
	if pl == null:
		return Vector3.ZERO
	var cam := pl.get_viewport().get_camera_3d()
	if cam == null:
		return Vector3.ZERO
	return cam.global_position


func _run() -> void:
	_session = root.get_node("NetSession")
	_session.set("auto_enter_game", true)
	var is_host := _role == "host"
	if is_host:
		_session.call("set_mode", "br")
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
		if not await _wait_until(func() -> bool:
			var room: Dictionary = _session.call("get_room")
			var ps: Array = room.get("players", [])
			if ps.size() < 2:
				return false
			for p in ps:
				if not bool(p.get("ready", false)):
					return false
			return true, 15000):
			_ok("all_ready", false)
			await _finish()
			return
		_session.call("request_start")
	else:
		if not await _wait_file(_code_path, 15000):
			_ok("code_file", false)
			await _finish()
			return
		var code2 := FileAccess.open(_code_path, FileAccess.READ).get_as_text().strip_edges()
		_session.call("join_room", code2, "Client", "yoga")
		if not await _wait_until(func() -> bool: return bool(_session.call("is_in_room")), 15000):
			_ok("client_joined", false)
			await _finish()
			return
		_session.call("set_ready", true)

	if not await _wait_until(func() -> bool:
		return get_first_node_in_group("game_mode") != null, 20000):
		_ok("game_mode_node", false)
		await _finish()
		return
	_gm = get_first_node_in_group("game_mode")
	_gm.connect("local_hit_confirmed", func(victim: int, dmg: float, weapon: String, killed: bool) -> void:
		_hit_confirmed = true)

	if not await _wait_until(func() -> bool:
		var st := str(_gm.call("get_state"))
		return st == "countdown" or st == "active", 12000):
		_ok("countdown_state", false)
		await _finish()
		return

	# --- spawn spread + countdown HUD -----------------------------------
	# Wait for the countdown spawn placement (the client re-pins on ticks if a
	# late legacy spawn offset pulled it back).
	await _wait_until(func() -> bool:
		var p := _get_player()
		return p != null and p.global_position.distance_to(Vector3(0, 1.2, 30)) > 3.0, 1500)
	await create_timer(0.05).timeout
	var pl := _get_player()
	var my_pos: Vector3 = pl.global_position if pl != null else Vector3.ZERO
	_ok("player_exists", pl != null, str(my_pos))
	var hud = _hud()
	_ok("pvp_hud_exists", hud != null)
	if hud != null and str(_gm.call("get_state")) == "countdown":
		var lbl: Variant = hud.get("_countdown_lbl")
		_ok("countdown_label_visible", lbl != null and (lbl as Label).visible, str((lbl as Label).text if lbl != null else "no"))
		_ok("countdown_label_number", lbl != null and (lbl as Label).text != "", str((lbl as Label).text if lbl != null else ""))

	# Spawn pack spread: our position must be one of the GameMode spawn points,
	# and (checked on host) both players' countdown spawns must be far apart.
	if is_host:
		var sp: Variant = _gm.get("_spawn_pack")
		var far := 0.0
		if sp is Array and (sp as Array).size() >= 2:
			var a: Array = (sp as Array)[0]
			var b: Array = (sp as Array)[1]
			far = Vector3(float(a[1]), float(a[2]), float(a[3])).distance_to(Vector3(float(b[1]), float(b[2]), float(b[3])))
		_ok("spawn_points_distinct", far > 5.0, "dist=%.1f" % far)
		_ok("spawn_pack_applied_to_host", str(_gm.call("get_state")) == "countdown" and pl != null and pl.global_position.distance_to(Vector3(0, 1.2, 30)) > 3.0, str(my_pos))
	else:
		var dbg := "st=%s sd=%s sp=%s lid=%s pos=%s" % [
			str(_gm.call("get_state")),
			str(_gm.get("_spawn_done")),
			str(_gm.get("_spawn_pack")),
			str(int(_session.call("my_id"))),
			str(my_pos),
		]
		_ok("spawn_pack_applied_to_client", pl != null and pl.global_position.distance_to(Vector3(0, 1.2, 30)) > 3.0, dbg)

	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 12000):
		_ok("active", false)
		await _finish()
		return
	_ok("active", true)

	if is_host:
		var local_id := int(_session.call("my_id"))
		var target := 0
		for p in _session.call("get_room").get("players", []):
			var pid := int(p.get("id", -1))
			if pid > 0 and pid != local_id:
				target = pid
		var ng: Node = get_first_node_in_group("net_game")
		var tpos: Vector3 = Vector3.ZERO
		if ng != null:
			var r: Variant = ng.call("pvp_peer_position", target)
			if r is Vector3:
				tpos = r
		_ok("target_pos_known", tpos.length() > 1.0, str(tpos))
		await create_timer(0.2).timeout
		tpos = ng.call("pvp_peer_position", target) if ng != null else tpos
		_gm.call("local_attack_hit", tpos, 1.5, 60.0, "john_cross")
		await create_timer(0.35).timeout
		_ok("local_hit_confirmed_fired", _hit_confirmed)
		_ok("hit_deals_5", is_equal_approx(float(_gm.call("get_hp", target)), 95.0), str(_gm.call("get_hp", target)))
		# Kill the target and check the end state / winner camera / score panel.
		await create_timer(0.5).timeout
		tpos = ng.call("pvp_peer_position", target) if ng != null else tpos
		_gm.call("local_attack_hit", tpos, 2.0, 100.0, "fulk_slam")
		if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "ended", 6000):
			_ok("ended", false)
		else:
			_ok("ended", true)
		await create_timer(0.25).timeout
		var hud2 = _hud()
		var end_ok: bool = hud2 != null and bool(hud2.get("_end_root").visible) and str((hud2.get("_end_title") as Label).text) == "VICTORY"
		_ok("end_screen_victory", end_ok)
		var c0 := _cam_pos()
		await create_timer(0.7).timeout
		var c1 := _cam_pos()
		_ok("winner_camera_orbits", c0.distance_to(c1) > 0.25, "moved=%.2f" % c0.distance_to(c1))
		# Rematch: host restarts the round, the barrier waits for every player's
		# scene-ready signal, then a fresh countdown runs and stats reset.
		var mid0 := int(_gm.get("_match_id"))
		var rem_ok: bool = bool(_gm.call("host_rematch"))
		_ok("rematch_accepted", rem_ok)
		var restarted := await _wait_until(func() -> bool:
			var st := str(_gm.call("get_state"))
			return int(_gm.get("_match_id")) == mid0 + 1 and (st == "countdown" or st == "active"), 4000)
		_ok("rematch_restarts", restarted, "mid=%d -> %d st=%s" % [mid0, int(_gm.get("_match_id")), str(_gm.call("get_state"))])
		var active2 := await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 9000)
		_ok("rematch_active", active2 and is_equal_approx(float(_gm.call("get_hp", local_id)), 100.0) and is_equal_approx(float(_gm.call("get_hp", target)), 100.0), "st=%s hp0=%.0f hp1=%.0f" % [str(_gm.call("get_state")), float(_gm.call("get_hp", local_id)), float(_gm.call("get_hp", target))])
	else:
		var mid0_c := int(_gm.get("_match_id"))
		# Just wait for match end on client.
		if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "ended", 12000):
			_ok("client_ended", false)
		else:
			_ok("client_ended", true)
		await create_timer(0.3).timeout
		var hudc = _hud()
		var end_ok_c: bool = hudc != null and bool(hudc.get("_end_root").visible)
		_ok("client_end_screen_visible", end_ok_c)
		var title := str((hudc.get("_end_title") as Label).text) if hudc != null else ""
		_ok("client_end_title_defeat", title == "DEFEAT", title)
		var cc0 := _cam_pos()
		await create_timer(0.6).timeout
		var cc1 := _cam_pos()
		_ok("client_spectate_camera_orbits", cc0.distance_to(cc1) > 0.25, "moved=%.2f" % cc0.distance_to(cc1))
		var c_restarted := await _wait_until(func() -> bool:
			var st := str(_gm.call("get_state"))
			return int(_gm.get("_match_id")) == mid0_c + 1 and (st == "countdown" or st == "active"), 9000)
		_ok("client_sees_rematch_countdown", c_restarted, "mid=%d -> %d st=%s" % [mid0_c, int(_gm.get("_match_id")), str(_gm.call("get_state"))])
		var c_active := await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 9000)
		_ok("client_sees_rematch_active", c_active, str(_gm.call("get_state")))

	await _finish()
