## v2.0 solo campaign chapter map: 4 stages on a path, hero picker, coins /
## star totals, player display name (browser-persistent profile) and buttons to
## the upgrade tree. Builds its UI in code so the scene stays a single node.
extends Control

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")

const CHAR_LABELS: Dictionary = {
	"cyt": "on9 man", "john": "John Ma", "kaho": "wong gau", "paksum": "justsome",
	"fulk": "Fulk", "yoga": "Yoga", "boatship": "Boatship", "dustin": "Dustin",
	"banana": "Banana Man",
}
const CHAR_ORDER: Array[String] = ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship", "dustin", "banana"]
const PATH_POINTS: Array[Vector2] = [
	Vector2(150, 220), Vector2(420, 130), Vector2(690, 230), Vector2(960, 120),
]
const STAGE_SAVE_ORDER: Dictionary = {"c1_1": "1-1", "c1_2": "1-2", "c1_3": "1-3", "c1_4": "1-4"}

var _c: Node = null
var _coins_label: Label = null
var _stars_label: Label = null
var _name_edit: LineEdit = null
var _offline_label: Label = null
var _stage_buttons: Dictionary = {}
var _selected: String = ""
var _detail_name: Label = null
var _detail_desc: Label = null
var _detail_stars: Label = null
var _detail_reward: Label = null
var _hero_label: Label = null
var _start_btn: Button = null
var _toast: Label = null
var _toast_tween: Tween = null
var _name_save_ms: int = 0


func _ready() -> void:
	_c = get_node_or_null("/root/Campaign")
	if _c == null:
		return
	GameCursorScript.ensure(get_tree())
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	_refresh()
	var ids: Array = _c.call("stage_ids")
	if not ids.is_empty():
		_select(String(ids[0]))


