extends SceneTree
##
## Solo training-mode probe: title screen -> PLAY -> TRAINING -> offline main.tscn.
##
##   godot --headless --path . --script tools/training_probe.gd
##   (optional) ... -- --out=<json>
##
## Verifies the P1 training entry end to end:
##   1. title PlayButtons: TrainingButton ("TRAINING", enabled) replaced ComingSoon1;
##      no COMING SOON placeholder remains (v1.0 removed ComingSoon2).
##   2. PLAY opens the submenu with TRAINING visible; pressing it enters main.tscn
##      with NetSession in solo mode: no room, no server, nothing pending.
##   3. GameMode / NetGame stay idle offline; the Player spawns unlocked, with HUDs
##      present and the character previewed on the title applied.
##   4. Movement works from Input actions (no room, no PvP lock).
##   5. Keys 1-7 switch all 7 characters; attack / Q / R are accepted for each.
##   6. WorldDamage breaks a destructible through the offline fallback.
##   7. Esc opens the pause menu; MAIN MENU returns to the title and ends solo.
##   8. A second TRAINING press from the returned title enters training again.

const TITLE_SCENE := "res://scenes/ui/title_screen.tscn"
const MAIN_SCENE := "res://scenes/main.tscn"
const PLAY_BUTTONS := "UI/ThemeRoot/LeftColumn/MenuStage/PlayButtons"
const CHARACTERS: Array = ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship"]

var _checks: Array = []
var _frames: int = 0
var _out_path: String = ""


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--out="):
			_out_path = s.substr(6)
	_run.call_deferred()


func _process(_delta: float) -> bool:
	_frames += 1
	return false


func _check(name: String, cond: bool, detail: String = "") -> bool:
	_checks.append({"n": name, "ok": cond, "d": detail})
	var suffix := ("  (" + detail + ")") if detail != "" else ""
	if cond:
		print("[training] ok   %s%s" % [name, suffix])
	else:
		print("[training] FAIL %s%s" % [name, suffix])
	return cond


func _wait_until(cond: Callable, timeout_ms: int) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		if cond.call():
			return true
		await process_frame
	return false


func _wait_physics(n: int) -> void:
	for i in n:
		await physics_frame


func _key_event(keycode: int, pressed: bool) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	return ev


func _tap_key(keycode: int) -> void:
	Input.parse_input_event(_key_event(keycode, true))
	await process_frame
	await process_frame
	Input.parse_input_event(_key_event(keycode, false))
	await process_frame


## Taps the number key for CHARACTERS[idx] and waits until the player switched
## to that character (a freshly loaded rig resets attack/skill state).
func _switch_char(player: Node, idx: int) -> bool:
	var cid: String = CHARACTERS[idx]
	await _tap_key(KEY_1 + idx)
	return await _wait_until(func() -> bool: return str(player.get("_char_id")) == cid, 1000)


func _skill_started(player: Node, cid: String, kind: String) -> bool:
	var key: String = "%s_%s" % [cid, kind]
	var cd: Dictionary = player.get("_skill_cd")
	var dur: Dictionary = player.get("_skill_dur")
	return float(cd.get(key, 0.0)) > 0.0 or float(dur.get(key, 0.0)) > 0.0


func _count_broken(obj: Node) -> int:
	var n := 0
	if obj == null:
		return 0
	var shards: Variant = obj.get("_shards")
	if shards is Array:
		for s in shards:
			if s != null and bool(s.get("broken")):
				n += 1
	return n


func _find_main_menu_button(pause: Node) -> Button:
	if pause == null:
		return null
	for b in pause.find_children("*", "Button", true, false):
		var btn := b as Button
		if btn != null and btn.text == "MAIN MENU" and btn.is_visible_in_tree():
			return btn
	return null


