extends SceneTree
##
## PvP lifecycle probe for scripts/net/game_mode.gd (backlog §5 leftovers).
## Start a local room server, then run two headless Godot processes:
##
##   NOVAHA_SERVER=ws://127.0.0.1:<port> godot --headless --path . --script tools/lifecycle_probe.gd -- --role=host --mode=<mode> --code=<file> --out=<json>
##   NOVAHA_SERVER=ws://127.0.0.1:<port> godot --headless --path . --script tools/lifecycle_probe.gd -- --role=client --mode=<mode> --code=<file> --out=<json>
##
## Modes:
##   spawn    BR: loading barrier + spawn applied from the first visible frame
##            (host + client), no default-spawn flash, end screen/mouse/title.
##   sudden   BR: final zone hold -> 20 s sudden death closes the ring to 0,
##            the player outside takes zone damage, match ends with the
##            player that stayed in the ring. The zone steps are fast-forwarded
##            by driving _zone_step_t (production code does every transition);
##            sudden death itself runs in real time with production constants.
##   leave    BR: the client hard-disconnects mid-round -> roster/stats/owned
##            entities are cleaned and the host wins because the roster dropped.
##   spectate Brawl with 3 processes: the host probe spawns a second client
##            (role=client2). Spectator re-pick when the spectated player dies,
##            host-local death + respawn unlock, graceful leave keeps brawl
##            running, time-limit end.
##

const TITLE_SCENE := "res://scenes/ui/title_screen.tscn"
const LOADING_SCENE := "res://scenes/ui/loading_screen.tscn"
const DEFAULT_SPAWN := Vector3(0.0, 1.2, 30.0)

var _role := "host"
var _mode := "spawn"
var _code_path := ""
var _out_path := ""

var _checks: Array = []
var _session: Node = null
var _gm: Node = null
var _host_id := 0
var _is_host := false
var _local_id := 0
var _client_id := 0
var _client2_id := 0
var _c2_first_target := 0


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
	print("[lifecycle] ", JSON.stringify(out))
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


func _all_ready(need: int) -> bool:
	var room: Dictionary = _session.call("get_room")
	var players: Array = room.get("players", [])
	if players.size() < need:
		return false
	for p in players:
		if p is Dictionary and not bool((p as Dictionary).get("ready", false)):
			return false
	return true


# ---------------------------------------------------------------- helpers

func _scene() -> Node:
	return root.get_tree().current_scene


func _get_player() -> Node3D:
	var cs := _scene()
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


func _player_locked() -> bool:
	var pl := _get_player()
	return pl != null and bool(pl.get("_pvp_locked"))


func _visual_visible() -> bool:
	var pl := _get_player()
	if pl == null:
		return false
	var v: Variant = pl.get("_visual")
	return v != null and is_instance_valid(v) and bool((v as Node3D).visible)


func _peer_pos(pid: int) -> Vector3:
	var ng: Node = get_first_node_in_group("net_game")
	if ng == null:
		return Vector3.ZERO
	var p: Variant = ng.call("pvp_peer_position", pid)
	if p is Vector3:
		return p
	return Vector3.ZERO


func _xz_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _pack_row(pack: Array, id: int) -> Vector3:
	for e in pack:
		if e is Array and (e as Array).size() >= 4 and int(e[0]) == id:
			return Vector3(float(e[1]), float(e[2]), float(e[3]))
	return Vector3.INF


func _end_title() -> String:
	var hud = _hud()
	if hud == null:
		return ""
	var t: Variant = hud.get("_end_title")
	if t == null or not is_instance_valid(t):
		return ""
	return str((t as Label).text)


func _end_screen_visible() -> bool:
	var hud = _hud()
	if hud == null:
		return false
	var r: Variant = hud.get("_end_root")
	return r != null and is_instance_valid(r) and bool((r as Control).visible)


func _zone_steps() -> Array:
	var scr: Script = _gm.get_script() if _gm != null else null
	if scr != null:
		var cm: Dictionary = scr.get_script_constant_map()
		if cm.has("ZONE_STEPS"):
			return cm["ZONE_STEPS"]
	return []


func _wait_title(timeout_ms: int) -> bool:
	return await _wait_until(func() -> bool:
		var cs := _scene()
		return cs != null and cs.scene_file_path == TITLE_SCENE, timeout_ms)


# ---------------------------------------------------------------- setup

func _run() -> void:
	_session = root.get_node("NetSession")
	_session.set("auto_enter_game", true)
	_is_host = _role == "host"
	var brawl := _mode == "spectate" or _mode == "spectate_c2"
	var need := 3 if brawl else 2

	if _is_host:
		_session.call("set_mode", "brawl" if brawl else "br")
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
		if _mode == "spectate":
			_spawn_client2()
		_session.call("set_ready", true)
		if not await _wait_until(func() -> bool: return _all_ready(need), 15000):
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
		var code2 := FileAccess.open(_code_path, FileAccess.READ).get_as_text().strip_edges()
		var pname := "Client" if _role == "client" else "Client2"
		_session.call("join_room", code2, pname, "yoga")
		if not await _wait_until(func() -> bool: return bool(_session.call("is_in_room")), 15000):
			_ok("client_joined", false)
			await _finish()
			return
		_ok("client_joined", true)
		_session.call("set_ready", true)

	if not await _wait_until(func() -> bool: return get_first_node_in_group("game_mode") != null, 20000):
		_ok("game_mode_node", false)
		await _finish()
		return
	_gm = get_first_node_in_group("game_mode")
	_local_id = int(_session.call("my_id"))
	_ok("game_mode_node", true)
	var room: Dictionary = _session.call("get_room")
	_host_id = int(room.get("host", 0))
	for p in room.get("players", []):
		var pid := int((p as Dictionary).get("id", -1))
		if pid > 0 and pid != _local_id:
			if _client_id == 0:
				_client_id = pid
			else:
				_client2_id = pid

	if _is_host:
		if _mode == "spawn":
			await _host_spawn()
		elif _mode == "sudden":
			await _host_sudden()
		elif _mode == "leave":
			await _host_leave()
		elif _mode == "spectate":
			await _host_spectate()
			await _collect_client2()
	elif _role == "client":
		if _mode == "spawn":
			await _client_spawn()
		elif _mode == "sudden":
			await _client_sudden()
		elif _mode == "leave":
			await _client_leave()
		elif _mode == "spectate":
			await _client1_spectate()
	else:
		await _client2_spectate()
	await _finish()


func _spawn_client2() -> void:
	var c2_out := _out_path.get_base_dir().path_join("client2.json")
	var args: PackedStringArray = [
		"--headless",
		"--path", ProjectSettings.globalize_path("res://"),
		"--script", ProjectSettings.globalize_path("res://tools/lifecycle_probe.gd"),
		"--",
		"--role=client2",
		"--mode=spectate",
		"--code=" + _code_path,
		"--out=" + c2_out,
	]
	var pid := OS.create_process(OS.get_executable_path(), args, false)
	_ok("client2_spawned", pid > 0, "pid=%d" % pid)


