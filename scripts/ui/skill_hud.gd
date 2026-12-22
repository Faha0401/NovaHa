extends CanvasLayer
##
## Bottom-right skill panel for the active character: two rounded square slots
## side by side, Q (special) on the left and R (ultimate) on the right.
##
##  - pure cooldown skill : icon greys out, centre shows the remaining seconds
##  - duration + cooldown : while active a light inner stroke + remaining
##                          duration countdown; the cooldown counter starts when
##                          the duration ends
##  - disabled (e.g. Kaho with no robot, Fulk's slam in the air) : greyed out
##  - John Ma energy mode (update_energy(enabled=true)) : a slim energy bar
##    sits above the slots with "x / 100" text, the slots show their Q/R energy
##    cost (e.g. 50 / 100) while ready and dim when the energy does not cover
##    the cost; if a character ALSO has a cooldown (Fulk, v1.5) the slot still
##    shows the cooldown countdown while it is running
##

const SettingsStore := preload("res://scripts/ui/settings_store.gd")
const UiStyle := preload("res://scripts/ui/ui_style.gd")

const SLOT_SIZE := 112.0
const SLOT_GAP := 14.0
const MARGIN := 24.0
const ICON_DIR := "res://assets/ui/skills/"
# Energy bar block reserved above the two slots (hidden unless energy mode).
const ENERGY_H := 26.0
const ENERGY_GAP := 8.0
const ENERGY_BLOCK := ENERGY_H + ENERGY_GAP
const ENERGY_INSET := 2.0
# Thin red charge bar reserved above the energy bar (Dustin's tank cannon).
const CHARGE_H := 10.0
const CHARGE_GAP := 4.0
const CHARGE_BLOCK := CHARGE_H + CHARGE_GAP


