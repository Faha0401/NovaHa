extends Control
## Campaign cosmetics shop (v2.0.1).
##
## Grid of the six global skins from config/campaign.json. Buying spends
## campaign coins (never affects PvP balance) and equips the skin right away;
## clicking an owned tile toggles equip / unequip. The equipped skin only
## changes the local player's character tint (see Player._apply_skin_tint).

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")

const TILE_SIZE := Vector2(360, 210)
const GRID_X := 48.0
const GRID_Y := 128.0
const COL_STEP := 388.0
const ROW_STEP := 232.0

const COL_OWNED := Color(0.22, 0.42, 0.30)
const COL_EQUIPPED := Color(0.24, 0.46, 0.34)
const COL_BUYABLE := Color(0.20, 0.30, 0.52)
const COL_LOCKED := Color(0.17, 0.21, 0.31)

var _c: Node = null
var _coins_label: Label = null
var _tiles: Dictionary = {}
var _toast: Label = null
var _toast_tween: Tween = null

func _ready() -> void:
	_c = get_node_or_null("/root/Campaign")
	if _c == null:
		return
	GameCursorScript.ensure(get_tree())
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	_refresh()
	if _c.has_signal("coins_changed"):
		_c.connect("coins_changed", Callable(self, "_refresh"))

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.07, 0.09, 0.14)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var title := Label.new()
	title.position = Vector2(48, 16)
	title.text = "COSMETICS  -  SKINS"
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

	var sub := Label.new()
	sub.position = Vector2(48, 64)
	sub.text = "Global skins - tint every hero. Purely cosmetic: no stats, no PvP effect."
	UiStyle.style_label(sub, 16, Color(0.75, 0.80, 0.90), 5)
	add_child(sub)

	var skins: Array = _c.call("cosmetics")
	for i in range(skins.size()):
		var sk: Dictionary = skins[i]
		var sid := str(sk.get("id", ""))
		var col: int = i % 3
		var row: int = int(i / 3)
		var pos := Vector2(GRID_X + float(col) * COL_STEP, GRID_Y + float(row) * ROW_STEP)
		var tile := Button.new()
		tile.name = "Skin_" + sid
		tile.position = pos
		tile.size = TILE_SIZE
		tile.custom_minimum_size = TILE_SIZE
		tile.clip_contents = true
		UiStyle.style_button(tile, COL_BUYABLE, 22, 8)
		tile.pressed.connect(_on_tile_pressed.bind(sid))
		add_child(tile)
		_tiles[sid] = tile

		# colour swatch: light frame + tint block
		var frame := ColorRect.new()
		frame.position = Vector2(16, 18)
		frame.size = Vector2(66, 66)
		frame.color = Color(0.92, 0.93, 0.96)
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile.add_child(frame)
		var swatch := ColorRect.new()
		swatch.position = Vector2(21, 23)
		swatch.size = Vector2(56, 56)
		swatch.color = _skin_color(sk, 1.0)
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile.add_child(swatch)

		var nm := Label.new()
		nm.name = "Name"
		nm.position = Vector2(96, 16)
		nm.size = Vector2(250, 36)
		nm.clip_text = true
		nm.text = str(sk.get("name", sid)).to_upper()
		UiStyle.style_label(nm, 26, Color(1.0, 1.0, 1.0), 8)
		nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile.add_child(nm)

		var price := Label.new()
		price.name = "Price"
		price.position = Vector2(96, 58)
		price.size = Vector2(250, 30)
		price.clip_text = true
		UiStyle.style_label(price, 18, Color(1.0, 0.90, 0.55), 6)
		price.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile.add_child(price)

		var desc := Label.new()
		desc.position = Vector2(16, 106)
		desc.size = Vector2(328, 44)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc.text = "Global skin - tints every hero. No gameplay effect."
		UiStyle.style_label(desc, 13, Color(0.86, 0.90, 0.98), 4)
		desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile.add_child(desc)

		var action := Label.new()
		action.name = "Action"
		action.position = Vector2(16, 162)
		action.size = Vector2(328, 32)
		action.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		action.clip_text = true
		UiStyle.style_label(action, 18, Color(1.0, 0.94, 0.62), 6)
		action.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile.add_child(action)

	var back_btn := Button.new()
	back_btn.position = Vector2(48, 640)
	back_btn.size = Vector2(300, 56)
	UiStyle.style_button(back_btn, Color(0.55, 0.30, 0.30), 24, 9)
	back_btn.text = "BACK TO MAP"
	back_btn.pressed.connect(_on_back_pressed)
	add_child(back_btn)

	var hint := Label.new()
	hint.position = Vector2(380, 652)
	hint.size = Vector2(820, 32)
	hint.clip_text = true
	hint.text = "Click an owned skin to equip or remove it."
	UiStyle.style_label(hint, 16, Color(0.72, 0.78, 0.90), 5)
	add_child(hint)

	_toast = Label.new()
	_toast.position = Vector2(340, 596)
	_toast.size = Vector2(600, 32)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(_toast, 20, Color(1.0, 0.90, 0.5), 6)
	_toast.modulate.a = 0.0
	add_child(_toast)

