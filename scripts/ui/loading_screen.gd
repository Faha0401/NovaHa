extends Node
##
## NovaHa boot / loading screen (new main scene).
##
## Shown immediately at boot so the player never stares at a frozen window:
## - Cartoon sky background, NOVAHA title, chunky progress bar, a little fat
##   fish mascot that surfs the bar, stars, clouds and a rotating gameplay tip.
## - Loads the real next scene (title screen by default) while the bar fills,
##   then cross-fades into it.
##
## Loading is synchronous on every platform: a few frames are painted first,
## then load() blocks with the bar snapped ahead (62%) and "BUILDING THE CITY"
## at 90% covers instantiate/add_child. Threaded scene loading was removed
## because Godot cannot compile a scene's scripts on a worker thread — the
## first load printed "Parse Error: Failed" and silently dropped the target.
##
## Optional user args (after `--`):
##   --loading-target=res://path/to/scene.tscn   override the scene to load
##   --loading-sync                              force the synchronous path (QA)
##

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const DEFAULT_TARGET := "res://scenes/ui/title_screen.tscn"

const OUTLINE := Color(0.06, 0.07, 0.11, 1.0)
const BG_TOP := Color(0.30, 0.58, 0.88, 1.0)
const BG_BOTTOM := Color(0.76, 0.90, 1.0, 1.0)
const HILL_BACK := Color(0.55, 0.83, 0.47, 1.0)
const HILL_FRONT := Color(0.42, 0.76, 0.36, 1.0)
const FISH_BODY := Color(1.0, 0.82, 0.29, 1.0)
const FISH_TAIL := Color(1.0, 0.54, 0.24, 1.0)
const STAR_COLOR := Color(1.0, 0.86, 0.35, 1.0)
const BAR_GREEN := Color(0.24, 0.80, 0.36, 1.0)
const BAR_RED := Color(0.88, 0.28, 0.28, 1.0)
const FADE_TIME := 0.22

const TIPS := [
	"Every building in the city can be smashed - go wild!",
	"Hold SPRINT to cover the block faster.",
	"Press Q for your special and R for your ultimate.",
	"Buildings crumble differently depending on where you hit them.",
	"Grab HP packs when a fight gets rough.",
	"Use cover: corners and alleys are your friends.",
	"Jump first, then keep moving to bounce off walls.",
	"Training mode lets you learn every character risk-free.",
	"Stay inside the shrinking zone - outside hurts!",
	"Full controls are under CONTROLS on the title screen.",
	"The character on the title screen is picked at random.",
	"Low quality graphics are enabled automatically on the web.",
]

enum State { LOADING, BUILDING, FADING, ERROR }

@export var target_scene := DEFAULT_TARGET
@export var use_threaded_loading := true

@onready var _root: Control = $UI/Root
@onready var _sky: TextureRect = $UI/Root/Sky
@onready var _art: Control = $UI/Root/Art
@onready var _title_label: Label = $UI/Root/TitleLabel
@onready var _subtitle_label: Label = $UI/Root/SubtitleLabel
@onready var _status_label: Label = $UI/Root/StatusLabel
@onready var _tip_label: Label = $UI/Root/TipLabel
@onready var _retry_button: Button = $UI/Root/RetryButton

var _state: State = State.LOADING
var _target := DEFAULT_TARGET
var _threaded := false
var _sync_stage := 0
var _sync_wait_frames := 0
var _progress_target := 0.0
var _progress_shown := 0.0
var _time := 0.0
var _tip_index := 0
var _tip_timer := 0.0
var _status_base := "LOADING"
var _started_at := 0
var _building := false

var _box_shadow: StyleBoxFlat
var _box_track: StyleBoxFlat
var _box_fill: StyleBoxFlat
var _box_gloss: StyleBoxFlat


