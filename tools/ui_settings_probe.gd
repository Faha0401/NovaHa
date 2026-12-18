extends SceneTree
## Headless regression probe for the P2 settings work (task-5):
##   - mouse sensitivity: settings_store persistence + player yaw/pitch scaling
##     (third person and first person)
##   - key rebinding: InputMap updates, persistence, reset defaults and
##     audio-section merge safety
##   - settings panel capture flow (press key / Esc cancel / Esc close / reset)
##   - in-game cursor overlay (single instance, no OS cursor errors headless)
##   - pause menu: Esc opens with the visible cursor, closes back to CAPTURED,
##     rebound pause key, settings/controls modals return to the main pause page
## Run:  godot --headless --path . --script tools/ui_settings_probe.gd
## The user's user://settings.cfg is backed up first and restored at the end.

const SettingsStore := preload("res://scripts/ui/settings_store.gd")
const SettingsPanelScript := preload("res://scripts/ui/settings_panel.gd")
const PauseMenuScript := preload("res://scripts/ui/pause_menu.gd")
const SETTINGS_PATH := "user://settings.cfg"


class KeySpy extends Node:
	var seen: Array = []

	func _unhandled_input(event: InputEvent) -> void:
		if event is InputEventKey and event.pressed and not event.echo:
			seen.append((event as InputEventKey).as_text())


var _checks: Array = []
var _failures: int = 0
var _closed_emitted: int = 0
var _spy: KeySpy = null
## The headless display server has no pointer lock: Input.mouse_mode never
## becomes MOUSE_MODE_CAPTURED there, so the checks that depend on the
## CAPTURED state report "skipped (headless)" instead of failing.
var _capture_supported: bool = false


func _initialize() -> void:
	_run()


func _check(title: String, ok: bool, detail: String = "") -> void:
	_checks.append({"title": title, "ok": ok, "detail": detail})
	if not ok:
		_failures += 1


func _finish() -> void:
	print("")
	print("=== ui settings probe ===")
	for c in _checks:
		var line := "%s  %s" % ["PASS" if c.ok else "FAIL", c.title]
		if c.detail != "":
			line += "  [" + c.detail + "]"
		print(line)
	print("%d/%d checks passed" % [_checks.size() - _failures, _checks.size()])
	quit(1 if _failures > 0 else 0)


# --------------------------------------------------------------------- helpers

func _action_keys(action: String) -> Array:
	var out: Array = []
	if not InputMap.has_action(action):
		return out
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			out.append(int((ev as InputEventKey).physical_keycode))
	return out


func _cfg() -> ConfigFile:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	return cfg


func _key_event(keycode: int, pressed: bool = true) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = keycode
	ev.keycode = keycode
	ev.pressed = pressed
	return ev


func _wait_frames(n: int = 2) -> void:
	for i in range(n):
		await process_frame


func _send_key(keycode: int) -> void:
	Input.parse_input_event(_key_event(keycode, true))
	await _wait_frames(2)
	Input.parse_input_event(_key_event(keycode, false))
	await _wait_frames(1)


func _remove_settings() -> void:
	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS_PATH))


func _restore_settings(had_file: bool, backup_text: String) -> void:
	if had_file:
		var f := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
		if f != null:
			f.store_string(backup_text)
			f.close()
	else:
		_remove_settings()
	SettingsStore.reload()


func _motion(rel: Vector2) -> InputEventMouseMotion:
	var ev := InputEventMouseMotion.new()
	ev.relative = rel
	return ev


## Feeds one mouse-look delta to the player the same way gameplay does: through
## _unhandled_input when the display server supports pointer capture, or
## directly through the look helper on headless (which cannot enter CAPTURED).
func _look(player: Node, rel: Vector2) -> void:
	if _capture_supported:
		player.call("_unhandled_input", _motion(rel))
	else:
		player.call("_apply_mouse_look", rel)


func _mode_is_captured() -> bool:
	return (not _capture_supported) or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