class SkillSlot extends Control:
	var texture: Texture2D = null
	var letter: String = "Q"
	var accent: Color = Color(0.72, 0.84, 1.0)
	var cooldown: float = 0.0
	var cooldown_total: float = 0.0
	var duration: float = 0.0
	var duration_total: float = 0.0
	var enabled: bool = true
	## Energy mode (set through SkillHud.update_energy): the Q/R energy cost is
	## shown bottom-right while the slot is ready; a running cooldown still
	## draws its veil + countdown digits in the centre (Fulk, v1.5).
	var energy_mode: bool = false
	var cost_hint: String = ""
	var _bg: StyleBoxFlat
	var _veil: StyleBoxFlat
	var _stroke: StyleBoxFlat
	var _radius: int = 16

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_bg = StyleBoxFlat.new()
		_bg.bg_color = Color(0.07, 0.08, 0.11, 0.82)
		_bg.set_corner_radius_all(_radius)
		_bg.set_border_width_all(0)
		_veil = StyleBoxFlat.new()
		_veil.bg_color = Color(0.0, 0.0, 0.0, 0.52)
		_veil.set_corner_radius_all(_radius)
		_stroke = StyleBoxFlat.new()
		_stroke.bg_color = Color(0.0, 0.0, 0.0, 0.0)
		_stroke.set_corner_radius_all(_radius - 5)
		_stroke.border_color = Color(1.0, 0.96, 0.86, 0.95)
		_stroke.set_border_width_all(3)

	func set_state(cd: float, cd_total: float, dur: float, dur_total: float, en: bool) -> void:
		cooldown = cd
		cooldown_total = cd_total
		duration = dur
		duration_total = dur_total
		enabled = en
		queue_redraw()

	## Energy mode toggle + cost text (e.g. "50"). Only redraws on change.
	func set_energy_mode(enabled_flag: bool, cost: String = "") -> void:
		if energy_mode == enabled_flag and cost_hint == cost:
			return
		energy_mode = enabled_flag
		cost_hint = cost
		queue_redraw()

	## True while the large "seconds remaining" digits are drawn (also in energy
	## mode: Fulk's Q/R keep real cooldowns next to his energy pool, so the
	## cooldown countdown is always shown while it runs).
	func shows_cooldown_digits() -> bool:
		return cooldown > 0.0

	func _draw() -> void:
		var s: float = size.x
		draw_style_box(_bg, Rect2(0.0, 0.0, s, s))
		# icon
		if texture != null:
			var pad: float = 12.0
			var mod := Color(1.0, 1.0, 1.0, 1.0) if enabled else Color(0.55, 0.55, 0.58, 0.7)
			if cooldown > 0.0:
				mod = Color(0.6, 0.6, 0.62, 0.8)
			draw_texture_rect(texture, Rect2(pad, pad, s - pad * 2.0, s - pad * 2.0), false, mod)
		else:
			var font_fb: Font = get_theme_default_font()
			draw_string(
				font_fb,
				Vector2(0.0, s * 0.62),
				letter,
				HORIZONTAL_ALIGNMENT_CENTER,
				s,
				44,
				Color(accent, 0.9 if enabled else 0.4),
			)
		if not enabled:
			draw_style_box(_veil, Rect2(0.0, 0.0, s, s))
		if cooldown > 0.0:
			draw_style_box(_veil, Rect2(0.0, 0.0, s, s))
			var font_i: Font = get_theme_default_font()
			var text: String = "%d" % int(ceil(cooldown))
			draw_string(
				font_i,
				Vector2(0.0, s * 0.62),
				text,
				HORIZONTAL_ALIGNMENT_CENTER,
				s,
				40,
				Color(1.0, 1.0, 1.0, 0.96),
			)
		if duration > 0.0:
			draw_style_box(_stroke, Rect2(6.0, 6.0, s - 12.0, s - 12.0))
			var font_d: Font = get_theme_default_font()
			var dtext: String = "%d" % int(ceil(duration))
			draw_string(
				font_d,
				Vector2(0.0, s * 0.86),
				dtext,
				HORIZONTAL_ALIGNMENT_CENTER,
				s,
				22,
				Color(1.0, 0.96, 0.82, 0.95),
			)
		# key letter
		var font_k: Font = get_theme_default_font()
		draw_string(
			font_k,
			Vector2(10.0, 21.0),
			letter,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			16,
			Color(1.0, 1.0, 1.0, 0.82),
		)
		# energy cost hint (energy mode only, e.g. 50 / 100): hidden while the
		# slot is cooling down or showing its active duration countdown
		if cost_hint != "" and cooldown <= 0.0 and duration <= 0.0:
			var font_c: Font = get_theme_default_font()
			var cost_pos := Vector2(0.0, s - 9.0)
			draw_string_outline(
				font_c,
				cost_pos,
				cost_hint,
				HORIZONTAL_ALIGNMENT_RIGHT,
				s - 10.0,
				20,
				4,
				Color(0.06, 0.07, 0.11, 0.92),
			)
			draw_string(
				font_c,
				cost_pos,
				cost_hint,
				HORIZONTAL_ALIGNMENT_RIGHT,
				s - 10.0,
				20,
				Color(1.0, 0.86, 0.32, 0.96),
			)


var _root: Control
var _q: SkillSlot
var _r: SkillSlot
var _current: String = "cyt"
# Energy mode (John Ma): state fed by update_energy() + the bar widgets.
var _energy_enabled: bool = false
var _energy_value: float = 0.0
var _energy_max: float = 100.0
var _q_cost: float = 0.0
var _r_cost: float = 0.0
var _r_cost_extra: float = -1.0
var _energy_root: Control
var _energy_fill: Panel
var _energy_fill_style: StyleBoxFlat
var _energy_lbl: Label
var _energy_fill_shown: float = -1.0
var _energy_text_shown: String = ""
var _energy_color_shown: Color = Color(0.0, 0.0, 0.0, 0.0)
# Tank cannon charge bar (red): state fed by update_charge().
var _charge_enabled: bool = false
var _charge_ratio: float = 0.0
var _charge_root: Control
var _charge_fill: Panel
var _charge_fill_style: StyleBoxFlat
var _charge_fill_shown: float = -1.0
var _charge_color_shown: Color = Color(0.0, 0.0, 0.0, 0.0)


