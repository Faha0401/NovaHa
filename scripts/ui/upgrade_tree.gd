## v2.0 upgrade tree screen: one root "City Breaker" (free, always owned) and
## three branches of 3 paid nodes. Nodes live at the [col, row] grid from
## config/campaign.json, edges connect each node to its parent, and buying uses
## Campaign.buy_node (prerequisites + coins validated there).
extends Control

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")

const GRID_X0 := 175.0
const GRID_X_STEP := 295.0
const GRID_Y0 := 360.0
const GRID_Y_STEP := 175.0
const NODE_SIZE := Vector2(260, 130)

var _c: Node = null
var _coins_label: Label = null
var _nodes: Array = []
var _buttons: Dictionary = {}
var _toast: Label = null
var _toast_tween: Tween = null
var _edges: Array = []


func _ready() -> void:
	_c = get_node_or_null("/root/Campaign")
	if _c == null:
		return
	GameCursorScript.ensure(get_tree())
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	_refresh()
	queue_redraw()


func _pos_of(n: Dictionary) -> Vector2:
	var p: Array = n.get("pos", [0, 0])
	return Vector2(GRID_X0 + float(p[0]) * GRID_X_STEP, GRID_Y0 + float(p[1]) * GRID_Y_STEP)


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

	var back := Button.new()
	back.position = Vector2(48, 640)
	back.size = Vector2(280, 56)
	UiStyle.style_button(back, Color(0.55, 0.30, 0.30), 24, 9)
	back.text = "BACK TO MAP"
	back.pressed.connect(_on_back_pressed)
	add_child(back)

	var hint := Label.new()
	hint.position = Vector2(360, 654)
	UiStyle.style_label(hint, 16, Color(0.72, 0.78, 0.90), 5)
	hint.text = "Coins come from clearing stages (first clear + star bonus)."
	add_child(hint)

	_toast = Label.new()
	_toast.position = Vector2(360, 604)
	_toast.size = Vector2(820, 34)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(_toast, 22, Color(1.0, 0.90, 0.5), 6)
	_toast.modulate.a = 0.0
	add_child(_toast)


func _add_node(n: Dictionary, is_root: bool) -> void:
	var id := String(n.get("id", ""))
	var btn := Button.new()
	btn.name = "Node_" + id
	btn.position = _pos_of(n) - NODE_SIZE * 0.5
	btn.size = NODE_SIZE
	btn.custom_minimum_size = NODE_SIZE
	btn.clip_contents = true
	btn.pressed.connect(_on_node_pressed.bind(id))
	add_child(btn)
	_buttons[id] = btn

	var nm := Label.new()
	nm.name = "Name"
	nm.position = Vector2(10, 5)
	nm.size = Vector2(NODE_SIZE.x - 20, 22)
	nm.clip_text = true
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStyle.style_label(nm, 15, Color(1.0, 0.90, 0.45), 4)
	nm.text = String(n.get("name", id)).to_upper()
	btn.add_child(nm)

	var ds := Label.new()
	ds.name = "Desc"
	ds.position = Vector2(10, 28)
	ds.size = Vector2(NODE_SIZE.x - 20, 64)
	ds.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ds.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ds.clip_text = true
	UiStyle.style_label(ds, 11, Color(0.88, 0.92, 0.98), 2)
	ds.text = String(n.get("desc", ""))
	btn.add_child(ds)

	var cost := Label.new()
	cost.name = "Cost"
	cost.position = Vector2(10, 98)
	cost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStyle.style_label(cost, 13, Color(1.0, 0.82, 0.40), 4)
	btn.add_child(cost)

	if is_root:
		return
	# Remember the edge to the parent for _draw().
	var parent_id := String(n.get("parent", ""))
	if parent_id != "":
		var parent: Dictionary = Dictionary(_c.call("tree_root")) if parent_id == String(_c.call("root_id")) else Dictionary(_c.call("tree_node", parent_id))
		_edges.append({"from": _pos_of(parent), "to": _pos_of(n), "id": id, "parent": parent_id})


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
		var is_owned: bool = bool(_c.call("owned", id))
		var parent_id := String(nd.get("parent", ""))
		var parent_owned: bool = parent_id == "" or bool(_c.call("owned", parent_id))
		var cost_i := int(nd.get("cost", 0))
		var cost_lbl := btn.get_node_or_null("Cost") as Label
		if cost_lbl != null:
			if is_owned:
				cost_lbl.text = "OWNED"
			elif not parent_owned:
				cost_lbl.text = "LOCKED"
			else:
				cost_lbl.text = "%d coins" % cost_i
		var col := Color(0.20, 0.30, 0.52)
		if is_owned:
			col = Color(0.20, 0.52, 0.30)
		elif not parent_owned:
			col = Color(0.20, 0.22, 0.28)
		elif int(_c.call("coins")) < cost_i:
			col = Color(0.36, 0.30, 0.20)
		btn.add_theme_stylebox_override("normal", UiStyle.make_box(col, 16, 5, 5))
		btn.modulate = Color(1, 1, 1, 1) if (is_owned or parent_owned) else Color(0.7, 0.7, 0.75, 1)
	queue_redraw()


func _on_node_pressed(id: String) -> void:
	var res: Dictionary = Dictionary(_c.call("buy_node", id))
	var ok: bool = bool(res.get("ok", false))
	var nd: Dictionary = Dictionary(_c.call("tree_node", id))
	if nd.is_empty():
		nd = Dictionary(_c.call("tree_root"))
	var nm := String(nd.get("name", id))
	if ok:
		_show_toast("UNLOCKED  %s" % nm)
	else:
		match String(res.get("reason", "")):
			"owned":
				_show_toast("Already owned")
			"parent":
				_show_toast("Buy the previous node first")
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
