extends Control
##
## Blurred Online Lobby Overlay (Create Room / Join Room / Waiting Room):
## - Complete UI flow ready for NetSession / GameMode integration.
## - Works standalone in local preview mode before netcode is wired.
##
## Integration contract for NetSession / GameMode:
##   Signals emitted by LobbyOverlay:
##     create_room_requested(player_name: String)
##     join_room_requested(room_code_or_addr: String, player_name: String)
##     leave_room_requested()
##     ready_toggled(is_ready: bool)
##     character_selected(char_id: String)
##     start_match_requested()
##     closed()
##   Methods callable by NetSession / GameMode:
##     set_room_state(room_code: String, is_host: bool, players: Array, status_text: String = "", mode: String = "", ended: bool = false)
##       # `ended` marks a finished match whose room is waiting for the host to
##       # start a rematch. It is optional: when omitted the waiting room reads
##       # NetSession.get_room().get("ended", false) / room_ended() itself.
##     set_available_rooms(rooms: Array)  # Array of { "code": String, "host": String, "players": int, "max": int }
##     set_error(message: String)
##     set_room_mode(mode: String)
##     show_room_master_left(reason: String, host_name: String = "")
##       # the room master left and the room was dissolved: full-screen popup that
##       # returns to the main menu through the loading screen when dismissed
##
## Ended room (rematch) state:
##   guest : READY / START are replaced by a WAITING FOR HOST... button + notice
##   host  : a REMATCH button (calls GameMode.request_rematch(), or
##           NetSession.request_rematch() / the rematch_requested signal when no
##           GameMode node exists on the title)
##

signal create_room_requested(player_name: String)
signal join_room_requested(room_code_or_addr: String, player_name: String)
signal leave_room_requested()
signal ready_toggled(is_ready: bool)
signal character_selected(char_id: String)
signal start_match_requested()
signal mode_selected(mode: String)
signal rematch_requested()
signal closed()

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const SettingsPanelScript := preload("res://scripts/ui/settings_panel.gd")
const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")
const TITLE_SCENE := "res://scenes/ui/title_screen.tscn"

const CHAR_ORDER := ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship", "dustin", "banana"]
const CHAR_LABELS := {
	"cyt": "on9 man",
	"john": "John Ma",
	"kaho": "wong gau",
	"paksum": "justsome",
	"fulk": "Fulk",
	"yoga": "Yoga",
	"boatship": "Boatship",
	"dustin": "Dustin",
	"banana": "Banana Man",
}

const BLUR_SHADER := """
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float blur_amount : hint_range(0.0, 1.0) = 1.0;

void fragment() {
	vec2 px = SCREEN_PIXEL_SIZE * (3.0 * blur_amount);
	vec3 col = vec3(0.0);
	for (int i = -1; i <= 1; i++) {
		for (int j = -1; j <= 1; j++) {
			col += texture(screen_tex, SCREEN_UV + vec2(float(i), float(j)) * px).rgb;
		}
	}
	col /= 9.0;
	col = mix(col, vec3(0.04, 0.06, 0.11), 0.50 * blur_amount);
	COLOR = vec4(col, 1.0);
}
"""

var _blur_rect: ColorRect
var _center: CenterContainer

# Create view (host name entry — the host's name travels into the room roster)
var _create_panel: PanelContainer
var _create_name_input: LineEdit
var _create_status_lbl: Label

# Join view
var _join_panel: PanelContainer
var _name_input: LineEdit
var _code_input: LineEdit
var _join_status_lbl: Label
var _room_list_box: VBoxContainer

# "Room master left" popup (the room was dissolved under us)
var _closed_panel: PanelContainer
var _closed_title_lbl: Label
var _closed_text_lbl: Label
var _closed_ok_btn: Button
var _closed_shown: bool = false
## True when the closed panel is showing an informational notice (CONNECTION
## LOST) instead of the "room master left" flow: OK / Enter / Esc then simply
## dismisses it instead of routing through the loading screen to the title.
var _closed_notice_mode: bool = false

# Waiting room view
var _room_panel: PanelContainer
var _room_code_lbl: Label
var _room_status_lbl: Label
var _players_box: VBoxContainer
var _char_buttons: Dictionary = {}
var _char_scroll: ScrollContainer
var _ready_btn: Button
var _start_btn: Button
var _rematch_btn: Button
var _ended_notice_lbl: Label
## True while the room is a finished match waiting for the host to start a
## rematch (room payload `ended`, or the optional `ended` arg of set_room_state).
var _room_ended: bool = false
var _mode_row: HBoxContainer
var _mode_br_btn: Button
var _mode_brawl_btn: Button
var _mode_note: Label
var _mode: String = "br"

