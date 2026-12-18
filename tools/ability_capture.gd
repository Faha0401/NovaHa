extends Node
## Ability Capture Studio — records Q/R ability motion on a transparent background
## so the user can make motion-based skill icons without the editor HUD.
##
## Run from the project root:
##     godot --path . tools/ability_capture.tscn
##
## Controls
##   1..7   switch character          WASD   move       Space  jump
##   Q      special ability           R      ultimate   LMB    attack
##   RMB drag  orbit camera           Wheel  zoom
##   C / F12   capture PNG            H      hide help  Esc    quit
##
## The city is hidden but its collision stays, so the character walks and stands
## on the invisible street. The viewport is transparent: captures have an alpha
## channel and can be used directly as an icon.
##
## Captures are written to res://dev-notes/ability-captures/ as
##   capture_<timestamp>.png   full-resolution RGBA shot
##   icon_<timestamp>.png      auto-trimmed 256x256 square (ready for assets/ui/skills/)

const MAIN_SCENE := "res://scenes/main.tscn"
const SAVE_DIR := "res://dev-notes/ability-captures"
const FONT_PATH := "res://assets/fonts/Kaph-Regular.ttf"
const ICON_SIZE := 256
const CHARACTERS: Array = ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship"]
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")

var _main: Node
var _player: Node3D
var _camera: Camera3D
var _key_light: DirectionalLight3D
var _fill_light: DirectionalLight3D
var _ui: CanvasLayer
var _help_panel: Control
var _status: Label
var _yaw: float = 0.0
var _pitch: float = deg_to_rad(10.0)
var _dist: float = 3.2
var _drag_right: bool = false
var _capturing: bool = false


func _ready() -> void:
	get_viewport().transparent_bg = true
	RenderingServer.set_default_clear_color(Color(0, 0, 0, 0))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SAVE_DIR))
	var packed := load(MAIN_SCENE) as PackedScene
	if packed == null:
		push_error("ability capture: cannot load %s" % MAIN_SCENE)
		return
	_main = packed.instantiate()
	add_child(_main)
	await get_tree().process_frame
	_strip_scene()
	_build_camera()
	_build_lights()
	_build_ui()
	_set_status("Ready — pick a character with 1..7, play Q/R, then press C to capture.")


## Hides everything that is not the character/ability; keeps physics alive.
func _strip_scene() -> void:
	_player = _main.get_node_or_null("Player") as Node3D
	var city := _main.get_node_or_null("Level/City") as Node3D
	if city != null:
		city.visible = false
	_hide_hud_tree(_main)
	# Pause menu / perf overlay stay off; Esc is ours in this tool.
	for path in ["PauseMenu", "PerfOverlay"]:
		var n := _main.get_node_or_null(path)
		if n != null:
			if n is CanvasLayer:
				(n as CanvasLayer).visible = false
			n.set_process(false)
			n.set_process_input(false)
			n.set_process_unhandled_input(false)
	# Transparent clear instead of the sky; keep ambient, sun and tonemap.
	var we := _main.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we != null and we.environment != null:
		we.environment.background_mode = Environment.BG_CLEAR_COLOR
		we.environment.fog_enabled = false
	# Free the mouse: our orbit camera owns it while the pointer is visible.
	GameCursorScript.release()


func _hide_hud_tree(node: Node) -> void:
	for c in node.get_children():
		if c is CanvasLayer:
			(c as CanvasLayer).visible = false
		_hide_hud_tree(c)


func _build_camera() -> void:
	_camera = Camera3D.new()
	_camera.name = "CaptureCamera"
	_camera.fov = 40.0
	_camera.near = 0.05
	_camera.far = 120.0
	add_child(_camera)
	_camera.current = true


## Studio lights that brighten the character from the viewer's side instead of
## relying on the scene's normal sun/ambient, so dark characters (Fulk, justsome,
## wong gau) read clearly on a transparent background.
func _build_lights() -> void:
	var we := _main.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we != null and we.environment != null:
		we.environment.ambient_light_energy = maxf(we.environment.ambient_light_energy, 0.55)
		we.environment.ambient_light_color = Color(0.72, 0.78, 0.90)
	_key_light = DirectionalLight3D.new()
	_key_light.name = "CaptureKey"
	_key_light.light_color = Color(1.0, 0.97, 0.92)
	_key_light.light_energy = 1.35
	_key_light.shadow_enabled = false
	add_child(_key_light)
	_fill_light = DirectionalLight3D.new()
	_fill_light.name = "CaptureFill"
	_fill_light.light_color = Color(0.72, 0.82, 1.0)
	_fill_light.light_energy = 0.45
	_fill_light.shadow_enabled = false
	add_child(_fill_light)


func _build_ui() -> void:
	_ui = CanvasLayer.new()
	_ui.name = "CaptureUI"
	_ui.layer = 20
	add_child(_ui)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(root)
	var font: Font = load(FONT_PATH) as Font

	_help_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.07, 0.12, 0.78)
	sb.set_corner_radius_all(12)
	sb.set_content_margin_all(14)
	_help_panel.add_theme_stylebox_override("panel", sb)
	_help_panel.position = Vector2(18, 16)
	_help_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_help_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	_help_panel.add_child(box)
	box.add_child(_mk_label("ABILITY CAPTURE STUDIO", font, 22, Color(1.0, 0.85, 0.35)))
	for line in [
		"Q special  ·  R ultimate  ·  LMB attack  ·  WASD move  ·  Space jump",
		"1..7 switch character",
		"RMB drag: orbit camera  ·  Wheel: zoom",
		"C / F12: capture PNG  ·  H: hide this panel  ·  Esc: quit",
		"Transparent background. Captures -> dev-notes/ability-captures/ (raw + 256 icon)",
	]:
		box.add_child(_mk_label(line, font, 17, Color(0.92, 0.95, 1.0)))

	_status = _mk_label("", font, 18, Color(0.75, 1.0, 0.8))
	_status.anchor_left = 0.0
	_status.anchor_right = 1.0
	_status.anchor_top = 1.0
	_status.anchor_bottom = 1.0
	_status.offset_top = -56.0
	_status.offset_bottom = -22.0
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_status)