func _ready() -> void:
	_started_at = Time.get_ticks_msec()
	_target = target_scene
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--loading-target="):
			_target = arg.trim_prefix("--loading-target=")
		elif arg == "--loading-sync":
			use_threaded_loading = false

	UiStyle.style_label(_title_label, 150, Color.WHITE, 26)
	UiStyle.style_label(_subtitle_label, 28, Color(1.0, 0.95, 0.72), 10)
	UiStyle.style_label(_status_label, 32, Color.WHITE, 10)
	UiStyle.style_label(_tip_label, 25, Color(1.0, 0.97, 0.82), 8)
	UiStyle.style_button(_retry_button, BAR_RED, 30, 10)

	_make_sky_texture()
	_make_styleboxes()

	_art.draw.connect(_on_art_draw)
	_root.resized.connect(_layout)
	_retry_button.pressed.connect(_on_retry_pressed)
	_layout.call_deferred()

	_tip_index = randi() % TIPS.size()
	_tip_label.text = "TIP: " + TIPS[_tip_index]
	_tip_timer = 0.0
	_retry_button.visible = false

	# Always synchronous (see header): load_threaded_request() cannot compile
	# scripts on the worker thread when they have not been loaded yet.
	_threaded = false
	_start_load()


func _start_load() -> void:
	_state = State.LOADING
	_building = false
	_status_base = "LOADING"
	_progress_target = 0.03
	_progress_shown = 0.0
	_box_fill.bg_color = BAR_GREEN
	_retry_button.visible = false
	if not ResourceLoader.exists(_target):
		_fail("Scene not found:\n" + _target)
		return
	if _threaded:
		var err := ResourceLoader.load_threaded_request(_target, "", false, ResourceLoader.CACHE_MODE_REUSE)
		if err == OK:
			return
		# Fall back to the synchronous path if the threaded request is refused.
		_threaded = false
	_sync_stage = 0
	# Let the loading screen paint a few frames before the main thread blocks.
	_sync_wait_frames = 3


func _process(delta: float) -> void:
	_time += delta
	var rate := 1.5 if _progress_target > _progress_shown else 3.0
	_progress_shown = lerpf(_progress_shown, _progress_target, clampf(delta * rate, 0.0, 1.0))
	if absf(_progress_target - _progress_shown) < 0.003:
		_progress_shown = _progress_target
	_art.queue_redraw()

	if _state == State.LOADING:
		_tip_timer += delta
		if _tip_timer >= 3.4:
			_tip_timer = 0.0
			_tip_index = (_tip_index + 1) % TIPS.size()
			_tip_label.text = "TIP: " + TIPS[_tip_index]

	_update_status_label()

	match _state:
		State.LOADING:
			if _threaded:
				_poll_threaded()
			else:
				_poll_sync()
		_:
			pass


func _poll_threaded() -> void:
	var progress: Array = []
	var status: int = ResourceLoader.load_threaded_get_status(_target, progress)
	match status:
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			if progress.size() > 0:
				_progress_target = clampf(0.03 + 0.83 * float(progress[0]), 0.03, 0.86)
		ResourceLoader.THREAD_LOAD_LOADED:
			var res: Resource = ResourceLoader.load_threaded_get(_target)
			if res is PackedScene:
				_enter_building(res as PackedScene)
			else:
				_fail("Not a scene:\n" + _target)
		_:
			_fail("Failed to load:\n" + _target)


func _poll_sync() -> void:
	match _sync_stage:
		0:
			# Warm-up: the loading screen must be on screen before we block.
			_progress_target = 0.12
			_sync_wait_frames -= 1
			if _sync_wait_frames <= 0:
				# Snap to 62% so the last painted frame before the blocking
				# load() call already reads as two thirds done.
				_sync_stage = 1
				_progress_target = 0.62
				_progress_shown = 0.62
				_update_status_label()
				_art.queue_redraw()
		1:
			# The 62% frame has been painted; block on load() now.
			_do_sync_load()


func _do_sync_load() -> void:
	var res: Resource = load(_target)
	if res is PackedScene:
		_enter_building(res as PackedScene)
	else:
		_fail("Failed to load:\n" + _target)


func _enter_building(packed: PackedScene) -> void:
	if _building:
		return
	_building = true
	_state = State.BUILDING
	_status_base = "BUILDING THE CITY"
	# Snap to 90% before the (possibly several second) instantiate/add_child,
	# so the frozen frame during the block shows an honest "almost done" bar.
	_progress_target = 0.9
	_progress_shown = 0.9
	_update_status_label()
	_art.queue_redraw()
	_build(packed)


func _build(packed: PackedScene) -> void:
	# Give the "building the city" state one painted frame before the heavy
	# scene instantiation / add_child blocks the main thread.
	await get_tree().process_frame
	if not is_inside_tree() or _state != State.BUILDING:
		return
	var inst: Node = packed.instantiate()
	if inst == null:
		_fail("Failed to instantiate:\n" + _target)
		return
	get_tree().root.add_child(inst)
	get_tree().current_scene = inst
	_progress_target = 1.0
	_progress_shown = 1.0
	_status_base = "READY"
	await get_tree().process_frame
	await get_tree().process_frame
	_fade_out()


