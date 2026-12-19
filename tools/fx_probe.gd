extends SceneTree
##
## Two-process probe for remote action / projectile mirroring (NetGame "fx"
## packets + RemotePlayer.play_action) and the match-end screen (PvpHud
## EndScreen). Start a local room server (ws://127.0.0.1:17777) then:
##
##   NOVAHA_SERVER=ws://127.0.0.1:17777 godot --headless --path . --script tools/fx_probe.gd -- --role=host --code=<file> --out=<json>
##   NOVAHA_SERVER=ws://127.0.0.1:17777 godot --headless --path . --script tools/fx_probe.gd -- --role=client --code=<file> --out=<json>
##
## Host plays Cyt, client plays John. Client throws + ults (host must receive
## the "act" + "cross" fx and play the remote throw / ult); host attacks (the
## client must play the remote Cyt clip). Host then kills the client in BR;
## both must see the real EndScreen with VICTORY / DEFEAT.
##

var _role := "host"
var _code_path := ""
var _out_path := ""

var _checks: Array = []
var _session: Node = null
var _gm: Node = null
var _player: Node3D = null
var _host_id := 0
var _client_id := 0
var _is_host := false
var _local_id := 0
var _peer_fx_seen: Array = []     # fx kinds seen from the other peer (host/client)
var _peer_actions: Array = []     # action names seen from the other peer
# 2026-12-19 D1 flake guard: the remote John rig keeps _throw_time only for
# THROW_TIME (0.62 s), and the host used to sample it ONCE after the "cross"
# fx (which arrives ~0.32 s after the throw started) -> only 0.30 s margin, a
# stalled frame read -1 and failed host_remote_throw_playing at random. Latch
# the value the moment the "act john_throw" fx is applied (signal handler
# right after NetGame's, plus a per-frame poll while waiting).
var _throw_seen := false
var _throw_value := -1.0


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
	print("[fx] ", JSON.stringify(out))
	if _out_path != "":
		var f := FileAccess.open(_out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(out))
			f.close()


func _wait_until(cond: Callable, timeout_ms: int) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		if cond.call():
			return true
		await process_frame
	return false


func _wait_time(sec: float) -> void:
	await create_timer(sec).timeout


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


func _scene() -> Node:
	return root.get_tree().current_scene


func _get_player() -> Node3D:
	if _player == null or not is_instance_valid(_player):
		var cs := _scene()
		if cs != null:
			_player = cs.get_node_or_null("Player") as Node3D
	return _player


func _get_ng() -> Node:
	return get_first_node_in_group("net_game")


func _fx_count() -> int:
	var ng := _get_ng()
	if ng == null:
		return 0
	var st: Dictionary = ng.call("desync_stats")
	return int(st.get("fx_received", 0))


func _peer_id() -> int:
	return _client_id if _is_host else _host_id


func _avatar(pid: int) -> Node3D:
	var ng := _get_ng()
	if ng == null:
		return null
	var av: Variant = ng.call("get_avatar", pid)
	if av is Node3D:
		return av as Node3D
	return null


func _peer_rig_prop(prop: String) -> Variant:
	var av := _avatar(_peer_id())
	if av == null:
		return null
	var rig: Variant = av.get("_rig")
	if rig != null and is_instance_valid(rig):
		return (rig as Object).get(prop)
	return null


func _latch_throw() -> void:
	if _throw_seen:
		return
	var v: Variant = _peer_rig_prop("_throw_time")
	if v != null and float(v) >= 0.0:
		_throw_seen = true
		_throw_value = float(v)


## Connected to NetSession.game_message (and rtc_message) at the start of
## _host_main, i.e. AFTER NetGame connected its own handler in _ready, so the
## fx has already been applied to the remote avatar when this runs. Latches
## the remote throw at the exact moment it starts instead of sampling later.
func _on_probe_message(from_id: int, data: Dictionary) -> void:
	if from_id != _peer_id():
		return
	if str(data.get("k", "")) != "fx" or str(data.get("f", "")) != "act":
		return
	var a: Variant = data.get("a", {})
	if a is Dictionary and str((a as Dictionary).get("n", "")) == "john_throw":
		_latch_throw()


func _peer_rig_node() -> Node3D:
	var av := _avatar(_peer_id())
	if av == null:
		return null
	var rig: Variant = av.get("_rig")
	if rig is Node3D:
		return rig as Node3D
	return null