# Local / preview state (overridden when NetSession calls set_room_state)
var _player_name: String = "Player"
var _selected_char: String = "cyt"
var _is_host: bool = true
var _is_ready: bool = false
var _room_code: String = ""
var _external_net_handled: bool = false


func _ready() -> void:
	theme = UiStyle.get_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_ui()
	visible = false


## Opens the CREATE ROOM view: the host picks their PLAYER NAME first (like the
## join panel) and then creates the room with it; the name travels to the
## server in the `create` payload and into the room roster for every peer.
func open_create_room(default_char: String = "cyt") -> void:
	_selected_char = default_char if CHAR_LABELS.has(default_char) else "cyt"
	_is_host = true
	_is_ready = true
	_room_code = ""
	_room_ended = false
	visible = true
	_closed_shown = false
	_closed_notice_mode = false
	_create_name_input.text = _player_name
	_create_status_lbl.text = ""
	_show_create_panel()
	_create_name_input.call_deferred("grab_focus")


func open_join_room(default_char: String = "cyt") -> void:
	_selected_char = default_char if CHAR_LABELS.has(default_char) else "cyt"
	_room_ended = false
	visible = true
	_closed_shown = false
	_closed_notice_mode = false
	_join_status_lbl.text = ""
	_name_input.text = _player_name
	_show_join_panel()
	set_available_rooms([])
	_code_input.call_deferred("grab_focus")


func close_overlay() -> void:
	visible = false
	closed.emit()


## Called by NetSession / GameMode to drive the waiting list with live peers.
## Each entry in `players` is a Dictionary:
##   { "name": String, "char_id": String, "is_host": bool, "ready": bool }
## `ended` marks a finished match whose room waits for the host's rematch; when
## omitted the state is read from NetSession.get_room().get("ended", false).
func set_room_state(room_code: String, is_host: bool, players: Array, status_text: String = "", mode: String = "", ended: bool = false) -> void:
	_external_net_handled = true
	_room_code = room_code
	_is_host = is_host
	_room_ended = ended or _net_room_ended()
	if mode != "":
		_mode = "brawl" if mode == "brawl" else "br"
	# Live room state always brings the waiting room on screen (e.g. when
	# NetSession re-hooks the title overlay while still in a room).
	visible = true
	_closed_shown = false
	_closed_notice_mode = false
	_show_waiting_room()
	_room_code_lbl.text = "ROOM: %s" % room_code
	_room_status_lbl.text = status_text if status_text != "" else ("HOSTING • %d/6 PLAYERS" % players.size())
	_populate_player_slots(players)
	_update_room_buttons()


## Host picks the PvP mode in the waiting room (Battle Royale / Brawl).
func set_room_mode(mode: String) -> void:
	_mode = "brawl" if mode == "brawl" else "br"
	if _mode_row != null:
		_refresh_mode_buttons()


## Called by NetSession / discovery to show joinable rooms in the Join Room list.
func set_available_rooms(rooms: Array) -> void:
	for child in _room_list_box.get_children():
		child.queue_free()
	if rooms.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "No rooms listed yet — type a Room Code or LAN IP above."
		empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		UiStyle.style_label(empty_lbl, 16, Color(0.82, 0.86, 0.94), 5)
		_room_list_box.add_child(empty_lbl)
		return
	for room in rooms:
		var code: String = str(room.get("code", ""))
		var host: String = str(room.get("host", "Host"))
		var count: int = int(room.get("players", 1))
		var cap: int = int(room.get("max", 6))
		var row_btn := Button.new()
		row_btn.text = "%s  —  %s (%d/%d)" % [code, host, count, cap]
		row_btn.custom_minimum_size = Vector2(0, 48)
		UiStyle.style_button(row_btn, Color(0.18, 0.24, 0.36), 20, 6)
		row_btn.pressed.connect(func() -> void:
			_code_input.text = code
			_on_join_confirm()
		)
		_room_list_box.add_child(row_btn)


func set_error(message: String) -> void:
	_join_status_lbl.text = message
	if _create_panel != null and _create_panel.visible:
		_create_status_lbl.text = message
	if _room_panel.visible:
		_room_status_lbl.text = message
	if message != "":
		Sfx.play_ui("sfx_ui_error", -4.0)


