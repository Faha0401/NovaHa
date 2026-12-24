## Campaign stage HUD (v2.0 solo): stage name, objective + timer bar,
## player HP bar, F/G solo-ability slots and the end-of-stage overlay.
## Created by the StageRunner (scripts/campaign/stage_runner.gd) and removed
## when the stage ends / the scene changes.
extends CanvasLayer

const UiStyle := preload("res://scripts/ui/ui_style.gd")

signal retry_pressed
signal map_pressed
signal tree_pressed

const HP_W := 420.0
const HP_H := 34.0
const HP_PAD := 4.0
const SLOT := 92.0
const SLOT_GAP := 10.0
const SLOT_MARGIN_R := 24.0
const SLOT_MARGIN_B := 24.0
const BAR_W := 560.0
const BAR_H := 22.0

var _stage: Dictionary = {}
var _root: Control = null
var _stage_lbl: Label = null
var _objective_lbl: Label = null
var _timer_bg: Panel = null
var _timer_fill: Panel = null
var _timer_fill_style: StyleBoxFlat = null
var _timer_lbl: Label = null
var _hp_bar: Control = null
var _hp_fill: ColorRect = null
var _hp_lbl: Label = null
var _f_slot: Panel = null
var _g_slot: Panel = null
var _f_cd_lbl: Label = null
var _g_cd_lbl: Label = null
var _f_owned: bool = false
var _g_owned: bool = false
var _flash_lbl: Label = null
var _flash_tween: Tween = null
var _overlay: Control = null
var _ov_title: Label = null
var _ov_stars: Label = null
var _ov_coins: Label = null
var _ov_reason: Label = null
var _btn_retry: Button = null
var _btn_tree: Button = null
var _btn_map: Button = null
var _result_shown: bool = false


func setup(stage: Dictionary, stage_id: String = "") -> void:
	_stage = stage
	layer = 13
	_build_ui(stage_id)


func _full_rect(c: Control) -> void:
	c.anchor_left = 0.0
	c.anchor_top = 0.0
	c.anchor_right = 1.0
	c.anchor_bottom = 1.0
	c.offset_left = 0.0
	c.offset_top = 0.0
	c.offset_right = 0.0
	c.offset_bottom = 0.0


func _make_panel(bg: Color, radius: int, border: int, border_color: Color) -> Panel:
	var p := Panel.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border_color
	sb.set_border_width_all(border)
	sb.set_corner_radius_all(radius)
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