func _has_cosmetic_projectile() -> bool:
	var cs := _scene()
	if cs == null:
		return false
	for n in cs.get_children():
		if n.has_method("launch") and bool(n.get("cosmetic") == true):
			return true
	return false


func _hud() -> CanvasLayer:
	var pl := _get_player()
	if pl == null:
		return null
	var h: Variant = pl.get("_pvp_hud")
	if h is CanvasLayer:
		return h as CanvasLayer
	return null


func _end_visible() -> bool:
	var h := _hud()
	if h == null:
		return false
	var er: Variant = h.get("_end_root")
	return er != null and is_instance_valid(er) and (er as Control).visible


func _end_title() -> String:
	var h := _hud()
	if h == null:
		return ""
	var t: Variant = h.get("_end_title")
	if t is Label:
		return (t as Label).text
	return ""


func _end_sub() -> String:
	var h := _hud()
	if h == null:
		return ""
	var t: Variant = h.get("_end_sub")
	if t is Label:
		return (t as Label).text
	return ""


func _end_rows_shown() -> int:
	var h := _hud()
	if h == null:
		return 0
	var rows: Variant = h.get("_end_rows")
	if not (rows is Array):
		return 0
	var c := 0
	for r in (rows as Array):
		# 2026-12-18: the HUD table is a grid now — each row is an Array of cell
		# Labels (scoreboard grid commit) instead of one Label per row. Accept
		# both shapes so the probe still counts visible rows.
		if r is Label:
			if (r as Label).visible:
				c += 1
		elif r is Array and (r as Array).size() > 0 and (r as Array)[0] is Label:
			if ((r as Array)[0] as Label).visible:
				c += 1
	return c


func _end_hint() -> String:
	# END hint / rows check are enough: title, sub and rows.
	return ""


func _peer_pos(pid: int) -> Vector3:
	var ng := _get_ng()
	if ng == null:
		return Vector3.ZERO
	var p: Variant = ng.call("pvp_peer_position", pid)
	if p is Vector3:
		return p
	return Vector3.ZERO


func _peer_cyt_action_left() -> float:
	var av := _avatar(_peer_id())
	if av == null:
		return 0.0
	return float(av.get("_action_left"))


func _run() -> void:
	_session = root.get_node("NetSession")
	_session.set("auto_enter_game", true)
	_is_host = _role == "host"

	if _is_host:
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
		_session.call("join_room", code, "Client", "john")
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
	_gm = get_first_node_in_group("game_mode")
	_local_id = int(_session.call("my_id"))
	var room: Dictionary = _session.call("get_room")
	_host_id = int(room.get("host", 0))
	for p in room.get("players", []):
		var pid := int((p as Dictionary).get("id", -1))
		if pid > 0 and pid != _local_id:
			_client_id = pid
	_ok("ids", _host_id > 0 and _client_id > 0, "host=%d client=%d" % [_host_id, _client_id])

	# Wait until the match is active.
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 12000):
		_ok("active", false)
		await _finish()
		return
	_ok("active", true)
	_ok("player_ready", _get_player() != null)
	_ok("net_game_ready", _get_ng() != null and bool(_get_ng().call("is_running")))

	if _is_host:
		await _host_main()
	else:
		await _client_main()
	_write_out()
	await create_timer(0.15).timeout
	quit(0)


func _finish() -> void:
	_write_out()
	await create_timer(0.1).timeout
	quit(0)


