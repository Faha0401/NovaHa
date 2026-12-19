extends SceneTree
##
## task-8 room-flow probe (single process, in-process local room server).
##
## Covers:
##   A. Name flow: host name in the create payload + roster for every peer,
##      joiner name in the join payload + roster.
##   B. Post-match leave: host `ended` reopens the room (started=false, only
##      host ready); a non-host leaving after the match keeps the room for
##      the host; the room master leaving sends `room_closed` (reason + name)
##      to the remaining players, clears their room and closes the room.
##      Legacy `left` with a host-left reason is routed to `room_closed`.
##   C. LobbyOverlay: CREATE ROOM asks for PLAYER NAME; join asks for PLAYER
##      NAME; both emit the typed name; the "ROOM MASTER LEFT" popup opens and
##      OK routes through the loading screen to a fully loaded title screen.
##   D. PvpHud: the "room master left" popup shows over the HUD (frozen), Enter
##      dismisses it, routing through the loading screen to the title screen
##      (city background + buttons + lobby overlay present).
##

const PORT := 17779
const URL := "ws://127.0.0.1:17779"
const TITLE_SCENE := "res://scenes/ui/title_screen.tscn"
const LOADING_SCENE := "res://scenes/ui/loading_screen.tscn"
const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")

var fails: Array = []
var server: Node = null
var log_a: Array = []
var log_b: Array = []
var log_c: Array = []
var log_e: Array = []
var log_f: Array = []


func _initialize() -> void:
	_run()


func _check(cond: bool, label: String, detail: String = "") -> void:
	if cond:
		print("[roomflow] ok   " + label + ((" (" + detail + ")") if detail != "" else ""))
	else:
		fails.append(label)
		print("[roomflow] FAIL " + label + ((" (" + detail + ")") if detail != "" else ""))


func _wait(seconds: float) -> void:
	await create_timer(seconds).timeout


func _frames(n: int) -> void:
	for i in range(n):
		await process_frame


func _player_names(room: Dictionary) -> Array:
	var out: Array = []
	for p in room.get("players", []):
		out.append(str(p.get("name", "?")))
	return out


func _ready_names(room: Dictionary) -> String:
	var ids: Array = []
	for p in room.get("players", []):
		if bool(p.get("ready", false)):
			ids.append(str(p.get("name", "?")))
	ids.sort()
	return ",".join(PackedStringArray(ids))


func _has(events: Array, prefix: String) -> bool:
	for e in events:
		if str(e).begins_with(prefix):
			return true
	return false


func _count_prefix(events: Array, prefix: String) -> int:
	var n := 0
	for e in events:
		if str(e).begins_with(prefix):
			n += 1
	return n


func _make_client(events: Array) -> Node:
	var n: Node = load("res://autoload/NetSession.gd").new()
	n.auto_enter_game = false
	n.room_updated.connect(func(r: Dictionary) -> void:
		events.append("room:" + str(r.get("code", "")) + ":" + str((r.get("players", []) as Array).size()) + ":started=" + str(bool(r.get("started", false))) + ":ready=" + _ready_names(r)))
	n.error_occurred.connect(func(m: String) -> void: events.append("error:" + m))
	n.room_left.connect(func(r: String) -> void: events.append("left:" + r))
	n.room_closed.connect(func(r: String, h: String) -> void: events.append("closed:" + r + ":" + h))
	n.game_started.connect(func(_r: Dictionary) -> void: events.append("started"))
	return n


# --------------------------------------------------------------- A + B

func _run() -> void:
	await _run_protocol()
	await _run_overlay_and_title()
	await _run_hud_popup_and_title()
	print("[roomflow] " + ("ALL PASS" if fails.is_empty() else ("FAILED: " + str(fails))))
	quit(0 if fails.is_empty() else 1)


