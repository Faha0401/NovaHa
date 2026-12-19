extends PanelContainer
##
## Shared Settings modal used by both the Title Screen and Pause Menu.
## Persists audio bus volumes, fullscreen mode, web/low-quality graphics
## preset, mouse sensitivity and key bindings to user://settings.cfg.
##
## Two tabs:
##   GENERAL  - mouse sensitivity, volume sliders, fullscreen, fast web GFX.
##   CONTROLS - click a key, press the new key (Esc cancels), RESET DEFAULTS.
## Key bindings are pushed into the InputMap through settings_store.gd, which
## the player controller / pause menu / HUD read at runtime.
##

signal closed

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const SettingsStore := preload("res://scripts/ui/settings_store.gd")
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")
const SETTINGS_PATH := "user://settings.cfg"

const KEYCAP_BASE := Color(0.24, 0.32, 0.48, 1.0)
const TAB_ACTIVE := Color(0.22, 0.56, 0.92, 1.0)
const TAB_INACTIVE := Color(0.20, 0.24, 0.34, 1.0)

var _sliders: Dictionary = {}
var _fullscreen_check: CheckButton
var _low_quality_check: CheckButton
var _sensitivity_slider: HSlider
var _sensitivity_value: Label
var _tab_buttons: Dictionary = {}
var _tab_panels: Dictionary = {}
var _key_buttons: Dictionary = {}
var _capture_action: String = ""
var _fullscreen_toggle_ms: int = -100000
var _fullscreen_sync_accum: float = 0.0


## True when the game window is ACTUALLY fullscreen right now. The saved
## [display] fullscreen flag is only a boot-time request: on the Web the
## browser can leave fullscreen on its own (Esc / F11), so the checkbox must
## show the live state instead of blindly trusting the cfg value.
static func is_fullscreen_active() -> bool:
	if OS.has_feature("web"):
		var dom = JavaScriptBridge.eval(
			"!!(document.fullscreenElement || document.webkitFullscreenElement || document.msFullscreenElement)",
			true
		)
		if dom != null:
			return bool(dom)
	var mode := DisplayServer.window_get_mode()
	return mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN


static func is_low_quality_active() -> bool:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK and cfg.has_section_key("graphics", "low_quality"):
		return bool(cfg.get_value("graphics", "low_quality", OS.has_feature("web")))
	return OS.has_feature("web")


static func apply_saved_graphics(tree: SceneTree) -> void:
	if tree == null or tree.root == null:
		return
	var low := is_low_quality_active()
	var vp := tree.root
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = 0.78 if low else 1.0
	vp.msaa_3d = Viewport.MSAA_DISABLED if low else Viewport.MSAA_2X
	var scene := tree.current_scene
	if scene != null:
		for light in scene.find_children("*", "DirectionalLight3D", true, false):
			# Low quality (the Web default) keeps the sun shadow on: turning it
			# off made the whole world look flat and pale.
			(light as DirectionalLight3D).shadow_enabled = true


## Applies the saved audio bus volumes from user://settings.cfg. Must run at
## boot (Music._ready) and on the title / pause menu, because the Settings
## panel is built lazily and used to be the only place that restored them.
## A fresh profile (no cfg / no [audio] section) keeps the bus layout defaults.
static func apply_saved_audio() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	if not cfg.has_section("audio"):
		return
	for bus_name in ["Master", "Music", "SFX", "Voice"]:
		if not cfg.has_section_key("audio", bus_name):
			continue
		var idx := AudioServer.get_bus_index(bus_name)
		if idx < 0:
			continue
		var v: float = clampf(float(cfg.get_value("audio", bus_name, 1.0)), 0.0, 1.0)
		AudioServer.set_bus_mute(idx, v <= 0.001)
		AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(v, 0.001)))