func _host_main() -> void:
	# D1: hook the message signal AFTER NetGame (already connected in its
	# _ready) so the latch runs right after _apply_fx -> play_action started
	# the remote throw.
	if _session != null:
		if not _session.is_connected("game_message", _on_probe_message):
			_session.connect("game_message", _on_probe_message)
		if not _session.is_connected("rtc_message", _on_probe_message):
			_session.connect("rtc_message", _on_probe_message)
	# 1) Client (John) throws a cross: expect "act john_throw" then "cross".
	# Poll + latch every frame; the latch is what host_remote_throw_playing
	# checks (a one-shot sample after the cross could miss the 0.62 s window).
	var got_act := await _wait_until(func() -> bool:
		_latch_throw()
		return _fx_count() >= 1, 4000)
	_ok("host_got_act", got_act, "fx=%d" % _fx_count())
	var got_cross := await _wait_until(func() -> bool:
		_latch_throw()
		return _fx_count() >= 2, 3000)
	_ok("host_got_cross", got_cross, "fx=%d" % _fx_count())
	_ok("host_remote_avatar", _avatar(_client_id) != null)
	if not _throw_seen:
		# Fallback: keep watching the throw window for a while in case the
		# signal handler ran before the fx was applied.
		await _wait_until(func() -> bool:
			_latch_throw()
			return _throw_seen, 700)
	_ok("host_remote_throw_playing", _throw_seen,
		"latched throw_time=%.3f (live now=%s)" % [_throw_value, str(_peer_rig_prop("_throw_time"))])
	_ok("host_cosmetic_projectile", _has_cosmetic_projectile())
	# 2) Client (John) ults: expect "act john_ult" -> remote rig in_ult.
	var got_ult := await _wait_until(func() -> bool: return _fx_count() >= 3, 4000)
	_ok("host_got_ult_act", got_ult, "fx=%d" % _fx_count())
	_ok("host_remote_ult_on", bool(_peer_rig_prop("in_ult")), str(_peer_rig_prop("in_ult")))
	# 3) Host (Cyt) attacks: broadcasts its own generated clip; check the local
	# clip actually started (act path is symmetric).
	await _wait_time(0.25)
	_get_player().call("play_attack")
	await _wait_time(0.2)
	_ok("host_cyt_clip_started", str(_get_player().get("_action_clip")) != "", str(_get_player().get("_action_clip")))
	# 4) Kill the client -> BR ends -> EndScreen on host must be VICTORY.
	# 2026-12-18 PvP table: fulk_slam is only 12, so kill with a burst of
	# distinct weapons (40 + 22 + 20 + 17 + 12 = 111 >= 100 HP).
	await _wait_time(0.7)
	var center := _peer_pos(_client_id)
	for w in ["fulk_ult_slam", "police_car", "boatship_comb_spin", "paksum_envelope", "fulk_slam"]:
		_gm.call("local_attack_hit", center, 2.2, 120.0, w)
	var ended := await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "ended", 5000)
	_ok("host_match_ended", ended, str(_gm.call("get_state")))
	var shown := await _wait_until(func() -> bool: return _end_visible(), 3000)
	_ok("host_end_visible", shown)
	_ok("host_end_title_victory", _end_title() == "VICTORY", _end_title())
	_ok("host_end_sub_has_winner", _end_sub().contains("WINNER: Host"), _end_sub())
	_ok("host_end_rows", _end_rows_shown() == 2, str(_end_rows_shown()))


func _client_main() -> void:
	# 1) John throws: local action + broadcast ("act john_throw", then "cross").
	await _wait_time(0.2)
	_get_player().call("play_attack")
	await _wait_time(0.15)
	var john: Variant = _get_player().get("_john")
	_ok("client_john_throw_started", john != null and bool((john as Object).call("is_throwing")))
	# 2) John ults right after the throw (this only depends on the throw, so
	# the host's ult-act check is not blocked by its own attack timing).
	await _wait_time(0.75)
	_get_player().call("play_ult")
	await _wait_time(0.3)
	var john2: Variant = _get_player().get("_john")
	_ok("client_john_ult_on", john2 != null and bool((john2 as Object).get("in_ult")))
	# 3) Host (Cyt) attacks next: the client must receive "act cyt_clip" and
	# play the clip on the remote Host avatar.
	var got_host_act := await _wait_until(func() -> bool: return _fx_count() >= 1, 8000)
	_ok("client_got_host_act", got_host_act, "fx=%d" % _fx_count())
	_ok("client_remote_cyt_clip", _peer_cyt_action_left() > 0.0, str(_peer_cyt_action_left()))
	# 4) Host kills the client -> EndScreen must be DEFEAT.
	var ended := await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "ended", 9000)
	_ok("client_match_ended", ended, str(_gm.call("get_state")))
	var shown := await _wait_until(func() -> bool: return _end_visible(), 3000)
	_ok("client_end_visible", shown)
	_ok("client_end_title_defeat", _end_title() == "DEFEAT", _end_title())
	_ok("client_end_sub_has_winner", _end_sub().contains("WINNER: Host"), _end_sub())
	_ok("client_end_rows", _end_rows_shown() == 2, str(_end_rows_shown()))