func _build_ui(stage_id: String) -> void:
	_root = Control.new()
	_root.name = "CampaignHudRoot"
	_full_rect(_root)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	# Top-left: stage name.
	var num := ""
	var ids: Array = []
	var camp := get_node_or_null("/root/Campaign")
	if camp != null:
		ids = camp.call("stage_ids")
	var idx := 1
	for s in ids:
		if String(s) == stage_id:
			num = "1-%d" % idx
			break
		idx += 1
	_stage_lbl = Label.new()
	_stage_lbl.name = "StageName"
	_stage_lbl.position = Vector2(24.0, 22.0)
	_stage_lbl.size = Vector2(330.0, 28.0)
	_stage_lbl.clip_text = true
	_stage_lbl.text = ("STAGE %s  -  %s" % [num, str(_stage.get("name", ""))]).to_upper()
	UiStyle.style_label(_stage_lbl, 17, Color(1.0, 0.96, 0.84), 8)
	_root.add_child(_stage_lbl)

	# Top-center: objective + timer bar.
	var top := VBoxContainer.new()
	top.name = "TopCenter"
	top.anchor_left = 0.5
	top.anchor_right = 0.5
	top.offset_left = -BAR_W * 0.5
	top.offset_right = BAR_W * 0.5
	top.offset_top = 18.0
	top.offset_bottom = 130.0
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_theme_constant_override("separation", 8)
	_root.add_child(top)

	_objective_lbl = Label.new()
	_objective_lbl.name = "Objective"
	_objective_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_objective_lbl.text = ""
	UiStyle.style_label(_objective_lbl, 30, Color(1.0, 0.92, 0.55), 12)
	top.add_child(_objective_lbl)

	_timer_bg = Panel.new()
	_timer_bg.name = "TimerBar"
	_timer_bg.custom_minimum_size = Vector2(BAR_W, BAR_H + 12.0)
	_timer_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tbg := StyleBoxFlat.new()
	tbg.bg_color = Color(0.06, 0.08, 0.12, 0.85)
	tbg.border_color = Color(0.05, 0.06, 0.09, 1.0)
	tbg.set_border_width_all(4)
	tbg.set_corner_radius_all(10)
	_timer_bg.add_theme_stylebox_override("panel", tbg)
	top.add_child(_timer_bg)

	_timer_fill = Panel.new()
	_timer_fill.name = "Fill"
	_timer_fill.position = Vector2(6.0, 6.0)
	_timer_fill.size = Vector2(BAR_W - 12.0, BAR_H)
	_timer_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_timer_fill_style = StyleBoxFlat.new()
	_timer_fill_style.bg_color = Color(0.36, 0.82, 0.40)
	_timer_fill_style.set_corner_radius_all(6)
	_timer_fill.add_theme_stylebox_override("panel", _timer_fill_style)
	_timer_bg.add_child(_timer_fill)

	_timer_lbl = Label.new()
	_timer_lbl.name = "Time"
	_timer_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_timer_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_timer_lbl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_timer_lbl.text = "60"
	UiStyle.style_label(_timer_lbl, 22, Color.WHITE, 9)
	_timer_bg.add_child(_timer_lbl)

	# Bottom-center: player HP bar.
	_hp_bar = Control.new()
	_hp_bar.name = "HpBar"
	_hp_bar.anchor_left = 0.5
	_hp_bar.anchor_right = 0.5
	_hp_bar.anchor_top = 1.0
	_hp_bar.anchor_bottom = 1.0
	_hp_bar.offset_left = -HP_W * 0.5
	_hp_bar.offset_right = HP_W * 0.5
	_hp_bar.offset_top = -88.0
	_hp_bar.offset_bottom = -88.0 + HP_H
	_hp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_hp_bar)

	var hp_bg := Panel.new()
	_full_rect(hp_bg)
	hp_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var hp_style := StyleBoxFlat.new()
	hp_style.bg_color = Color(0.06, 0.08, 0.12, 0.82)
	hp_style.border_color = Color(0.05, 0.06, 0.09, 1.0)
	hp_style.set_border_width_all(4)
	hp_style.set_corner_radius_all(10)
	hp_bg.add_theme_stylebox_override("panel", hp_style)
	_hp_bar.add_child(hp_bg)

	_hp_fill = ColorRect.new()
	_hp_fill.name = "Fill"
	_hp_fill.position = Vector2(HP_PAD, HP_PAD)
	_hp_fill.size = Vector2(HP_W - HP_PAD * 2.0, HP_H - HP_PAD * 2.0)
	_hp_fill.color = Color(0.28, 0.82, 0.36)
	_hp_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_bar.add_child(_hp_fill)

	_hp_lbl = Label.new()
	_hp_lbl.name = "HpText"
	_full_rect(_hp_lbl)
	_hp_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hp_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hp_lbl.text = "100 / 100"
	UiStyle.style_label(_hp_lbl, 22, Color.WHITE, 9)
	_hp_bar.add_child(_hp_lbl)

	# Bottom-right: F / G solo ability slots to the LEFT of the Q/R slots.
	# skill_hud places margin 24 / gap 14 / width 112 by the right edge:
	#   Q left edge = 24 + 112 + 14 + 112 = 262 from the right. G sits at
	#   right inset 262 + 14 = 276 (92 wide), F at inset 276 + 92 + 10 = 378.
	_f_slot = _make_slot("F", 276.0 + SLOT + SLOT_GAP)
	_g_slot = _make_slot("G", 276.0)
	_f_cd_lbl = _slot_cd_label(_f_slot)
	_g_cd_lbl = _slot_cd_label(_g_slot)
	_f_slot.visible = false
	_g_slot.visible = false

	# Second wind flash.
	_flash_lbl = Label.new()
	_flash_lbl.name = "SecondWind"
	_flash_lbl.anchor_left = 0.5
	_flash_lbl.anchor_right = 0.5
	_flash_lbl.anchor_top = 0.5
	_flash_lbl.anchor_bottom = 0.5
	_flash_lbl.offset_left = -320.0
	_flash_lbl.offset_right = 320.0
	_flash_lbl.offset_top = -150.0
	_flash_lbl.offset_bottom = -90.0
	_flash_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_flash_lbl.text = "SECOND WIND"
	UiStyle.style_label(_flash_lbl, 54, Color(0.55, 0.95, 1.0), 14)
	_flash_lbl.modulate.a = 0.0
	_root.add_child(_flash_lbl)


