extends CanvasLayer
##
## Banana Man's R ult feedback:
##  - a light-blue filter over the whole screen, ONLY while the 1.5 s
##    invisibility window is active (the ult window itself lasts longer);
##  - a small "R" countdown ring right above the R skill slot showing the
##    ult's recast cooldown: it counts down the wait (1.5 s invis + 1 s
##    recast cooldown) and turns gold with "READY" when R can be pressed
##    again inside the 10 s ult window.
## Plain ColorRect + a tiny custom-drawn Control (no shader / no BackBufferCopy),
## so it is cheap on Web as well.
##

const FILTER_RGB := Color(0.45, 0.72, 1.0)
const MAX_ALPHA := 0.16
const RING_SIZE := 78.0
## Gap between the ring and the top of the R skill slot when anchored above it.
const RING_GAP := 10.0

var _rect: ColorRect = null
var _intensity: float = 0.0
var _target: float = 0.0
var _ring: RecastRing = null
var _skill_hud: Node = null
var _r_control: Control = null


## Middle-of-screen R recast countdown ring (drawn with _draw, no textures).
class RecastRing extends Control:
	const P_SIZE := 78.0
	var remaining: float = 0.0
	var total: float = 2.5
	var is_ready: bool = false
	var _shown_remaining: float = -1.0
	var _shown_ready: bool = false

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size = Vector2(P_SIZE, P_SIZE)

	func set_state(rem: float, tot: float, p_ready: bool) -> void:
		if is_equal_approx(rem, _shown_remaining) and p_ready == _shown_ready and is_equal_approx(tot, total):
			return
		remaining = maxf(0.0, rem)
		total = maxf(0.01, tot)
		is_ready = p_ready
		_shown_remaining = rem
		_shown_ready = p_ready
		queue_redraw()

	func _draw() -> void:
		var c: Vector2 = size * 0.5
		var r: float = c.x - 5.0
		draw_circle(c, r + 3.0, Color(0.06, 0.07, 0.11, 0.80))
		draw_arc(c, r, 0.0, TAU, 44, Color(1.0, 1.0, 1.0, 0.18), 6.0, true)
		var frac: float = 0.0
		if is_ready:
			frac = 1.0
		elif total > 0.0:
			frac = clampf(1.0 - remaining / total, 0.0, 1.0)
		var fill_col := Color(1.0, 0.86, 0.32, 0.98) if is_ready else Color(1.0, 0.60, 0.22, 0.98)
		if frac > 0.001:
			draw_arc(c, r, -PI * 0.5, -PI * 0.5 + TAU * frac, 44, fill_col, 6.0, true)
		var font: Font = get_theme_default_font()
		if is_ready:
			draw_string(font, Vector2(0.0, c.y + 4.0), "R", HORIZONTAL_ALIGNMENT_CENTER, size.x, 32,
				Color(1.0, 0.86, 0.32, 1.0))
			draw_string(font, Vector2(0.0, c.y + 24.0), "READY", HORIZONTAL_ALIGNMENT_CENTER, size.x, 13,
				Color(1.0, 0.95, 0.80, 0.95))
		else:
			draw_string(font, Vector2(0.0, c.y - 3.0), "R", HORIZONTAL_ALIGNMENT_CENTER, size.x, 24,
				Color(1.0, 1.0, 1.0, 0.92))
			draw_string(font, Vector2(0.0, c.y + 22.0), "%.1f" % remaining, HORIZONTAL_ALIGNMENT_CENTER, size.x, 18,
				Color(1.0, 0.96, 0.86, 0.98))


func _ready() -> void:
	layer = 11
	_rect = ColorRect.new()
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rect.color = Color(FILTER_RGB.r, FILTER_RGB.g, FILTER_RGB.b, 0.0)
	_rect.visible = false
	add_child(_rect)
	_ring = RecastRing.new()
	_ring.name = "RecastRing"
	_ring.visible = false
	add_child(_ring)
	get_viewport().size_changed.connect(_layout_ring)
	_layout_ring()


## Anchor the countdown ring just above the R skill slot (called from
## player_controller._ready once the skill HUD exists).
func attach_hud(hud: Node) -> void:
	_skill_hud = hud
	_r_control = null
	if _skill_hud != null:
		var r_var: Variant = _skill_hud.get("_r")
		if r_var is Control:
			_r_control = r_var as Control
	_layout_ring()


func _layout_ring() -> void:
	if _ring == null:
		return
	var vp: Vector2 = get_viewport().get_visible_rect().size
	# Fallback when the HUD is missing: middle of the screen.
	var pos: Vector2 = Vector2(vp.x * 0.5 - RING_SIZE * 0.5, vp.y * 0.5 - RING_SIZE * 0.5)
	if _r_control != null and is_instance_valid(_r_control):
		var rect: Rect2 = _r_control.get_global_rect()
		if rect.size.x > 1.0:
			pos = Vector2(
				rect.position.x + rect.size.x * 0.5 - RING_SIZE * 0.5,
				rect.position.y - RING_SIZE - RING_GAP
			)
	_ring.position = pos


## Blue screen filter (only while the invisibility window is on).
func set_active(on: bool) -> void:
	_target = 1.0 if on else 0.0


func is_active() -> bool:
	return _target > 0.5


## Middle R recast timer. `active` = inside the ult window; `remaining` seconds
## until R can be recast again (invis left + recast cooldown left).
func set_recast(active: bool, remaining: float = 0.0, total: float = 2.5, ready: bool = false) -> void:
	if _ring == null:
		return
	if not active:
		_ring.visible = false
		return
	if not _ring.visible:
		_layout_ring()
	_ring.visible = true
	_ring.set_state(remaining, total, ready)


func _process(delta: float) -> void:
	if not is_equal_approx(_intensity, _target):
		_intensity = move_toward(_intensity, _target, 4.0 * delta)
		var on: bool = _intensity > 0.001
		_rect.visible = on
		if on:
			_rect.color = Color(FILTER_RGB.r, FILTER_RGB.g, FILTER_RGB.b, MAX_ALPHA * _intensity)
