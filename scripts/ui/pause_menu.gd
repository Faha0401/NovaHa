extends CanvasLayer
##
## Multiplayer-safe Pause Menu:
## - Never sets get_tree().paused = true (world/players keep running).
## - Applies a full-screen blur + dark tint filter behind the cartoon menu.
## - Toggles on Esc; frees mouse when open and re-captures on Resume.
##

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const SettingsPanelScript := preload("res://scripts/ui/settings_panel.gd")
const ControlsPanelScript := preload("res://scripts/ui/controls_panel.gd")
const SettingsStore := preload("res://scripts/ui/settings_store.gd")
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")
const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")
const TITLE_SCENE := "res://scenes/ui/title_screen.tscn"

const BLUR_SHADER := """
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float blur_amount : hint_range(0.0, 1.0) = 1.0;

void fragment() {
	vec2 px = SCREEN_PIXEL_SIZE * (2.5 * blur_amount);
	vec3 col = vec3(0.0);
	for (int i = -1; i <= 1; i++) {
		for (int j = -1; j <= 1; j++) {
			col += texture(screen_tex, SCREEN_UV + vec2(float(i), float(j)) * px).rgb;
		}
	}
	col /= 9.0;
	col = mix(col, vec3(0.04, 0.06, 0.10), 0.42 * blur_amount);
	COLOR = vec4(col, 1.0);
}
"""

var _is_open: bool = false
var _blur_rect: ColorRect
var _center: CenterContainer
var _menu_panel: PanelContainer
var _settings_panel: PanelContainer
var _controls_panel: PanelContainer
## Tick (msec) when the cursor loss auto-opened the pause menu. The Web
## browser's Esc key that released the pointer lock must not toggle it again.
var _auto_paused_ms: int = -1000000


func _ready() -> void:
	layer = 30
	# Loads user://settings.cfg (key bindings + mouse sensitivity) and makes
	# sure the in-game cursor / runtime InputMap actions exist.
	SettingsStore.ensure_loaded()
	var cursor := GameCursorScript.ensure(get_tree())
	if cursor != null:
		cursor.connect("capture_lost", _on_capture_lost)
	SettingsPanelScript.apply_saved_graphics(get_tree())
	SettingsPanelScript.apply_saved_audio()
	_build_ui()
	_set_open(false)


func _on_capture_lost() -> void:
	# Web: the browser released the pointer lock on its own (Esc). Open the
	# pause menu so the game does not keep running with a normal mouse pointer.
	if _is_open:
		return
	_auto_paused_ms = Time.get_ticks_msec()
	_set_open(true)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and InputMap.has_action("pause") and event.is_action_pressed("pause"):
		if _settings_panel.visible or _controls_panel.visible:
			_show_main_pause()
		elif _is_open and Time.get_ticks_msec() - _auto_paused_ms < 350:
			# Same Esc keypress that let the browser release pointer lock
			# (capture_lost already opened the pause menu).
			pass
		else:
			_set_open(not _is_open)
		get_viewport().set_input_as_handled()


func _build_ui() -> void:
	_blur_rect = ColorRect.new()
	_blur_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_blur_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	if OS.has_feature("web") or SettingsPanelScript.is_low_quality_active():
		_blur_rect.color = Color(0.04, 0.06, 0.11, 0.74)
	else:
		var copy := BackBufferCopy.new()
		copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
		add_child(copy)
		var mat := ShaderMaterial.new()
		var sh := Shader.new()
		sh.code = BLUR_SHADER
		mat.shader = sh
		mat.set_shader_parameter("blur_amount", 1.0)
		_blur_rect.material = mat
	add_child(_blur_rect)

	_center = CenterContainer.new()
	_center.theme = UiStyle.get_theme()
	_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_center)

	_menu_panel = PanelContainer.new()
	_menu_panel.custom_minimum_size = Vector2(420, 0)
	_menu_panel.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.11, 0.14, 0.21, 0.96), 20, 5, 8))
	_center.add_child(_menu_panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 16)
	_menu_panel.add_child(col)

	var title := Label.new()
	title.text = "PAUSED"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(title, 48, Color.WHITE, 16)
	col.add_child(title)

	var resume_btn := _make_btn("RESUME", Color(0.22, 0.76, 0.34))
	resume_btn.pressed.connect(func() -> void: _set_open(false))
	col.add_child(resume_btn)

	var settings_btn := _make_btn("SETTINGS", Color(0.22, 0.56, 0.92))
	settings_btn.pressed.connect(_show_settings)
	col.add_child(settings_btn)

	var controls_btn := _make_btn("CONTROLS", Color(0.95, 0.62, 0.14))
	controls_btn.pressed.connect(_show_controls)
	col.add_child(controls_btn)

	var menu_btn := _make_btn("MAIN MENU", Color(0.88, 0.28, 0.28))
	menu_btn.pressed.connect(_on_main_menu)
	col.add_child(menu_btn)

	_settings_panel = SettingsPanelScript.new()
	_settings_panel.visible = false
	_settings_panel.closed.connect(_show_main_pause)
	_center.add_child(_settings_panel)

	_controls_panel = ControlsPanelScript.new()
	_controls_panel.visible = false
	_controls_panel.closed.connect(_show_main_pause)
	_center.add_child(_controls_panel)


func _make_btn(text: String, color: Color) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(0, 68)
	UiStyle.style_button(btn, color, 32, 11)
	return btn


func _set_open(open: bool) -> void:
	_is_open = open
	_blur_rect.visible = open
	_center.visible = open
	# While the pause menu (or its settings / controls pages) is open the local
	# player must not move, look or cast anything — the world keeps running for
	# online fairness, but keyboard input is ignored until Resume / Esc.
	if is_inside_tree():
		get_tree().call_group("playable", "set_input_blocked", open)
	if open:
		_show_main_pause()
		GameCursorScript.release()
	else:
		_settings_panel.visible = false
		_controls_panel.visible = false
		GameCursorScript.capture(get_tree())


func _exit_tree() -> void:
	# Scene change / menu teardown while open must never leave the player frozen.
	if is_inside_tree():
		get_tree().call_group("playable", "set_input_blocked", false)


func _show_main_pause() -> void:
	_menu_panel.visible = true
	_settings_panel.visible = false
	_controls_panel.visible = false


func _show_settings() -> void:
	_menu_panel.visible = false
	_settings_panel.visible = true
	_controls_panel.visible = false


func _show_controls() -> void:
	_menu_panel.visible = false
	_controls_panel.visible = true
	_settings_panel.visible = false


func _on_main_menu() -> void:
	GameCursorScript.release()
	# Leave the room (clean disconnect) before returning to the title screen;
	# a bare scene change would keep NetSession attached to the old room.
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and is_instance_valid(gm) and gm.has_method("leave_to_title"):
		gm.call("leave_to_title")
		return
	# No match node (e.g. the menu was opened in a non-match scene): still go
	# through the loading screen so the title is fully built when shown.
	LoadingScreenScript.load_scene(get_tree(), TITLE_SCENE)
