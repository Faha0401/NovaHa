## v2.0 upgrade tree screen (v2.0.3): rounded icon nodes + HSR-style detail panel.
##
## 1 root "City Breaker" + 9 paid nodes in 3 branches, each with 3 levels
## (config/campaign.json "tree"). Nodes live at the [col, row] grid from the
## config and use the imported skill-tree icon set. Click a node to select it
## (right panel shows its description); click it again - or press LEVEL UP in
## the panel - to buy the next level (Campaign.buy_node validates coins and
## the parent prerequisite).
extends Control

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")

const GRID_X0 := 130.0
const GRID_X_STEP := 200.0
const GRID_Y0 := 360.0
const GRID_Y_STEP := 170.0
const NODE_DIAMETER := 86.0
const ICON_SIZE := 44.0

const COL_OWNED := Color(0.16, 0.42, 0.24)
const COL_AVAILABLE := Color(0.18, 0.28, 0.50)
const COL_AFFORD_LACK := Color(0.34, 0.27, 0.18)
const COL_LOCKED := Color(0.15, 0.16, 0.21)
const COL_MAXED := Color(0.20, 0.48, 0.28)
const BORDER_OWNED := Color(0.45, 0.85, 0.50)
const BORDER_AVAILABLE := Color(0.55, 0.72, 0.95)
const BORDER_AFFORD_LACK := Color(0.80, 0.62, 0.30)
const BORDER_LOCKED := Color(0.30, 0.32, 0.38)
const BORDER_SELECTED := Color(1.0, 0.86, 0.38)

var _c: Node = null
var _coins_label: Label = null
var _nodes: Array = []
var _buttons: Dictionary = {}
var _node_icons: Dictionary = {}
var _level_labels: Dictionary = {}
var _icon_tex: Dictionary = {}
var _toast: Label = null
var _toast_tween: Tween = null
var _edges: Array = []
var _selected_id: String = ""

# right detail panel
var _p_icon_bg: Panel = null
var _p_icon: TextureRect = null
var _p_name: Label = null
var _p_level: Label = null
var _p_state: Label = null
var _p_desc: Label = null
var _p_next_title: Label = null
var _p_next: Label = null
var _p_btn: Button = null


func _ready() -> void:
	_c = get_node_or_null("/root/Campaign")
	if _c == null:
		return
	GameCursorScript.ensure(get_tree())
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_selected_id = String(_c.call("root_id"))
	_build_ui()
	_refresh()
	queue_redraw()


func _pos_of(n: Dictionary) -> Vector2:
	var p: Array = n.get("pos", [0, 0])
	return Vector2(GRID_X0 + float(p[0]) * GRID_X_STEP, GRID_Y0 + float(p[1]) * GRID_Y_STEP)


func _tree_node_by_id(id: String) -> Dictionary:
	if _c == null:
		return {}
	if id == String(_c.call("root_id")):
		return Dictionary(_c.call("tree_root"))
	return Dictionary(_c.call("tree_node", id))


func _icon_of(id: String) -> Texture2D:
	if _icon_tex.has(id):
		return _icon_tex[id] as Texture2D
	var nd := _tree_node_by_id(id)
	var path := str(nd.get("icon", ""))
	var tex: Texture2D = null
	if path != "" and ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	_icon_tex[id] = tex
	return tex


func _circle_box(col: Color, border_col: Color, border_w: int) -> StyleBoxFlat:
	var sb := UiStyle.make_box(col, int(NODE_DIAMETER * 0.5), border_w, 4)
	sb.border_color = border_col
	return sb