func _collect_client2() -> void:
	var c2_out := _out_path.get_base_dir().path_join("client2.json")
	var parsed: Variant = null
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 25000:
		if FileAccess.file_exists(c2_out):
			var f := FileAccess.open(c2_out, FileAccess.READ)
			if f != null:
				var p: Variant = JSON.parse_string(f.get_as_text())
				f.close()
				if p is Dictionary and (p as Dictionary).has("checks"):
					parsed = p
					break
		await create_timer(0.1).timeout
	if parsed == null:
		_ok("client2_result", false, "missing " + c2_out)
		return
	_ok("client2_result", true)
	for c in (parsed as Dictionary).get("checks", []):
		_checks.append({"n": "c2_" + str(c.get("n", "?")), "ok": bool(c.get("ok", false)), "d": str(c.get("d", ""))})


## Kill a full-HP player through the PvP damage table (2026-12-18: normal
## attacks 7, fulk_slam only 12, so one slam no longer kills 100 HP). Five
## distinct weapons -> 40 + 22 + 20 + 17 + 12 = 111 >= 100, and distinct weapon
## ids never share the host's per-(attacker, target, weapon) hit cooldown.
func _burst_kill(center: Vector3, radius: float = 2.0) -> void:
	for w in ["fulk_ult_slam", "police_car", "boatship_comb_spin", "paksum_envelope", "fulk_slam"]:
		_gm.call("local_attack_hit", center, radius, 100.0, w)


# ---------------------------------------------------------------- spawn (BR)

func _host_spawn() -> void:
	# First observable frame after GameMode._ready (the main scene is built by
	# the loading screen at process_frame; sample right away, no extra await:
	# that is what the host's first frame looked like).
	var pl := _get_player()
	var pack: Array = _gm.get("_spawn_pack")
	var my_row := _pack_row(pack, _local_id)
	var pos: Vector3 = pl.global_position if pl != null else Vector3.ZERO
	var st := str(_gm.call("get_state"))
	var ready0 := (_gm.get("_ready_peers") as Dictionary).has(_client_id)
	var waiting0 := bool(_gm.get("_waiting_for_loaders"))
	var left_at0 := float(_gm.call("get_state_left"))
	_ok("host_spawn_row_present", my_row != Vector3.INF, str(pack))
	_ok("host_first_frame_countdown", st == "countdown", st)
	# The client's `rdy` can race ahead of this sample (both clients load their
	# scenes concurrently): then the barrier is either still holding the clock
	# at 0 with the client already counted ready, or it was released and the
	# countdown clock is running (which is only allowed with the client ready).
	_ok("host_barrier_waiting_client", (not ready0 and waiting0 and left_at0 <= 0.0) or (ready0 and (waiting0 or (left_at0 > 0.0 and left_at0 <= 3.0))), "waiting=%s ready=%s left=%.2f" % [str(waiting0), str(_gm.get("_ready_peers")), left_at0])
	_ok("host_first_frame_at_assigned_spawn", my_row != Vector3.INF and _xz_dist(pos, my_row) < 0.05, "pos=%s spawn=%s" % [str(pos), str(my_row)])
	_ok("host_first_frame_not_default_spawn", _xz_dist(pos, DEFAULT_SPAWN) > 3.0, "pos=%s" % str(pos))
	_ok("host_first_frame_visible", _visual_visible(), "visible=%s" % str(_visual_visible()))
	_ok("host_first_frame_locked", bool(_player_locked()), str(_player_locked()))
	# Barrier: sample every frame until the countdown clock starts. The clock
	# must stay at 0 while the client has not reported rdy, and the countdown
	# is only allowed to start once the client's rdy is in _ready_peers.
	var barrier_held := true
	var clock_started := false
	var started_after_rdy := false
	var frames_waited := 0
	while frames_waited < 900:
		await process_frame
		frames_waited += 1
		if not is_instance_valid(_gm):
			break
		var left_now := float(_gm.call("get_state_left"))
		if left_now > 0.0:
			clock_started = true
			started_after_rdy = (_gm.get("_ready_peers") as Dictionary).has(_client_id)
			break
		if str(_gm.call("get_state")) != "countdown" or not bool(_gm.get("_waiting_for_loaders")):
			barrier_held = false
	_ok("host_barrier_holds_countdown", barrier_held and clock_started, "frames=%d held=%s started=%s" % [frames_waited, str(barrier_held), str(clock_started)])
	_ok("host_countdown_starts_after_rdy", clock_started and started_after_rdy, "rdy=%s" % str(_gm.get("_ready_peers")))
	if not clock_started:
		_ok("host_countdown_started", false)
		return
	var left0: float = float(_gm.call("get_state_left"))
	var t_cd := Time.get_ticks_msec()
	_ok("host_countdown_started", str(_gm.call("get_state")) == "countdown" and left0 > 2.5 and left0 <= 3.0, "left=%.2f" % left0)
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 4000):
		_ok("host_active", false)
		return
	var cd_s := float(Time.get_ticks_msec() - t_cd) / 1000.0
	_ok("host_active", true)
	_ok("host_countdown_runs_about_3s", absf(cd_s - left0) <= 0.4, "elapsed=%.2fs left0=%.2fs" % [cd_s, left0])
	_ok("host_unlocked_when_active", not bool(_player_locked()), str(_player_locked()))
	pl = _get_player()
	_ok("host_at_spawn_when_active", pl != null and my_row != Vector3.INF and _xz_dist(pl.global_position, my_row) < 0.6, "pos=%s spawn=%s" % [str(pl.global_position if pl != null else Vector3.ZERO), str(my_row)])
	var far := 0.0
	if pack.size() >= 2:
		var a: Array = pack[0]
		var b: Array = pack[1]
		far = Vector3(float(a[1]), float(a[2]), float(a[3])).distance_to(Vector3(float(b[1]), float(b[2]), float(b[3])))
	_ok("spawn_rows_distinct", far > 5.0, "dist=%.1f" % far)
	# End of match: kill the client -> BR ends, host wins.
	await _wait_time(0.8)
	var cpos := _peer_pos(_client_id)
	_ok("host_sees_client_position", cpos != Vector3.ZERO, str(cpos))
	_burst_kill(cpos, 2.0)
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "ended", 2500):
		_ok("host_match_ended", false, str(_gm.call("get_state")))
		return
	_ok("host_match_ended", true)
	var res: Dictionary = _gm.call("get_result")
	var winner: Dictionary = res.get("winner", {})
	_ok("host_winner_host", int(winner.get("id", 0)) == _host_id, str(winner))
	await _wait_time(0.35)
	_ok("host_end_screen_victory", _end_screen_visible() and _end_title() == "VICTORY", _end_title())
	_ok("host_mouse_visible_on_end", Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, str(Input.mouse_mode))
	_ok("host_locked_on_end", bool(_player_locked()), str(_player_locked()))
	_ok("host_visible_on_end", not bool(_get_player().get("_pvp_dead")) and _visual_visible())
	# RETURN TO TITLE (host): scene change, mouse visible, old Player freed.
	await _wait_time(0.8)
	_gm.call("leave_to_title")
	var to_title := await _wait_title(5000)
	_ok("host_title_after_leave", to_title, str(_scene().scene_file_path) if _scene() != null else "no scene")
	await _wait_time(0.25)
	_ok("host_mouse_visible_on_title", Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, str(Input.mouse_mode))
	_ok("host_game_mode_replaced", get_first_node_in_group("game_mode") == null or not bool(_gm.get("is_active")) if is_instance_valid(_gm) else true)