func _process(_delta: float) -> void:
	if _c == null or _name_edit == null:
		return
	# Debounced display-name save (Campaign validates + pushes to the server).
	if _name_edit.text.strip_edges() != String(_c.call("profile_name")):
		_name_save_ms += 1
		if _name_save_ms > 40:
			_name_save_ms = 0
			_c.call("set_profile_name", _name_edit.text)
			_refresh()


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.07, 0.09, 0.14)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	# --- header: row 1 title + coins/stars, row 2 name field (right) ---
	var title := Label.new()
	title.position = Vector2(48, 16)
	title.text = "CAMPAIGN  -  CHAPTER 1: %s" % String(_c.call("chapter_name")).to_upper()
	UiStyle.style_label(title, 26, Color(1.0, 0.86, 0.38), 9)
	add_child(title)

	var stats := HBoxContainer.new()
	stats.position = Vector2(760, 18)
	stats.size = Vector2(472, 40)
	stats.alignment = BoxContainer.ALIGNMENT_END
	stats.add_theme_constant_override("separation", 22)
	add_child(stats)

	_coins_label = Label.new()
	UiStyle.style_label(_coins_label, 24, Color(1.0, 0.86, 0.38), 8)
	stats.add_child(_coins_label)

	_stars_label = Label.new()
	UiStyle.style_label(_stars_label, 22, Color(0.85, 0.90, 1.0), 8)
	stats.add_child(_stars_label)

	var name_box := HBoxContainer.new()
	name_box.position = Vector2(900, 66)
	name_box.size = Vector2(332, 42)
	name_box.alignment = BoxContainer.ALIGNMENT_END
	name_box.add_theme_constant_override("separation", 8)
	add_child(name_box)

	var name_lbl := Label.new()
	name_lbl.text = "NAME"
	UiStyle.style_label(name_lbl, 18, Color(0.75, 0.80, 0.90), 6)
	name_box.add_child(name_lbl)

	_name_edit = LineEdit.new()
	_name_edit.custom_minimum_size = Vector2(246, 42)
	_name_edit.max_length = 16
	_name_edit.placeholder_text = "Your name"
	_name_edit.text = String(_c.call("profile_name"))
	UiStyle.style_line_edit(_name_edit, 20)
	_name_edit.text_submitted.connect(_on_name_submitted)
	_name_edit.focus_exited.connect(_on_name_submitted.bind(""))
	name_box.add_child(_name_edit)

	# --- stage path ---
	var path := Control.new()
	path.name = "StagePath"
	path.position = Vector2(48, 120)
	path.size = Vector2(1184, 300)
	add_child(path)

	var ids: Array = _c.call("stage_ids")
	for i in range(ids.size()):
		var id := String(ids[i])
		var st: Dictionary = Dictionary(_c.call("stage", id))
		var btn := Button.new()
		btn.name = "Stage_" + id
		btn.position = PATH_POINTS[i] - Vector2(110, 62)
		btn.size = Vector2(220, 124)
		btn.custom_minimum_size = Vector2(220, 124)
		btn.clip_contents = true
		UiStyle.style_button(btn, Color(0.20, 0.30, 0.52), 22, 8)
		btn.pressed.connect(_on_stage_pressed.bind(id))
		path.add_child(btn)
		_stage_buttons[id] = btn
		var tag := Label.new()
		tag.name = "Tag"
		tag.position = Vector2(12, 6)
		tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		UiStyle.style_label(tag, 16, Color(1.0, 0.88, 0.40), 6)
		tag.text = String(STAGE_SAVE_ORDER.get(id, id))
		btn.add_child(tag)
		var nm := Label.new()
		nm.name = "Title"
		nm.position = Vector2(12, 28)
		nm.size = Vector2(198, 26)
		nm.clip_text = true
		nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
		UiStyle.style_label(nm, 16, Color.WHITE, 6)
		nm.text = String(st.get("name", id)).to_upper()
		btn.add_child(nm)
		var stl := Label.new()
		stl.name = "Stars"
		stl.position = Vector2(12, 60)
		stl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		UiStyle.style_label(stl, 18, Color(1.0, 0.86, 0.38), 6)
		btn.add_child(stl)
		var lock := Label.new()
		lock.name = "Lock"
		lock.position = Vector2(12, 90)
		lock.size = Vector2(198, 22)
		lock.clip_text = true
		lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
		UiStyle.style_label(lock, 13, Color(0.85, 0.85, 0.9), 5)
		btn.add_child(lock)

	# --- detail panel ---
	var detail := Panel.new()
	detail.name = "DetailPanel"
	detail.position = Vector2(48, 440)
	detail.size = Vector2(1184, 180)
	var sb := UiStyle.make_box(Color(0.11, 0.14, 0.22), 22, 5, 6)
	detail.add_theme_stylebox_override("panel", sb)
	add_child(detail)

	_detail_name = Label.new()
	_detail_name.position = Vector2(28, 8)
	UiStyle.style_label(_detail_name, 28, Color(1.0, 0.86, 0.38), 9)
	detail.add_child(_detail_name)

	_detail_desc = Label.new()
	_detail_desc.position = Vector2(28, 48)
	_detail_desc.size = Vector2(690, 30)
	_detail_desc.clip_text = true
	UiStyle.style_label(_detail_desc, 18, Color(0.92, 0.94, 0.98), 5)
	detail.add_child(_detail_desc)

	_detail_stars = Label.new()
	_detail_stars.position = Vector2(28, 84)
	_detail_stars.size = Vector2(690, 28)
	_detail_stars.clip_text = true
	UiStyle.style_label(_detail_stars, 17, Color(1.0, 0.86, 0.38), 5)
	detail.add_child(_detail_stars)

	_detail_reward = Label.new()
	_detail_reward.position = Vector2(28, 116)
	_detail_reward.size = Vector2(690, 26)
	_detail_reward.clip_text = true
	UiStyle.style_label(_detail_reward, 16, Color(0.80, 0.88, 0.95), 5)
	detail.add_child(_detail_reward)

	# hero picker
	var hero_box := HBoxContainer.new()
	hero_box.position = Vector2(760, 26)
	hero_box.size = Vector2(396, 54)
	hero_box.add_theme_constant_override("separation", 8)
	detail.add_child(hero_box)

	var prev := Button.new()
	prev.custom_minimum_size = Vector2(54, 54)
	UiStyle.style_button(prev, Color(0.30, 0.36, 0.52), 26, 8)
	prev.text = "<"
	prev.pressed.connect(_on_hero_step.bind(-1))
	hero_box.add_child(prev)

	_hero_label = Label.new()
	_hero_label.custom_minimum_size = Vector2(260, 54)
	_hero_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hero_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	UiStyle.style_label(_hero_label, 24, Color.WHITE, 7)
	hero_box.add_child(_hero_label)

	var next := Button.new()
	next.custom_minimum_size = Vector2(54, 54)
	UiStyle.style_button(next, Color(0.30, 0.36, 0.52), 26, 8)
	next.text = ">"
	next.pressed.connect(_on_hero_step.bind(1))
	hero_box.add_child(next)

	_start_btn = Button.new()
	_start_btn.position = Vector2(760, 96)
	_start_btn.size = Vector2(396, 64)
	_start_btn.custom_minimum_size = Vector2(396, 64)
	UiStyle.style_button(_start_btn, Color(0.22, 0.76, 0.34), 28, 10)
	_start_btn.text = "START STAGE"
	_start_btn.pressed.connect(_on_start_pressed)
	detail.add_child(_start_btn)

	# --- footer buttons ---
	var tree_btn := Button.new()
	tree_btn.position = Vector2(48, 640)
	tree_btn.size = Vector2(300, 56)
	UiStyle.style_button(tree_btn, Color(0.28, 0.45, 0.78), 24, 9)
	tree_btn.text = "UPGRADE TREE"
	tree_btn.pressed.connect(_on_tree_pressed)
	add_child(tree_btn)

	var shop_btn := Button.new()
	shop_btn.name = "ShopButton"
	shop_btn.position = Vector2(366, 640)
	shop_btn.size = Vector2(250, 56)
	UiStyle.style_button(shop_btn, Color(0.50, 0.36, 0.66), 24, 9)
	shop_btn.text = "SKINS"
	shop_btn.pressed.connect(_on_shop_pressed)
	add_child(shop_btn)

	var back_btn := Button.new()
	back_btn.position = Vector2(932, 640)
	back_btn.size = Vector2(300, 56)
	UiStyle.style_button(back_btn, Color(0.55, 0.30, 0.30), 24, 9)
	back_btn.text = "BACK TO TITLE"
	back_btn.pressed.connect(_on_back_pressed)
	add_child(back_btn)

	_offline_label = Label.new()
	_offline_label.position = Vector2(636, 656)
	_offline_label.size = Vector2(284, 26)
	_offline_label.clip_text = true
	UiStyle.style_label(_offline_label, 16, Color(1.0, 0.72, 0.45), 5)
	_offline_label.text = "OFFLINE - saved on this device"
	_offline_label.visible = bool(_c.get("offline"))
	add_child(_offline_label)

	_toast = Label.new()
	_toast.position = Vector2(380, 610)
	_toast.size = Vector2(520, 30)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(_toast, 20, Color(1.0, 0.90, 0.5), 6)
	_toast.modulate.a = 0.0
	add_child(_toast)