func _flat_box(col: Color, radius: int, border_w: int, border_col: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(radius)
	sb.set_border_width_all(border_w)
	sb.border_color = border_col
	return sb


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.06, 0.08, 0.13)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.show_behind_parent = true
	add_child(bg)

	var title := Label.new()
	title.position = Vector2(48, 22)
	title.text = "UPGRADE TREE  -  CITY BREAKER"
	UiStyle.style_label(title, 26, Color(1.0, 0.86, 0.38), 9)
	add_child(title)

	var head := HBoxContainer.new()
	head.position = Vector2(880, 24)
	head.size = Vector2(352, 40)
	head.alignment = BoxContainer.ALIGNMENT_END
	add_child(head)

	_coins_label = Label.new()
	UiStyle.style_label(_coins_label, 24, Color(1.0, 0.86, 0.38), 8)
	head.add_child(_coins_label)

	var root: Dictionary = Dictionary(_c.call("tree_root"))
	_add_node(root, true)
	for n in _c.call("tree_nodes"):
		_add_node(Dictionary(n), false)

	_build_panel()

	var back := Button.new()
	back.position = Vector2(48, 646)
	back.size = Vector2(260, 54)
	UiStyle.style_button(back, Color(0.55, 0.30, 0.30), 22, 8)
	back.text = "BACK TO MAP"
	back.pressed.connect(_on_back_pressed)
	add_child(back)

	var hint := Label.new()
	hint.position = Vector2(336, 660)
	UiStyle.style_label(hint, 14, Color(0.72, 0.78, 0.90), 4)
	hint.text = "CLICK A NODE TO VIEW IT  -  CLICK IT AGAIN TO LEVEL UP.  COINS COME FROM STAGES."
	add_child(hint)

	_toast = Label.new()
	_toast.position = Vector2(300, 610)
	_toast.size = Vector2(820, 32)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStyle.style_label(_toast, 21, Color(1.0, 0.90, 0.5), 6)
	_toast.modulate.a = 0.0
	add_child(_toast)


func _build_panel() -> void:
	var panel := PanelContainer.new()
	panel.position = Vector2(860, 84)
	panel.size = Vector2(376, 550)
	var psb := _flat_box(Color(0.10, 0.12, 0.19), 18, 3, Color(0.28, 0.32, 0.44))
	psb.content_margin_left = 18
	psb.content_margin_right = 18
	psb.content_margin_top = 12
	psb.content_margin_bottom = 12
	psb.shadow_size = 6
	panel.add_theme_stylebox_override("panel", psb)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	panel.add_child(vb)

	var iwrap := CenterContainer.new()
	iwrap.custom_minimum_size = Vector2(0, 80)
	vb.add_child(iwrap)
	_p_icon_bg = Panel.new()
	_p_icon_bg.custom_minimum_size = Vector2(76, 76)
	_p_icon_bg.size = Vector2(76, 76)
	var isb := UiStyle.make_box(COL_AVAILABLE, 38, 4, 0)
	isb.border_color = BORDER_AVAILABLE
	_p_icon_bg.add_theme_stylebox_override("panel", isb)
	iwrap.add_child(_p_icon_bg)
	_p_icon = TextureRect.new()
	_p_icon.position = Vector2(15, 15)
	_p_icon.size = Vector2(46, 46)
	_p_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_p_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_p_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_p_icon_bg.add_child(_p_icon)

	_p_name = Label.new()
	_p_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_p_name.clip_text = true
	UiStyle.style_label(_p_name, 22, Color(1.0, 0.90, 0.45), 6)
	vb.add_child(_p_name)

	_p_level = Label.new()
	_p_level.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(_p_level, 15, Color(0.72, 0.82, 1.0), 4)
	vb.add_child(_p_level)

	_p_state = Label.new()
	_p_state.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_p_state.clip_text = true
	UiStyle.style_label(_p_state, 13, Color(1.0, 0.80, 0.42), 4)
	vb.add_child(_p_state)

	_p_desc = Label.new()
	_p_desc.custom_minimum_size = Vector2(340, 86)
	_p_desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_p_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	UiStyle.style_label(_p_desc, 13, Color(0.92, 0.95, 1.0), 3)
	vb.add_child(_p_desc)

	_p_next_title = Label.new()
	UiStyle.style_label(_p_next_title, 13, Color(1.0, 0.86, 0.38), 4)
	vb.add_child(_p_next_title)

	_p_next = Label.new()
	_p_next.custom_minimum_size = Vector2(340, 74)
	_p_next.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_p_next.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	UiStyle.style_label(_p_next, 12, Color(0.66, 0.80, 1.0), 3)
	vb.add_child(_p_next)

	_p_btn = Button.new()
	_p_btn.custom_minimum_size = Vector2(0, 50)
	_p_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_p_btn.focus_mode = Control.FOCUS_NONE
	# Long labels (e.g. "LOCKED - UNLOCK PARENT NODE") must not
	# widen the PanelContainer past its fixed 376 px column and off-screen.
	_p_btn.clip_text = true
	_p_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	UiStyle.style_button(_p_btn, Color(0.20, 0.47, 0.80), 20, 8)
	var dis := UiStyle.make_box(Color(0.22, 0.24, 0.30), 16, 4, 0)
	dis.border_color = Color(0.36, 0.38, 0.46)
	_p_btn.add_theme_stylebox_override("disabled", dis)
	_p_btn.add_theme_color_override("font_disabled_color", Color(0.62, 0.66, 0.74))
	_p_btn.pressed.connect(_on_upgrade_pressed)
	vb.add_child(_p_btn)