func _ready() -> void:
	SettingsStore.ensure_loaded()
	GameCursorScript.ensure(get_tree())
	theme = UiStyle.get_theme()
	custom_minimum_size = Vector2(560, 0)
	add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.11, 0.14, 0.21, 0.96), 20, 5, 8))

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 12)
	add_child(root)

	var title := Label.new()
	title.text = "SETTINGS"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(title, 42, Color.WHITE, 14)
	root.add_child(title)

	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 10)
	root.add_child(tab_row)
	for tab_id in ["general", "controls"]:
		var tab_btn := Button.new()
		tab_btn.text = tab_id.to_upper()
		tab_btn.custom_minimum_size = Vector2(0, 42)
		tab_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_style_compact_button(tab_btn, TAB_INACTIVE, 24, 4, 12, 4)
		var id: String = tab_id
		tab_btn.pressed.connect(func() -> void: _select_tab(id))
		tab_row.add_child(tab_btn)
		_tab_buttons[tab_id] = tab_btn

	var general_box := VBoxContainer.new()
	general_box.add_theme_constant_override("separation", 12)
	root.add_child(general_box)
	_tab_panels["general"] = general_box
	_build_general_tab(general_box)

	var controls_box := VBoxContainer.new()
	controls_box.add_theme_constant_override("separation", 8)
	root.add_child(controls_box)
	_tab_panels["controls"] = controls_box
	_build_controls_tab(controls_box)

	var close_btn := Button.new()
	close_btn.text = "BACK"
	close_btn.custom_minimum_size = Vector2(0, 54)
	UiStyle.style_button(close_btn, Color(0.22, 0.56, 0.92), 28, 10)
	close_btn.pressed.connect(_on_close_pressed)
	root.add_child(close_btn)

	_load_settings()
	_refresh_key_buttons()
	_select_tab("general")


func _build_general_tab(parent: VBoxContainer) -> void:
	var sens_row := HBoxContainer.new()
	sens_row.add_theme_constant_override("separation", 12)
	parent.add_child(sens_row)

	var sens_label := Label.new()
	sens_label.text = "Mouse Sensitivity"
	sens_label.custom_minimum_size = Vector2(190, 0)
	UiStyle.style_label(sens_label, 24, Color.WHITE, 8)
	sens_row.add_child(sens_label)

	_sensitivity_slider = HSlider.new()
	_sensitivity_slider.min_value = SettingsStore.SENSITIVITY_MIN
	_sensitivity_slider.max_value = SettingsStore.SENSITIVITY_MAX
	_sensitivity_slider.step = SettingsStore.SENSITIVITY_STEP
	_sensitivity_slider.value = SettingsStore.SENSITIVITY_DEFAULT
	_sensitivity_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sensitivity_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_sensitivity_slider.focus_mode = Control.FOCUS_NONE
	_sensitivity_slider.tooltip_text = "Camera mouse look speed (both first and third person)"
	_sensitivity_slider.value_changed.connect(_on_sensitivity_changed)
	sens_row.add_child(_sensitivity_slider)

	_sensitivity_value = Label.new()
	_sensitivity_value.text = "1.00x"
	_sensitivity_value.custom_minimum_size = Vector2(72, 0)
	_sensitivity_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	UiStyle.style_label(_sensitivity_value, 22, Color(1.0, 0.86, 0.38), 8)
	sens_row.add_child(_sensitivity_value)

	for bus_name in ["Master", "Music", "SFX", "Voice"]:
		_add_volume_row(parent, bus_name)

	var fs_row := HBoxContainer.new()
	fs_row.add_theme_constant_override("separation", 12)
	parent.add_child(fs_row)

	var fs_label := Label.new()
	fs_label.text = "Fullscreen"
	fs_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiStyle.style_label(fs_label, 24, Color.WHITE, 8)
	fs_row.add_child(fs_label)

	_fullscreen_check = CheckButton.new()
	_fullscreen_check.focus_mode = Control.FOCUS_NONE
	_fullscreen_check.button_pressed = is_fullscreen_active()
	_fullscreen_check.toggled.connect(_on_fullscreen_toggled)
	fs_row.add_child(_fullscreen_check)

	var gfx_row := HBoxContainer.new()
	gfx_row.add_theme_constant_override("separation", 12)
	parent.add_child(gfx_row)

	var gfx_label := Label.new()
	gfx_label.text = "Fast Web GFX"
	gfx_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiStyle.style_label(gfx_label, 24, Color.WHITE, 8)
	gfx_row.add_child(gfx_label)

	_low_quality_check = CheckButton.new()
	_low_quality_check.focus_mode = Control.FOCUS_NONE
	_low_quality_check.button_pressed = is_low_quality_active()
	_low_quality_check.toggled.connect(_on_low_quality_toggled)
	gfx_row.add_child(_low_quality_check)


