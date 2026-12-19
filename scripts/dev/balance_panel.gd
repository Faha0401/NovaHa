extends CanvasLayer
##
## Local-only Balance editor (dev tool — never shipped on Web).
##
## Shows every tunable number in res://config/balance.json as a table. Editing
## a value applies it live (Balance.changed) and SAVE writes the JSON back so
## the change can be committed and released with tools/release_web.ps1.
## Open / hide with F9. Only installed by the Balance autoload on desktop debug
## builds; scripts/dev/* is excluded from the Web export and the Web build
## never loads this file.

const BalanceScript := preload("res://autoload/balance.gd")
const UiStyle := preload("res://scripts/ui/ui_style.gd")
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")

const LAYER := 100
const PANEL_POS := Vector2(24.0, 20.0)
const PANEL_SIZE := Vector2(900.0, 676.0)
const TEXT_COLOR := Color(0.90, 0.93, 1.0, 1.0)
const DIM_COLOR := Color(0.62, 0.68, 0.80, 1.0)
const GOLD := Color(1.0, 0.86, 0.38, 1.0)
const OK_COLOR := Color(0.55, 0.95, 0.62, 1.0)
const ERR_COLOR := Color(1.0, 0.48, 0.42, 1.0)

var _root: Control
var _panel: PanelContainer
var _filter: LineEdit
var _list: VBoxContainer
var _status: Label
var _built: bool = false
## [{ "key": String, "value": Variant, "edit": LineEdit, "row": Control }]
var _rows: Array = []
var _headers: Array = []
var _mouse_was_captured: bool = false

func _ready() -> void:
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).keycode == KEY_F9:
		_toggle()
		get_viewport().set_input_as_handled()

func _build() -> void:
	_root = Control.new()
	_root.name = "Root"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = UiStyle.get_theme()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.visible = false
	add_child(_root)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.position = PANEL_POS
	_panel.custom_minimum_size = PANEL_SIZE
	_panel.add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.055, 0.07, 0.115, 0.97), 14, 3, 6))
	_root.add_child(_panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	_panel.add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	margin.add_child(col)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	col.add_child(top)
	var title := Label.new()
	title.text = "DEV BALANCE  (local only · F9 toggle)"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiStyle.style_label(title, 24, GOLD, 6)
	top.add_child(title)
	_filter = LineEdit.new()
	_filter.placeholder_text = "filter keys..."
	_filter.custom_minimum_size = Vector2(230.0, 0.0)
	_filter.clear_button_enabled = true
	UiStyle.style_line_edit(_filter, 16)
	_filter.text_changed.connect(_on_filter_changed)
	top.add_child(_filter)

	var hint := Label.new()
	hint.text = "Edits apply live (player input blocked while open). SAVE writes res://config/balance.json — then run tools/release_web.ps1 to commit & publish."
	hint.autowrap_mode = TextServer.AUTOWRAP_OFF
	UiStyle.style_label(hint, 13, DIM_COLOR, 3)
	col.add_child(hint)

	_list = VBoxContainer.new()
	_list.name = "Rows"
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 4)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0.0, 470.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.add_child(_list)
	col.add_child(scroll)

	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 10)
	col.add_child(bottom)
	var save_btn := Button.new()
	save_btn.text = "SAVE TO res://"
	UiStyle.style_button(save_btn, Color(0.20, 0.62, 0.34), 20, 6)
	save_btn.custom_minimum_size = Vector2(210.0, 44.0)
	save_btn.pressed.connect(_on_save_pressed)
	bottom.add_child(save_btn)
	var reload_btn := Button.new()
	reload_btn.text = "RELOAD FILE"
	UiStyle.style_button(reload_btn, Color(0.26, 0.44, 0.72), 20, 6)
	reload_btn.custom_minimum_size = Vector2(190.0, 44.0)
	reload_btn.pressed.connect(_on_reload_pressed)
	bottom.add_child(reload_btn)
	_status = Label.new()
	_status.text = ""
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_status.clip_text = true
	UiStyle.style_label(_status, 14, DIM_COLOR, 3)
	bottom.add_child(_status)
	var close_btn := Button.new()
	close_btn.text = "CLOSE"
	UiStyle.style_button(close_btn, Color(0.52, 0.24, 0.24), 20, 6)
	close_btn.custom_minimum_size = Vector2(120.0, 44.0)
	close_btn.pressed.connect(_toggle)
	bottom.add_child(close_btn)

