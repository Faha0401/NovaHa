extends CanvasLayer
##
## PvP match HUD (Battle Royale + Brawl).
##
## Polls the GameMode node every frame for state (countdown / HP / zone / kills
## / deaths / respawn) and listens to its signals for one-shot feedback (kill
## feed, hit marker, damage flash). Also draws the red damage vignette whose
## base strength grows as the local player's health drops.
##

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")
const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")
const SettingsStore := preload("res://scripts/ui/settings_store.gd")

const TITLE_SCENE := "res://scenes/ui/title_screen.tscn"
const HP_BAR_W := 520.0
const HP_BAR_H := 40.0
const HP_PAD := 4.0
const FEED_LIFE := 4.5

const RED_SHADER := """
shader_type canvas_item;
uniform float vignette : hint_range(0.0, 1.0) = 0.0;
uniform float flash : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	vec2 uv = UV - vec2(0.5);
	float r = length(uv * vec2(1.12, 1.32));
	float v = smoothstep(0.26, 0.84, r);
	float a = v * 0.86 * vignette + flash * (0.22 + 0.36 * v);
	COLOR = vec4(0.78, 0.03, 0.03, clamp(a, 0.0, 0.95));
}
"""

var _gm: Node = null
var _gm_connected := false
var _player: Node = null
## Dustin's tank (v1.4): while the local player rides a tank the HP bar shows
## the tank's health instead of the pilot's (fx "tank_hp" → tank_hp_changed).
var _tank_hp: float = 0.0
var _tank_peer: int = -1

var _root: Control = null
var _red_rect: ColorRect = null
var _red_mat: ShaderMaterial = null

var _top_box: VBoxContainer = null
var _countdown_lbl: Label = null
var _info_lbl: Label = null

var _center_lbl: Label = null
var _sub_lbl: Label = null

var _status_lbl: Label = null
var _hp_bar: Control = null
var _hp_fill: ColorRect = null
var _hp_lbl: Label = null

var _feed: VBoxContainer = null
var _feed_entries: Array = []          # [{label: Label, t: float}]

var _hit_root: Control = null
var _hit_lines: Array = []             # [ColorRect]

var _score_panel: PanelContainer = null
var _score_title: Label = null
var _score_rows: Array = []            # [[Label]] — one Array of 7 cell Labels per player row
var _score_cols: Array = []            # [Label] — header cells (GridContainer aligns them)
var _score_cols2: Label = null

# Full-screen match-end result screen (Phase 2c): win/lose banner, mode,
# duration, final standings and the end buttons:
#   host  : [REMATCH]        -> GameMode.request_rematch()   (room back to lobby)
#   guest : [RETURN TO ROOM] -> GameMode.return_to_room()    (title + lobby, wait for host)
#   both  : [RETURN TO MENU] -> GameMode.return_to_menu()    (leaves the room)
#   solo / offline: single [RETURN TO TITLE] -> GameMode.leave_to_title() (old flow)
var _end_root: Control = null
var _end_title: Label = null
var _end_sub: Label = null
var _end_cols: Array = []              # [Label] — header cells (GridContainer aligns them)
var _end_rows: Array = []              # [[Label]] — one Array of 5 cell Labels per row
var _end_btn: Button = null            # primary button (REMATCH / RETURN TO ROOM / RETURN TO TITLE)
var _end_menu_btn: Button = null       # secondary button (RETURN TO MENU)
var _end_btn_row: HBoxContainer = null
var _end_primary_pending := false      # primary pressed, waiting for the room / scene change
var _end_mode_key := ""                # last configured end mode ("host" | "guest" | "solo")
var _end_shown := false
var _end_was_captured := false

# "Room master left" popup (shown over the match / end screen when the room
# master leaves and the room is dissolved). OK routes through the loading
# screen back to the main menu (title).
var _closed_root: Control = null
var _closed_text: Label = null
var _closed_btn: Button = null
var _closed_hint: Label = null
var _closed_shown := false
var _end_hint: Label = null

var _time := 0.0
var _hurt_sfx_next := 0.0
var _last_state := ""
var _go_left := 0.0
var _flash := 0.0
var _hit_alpha := 0.0
var _hit_kill := false
var _last_tick := 0
var _was_dead := false


func _ready() -> void:
	layer = 11
	_player = get_parent()
	_build()
	if has_node("/root/NetSession"):
		var ns: Node = get_node("/root/NetSession")
		if ns.has_signal("room_closed") and not ns.is_connected("room_closed", _on_net_room_closed):
			ns.connect("room_closed", _on_net_room_closed)
		# A "room master left" event can arrive while the loading screen is up
		# (e.g. right after a match ended): consume it now that the HUD exists.
		if ns.has_method("consume_room_closed"):
			var pending: Dictionary = ns.call("consume_room_closed")
			if not pending.is_empty():
				_show_room_closed_popup(str(pending.get("reason", "")), str(pending.get("host", "")))


# ------------------------------------------------------------------ layout

func _full_rect(c: Control) -> void:
	c.anchor_left = 0.0
	c.anchor_top = 0.0
	c.anchor_right = 1.0
	c.anchor_bottom = 1.0
	c.offset_left = 0.0
	c.offset_top = 0.0
	c.offset_right = 0.0
	c.offset_bottom = 0.0
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE


func _centered_label(font_size: int, color: Color = Color.WHITE, outline: int = 10) -> Label:
	var l := Label.new()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStyle.style_label(l, font_size, color, outline)
	return l