func _build_controls_tab(parent: VBoxContainer) -> void:
	var hint := Label.new()
	hint.text = "Click a key, then press the new key. ESC cancels."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	UiStyle.style_label(hint, 17, Color(0.80, 0.86, 0.95), 6)
	parent.add_child(hint)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 300)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = false
	parent.add_child(scroll)

	var rows_box := VBoxContainer.new()
	rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows_box.add_theme_constant_override("separation", 6)
	scroll.add_child(rows_box)

	for meta in SettingsStore.ACTIONS:
		var action := str(meta["action"])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		rows_box.add_child(row)

		var label := Label.new()
		label.text = str(meta["label"])
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		UiStyle.style_label(label, 22, Color.WHITE, 8)
		row.add_child(label)

		var key_btn := Button.new()
		key_btn.custom_minimum_size = Vector2(180, 34)
		key_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_style_compact_button(key_btn, KEYCAP_BASE, 20, 4, 10, 3)
		key_btn.pressed.connect(_begin_capture.bind(action))
		row.add_child(key_btn)
		_key_buttons[action] = key_btn

	var reset_btn := Button.new()
	reset_btn.text = "RESET DEFAULTS"
	reset_btn.custom_minimum_size = Vector2(0, 42)
	_style_compact_button(reset_btn, Color(0.80, 0.36, 0.22), 24, 5, 14, 5)
	reset_btn.pressed.connect(_on_reset_defaults_pressed)
	parent.add_child(reset_btn)


func _style_compact_button(btn: Button, base_color: Color, font_size: int, margin: int, corner: int, border: int) -> void:
	UiStyle.style_button(btn, base_color, font_size, 8)
	for state in ["normal", "hover", "pressed", "disabled"]:
		var sb := btn.get_theme_stylebox(state)
		if sb is StyleBoxFlat:
			var box: StyleBoxFlat = sb
			box.set_content_margin_all(margin)
			box.set_corner_radius_all(corner)
			box.set_border_width_all(border)
			box.shadow_size = 0 if state == "pressed" else 2
			box.shadow_offset = Vector2(0, 2)


func _add_volume_row(parent: VBoxContainer, bus_name: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)

	var label := Label.new()
	label.text = bus_name
	label.custom_minimum_size = Vector2(190, 0)
	UiStyle.style_label(label, 24, Color.WHITE, 8)
	row.add_child(label)

	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.05
	slider.value = 1.0
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.focus_mode = Control.FOCUS_NONE
	slider.value_changed.connect(func(v: float) -> void: _on_volume_changed(bus_name, v))
	row.add_child(slider)
	_sliders[bus_name] = slider


func _select_tab(tab_id: String) -> void:
	_cancel_capture()
	for id in _tab_panels:
		(_tab_panels[id] as Control).visible = id == tab_id
	for id in _tab_buttons:
		var btn: Button = _tab_buttons[id]
		_style_compact_button(btn, TAB_ACTIVE if id == tab_id else TAB_INACTIVE, 24, 4, 12, 4)


func _on_sensitivity_changed(value: float) -> void:
	SettingsStore.set_sensitivity(value)
	if _sensitivity_value != null:
		_sensitivity_value.text = "%.2fx" % SettingsStore.get_sensitivity()


func _on_reset_defaults_pressed() -> void:
	_cancel_capture()
	SettingsStore.reset_defaults()
	_refresh_key_buttons()


func _begin_capture(action: String) -> void:
	if not _key_buttons.has(action):
		return
	_capture_action = action
	_refresh_key_buttons()


func _cancel_capture() -> void:
	if _capture_action == "":
		return
	_capture_action = ""
	_refresh_key_buttons()


func _refresh_key_buttons() -> void:
	for action in _key_buttons:
		var btn: Button = _key_buttons[action]
		if action == _capture_action:
			btn.text = "Press a key..."
		else:
			btn.text = SettingsStore.get_key_text(str(action))


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if _capture_action != "":
		# While capturing, swallow keys / mouse clicks so the UI underneath
		# (BACK, tabs, pause-menu Esc handling, ...) does not react to the
		# same press that is meant for the binding.
		if event is InputEventKey:
			var key := event as InputEventKey
			if key.pressed:
				get_viewport().set_input_as_handled()
				if not key.echo:
					_commit_capture(key)
		elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
			get_viewport().set_input_as_handled()
			_cancel_capture()
		return
	if event is InputEventKey and event.pressed and not event.echo and _is_escape(event as InputEventKey):
		# Esc closes the settings modal (same as BACK).
		_on_close_pressed()
		get_viewport().set_input_as_handled()


func _commit_capture(key: InputEventKey) -> void:
	var keycode: int = key.physical_keycode if key.physical_keycode != 0 else key.keycode
	if keycode <= 0 or keycode == KEY_ESCAPE:
		_cancel_capture()
		return
	SettingsStore.rebind(_capture_action, keycode)
	_cancel_capture()