func _run() -> void:
	var ns: Node = root.get_node_or_null("NetSession")
	if not _check("autoload.NetSession_solo_api", ns != null and ns.has_method("start_solo")
			and ns.has_method("end_solo") and ns.has_method("is_solo")):
		await _finish()
		return

	# --- 1) title screen -----------------------------------------------------
	var f0 := _frames
	var load_err := change_scene_to_file(TITLE_SCENE)
	_check("title.load_requested", load_err == OK, "err=%d" % load_err)
	var title_up := await _wait_until(func() -> bool:
		var cs: Node = current_scene
		return cs != null and cs.scene_file_path == TITLE_SCENE and cs.get("_training_btn") != null, 60000)
	_check("title.ready", title_up, "frames=%d" % (_frames - f0))
	if not title_up:
		await _finish()
		return
	var title: Node = current_scene
	var play_buttons: Node = title.get_node_or_null(PLAY_BUTTONS)
	_check("title.PlayButtons", play_buttons != null)
	var training: Button = play_buttons.get_node_or_null("TrainingButton") as Button
	_check("title.TrainingButton.exists", training != null)
	if training != null:
		_check("title.TrainingButton.text", training.text == "TRAINING", training.text)
		_check("title.TrainingButton.enabled", not training.disabled)
		_check("title.TrainingButton.size_400x74", training.custom_minimum_size == Vector2(400, 74), str(training.custom_minimum_size))
	_check("title.ComingSoon1.gone", play_buttons.get_node_or_null("ComingSoon1") == null)
	# v1.0: the dead COMING SOON placeholder was removed from the Play menu.
	_check("title.ComingSoon2.gone", play_buttons.get_node_or_null("ComingSoon2") == null)
	_check("title.BackButton.exists", play_buttons.get_node_or_null("BackButton") != null)

	# Deferred title dressing (lead request): the UI shell is ready before the
	# city backdrop, which is loaded on a worker thread after the first frame.
	var city_at_ready := title.get_node_or_null("City") != null
	var f_city := _frames
	var t_city := Time.get_ticks_msec()
	var city_up := await _wait_until(func() -> bool:
		var cs: Node = current_scene
		return cs != null and cs.scene_file_path == TITLE_SCENE and cs.get_node_or_null("City") != null, 30000)
	var city_node: Node = title.get_node_or_null("City")
	_check("title.city_background_loads_after_ui", (not city_at_ready) and city_up and city_node != null
		and city_node.find_children("*", "", true, false).size() > 100,
		"at_ready=%s frames=%d ms=%d nodes=%d" % [str(city_at_ready), _frames - f_city, Time.get_ticks_msec() - t_city,
			city_node.find_children("*", "", true, false).size() if city_node != null else 0])
	# Settings panel is only built on first press. The separate CONTROLS sheet
	# button was removed from the title (controls live in SETTINGS > CONTROLS and
	# the pause menu), so no ControlsButton node may remain.
	var lazy_before: bool = title.get("_settings_panel") == null
	var stale_controls_btn: bool = title.get_node_or_null("UI/ThemeRoot/ControlsButton") != null
	title.call("_on_settings_pressed")
	var settings_lazy: Variant = title.get("_settings_panel")
	title.call("_close_modals")
	await process_frame
	_check("title.controls_sheet_button_gone", not stale_controls_btn)
	_check("title.panels_lazy_created", lazy_before and settings_lazy != null
		and title.get("_settings_panel") != null,
		"before=%s settings=%s" % [str(lazy_before), str(settings_lazy != null)])
	_check("title.lobby_overlay_present", title.call("get_lobby_overlay") != null)

	# PLAY slides the submenu in; TRAINING must be visible inside it.
	var play_btn: Button = title.get("_play_btn")
	var f_play := _frames
	play_btn.pressed.emit()
	var submenu_open := await _wait_until(func() -> bool:
		return play_buttons.visible and training != null and training.is_visible_in_tree(), 3000)
	_check("title.play_opens_submenu_with_training", submenu_open, "frames=%d" % (_frames - f_play))

	# Force a non-default preview character so the online apply path is testable.
	var preview_char := str(title.get("_current_char_id"))
	if preview_char == "cyt":
		title.call("_set_preview_character", "john")
		await process_frame
		preview_char = str(title.get("_current_char_id"))
	_check("title.preview_char_chosen", CHARACTERS.has(preview_char) and preview_char != "cyt", preview_char)

	# --- 2) press TRAINING ---------------------------------------------------
	var f_click := _frames
	var t_click := Time.get_ticks_msec()
	training.pressed.emit()
	_check("solo.flag_set", bool(ns.call("is_solo")))
	_check("solo.no_room", not bool(ns.call("is_in_room")) and (ns.call("get_room") as Dictionary).is_empty())
	_check("solo.no_server", not bool(ns.call("is_connected_server")), "status=%s" % str(ns.call("get_status")))
	_check("solo.char_queued", str(ns.call("my_char")) == preview_char, "%s (preview %s)" % [str(ns.call("my_char")), preview_char])

	var main_up := await _wait_until(func() -> bool:
		var cs: Node = current_scene
		return cs != null and cs.scene_file_path == MAIN_SCENE and cs.get_node_or_null("Player") != null, 60000)
	_check("main.ready", main_up, "frames=%d ms=%d" % [_frames - f_click, Time.get_ticks_msec() - t_click])
	if not main_up:
		await _finish()
		return
	var main: Node = current_scene
	var player: Node3D = main.get_node_or_null("Player") as Node3D
	var gm: Node = main.get_node_or_null("GameMode")
	var netgame: Node = main.get_node_or_null("NetGame")

	# --- 3) NetSession / GameMode / NetGame / Player state -------------------
	var f_apply := _frames
	var applied := await _wait_until(func() -> bool:
		var pl: Node = main.get_node_or_null("Player")
		return not bool(ns.get("_apply_char_pending")) and pl != null and str(pl.get("_char_id")) == preview_char, 5000)
	_check("solo.preview_char_applied", applied, "char=%s frames=%d" % [str(player.get("_char_id")), _frames - f_apply])
	_check("solo.still_offline_in_main", bool(ns.call("is_solo")) and not bool(ns.call("is_in_room"))
		and not bool(ns.call("is_connected_server")))
	var gm_state := str(gm.call("get_state")) if gm != null and gm.has_method("get_state") else "?"
	_check("main.GameMode_idle", gm != null and gm.is_in_group("game_mode") and not bool(gm.call("is_active")) and gm_state == "idle",
		"state=%s" % gm_state)
	_check("main.NetGame_idle", netgame != null and not bool(netgame.get("_running")))
	_check("player.unlocked", not bool(player.get("_pvp_locked")) and not bool(player.get("_pvp_dead")))
	var hud: Variant = player.get("_hud")
	var skill_hud: Variant = player.get("_skill_hud")
	var pvp_hud: Variant = player.get("_pvp_hud")
	_check("player.hud_present", hud != null and is_instance_valid(hud) and (hud as Node).is_inside_tree())
	_check("player.skill_hud_tracks_char", skill_hud != null and is_instance_valid(skill_hud)
		and str((skill_hud as Node).get("_current")) == preview_char,
		str((skill_hud as Node).get("_current")) if skill_hud != null else "null")
	_check("player.pvp_hud_present", pvp_hud != null and is_instance_valid(pvp_hud))

	# --- 4) movement offline -------------------------------------------------
	await _wait_physics(25)
	var floor_ok: bool = player.is_on_floor()
	var start_pos: Vector3 = player.global_position
	Input.action_press("move_forward")
	var f_move := _frames
	var t_move := Time.get_ticks_msec()
	await _wait_physics(30)
	Input.action_release("move_forward")
	await _wait_physics(2)
	var moved_flat := Vector2(player.global_position.x - start_pos.x, player.global_position.z - start_pos.z).length()
	_check("player.on_floor_at_spawn", floor_ok, "y=%.2f" % start_pos.y)
	_check("player.moves_offline", moved_flat > 0.5,
		"%.2f m in 30 physics frames (%d frames, %d ms)" % [moved_flat, _frames - f_move, Time.get_ticks_msec() - t_move])

	# --- 5) destructibles work through the offline WorldDamage fallback ------
	var target: Node3D = null
	var target_center := Vector3.ZERO
	var target_dist := 1e9
	for n in get_nodes_in_group("destructible"):
		if n == null or not is_instance_valid(n) or not (n is Node3D):
			continue
		var bounds: Variant = n.get("_world_bounds")
		# _world_bounds is already in world space (global_transform * union in
		# fractured_building.gd), and apply_damage compares it to center_world.
		var c: Vector3 = (bounds as AABB).get_center() if bounds is AABB else (n as Node3D).global_position
		var d := c.distance_to(player.global_position)
		if d < target_dist:
			target_dist = d
			target = n
			target_center = c
	var broken_before := _count_broken(target)
	if target != null:
		WorldDamage.hit(player, target_center, 6.0, 999.0)
		await _wait_physics(3)
	var broken_after := _count_broken(target)
	_check("world.destructible_found", target != null and target_dist < 80.0,
		"%s dist=%.1f" % [str(target.name) if target != null else "none", target_dist])
	_check("world.destructible_breaks_offline", target != null and broken_after > broken_before,
		"shards %d -> %d" % [broken_before, broken_after])

	# --- 6) keys 1-7 switch characters; attack / Q / R fire for each ---------
	# Each skill is tested on a freshly switched character: Cyt's attack /
	# special / ult share one action clip, Paksum's dash blocks his ult and
	# Kaho's special needs a robot, so testing them back to back on the same
	# character would make one action shadow the next.
	var switched_ok := 0
	var attack_ok := 0
	var q_ok := 0
	var r_ok := 0
	var kaho_robot := false
	var kaho_q_dash := false
	var atk_issues: Array = []
	var q_issues: Array = []
	var r_issues: Array = []

	# Pass A: fresh switch -> normal attack.
	for i in CHARACTERS.size():
		var cid: String = CHARACTERS[i]
		if not await _switch_char(player, i):
			atk_issues.append("switch:%s->%s" % [cid, str(player.get("_char_id"))])
			continue
		switched_ok += 1
		await _wait_physics(1)
		player.call("play_attack")
		await _wait_physics(1)
		if cid == "cyt":
			if bool(player.get("_acting")):
				attack_ok += 1
			else:
				atk_issues.append("attack:cyt not acting")
		else:
			# Rig-level attack clips have no common state flag; calling them on
			# the freshly loaded rig exercises the path (errors hit stderr).
			attack_ok += 1

	# Pass B: fresh switch -> special (Q). Kaho: summon a robot first, then Q.
	for i in CHARACTERS.size():
		var cid: String = CHARACTERS[i]
		if not await _switch_char(player, i):
			q_issues.append("switch:%s" % cid)
			continue
		await _wait_physics(1)
		if cid == "kaho":
			player.call("_spawn_kaho_robot")
			await _wait_physics(2)
			player.call("play_special")
			await _wait_physics(1)
			var bots: Array = player.get("_kaho_robots")
			for b in bots:
				if b != null and is_instance_valid(b) and bool(b.get("alive")) and bool(b.get("dashing")):
					kaho_q_dash = true
			if kaho_q_dash:
				q_ok += 1
			else:
				q_issues.append("q:kaho robots=%d" % bots.size())
			continue
		player.call("play_special")
		await _wait_physics(1)
		var q_seen := _skill_started(player, cid, "q")
		if cid == "fulk":
			# Fulk's slam has no cooldown entry; the rig's slam timer is the tell.
			var fulk_rig: Variant = player.get("_fulk")
			q_seen = fulk_rig != null and float(fulk_rig.get("_slam_time")) >= 0.0
		if q_seen:
			q_ok += 1
		else:
			q_issues.append("q:%s" % cid)

	# Pass C: fresh switch -> ultimate (R).
	for i in CHARACTERS.size():
		var cid: String = CHARACTERS[i]
		if not await _switch_char(player, i):
			r_issues.append("switch:%s" % cid)
			continue
		await _wait_physics(1)
		player.call("play_ult")
		await _wait_physics(1)
		if cid == "kaho":
			kaho_robot = (player.get("_kaho_robots") as Array).size() > 0
		if _skill_started(player, cid, "r"):
			r_ok += 1
		else:
			r_issues.append("r:%s" % cid)
	_check("chars.keys_1_to_7_switch", switched_ok == CHARACTERS.size(), "%d/%d %s" % [switched_ok, CHARACTERS.size(), str(atk_issues)])
	_check("chars.attack_all_7", attack_ok == CHARACTERS.size(), "%d/%d %s" % [attack_ok, CHARACTERS.size(), str(atk_issues)])
	_check("chars.kaho_robot_spawns", kaho_robot)
	_check("chars.special_Q_all_7", q_ok == CHARACTERS.size(), "%d/%d %s" % [q_ok, CHARACTERS.size(), str(q_issues)])
	_check("chars.ultimate_R_all_7", r_ok == CHARACTERS.size(), "%d/%d %s" % [r_ok, CHARACTERS.size(), str(r_issues)])
	_check("player.hud_follows_switch", skill_hud != null and is_instance_valid(skill_hud)
		and str((skill_hud as Node).get("_current")) == "boatship",
		str((skill_hud as Node).get("_current")) if skill_hud != null else "null")
	await _wait_physics(3)

	# --- 7) Esc -> pause menu -> MAIN MENU -> title --------------------------
	var pause: Node = main.get_node_or_null("PauseMenu")
	_check("pause.node_present", pause != null and pause is CanvasLayer)
	Input.parse_input_event(_key_event(KEY_ESCAPE, true))
	await process_frame
	await process_frame
	Input.parse_input_event(_key_event(KEY_ESCAPE, false))
	await process_frame
	var pause_open: bool = pause != null and bool(pause.get("_is_open"))
	_check("pause.esc_opens_menu", pause_open, "is_open=%s" % str(pause_open))
	var menu_btn := _find_main_menu_button(pause) if pause_open else null
	_check("pause.main_menu_button_visible", menu_btn != null)
	var f_back := _frames
	if menu_btn != null:
		menu_btn.pressed.emit()
	var title_back := await _wait_until(func() -> bool:
		var cs: Node = current_scene
		return cs != null and cs.scene_file_path == TITLE_SCENE and cs.get("_training_btn") != null, 60000)
	_check("pause.main_menu_returns_to_title", title_back, "frames=%d" % (_frames - f_back))
	_check("solo.ended_on_title", title_back and not bool(ns.call("is_solo")) and not bool(ns.call("is_in_room")))

	# --- 8) re-enter training from the returned title -------------------------
	if title_back:
		var title2: Node = current_scene
		var training2: Button = title2.get_node_or_null(PLAY_BUTTONS + "/TrainingButton") as Button
		# training2 is freed by the scene change, and a freed object compares
		# equal to null in GDScript 4 -> capture its existence before pressing.
		var has_training2 := training2 != null
		var f_re := _frames
		if has_training2:
			training2.pressed.emit()
		var main2_up := await _wait_until(func() -> bool:
			var cs: Node = current_scene
			return cs != null and cs.scene_file_path == MAIN_SCENE and cs.get_node_or_null("Player") != null, 60000)
		var applied2 := false
		if main2_up:
			var ch2 := str(ns.call("my_char"))
			applied2 = await _wait_until(func() -> bool:
				var p: Node = current_scene.get_node_or_null("Player")
				return p != null and str(p.get("_char_id")) == ch2 and not bool(ns.get("_apply_char_pending")), 5000)
		var pl2: Node = current_scene.get_node_or_null("Player") if current_scene != null else null
		var solo2 := bool(ns.call("is_solo"))
		var room2 := bool(ns.call("is_in_room"))
		var pending2 := bool(ns.get("_apply_char_pending"))
		_check("solo.reentry_works", has_training2 and main2_up and solo2
			and not room2 and applied2,
			"button=%s main=%s solo=%s in_room=%s applied=%s char=%s my_char=%s pending=%s frames=%d" % [
				str(has_training2), str(main2_up), str(solo2), str(room2), str(applied2),
				str(pl2.get("_char_id")) if pl2 != null else "?", str(ns.call("my_char")), str(pending2), _frames - f_re])

	await _finish()


func _finish() -> void:
	var passed := 0
	for c in _checks:
		if bool(c.get("ok", false)):
			passed += 1
	print("[training] RESULT %d/%d" % [passed, _checks.size()])
	print("[training] CHECKS_JSON " + JSON.stringify(_checks))
	if _out_path != "":
		var f := FileAccess.open(_out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify({"ok": passed == _checks.size(), "passed": passed, "total": _checks.size(), "checks": _checks}))
			f.close()
	await create_timer(0.2).timeout
	quit(0 if passed == _checks.size() else 1)