func _make_slot(letter: String, right_inset: float) -> Panel:
	var slot := Panel.new()
	slot.name = "Slot" + letter
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.anchor_left = 1.0
	slot.anchor_right = 1.0
	slot.anchor_top = 1.0
	slot.anchor_bottom = 1.0
	slot.offset_right = -right_inset
	slot.offset_left = -(right_inset + SLOT)
	slot.offset_top = -SLOT_MARGIN_B - SLOT
	slot.offset_bottom = -SLOT_MARGIN_B
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.10, 0.12, 0.17, 0.88)
	sb.border_color = Color(0.05, 0.06, 0.09, 1.0)
	sb.set_border_width_all(5)
	sb.set_corner_radius_all(16)
	slot.add_theme_stylebox_override("panel", sb)
	_root.add_child(slot)
	var lbl := Label.new()
	lbl.name = "Key"
	lbl.text = letter
	lbl.position = Vector2(12.0, 4.0)
	UiStyle.style_label(lbl, 22, Color(0.85, 0.88, 0.95), 8)
	slot.add_child(lbl)
	var icon := Label.new()
	icon.name = "Glyph"
	icon.text = "BOMB" if letter == "F" else "AEGIS"
	icon.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	icon.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	icon.position = Vector2(0.0, 26.0)
	icon.size = Vector2(SLOT, 40.0)
	UiStyle.style_label(icon, 15 if letter == "G" else 18, Color(1.0, 0.88, 0.55), 6)
	slot.add_child(icon)
	return slot


func _slot_cd_label(slot: Control) -> Label:
	var cd := Label.new()
	cd.name = "Cooldown"
	cd.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cd.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cd.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cd.text = ""
	UiStyle.style_label(cd, 34, Color(1.0, 0.62, 0.32), 10)
	slot.add_child(cd)
	return cd


## Per-frame refresh from the runner.
func update_state(time_left: float, time_limit: float, objective_text: String, hp: float, max_hp: float,
		f_owned: bool, f_cd: float, g_owned: bool, g_cd: float) -> void:
	_objective_lbl.text = objective_text
	_timer_lbl.text = "%d" % int(ceil(maxf(0.0, time_left)))
	var frac: float = clampf(time_left / maxf(0.01, time_limit), 0.0, 1.0)
	_timer_fill.size.x = (BAR_W - 12.0) * frac
	if frac > 0.5:
		_timer_fill_style.bg_color = Color(0.36, 0.82, 0.40)
	elif frac > 0.25:
		_timer_fill_style.bg_color = Color(0.95, 0.76, 0.25)
	else:
		_timer_fill_style.bg_color = Color(0.92, 0.30, 0.28)
	var hfrac: float = clampf(hp / maxf(1.0, max_hp), 0.0, 1.0)
	_hp_fill.size.x = (HP_W - HP_PAD * 2.0) * hfrac
	_hp_lbl.text = "%d / %d" % [int(ceil(maxf(0.0, hp))), int(max_hp)]
	_hp_fill.color = Color(0.28, 0.82, 0.36) if hfrac > 0.35 else Color(0.92, 0.36, 0.30)
	if f_owned != _f_owned:
		_f_owned = f_owned
		_f_slot.visible = f_owned
	if g_owned != _g_owned:
		_g_owned = g_owned
		_g_slot.visible = g_owned
	if _f_owned:
		_f_cd_lbl.text = ("%d" % int(ceil(f_cd))) if f_cd > 0.05 else ""
	if _g_owned:
		_g_cd_lbl.text = ("%d" % int(ceil(g_cd))) if g_cd > 0.05 else ""


func flash_second_wind() -> void:
	if _flash_lbl == null:
		return
	if _flash_tween != null and _flash_tween.is_valid():
		_flash_tween.kill()
	_flash_lbl.modulate.a = 1.0
	_flash_tween = create_tween()
	_flash_tween.tween_interval(1.0)
	_flash_tween.tween_property(_flash_lbl, "modulate:a", 0.0, 0.8)