func _run_protocol() -> void:
	OS.set_environment("NOVAHA_SERVER", URL)
	OS.set_environment("NOVAHA_PORT", str(PORT))
	server = load("res://scripts/net/room_server.gd").new()
	root.add_child(server)
	await _wait(0.3)
	var a := _make_client(log_a)
	var b := _make_client(log_b)
	root.add_child(a)
	root.add_child(b)
	await _wait(0.2)

	# --- A: names travel in create/join payloads and into the roster ---
	a.create_room("MasterFish", "john")
	await _wait(0.5)
	_check(a.is_in_room() and a.is_host(), "A host in room after create")
	_check(_player_names(a.get_room()) == ["MasterFish"], "host name travels in create payload/roster", str(_player_names(a.get_room())))
	var code: String = a.room_code()
	b.join_room(code, "Sidekick", "cyt")
	await _wait(0.5)
	_check(b.is_in_room() and not b.is_host(), "B joined")
	_check(_player_names(a.get_room()) == ["MasterFish", "Sidekick"], "host sees joiner name in roster", str(_player_names(a.get_room())))
	_check(_player_names(b.get_room()) == ["MasterFish", "Sidekick"], "joiner sees host + own name in roster", str(_player_names(b.get_room())))
	b.set_ready(true)
	await _wait(0.3)
	_check(_ready_names(a.get_room()) == "MasterFish,Sidekick", "both ready", _ready_names(a.get_room()))

	# --- B: match start, ended, post-match leave semantics ---
	a.request_start()
	await _wait(0.5)
	_check(_has(log_a, "started") and _has(log_b, "started"), "match started")
	_check(bool(a.get_room().get("started", false)) and bool(b.get_room().get("started", false)), "room.started true")
	b.notify_match_ended()
	await _wait(0.35)
	_check(bool(a.get_room().get("started", false)), "non-host notify_match_ended ignored")
	a.notify_match_ended()
	await _wait(0.4)
	_check(bool(a.get_room().get("started", false)) and bool(b.get_room().get("started", false)), "host notify_match_ended keeps started=true")
	_check(bool(a.get_room().get("ended", false)) and bool(b.get_room().get("ended", false)), "host notify_match_ended marks room ended", str(a.get_room().get("ended", "?")))
	_check(server._rooms_wire().is_empty(), "ended room is not listed as open")

	# an ended room is closed to joins (it is not reopened for the lobby)
	var c := _make_client(log_c)
	root.add_child(c)
	await _wait(0.2)
	c.join_room(code, "Third", "kaho")
	await _wait(0.45)
	_check(not c.is_in_room() and _has(log_c, "error:Room %s has ended" % code), "join rejected on ended room (has ended)", str(log_c))
	_check(_player_names(a.get_room()) == ["MasterFish", "Sidekick"], "ended room roster unchanged after rejected join", str(_player_names(a.get_room())))

	# non-host leaves after the match ended: room stays for the host
	b.leave_room()
	await _wait(0.45)
	_check(not b.is_in_room(), "guest left after match end")
	_check(_has(log_b, "left:You left the room"), "guest got self left reason")
	_check(a.is_in_room() and a.get_room().get("players", []).size() == 1, "room stays for host after guest leave", str(a.get_room().get("players", []).size()))
	_check(_player_names(a.get_room()) == ["MasterFish"], "remaining roster = host only")
	_check(_count_prefix(log_a, "closed:") == 0, "host not told room closed by guest leave")
	_check(bool(a.get_room().get("started", false)), "kept room still started for host")
	_check(server._rooms_wire().is_empty(), "ended room still not listed after guest leave")
	a.leave_room()
	await _wait(0.5)
	_check(not a.is_in_room(), "host left the ended room")
	_check(_has(log_a, "left:You left the room"), "host got self left reason")
	_check(server._rooms.is_empty(), "ended room deleted after its last player left")

	# room master leaves a live lobby room -> remaining players get room_closed
	a.create_room("MasterFish", "john")
	await _wait(0.45)
	var code2: String = a.room_code()
	c.join_room(code2, "Third", "kaho")
	await _wait(0.45)
	_check(_player_names(a.get_room()) == ["MasterFish", "Third"], "third joined the new room", str(_player_names(a.get_room())))
	a.leave_room()
	await _wait(0.5)
	_check(not a.is_in_room(), "host left")
	_check(_has(log_c, "closed:Room master left:MasterFish"), "remaining client got room_closed(reason,name)", str(log_c))
	_check(_count_prefix(log_c, "left:") == 0, "remaining client got no plain left event")
	_check(not c.is_in_room(), "remaining client room cleared")
	var pending: Dictionary = c.consume_room_closed()
	_check(str(pending.get("reason", "")) == "Room master left" and str(pending.get("host", "")) == "MasterFish", "pending room_closed stored for UI", str(pending))
	_check(c.consume_room_closed().is_empty(), "pending room_closed consumed once")
	_check(server._rooms_wire().is_empty(), "server rooms empty after host leave")

	# legacy server compatibility: `left` with a host-left reason -> room_closed
	var e := _make_client(log_e)
	var f := _make_client(log_f)
	root.add_child(e)
	root.add_child(f)
	await _wait(0.2)
	e.create_room("OldHost", "cyt")
	await _wait(0.45)
	f.join_room(e.room_code(), "OldGuest", "cyt")
	await _wait(0.45)
	f._handle_message({"t": "left", "reason": "Host left — room closed"})
	await _frames(2)
	_check(_has(log_f, "closed:Host left — room closed:"), "legacy left(host reason) routed to room_closed", str(log_f))
	_check(_count_prefix(log_f, "left:") == 0, "legacy host-left not emitted as room_left")
	_check(not f.is_in_room(), "legacy host-left cleared room")
	f.disconnect_server()
	e.leave_room()
	await _wait(0.3)

	# Self-leave race: our own `leave` was already sent when room_closed arrives
	# (e.g. RETURN TO TITLE right as the room master leaves) -> no popup/pending.
	var g := _make_client([])
	var h_log: Array = []
	var h := _make_client(h_log)
	root.add_child(g)
	root.add_child(h)
	await _wait(0.2)
	g.create_room("RaceHost", "cyt")
	await _wait(0.4)
	h.join_room(g.room_code(), "RaceGuest", "cyt")
	await _wait(0.4)
	h.leave_room()  # sets _leaving = true and sends {t:"leave"}
	h._handle_message({"t": "room_closed", "reason": "Room master left", "name": "RaceHost"})
	await _frames(2)
	_check(_has(h_log, "left:Room master left") and _count_prefix(h_log, "closed:") == 0, "self-leave suppresses the room-master-left popup", str(h_log))
	_check(h.consume_room_closed().is_empty(), "self-leave stores no pending popup")
	h.disconnect_server()
	g.leave_room()
	await _wait(0.3)

	# G1: unexpected connection loss while in a room (host dropped mid-match,
	# network blip) -> room_left("Connection lost") + CONNECTION LOST notice,
	# instead of freezing in the match with a dead socket. A guest's socket
	# drop keeps the room for the host.
	var j_log: Array = []
	var k_log: Array = []
	var j := _make_client(j_log)
	var k := _make_client(k_log)
	root.add_child(j)
	root.add_child(k)
	await _wait(0.2)
	j.create_room("BlipHost", "cyt")
	await _wait(0.4)
	k.join_room(j.room_code(), "BlipGuest", "cyt")
	await _wait(0.4)
	_check(j.is_in_room() and k.is_in_room(), "blip test: both in room")
	k._ws.close()
	await _wait(0.7)
	_check(not k.is_in_room(), "connection loss clears the client's room")
	_check(_has(k_log, "left:Connection lost"), "connection loss emits room_left(Connection lost)", str(k_log))
	_check(k.consume_notice() == "CONNECTION LOST", "connection loss stores the CONNECTION LOST notice")
	_check(k.consume_notice() == "", "connection lost notice consumed once")
	_check(not k.has_notice(), "no notice left pending after consume")
	_check(j.is_in_room() and _player_names(j.get_room()) == ["BlipHost"], "guest socket drop keeps the room for the host", str(_player_names(j.get_room())))
	j.disconnect_server()
	await _wait(0.2)
	# A self-requested leave / plain disconnect never raises the notice.
	_check(k.consume_notice() == "", "no notice after a self disconnect")