## Builds a fixed-column table (header + `row_count` rows) out of Labels inside
## a GridContainer. The themed font is proportional, so space-padded strings
## never line up — real grid cells keep every column on the same line.
func _make_table(parent: Control, headers: Array, widths: Array, numeric: Array,
		head_size: int, cell_size: int, row_count: int) -> Dictionary:
	var grid := GridContainer.new()
	grid.name = "Table"
	grid.columns = headers.size()
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 3)
	parent.add_child(grid)
	var head: Array = []
	var rows: Array = []
	for c in range(headers.size()):
		var h := Label.new()
		h.text = str(headers[c])
		h.custom_minimum_size = Vector2(float(widths[c]), 0.0)
		h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if bool(numeric[c]) else HORIZONTAL_ALIGNMENT_LEFT
		UiStyle.style_label(h, head_size, Color(0.66, 0.74, 0.86), 5)
		grid.add_child(h)
		head.append(h)
	for r in range(row_count):
		var cells: Array = []
		for c in range(headers.size()):
			var lbl := Label.new()
			lbl.text = ""
			lbl.custom_minimum_size = Vector2(float(widths[c]), 0.0)
			lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if bool(numeric[c]) else HORIZONTAL_ALIGNMENT_LEFT
			UiStyle.style_label(lbl, cell_size, Color(0.94, 0.96, 1.0), 6)
			lbl.visible = false
			grid.add_child(lbl)
			cells.append(lbl)
		rows.append(cells)
	return {"head": head, "rows": rows}


## Keycap names for the HUD hints follow the player's bindings
## (Settings > CONTROLS); defaults keep the original wording.
func _key_name(action: String) -> String:
	SettingsStore.ensure_loaded()
	return SettingsStore.get_keycap_text(action)


func _score_hint_text() -> String:
	return "%s - SCOREBOARD     %s - MENU" % [_key_name("scoreboard"), _key_name("pause")]


func _closed_hint_text() -> String:
	return "ENTER / %s - BACK TO MAIN MENU" % _key_name("pause")


## Primary end-screen action label for the current room role.
func _end_primary_label() -> String:
	match _end_mode():
		"host":
			return "REMATCH"
		"guest":
			return "RETURN TO ROOM"
	return "RETURN TO TITLE"


func _end_hint_text() -> String:
	var pause_key := _key_name("pause")
	if not _net_in_room():
		# Solo / offline: the old single-action end flow.
		return "ENTER / %s - RETURN TO TITLE" % pause_key
	if _end_primary_pending:
		return "%s - RETURN TO MENU" % pause_key
	return "ENTER - %s     %s - RETURN TO MENU" % [_end_primary_label(), pause_key]


## The physical key currently bound to "pause" (Enter stays a fixed confirm).
func _pause_keycode() -> int:
	SettingsStore.ensure_loaded()
	if InputMap.has_action("pause"):
		for ev in InputMap.action_get_events("pause"):
			if ev is InputEventKey:
				var ke := ev as InputEventKey
				var code: int = ke.physical_keycode if ke.physical_keycode != 0 else ke.keycode
				if code != 0:
					return code
	return KEY_ESCAPE


## Refreshes the hint labels after the player rebinds keys in the pause menu
## (the HUD stays alive across a pause, so it cannot rely on build-time text).
func _refresh_key_hints() -> void:
	if _score_cols2 != null:
		var score_txt := _score_hint_text()
		if _score_cols2.text != score_txt:
			_score_cols2.text = score_txt
	if _closed_hint != null:
		var closed_txt := _closed_hint_text()
		if _closed_hint.text != closed_txt:
			_closed_hint.text = closed_txt
	if _end_hint != null:
		var end_txt := _end_hint_text()
		if _end_hint.text != end_txt:
			_end_hint.text = end_txt