func _refresh() -> void:
	if _c == null:
		return
	_coins_label.text = "COINS %d" % int(_c.call("coins"))
	_stars_label.text = "STARS %d / %d" % [int(_c.call("total_stars")), int(_c.call("stage_ids").size()) * 3]
	if _name_edit != null and _name_edit.text.strip_edges() != String(_c.call("profile_name")):
		_name_edit.text = String(_c.call("profile_name"))
	if _offline_label != null:
		_offline_label.visible = bool(_c.get("offline"))
	_hero_label.text = "HERO: %s" % String(CHAR_LABELS.get(String(_c.call("hero")), "on9 man"))
	var ids: Array = _c.call("stage_ids")
	for id in ids:
		var sid := String(id)
		var btn: Button = _stage_buttons.get(sid)
		if btn == null:
			continue
		var st: Dictionary = Dictionary(_c.call("stage", sid))
		var stars: int = int(_c.call("stage_stars", sid))
		var can: bool = bool(_c.call("can_play", sid))
		var stl := btn.get_node_or_null("Stars") as Label
		if stl != null:
			stl.text = "★".repeat(stars) + "☆".repeat(3 - stars)
		var lock := btn.get_node_or_null("Lock") as Label
		if lock != null:
			var unlock: Dictionary = Dictionary(st.get("unlock", {}))
			if can:
				lock.text = "CLEAR" if stars > 0 else "OPEN"
			else:
				var msg := "LOCKED"
				if int(unlock.get("stars", 0)) > 0:
					msg = "NEED %d ★" % int(unlock.get("stars", 0))
				lock.text = msg
		btn.modulate = Color(1, 1, 1, 1) if can else Color(0.55, 0.58, 0.66, 1)
		if sid == _selected:
			btn.add_theme_stylebox_override("normal", UiStyle.make_box(Color(0.24, 0.36, 0.62), 18, 6, 5))
		elif _selected != "":
			btn.add_theme_stylebox_override("normal", UiStyle.make_box(Color(0.20, 0.30, 0.52), 18, 5, 5))
	_refresh_detail()