func _ready() -> void:
	layer = 11
	_root = Control.new()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_root.anchor_left = 1.0
	_root.anchor_top = 1.0
	_root.anchor_right = 1.0
	_root.anchor_bottom = 1.0
	var total_w: float = SLOT_SIZE * 2.0 + SLOT_GAP
	_root.offset_left = -total_w - MARGIN
	_root.offset_right = -MARGIN
	# Always reserve the energy-bar + charge-bar block above the slots so the
	# HUD does not jump when a John Ma player toggles energy mode on/off or
	# when Dustin enters his tank.
	_root.offset_top = -(SLOT_SIZE + ENERGY_BLOCK + CHARGE_BLOCK) - MARGIN
	_root.offset_bottom = -MARGIN
	_build_charge_ui(total_w)
	_build_energy_ui(total_w)
	_energy_root.position = Vector2(0.0, CHARGE_BLOCK)
	_q = SkillSlot.new()
	_q.letter = _key_text("special")
	_q.position = Vector2(0.0, CHARGE_BLOCK + ENERGY_BLOCK)
	_q.size = Vector2(SLOT_SIZE, SLOT_SIZE)
	_root.add_child(_q)
	_r = SkillSlot.new()
	_r.letter = _key_text("ultimate")
	_r.position = Vector2(SLOT_SIZE + SLOT_GAP, CHARGE_BLOCK + ENERGY_BLOCK)
	_r.size = Vector2(SLOT_SIZE, SLOT_SIZE)
	_root.add_child(_r)
	set_current(_current)


## Builds the slim energy bar (hidden until update_energy(true, ...) is called):
## dark rounded track, filled amber bar, centred "x / 100" read-out.
func _build_energy_ui(total_w: float) -> void:
	_energy_root = Control.new()
	_energy_root.name = "EnergyBar"
	_energy_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_energy_root.position = Vector2.ZERO
	_energy_root.size = Vector2(total_w, ENERGY_H)
	_energy_root.visible = false
	_root.add_child(_energy_root)

	var bg := Panel.new()
	bg.name = "Bg"
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.position = Vector2.ZERO
	bg.size = Vector2(total_w, ENERGY_H)
	var bg_style := StyleBoxFlat.new()
	bg_style.bg_color = Color(0.07, 0.08, 0.11, 0.86)
	bg_style.set_corner_radius_all(8)
	bg_style.set_border_width_all(2)
	bg_style.border_color = Color(1.0, 1.0, 1.0, 0.22)
	bg.add_theme_stylebox_override("panel", bg_style)
	_energy_root.add_child(bg)

	_energy_fill = Panel.new()
	_energy_fill.name = "Fill"
	_energy_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_energy_fill_style = StyleBoxFlat.new()
	_energy_fill_style.bg_color = Color(0.95, 0.68, 0.18, 1.0)
	_energy_fill_style.set_corner_radius_all(6)
	_energy_fill.add_theme_stylebox_override("panel", _energy_fill_style)
	_energy_fill.position = Vector2(ENERGY_INSET, ENERGY_INSET)
	_energy_fill.size = Vector2(0.0, ENERGY_H - ENERGY_INSET * 2.0)
	_energy_fill.visible = false
	_energy_root.add_child(_energy_fill)

	_energy_lbl = Label.new()
	_energy_lbl.name = "EnergyText"
	_energy_lbl.text = ""
	_energy_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_energy_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_energy_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_energy_lbl.position = Vector2.ZERO
	_energy_lbl.size = Vector2(total_w, ENERGY_H)
	UiStyle.style_label(_energy_lbl, 15, Color.WHITE, 4)
	_energy_root.add_child(_energy_lbl)