func _skin_color(sk: Dictionary, mul: float) -> Color:
	var col: Variant = sk.get("color", [1, 1, 1])
	if col is Array and (col as Array).size() >= 3:
		return Color(float(col[0]) * mul, float(col[1]) * mul, float(col[2]) * mul, 1.0)
	return Color(1, 1, 1, 1)

func _refresh() -> void:
	if _c == null:
		return
	_coins_label.text = "COINS %d" % int(_c.call("coins"))
	var equipped := String(_c.call("equipped_skin"))
	for sk in _c.call("cosmetics"):
		if not (sk is Dictionary):
			continue
		var sid := str((sk as Dictionary).get("id", ""))
		var tile: Button = _tiles.get(sid)
		if tile == null:
			continue
		var owns: bool = bool(_c.call("owns_cosmetic", sid))
		var is_eq: bool = owns and equipped == sid
		var price := tile.get_node_or_null("Price") as Label
		var action := tile.get_node_or_null("Action") as Label
		var cost := int((sk as Dictionary).get("cost", 0))
		var can_buy: bool = not owns and int(_c.call("coins")) >= cost
		if price != null:
			if is_eq:
				price.text = "EQUIPPED"
				price.add_theme_color_override("font_color", Color(0.62, 1.0, 0.70))
			elif owns:
				price.text = "OWNED"
				price.add_theme_color_override("font_color", Color(0.75, 0.95, 0.80))
			else:
				price.text = "%d COINS" % cost
				price.add_theme_color_override("font_color", Color(1.0, 0.90, 0.55) if can_buy else Color(0.80, 0.55, 0.50))
		if action != null:
			if is_eq:
				action.text = "CLICK TO REMOVE"
			elif owns:
				action.text = "CLICK TO EQUIP"
			elif can_buy:
				action.text = "CLICK TO BUY & EQUIP"
			else:
				action.text = "NEED MORE COINS"
		var base: Color = COL_LOCKED
		var border: int = 5
		if is_eq:
			base = COL_EQUIPPED
			border = 6
		elif owns:
			base = COL_OWNED
		elif can_buy:
			base = COL_BUYABLE
		tile.add_theme_stylebox_override("normal", UiStyle.make_box(base, 18, border, 5))
		tile.modulate = Color(1, 1, 1, 1) if (owns or can_buy) else Color(0.70, 0.72, 0.78, 1)

func _on_tile_pressed(skin_id: String) -> void:
	if _c == null:
		return
	var sk: Dictionary = Dictionary(_c.call("cosmetic", skin_id))
	var label := str(sk.get("name", skin_id))
	if bool(_c.call("owns_cosmetic", skin_id)):
		if String(_c.call("equipped_skin")) == skin_id:
			_c.call("equip_skin", "")
			_show_toast("Removed %s" % label)
		else:
			_c.call("equip_skin", skin_id)
			_show_toast("Equipped %s" % label)
	else:
		var res: Dictionary = Dictionary(_c.call("buy_cosmetic", skin_id))
		if bool(res.get("ok", false)):
			_c.call("equip_skin", skin_id)
			_show_toast("Unlocked & equipped %s" % label)
		else:
			_show_toast("Not enough coins - need %d" % int(sk.get("cost", 0)))
	_refresh()

func _show_toast(text: String) -> void:
	if _toast == null:
		return
	_toast.text = text
	_toast.modulate.a = 1.0
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(1.2)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.4)

func _on_back_pressed() -> void:
	_save_now()
	LoadingScreenScript.load_scene(get_tree(), "res://scenes/ui/campaign_map.tscn")

func _save_now() -> void:
	if _c != null and _c.has_method("_schedule_save"):
		_c.call("_schedule_save")

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_on_back_pressed()