func _fade_out() -> void:
	_state = State.FADING
	var tween := create_tween()
	tween.tween_property(_root, "modulate:a", 0.0, FADE_TIME)
	await tween.finished
	print("[loading] %s ready in %d ms" % [_target, Time.get_ticks_msec() - _started_at])
	queue_free()


func _fail(message: String) -> void:
	_state = State.ERROR
	_building = false
	push_error("[loading] " + message.replace("\n", " "))
	_box_fill.bg_color = BAR_RED
	_status_label.text = "LOAD FAILED"
	_tip_label.text = message
	_retry_button.visible = true
	_retry_button.disabled = false


func _on_retry_pressed() -> void:
	_retry_button.disabled = true
	_progress_target = 0.0
	_progress_shown = 0.0
	_start_load()


func _update_status_label() -> void:
	if _state == State.ERROR:
		return
	var pct := int(round(clampf(_progress_shown, 0.0, 1.0) * 100.0))
	_status_label.text = "%s...  %d%%" % [_status_base, pct]


# --- layout -----------------------------------------------------------------

func _layout() -> void:
	if _root == null:
		return
	var w := _root.size.x
	var h := _root.size.y
	if w < 8.0 or h < 8.0:
		return
	var cx := w * 0.5
	_title_label.position = Vector2(0.0, h * 0.11)
	_title_label.size = Vector2(w, 190.0)
	_title_label.pivot_offset = _title_label.size * 0.5
	_title_label.rotation = deg_to_rad(-3.0)
	_subtitle_label.position = Vector2(0.0, h * 0.35)
	_subtitle_label.size = Vector2(w, 44.0)
	_status_label.position = Vector2(0.0, h * 0.615 - 64.0)
	_status_label.size = Vector2(w, 46.0)
	_tip_label.position = Vector2(w * 0.08, h * 0.785 - 22.0)
	_tip_label.size = Vector2(w * 0.84, 72.0)
	_retry_button.position = Vector2(cx - 130.0, h * 0.735)
	_retry_button.size = Vector2(260.0, 62.0)


func _make_sky_texture() -> void:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 1.0])
	gradient.colors = PackedColorArray([BG_TOP, BG_BOTTOM])
	var tex := GradientTexture2D.new()
	tex.gradient = gradient
	tex.width = 16
	tex.height = 256
	tex.fill = GradientTexture2D.FILL_LINEAR
	tex.fill_from = Vector2(0.0, 0.0)
	tex.fill_to = Vector2(0.0, 1.0)
	_sky.texture = tex


func _make_styleboxes() -> void:
	_box_shadow = StyleBoxFlat.new()
	_box_shadow.bg_color = Color(0.0, 0.0, 0.0, 0.30)
	_box_shadow.set_corner_radius_all(25)
	_box_track = StyleBoxFlat.new()
	_box_track.bg_color = Color(0.11, 0.14, 0.21, 0.94)
	_box_track.border_color = OUTLINE
	_box_track.set_border_width_all(6)
	_box_track.set_corner_radius_all(25)
	_box_fill = StyleBoxFlat.new()
	_box_fill.bg_color = BAR_GREEN
	_box_fill.set_corner_radius_all(19)
	_box_gloss = StyleBoxFlat.new()
	_box_gloss.bg_color = Color(1.0, 1.0, 1.0, 0.30)
	_box_gloss.set_corner_radius_all(5)


# --- custom drawing ---------------------------------------------------------

