extends PanelContainer
##
## Shared Settings modal used by both the Title Screen and Pause Menu.
## Persists audio bus volumes, fullscreen mode, and web/low-quality graphics
## preset to user://settings.cfg.
##

signal closed

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const SETTINGS_PATH := "user://settings.cfg"

var _sliders: Dictionary = {}
var _fullscreen_check: CheckButton
var _low_quality_check: CheckButton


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


func _ready() -> void:
	theme = UiStyle.get_theme()
	custom_minimum_size = Vector2(520, 0)
	add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.11, 0.14, 0.21, 0.96), 20, 5, 8))

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 16)
	add_child(root)

	var title := Label.new()
	title.text = "SETTINGS"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(title, 42, Color.WHITE, 14)
	root.add_child(title)

	for bus_name in ["Master", "Music", "SFX", "Voice"]:
		_add_volume_row(root, bus_name)

	var fs_row := HBoxContainer.new()
	fs_row.add_theme_constant_override("separation", 12)
	root.add_child(fs_row)

	var fs_label := Label.new()
	fs_label.text = "Fullscreen"
	fs_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiStyle.style_label(fs_label, 24, Color.WHITE, 8)
	fs_row.add_child(fs_label)

	_fullscreen_check = CheckButton.new()
	_fullscreen_check.focus_mode = Control.FOCUS_NONE
	_fullscreen_check.button_pressed = DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
	_fullscreen_check.toggled.connect(_on_fullscreen_toggled)
	fs_row.add_child(_fullscreen_check)

	var gfx_row := HBoxContainer.new()
	gfx_row.add_theme_constant_override("separation", 12)
	root.add_child(gfx_row)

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

	var close_btn := Button.new()
	close_btn.text = "BACK"
	close_btn.custom_minimum_size = Vector2(0, 64)
	UiStyle.style_button(close_btn, Color(0.22, 0.56, 0.92), 30, 10)
	close_btn.pressed.connect(_on_close_pressed)
	root.add_child(close_btn)

	_load_settings()


func _add_volume_row(parent: VBoxContainer, bus_name: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)

	var label := Label.new()
	label.text = bus_name
	label.custom_minimum_size = Vector2(130, 0)
	UiStyle.style_label(label, 24, Color.WHITE, 8)
	row.add_child(label)

	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.05
	slider.value = 1.0
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.focus_mode = Control.FOCUS_NONE
	slider.value_changed.connect(func(v: float) -> void: _on_volume_changed(bus_name, v))
	row.add_child(slider)
	_sliders[bus_name] = slider


func _on_volume_changed(bus_name: String, linear_val: float) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx >= 0:
		AudioServer.set_bus_mute(idx, linear_val <= 0.001)
		AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(linear_val, 0.001)))
	_save_settings()


func _on_fullscreen_toggled(enabled: bool) -> void:
	DisplayServer.window_set_mode(
		DisplayServer.WINDOW_MODE_FULLSCREEN if enabled else DisplayServer.WINDOW_MODE_WINDOWED
	)
	_save_settings()


func _on_low_quality_toggled(_enabled: bool) -> void:
	_save_settings()
	apply_saved_graphics(get_tree())


func _on_close_pressed() -> void:
	visible = false
	closed.emit()


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	for bus_name in _sliders:
		var slider: HSlider = _sliders[bus_name]
		cfg.set_value("audio", bus_name, slider.value)
	cfg.set_value("display", "fullscreen", _fullscreen_check.button_pressed)
	cfg.set_value("graphics", "low_quality", _low_quality_check.button_pressed)
	cfg.save(SETTINGS_PATH)


func _load_settings() -> void:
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
	var fs: bool = bool(cfg.get_value("display", "fullscreen", false))
	_fullscreen_check.set_pressed_no_signal(fs)
	var low: bool = bool(cfg.get_value("graphics", "low_quality", OS.has_feature("web")))
	_low_quality_check.set_pressed_no_signal(low)