func _client_spawn() -> void:
	var pl := _get_player()
	_ok("client_player_exists", pl != null)
	# Frame 0: GameMode is ready. Either the host state has not landed yet (the
	# body is held hidden with the spawn pending), or the host's first countdown
	# tick already landed in this same process frame (the spawn row was applied
	# and the body is legitimately visible AT THE ASSIGNED SPAWN). The body must
	# never be visible at the default spawn.
	var vis0 := pl != null and bool(pl.get("_visual").visible)
	var pending0 := pl != null and bool(pl.get("_pvp_spawn_pending"))
	var st0 := str(_gm.call("get_state"))
	var done0 := bool(_gm.get("_spawn_done"))
	var tgt0: Vector3 = _gm.get("_client_spawn_target")
	var frame0_hidden := pl != null and not vis0 and pending0
	var frame0_spawn_applied := pl != null and done0 and tgt0 != Vector3.ZERO and vis0 and not pending0 and not bool(pl.get("_pvp_dead")) and _xz_dist(pl.global_position, tgt0) < 0.35
	_ok("client_frame0_hidden_pending_spawn", frame0_hidden or frame0_spawn_applied, "visible=%s pending=%s state=%s done=%s pos=%s target=%s" % [str(vis0), str(pending0), st0, str(done0), str(pl.global_position if pl != null else Vector3.ZERO), str(tgt0)])
	_ok("client_frame0_waiting_host_state", st0 == "idle" or (st0 == "countdown" and done0), st0)
	var frames := 0
	var visible_frames := 0
	var first_visible_seen := false
	var first_visible_at_spawn := false
	var ever_visible_at_default := false
	var worst_spawn_xz := 0.0
	var spawn_checked := false
	var spawn_placed_before_countdown := false
	var spawn_placed_in_countdown := false
	var assigned := Vector3.ZERO
	var pending_cleared_when_visible := true
	while frames < 4000:
		await process_frame
		if not is_instance_valid(_gm):
			break
		frames += 1
		pl = _get_player()
		if pl == null:
			break
		var st := str(_gm.call("get_state"))
		var done: bool = bool(_gm.get("_spawn_done"))
		var tgt: Vector3 = _gm.get("_client_spawn_target")
		if done and tgt != Vector3.ZERO:
			assigned = tgt
		if done and not spawn_checked:
			spawn_checked = true
			spawn_placed_before_countdown = st == "countdown" and float(_gm.call("get_state_left")) <= 0.0
			spawn_placed_in_countdown = st == "countdown"
		var vis: bool = bool((pl.get("_visual") as Node3D).visible)
		var pos: Vector3 = pl.global_position
		if done and assigned != Vector3.ZERO:
			if _xz_dist(pos, DEFAULT_SPAWN) < 0.5 or _xz_dist(pos, Vector3(-2.2, 1.2, 30.0)) < 0.5:
				if vis:
					ever_visible_at_default = true
			if vis:
				visible_frames += 1
				var d := _xz_dist(pos, assigned)
				worst_spawn_xz = maxf(worst_spawn_xz, d)
				if not first_visible_seen:
					first_visible_seen = true
					first_visible_at_spawn = d <= 0.35
				if bool(pl.get("_pvp_spawn_pending")):
					pending_cleared_when_visible = false
		if st == "ended" or (st == "active" and float(_gm.call("get_match_time")) > 0.45):
			break
	_ok("client_frames_sampled", frames >= 20, "frames=%d" % frames)
	_ok("client_spawn_row_received", spawn_checked and assigned != Vector3.ZERO, str(assigned))
	_ok("client_spawn_placed_before_countdown", spawn_placed_before_countdown)
	_ok("client_spawn_placed_in_countdown", spawn_placed_in_countdown)
	_ok("client_first_visible_frame_at_assigned_spawn", first_visible_seen and first_visible_at_spawn, "first_visible=%s at_spawn=%s assigned=%s" % [str(first_visible_seen), str(first_visible_at_spawn), str(assigned)])
	_ok("client_never_visible_at_default_spawn", not ever_visible_at_default)
	_ok("client_pinned_to_spawn_every_visible_frame", worst_spawn_xz <= 0.6, "worst_xz=%.2f frames_visible=%d" % [worst_spawn_xz, visible_frames])
	_ok("client_visible_while_countdown", visible_frames >= 10, "visible_frames=%d" % visible_frames)
	_ok("client_pending_cleared_before_visible", pending_cleared_when_visible)
	pl = _get_player()
	_ok("client_unlocked_when_active", pl != null and not bool(pl.get("_pvp_locked")), str(pl.get("_pvp_locked") if pl != null else "no player"))
	_ok("client_not_pending_when_active", pl != null and not bool(pl.get("_pvp_spawn_pending")))
	_ok("client_visible_when_active", pl != null and bool((pl.get("_visual") as Node3D).visible))
	_ok("client_at_spawn_when_active", pl != null and _xz_dist(pl.global_position, assigned) < 0.6, "pos=%s spawn=%s" % [str(pl.global_position if pl != null else Vector3.ZERO), str(assigned)])
	# End of match: the host kills us.
	if not await _wait_until(func() -> bool: return not is_instance_valid(_gm) or str(_gm.call("get_state")) == "ended", 8000) or not is_instance_valid(_gm):
		_ok("client_match_ended", false, str(_gm.call("get_state")) if is_instance_valid(_gm) else "game_mode freed")
		return
	_ok("client_match_ended", true)
	await _wait_time(0.4)
	var res_c: Dictionary = _gm.call("get_result")
	_ok("client_winner_host", int((res_c.get("winner", {}) as Dictionary).get("id", 0)) == _host_id, str(res_c.get("winner", {})))
	_ok("client_end_screen_defeat", _end_screen_visible() and _end_title() == "DEFEAT", _end_title())
	_ok("client_mouse_visible_on_end", Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, str(Input.mouse_mode))
	pl = _get_player()
	_ok("client_end_locked", pl != null and bool(pl.get("_pvp_locked")), str(pl.get("_pvp_locked") if pl != null else "no player"))
	_ok("client_dead_and_hidden_on_end", pl != null and bool(pl.get("_pvp_dead")) and not bool((pl.get("_visual") as Node3D).visible))
	_ok("client_spectates_winner", int(_gm.get("_spectate_id")) == _host_id and pl != null and bool(pl.get("_pvp_follow")), "spectate=%s follow=%s" % [str(_gm.get("_spectate_id")), str(pl.get("_pvp_follow") if pl != null else "?")])
	# Host leaves -> the room closes -> the client gets the "ROOM MASTER LEFT"
	# popup; Enter dismisses it and returns to the title through the loading
	# screen with the mouse restored.
	var popup := await _wait_until(func() -> bool:
		var hud = _hud()
		return hud != null and bool(hud.get("_closed_shown")), 6000)
	var popup_text := ""
	if popup:
		var hud = _hud()
		var lbl: Variant = hud.get("_closed_text")
		if lbl != null and is_instance_valid(lbl):
			popup_text = str((lbl as Label).text)
	_ok("client_room_master_left_popup", popup, popup_text)
	_ok("client_room_master_left_popup_names_host", popup_text.contains("Room master") and popup_text.contains("Host"), popup_text)
	var saw_loading := false
	if popup:
		var ev := InputEventKey.new()
		ev.keycode = KEY_ENTER
		ev.physical_keycode = KEY_ENTER
		ev.pressed = true
		root.push_input(ev)
		saw_loading = await _wait_until(func() -> bool:
			var cs := _scene()
			return cs != null and cs.scene_file_path == LOADING_SCENE, 3000)
	_ok("client_loading_screen_on_leave", saw_loading)
	var to_title := await _wait_title(9000)
	_ok("client_title_after_host_leaves", to_title, str(_scene().scene_file_path) if _scene() != null else "no scene")
	await _wait_time(0.25)
	_ok("client_mouse_visible_on_title", Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, str(Input.mouse_mode))