func _on_art_draw() -> void:
	var ci := _art
	var w := ci.size.x
	var h := ci.size.y
	if w < 8.0 or h < 8.0:
		return
	var cx := w * 0.5

	# Sun with slowly rotating rays.
	var sun := Vector2(w * 0.125, h * 0.17)
	var sun_r := h * 0.10
	for i in 8:
		var a := float(i) * TAU / 8.0 + _time * 0.15
		var dir := Vector2(cos(a), sin(a))
		ci.draw_line(sun + dir * (sun_r + 12.0), sun + dir * (sun_r + 26.0), Color(1.0, 0.88, 0.45, 0.95), 6.0, true)
	ci.draw_circle(sun, sun_r, Color(1.0, 0.88, 0.45, 1.0))
	ci.draw_arc(sun, sun_r, 0.0, TAU, 48, OUTLINE, 5.0, true)

	# Drifting clouds (kept clear of the title / subtitle / tip text).
	_draw_cloud(ci, Vector2(w * 0.86 + sin(_time * 0.4) * 14.0, h * 0.14), h * 0.050)
	_draw_cloud(ci, Vector2(w * 0.07 + sin(_time * 0.3 + 1.0) * 10.0, h * 0.40), h * 0.040)
	_draw_cloud(ci, Vector2(w * 0.92 + sin(_time * 0.35 + 2.0) * 12.0, h * 0.47), h * 0.042)

	# Hills.
	var back_c := Vector2(cx - w * 0.30, h * 1.55)
	var back_r := h * 0.87
	ci.draw_circle(back_c, back_r, HILL_BACK)
	ci.draw_arc(back_c, back_r, 0.0, TAU, 72, OUTLINE, 6.0, true)
	var front_c := Vector2(cx + w * 0.20, h * 1.70)
	var front_r := h * 0.98
	ci.draw_circle(front_c, front_r, HILL_FRONT)
	ci.draw_arc(front_c, front_r, 0.0, TAU, 72, OUTLINE, 6.0, true)

	# Little flowers on the grass.
	var flowers := [
		Vector2(0.10, 0.86), Vector2(0.19, 0.93), Vector2(0.30, 0.88),
		Vector2(0.70, 0.86), Vector2(0.80, 0.92), Vector2(0.90, 0.86),
		Vector2(0.60, 0.94), Vector2(0.42, 0.95),
	]
	for i in flowers.size():
		var fp: Vector2 = Vector2(flowers[i].x * w, flowers[i].y * h)
		var fr := 5.0 + float(i % 3) * 1.5
		ci.draw_circle(fp, fr * 1.9, Color(1.0, 1.0, 1.0, 0.92))
		ci.draw_circle(fp, fr, Color(1.0, 0.80, 0.25, 1.0))

	# Twinkling stars flanking the title and the status line.
	var stars := [
		Vector2(w * 0.14, h * 0.31), Vector2(w * 0.87, h * 0.29),
		Vector2(w * 0.25, h * 0.50), Vector2(w * 0.75, h * 0.50),
	]
	for i in stars.size():
		var tw := 0.85 + 0.15 * sin(_time * 3.0 + float(i) * 1.7)
		_draw_star(ci, stars[i], (17.0 - float(i % 2) * 3.0) * tw, 7.0 * tw, _time * 0.4 + float(i), STAR_COLOR if i % 2 == 0 else Color(1, 1, 1, 1))

	# Progress bar.
	var bar_w := minf(w * 0.52, 680.0)
	var bar_h := 48.0
	var bar_x := cx - bar_w * 0.5
	var bar_y := h * 0.615
	ci.draw_style_box(_box_shadow, Rect2(bar_x, bar_y + 8.0, bar_w, bar_h))
	ci.draw_style_box(_box_track, Rect2(bar_x, bar_y, bar_w, bar_h))
	var inner_x := bar_x + 6.0
	var inner_y := bar_y + 6.0
	var inner_w := bar_w - 12.0
	var inner_h := bar_h - 12.0
	var fill_w := clampf(_progress_shown, 0.0, 1.0) * inner_w
	if fill_w > 2.0:
		var fw := maxf(fill_w, inner_h)
		ci.draw_style_box(_box_fill, Rect2(inner_x, inner_y, fw, inner_h))
		if fw > 34.0:
			ci.draw_style_box(_box_gloss, Rect2(inner_x + 12.0, inner_y + 5.0, fw - 24.0, 9.0))

	# Fat fish mascot surfing the leading edge of the fill.
	var fish_x := inner_x + clampf(fill_w, 0.0, inner_w)
	var fish_y := bar_y - 22.0
	_draw_fish(ci, Vector2(fish_x, fish_y), 28.0)


func _draw_cloud(ci: Control, center: Vector2, s: float) -> void:
	var col := Color(1.0, 1.0, 1.0, 0.92)
	var offs := [
		Vector2(-1.35, 0.10), Vector2(-0.55, -0.25), Vector2(0.35, -0.35),
		Vector2(1.20, 0.05), Vector2(0.40, 0.28), Vector2(-0.50, 0.28),
	]
	for o in offs:
		ci.draw_circle(center + o * s, s * 0.62, col)


