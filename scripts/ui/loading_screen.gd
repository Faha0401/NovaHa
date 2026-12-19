extends Node
##
## NovaHa boot / loading screen (new main scene).
##
## Shown immediately at boot so the player never stares at a frozen window:
## - One of the three illustrated loading backgrounds (assets/ui/loading/
##   loading_1..3.jpg, picked at random on every boot) with a soft dark
##   vignette so the text stays readable on any of them.
## - NOVAHA title, subtitle, a simple rounded progress bar, the status line
##   and a rotating gameplay tip kept fully inside the screen.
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
const SettingsStore := preload("res://scripts/ui/settings_store.gd")
const DEFAULT_TARGET := "res://scenes/ui/title_screen.tscn"
const BG_COUNT := 3
const BG_PATH := "res://assets/ui/loading/loading_%d.jpg"
const LOADING_SCENE := "res://scenes/ui/loading_screen.tscn"

## Scene requested by the next boot of the loading screen. Set through
## `load_scene()` when a match (or any other scene) is entered mid-session;
## empty means "use this scene's exported target" (the title screen).
static var next_target := ""


## Shows the loading screen while `scene_path` loads, then swaps to it.
## Used when entering a match (solo training, host start, joined-game start)
## and whenever a mid-session scene change deserves the loading screen.
static func load_scene(tree: SceneTree, scene_path: String) -> void:
	if tree == null or scene_path == "":
		return
	next_target = scene_path
	tree.change_scene_to_file(LOADING_SCENE)

const OUTLINE := Color(0.06, 0.07, 0.11, 1.0)
const BAR_GREEN := Color(0.24, 0.80, 0.36, 1.0)
const BAR_RED := Color(0.88, 0.28, 0.28, 1.0)
const FADE_TIME := 0.22
const TIP_FONT_SIZE := 21

const TIPS := [
	"Every building in the city can be smashed - go wild!",
	"Hold SPRINT to cover the block faster.",
	"Press {special} for your special and {ultimate} for your ultimate.",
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
enum { BG_LAYER, SHADE_LAYER }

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
var _box_tip: StyleBoxFlat


func _ready() -> void:
	_started_at = Time.get_ticks_msec()
	_target = target_scene
	if next_target != "":
		# Requested mid-session through load_scene() (e.g. entering a match).
		_target = next_target
		next_target = ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--loading-target="):
			_target = arg.trim_prefix("--loading-target=")
		elif arg == "--loading-sync":
			use_threaded_loading = false

	UiStyle.style_label(_title_label, 132, Color.WHITE, 24)
	UiStyle.style_label(_subtitle_label, 28, Color(1.0, 0.95, 0.72), 10)
	UiStyle.style_label(_status_label, 30, Color.WHITE, 10)
	UiStyle.style_label(_tip_label, 21, Color(1.0, 0.97, 0.82), 8)
	UiStyle.style_button(_retry_button, BAR_RED, 30, 10)
	_tip_label.autowrap_mode = TextServer.AUTOWRAP_OFF

	_setup_background()
	_make_styleboxes()

	_art.draw.connect(_on_art_draw)
	_root.resized.connect(_layout)
	_retry_button.pressed.connect(_on_retry_pressed)
	_layout.call_deferred()

	_tip_index = randi() % TIPS.size()
	_set_tip_text()
	_tip_timer = 0.0
	_retry_button.visible = false

	# Always synchronous (see header): load_threaded_request() cannot compile
	# scripts on the worker thread when they have not been loaded yet.
	_threaded = false
	_start_load()


func _setup_background() -> void:
	# Random illustrated background on every boot (loading_1..3.jpg).
	var index := randi() % BG_COUNT + 1
	var path := BG_PATH % index
	if ResourceLoader.exists(path):
		_sky.texture = load(path)
	_sky.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_sky.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	# Soft dark vignette between the background and the text layers so the
	# title / tips stay readable over any of the illustrations.
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.24, 0.58, 1.0])
	gradient.colors = PackedColorArray([
		Color(0.02, 0.04, 0.08, 0.62),
		Color(0.02, 0.04, 0.08, 0.06),
		Color(0.02, 0.04, 0.08, 0.06),
		Color(0.02, 0.04, 0.08, 0.72),
	])
	var shade_tex := GradientTexture2D.new()
	shade_tex.gradient = gradient
	shade_tex.width = 8
	shade_tex.height = 256
	shade_tex.fill = GradientTexture2D.FILL_LINEAR
	shade_tex.fill_from = Vector2(0.0, 0.0)
	shade_tex.fill_to = Vector2(0.0, 1.0)
	var shade := TextureRect.new()
	shade.name = "Shade"
	shade.texture = shade_tex
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(shade)
	_root.move_child(shade, SHADE_LAYER)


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
			_set_tip_text()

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