## End-of-stage overlay. `cleared` true → STAGE CLEAR + stars + coins;
## false → STAGE FAILED + reason + RETRY / UPGRADE TREE / MAP.
func show_result(cleared: bool, stars: int, res: Dictionary, reason: String = "") -> void:
	if _result_shown:
		return
	_result_shown = true
	_overlay = Control.new()
	_overlay.name = "EndOverlay"
	_full_rect(_overlay)
	add_child(_overlay)

	var dim := ColorRect.new()
	dim.color = Color(0.03, 0.04, 0.07, 0.84)
	_full_rect(dim)
	_overlay.add_child(dim)

	var panel := Panel.new()
	panel.name = "Panel"
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -340.0
	panel.offset_right = 340.0
	panel.offset_top = -250.0
	panel.offset_bottom = 250.0
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.09, 0.14, 0.96)
	sb.border_color = Color(0.18, 0.22, 0.32, 1.0)
	sb.set_border_width_all(5)
	sb.set_corner_radius_all(22)
	panel.add_theme_stylebox_override("panel", sb)
	_overlay.add_child(panel)

	var col := VBoxContainer.new()
	col.name = "Col"
	col.anchor_left = 0.0
	col.anchor_right = 1.0
	col.anchor_top = 0.0
	col.anchor_bottom = 1.0
	col.offset_left = 28.0
	col.offset_right = -28.0
	col.offset_top = 22.0
	col.offset_bottom = -22.0
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 12)
	panel.add_child(col)

	_ov_title = Label.new()
	_ov_title.name = "Title"
	_ov_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ov_title.text = "STAGE CLEAR" if cleared else "STAGE FAILED"
	UiStyle.style_label(_ov_title, 64, Color(1.0, 0.88, 0.28) if cleared else Color(0.96, 0.45, 0.38), 16)
	col.add_child(_ov_title)

	_ov_stars = Label.new()
	_ov_stars.name = "Stars"
	_ov_stars.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ov_stars.text = ("\u2605".repeat(stars) + "\u2606".repeat(3 - stars)) if cleared else ""
	UiStyle.style_label(_ov_stars, 46, Color(1.0, 0.86, 0.30), 10)
	col.add_child(_ov_stars)

	_ov_coins = Label.new()
	_ov_coins.name = "Coins"
	_ov_coins.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if cleared:
		var earned: int = int(res.get("coins", 0))
		_ov_coins.text = "+%d COINS" % earned
	else:
		_ov_coins.text = ""
	UiStyle.style_label(_ov_coins, 32, Color(1.0, 0.88, 0.42), 10)
	col.add_child(_ov_coins)

	_ov_reason = Label.new()
	_ov_reason.name = "Reason"
	_ov_reason.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if cleared:
		_ov_reason.text = "TIME  %.1fs" % float(res.get("time", 0.0))
	elif reason == "time":
		_ov_reason.text = "OUT OF TIME"
	elif reason == "defeated":
		_ov_reason.text = "DEFEATED"
	else:
		_ov_reason.text = reason.to_upper()
	UiStyle.style_label(_ov_reason, 24, Color(0.82, 0.86, 0.95), 8)
	col.add_child(_ov_reason)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0.0, 8.0)
	col.add_child(spacer)

	var btns := HBoxContainer.new()
	btns.name = "Buttons"
	btns.alignment = BoxContainer.ALIGNMENT_CENTER
	btns.add_theme_constant_override("separation", 14)
	col.add_child(btns)

	_btn_retry = _make_button("RETRY", Color(0.22, 0.72, 0.36), 34)
	_btn_retry.pressed.connect(func() -> void: retry_pressed.emit())
	btns.add_child(_btn_retry)
	_btn_tree = _make_button("UPGRADE TREE", Color(0.95, 0.62, 0.16), 28)
	_btn_tree.pressed.connect(func() -> void: tree_pressed.emit())
	_btn_tree.visible = not cleared
	btns.add_child(_btn_tree)
	_btn_map = _make_button("MAP", Color(0.28, 0.50, 0.92), 34)
	_btn_map.pressed.connect(func() -> void: map_pressed.emit())
	btns.add_child(_btn_map)
	if cleared:
		_btn_tree.visible = false
	else:
		# Failure: UPGRADE TREE first, as locked in the plan.
		btns.move_child(_btn_tree, 0)
	if _btn_retry != null and DisplayServer.get_name() != "headless":
		_btn_retry.grab_focus()


func _make_button(text: String, color: Color, font_size: int) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(170.0, 60.0)
	b.focus_mode = Control.FOCUS_ALL
	UiStyle.style_button(b, color, font_size, 10)
	return b