## The room master left and the server dissolved the room. Shows a full-screen
## popup ("ROOM MASTER LEFT") over the title; dismissing it (OK / Enter / Esc)
## goes back to the main menu through the loading screen.
func show_room_master_left(reason: String, host_name: String = "") -> void:
	visible = true
	_is_host = false
	_is_ready = false
	_room_code = ""
	_room_ended = false
	_external_net_handled = false
	_create_panel.visible = false
	_join_panel.visible = false
	_room_panel.visible = false
	_closed_panel.visible = true
	_closed_shown = true
	_closed_notice_mode = false
	_closed_ok_btn.text = "BACK TO MAIN MENU"
	var txt := "Room master just left.\nThe room has been closed."
	if host_name != "":
		txt = "Room master %s just left.\nThe room has been closed." % host_name
	_closed_text_lbl.text = txt
	var why := reason.strip_edges()
	if why != "" and not why.to_lower().contains("left") and not why.to_lower().contains("closed"):
		_closed_title_lbl.text = "ROOM CLOSED"
	else:
		_closed_title_lbl.text = "ROOM MASTER LEFT"
	_closed_ok_btn.call_deferred("grab_focus")


## Informational notice shown over the title screen when the connection to the
## room server dropped while we were in a room (host's client lost the worker,
## network blip, worker eviction). GameMode already routed us back to the title
## through the loading screen; this just tells the player why. OK / Enter / Esc
## dismisses it without another scene change.
func show_notice(message: String) -> void:
	visible = true
	_is_host = false
	_is_ready = false
	_room_code = ""
	_room_ended = false
	_external_net_handled = false
	_create_panel.visible = false
	_join_panel.visible = false
	_room_panel.visible = false
	_closed_panel.visible = true
	_closed_shown = true
	_closed_notice_mode = true
	_closed_title_lbl.text = message if message != "" else "CONNECTION LOST"
	_closed_text_lbl.text = "You were disconnected from the server.\nThe room has been closed."
	_closed_ok_btn.text = "OK"
	_closed_ok_btn.call_deferred("grab_focus")


func _dismiss_notice() -> void:
	_closed_shown = false
	_closed_notice_mode = false
	_closed_panel.visible = false
	visible = false


func _on_room_master_left_ok() -> void:
	if not _closed_shown:
		return
	if _closed_notice_mode:
		_dismiss_notice()
		return
	_closed_shown = false
	_closed_panel.visible = false
	visible = false
	LoadingScreenScript.load_scene(get_tree(), TITLE_SCENE)


func _input(event: InputEvent) -> void:
	if not _closed_shown:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key := (event as InputEventKey).physical_keycode
		if key == KEY_ENTER or key == KEY_KP_ENTER or key == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			_on_room_master_left_ok()


func _build_ui() -> void:
	_blur_rect = ColorRect.new()
	_blur_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_blur_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	if OS.has_feature("web") or SettingsPanelScript.is_low_quality_active():
		_blur_rect.color = Color(0.04, 0.06, 0.11, 0.78)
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
	_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_center)

	_build_create_panel()
	_build_join_panel()
	_build_room_panel()
	_build_closed_panel()


## CREATE ROOM view: host enters their PLAYER NAME before the room is created.
func _build_create_panel() -> void:
	_create_panel = PanelContainer.new()
	_create_panel.custom_minimum_size = Vector2(580, 0)
	_create_panel.visible = false
	_create_panel.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.11, 0.14, 0.21, 0.96), 20, 5, 8))
	_center.add_child(_create_panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	_create_panel.add_child(col)

	var title := Label.new()
	title.text = "CREATE ROOM"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(title, 42, Color.WHITE, 14)
	col.add_child(title)

	var name_lbl := Label.new()
	name_lbl.text = "PLAYER NAME"
	UiStyle.style_label(name_lbl, 18, Color(1.0, 0.86, 0.38), 6)
	col.add_child(name_lbl)

	_create_name_input = LineEdit.new()
	_create_name_input.placeholder_text = "Enter name..."
	_create_name_input.max_length = 16
	_create_name_input.text = _player_name
	UiStyle.style_line_edit(_create_name_input, 22)
	_create_name_input.text_submitted.connect(func(_t: String) -> void: _on_create_confirm())
	col.add_child(_create_name_input)

	var hint_lbl := Label.new()
	hint_lbl.text = "You will be the room master — pick a mode and start the match when your friends are ready."
	hint_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(hint_lbl, 16, Color(0.82, 0.86, 0.94), 5)
	col.add_child(hint_lbl)

	_create_status_lbl = Label.new()
	_create_status_lbl.text = ""
	_create_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(_create_status_lbl, 16, Color(1.0, 0.45, 0.45), 6)
	col.add_child(_create_status_lbl)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 14)
	col.add_child(btn_row)

	var back_btn := Button.new()
	back_btn.text = "BACK"
	back_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	back_btn.custom_minimum_size = Vector2(0, 64)
	UiStyle.style_button(back_btn, Color(0.88, 0.28, 0.28), 28, 10)
	back_btn.pressed.connect(close_overlay)
	btn_row.add_child(back_btn)

	var create_btn := Button.new()
	create_btn.text = "CREATE ROOM"
	create_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	create_btn.custom_minimum_size = Vector2(0, 64)
	UiStyle.style_button(create_btn, Color(0.22, 0.76, 0.34), 28, 10)
	create_btn.pressed.connect(_on_create_confirm)
	btn_row.add_child(create_btn)