# ------------------------------------------------------------ sudden (BR)

func _host_sudden() -> void:
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 12000):
		_ok("active", false)
		return
	_ok("active", true)
	var pl := _get_player()
	var steps: Array = _zone_steps()
	var n_steps: int = steps.size() if steps.size() > 0 else 9
	var hold_last: float = 12.0
	if steps.size() > 0:
		hold_last = float((steps[steps.size() - 1] as Dictionary).get("time", 12.0))
	# Fast-forward the earlier zone steps: jumping _zone_step_t to the end of the
	# step lets production code (_host_update_zone / _enter_zone_step) pick the
	# next target and advance. No production constant is changed.
	var guard := 0
	while not bool(_gm.get("_sudden_death")) and int(_gm.get("_zone_step")) < n_steps - 1 and guard < 40:
		guard += 1
		var step_before := int(_gm.get("_zone_step"))
		_gm.set("_zone_step_t", 9999.0)
		for i in 10:
			await physics_frame
			if int(_gm.get("_zone_step")) != step_before or bool(_gm.get("_sudden_death")):
				break
	_ok("ff_reaches_final_hold", int(_gm.get("_zone_step")) == n_steps - 1 and not bool(_gm.get("_sudden_death")), "step=%d/%d" % [int(_gm.get("_zone_step")), n_steps - 1])
	# Final hold: skip to its last 2 s (it still runs through production code),
	# and put the match clock past the 15 s grace so the zone hurts immediately
	# when sudden death starts.
	_gm.set("_match_time", 15.0)
	_gm.set("_zone_step_t", maxf(0.0, hold_last - 2.0))
	var hold_t0 := Time.get_ticks_msec()
	if not await _wait_until(func() -> bool: return bool(_gm.get("_sudden_death")), 5000):
		_ok("sudden_death_started", false, "step_t=%s" % str(_gm.get("_zone_step_t")))
		return
	var hold_s := float(Time.get_ticks_msec() - hold_t0) / 1000.0
	_ok("sudden_death_started", true, "after %.2fs of final hold" % hold_s)
	_ok("final_hold_ran_before_sd", hold_s >= 1.5 and hold_s <= 2.7, "hold=%.2fs" % hold_s)
	var r0: float = float(_gm.call("get_zone_radius"))
	var sd0: float = float(_gm.call("get_zone_shrink_left"))
	_ok("sd_starts_from_final_radius", r0 >= 5.5 and r0 <= 6.1, "r0=%.2f" % r0)
	_ok("sd_clock_is_20s", sd0 >= 19.0 and sd0 <= 20.0, "sd_left=%.2f" % sd0)
	var center: Vector3 = _gm.call("get_zone_center")
	# Both players get enough HP to outlive the 20 s closure (zone DPS = 10):
	# the host tanks in the ring centre, the client walks far outside.
	_gm.call("_set_hp", _host_id, 220.0)
	_gm.call("_set_hp", _client_id, 220.0)
	pl.global_position = Vector3(center.x, 1.2, center.z)
	# Keep the host body at the ring centre deterministically: the player's own
	# physics (move_and_slide / collisions on uneven ground) can slide it out of
	# the shrinking ring before the closure reaches zero, which would make the
	# host take early zone damage. GameMode only reads the position, so pausing
	# the player's physics does not change what is being tested.
	if pl != null:
		pl.set_physics_process(false)
	var sd_ms := Time.get_ticks_msec()
	var t_ring0 := -1.0
	var t_host_hurt := -1.0
	var host_hurt_diag := ""
	var t_client_dead := -1.0
	var ring_mid := -1.0
	var host_hp_mid := -1.0
	var client_hp_mid := -1.0
	var host_hp_at_client_death := -1.0
	var client_dead := false
	var host_alive_at_end := false
	var chp_prev := 220.0
	var max_zone_step := 0.0
	var min_radius_seen := 99.0
	var ended := false
	# Timeline checks use the simulated (physics) clock, not wall time: under
	# CPU contention the engine runs physics slower than real time and a wall
	# clock would falsely stretch the 20 s closure. sim_t advances by the same
	# per-step delta the production timers use.
	var sim_t := 0.0
	while true:
		await physics_frame
		if not is_instance_valid(_gm):
			break
		sim_t += float(_gm.get_physics_process_delta_time())
		var t := sim_t
		# Keep the host pinned at the ring centre (the final centre is random per
		# run, so on an uneven spot the character can slide a few cm per second;
		# once the ring is tiny that drift would count as "outside" before zero).
		if is_instance_valid(pl) and bool(_gm.call("is_alive", _host_id)):
			pl.global_position = Vector3(center.x, 1.2, center.z)
		var r: float = float(_gm.call("get_zone_radius"))
		var sdleft: float = float(_gm.call("get_zone_shrink_left"))
		var hhp: float = float(_gm.call("get_hp", _host_id))
		var chp: float = float(_gm.call("get_hp", _client_id))
		var st := str(_gm.call("get_state"))
		min_radius_seen = minf(min_radius_seen, r)
		max_zone_step = maxf(max_zone_step, absf(chp - chp_prev))
		chp_prev = chp
		if ring_mid < 0.0 and t >= 10.0:
			ring_mid = r
			host_hp_mid = hhp
			client_hp_mid = chp
		if t_ring0 < 0.0 and r <= 0.05 and sdleft <= 0.2:
			t_ring0 = t
		if t_host_hurt < 0.0 and hhp < 219.9:
			t_host_hurt = t
			var hpos = _gm.call("_peer_position", _host_id)
			if hpos != null:
				host_hurt_diag = " d=%.2f r=%.2f" % [Vector2(hpos.x - center.x, hpos.z - center.z).length(), r]
		if t_client_dead < 0.0 and not bool(_gm.call("is_alive", _client_id)):
			t_client_dead = t
		if st == "ended":
			ended = true
			client_dead = not bool(_gm.call("is_alive", _client_id))
			host_alive_at_end = bool(_gm.call("is_alive", _host_id))
			host_hp_at_client_death = hhp
			break
		if t > 35.0 or Time.get_ticks_msec() - sd_ms > 90000:
			break
	_ok("ended", ended, "st=%s sim_t=%.1f wall=%.1fs" % [str(_gm.call("get_state")), sim_t, float(Time.get_ticks_msec() - sd_ms) / 1000.0])
	_ok("ring_midpoint_about_half", ring_mid >= 2.7 and ring_mid <= 3.3, "r@10s=%.2f" % ring_mid)
	_ok("client_outside_takes_zone_damage_by_10s", client_hp_mid < 219.0 and client_hp_mid >= 100.0, "client_hp@10s=%.1f" % client_hp_mid)
	_ok("zone_tick_damage_is_2_5", max_zone_step <= 2.51 and max_zone_step >= 2.4, "max_step=%.2f" % max_zone_step)
	_ok("host_inside_takes_no_damage_while_ring_open", host_hp_mid == 220.0, "host_hp@10s=%.1f" % host_hp_mid)
	_ok("ring_closes_to_zero", t_ring0 >= 0.0 and min_radius_seen <= 0.05, "t_ring0=%.2fs min_r=%.3f" % [t_ring0, min_radius_seen])
	_ok("ring_zero_at_about_20s", t_ring0 >= 19.5 and t_ring0 <= 20.8, "t_ring0=%.2fs" % t_ring0)
	_ok("host_inside_hurt_after_zero_ring", t_host_hurt >= 19.5 and t_host_hurt <= 22.0, "t_host_hurt=%.2fs%s" % [t_host_hurt, host_hurt_diag])
	_ok("client_dead_by_zone_after_zero_ring", client_dead and t_client_dead >= 20.0 and t_client_dead <= 24.0, "t_client_dead=%.2fs" % t_client_dead)
	_ok("host_survives_and_wins", host_alive_at_end and host_hp_at_client_death > 150.0 and host_hp_at_client_death < 220.0, "host_hp=%.1f" % host_hp_at_client_death)
	var res: Dictionary = _gm.call("get_result")
	var winner: Dictionary = res.get("winner", {})
	_ok("winner_is_host", int(winner.get("id", 0)) == _host_id, str(winner))
	_ok("match_duration_covers_sd", float(res.get("duration", 0.0)) >= 32.0, "duration=%.1f" % float(res.get("duration", 0.0)))
	_ok("ended_after_sudden_death", bool(_gm.get("_sudden_death")) and float(_gm.call("get_zone_shrink_left")) <= 0.25, "sd_left=%.2f" % float(_gm.call("get_zone_shrink_left")))