func _is_escape(key: InputEventKey) -> bool:
	var keycode: int = key.physical_keycode if key.physical_keycode != 0 else key.keycode
	return keycode == KEY_ESCAPE


func _notification(what: int) -> void:
	if what != NOTIFICATION_VISIBILITY_CHANGED:
		return
	if not is_visible_in_tree():
		_cancel_capture()
	elif _fullscreen_check != null:
		# Re-sync on every open: the browser or the OS may have changed the
		# real fullscreen state while the panel was hidden.
		_sync_fullscreen_check(false)


## Polls the real fullscreen state while the panel is visible so the checkbox
## follows browser-driven changes (Web Esc / F11) and the saved cfg never
## drifts away from reality. A short grace period after our own toggle avoids
## flapping while the browser's async fullscreen request is still pending.
func _process(delta: float) -> void:
	if _fullscreen_check == null or not is_visible_in_tree():
		return
	if Time.get_ticks_msec() - _fullscreen_toggle_ms < 1500:
		return
	_fullscreen_sync_accum += delta
	if _fullscreen_sync_accum < 0.25:
		return
	_fullscreen_sync_accum = 0.0
	_sync_fullscreen_check(true)


func _sync_fullscreen_check(persist_drift: bool) -> void:
	var actual := is_fullscreen_active()
	if _fullscreen_check.button_pressed == actual:
		return
	_fullscreen_check.set_pressed_no_signal(actual)
	if persist_drift:
		SettingsStore.set_section_values("display", {"fullscreen": actual})


func _on_volume_changed(bus_name: String, linear_val: float) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx >= 0:
		AudioServer.set_bus_mute(idx, linear_val <= 0.001)
		AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(linear_val, 0.001)))
	_save_settings()


func _on_fullscreen_toggled(enabled: bool) -> void:
	_fullscreen_toggle_ms = Time.get_ticks_msec()
	_fullscreen_sync_accum = 0.0
	DisplayServer.window_set_mode(
		DisplayServer.WINDOW_MODE_FULLSCREEN if enabled else DisplayServer.WINDOW_MODE_WINDOWED
	)
	_save_settings()


func _on_low_quality_toggled(_enabled: bool) -> void:
	_save_settings()
	apply_saved_graphics(get_tree())


func _on_close_pressed() -> void:
	_cancel_capture()
	visible = false
	closed.emit()


func _save_settings() -> void:
	# Merge-save only the audio/display/graphics keys: settings_store.gd owns
	# [controls] and [input] in the same file, so never rewrite the whole file.
	var audio_values := {}
	for bus_name in _sliders:
		var slider: HSlider = _sliders[bus_name]
		audio_values[bus_name] = slider.value
	SettingsStore.set_section_values("audio", audio_values)
	SettingsStore.set_section_values("display", {"fullscreen": _fullscreen_check.button_pressed})
	SettingsStore.set_section_values("graphics", {"low_quality": _low_quality_check.button_pressed})


func _load_settings() -> void:
	SettingsStore.ensure_loaded()
	if _sensitivity_slider != null:
		var sens: float = SettingsStore.get_sensitivity()
		_sensitivity_slider.set_value_no_signal(sens)
		if _sensitivity_value != null:
			_sensitivity_value.text = "%.2fx" % sens
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	for bus_name in _sliders:
		var v: float = float(cfg.get_value("audio", bus_name, 1.0))
		var slider: HSlider = _sliders[bus_name]
		slider.set_value_no_signal(v)
		var idx := AudioServer.get_bus_index(bus_name)
		if idx >= 0:
			AudioServer.set_bus_mute(idx, v <= 0.001)
			AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(v, 0.001)))
	# The saved [display] fullscreen flag is only a boot-time request; show
	# what the window is actually doing right now and heal a stale flag so the
	# cfg never claims fullscreen while the window is windowed (or vice versa).
	var saved_fs: bool = bool(cfg.get_value("display", "fullscreen", false))
	var actual_fs := is_fullscreen_active()
	_fullscreen_check.set_pressed_no_signal(actual_fs)
	if saved_fs != actual_fs:
		SettingsStore.set_section_values("display", {"fullscreen": actual_fs})
	var low: bool = bool(cfg.get_value("graphics", "low_quality", OS.has_feature("web")))
	_low_quality_check.set_pressed_no_signal(low)