func _add_node(n: Dictionary, is_root: bool) -> void:
	var id := String(n.get("id", ""))
	var center := _pos_of(n)
	var d := Vector2(NODE_DIAMETER, NODE_DIAMETER)
	var btn := Button.new()
	btn.name = "Node_" + id
	btn.position = center - d * 0.5
	btn.size = d
	btn.custom_minimum_size = d
	btn.focus_mode = Control.FOCUS_NONE
	btn.pressed.connect(_on_node_pressed.bind(id))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	add_child(btn)
	_buttons[id] = btn

	var ic := TextureRect.new()
	ic.name = "Icon"
	ic.position = (d - Vector2(ICON_SIZE, ICON_SIZE)) * 0.5
	ic.size = Vector2(ICON_SIZE, ICON_SIZE)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ic.texture = _icon_of(id)
	ic.modulate = Color(1, 1, 1, 0.95)
	btn.add_child(ic)
	_node_icons[id] = ic

	var lv := Label.new()
	lv.name = "Level"
	lv.position = Vector2(center.x - 70.0, center.y + NODE_DIAMETER * 0.5 + 4.0)
	lv.size = Vector2(140, 18)
	lv.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStyle.style_label(lv, 12, Color(0.78, 0.86, 1.0), 4)
	add_child(lv)
	_level_labels[id] = lv

	if is_root:
		return
	# Remember the edge to the parent for _draw().
	var parent_id := String(n.get("parent", ""))
	if parent_id != "":
		var parent := _tree_node_by_id(parent_id)
		_edges.append({"from": _pos_of(parent), "to": center, "id": id, "parent": parent_id})


func _draw() -> void:
	for e in _edges:
		var owned: bool = _c != null and bool(_c.call("owned", String(e["id"])))
		var parent_owned: bool = _c != null and bool(_c.call("owned", String(e["parent"])))
		var col := Color(0.30, 0.34, 0.44)
		if owned:
			col = Color(0.35, 0.80, 0.45)
		elif parent_owned:
			col = Color(0.45, 0.62, 0.92)
		draw_line(e["from"], e["to"], Color(0.03, 0.04, 0.07), 10.0, true)
		draw_line(e["from"], e["to"], col, 5.0, true)


func _node_state(id: String) -> Dictionary:
	var lv := int(_c.call("node_level", id))
	var mx := int(_c.call("node_max_level", id))
	var nd := _tree_node_by_id(id)
	var parent_id := String(nd.get("parent", ""))
	var parent_owned := parent_id == "" or bool(_c.call("owned", parent_id))
	var cost_next := int(_c.call("node_next_cost", id))
	var coins := int(_c.call("coins"))
	var col := COL_AVAILABLE
	var bord := BORDER_AVAILABLE
	var mod := Color(1, 1, 1, 1)
	if lv >= mx:
		col = COL_MAXED
		bord = BORDER_SELECTED
	elif lv >= 1:
		col = COL_OWNED
		bord = BORDER_OWNED
	elif not parent_owned:
		col = COL_LOCKED
		bord = BORDER_LOCKED
		mod = Color(0.52, 0.55, 0.62, 1.0)
	elif coins < cost_next:
		col = COL_AFFORD_LACK
		bord = BORDER_AFFORD_LACK
	return {"lv": lv, "max": mx, "parent_owned": parent_owned, "cost_next": cost_next, "coins": coins,
		"col": col, "border": bord, "modulate": mod}