func _build() -> void:
	_root = Control.new()
	_root.name = "PvpRoot"
	_full_rect(_root)
	_root.visible = false
	add_child(_root)

	# Red damage vignette (drawn behind all HUD text).
	_red_rect = ColorRect.new()
	_red_rect.name = "DamageVignette"
	_full_rect(_red_rect)
	_red_rect.color = Color.WHITE
	_red_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = RED_SHADER
	_red_mat.shader = sh
	_red_rect.material = _red_mat
	_root.add_child(_red_rect)

	# Top center: giant countdown + mode/zone line.
	_top_box = VBoxContainer.new()
	_top_box.name = "TopBox"
	_top_box.anchor_left = 0.5
	_top_box.anchor_right = 0.5
	_top_box.anchor_top = 0.0
	_top_box.anchor_bottom = 0.0
	_top_box.offset_left = -380.0
	_top_box.offset_right = 380.0
	_top_box.offset_top = 14.0
	_top_box.offset_bottom = 14.0
	_top_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_box.add_theme_constant_override("separation", 2)
	_root.add_child(_top_box)

	_countdown_lbl = _centered_label(110, Color(1.0, 0.86, 0.32), 18)
	_countdown_lbl.text = "3"
	_countdown_lbl.visible = false
	_top_box.add_child(_countdown_lbl)

	_info_lbl = _centered_label(20, Color(0.94, 0.96, 1.0), 7)
	_info_lbl.text = ""
	_top_box.add_child(_info_lbl)

	# Kill feed (top-left).
	_feed = VBoxContainer.new()
	_feed.name = "KillFeed"
	_feed.anchor_left = 0.0
	_feed.anchor_right = 0.0
	_feed.anchor_top = 0.0
	_feed.anchor_bottom = 0.0
	_feed.offset_left = 18.0
	_feed.offset_top = 18.0
	_feed.offset_right = 470.0
	_feed.offset_bottom = 18.0
	_feed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_feed.add_theme_constant_override("separation", 6)
	_root.add_child(_feed)

	# Big centre message (eliminated / respawn / spectate).
	_center_lbl = _centered_label(58, Color(1.0, 0.42, 0.38), 14)
	_center_lbl.anchor_left = 0.0
	_center_lbl.anchor_right = 1.0
	_center_lbl.anchor_top = 0.30
	_center_lbl.anchor_bottom = 0.30
	_center_lbl.offset_top = 0.0
	_center_lbl.offset_bottom = 78.0
	_center_lbl.text = ""
	_root.add_child(_center_lbl)

	_sub_lbl = _centered_label(26, Color(1.0, 0.94, 0.78), 9)
	_sub_lbl.anchor_left = 0.0
	_sub_lbl.anchor_right = 1.0
	_sub_lbl.anchor_top = 0.30
	_sub_lbl.anchor_bottom = 0.30
	_sub_lbl.offset_top = 80.0
	_sub_lbl.offset_bottom = 120.0
	_sub_lbl.text = ""
	_root.add_child(_sub_lbl)

	# Bottom center: status line above the HP bar.
	_status_lbl = _centered_label(22, Color(1.0, 0.86, 0.38), 8)
	_status_lbl.anchor_left = 0.5
	_status_lbl.anchor_right = 0.5
	_status_lbl.anchor_top = 1.0
	_status_lbl.anchor_bottom = 1.0
	_status_lbl.offset_left = -300.0
	_status_lbl.offset_right = 300.0
	_status_lbl.offset_top = -146.0
	_status_lbl.offset_bottom = -108.0
	_status_lbl.text = ""
	_root.add_child(_status_lbl)

	_hp_bar = Control.new()
	_hp_bar.name = "HpBar"
	_hp_bar.anchor_left = 0.5
	_hp_bar.anchor_right = 0.5
	_hp_bar.anchor_top = 1.0
	_hp_bar.anchor_bottom = 1.0
	_hp_bar.offset_left = -HP_BAR_W * 0.5
	_hp_bar.offset_right = HP_BAR_W * 0.5
	_hp_bar.offset_top = -100.0
	_hp_bar.offset_bottom = -100.0 + HP_BAR_H
	_hp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_hp_bar)

	var bar_bg := Panel.new()
	bar_bg.name = "Bg"
	_full_rect(bar_bg)
	bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg_style := StyleBoxFlat.new()
	bg_style.bg_color = Color(0.06, 0.08, 0.12, 0.82)
	bg_style.border_color = Color(0.05, 0.06, 0.09, 1.0)
	bg_style.set_border_width_all(4)
	bg_style.set_corner_radius_all(10)
	bar_bg.add_theme_stylebox_override("panel", bg_style)
	_hp_bar.add_child(bar_bg)

	_hp_fill = ColorRect.new()
	_hp_fill.name = "Fill"
	_hp_fill.position = Vector2(HP_PAD, HP_PAD)
	_hp_fill.size = Vector2(HP_BAR_W - HP_PAD * 2.0, HP_BAR_H - HP_PAD * 2.0)
	_hp_fill.color = Color(0.28, 0.82, 0.36)
	_hp_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_bar.add_child(_hp_fill)

	_hp_lbl = _centered_label(24, Color.WHITE, 9)
	_hp_lbl.name = "HpText"
	_full_rect(_hp_lbl)
	_hp_lbl.text = "100 / 100"
	_hp_bar.add_child(_hp_lbl)

	# Hit marker (four little ticks around the crosshair).
	_hit_root = Control.new()
	_hit_root.name = "HitMarker"
	_hit_root.anchor_left = 0.5
	_hit_root.anchor_right = 0.5
	_hit_root.anchor_top = 0.5
	_hit_root.anchor_bottom = 0.5
	_hit_root.offset_left = -30.0
	_hit_root.offset_right = 30.0
	_hit_root.offset_top = -30.0
	_hit_root.offset_bottom = 30.0
	_hit_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hit_root.modulate = Color(1, 1, 1, 0)
	_root.add_child(_hit_root)
	for sy in [-1.0, 1.0]:
		for sx in [-1.0, 1.0]:
			var tick := ColorRect.new()
			tick.size = Vector2(14.0, 3.0)
			tick.pivot_offset = Vector2(7.0, 1.5)
			tick.position = Vector2(30.0 + float(sx) * 15.0 - 7.0, 30.0 + float(sy) * 15.0 - 1.5)
			tick.rotation = PI * 0.25 if (sx == sy) else -PI * 0.25
			tick.color = Color(1.0, 1.0, 1.0)
			tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_hit_root.add_child(tick)
			_hit_lines.append(tick)

	# Scoreboard / result panel.
	_score_panel = PanelContainer.new()
	_score_panel.name = "ScorePanel"
	_score_panel.anchor_left = 0.5
	_score_panel.anchor_right = 0.5
	_score_panel.anchor_top = 0.5
	_score_panel.anchor_bottom = 0.5
	_score_panel.offset_left = -380.0
	_score_panel.offset_right = 380.0
	_score_panel.offset_top = -210.0
	_score_panel.offset_bottom = -210.0
	_score_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_score_panel.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.08, 0.10, 0.16, 0.88), 18, 4, 6))
	_score_panel.visible = false
	_root.add_child(_score_panel)

	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 6)
	_score_panel.add_child(sv)

	_score_title = _centered_label(32, Color(1.0, 0.88, 0.35), 10)
	_score_title.text = "SCOREBOARD"
	sv.add_child(_score_title)

	# The themed font is proportional, so space-padded text never lines up —
	# use real grid cells so every column shares the same edge.
	var score_table := _make_table(sv, ["#", "NAME", "CHAR", "K", "D", "HP", "STATUS"],
		[40.0, 200.0, 118.0, 46.0, 46.0, 66.0, 150.0],
		[false, false, false, true, true, true, false], 17, 20, 8)
	_score_cols = score_table.get("head", [])
	_score_rows = score_table.get("rows", [])

	_score_cols2 = Label.new()
	_score_cols2.text = _score_hint_text()
	_score_cols2.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(_score_cols2, 16, Color(0.70, 0.77, 0.88), 5)
	sv.add_child(_score_cols2)

	_build_end_screen()
	_build_room_closed_popup()