## Tips may contain {special} / {ultimate} placeholders: they expand to the
## player's current key bindings (defaults Q / R keep the original wording).
func _tip_text(index: int) -> String:
	SettingsStore.ensure_loaded()
	var text: String = str(TIPS[index])
	text = text.replace("{special}", SettingsStore.get_keycap_text("special"))
	text = text.replace("{ultimate}", SettingsStore.get_keycap_text("ultimate"))
	return text


func _set_tip_text() -> void:
	_tip_label.text = "TIP: " + _tip_text(_tip_index)
	_fit_tip_font()


## Shrinks the tip font just enough that the whole tip fits inside the screen
## width (single line, never clipped at the edges on narrow windows).
func _fit_tip_font() -> void:
	if _tip_label == null or _root == null:
		return
	var avail := _root.size.x * 0.86
	if avail < 8.0:
		return
	var font := _tip_label.get_theme_font("font")
	if font == null:
		return
	var fs := TIP_FONT_SIZE
	var width := font.get_string_size(_tip_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	if width > avail:
		fs = maxi(12, int(floor(float(fs) * avail / width)))
	_tip_label.add_theme_font_size_override("font_size", fs)


# --- layout -----------------------------------------------------------------

func _layout() -> void:
	if _root == null:
		return
	var w := _root.size.x
	var h := _root.size.y
	if w < 8.0 or h < 8.0:
		return
	var cx := w * 0.5
	var bar_y := h * 0.80
	_title_label.position = Vector2(0.0, h * 0.06)
	_title_label.size = Vector2(w, 170.0)
	_title_label.pivot_offset = _title_label.size * 0.5
	_title_label.rotation = deg_to_rad(-2.5)
	_subtitle_label.position = Vector2(0.0, h * 0.30)
	_subtitle_label.size = Vector2(w, 40.0)
	_status_label.position = Vector2(0.0, bar_y - 52.0)
	_status_label.size = Vector2(w, 42.0)
	# Tip: kept fully inside the screen (bottom margin), wraps instead of
	# running off the edges on narrow windows.
	_tip_label.position = Vector2(w * 0.06, h - 66.0)
	_tip_label.size = Vector2(w * 0.88, 46.0)
	_fit_tip_font()
	_retry_button.position = Vector2(cx - 130.0, h * 0.735)
	_retry_button.size = Vector2(260.0, 62.0)


func _make_styleboxes() -> void:
	_box_shadow = StyleBoxFlat.new()
	_box_shadow.bg_color = Color(0.0, 0.0, 0.0, 0.32)
	_box_shadow.set_corner_radius_all(12)
	_box_track = StyleBoxFlat.new()
	_box_track.bg_color = Color(0.08, 0.10, 0.15, 0.90)
	_box_track.border_color = OUTLINE
	_box_track.set_border_width_all(4)
	_box_track.set_corner_radius_all(12)
	_box_fill = StyleBoxFlat.new()
	_box_fill.bg_color = BAR_GREEN
	_box_fill.set_corner_radius_all(8)
	_box_tip = StyleBoxFlat.new()
	_box_tip.bg_color = Color(0.04, 0.06, 0.11, 0.55)
	_box_tip.set_corner_radius_all(18)


# --- custom drawing ---------------------------------------------------------

func _on_art_draw() -> void:
	var ci := _art
	var w := ci.size.x
	var h := ci.size.y
	if w < 8.0 or h < 8.0:
		return
	var cx := w * 0.5

	# Soft pill behind the tip so the text stays readable on busy art.
	ci.draw_style_box(_box_tip, Rect2(w * 0.045, h - 74.0, w * 0.91, 60.0))

	# Simple rounded progress bar (no mascot, no gloss).
	var bar_w := minf(w * 0.56, 700.0)
	var bar_h := 22.0
	var bar_x := cx - bar_w * 0.5
	var bar_y := h * 0.80
	ci.draw_style_box(_box_shadow, Rect2(bar_x, bar_y + 5.0, bar_w, bar_h))
	ci.draw_style_box(_box_track, Rect2(bar_x, bar_y, bar_w, bar_h))
	var pad := 3.0
	var inner_w := bar_w - pad * 2.0
	var inner_h := bar_h - pad * 2.0
	var fill_w := clampf(_progress_shown, 0.0, 1.0) * inner_w
	if fill_w > 1.0:
		ci.draw_style_box(_box_fill, Rect2(bar_x + pad, bar_y + pad, maxf(fill_w, inner_h), inner_h))