## Full-screen "ROOM MASTER LEFT" popup drawn over the lobby views.
func _build_closed_panel() -> void:
	_closed_panel = PanelContainer.new()
	_closed_panel.name = "RoomMasterLeftPanel"
	_closed_panel.custom_minimum_size = Vector2(760, 0)
	_closed_panel.visible = false
	_closed_panel.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.11, 0.07, 0.09, 0.97), 22, 6, 8))
	_center.add_child(_closed_panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	_closed_panel.add_child(col)

	var brand := Label.new()
	brand.text = "N O V A H A"
	brand.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(brand, 22, Color(0.72, 0.80, 0.94), 6)
	col.add_child(brand)

	_closed_title_lbl = Label.new()
	_closed_title_lbl.text = "ROOM MASTER LEFT"
	_closed_title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(_closed_title_lbl, 60, Color(1.0, 0.60, 0.42), 16)
	col.add_child(_closed_title_lbl)

	_closed_text_lbl = Label.new()
	_closed_text_lbl.text = "Room master just left.\nThe room has been closed."
	_closed_text_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(_closed_text_lbl, 26, Color(0.94, 0.96, 1.0), 8)
	col.add_child(_closed_text_lbl)

	_closed_ok_btn = Button.new()
	_closed_ok_btn.name = "RoomClosedOkButton"
	_closed_ok_btn.text = "BACK TO MAIN MENU"
	_closed_ok_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_closed_ok_btn.custom_minimum_size = Vector2(380, 70)
	UiStyle.style_button(_closed_ok_btn, Color(0.34, 0.42, 0.58), 28, 10)
	_closed_ok_btn.pressed.connect(_on_room_master_left_ok)
	col.add_child(_closed_ok_btn)

	var hint := Label.new()
	hint.text = "ENTER / ESC - BACK TO MAIN MENU"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(hint, 16, Color(0.70, 0.77, 0.88), 4)
	col.add_child(hint)


func _build_join_panel() -> void:
	_join_panel = PanelContainer.new()
	_join_panel.custom_minimum_size = Vector2(580, 0)
	_join_panel.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.11, 0.14, 0.21, 0.96), 20, 5, 8))
	_center.add_child(_join_panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	_join_panel.add_child(col)

	var title := Label.new()
	title.text = "JOIN ROOM"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(title, 42, Color.WHITE, 14)
	col.add_child(title)

	# PLAYER NAME entry (restored: the joiner's name travels into the room roster).
	var name_lbl := Label.new()
	name_lbl.text = "PLAYER NAME"
	UiStyle.style_label(name_lbl, 18, Color(1.0, 0.86, 0.38), 6)
	col.add_child(name_lbl)

	_name_input = LineEdit.new()
	_name_input.placeholder_text = "Enter name..."
	_name_input.max_length = 16
	_name_input.text = _player_name
	UiStyle.style_line_edit(_name_input, 22)
	_name_input.text_submitted.connect(func(_t: String) -> void: _on_join_confirm())
	col.add_child(_name_input)

	var code_lbl := Label.new()
	code_lbl.text = "ROOM CODE OR IP:PORT"
	UiStyle.style_label(code_lbl, 18, Color(1.0, 0.86, 0.38), 6)
	col.add_child(code_lbl)

	_code_input = LineEdit.new()
	_code_input.placeholder_text = "e.g. NV4H7K or 127.0.0.1:7777"
	_code_input.max_length = 32
	UiStyle.style_line_edit(_code_input, 22)
	_code_input.text_submitted.connect(func(_t: String) -> void: _on_join_confirm())
	col.add_child(_code_input)

	var list_lbl := Label.new()
	list_lbl.text = "ROOM WAITING LIST"
	UiStyle.style_label(list_lbl, 18, Color(1.0, 0.86, 0.38), 6)
	col.add_child(list_lbl)

	var list_bg := PanelContainer.new()
	list_bg.custom_minimum_size = Vector2(0, 120)
	list_bg.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.07, 0.09, 0.14, 0.92), 14, 4, 0))
	col.add_child(list_bg)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	list_bg.add_child(scroll)

	_room_list_box = VBoxContainer.new()
	_room_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_room_list_box.add_theme_constant_override("separation", 8)
	scroll.add_child(_room_list_box)

	_join_status_lbl = Label.new()
	_join_status_lbl.text = ""
	_join_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(_join_status_lbl, 16, Color(1.0, 0.45, 0.45), 6)
	col.add_child(_join_status_lbl)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 14)
	col.add_child(btn_row)

	var back_btn := Button.new()
	back_btn.text = "BACK"
	back_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	back_btn.custom_minimum_size = Vector2(0, 64)
	UiStyle.style_button(back_btn, Color(0.88, 0.28, 0.28), 28, 10)
	back_btn.pressed.connect(close_overlay)
	btn_row.add_child(back_btn)

	var join_btn := Button.new()
	join_btn.text = "ENTER ROOM"
	join_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	join_btn.custom_minimum_size = Vector2(0, 64)
	UiStyle.style_button(join_btn, Color(0.22, 0.76, 0.34), 28, 10)
	join_btn.pressed.connect(_on_join_confirm)
	btn_row.add_child(join_btn)