func _client_sudden() -> void:
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 12000):
		_ok("active", false)
		return
	_ok("active", true)
	# The host fast-forwards the zone steps and runs the final hold + sudden
	# death in real time. Clients see the sudden-death clock through the synced
	# zone timer: it jumps back to 20 s while the ring is at its final radius.
	if not await _wait_until(func() -> bool:
		return str(_gm.call("get_state")) == "active" and float(_gm.call("get_zone_shrink_left")) >= 19.0 and float(_gm.call("get_zone_radius")) <= 6.15, 15000):
		_ok("client_sudden_death_seen", false, "st=%s sd_left=%s r=%s" % [str(_gm.call("get_state")), str(_gm.call("get_zone_shrink_left")), str(_gm.call("get_zone_radius"))])
		return
	_ok("client_sudden_death_seen", true)
	var sd_left0: float = float(_gm.call("get_zone_shrink_left"))
	_ok("client_sd_clock_20s", sd_left0 > 17.5 and sd_left0 <= 20.0, "sd_left=%.2f" % sd_left0)
	var r_seen: float = float(_gm.call("get_zone_radius"))
	_ok("client_sd_starts_from_final_radius", r_seen >= 5.3 and r_seen <= 6.1, "r=%.2f" % r_seen)
	# The client's zone timer must keep counting down with the synced clock
	# (this used to be stuck at the first step's length on clients).
	await _wait_time(0.5)
	var sd_left_later: float = float(_gm.call("get_zone_shrink_left"))
	_ok("client_sd_clock_counts_down", sd_left_later < sd_left0 - 0.2 and sd_left_later > 0.0, "%.2f -> %.2f" % [sd_left0, sd_left_later])
	# Walk far outside the ring. The host's report guard rejects a teleport
	# until it repeats; keep re-applying while the host's snap-back runs.
	var center: Vector3 = _gm.call("get_zone_center")
	var corners: Array = [Vector3(-25.0, 1.2, -9.3), Vector3(18.3, 1.2, -9.3), Vector3(-25.0, 1.2, 30.7), Vector3(18.3, 1.2, 30.7)]
	var far: Vector3 = corners[0]
	for c in corners:
		if _xz_dist(c, center) > _xz_dist(far, center):
			far = c
	var pl := _get_player()
	var hp0: float = float(_gm.call("get_hp", _local_id))
	var min_r := 99.0
	var t0 := Time.get_ticks_msec()
	var sim_t := 0.0
	var t_drop := -1.0
	var hp_seen := hp0
	var dead_seen := false
	var max_step := 0.0
	var prev_hp := hp0
	while true:
		pl = _get_player()
		if pl != null and is_instance_valid(_gm):
			if bool(_gm.call("is_alive", _local_id)):
				pl.global_position = far
		await physics_frame
		if not is_instance_valid(_gm):
			break
		sim_t += float(_gm.get_physics_process_delta_time())
		var t := sim_t
		var r: float = float(_gm.call("get_zone_radius"))
		var hp: float = float(_gm.call("get_hp", _local_id))
		min_r = minf(min_r, r)
		hp_seen = minf(hp_seen, hp)
		max_step = maxf(max_step, absf(hp - prev_hp))
		prev_hp = hp
		if t_drop < 0.0 and hp < hp0 - 0.1:
			t_drop = t
		if not bool(_gm.call("is_alive", _local_id)):
			dead_seen = true
		if str(_gm.call("get_state")) == "ended" or t > 32.0 or Time.get_ticks_msec() - t0 > 90000:
			break
	_ok("client_ring_closes_to_zero", min_r <= 0.05, "min_r=%.3f" % min_r)
	_ok("client_zone_damage_starts_early", t_drop >= 0.0 and t_drop <= 1.5, "first_drop=%.2fs" % t_drop)
	_ok("client_hp_drains_to_zero", hp_seen <= 0.01 and dead_seen, "min_hp=%.1f dead_seen=%s" % [hp_seen, str(dead_seen)])
	_ok("client_ended_in_sd", str(_gm.call("get_state")) == "ended", str(_gm.call("get_state")))
	_ok("client_local_dead", bool(_gm.get("_local_dead")) and not bool(_gm.call("is_alive", _local_id)))
	var res: Dictionary = _gm.call("get_result")
	_ok("client_winner_host", int((res.get("winner", {}) as Dictionary).get("id", 0)) == _host_id, str(res.get("winner", {})))