func _build_room_closed_popup() -> void:
	_closed_root = Control.new()
	_closed_root.name = "RoomClosedPopup"
	_full_rect(_closed_root)
	_closed_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_closed_root.visible = false
	_root.add_child(_closed_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	_full_rect(dim)
	dim.color = Color(0.03, 0.04, 0.07, 0.84)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_closed_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	_full_rect(center)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_closed_root.add_child(center)

	var panel := PanelContainer.new()
	panel.name = "ClosedPanel"
	panel.custom_minimum_size = Vector2(760.0, 0.0)
	panel.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.11, 0.07, 0.09, 0.97), 22, 6, 8))
	center.add_child(panel)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	panel.add_child(v)

	var brand := _centered_label(22, Color(0.72, 0.80, 0.94), 6)
	brand.text = "N O V A H A"
	v.add_child(brand)

	var title := _centered_label(60, Color(1.0, 0.60, 0.42), 16)
	title.text = "ROOM MASTER LEFT"
	v.add_child(title)

	_closed_text = _centered_label(26, Color(0.94, 0.96, 1.0), 8)
	_closed_text.text = "Room master just left.\nThe room has been closed."
	v.add_child(_closed_text)

	_closed_btn = Button.new()
	_closed_btn.name = "RoomClosedOkButton"
	_closed_btn.text = "BACK TO MAIN MENU"
	_closed_btn.custom_minimum_size = Vector2(380.0, 70.0)
	_closed_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	UiStyle.style_button(_closed_btn, Color(0.34, 0.42, 0.58), 28, 10)
	_closed_btn.pressed.connect(_on_room_closed_ok)
	v.add_child(_closed_btn)

	var hint := _centered_label(16, Color(0.70, 0.77, 0.88), 4)
	hint.text = _closed_hint_text()
	v.add_child(hint)
	_closed_hint = hint


func _on_net_room_closed(_reason: String, host_name: String) -> void:
	# The HUD handles the event, so clear the autoload's pending copy: the
	# title's lobby overlay must not show the same popup again after OK.
	if has_node("/root/NetSession"):
		var ns: Node = get_node("/root/NetSession")
		if ns.has_method("consume_room_closed"):
			ns.call("consume_room_closed")
	_show_room_closed_popup(_reason, host_name)


func _show_room_closed_popup(_reason: String, host_name: String) -> void:
	if _closed_shown or _closed_root == null:
		return
	_closed_shown = true
	var txt := "Room master just left.\nThe room has been closed."
	if host_name != "":
		txt = "Room master %s just left.\nThe room has been closed." % host_name
	_closed_text.text = txt
	_root.visible = true
	_closed_root.visible = true
	_closed_root.move_to_front()
	GameCursorScript.release()
	_closed_btn.call_deferred("grab_focus")


func _on_room_closed_ok() -> void:
	if not _closed_shown:
		return
	_closed_shown = false
	_closed_root.visible = false
	LoadingScreenScript.load_scene(get_tree(), TITLE_SCENE)


func _build_end_screen() -> void:
	_end_root = Control.new()
	_end_root.name = "EndScreen"
	_full_rect(_end_root)
	_end_root.visible = false
	_root.add_child(_end_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	_full_rect(dim)
	dim.color = Color(0.03, 0.04, 0.07, 0.74)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_end_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	_full_rect(center)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_end_root.add_child(center)

	var panel := PanelContainer.new()
	panel.name = "EndPanel"
	panel.custom_minimum_size = Vector2(900.0, 0.0)
	panel.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.07, 0.09, 0.15, 0.95), 22, 6, 8))
	center.add_child(panel)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	panel.add_child(v)

	var brand := _centered_label(22, Color(0.72, 0.80, 0.94), 6)
	brand.text = "N O V A H A"
	v.add_child(brand)

	_end_title = _centered_label(96, Color(1.0, 0.86, 0.32), 20)
	_end_title.text = "VICTORY"
	v.add_child(_end_title)

	_end_sub = _centered_label(24, Color(0.86, 0.92, 1.0), 8)
	_end_sub.text = ""
	v.add_child(_end_sub)

	var end_table := _make_table(v, ["#", "NAME", "CHAR", "K", "D"],
		[60.0, 300.0, 180.0, 90.0, 90.0],
		[true, false, false, true, true], 18, 22, 8)
	_end_cols = end_table.get("head", [])
	_end_rows = end_table.get("rows", [])

	_end_btn_row = HBoxContainer.new()
	_end_btn_row.name = "EndButtons"
	_end_btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_end_btn_row.add_theme_constant_override("separation", 18)
	v.add_child(_end_btn_row)

	_end_btn = Button.new()
	_end_btn.name = "EndPrimaryButton"
	_end_btn.text = "RETURN TO TITLE"
	_end_btn.custom_minimum_size = Vector2(330.0, 70.0)
	_end_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	UiStyle.style_button(_end_btn, Color(0.34, 0.42, 0.58), 28, 10)
	_end_btn.pressed.connect(_on_end_primary)
	_end_btn_row.add_child(_end_btn)

	_end_menu_btn = Button.new()
	_end_menu_btn.name = "EndReturnToMenuButton"
	_end_menu_btn.text = "RETURN TO MENU"
	_end_menu_btn.custom_minimum_size = Vector2(330.0, 70.0)
	_end_menu_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	UiStyle.style_button(_end_menu_btn, Color(0.88, 0.28, 0.28), 28, 10)
	_end_menu_btn.pressed.connect(_on_end_menu)
	_end_menu_btn.visible = false
	_end_btn_row.add_child(_end_menu_btn)

	var hint := _centered_label(16, Color(0.70, 0.77, 0.88), 4)
	hint.text = _end_hint_text()
	v.add_child(hint)
	_end_hint = hint