func _refresh() -> void:
	if _c == null:
		return
	_coins_label.text = "COINS %d" % int(_c.call("coins"))
	var root: Dictionary = Dictionary(_c.call("tree_root"))
	var all_nodes: Array = [root]
	for n in _c.call("tree_nodes"):
		all_nodes.append(Dictionary(n))
	for n in all_nodes:
		var nd: Dictionary = n
		var id := String(nd.get("id", ""))
		var btn: Button = _buttons.get(id)
		if btn == null:
			continue
		var st := _node_state(id)
		var lv: int = st["lv"]
		var mx: int = st["max"]
		var col: Color = st["col"]
		var bord: Color = st["border"]
		if id == _selected_id:
			bord = BORDER_SELECTED
			col = col.lightened(0.10)
		btn.add_theme_stylebox_override("normal", _circle_box(col, bord, 4))
		btn.add_theme_stylebox_override("hover", _circle_box(col.lightened(0.08), bord, 4))
		btn.add_theme_stylebox_override("pressed", _circle_box(col.darkened(0.08), BORDER_SELECTED, 5))
		btn.modulate = st["modulate"]
		var ic: TextureRect = _node_icons.get(id)
		if ic != null:
			ic.modulate = Color(1, 1, 1, 0.95) if bool(st["parent_owned"]) or lv >= 1 else Color(0.55, 0.58, 0.66, 0.9)
		var lv_lbl: Label = _level_labels.get(id)
		if lv_lbl != null:
			if lv <= 0:
				lv_lbl.text = "LOCKED" if not bool(st["parent_owned"]) else "LV 0/%d" % mx
				lv_lbl.add_theme_color_override("font_color", Color(0.55, 0.58, 0.66))
			elif lv >= mx:
				lv_lbl.text = "MAX  LV %d" % mx
				lv_lbl.add_theme_color_override("font_color", Color(1.0, 0.86, 0.38))
			else:
				lv_lbl.text = "LV %d/%d" % [lv, mx]
				lv_lbl.add_theme_color_override("font_color", Color(0.72, 0.95, 0.78) if lv >= 1 else Color(0.82, 0.87, 1.0))
	_refresh_panel()
	queue_redraw()


func _refresh_panel() -> void:
	var id := _selected_id
	var nd := _tree_node_by_id(id)
	if nd.is_empty():
		return
	var st := _node_state(id)
	var lv: int = st["lv"]
	var mx: int = st["max"]
	_p_name.text = String(nd.get("name", id)).to_upper()
	_p_icon.texture = _icon_of(id)
	_p_icon_bg.add_theme_stylebox_override("panel", _circle_box(st["col"], st["border"], 4))
	_p_level.text = "LEVEL %d / %d" % [maxi(0, lv), mx]
	# current + next level descriptions
	var now_lv := maxi(1, lv)
	var cur_def := Dictionary(_c.call("node_level_def", id, now_lv))
	_p_desc.text = String(cur_def.get("desc", ""))
	if lv <= 0:
		_p_desc.text = "NOT UNLOCKED YET - UNLOCK IT TO USE THIS EFFECT."
	if lv >= mx:
		_p_next_title.text = "MAX LEVEL REACHED"
		_p_next.text = "This node is fully upgraded."
		_p_btn.text = "MAX LEVEL"
		_p_btn.disabled = true
		_p_state.text = "MAXED"
		return
	var next_def := Dictionary(_c.call("node_level_def", id, lv + 1))
	var cost := int(next_def.get("cost", 0))
	_p_next_title.text = "NEXT LEVEL  (LV %d)" % (lv + 1) if lv >= 1 else "UNLOCK  (LV 1)"
	_p_next.text = String(next_def.get("desc", ""))
	if not bool(st["parent_owned"]):
		_p_btn.text = "LOCKED - UNLOCK PARENT NODE"
		_p_btn.disabled = true
		_p_state.text = "LOCKED"
	elif int(st["coins"]) < cost:
		_p_btn.text = "NEED %d COINS" % cost
		_p_btn.disabled = true
		_p_state.text = "COST %d  -  NOT ENOUGH COINS" % cost
	else:
		_p_btn.text = ("LEVEL UP   -   %d COINS" % cost) if lv >= 1 else ("UNLOCK   -   %d COINS" % cost)
		_p_btn.disabled = false
		_p_state.text = "COST %d" % cost


func _on_node_pressed(id: String) -> void:
	if _selected_id != id:
		_selected_id = id
		_refresh()
		return
	_try_buy(id)


func _on_upgrade_pressed() -> void:
	_try_buy(_selected_id)


func _try_buy(id: String) -> void:
	var res: Dictionary = Dictionary(_c.call("buy_node", id))
	var nd := _tree_node_by_id(id)
	var nm := String(nd.get("name", id))
	if bool(res.get("ok", false)):
		_show_toast("LEVEL UP!  %s  LV %d" % [nm, int(res.get("level", 1))])
	else:
		match String(res.get("reason", "")):
			"max":
				_show_toast("Already at max level")
			"parent":
				_show_toast("Unlock the previous node first")
			"coins":
				_show_toast("Not enough coins")
			_:
				_show_toast("Unavailable")
	_refresh()


func _show_toast(text: String) -> void:
	if _toast == null:
		return
	_toast.text = text
	_toast.modulate.a = 1.0
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(1.4)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.4)


func _on_back_pressed() -> void:
	LoadingScreenScript.load_scene(get_tree(), "res://scenes/ui/campaign_map.tscn")


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		_on_back_pressed()
		get_viewport().set_input_as_handled()