# ------------------------------------------------------------- leave (BR)

func _client_leave() -> void:
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 12000):
		_ok("active", false)
		return
	_ok("active", true)
	var pl := _get_player()
	_ok("player_exists", pl != null)
	_ok("unlocked_when_active", not _player_locked(), str(_player_locked()))
	_ok("pvp_hud_exists", _hud() != null)
	await _wait_time(0.6)
	# Hard disconnect: quit without leaving the room (the socket close is the
	# disconnect the room server reports to the host).
	_write_out()
	await create_timer(0.05).timeout
	quit(0)


func _host_leave() -> void:
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 12000):
		_ok("active", false)
		return
	_ok("active", true)
	await _wait_time(0.35)
	# Owned entities of the leaving client: a puddle (owner = client), hit
	# cooldowns in both directions, plus a respawn / death-order entry.
	_gm.call("_host_apply_puddle", _client_id, Vector3(0.0, 1.0, 10.0), 2.0, 3.0, 77)
	var hc: Dictionary = _gm.get("_hit_cd")
	hc["%d:%d:john_cross" % [_client_id, _host_id]] = 1.0
	hc["%d:%d:john_cross" % [_host_id, _client_id]] = 1.0
	_ok("puddle_registered", (_gm.get("_puddles") as Array).size() == 1, str(_gm.get("_puddles")))
	_ok("hit_cd_registered", (_gm.get("_hit_cd") as Dictionary).size() == 2)
	_ok("roster_has_two", int(_gm.call("get_player_count")) == 2 and _all_roster_has(_client_id), str(_gm.call("get_roster")))
	# The client process quits without leaving the room.
	if not await _wait_until(func() -> bool: return int(_gm.call("get_player_count")) == 1, 6000):
		_ok("roster_dropped_to_host", false, str(_gm.call("get_roster")))
		return
	_ok("roster_dropped_to_host", not _all_roster_has(_client_id))
	# Give the room-update fan-out (NetGame frees the leaver's avatar, HUD
	# refresh) a moment to settle before asserting the cleaned state.
	await _wait_time(0.3)
	var ended_ok := await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "ended", 3000)
	_ok("match_ended_on_roster_drop", ended_ok, str(_gm.call("get_state")))
	var res: Dictionary = _gm.call("get_result")
	var winner: Dictionary = res.get("winner", {})
	_ok("winner_is_host", int(winner.get("id", 0)) == _host_id, str(winner))
	var rows: Array = res.get("rows", [])
	_ok("result_rows_without_leaver", rows.size() == 1 and int((rows[0] as Dictionary).get("id", 0)) == _host_id, str(rows))
	var missing := true
	for id in [_client_id]:
		if _has_any(["_hp", "_alive", "_kills", "_deaths", "_stun_left", "_prot_left", "_respawn_left", "_shield_left", "_names", "_chars"], id):
			missing = false
	_ok("stats_erased", missing and not bool(_gm.call("is_alive", _client_id)), "is_alive=%s" % str(_gm.call("is_alive", _client_id)))
	_ok("death_order_clean", not (_gm.get("_death_order") as Array).has(_client_id))
	_ok("owned_puddle_removed", (_gm.get("_puddles") as Array).is_empty(), str(_gm.get("_puddles")))
	_ok("hit_cd_clean", (_gm.get("_hit_cd") as Dictionary).is_empty(), str(_gm.get("_hit_cd")))
	_ok("barrier_bookkeeping_clean", not (_gm.get("_ready_peers") as Dictionary).has(_client_id) and _pack_row(_gm.get("_spawn_pack") as Array, _client_id) == Vector3.INF)
	var ng: Node = get_first_node_in_group("net_game")
	_ok("avatar_removed", ng != null and ng.call("get_avatar", _client_id) == null, "avatars=%s keys=%s running=%s room_players=%s" % [str(ng.call("avatar_count") if ng != null else "?"), str((ng.get("_avatars") as Dictionary).keys() if ng != null else "?"), str(ng.get("_running") if ng != null else "?"), str((_session.call("get_room") as Dictionary).get("players", []))])
	await _wait_time(0.35)
	_ok("end_screen_victory", _end_screen_visible() and _end_title() == "VICTORY", _end_title())
	_ok("mouse_visible_on_end", Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, str(Input.mouse_mode))
	_ok("start_count_kept", int(_gm.get("_start_count")) == 2, str(_gm.get("_start_count")))


func _all_roster_has(id: int) -> bool:
	for p in _gm.call("get_roster"):
		if int((p as Dictionary).get("id", 0)) == id:
			return true
	return false


func _has_any(dict_names: Array, id: int) -> bool:
	for n in dict_names:
		var d: Dictionary = _gm.get(n)
		if d.has(id):
			return true
	return false


# --------------------------------------------- spectate (brawl, 3 players)