func _build_room_panel() -> void:
	_room_panel = PanelContainer.new()
	_room_panel.custom_minimum_size = Vector2(880, 540)
	_room_panel.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.11, 0.14, 0.21, 0.96), 22, 5, 8))
	_center.add_child(_room_panel)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 16)
	_room_panel.add_child(root)

	# Header bar
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 14)
	root.add_child(header)

	_room_code_lbl = Label.new()
	_room_code_lbl.text = "ROOM: ------"
	_room_code_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiStyle.style_label(_room_code_lbl, 36, Color.WHITE, 12)
	header.add_child(_room_code_lbl)

	var copy_btn := Button.new()
	copy_btn.text = "COPY CODE"
	copy_btn.custom_minimum_size = Vector2(180, 52)
	UiStyle.style_button(copy_btn, Color(0.95, 0.62, 0.14), 20, 8)
	copy_btn.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(_room_code)
		_room_status_lbl.text = "COPIED %s TO CLIPBOARD!" % _room_code
	)
	header.add_child(copy_btn)

	_room_status_lbl = Label.new()
	_room_status_lbl.text = "HOSTING • 1/6 PLAYERS"
	UiStyle.style_label(_room_status_lbl, 20, Color(1.0, 0.86, 0.38), 7)
	root.add_child(_room_status_lbl)

	# Ended-room notice: the match is over and the room waits for the host's
	# rematch (guests wait, the host gets a REMATCH button in the footer).
	_ended_notice_lbl = Label.new()
	_ended_notice_lbl.text = ""
	_ended_notice_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ended_notice_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	UiStyle.style_label(_ended_notice_lbl, 22, Color(1.0, 0.86, 0.38), 7)
	_ended_notice_lbl.visible = false
	root.add_child(_ended_notice_lbl)

	# PvP mode picker (host only; clients just see which mode the host chose).
	_mode_row = HBoxContainer.new()
	_mode_row.add_theme_constant_override("separation", 10)
	root.add_child(_mode_row)

	var mode_hdr := Label.new()
	mode_hdr.text = "MODE:"
	UiStyle.style_label(mode_hdr, 20, Color(0.85, 0.90, 1.0), 6)
	_mode_row.add_child(mode_hdr)

	_mode_br_btn = Button.new()
	_mode_br_btn.text = "BATTLE ROYALE"
	_mode_br_btn.custom_minimum_size = Vector2(200, 46)
	_mode_br_btn.add_theme_font_size_override("font_size", 20)
	_mode_br_btn.pressed.connect(func() -> void: _on_pick_mode("br"))
	_mode_row.add_child(_mode_br_btn)

	_mode_brawl_btn = Button.new()
	_mode_brawl_btn.text = "BRAWL"
	_mode_brawl_btn.custom_minimum_size = Vector2(160, 46)
	_mode_brawl_btn.add_theme_font_size_override("font_size", 20)
	_mode_brawl_btn.pressed.connect(func() -> void: _on_pick_mode("brawl"))
	_mode_row.add_child(_mode_brawl_btn)

	_mode_note = Label.new()
	_mode_note.text = ""
	_mode_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiStyle.style_label(_mode_note, 16, Color(0.75, 0.82, 0.94), 5)
	_mode_row.add_child(_mode_note)
	_refresh_mode_buttons()

	# Body: left waiting list + right character picker
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 18)
	root.add_child(body)

	var left_box := PanelContainer.new()
	left_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_box.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.07, 0.09, 0.14, 0.92), 16, 4, 0))
	body.add_child(left_box)

	var left_col := VBoxContainer.new()
	left_col.add_theme_constant_override("separation", 10)
	left_box.add_child(left_col)

	var players_hdr := Label.new()
	players_hdr.text = "WAITING LIST"
	UiStyle.style_label(players_hdr, 22, Color(1.0, 0.86, 0.38), 7)
	left_col.add_child(players_hdr)

	_players_box = VBoxContainer.new()
	_players_box.add_theme_constant_override("separation", 8)
	left_col.add_child(_players_box)

	var right_box := PanelContainer.new()
	right_box.custom_minimum_size = Vector2(280, 0)
	right_box.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.07, 0.09, 0.14, 0.92), 16, 4, 0))
	body.add_child(right_box)

	var right_col := VBoxContainer.new()
	right_col.add_theme_constant_override("separation", 8)
	right_box.add_child(right_col)

	var char_hdr := Label.new()
	char_hdr.text = "CHARACTER"
	UiStyle.style_label(char_hdr, 22, Color(1.0, 0.86, 0.38), 7)
	right_col.add_child(char_hdr)

	# Scrollable character picker: with 7 characters the list can be taller than
	# the room panel, so keep it in a vertical ScrollContainer (mouse wheel /
	# drag) instead of clipping the last entries.
	var char_scroll := ScrollContainer.new()
	char_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	char_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	char_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	char_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	char_scroll.follow_focus = true
	right_col.add_child(char_scroll)
	_char_scroll = char_scroll

	var char_list := VBoxContainer.new()
	char_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	char_list.add_theme_constant_override("separation", 8)
	char_scroll.add_child(char_list)

	for cid in CHAR_ORDER:
		var cbtn := Button.new()
		cbtn.text = CHAR_LABELS[cid]
		cbtn.custom_minimum_size = Vector2(0, 44)
		cbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UiStyle.style_button(cbtn, Color(0.20, 0.26, 0.38), 20, 7)
		cbtn.pressed.connect(func() -> void: _on_pick_character(cid))
		char_list.add_child(cbtn)
		_char_buttons[cid] = cbtn

	# Bottom bar
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 14)
	root.add_child(footer)

	var leave_btn := Button.new()
	leave_btn.text = "LEAVE ROOM"
	leave_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	leave_btn.custom_minimum_size = Vector2(0, 68)
	UiStyle.style_button(leave_btn, Color(0.88, 0.28, 0.28), 26, 10)
	leave_btn.pressed.connect(_on_leave_room)
	footer.add_child(leave_btn)

	_ready_btn = Button.new()
	_ready_btn.text = "READY"
	_ready_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ready_btn.custom_minimum_size = Vector2(0, 68)
	UiStyle.style_button(_ready_btn, Color(0.22, 0.56, 0.92), 26, 10)
	_ready_btn.pressed.connect(_on_toggle_ready)
	footer.add_child(_ready_btn)

	# Host-in-lobby rematch button: only shown while the room is ended and we
	# are the host (normally the host rematches from the end screen instead).
	_rematch_btn = Button.new()
	_rematch_btn.text = "REMATCH"
	_rematch_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rematch_btn.custom_minimum_size = Vector2(0, 68)
	UiStyle.style_button(_rematch_btn, Color(0.22, 0.76, 0.34), 26, 10)
	_rematch_btn.pressed.connect(_on_rematch_pressed)
	_rematch_btn.visible = false
	footer.add_child(_rematch_btn)

	_start_btn = Button.new()
	_start_btn.text = "START GAME"
	_start_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_start_btn.custom_minimum_size = Vector2(0, 68)
	UiStyle.style_button(_start_btn, Color(0.22, 0.76, 0.34), 26, 10)
	_start_btn.pressed.connect(_on_start_game)
	footer.add_child(_start_btn)