func _refresh_detail() -> void:
	if _detail_name == null:
		return
	var sid := _selected
	if sid == "":
		return
	var st: Dictionary = Dictionary(_c.call("stage", sid))
	var obj: Dictionary = Dictionary(st.get("objective", {}))
	var ids: Array = _c.call("stage_ids")
	var idx: int = maxi(0, ids.find(sid))
	_detail_name.text = "%s  %s" % [String(STAGE_SAVE_ORDER.get(sid, sid)), String(st.get("name", sid))]
	_detail_desc.text = String(st.get("desc", ""))
	var stars: int = int(_c.call("stage_stars", sid))
	var stars_cfg: Dictionary = Dictionary(st.get("stars", {}))
	_detail_stars.text = "%s   2★ < %ss   3★ < %ss   LIMIT %ds" % [
		"★".repeat(stars) + "☆".repeat(3 - stars), str(stars_cfg.get("two", 0)), str(stars_cfg.get("three", 0)),
		int(obj.get("time", 0)),
	]
	var rew: Dictionary = Dictionary(st.get("reward", {}))
	_detail_reward.text = "FIRST %d coins  |  REPEAT %d coins  |  +%d per extra ★" % [
		int(rew.get("first", 0)), int(rew.get("repeat", 0)), int(rew.get("star_bonus", 0)),
	]
	var can: bool = bool(_c.call("can_play", sid))
	_start_btn.disabled = not can
	_start_btn.modulate = Color(1, 1, 1, 1) if can else Color(0.55, 0.58, 0.66, 1)
	_start_btn.text = "START STAGE" if can else "LOCKED"


func _select(sid: String) -> void:
	_selected = sid
	_refresh()


func _on_stage_pressed(sid: String) -> void:
	_select(sid)


func _show_toast(text: String) -> void:
	if _toast == null:
		return
	_toast.text = text
	_toast.modulate.a = 1.0
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(1.6)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.4)


func _on_hero_step(step: int) -> void:
	var cur: String = String(_c.call("hero"))
	var i: int = maxi(0, CHAR_ORDER.find(cur))
	var nxt: String = CHAR_ORDER[(i + step + CHAR_ORDER.size()) % CHAR_ORDER.size()]
	_c.call("set_hero", nxt)
	_refresh()


func _on_start_pressed() -> void:
	if _selected == "" or not bool(_c.call("can_play", _selected)):
		return
	var ok: bool = bool(_c.call("begin_stage", _selected))
	if not ok:
		_show_toast("Stage is locked")
		return
	LoadingScreenScript.load_scene(get_tree(), "res://scenes/main.tscn")


func _on_tree_pressed() -> void:
	LoadingScreenScript.load_scene(get_tree(), "res://scenes/ui/upgrade_tree.tscn")


func _on_shop_pressed() -> void:
	LoadingScreenScript.load_scene(get_tree(), "res://scenes/ui/campaign_shop.tscn")


func _on_back_pressed() -> void:
	LoadingScreenScript.load_scene(get_tree(), "res://scenes/ui/title_screen.tscn")


func _on_name_submitted(_text: String = "") -> void:
	if _name_edit == null:
		return
	_c.call("set_profile_name", _name_edit.text)
	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		_on_back_pressed()
		get_viewport().set_input_as_handled()