func _host_spectate() -> void:
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 12000):
		_ok("active", false)
		return
	_ok("active", true)
	_ok("three_players", int(_gm.call("get_player_count")) == 3, str(_gm.call("get_player_count")))
	await _wait_time(0.4)
	# 1) Kill client2: brawl continues, host gets a kill, client2 spectates host.
	var c2pos := _peer_pos(_client2_id)
	_ok("host_sees_client2_position", c2pos != Vector3.ZERO, str(c2pos))
	_burst_kill(c2pos, 2.5)
	await _wait_time(0.25)
	_ok("client2_killed", not bool(_gm.call("is_alive", _client2_id)) and int(_gm.call("get_deaths", _client2_id)) == 1)
	_ok("host_kill_counted", int(_gm.call("get_kills", _host_id)) == 1, str(_gm.call("get_kills", _host_id)))
	_ok("brawl_continues_after_kill", str(_gm.call("get_state")) == "active", str(_gm.call("get_state")))
	# 2) Host kills itself (zone, attacker 0): host-local death -> spectates
	# client1; client2's spectated player died, so it must re-pick client1.
	_gm.call("_host_player_damage", _host_id, 500.0, 0, "zone")
	await _wait_time(0.3)
	_ok("host_dead_local", not bool(_gm.call("is_alive", _host_id)) and bool(_gm.get("_local_dead")))
	var hp0 := _get_player()
	_ok("host_dead_hidden", hp0 != null and bool(hp0.get("_pvp_dead")) and not bool((hp0.get("_visual") as Node3D).visible))
	_ok("host_spectates_client1", int(_gm.get("_spectate_id")) == _client_id and hp0 != null and bool(hp0.get("_pvp_follow")), "spectate=%s follow=%s" % [str(_gm.get("_spectate_id")), str(hp0.get("_pvp_follow") if hp0 != null else "?")])
	_ok("brawl_continues_after_host_death", str(_gm.call("get_state")) == "active", str(_gm.call("get_state")))
	# 3) Host respawns after BRAWL_RESPAWN (3 s): controls unlocked, visible,
	# follow camera ended, at a valid spawn point with protection.
	var t_dead := Time.get_ticks_msec()
	await _wait_time(0.2)
	var t_respawn_wait := Time.get_ticks_msec()
	if not await _wait_until(func() -> bool: return bool(_gm.call("is_alive", _host_id)), 6000):
		_ok("host_respawned", false, str(_gm.call("get_hp", _host_id)))
		return
	var respawn_s := float(Time.get_ticks_msec() - t_respawn_wait) / 1000.0
	_ok("host_respawned", true, "waited %.2fs (dead at %.2fs)" % [respawn_s, float(t_respawn_wait - t_dead) / 1000.0])
	await _wait_time(0.25)
	var pl := _get_player()
	_ok("host_unlocked_after_respawn", pl != null and not bool(pl.get("_pvp_locked")), str(pl.get("_pvp_locked") if pl != null else "?"))
	_ok("host_controls_alive_after_respawn", pl != null and not bool(pl.get("_pvp_dead")) and bool((pl.get("_visual") as Node3D).visible) and not bool(pl.get("_pvp_follow")))
	_ok("host_local_dead_cleared", not bool(_gm.get("_local_dead")) and int(_gm.get("_spectate_id")) == 0)
	_ok("host_respawn_hp_and_protection", is_equal_approx(float(_gm.call("get_hp", _host_id)), 100.0) and float(_gm.call("get_protection_left", _host_id)) > 0.0, "hp=%.1f prot=%.2f" % [float(_gm.call("get_hp", _host_id)), float(_gm.call("get_protection_left", _host_id))])
	_ok("host_respawn_at_spawn_point", _near_any_spawn(pl.global_position if pl != null else Vector3.ZERO), str(pl.global_position if pl != null else Vector3.ZERO))
	# 4) Client1 leaves gracefully: the brawl keeps running for host + client2,
	# the leaver's stats / owned entities are cleaned, host stays unlocked.
	_gm.call("_host_apply_puddle", _client_id, Vector3(2.0, 1.0, 10.0), 2.0, 3.0, 88)
	if not await _wait_until(func() -> bool: return int(_gm.call("get_player_count")) == 2, 9000):
		_ok("client1_left_roster", false, str(_gm.call("get_roster")))
		return
	_ok("client1_left_roster", not _all_roster_has(_client_id), str(_gm.call("get_roster")))
	await _wait_time(0.25)
	_ok("brawl_continues_after_leave", str(_gm.call("get_state")) == "active", str(_gm.call("get_state")))
	_ok("leaver_stats_erased", _has_any(["_hp", "_alive", "_kills", "_deaths", "_names", "_chars", "_prot_left", "_respawn_left"], _client_id) == false and not bool(_gm.call("is_alive", _client_id)))
	_ok("leaver_puddle_removed", (_gm.get("_puddles") as Array).is_empty(), str(_gm.get("_puddles")))
	_ok("leaver_avatar_removed", get_first_node_in_group("net_game").call("get_avatar", _client_id) == null)
	_ok("host_still_unlocked", not bool(_get_player().get("_pvp_locked")) and not bool(_get_player().get("_pvp_dead")))
	_ok("three_roster_became_two", int(_gm.get("_start_count")) == 3 and int(_gm.call("get_player_count")) == 2)
	# 5) Finish by the brawl time limit; the host (1 kill) wins, end screen +
	# mouse restored, host stays visible.
	_gm.set("_match_time", 299.3)
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "ended", 3000):
		_ok("brawl_ended_by_time_limit", false, str(_gm.call("get_state")))
		return
	_ok("brawl_ended_by_time_limit", true)
	await _wait_time(0.35)
	var res: Dictionary = _gm.call("get_result")
	_ok("brawl_winner_host", int((res.get("winner", {}) as Dictionary).get("id", 0)) == _host_id, str(res.get("winner", {})))
	var pl2 := _get_player()
	_ok("host_visible_at_end", pl2 != null and not bool(pl2.get("_pvp_dead")) and bool((pl2.get("_visual") as Node3D).visible) and not bool(_gm.get("_local_dead")))
	_ok("host_locked_on_end", pl2 != null and bool(pl2.get("_pvp_locked")), str(pl2.get("_pvp_locked") if pl2 != null else "?"))
	_ok("end_screen_victory", _end_screen_visible() and _end_title() == "VICTORY", _end_title())
	_ok("mouse_visible_on_end", Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, str(Input.mouse_mode))


func _near_any_spawn(pos: Vector3) -> bool:
	var pts: Array = []
	var scr: Script = _gm.get_script()
	if scr != null:
		var cm: Dictionary = scr.get_script_constant_map()
		if cm.has("SPAWN_POINTS"):
			pts = cm["SPAWN_POINTS"]
	if pts.is_empty():
		return true
	for p in pts:
		if _xz_dist(pos, p as Vector3) < 0.3:
			return true
	return false


func _client1_spectate() -> void:
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 12000):
		_ok("active", false)
		return
	_ok("active", true)
	# Give the host time to run the kill / self-kill / respawn sequence.
	if not await _wait_until(func() -> bool: return float(_gm.call("get_match_time")) > 4.6 and bool(_gm.call("is_alive", _host_id)) and bool(_gm.call("is_alive", _client2_id)), 9000):
		_ok("waited_for_respawns", false, "t=%.2f" % float(_gm.call("get_match_time")))
		return
	_ok("waited_for_respawns", true)
	_ok("brawl_active_before_leave", str(_gm.call("get_state")) == "active" and str(_gm.call("get_mode")) == "brawl")
	_ok("alive_and_unlocked_before_leave", bool(_gm.call("is_alive", _local_id)) and not _player_locked() and not bool(_get_player().get("_pvp_dead")))
	# Graceful leave (pause-menu / RETURN TO TITLE path): room_left -> title.
	_session.call("leave_room")
	var to_title := await _wait_title(5000)
	_ok("title_after_leave", to_title, str(_scene().scene_file_path) if _scene() != null else "no scene")
	await _wait_time(0.25)
	_ok("room_left_cleared", not bool(_session.call("is_in_room")))
	_ok("mouse_visible_on_title", Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, str(Input.mouse_mode))