## Builds the slim red charge bar (hidden until update_charge(true, ...) is
## called): dark rounded track + red fill that fills while the tank cannon is
## being charged.
func _build_charge_ui(total_w: float) -> void:
	_charge_root = Control.new()
	_charge_root.name = "ChargeBar"
	_charge_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_charge_root.position = Vector2.ZERO
	_charge_root.size = Vector2(total_w, CHARGE_H)
	_charge_root.visible = false
	_root.add_child(_charge_root)

	var bg := Panel.new()
	bg.name = "Bg"
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.position = Vector2.ZERO
	bg.size = Vector2(total_w, CHARGE_H)
	var bg_style := StyleBoxFlat.new()
	bg_style.bg_color = Color(0.07, 0.08, 0.11, 0.86)
	bg_style.set_corner_radius_all(5)
	bg_style.set_border_width_all(1)
	bg_style.border_color = Color(1.0, 1.0, 1.0, 0.18)
	bg.add_theme_stylebox_override("panel", bg_style)
	_charge_root.add_child(bg)

	_charge_fill = Panel.new()
	_charge_fill.name = "Fill"
	_charge_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_charge_fill_style = StyleBoxFlat.new()
	_charge_fill_style.bg_color = Color(0.93, 0.22, 0.18, 1.0)
	_charge_fill_style.set_corner_radius_all(4)
	_charge_fill.add_theme_stylebox_override("panel", _charge_fill_style)
	_charge_fill.position = Vector2(ENERGY_INSET, ENERGY_INSET)
	_charge_fill.size = Vector2(0.0, CHARGE_H - ENERGY_INSET * 2.0)
	_charge_fill.visible = false
	_charge_root.add_child(_charge_fill)


## Tank cannon charge (Dustin's R): `ratio` 0..1 is the hold-charge progress.
## The fill is red while charging and flashes orange-red at full charge; the
## bar disappears when not in the tank.
func update_charge(enabled: bool, ratio: float) -> void:
	_charge_enabled = enabled
	_charge_ratio = clampf(ratio, 0.0, 1.0)
	if _charge_root == null:
		return
	_charge_root.visible = enabled
	if not enabled:
		if _charge_fill_shown != 0.0:
			_charge_fill_shown = 0.0
			_charge_fill.visible = false
		return
	var inner_w: float = _charge_root.size.x - ENERGY_INSET * 2.0
	var fill_w: float = roundf(inner_w * _charge_ratio)
	if fill_w != _charge_fill_shown:
		_charge_fill_shown = fill_w
		_charge_fill.size = Vector2(fill_w, CHARGE_H - ENERGY_INSET * 2.0)
		_charge_fill.visible = fill_w > 0.5
	var col := Color(0.93, 0.22, 0.18, 1.0)
	if _charge_ratio >= 0.999:
		col = Color(1.0, 0.42, 0.22, 1.0)
	if col != _charge_color_shown:
		_charge_color_shown = col
		_charge_fill_style.bg_color = col
		_charge_fill.queue_redraw()