func _show_create_panel() -> void:
	_closed_panel.visible = false
	_create_panel.visible = true
	_join_panel.visible = false
	_room_panel.visible = false


func _show_join_panel() -> void:
	_closed_panel.visible = false
	_create_panel.visible = false
	_join_panel.visible = true
	_room_panel.visible = false


func _show_waiting_room() -> void:
	_closed_panel.visible = false
	_create_panel.visible = false
	_join_panel.visible = false
	_room_panel.visible = true
	_refresh_char_buttons()
	_update_room_buttons()


func _on_create_confirm() -> void:
	var pname := _create_name_input.text.strip_edges()
	if pname != "":
		_player_name = pname
	else:
		_create_name_input.text = _player_name
	_create_status_lbl.text = ""
	_is_host = true
	_is_ready = true
	_room_code = ""
	_room_ended = false
	_external_net_handled = false
	_show_waiting_room()
	_refresh_preview_room()
	create_room_requested.emit(_player_name)


func _on_join_confirm() -> void:
	var code := _code_input.text.strip_edges()
	if code == "":
		_join_status_lbl.text = "Enter a room code or IP address!"
		return
	var pname := _name_input.text.strip_edges()
	if pname != "":
		_player_name = pname
	else:
		_name_input.text = _player_name
	_join_status_lbl.text = ""
	_is_host = false
	_is_ready = false
	_room_code = code.to_upper()
	_room_ended = false
	_show_waiting_room()
	_refresh_preview_room()
	join_room_requested.emit(code, _player_name)