# --------------------------------------------------------------- C

func _wait_title_via_loading(timeout_ms: int) -> Dictionary:
	var saw_loading := false
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		await process_frame
		var cs := current_scene
		if cs == null:
			continue
		var p := cs.scene_file_path
		if p == LOADING_SCENE:
			saw_loading = true
		elif p == TITLE_SCENE:
			var title := cs
			var t1 := Time.get_ticks_msec()
			while Time.get_ticks_msec() - t1 < 5000:
				await process_frame
				if title.get("_city") != null and not bool(title.get("_city_loading")):
					break
			return {"ok": true, "saw_loading": saw_loading, "title": title}
	return {"ok": false, "saw_loading": saw_loading, "title": null}


func _title_checks(title: Node, tag: String) -> void:
	var has_city := title != null and title.get("_city") != null and not bool(title.get("_city_loading"))
	_check(title != null and title.scene_file_path == TITLE_SCENE, tag + ": title is the current scene")
	_check(has_city, tag + ": city background loaded")
	_check(title != null and title.get("_create_room_btn") != null and title.get("_join_room_btn") != null and title.get("_training_btn") != null, tag + ": title buttons present")
	_check(title != null and title.call("get_lobby_overlay") != null, tag + ": lobby overlay present")


func _run_overlay_and_title() -> void:
	# Start from a loaded title (through the loading screen, like the game) so
	# the overlay lives in the real menu context.
	LoadingScreenScript.load_scene(self, TITLE_SCENE)
	var r0 := await _wait_title_via_loading(9000)
	_check(bool(r0.get("ok", false)), "title loaded initially")
	var title0: Node = r0.get("title", null)
	_title_checks(title0, "initial-load")
	var overlay: Control = load("res://scripts/ui/lobby_overlay.gd").new()
	root.add_child(overlay)
	await _frames(2)

	# --- CREATE ROOM asks for PLAYER NAME ---
	var created: Array = []
	var joined: Array = []
	overlay.create_room_requested.connect(func(n: String) -> void: created.append(n))
	overlay.join_room_requested.connect(func(cd: String, n: String) -> void: joined.append(cd + "|" + n))
	overlay.open_create_room("john")
	await _frames(2)
	_check(overlay.get("_create_panel").visible and not overlay.get("_room_panel").visible, "create view shown (not waiting room)")
	_check(str(overlay.get("_create_name_input").text) == "Player", "create name field pre-filled with current name", str(overlay.get("_create_name_input").text))
	_check(created.is_empty(), "no create_room_requested before confirming the name")
	overlay.get("_create_name_input").text = "  FishMaster  "
	overlay.get("_create_name_input").text_submitted.emit("  FishMaster  ")
	await _frames(2)
	_check(created == ["FishMaster"], "create_room_requested carries the trimmed host name", str(created))
	_check(overlay.get("_room_panel").visible and not overlay.get("_create_panel").visible, "waiting room shown after CREATE ROOM confirm")
	_check(str(overlay.get("_room_code_lbl").text) == "ROOM: ------", "waiting room awaits the server-assigned code", str(overlay.get("_room_code_lbl").text))

	# --- JOIN ROOM asks for PLAYER NAME ---
	overlay.open_join_room("cyt")
	await _frames(2)
	_check(overlay.get("_join_panel").visible and not overlay.get("_create_panel").visible, "join view shown")
	_check(str(overlay.get("_name_input").text) == "FishMaster", "join name field pre-filled with last typed name", str(overlay.get("_name_input").text))
	overlay.get("_name_input").text = "Sidekick"
	overlay.get("_code_input").text = "ABC123"
	overlay.get("_code_input").text_submitted.emit("ABC123")
	await _frames(2)
	_check(joined == ["ABC123|Sidekick"], "join_room_requested carries code + trimmed joiner name", str(joined))

	# --- ROOM MASTER LEFT popup -> OK -> loading screen -> title ---
	overlay.show_room_master_left("Room master left", "FishMaster")
	await _frames(2)
	_check(bool(overlay.get("_closed_shown")) and overlay.get("_closed_panel").visible, "overlay shows ROOM MASTER LEFT popup")
	_check(overlay.visible and not overlay.get("_create_panel").visible and not overlay.get("_join_panel").visible and not overlay.get("_room_panel").visible, "only the popup is visible in the overlay")
	var ct := str(overlay.get("_closed_text_lbl").text)
	_check(ct.contains("Room master") and ct.contains("FishMaster") and ct.contains("just left"), "overlay popup text names the room master", ct.replace("\n", " / "))
	overlay.get("_closed_ok_btn").pressed.emit()
	var r1 := await _wait_title_via_loading(9000)
	_check(bool(r1.get("ok", false)), "overlay OK returns to the title screen")
	_check(bool(r1.get("saw_loading", false)), "overlay OK goes through the loading screen")
	_title_checks(r1.get("title", null), "overlay-popup")
	_check(not bool(overlay.get("_closed_shown")) and not overlay.visible, "overlay hidden after popup OK")
	overlay.queue_free()
	await _frames(2)