## Id of the non-host, non-local player in the room (the "other client").
func _peer_other() -> int:
	var room: Dictionary = _session.call("get_room")
	for p in room.get("players", []):
		var pid := int((p as Dictionary).get("id", -1))
		if pid > 0 and pid != _local_id and pid != _host_id:
			return pid
	return 0


func _client2_spectate() -> void:
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "active", 12000):
		_ok("active", false)
		return
	_ok("active", true)
	_ok("roster_has_three", int(_gm.call("get_player_count")) == 3, str(_gm.call("get_player_count")))
	var other := _peer_other()
	_ok("c2_has_other_client", other > 0, "other=%d host=%d" % [other, _host_id])
	# 1) Host kills us: dead, locked, hidden; the first spectate target is the
	# only alive other player (the host) — captured on the very frame the death
	# lands, before the host kills itself 0.25 s later.
	# GDScript lambdas capture locals by value, so the captured target lives in
	# a member field.
	_c2_first_target = 0
	var saw_dead := await _wait_until(func() -> bool:
		if bool(_gm.get("_local_dead")) and _c2_first_target == 0:
			_c2_first_target = int(_gm.get("_spectate_id"))
		return _c2_first_target != 0, 5000)
	var first_target := _c2_first_target
	if not saw_dead:
		_ok("c2_killed_by_host", false, "st=%s spec=%s" % [str(_gm.call("get_state")), str(first_target)])
		return
	_ok("c2_killed_by_host", not bool(_gm.call("is_alive", _local_id)))
	var pl := _get_player()
	_ok("c2_dead_locked_hidden", pl != null and bool(pl.get("_pvp_dead")) and bool(pl.get("_pvp_locked")) and not bool((pl.get("_visual") as Node3D).visible), "dead=%s locked=%s" % [str(pl.get("_pvp_dead") if pl != null else "?"), str(pl.get("_pvp_locked") if pl != null else "?")])
	_ok("c2_spectates_host_first", first_target == _host_id, "first=%s host=%s" % [str(first_target), str(_host_id)])
	# 2) The host dies too -> the spectated player is dead; re-pick the other client.
	if not await _wait_until(func() -> bool: return int(_gm.get("_spectate_id")) == other, 4000):
		_ok("c2_spectate_repicked_on_target_death", false, "spectate=%s other=%s host_alive=%s" % [str(_gm.get("_spectate_id")), str(other), str(_gm.call("is_alive", _host_id))])
	else:
		_ok("c2_spectate_repicked_on_target_death", true)
	await _wait_time(0.25)
	var follow_ok := false
	var tgt := Vector3.ZERO
	pl = _get_player()
	if pl != null and bool(pl.get("_pvp_follow")):
		tgt = pl.get("_pvp_follow_target")
		var c1pos := _peer_pos(other)
		follow_ok = c1pos != Vector3.ZERO and _xz_dist(tgt, c1pos) < 1.0 and absf(tgt.y - (c1pos.y + 1.1)) < 1.5
	_ok("c2_follow_camera_on_client1", follow_ok, "target=%s c1=%s follow=%s" % [str(tgt), str(_peer_pos(other)), str(pl.get("_pvp_follow") if pl != null else "?")])
	# 3) Respawn (3 s): dead flag cleared, follow camera ended, visible + unlocked.
	if not await _wait_until(func() -> bool: return not bool(_gm.get("_local_dead")), 6000):
		_ok("c2_respawned", false, "alive=%s" % str(_gm.call("is_alive", _local_id)))
		return
	_ok("c2_respawned", true)
	await _wait_time(0.3)
	pl = _get_player()
	_ok("c2_respawn_state", pl != null and not bool(pl.get("_pvp_dead")) and not bool(pl.get("_pvp_locked")) and bool((pl.get("_visual") as Node3D).visible) and not bool(pl.get("_pvp_follow")) and int(_gm.get("_spectate_id")) == 0, "dead=%s locked=%s follow=%s spec=%s" % [str(pl.get("_pvp_dead") if pl != null else "?"), str(pl.get("_pvp_locked") if pl != null else "?"), str(pl.get("_pvp_follow") if pl != null else "?"), str(_gm.get("_spectate_id"))])
	_ok("c2_respawn_at_spawn_alive", bool(_gm.call("is_alive", _local_id)) and is_equal_approx(float(_gm.call("get_hp", _local_id)), 100.0))
	# 4) Client1 leaves: the brawl continues for host + client2, roster shrinks.
	if not await _wait_until(func() -> bool: return int(_gm.call("get_player_count")) == 2, 9000):
		_ok("c2_sees_client1_leave", false, str(_gm.call("get_player_count")))
		return
	_ok("c2_sees_client1_leave", true)
	await _wait_time(0.25)
	_ok("c2_brawl_continues_after_leave", str(_gm.call("get_state")) == "active", str(_gm.call("get_state")))
	_ok("c2_roster_clean_after_leave", _all_roster_has(other) == false and not bool(_gm.call("is_alive", other)) and _has_any(["_hp", "_alive", "_kills", "_deaths", "_names"], other) == false, "other=%d in_roster=%s alive=%s stale=%s" % [other, str(_all_roster_has(other)), str(bool(_gm.call("is_alive", other))), str(_has_any(["_hp", "_alive", "_kills", "_deaths", "_names"], other))])
	_ok("c2_avatar_removed_for_leaver", get_first_node_in_group("net_game").call("get_avatar", other) == null, "avatars=%d" % int(get_first_node_in_group("net_game").call("avatar_count")))
	_ok("c2_not_locked_while_brawl_continues", not _player_locked() and not bool(_get_player().get("_pvp_dead")))
	# 5) Time-limit end: host wins (1 kill), client2 comes second and is put
	# into the winner-spectator state with the end screen + mouse restored.
	if not await _wait_until(func() -> bool: return str(_gm.call("get_state")) == "ended", 6000):
		_ok("c2_ended", false, str(_gm.call("get_state")))
		return
	_ok("c2_ended", true)
	await _wait_time(0.4)
	var res: Dictionary = _gm.call("get_result")
	_ok("c2_winner_host", int((res.get("winner", {}) as Dictionary).get("id", 0)) == _host_id, str(res.get("winner", {})))
	pl = _get_player()
	_ok("c2_dead_spectates_winner", bool(_gm.get("_local_dead")) and pl != null and bool(pl.get("_pvp_dead")) and int(_gm.get("_spectate_id")) == _host_id)
	_ok("c2_end_screen_defeat", _end_screen_visible() and _end_title() == "DEFEAT", _end_title())
	_ok("c2_mouse_visible_on_end", Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, str(Input.mouse_mode))