func _on_pick_character(cid: String) -> void:
	_selected_char = cid
	_refresh_char_buttons()
	character_selected.emit(cid)
	if not _external_net_handled:
		_refresh_preview_room()


func _on_toggle_ready() -> void:
	if _room_ended:
		# Ready no longer applies once the match is over.
		return
	_is_ready = not _is_ready
	_update_room_buttons()
	ready_toggled.emit(_is_ready)
	if not _external_net_handled:
		_refresh_preview_room()


func _on_leave_room() -> void:
	_external_net_handled = false
	_room_ended = false
	leave_room_requested.emit()
	close_overlay()


func _on_start_game() -> void:
	if _room_ended:
		return
	start_match_requested.emit()
	if not _external_net_handled:
		LoadingScreenScript.load_scene(get_tree(), "res://scenes/main.tscn")


## Host only, ended room: start a rematch. GameMode owns the room reset
## (request_rematch() resets the room to the lobby and pulls every client still
## in the room back to the room lobby). On the title screen there is no
## GameMode node, so NetSession.request_rematch() / the rematch_requested
## signal are tried as fallbacks.
func _on_rematch_pressed() -> void:
	if not _is_host or not _room_ended:
		return
	if is_inside_tree():
		var gm := get_tree().get_first_node_in_group("game_mode")
		if gm != null and gm.has_method("request_rematch"):
			gm.call("request_rematch")
			return
	if has_node("/root/NetSession"):
		var ns: Node = get_node("/root/NetSession")
		for m in ["request_rematch", "rematch"]:
			if ns.has_method(m):
				ns.call(m)
				return
	rematch_requested.emit()


## True when the joined room is a finished match waiting for a rematch
## (NetSession room payload field "ended", with room_ended() as a fallback).
func _net_room_ended() -> bool:
	if not has_node("/root/NetSession"):
		return false
	var ns: Node = get_node("/root/NetSession")
	if ns.has_method("is_in_room") and not bool(ns.call("is_in_room")):
		return false
	var ended := false
	if ns.has_method("get_room"):
		var room: Variant = ns.call("get_room")
		if room is Dictionary:
			ended = bool((room as Dictionary).get("ended", false))
	if not ended and ns.has_method("room_ended"):
		ended = bool(ns.call("room_ended"))
	return ended


## Keeps the waiting room in sync with the room's ended flag while it is on
## screen: the host starting a rematch flips the room back to a lobby
## (ended=false) and the guest's WAITING FOR HOST... UI must return to the
## normal ready / start controls.
func _process(_delta: float) -> void:
	if not visible or _room_panel == null or not _room_panel.visible:
		return
	if not _external_net_handled or not has_node("/root/NetSession"):
		return
	var ns: Node = get_node("/root/NetSession")
	if ns.has_method("is_in_room") and not bool(ns.call("is_in_room")):
		return
	var ended := _net_room_ended()
	if ended != _room_ended:
		_room_ended = ended
		_update_room_buttons()


func _refresh_preview_room() -> void:
	_room_code_lbl.text = "ROOM: %s" % (_room_code if _room_code != "" else "------")
	_room_status_lbl.text = ("HOSTING • 1/6 PLAYERS (LOCAL PREVIEW)" if _is_host else "JOINED • 1/6 PLAYERS (LOCAL PREVIEW)")
	var players := [
		{
			"name": _player_name,
			"char_id": _selected_char,
			"is_host": _is_host,
			"ready": _is_ready,
		}
	]
	_populate_player_slots(players)
	_update_room_buttons()


func _populate_player_slots(players: Array) -> void:
	for child in _players_box.get_children():
		child.queue_free()
	for i in 6:
		var slot := PanelContainer.new()
		slot.custom_minimum_size = Vector2(0, 46)
		var occupied := i < players.size()
		slot.add_theme_stylebox_override(
			"panel",
			UiStyle.make_box(Color(0.16, 0.21, 0.31, 0.95) if occupied else Color(0.10, 0.12, 0.18, 0.55), 12, 3, 0)
		)
		_players_box.add_child(slot)

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		slot.add_child(row)

		if occupied:
			var p: Dictionary = players[i]
			var pname: String = str(p.get("name", "Player"))
			var cid: String = str(p.get("char_id", "cyt"))
			var host_tag := " [HOST]" if bool(p.get("is_host", false)) else ""
			var name_lbl := Label.new()
			name_lbl.text = "%d. %s%s" % [i + 1, pname, host_tag]
			name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			UiStyle.style_label(name_lbl, 20, Color.WHITE, 6)
			row.add_child(name_lbl)

			var char_lbl := Label.new()
			char_lbl.text = str(CHAR_LABELS.get(cid, cid))
			UiStyle.style_label(char_lbl, 18, Color(0.85, 0.90, 1.0), 6)
			row.add_child(char_lbl)

			var ready_ok := bool(p.get("ready", false))
			var ready_lbl := Label.new()
			ready_lbl.text = "READY" if ready_ok else "WAIT"
			UiStyle.style_label(ready_lbl, 18, Color(0.42, 0.96, 0.52) if ready_ok else Color(1.0, 0.72, 0.35), 6)
			row.add_child(ready_lbl)
		else:
			var empty_lbl := Label.new()
			empty_lbl.text = "%d. Waiting for player..." % [i + 1]
			UiStyle.style_label(empty_lbl, 18, Color(0.55, 0.60, 0.70, 0.75), 4)
			row.add_child(empty_lbl)