func _draw_star(ci: Control, center: Vector2, r_out: float, r_in: float, rot: float, color: Color) -> void:
	var pts := PackedVector2Array()
	for i in 10:
		var a := rot - PI * 0.5 + float(i) * PI / 5.0
		var rr := r_out if i % 2 == 0 else r_in
		pts.append(center + Vector2(cos(a), sin(a)) * rr)
	ci.draw_colored_polygon(pts, color)
	var closed := pts.duplicate()
	closed.append(pts[0])
	ci.draw_polyline(closed, OUTLINE, 4.0, true)


func _rot(v: Vector2, a: float) -> Vector2:
	return Vector2(v.x * cos(a) - v.y * sin(a), v.x * sin(a) + v.y * cos(a))


func _draw_fish(ci: Control, pos: Vector2, radius: float) -> void:
	var r := radius
	var c := pos + Vector2(0.0, sin(_time * 3.2) * 6.0)
	var tilt := sin(_time * 2.3) * 0.09
	var wag := sin(_time * 7.0) * r * 0.10
	# Tail.
	var tail := PackedVector2Array([
		c + _rot(Vector2(-r * 0.78, -r * 0.10), tilt),
		c + _rot(Vector2(-r * 1.85, -r * 0.62 + wag), tilt),
		c + _rot(Vector2(-r * 1.60, r * 0.52 + wag), tilt),
	])
	ci.draw_colored_polygon(tail, FISH_TAIL)
	ci.draw_polyline(_closed(tail), OUTLINE, 5.0, true)
	# Top fin.
	var fin := PackedVector2Array([
		c + _rot(Vector2(-r * 0.35, -r * 0.80), tilt),
		c + _rot(Vector2(r * 0.05, -r * 1.48), tilt),
		c + _rot(Vector2(r * 0.50, -r * 0.72), tilt),
	])
	ci.draw_colored_polygon(fin, FISH_TAIL)
	ci.draw_polyline(_closed(fin), OUTLINE, 5.0, true)
	# Body.
	ci.draw_circle(c, r, FISH_BODY)
	ci.draw_arc(c, r, 0.0, TAU, 40, OUTLINE, 5.0, true)
	# Belly shine.
	ci.draw_circle(c + _rot(Vector2(-r * 0.25, r * 0.38), tilt), r * 0.35, Color(1.0, 1.0, 1.0, 0.28))
	# Eye.
	var eye := c + _rot(Vector2(r * 0.38, -r * 0.20), tilt)
	ci.draw_circle(eye, r * 0.34, Color(1.0, 1.0, 1.0, 1.0))
	ci.draw_arc(eye, r * 0.34, 0.0, TAU, 20, OUTLINE, 3.5, true)
	ci.draw_circle(eye + _rot(Vector2(r * 0.09, 0.0), tilt), r * 0.15, OUTLINE)
	ci.draw_circle(eye + _rot(Vector2(r * 0.13, -r * 0.06), tilt), r * 0.05, Color(1.0, 1.0, 1.0, 1.0))
	# Cheek.
	ci.draw_circle(c + _rot(Vector2(r * 0.05, r * 0.34), tilt), r * 0.17, Color(1.0, 0.45, 0.45, 0.55))
	# Smile.
	var mouth := c + _rot(Vector2(r * 0.68, r * 0.12), tilt)
	ci.draw_arc(mouth, r * 0.17, 0.15 + tilt, PI * 0.62 + tilt, 12, OUTLINE, 4.0, true)
	# Bubbles rising from the mouth.
	for i in 3:
		var phase := fmod(_time * 0.65 + float(i) * 0.33, 1.0)
		var bp := c + _rot(Vector2(r * 1.35 + float(i) * 10.0 - phase * 14.0, -r * 0.85 - phase * 52.0), 0.0)
		var br := (3.0 + float(i) * 1.6) * (1.0 - phase * 0.5)
		ci.draw_circle(bp, br, Color(1.0, 1.0, 1.0, (1.0 - phase) * 0.85))
		ci.draw_arc(bp, br, 0.0, TAU, 12, Color(0.06, 0.07, 0.11, (1.0 - phase) * 0.7), 2.0, true)


func _closed(poly: PackedVector2Array) -> PackedVector2Array:
	var closed := poly.duplicate()
	closed.append(poly[0])
	return closed