# ------------------------------------------------------------ end-screen flow

## Online room helpers: host = REMATCH, guest = RETURN TO ROOM. Solo / offline
## play has no room and keeps the old single RETURN TO TITLE button.
func _net_in_room() -> bool:
	if has_node("/root/NetSession"):
		var ns: Node = get_node("/root/NetSession")
		if ns.has_method("is_in_room"):
			return bool(ns.call("is_in_room"))
	return false


func _net_is_host() -> bool:
	if has_node("/root/NetSession"):
		var ns: Node = get_node("/root/NetSession")
		if ns.has_method("is_host"):
			return bool(ns.call("is_host"))
	return false


func _end_mode() -> String:
	if not _net_in_room():
		return "solo"
	return "host" if _net_is_host() else "guest"


func _end_gm() -> Node:
	if _gm != null and is_instance_valid(_gm):
		return _gm
	if is_inside_tree():
		return get_tree().get_first_node_in_group("game_mode")
	return null


## Styles the end buttons for the current role (host: REMATCH + RETURN TO MENU,
## guest: RETURN TO ROOM + RETURN TO MENU, solo: RETURN TO TITLE only). Called
## when the end screen opens so the buttons follow the room role at match end.
func _configure_end_buttons() -> void:
	if _end_btn == null:
		return
	_end_primary_pending = false
	var mode := _end_mode()
	_end_mode_key = mode
	_end_btn.disabled = false
	_end_btn.text = _end_primary_label()
	var col := Color(0.34, 0.42, 0.58)
	if mode == "host":
		col = Color(0.22, 0.76, 0.34)
	elif mode == "guest":
		col = Color(0.22, 0.56, 0.92)
	UiStyle.style_button(_end_btn, col, 28, 10)
	if _end_menu_btn != null:
		_end_menu_btn.disabled = false
		_end_menu_btn.visible = mode != "solo"
	if _end_hint != null:
		# _refresh_key_hints() also runs every frame; setting it here keeps the
		# hint in sync the moment the end screen opens (before the next frame).
		_end_hint.text = _end_hint_text()


## Primary action pressed (button or Enter): REMATCH / RETURN TO ROOM / RETURN
## TO TITLE. GameMode owns the room flow; the HUD only calls the methods (with
## has_method guards so an older GameMode still falls back to leave_to_title).
func _on_end_primary() -> void:
	if _end_primary_pending:
		return
	var gm := _end_gm()
	if gm == null:
		return
	var mode := _end_mode()
	if mode == "host":
		if gm.has_method("request_rematch"):
			gm.call("request_rematch")
			_show_end_pending("STARTING REMATCH...", "Returning to the room lobby...")
		elif gm.has_method("leave_to_title"):
			gm.call("leave_to_title")
	elif mode == "guest":
		if gm.has_method("return_to_room"):
			gm.call("return_to_room")
			_show_end_pending("RETURNING TO ROOM...", "Waiting for the host to start a rematch...")
		elif gm.has_method("leave_to_title"):
			gm.call("leave_to_title")
	elif gm.has_method("leave_to_title"):
		gm.call("leave_to_title")


## Secondary action: RETURN TO MENU (leaves the room -> title main menu; when
## the host calls it the room is disbanded and the other players get the
## "room master left" popup from GameMode / NetSession).
func _on_end_menu() -> void:
	var gm := _end_gm()
	if gm == null:
		return
	if _net_in_room() and gm.has_method("return_to_menu"):
		gm.call("return_to_menu")
	elif gm.has_method("leave_to_title"):
		gm.call("leave_to_title")


## Lock the primary button and show a short notice while the room resets / the
## loading screen takes over (keeps Enter from firing the action twice).
func _show_end_pending(primary_text: String, sub_text: String) -> void:
	_end_primary_pending = true
	if _end_btn != null:
		_end_btn.disabled = true
		_end_btn.text = primary_text
	if _end_sub != null:
		_end_sub.text = sub_text
	if _end_hint != null:
		_end_hint.text = _end_hint_text()


func _input(event: InputEvent) -> void:
	if _closed_shown:
		# "Room master left" popup owns the keyboard while it is up.
		if event is InputEventKey and event.pressed and not event.echo:
			var ckey := (event as InputEventKey).physical_keycode
			if ckey == KEY_ENTER or ckey == KEY_KP_ENTER or ckey == KEY_ESCAPE or ckey == _pause_keycode():
				get_viewport().set_input_as_handled()
				_on_room_closed_ok()
		return
	if not _end_shown:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key := (event as InputEventKey).physical_keycode
		if key == KEY_ENTER or key == KEY_KP_ENTER:
			# Enter = primary action (REMATCH / RETURN TO ROOM / RETURN TO TITLE).
			get_viewport().set_input_as_handled()
			_on_end_primary()
		elif key == KEY_ESCAPE or key == _pause_keycode():
			# Esc (or the rebound pause key) = RETURN TO MENU.
			get_viewport().set_input_as_handled()
			_on_end_menu()