# --------------------------------------------------------------- D

func _run_hud_popup_and_title() -> void:
	var hud: CanvasLayer = load("res://scripts/ui/pvp_hud.gd").new()
	root.add_child(hud)
	await _frames(2)
	_check(hud.get("_closed_root") != null and not hud.get("_closed_root").visible, "hud builds hidden room-closed popup")
	# In-game popup (GameMode already stopped: _active=false; HUD has no gm here).
	hud.call("_on_net_room_closed", "Room master left", "MasterFish")
	await _frames(3)
	var closed_root: Control = hud.get("_closed_root")
	var root_ctl: Control = hud.get("_root")
	_check(closed_root != null and closed_root.visible, "hud popup visible on room_closed")
	_check(root_ctl != null and root_ctl.visible, "hud root kept visible under the popup while inactive")
	var txt := str(hud.get("_closed_text").text)
	_check(txt.contains("Room master") and txt.contains("MasterFish") and txt.contains("just left"), "hud popup text names the room master", txt.replace("\n", " / "))
	var ev := InputEventKey.new()
	ev.keycode = KEY_ENTER
	ev.physical_keycode = KEY_ENTER
	ev.pressed = true
	root.push_input(ev)
	await _frames(2)
	_check(not bool(hud.get("_closed_shown")), "hud Enter dismisses the popup")
	var r2 := await _wait_title_via_loading(9000)
	_check(bool(r2.get("ok", false)), "hud popup Enter returns to the title screen")
	_check(bool(r2.get("saw_loading", false)), "hud popup Enter goes through the loading screen")
	_title_checks(r2.get("title", null), "hud-popup")
	hud.queue_free()
	await _frames(2)