## John Ma energy mode. Called every frame by player_controller (via
## has_method) while the active character uses an energy resource:
##   enabled=true  -> the slim energy bar appears above the Q/R slots showing
##                    "value / max_value", Q/R show their energy cost
##                    (q_cost / r_cost, e.g. 50 / 100) instead of cooldown
##                    countdown digits; the bar turns red when the energy does
##                    not even cover a special; the caller must pass
##                    q_enabled/r_enabled=false to update_slots() for slots the
##                    energy cannot afford (they render dimmed).
##   enabled=false -> the bar is hidden and the slots draw their normal
##                    cooldown display again (every other character).
func update_energy(enabled: bool, value: float, max_value: float, q_cost: float, r_cost: float, r_cost_extra: float = -1.0) -> void:
	_energy_enabled = enabled
	var mx: float = maxf(max_value, 1.0)
	_energy_value = clampf(value, 0.0, mx)
	_energy_max = mx
	_q_cost = maxf(q_cost, 0.0)
	_r_cost = maxf(r_cost, 0.0)
	_r_cost_extra = maxf(r_cost_extra, -1.0)
	if _energy_root == null or _q == null or _r == null:
		return
	_energy_root.visible = enabled
	# A zero cost means "no cost hint" (e.g. Dustin's tank HP reuses this bar).
	var q_hint: String = _format_cost(_q_cost) if enabled and _q_cost > 0.0 else ""
	var r_hint: String = ""
	if enabled and _r_cost > 0.0:
		r_hint = _format_cost(_r_cost)
		# v1.5.2: Fulk's R shows "30/15" outside the ult (30 to enter, 15 per
		# in-ult slam) and just "15" while the ult is active.
		if _r_cost_extra > 0.0:
			r_hint += "/" + _format_cost(_r_cost_extra)
	_q.set_energy_mode(enabled, q_hint)
	_r.set_energy_mode(enabled, r_hint)
	if not enabled:
		return
	var frac: float = clampf(_energy_value / _energy_max, 0.0, 1.0)
	var inner_w: float = _energy_root.size.x - ENERGY_INSET * 2.0
	var fill_w: float = roundf(inner_w * frac)
	if fill_w != _energy_fill_shown:
		_energy_fill_shown = fill_w
		_energy_fill.size = Vector2(fill_w, ENERGY_H - ENERGY_INSET * 2.0)
		_energy_fill.visible = fill_w > 0.5
	# amber while charging, gold when full, red when a special is unaffordable
	var col := Color(0.95, 0.68, 0.18, 1.0)
	if _energy_value >= _energy_max - 0.01:
		col = Color(1.0, 0.86, 0.32, 1.0)
	elif _energy_value < _q_cost:
		col = Color(0.90, 0.32, 0.28, 1.0)
	if col != _energy_color_shown:
		_energy_color_shown = col
		_energy_fill_style.bg_color = col
		_energy_fill.queue_redraw()
	var txt: String = "%d / %d" % [int(round(_energy_value)), int(round(_energy_max))]
	if txt != _energy_text_shown:
		_energy_text_shown = txt
		_energy_lbl.text = txt


func _format_cost(cost: float) -> String:
	return "%d" % int(round(cost))


## Keycap digit follows the player's bindings (Settings > CONTROLS), so a
## rebound special / ultimate key is reflected on the HUD (default Q / R).
func _key_text(action: String) -> String:
	SettingsStore.ensure_loaded()
	return SettingsStore.get_keycap_text(action)


func _refresh_key_letters() -> void:
	if _q == null or _r == null:
		return
	var q_key := _key_text("special")
	if _q.letter != q_key:
		_q.letter = q_key
		_q.queue_redraw()
	var r_key := _key_text("ultimate")
	if _r.letter != r_key:
		_r.letter = r_key
		_r.queue_redraw()


func set_current(id: String) -> void:
	_current = id
	if _q == null or _r == null:
		return
	_q.texture = _load_icon(id + "_q")
	_r.texture = _load_icon(id + "_r")
	_refresh_key_letters()
	_q.queue_redraw()
	_r.queue_redraw()


func _load_icon(file: String) -> Texture2D:
	var path: String = ICON_DIR + file + ".png"
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	return null


func update_slots(
	q_cd: float, q_cd_total: float, q_dur: float, q_dur_total: float, q_enabled: bool,
	r_cd: float, r_cd_total: float, r_dur: float, r_dur_total: float, r_enabled: bool
) -> void:
	_refresh_key_letters()
	_q.set_state(q_cd, q_cd_total, q_dur, q_dur_total, q_enabled)
	_r.set_state(r_cd, r_cd_total, r_dur, r_dur_total, r_enabled)
