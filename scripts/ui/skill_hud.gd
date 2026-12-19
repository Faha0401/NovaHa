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
##

const SettingsStore := preload("res://scripts/ui/settings_store.gd")

const SLOT_SIZE := 112.0
const SLOT_GAP := 14.0
const MARGIN := 24.0
const ICON_DIR := "res://assets/ui/skills/"


class SkillSlot extends Control:
	var texture: Texture2D = null
	var letter: String = "Q"
	var accent: Color = Color(0.72, 0.84, 1.0)
	var cooldown: float = 0.0
	var cooldown_total: float = 0.0
	var duration: float = 0.0
	var duration_total: float = 0.0
	var enabled: bool = true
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


var _root: Control
var _q: SkillSlot
var _r: SkillSlot
var _current: String = "cyt"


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
	_root.offset_top = -SLOT_SIZE - MARGIN
	_root.offset_bottom = -MARGIN
	_q = SkillSlot.new()
	_q.letter = _key_text("special")
	_q.position = Vector2(0.0, 0.0)
	_q.size = Vector2(SLOT_SIZE, SLOT_SIZE)
	_root.add_child(_q)
	_r = SkillSlot.new()
	_r.letter = _key_text("ultimate")
	_r.position = Vector2(SLOT_SIZE + SLOT_GAP, 0.0)
	_r.size = Vector2(SLOT_SIZE, SLOT_SIZE)
	_root.add_child(_r)
	set_current(_current)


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