func _fill_end_screen() -> void:
	var result: Dictionary = _gm.call("get_result")
	var local_id := int(_gm.call("get_local_id"))
	var winner: Dictionary = result.get("winner", {})
	var won: bool = int(winner.get("id", -1)) == local_id
	_end_title.text = "VICTORY" if won else "DEFEAT"
	_end_title.add_theme_color_override("font_color", Color(1.0, 0.86, 0.32) if won else Color(1.0, 0.46, 0.40))
	var mode := str(result.get("mode", "br"))
	var dur := float(result.get("duration", 0.0))
	var mins := int(dur) / 60
	var secs := int(dur) % 60
	if not _end_primary_pending:
		# While REMATCH / RETURN TO ROOM is pending the sub line shows the
		# waiting notice set by _show_end_pending() instead of the summary.
		_end_sub.text = "%s   |   WINNER: %s   |   %d:%02d" % [
			"BATTLE ROYALE" if mode == "br" else "BRAWL",
			str(winner.get("name", "?")),
			mins, secs,
		]
	var rows: Array = _gm.call("get_leaderboard")
	for i in range(_end_rows.size()):
		var cells: Array = _end_rows[i]
		var show: bool = i < rows.size()
		for c in cells:
			(c as Label).visible = show
		if not show:
			continue
		var r: Dictionary = rows[i]
		var nm: String = str(r.get("name", "?"))
		if nm.length() > 12:
			nm = nm.substr(0, 12)
		var ch: String = str(r.get("char", ""))
		for cid in ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship"]:
			if ch == cid:
				ch = ch.capitalize()
				break
		var values: Array = [
			"%d." % int(r.get("place", i + 1)),
			nm,
			ch,
			str(int(r.get("kills", 0))),
			str(int(r.get("deaths", 0))),
		]
		var mine := int(r.get("id", 0)) == local_id
		var col := Color(1.0, 0.90, 0.48) if mine else Color(0.94, 0.96, 1.0)
		for c in range(cells.size()):
			var lbl: Label = cells[c]
			lbl.text = str(values[c])
			lbl.add_theme_color_override("font_color", col)


# ------------------------------------------------------------- signals

func _ensure_gm() -> bool:
	if _gm != null and is_instance_valid(_gm):
		return true
	_gm = get_tree().get_first_node_in_group("game_mode")
	if _gm == null:
		return false
	if not _gm_connected:
		_gm_connected = true
		if _gm.has_signal("kill_feed_event"):
			_gm.connect("kill_feed_event", Callable(self, "_on_kill_feed"))
		if _gm.has_signal("local_damaged"):
			_gm.connect("local_damaged", Callable(self, "_on_local_damaged"))
		if _gm.has_signal("local_hit_confirmed"):
			_gm.connect("local_hit_confirmed", Callable(self, "_on_local_hit_confirmed"))
		if _gm.has_signal("shield_blocked"):
			_gm.connect("shield_blocked", Callable(self, "_on_shield_blocked"))
		if _gm.has_signal("tank_hp_changed"):
			_gm.connect("tank_hp_changed", Callable(self, "_on_tank_hp_changed"))
		if _gm.has_signal("tank_destroyed"):
			_gm.connect("tank_destroyed", Callable(self, "_on_tank_destroyed"))
	return true


## Tank health feed (host-authoritative): remember the latest value for the
## tracked pilot and let _update draw it in place of the pilot's own HP.
func _on_tank_hp_changed(peer_id: int, hp: float) -> void:
	if _tank_peer != peer_id:
		_tank_peer = peer_id
		_tank_hp = 0.0
	_tank_hp = maxf(0.0, hp)


func _on_tank_destroyed(peer_id: int, _pos: Vector3) -> void:
	if _tank_peer == peer_id:
		_tank_hp = 0.0


func _on_local_damaged(amount: float, _hp: float, _max_hp: float) -> void:
	_flash = clampf(_flash + 0.35 + amount * 0.012, 0.0, 1.0)
	if _player != null and is_instance_valid(_player) and _player.has_method("add_camera_shake"):
		_player.call("add_camera_shake", clampf(0.16 + amount * 0.007, 0.16, 0.6), 0.32)
	# Throttled so multi-tick damage (zone, lasers, vomit ticks) does not stack
	# a dozen copies of the hurt cue in the same moment. Small damage-over-time
	# ticks (ring: 2.5 per 0.25 s) use a wider gap so the hurt cue reads as a
	# steady warning instead of a machine gun.
	if _time >= _hurt_sfx_next:
		_hurt_sfx_next = _time + (0.60 if amount <= 5.0 else 0.25)
		Sfx.play_ui("sfx_hit_flesh", -3.0)


func _on_local_hit_confirmed(_victim_id: int, _damage: float, _weapon: String, killed: bool) -> void:
	_hit_alpha = 1.0
	_hit_kill = killed
	Sfx.play_ui("sfx_hit_marker", -3.0, 1.18 if killed else 1.0)


func _on_shield_blocked() -> void:
	_hit_alpha = maxf(_hit_alpha, 0.7)
	_hit_kill = false
	Sfx.play_ui("sfx_shield_block", -2.0)