func _refresh_char_buttons() -> void:
	for cid in _char_buttons:
		var btn: Button = _char_buttons[cid]
		var active: bool = cid == _selected_char
		UiStyle.style_button(
			btn,
			Color(0.95, 0.62, 0.14) if active else Color(0.20, 0.26, 0.38),
			20,
			7
		)
		# Keep the selected entry in view when the picker scrolls.
		if active and _char_scroll != null and is_instance_valid(_char_scroll):
			_char_scroll.call_deferred("ensure_control_visible", btn)


func _update_room_buttons() -> void:
	if _ready_btn == null or _start_btn == null:
		return
	if _external_net_handled and not _room_ended and _net_room_ended():
		_room_ended = true
	var ended := _room_ended
	# Ended room (match over, waiting for a rematch): guests lose READY and
	# START (replaced by a disabled WAITING FOR HOST... button + notice); a
	# host who somehow lands here gets a REMATCH button instead of START.
	if _ended_notice_lbl != null:
		# The ended notice takes over the status row (same vertical space) so
		# the waiting room still fits a 1280x720 screen in the ended state.
		_ended_notice_lbl.visible = ended
		_room_status_lbl.visible = not ended
		if ended:
			_ended_notice_lbl.text = ("MATCH OVER - START A REMATCH OR LEAVE ROOM" if _is_host
				else "MATCH OVER - WAITING FOR THE HOST TO START A REMATCH")
	_ready_btn.text = "UNREADY" if _is_ready else "READY"
	UiStyle.style_button(
		_ready_btn,
		Color(0.95, 0.62, 0.14) if _is_ready else Color(0.22, 0.56, 0.92),
		26,
		10
	)
	_ready_btn.visible = not ended
	if _rematch_btn != null:
		_rematch_btn.visible = ended and _is_host
	if ended:
		_start_btn.visible = not _is_host
		_start_btn.disabled = true
		_start_btn.text = "WAITING FOR HOST..."
	else:
		_start_btn.visible = true
		_start_btn.disabled = not _is_host
		_start_btn.text = "START GAME" if _is_host else "WAIT HOST"
	_refresh_mode_buttons()


func _on_pick_mode(mode: String) -> void:
	# The host may change the mode in the waiting room even when the lobby is
	# driven by NetSession (mode_selected -> NetSession.set_mode -> server).
	# The mode is locked while the room is ended (the rematch room is a lobby).
	if not _is_host or _room_ended:
		return
	_mode = "brawl" if mode == "brawl" else "br"
	_refresh_mode_buttons()
	mode_selected.emit(_mode)


func _refresh_mode_buttons() -> void:
	if _mode_br_btn == null or _mode_brawl_btn == null:
		return
	UiStyle.style_button(
		_mode_br_btn,
		Color(0.95, 0.62, 0.14) if _mode == "br" else Color(0.20, 0.26, 0.38),
		20,
		7
	)
	UiStyle.style_button(
		_mode_brawl_btn,
		Color(0.95, 0.62, 0.14) if _mode == "brawl" else Color(0.20, 0.26, 0.38),
		20,
		7
	)
	var can_pick: bool = _is_host and not _room_ended
	_mode_br_btn.disabled = not can_pick
	_mode_brawl_btn.disabled = not can_pick
	if _mode_note != null:
		if _room_ended:
			_mode_note.text = "Match over - pick a character for the rematch"
		elif can_pick:
			_mode_note.text = "BATTLE ROYALE: last one standing, shrinking zone" if _mode == "br" else "BRAWL: deathmatch, first to 15 kills"
		else:
			_mode_note.text = "Host chooses the mode"
		_mode_note.visible = true


func _generate_room_code() -> String:
	const CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	var out := ""
	for i in 6:
		out += CHARS[randi() % CHARS.length()]
	return out