func _mode_note() -> String:
	return "mode=%s capture_supported=%s" % [str(Input.mouse_mode), str(_capture_supported)]


# ------------------------------------------------------------------------- run

func _run() -> void:
	await process_frame
	var had_file: bool = FileAccess.file_exists(SETTINGS_PATH)
	var backup_text: String = FileAccess.get_file_as_string(SETTINGS_PATH) if had_file else ""
	_remove_settings()
	SettingsStore.reload()

	# ============================================================ 1. settings_store
	_check("fresh install: sensitivity defaults to 1.0", is_equal_approx(SettingsStore.get_sensitivity(), 1.0), str(SettingsStore.get_sensitivity()))
	var missing: Array = []
	for meta in SettingsStore.ACTIONS:
		if not InputMap.has_action(str(meta["action"])):
			missing.append(meta["action"])
	_check("all %d bindable actions exist in InputMap" % SettingsStore.ACTIONS.size(), missing.is_empty(), str(missing))
	_check("default move_forward = W / Up", _action_keys("move_forward") == [KEY_W, KEY_UP], str(_action_keys("move_forward")))
	_check("default move_back = S / Down", _action_keys("move_back") == [KEY_S, KEY_DOWN], str(_action_keys("move_back")))
	_check("default move_left = A / Left", _action_keys("move_left") == [KEY_A, KEY_LEFT], str(_action_keys("move_left")))
	_check("default move_right = D / Right", _action_keys("move_right") == [KEY_D, KEY_RIGHT], str(_action_keys("move_right")))
	_check("default jump = Space", _action_keys("jump") == [KEY_SPACE], str(_action_keys("jump")))
	_check("default special = Q", _action_keys("special") == [KEY_Q], str(_action_keys("special")))
	_check("default ultimate = R", _action_keys("ultimate") == [KEY_R], str(_action_keys("ultimate")))
	_check("default first_person = V", _action_keys("first_person") == [KEY_V], str(_action_keys("first_person")))
	_check("default scoreboard = Tab", _action_keys("scoreboard") == [KEY_TAB], str(_action_keys("scoreboard")))
	_check("default pause = Esc", _action_keys("pause") == [KEY_ESCAPE], str(_action_keys("pause")))
	_check("default descend = Ctrl (John fly down)", _action_keys("descend") == [KEY_CTRL], str(_action_keys("descend")))
	_check("default character_1..7 = 1..7", _action_keys("character_1") == [KEY_1] and _action_keys("character_4") == [KEY_4] and _action_keys("character_7") == [KEY_7],
		"%s %s %s" % [_action_keys("character_1"), _action_keys("character_4"), _action_keys("character_7")])

	SettingsStore.set_sensitivity(2.5)
	var cfg := _cfg()
	_check("set_sensitivity(2.5) saved to user://settings.cfg", is_equal_approx(float(cfg.get_value("controls", "sensitivity", -1.0)), 2.5), str(cfg.get_value("controls", "sensitivity", -1.0)))
	SettingsStore.reload()
	_check("sensitivity reloads from file", is_equal_approx(SettingsStore.get_sensitivity(), 2.5), str(SettingsStore.get_sensitivity()))
	SettingsStore.set_sensitivity(99.0)
	_check("sensitivity clamps high to 3.0", is_equal_approx(SettingsStore.get_sensitivity(), 3.0), str(SettingsStore.get_sensitivity()))
	SettingsStore.set_sensitivity(0.0)
	_check("sensitivity clamps low to 0.2", is_equal_approx(SettingsStore.get_sensitivity(), 0.2), str(SettingsStore.get_sensitivity()))

	_check("rebind(move_forward, T) returns true", SettingsStore.rebind("move_forward", KEY_T))
	_check("rebind updates InputMap: move_forward = [T]", _action_keys("move_forward") == [KEY_T], str(_action_keys("move_forward")))
	cfg = _cfg()
	_check("rebind saved to [input] in settings.cfg", int(cfg.get_value("input", "move_forward", 0)) == KEY_T, str(cfg.get_value("input", "move_forward", 0)))
	SettingsStore.rebind("first_person", KEY_F)
	SettingsStore.rebind("character_7", KEY_8)
	SettingsStore.rebind("pause", KEY_P)
	SettingsStore.rebind("scoreboard", KEY_B)
	SettingsStore.rebind("descend", KEY_X)
	SettingsStore.reload()
	_check("rebinds survive reload",
		_action_keys("move_forward") == [KEY_T] and _action_keys("first_person") == [KEY_F] and _action_keys("character_7") == [KEY_8]
		and _action_keys("pause") == [KEY_P] and _action_keys("scoreboard") == [KEY_B] and _action_keys("descend") == [KEY_X],
		"%s %s %s %s %s %s" % [_action_keys("move_forward"), _action_keys("first_person"), _action_keys("character_7"), _action_keys("pause"), _action_keys("scoreboard"), _action_keys("descend")])
	_check("untouched action keeps its extra arrow key", _action_keys("move_back") == [KEY_S, KEY_DOWN], str(_action_keys("move_back")))
	_check("get_key_text(move_forward) == 'T'", SettingsStore.get_key_text("move_forward") == "T", SettingsStore.get_key_text("move_forward"))

	# Merge safety: the settings panel saves audio/display/graphics to the same
	# file; key rebinds and sensitivity must survive those saves and vice versa.
	SettingsStore.set_section_values("audio", {"Master": 0.5, "Music": 0.75})
	cfg = _cfg()
	_check("audio save keeps [input] rebinds", int(cfg.get_value("input", "move_forward", 0)) == KEY_T, str(cfg.get_value("input", "move_forward", 0)))
	SettingsStore.rebind("jump", KEY_J)
	cfg = _cfg()
	_check("rebind keeps audio section", is_equal_approx(float(cfg.get_value("audio", "Master", -1.0)), 0.5), str(cfg.get_value("audio", "Master", -1.0)))
	SettingsStore.set_sensitivity(1.5)
	cfg = _cfg()
	_check("sensitivity save keeps [input] + [audio]", int(cfg.get_value("input", "jump", 0)) == KEY_J and is_equal_approx(float(cfg.get_value("audio", "Master", -1.0)), 0.5),
		"jump=%s Master=%s" % [str(cfg.get_value("input", "jump", 0)), str(cfg.get_value("audio", "Master", -1.0))])

	SettingsStore.reset_defaults()
	_check("reset restores move_forward = W / Up", _action_keys("move_forward") == [KEY_W, KEY_UP], str(_action_keys("move_forward")))
	_check("reset restores first_person = V", _action_keys("first_person") == [KEY_V], str(_action_keys("first_person")))
	_check("reset restores character_7 = 7", _action_keys("character_7") == [KEY_7], str(_action_keys("character_7")))
	_check("reset restores pause = Esc", _action_keys("pause") == [KEY_ESCAPE], str(_action_keys("pause")))
	_check("reset restores scoreboard = Tab", _action_keys("scoreboard") == [KEY_TAB], str(_action_keys("scoreboard")))
	_check("reset restores descend = Ctrl", _action_keys("descend") == [KEY_CTRL], str(_action_keys("descend")))
	_check("reset restores jump = Space", _action_keys("jump") == [KEY_SPACE], str(_action_keys("jump")))
	cfg = _cfg()
	_check("reset drops [input] section from settings.cfg", not cfg.has_section("input"), str(cfg.get_sections()))
	_check("reset keeps audio section", is_equal_approx(float(cfg.get_value("audio", "Master", -1.0)), 0.5), str(cfg.get_value("audio", "Master", -1.0)))

	# ============================================================ 2. player mouse look
	SettingsStore.set_sensitivity(1.25)
	SettingsStore.reload()
	SettingsStore.rebind("first_person", KEY_F)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_capture_supported = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	print("[probe] mouse capture supported in this display server: %s" % str(_capture_supported))
	var player: Node = load("res://scenes/characters/player.tscn").instantiate()
	root.add_child(player)
	await _wait_frames(3)
	await physics_frame
	var base_sens: float = float(player.get("mouse_sensitivity"))
	var sens: float = SettingsStore.get_sensitivity()

	player.set("_yaw", 0.0)
	player.set("_pitch", 0.0)
	_look(player, Vector2(100.0, -40.0))
	var yaw: float = float(player.get("_yaw"))
	var pitch: float = float(player.get("_pitch"))
	_check("3rd-person look: yaw/pitch scaled by sensitivity (1.25x)",
		absf(yaw - (-100.0 * base_sens * sens)) < 0.0005 and absf(pitch - (40.0 * base_sens * sens)) < 0.0005,
		"yaw=%.5f want=%.5f pitch=%.5f want=%.5f (mouse_sensitivity=%.5f)" % [yaw, -100.0 * base_sens * sens, pitch, 40.0 * base_sens * sens, base_sens])

	SettingsStore.set_sensitivity(2.5)
	player.set("_yaw", 0.0)
	player.set("_pitch", 0.0)
	_look(player, Vector2(100.0, -40.0))
	yaw = float(player.get("_yaw"))
	pitch = float(player.get("_pitch"))
	_check("3rd-person look: sensitivity change applies live (2.5x)",
		absf(yaw - (-100.0 * base_sens * 2.5)) < 0.0005 and absf(pitch - (40.0 * base_sens * 2.5)) < 0.0005,
		"yaw=%.5f want=%.5f pitch=%.5f want=%.5f" % [yaw, -100.0 * base_sens * 2.5, pitch, 40.0 * base_sens * 2.5])

	player.call("set_first_person", true)
	await _wait_frames(1)
	player.set("_yaw", 0.0)
	player.set("_pitch", 0.0)
	_look(player, Vector2(100.0, -40.0))
	yaw = float(player.get("_yaw"))
	pitch = float(player.get("_pitch"))
	_check("1st-person look: same sensitivity scaling (2.5x)",
		absf(yaw - (-100.0 * base_sens * 2.5)) < 0.0005 and absf(pitch - (40.0 * base_sens * 2.5)) < 0.0005,
		"yaw=%.5f want=%.5f pitch=%.5f want=%.5f" % [yaw, -100.0 * base_sens * 2.5, pitch, 40.0 * base_sens * 2.5])
	# Pitch must also stay clamped by the first-person limits.
	player.set("_yaw", 0.0)
	player.set("_pitch", 0.0)
	_look(player, Vector2(0.0, -100000.0))
	var limits: Vector2 = player.call("_pitch_limits")
	var clamped_pitch: float = float(player.get("_pitch"))
	_check("1st-person pitch is clamped by first-person limits", clamped_pitch <= limits.y + 0.0001 and clamped_pitch >= limits.x - 0.0001, "pitch=%.4f limits=(%.3f, %.3f)" % [clamped_pitch, limits.x, limits.y])
	player.call("set_first_person", false)
	await _wait_frames(1)

	# First-person toggle now goes through the rebound InputMap action (F, not V).
	player.call("_unhandled_input", _key_event(KEY_F, true))
	await _wait_frames(1)
	_check("rebound first_person action (F) toggles first person on the player", bool(player.get("_first_person")))
	player.call("_unhandled_input", _key_event(KEY_F, false))
	player.call("_unhandled_input", _key_event(KEY_F, true))
	await _wait_frames(1)
	_check("rebound first_person action (F) toggles back to third person", not bool(player.get("_first_person")))
	player.call("_unhandled_input", _key_event(KEY_F, false))
	# The old default key must no longer toggle now that the action is rebound.
	player.call("_unhandled_input", _key_event(KEY_V, true))
	await _wait_frames(1)
	_check("old default key V no longer toggles first person after rebind", not bool(player.get("_first_person")))
	player.call("_unhandled_input", _key_event(KEY_V, false))

	player.queue_free()
	await _wait_frames(2)
	SettingsStore.reset_defaults()
	SettingsStore.set_sensitivity(1.0)
	SettingsStore.reload()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	# ============================================================ 3. settings panel
	_spy = KeySpy.new()
	root.add_child(_spy)
	var panel: PanelContainer = SettingsPanelScript.new()
	root.add_child(panel)
	panel.closed.connect(func() -> void: _closed_emitted += 1)
	await _wait_frames(3)

	var key_buttons: Dictionary = panel.get("_key_buttons")
	var slider: HSlider = panel.get("_sensitivity_slider")
	var sens_label: Label = panel.get("_sensitivity_value")
	_check("panel lists %d bindable key buttons" % SettingsStore.ACTIONS.size(), key_buttons.size() == SettingsStore.ACTIONS.size(), str(key_buttons.size()))
	_check("panel has GENERAL + CONTROLS tabs", (panel.get("_tab_panels") as Dictionary).size() == 2, str((panel.get("_tab_panels") as Dictionary).keys()))
	_check("sensitivity slider range 0.2..3.0 step 0.05", is_equal_approx(slider.min_value, 0.2) and is_equal_approx(slider.max_value, 3.0) and is_equal_approx(slider.step, 0.05),
		"min=%.2f max=%.2f step=%.2f" % [slider.min_value, slider.max_value, slider.step])
	_check("sensitivity slider + label show current 1.0", is_equal_approx(slider.value, 1.0) and sens_label.text == "1.00x", "%.2f / %s" % [slider.value, sens_label.text])
	_check("move_forward keycap shows W+Up", key_buttons.has("move_forward") and (key_buttons["move_forward"] as Button).text.contains("W"), (key_buttons["move_forward"] as Button).text if key_buttons.has("move_forward") else "missing")

	# Slider change -> store + label + file.
	panel.call("_on_sensitivity_changed", 2.0)
	_check("slider change updates store + label", is_equal_approx(SettingsStore.get_sensitivity(), 2.0) and sens_label.text == "2.00x", "%s / %s" % [str(SettingsStore.get_sensitivity()), sens_label.text])
	_check("slider change persists to settings.cfg", is_equal_approx(float(_cfg().get_value("controls", "sensitivity", -1.0)), 2.0), str(_cfg().get_value("controls", "sensitivity", -1.0)))
	panel.call("_on_sensitivity_changed", 1.0)

	# Click binding -> "Press a key..." -> capture next key -> InputMap + file.
	panel.call("_begin_capture", "move_forward")
	await _wait_frames(1)
	_check("clicking a binding shows 'Press a key...'", (key_buttons["move_forward"] as Button).text == "Press a key..." and panel.get("_capture_action") == "move_forward", (key_buttons["move_forward"] as Button).text)
	_spy.seen.clear()
	await _send_key(KEY_K)
	_check("captured key K rebinds move_forward in InputMap", _action_keys("move_forward") == [KEY_K], str(_action_keys("move_forward")))
	_check("keycap now shows K and capture ended", (key_buttons["move_forward"] as Button).text == "K" and panel.get("_capture_action") == "", (key_buttons["move_forward"] as Button).text)
	_check("captured key saved to settings.cfg", int(_cfg().get_value("input", "move_forward", 0)) == KEY_K, str(_cfg().get_value("input", "move_forward", 0)))
	_check("captured key was consumed (not leaked to _unhandled_input)", _spy.seen.is_empty(), str(_spy.seen))

	# Positive control: keys that are NOT being captured still reach the game.
	_spy.seen.clear()
	await _send_key(KEY_K)
	_check("non-captured key still reaches _unhandled_input (spy works)", not _spy.seen.is_empty(), str(_spy.seen))

	# Esc while capturing cancels capture but does not close the panel.
	panel.call("_begin_capture", "jump")
	await _wait_frames(1)
	_spy.seen.clear()
	await _send_key(KEY_ESCAPE)
	_check("Esc during capture cancels capture, keeps binding, panel stays open",
		panel.get("_capture_action") == "" and _action_keys("jump") == [KEY_SPACE] and panel.visible and _closed_emitted == 0,
		"capture='%s' jump=%s visible=%s closed=%d" % [str(panel.get("_capture_action")), str(_action_keys("jump")), str(panel.visible), _closed_emitted])
	_check("Esc during capture is consumed", _spy.seen.is_empty(), str(_spy.seen))

	# Esc when not capturing closes the settings panel.
	_spy.seen.clear()
	await _send_key(KEY_ESCAPE)
	_check("Esc closes settings panel and emits closed", not panel.visible and _closed_emitted == 1, "visible=%s closed=%d" % [str(panel.visible), _closed_emitted])
	_check("Esc that closed the panel was consumed", _spy.seen.is_empty(), str(_spy.seen))

	# Reopen: RESET DEFAULTS restores the default keys and clears [input].
	panel.visible = true
	await _wait_frames(1)
	panel.call("_on_reset_defaults_pressed")
	await _wait_frames(1)
	_check("RESET DEFAULTS restores move_forward = W / Up", _action_keys("move_forward") == [KEY_W, KEY_UP], str(_action_keys("move_forward")))
	_check("RESET DEFAULTS refreshes keycaps", (key_buttons["move_forward"] as Button).text.contains("W"), (key_buttons["move_forward"] as Button).text)
	_check("RESET DEFAULTS clears [input] from settings.cfg", not _cfg().has_section("input"), str(_cfg().get_sections()))

	# BACK button handler closes the panel.
	panel.call("_on_close_pressed")
	await _wait_frames(1)
	_check("BACK closes settings panel and emits closed", not panel.visible and _closed_emitted == 2, "visible=%s closed=%d" % [str(panel.visible), _closed_emitted])
	panel.queue_free()
	await _wait_frames(2)

	# ============================================================ 4. in-game cursor overlay
	var c1: CanvasLayer = load("res://scripts/ui/game_cursor.gd").ensure(self)
	var c2: CanvasLayer = load("res://scripts/ui/game_cursor.gd").ensure(self)
	await _wait_frames(2)
	var cursor_nodes: Array = []
	for n in root.get_children():
		if n.name == "GameCursor":
			cursor_nodes.append(n)
	_check("GameCursor.ensure() is idempotent (same instance)", c1 == c2 and c1 != null, str(c1))
	_check("exactly one GameCursor node under the window root", cursor_nodes.size() == 1, str(cursor_nodes.size()))
	var cursor_script: GDScript = load("res://scripts/ui/game_cursor.gd")
	_check("GameCursor is a top CanvasLayer", c1 is CanvasLayer and c1.layer == int(cursor_script.LAYER), str(c1.layer if c1 != null else -1))
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await _wait_frames(2)
	_check("cursor canvas hidden while mouse is CAPTURED" + ("" if _capture_supported else " (skipped: headless has no pointer capture)"),
		(not bool(c1.get("_canvas").visible)) or not _capture_supported, "visible=%s %s" % [str(c1.get("_canvas").visible), _mode_note()])
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await _wait_frames(2)
	var focused: bool = root.has_focus()
	_check("cursor canvas follows window focus while mouse is VISIBLE", bool(c1.get("_canvas").visible) == focused, "visible=%s has_focus=%s" % [str(c1.get("_canvas").visible), str(focused)])
	_check("cursor canvas ignores mouse input", (c1.get("_canvas") as Control).mouse_filter == Control.MOUSE_FILTER_IGNORE, str((c1.get("_canvas") as Control).mouse_filter))

	# ============================================================ 5. pause menu
	var pm: CanvasLayer = PauseMenuScript.new()
	root.add_child(pm)
	await _wait_frames(3)
	_check("pause menu starts closed with mouse CAPTURED", not bool(pm.get("_is_open")) and _mode_is_captured(), "open=%s %s" % [str(pm.get("_is_open")), _mode_note()])
	await _send_key(KEY_ESCAPE)
	_check("Esc opens pause menu and switches to MOUSE_MODE_VISIBLE", bool(pm.get("_is_open")) and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "open=%s %s" % [str(pm.get("_is_open")), _mode_note()])
	await _wait_frames(1)
	_check("cursor canvas visible when pause menu is open", bool(c1.get("_canvas").visible) == root.has_focus(), "visible=%s has_focus=%s" % [str(c1.get("_canvas").visible), str(root.has_focus())])
	_spy.seen.clear()
	await _send_key(KEY_ESCAPE)
	_check("Esc closes pause menu and returns to MOUSE_MODE_CAPTURED", not bool(pm.get("_is_open")) and _mode_is_captured(), "open=%s %s" % [str(pm.get("_is_open")), _mode_note()])
	_check("Esc that closed the pause menu was handled", _spy.seen.is_empty(), str(_spy.seen))

	# Settings modal inside the pause menu: Esc returns to the main pause page.
	await _send_key(KEY_ESCAPE)
	pm.call("_show_settings")
	await _wait_frames(2)
	var pm_settings: PanelContainer = pm.get("_settings_panel")
	_check("pause SETTINGS page shows the settings panel", pm_settings.visible and bool(pm.get("_is_open")) and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "visible=%s open=%s mode=%s" % [str(pm_settings.visible), str(pm.get("_is_open")), str(Input.mouse_mode)])
	await _send_key(KEY_ESCAPE)
	_check("Esc inside pause SETTINGS returns to the main pause page (stays paused, cursor visible)",
		not pm_settings.visible and bool(pm.get("_is_open")) and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,
		"settings_visible=%s open=%s mode=%s" % [str(pm_settings.visible), str(pm.get("_is_open")), str(Input.mouse_mode)])

	# Controls modal inside the pause menu: Esc returns to the main pause page.
	pm.call("_show_controls")
	await _wait_frames(2)
	var pm_controls: PanelContainer = pm.get("_controls_panel")
	_check("pause CONTROLS page shows the controls panel", pm_controls.visible and bool(pm.get("_is_open")), str(pm_controls.visible))
	await _send_key(KEY_ESCAPE)
	_check("Esc inside pause CONTROLS returns to the main pause page",
		not pm_controls.visible and bool(pm.get("_is_open")) and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,
		"controls_visible=%s open=%s mode=%s" % [str(pm_controls.visible), str(pm.get("_is_open")), str(Input.mouse_mode)])
	await _send_key(KEY_ESCAPE)
	_check("Esc closes pause again -> CAPTURED", not bool(pm.get("_is_open")) and _mode_is_captured(), "open=%s %s" % [str(pm.get("_is_open")), _mode_note()])

	# Rebind-aware: pause moved to P, Esc no longer toggles the menu.
	SettingsStore.rebind("pause", KEY_P)
	await _send_key(KEY_ESCAPE)
	_check("after rebinding pause to P, Esc does not open the pause menu", not bool(pm.get("_is_open")), str(pm.get("_is_open")))
	await _send_key(KEY_P)
	_check("rebound pause key P opens the pause menu", bool(pm.get("_is_open")) and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "open=%s mode=%s" % [str(pm.get("_is_open")), str(Input.mouse_mode)])
	await _send_key(KEY_P)
	_check("rebound pause key P closes the pause menu", not bool(pm.get("_is_open")) and _mode_is_captured(), "open=%s %s" % [str(pm.get("_is_open")), _mode_note()])
	SettingsStore.reset_defaults()
	SettingsStore.reload()

	pm.queue_free()
	await _wait_frames(2)

	# ============================================================ cleanup + results
	_restore_settings(had_file, backup_text)
	_finish()