func _on_kill_feed(killer: Dictionary, victim: Dictionary, _weapon: String) -> void:
	var kn := str(killer.get("name", ""))
	var vn := str(victim.get("name", "?"))
	var text := ""
	if kn != "":
		text = "%s  eliminated  %s" % [kn, vn]
	else:
		text = "%s  was eliminated" % vn
	var lbl := Label.new()
	lbl.text = text
	UiStyle.style_label(lbl, 19, Color(1.0, 0.92, 0.82), 6)
	lbl.modulate = Color(1, 1, 1, 1)
	_feed.add_child(lbl)
	_feed_entries.append({"label": lbl, "t": _time})


# --------------------------------------------------------------- update

func _process(delta: float) -> void:
	_time += delta
	_refresh_key_hints()
	if _closed_shown:
		# "Room master left" popup is up: freeze the HUD and keep it visible
		# even though GameMode stopped (OK returns to the main menu).
		_root.visible = true
		return
	var active := false
	if _ensure_gm():
		active = bool(_gm.call("is_active"))
	if not active:
		_root.visible = false
		if _end_shown:
			_end_shown = false
			_end_root.visible = false
			if _end_was_captured:
				_end_was_captured = false
				GameCursorScript.capture(get_tree())
		_flash = 0.0
		_hit_alpha = 0.0
		_go_left = 0.0
		_last_state = ""
		_last_tick = 0
		_was_dead = false
		return
	_root.visible = true
	_update(delta)


func _update(delta: float) -> void:
	var state := str(_gm.call("get_state"))
	var mode := str(_gm.call("get_mode"))
	var local_id := int(_gm.call("get_local_id"))
	var left: float = 0.0
	if _gm.has_method("get_state_left"):
		left = float(_gm.call("get_state_left"))

	if state == "active" and _last_state == "countdown":
		_go_left = 0.9
		Sfx.play_ui("sfx_countdown_go", -2.0)
	if state != _last_state:
		_last_state = state

	var hp: float = float(_gm.call("get_hp", local_id))
	var max_hp: float = float(_gm.call("get_max_hp"))
	if state != "active":
		_tank_hp = 0.0
	if _tank_hp > 0.0 and _tank_peer == local_id:
		# Riding Dustin's tank: the bar tracks the tank's own health.
		hp = _tank_hp
		max_hp = maxf(_tank_hp, 1.0)
		if _player != null and is_instance_valid(_player) and _player.has_method("tank_max_hp"):
			max_hp = maxf(float(_player.call("tank_max_hp")), 1.0)
	var frac: float = clampf(hp / maxf(max_hp, 1.0), 0.0, 1.0)

	# --- countdown -------------------------------------------------------
	if state == "countdown":
		_countdown_lbl.visible = true
		var tick_num := maxi(1, int(ceil(left)))
		_countdown_lbl.text = str(tick_num)
		if tick_num != _last_tick:
			_last_tick = tick_num
			Sfx.play_ui("sfx_countdown_tick", -2.0)
	elif _go_left > 0.0:
		_go_left = maxf(0.0, _go_left - delta)
		_countdown_lbl.visible = true
		_countdown_lbl.text = "GO!"
	else:
		_countdown_lbl.visible = false
		_last_tick = 0

	# --- top info line ---------------------------------------------------
	var roster: Array = _gm.call("get_roster")
	var alive_n := 0
	for p in roster:
		if bool(_gm.call("is_alive", int(p.get("id", 0)))):
			alive_n += 1
	if mode == "br":
		var zone_left: float = float(_gm.call("get_zone_shrink_left"))
		_info_lbl.text = "BATTLE ROYALE   |   ALIVE %d/%d   |   NEXT ZONE %ds" % [alive_n, roster.size(), int(ceil(zone_left))]
	else:
		var t: float = float(_gm.call("get_match_time"))
		var mins := int(t) / 60
		var secs := int(t) % 60
		_info_lbl.text = "BRAWL   |   %d:%02d   |   KILLS %d   |   FIRST TO 15" % [mins, secs, int(_gm.call("get_kills", local_id))]

	# --- HP bar ----------------------------------------------------------
	var inner_w: float = HP_BAR_W - HP_PAD * 2.0
	var inner_h: float = HP_BAR_H - HP_PAD * 2.0
	_hp_fill.size = Vector2(inner_w * frac, inner_h)
	if frac > 0.6:
		_hp_fill.color = Color(0.28, 0.82, 0.36)
	elif frac > 0.3:
		_hp_fill.color = Color(0.95, 0.68, 0.20)
	else:
		_hp_fill.color = Color(0.90, 0.24, 0.22)
	_hp_lbl.text = "%d / %d" % [int(ceil(hp)), int(max_hp)]

	# --- status line -----------------------------------------------------
	var stun: float = float(_gm.call("get_stun_left", local_id))
	var prot: float = float(_gm.call("get_protection_left", local_id))
	var respawn: float = float(_gm.call("get_respawn_left", local_id))
	var shield: float = float(_gm.call("get_shield_left", local_id))
	var status := ""
	var status_color := Color(1.0, 0.86, 0.38)
	if stun > 0.05:
		status = "STUNNED  %.1fs" % stun
		status_color = Color(1.0, 0.86, 0.38)
	elif prot > 0.05:
		status = "PROTECTED  %.1fs" % prot
		status_color = Color(0.55, 0.86, 1.0)
	elif shield > 0.5:
		status = "CROSS SHIELD  x%d" % int(shield)
		status_color = Color(1.0, 0.78, 0.45)
	elif respawn > 0.05 and mode == "brawl":
		status = "RESPAWNING  %.1fs" % respawn
		status_color = Color(1.0, 0.55, 0.5)
	_status_lbl.text = status
	_status_lbl.add_theme_color_override("font_color", status_color)

	# --- centre message / end state --------------------------------------
	var dead := bool(_gm.call("is_local_dead"))
	if dead and not _was_dead:
		Sfx.play_ui("sfx_death", -2.0)
	_was_dead = dead
	var show_score := false
	var score_title := "SCOREBOARD"
	if state == "ended":
		_center_lbl.text = ""
		_sub_lbl.text = ""
	elif dead:
		if mode == "brawl":
			_center_lbl.text = "YOU DIED"
			_sub_lbl.text = "RESPAWNING IN %.1fs" % respawn
		else:
			_center_lbl.text = "ELIMINATED"
			_sub_lbl.text = "SPECTATING  |  %s FOR MENU" % _key_name("pause")
	else:
		_center_lbl.text = ""
		_sub_lbl.text = ""
		# Remappable via Settings > CONTROLS ("scoreboard" action, default Tab).
		# The fallback keeps the scoreboard working if the action is missing.
		if (Input.is_action_pressed("scoreboard") if InputMap.has_action("scoreboard") else Input.is_key_pressed(KEY_TAB)):
			show_score = true

	_score_panel.visible = show_score
	if show_score:
		_score_title.text = score_title
		_fill_scoreboard()
	else:
		_score_title.text = score_title

	# --- real match-end screen (replaces the Tab scoreboard at match end) --
	var ended := state == "ended"
	if ended != _end_shown:
		_end_shown = ended
		if ended:
			# Local end cue: victory fanfare / defeat sting.
			var end_result: Dictionary = _gm.call("get_result") if _gm != null else {}
			var end_winner: Dictionary = end_result.get("winner", {})
			var end_local: int = int(_gm.call("get_local_id")) if _gm != null else -1
			var end_won: bool = int(end_winner.get("id", -1)) == end_local
			Sfx.play_ui("sfx_victory" if end_won else "sfx_defeat", -2.0)
			# Host: REMATCH + RETURN TO MENU, guest: RETURN TO ROOM + RETURN TO
			# MENU, solo: RETURN TO TITLE. Freshly configured for every end.
			_configure_end_buttons()
		else:
			_end_primary_pending = false
		if ended and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			_end_was_captured = true
			GameCursorScript.release()
		elif not ended and _end_was_captured:
			_end_was_captured = false
			GameCursorScript.capture(get_tree())
	_end_root.visible = ended
	if ended:
		_fill_end_screen()

	# --- red vignette / hit marker ---------------------------------------
	_flash = maxf(0.0, _flash - delta * 1.9)
	_hit_alpha = maxf(0.0, _hit_alpha - delta * 2.6)
	_hit_root.modulate = Color(1, 1, 1, _hit_alpha)
	var hit_col := Color(1.0, 0.25, 0.22) if _hit_kill else Color(1, 1, 1)
	for t in _hit_lines:
		(t as ColorRect).color = hit_col

	var low: float = clampf((0.55 - frac) / 0.55, 0.0, 1.0)
	var pulse := 0.0
	if frac < 0.3:
		pulse = 0.10 * low * (0.5 + 0.5 * sin(_time * 7.0))
	var vig: float = clampf(low + pulse + _flash * 0.55, 0.0, 1.0)
	_red_mat.set_shader_parameter("vignette", vig)
	_red_mat.set_shader_parameter("flash", clampf(_flash * 0.85, 0.0, 1.0))

	# --- kill feed fade --------------------------------------------------
	if not _feed_entries.is_empty():
		var keep: Array = []
		for e in _feed_entries:
			var lbl: Label = e.label
			var age: float = _time - float(e.t)
			if age > FEED_LIFE:
				lbl.queue_free()
				continue
			if age > FEED_LIFE - 0.8:
				lbl.modulate.a = clampf((FEED_LIFE - age) / 0.8, 0.0, 1.0)
			keep.append(e)
		_feed_entries = keep