func _mk_label(text: String, font: Font, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	if font != null:
		l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0.04, 0.05, 0.09, 0.95))
	l.add_theme_constant_override("outline_size", 6)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _set_status(text: String) -> void:
	if _status != null:
		_status.text = text


func _process(_delta: float) -> void:
	if _player == null or _camera == null:
		return
	# Keep the player's movement basis aligned with the orbit camera so WASD
	# always walks relative to what the capture view shows.
	_player.set("_yaw", _yaw)
	_update_camera()


func _update_camera() -> void:
	var target := _player.global_position + Vector3(0.0, 0.95, 0.0)
	var offset := Vector3(
		sin(_yaw) * cos(_pitch),
		sin(_pitch),
		cos(_yaw) * cos(_pitch)
	) * _dist
	_camera.global_position = target + offset
	_camera.look_at(target, Vector3.UP)
	# Key light sits above the camera and aims at the character.
	if _key_light != null:
		_key_light.global_position = target + offset * 1.15 + Vector3(0.0, 1.4, 0.0)
		_key_light.look_at(target, Vector3.UP)
	# Fill light comes from the opposite low side with a cool colour.
	if _fill_light != null:
		_fill_light.global_position = target + Vector3(-offset.x, 0.0, -offset.z) + Vector3(0.0, 1.0, 0.0)
		_fill_light.look_at(target, Vector3.UP)


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			if _player != null and _player.has_method("play_attack"):
				_player.call("play_attack")
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_drag_right = mb.pressed
			get_viewport().set_input_as_handled()
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_dist = clampf(_dist * 0.9, 1.0, 18.0)
			get_viewport().set_input_as_handled()
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_dist = clampf(_dist * 1.1, 1.0, 18.0)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _drag_right:
		var mm := event as InputEventMouseMotion
		_yaw -= mm.relative.x * 0.007
		_pitch = clampf(_pitch + mm.relative.y * 0.006, deg_to_rad(-15.0), deg_to_rad(80.0))
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).keycode:
			KEY_C, KEY_F12:
				_capture()
				get_viewport().set_input_as_handled()
			KEY_H:
				_help_panel.visible = not _help_panel.visible
				get_viewport().set_input_as_handled()
			KEY_ESCAPE:
				get_tree().quit()
				get_viewport().set_input_as_handled()
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7:
				# Handled by the player too; this keeps switching reliable even if
				# its own input path changes.
				var idx := (event as InputEventKey).keycode - KEY_1
				if idx >= 0 and idx < CHARACTERS.size() and _player != null and _player.has_method("select_character"):
					_player.call("select_character", CHARACTERS[idx])
					_set_status("Character: %s" % str(CHARACTERS[idx]))


func _capture() -> void:
	if _capturing or _player == null:
		return
	_capturing = true
	var gc := get_tree().root.get_node_or_null("GameCursor") as CanvasLayer
	var gc_visible := true
	if gc != null:
		gc_visible = gc.visible
		gc.visible = false
	_ui.visible = false
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if gc != null:
		gc.visible = gc_visible
	_ui.visible = true
	_capturing = false
	if img == null:
		_set_status("Capture failed — no viewport image.")
		return
	img.convert(Image.FORMAT_RGBA8)
	var stamp := Time.get_datetime_string_from_system(false, true)
	stamp = stamp.replace("-", "").replace(":", "").replace("T", "_").replace(" ", "_")
	var dir := ProjectSettings.globalize_path(SAVE_DIR)
	var full_path := "%s/capture_%s.png" % [dir, stamp]
	var err := img.save_png(full_path)
	var icon_path := "%s/icon_%s.png" % [dir, stamp]
	var icon := _make_icon(img)
	var icon_ok := false
	if icon != null:
		icon_ok = icon.save_png(icon_path) == OK
	if err != OK:
		_set_status("Capture failed (error %d)." % err)
		return
	print("[ability-capture] saved ", full_path, " icon=", icon_path if icon_ok else "none")
	_set_status("Captured -> %s  (%s)" % [full_path, "icon OK" if icon_ok else "no opaque pixels"])


## Crops the capture to its opaque bounding box and centres it in a 256x256 icon.
func _make_icon(src: Image) -> Image:
	var used := src.get_used_rect()
	if used.size.x < 4 or used.size.y < 4:
		return null
	var crop := src.get_region(used)
	var side := int(ceil(maxf(crop.get_width(), crop.get_height()) * 1.12))
	var canvas := Image.create(side, side, false, Image.FORMAT_RGBA8)
	canvas.fill(Color(0, 0, 0, 0))
	var dst := Vector2i((side - crop.get_width()) / 2, (side - crop.get_height()) / 2)
	canvas.blit_rect(crop, Rect2i(Vector2i.ZERO, crop.get_size()), dst)
	canvas.resize(ICON_SIZE, ICON_SIZE, Image.INTERPOLATE_LANCZOS)
	return canvas