func _toggle() -> void:
	if not _root.visible:
		# Block the player's controls through the same switch the pause menu
		# uses, and free the pointer so the cursor can move over the panel.
		# Deliberately NOT pausing the SceneTree: pausing froze the pointer in
		# the editor's embedded game window (mouse never moved over the panel).
		_mouse_was_captured = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		_root.visible = true
		get_tree().call_group("playable", "set_input_blocked", true)
		GameCursorScript.release()
		if not _built:
			_rebuild()
			_built = true
		_filter.text = ""
		_on_filter_changed("")
		_set_status("", DIM_COLOR)
	else:
		_root.visible = false
		get_viewport().gui_release_focus()
		get_tree().call_group("playable", "set_input_blocked", false)
		if _mouse_was_captured:
			GameCursorScript.capture(get_tree())
		else:
			GameCursorScript.release()

func _rebuild() -> void:
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_rows.clear()
	_headers.clear()
	var last_group: String = ""
	for leaf in BalanceScript.leaves():
		var key: String = str(leaf["key"])
		var cut: int = key.rfind(".")
		var group: String = key.substr(0, cut) if cut > 0 else "(root)"
		var name: String = key.substr(cut + 1) if cut > 0 else key
		if group != last_group:
			last_group = group
			var head := Label.new()
			head.text = "── %s ──" % group.to_upper()
			UiStyle.style_label(head, 15, GOLD, 3)
			_list.add_child(head)
			_headers.append(head)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var lbl := Label.new()
		lbl.text = name
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UiStyle.style_label(lbl, 16, TEXT_COLOR, 3)
		row.add_child(lbl)
		var edit := LineEdit.new()
		edit.text = _format_value(leaf["value"])
		edit.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		edit.custom_minimum_size = Vector2(120.0, 34.0)
		edit.size_flags_horizontal = Control.SIZE_SHRINK_END
		UiStyle.style_line_edit(edit, 16)
		edit.text_submitted.connect(func(_t: String) -> void: _on_edit_committed(key, edit))
		edit.focus_exited.connect(func() -> void: _on_edit_committed(key, edit))
		row.add_child(edit)
		_list.add_child(row)
		_rows.append({"key": key, "value": leaf["value"], "edit": edit, "row": row})

func _format_value(v: Variant) -> String:
	if v is int:
		return str(v)
	if v is float:
		if is_equal_approx(v, round(v)) and absf(v) >= 1.0:
			return "%.1f" % v
		# GDScript's % operator has no %g; String.num trims trailing zeros.
		return String.num(v, 5)
	return str(v)

func _on_edit_committed(key: String, edit: LineEdit) -> void:
	var s: String = edit.text.strip_edges()
	if not s.is_valid_float():
		_set_status("not a number: %s" % s, ERR_COLOR)
		edit.text = _format_value(BalanceScript.num(key, 0.0))
		return
	var v: float = s.to_float()
	var old: float = BalanceScript.num(key, 0.0)
	if absf(v - old) < 1e-9:
		return
	BalanceScript.set_value(key, v)
	for r in _rows:
		if str(r["key"]) == key:
			r["value"] = v
			break
	_set_status("live  %s = %s" % [key, _format_value(v)], OK_COLOR)

func _on_save_pressed() -> void:
	var balance: Node = get_node_or_null("/root/Balance")
	var ok: bool = false
	if balance != null:
		ok = bool(balance.call("save"))
	if ok:
		_set_status("saved config/balance.json", OK_COLOR)
	else:
		_set_status("save failed", ERR_COLOR)

func _on_reload_pressed() -> void:
	BalanceScript.reload()
	_built = false
	_rebuild()
	_built = true
	_on_filter_changed(_filter.text)
	_set_status("reloaded from disk", OK_COLOR)

func _on_filter_changed(text: String) -> void:
	var needle: String = text.strip_edges().to_lower()
	var visible_keys: Dictionary = {}
	for r in _rows:
		var key: String = str(r["key"]).to_lower()
		var show: bool = needle == "" or key.find(needle) >= 0
		(r["row"] as Control).visible = show
		if show:
			visible_keys[key] = true
	# Group headers stay visible only when one of their rows is visible.
	var shown_group: String = ""
	for h in _headers:
		var g: String = str((h as Label).text).trim_prefix("── ").trim_suffix(" ──").to_lower()
		var any: bool = false
		for r in _rows:
			var k: String = str(r["key"]).to_lower()
			var cut: int = k.rfind(".")
			var grp: String = k.substr(0, cut) if cut > 0 else "(root)"
			if grp == g and (r["row"] as Control).visible:
				any = true
				break
		(h as Label).visible = any
		if any:
			shown_group = g
	if shown_group == "":
		pass

func _set_status(text: String, color: Color) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", color)