func _fill_scoreboard() -> void:
	var rows: Array = _gm.call("get_leaderboard")
	var local_id := int(_gm.call("get_local_id"))
	for i in range(_score_rows.size()):
		var cells: Array = _score_rows[i]
		var show: bool = i < rows.size()
		for c in cells:
			(c as Label).visible = show
		if not show:
			continue
		var r: Dictionary = rows[i]
		var alive: bool = bool(r.get("alive", true))
		var hp_v: float = float(r.get("hp", 0.0))
		var st := "ALIVE" if alive else "OUT"
		var mine := int(r.get("id", 0)) == local_id
		if alive and mine:
			st += " (YOU)"
		var nm: String = str(r.get("name", "?"))
		if nm.length() > 12:
			nm = nm.substr(0, 12)
		var ch: String = str(r.get("char", ""))
		for cid in ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship"]:
			if ch == cid:
				ch = ch.capitalize()
				break
		var values: Array = [
			str(int(r.get("place", i + 1))),
			nm,
			ch,
			str(int(r.get("kills", 0))),
			str(int(r.get("deaths", 0))),
			str(int(round(hp_v))),
			st,
		]
		var base := Color(1.0, 0.90, 0.48) if mine else Color(0.94, 0.96, 1.0)
		for c in range(cells.size()):
			var lbl: Label = cells[c]
			lbl.text = str(values[c])
			lbl.add_theme_color_override("font_color", base if alive else Color(0.62, 0.66, 0.72))
