extends CanvasLayer
##
## NovaHa in-game cursor.
##
## Replaces the OS mouse pointer with a small semi-3D arrow (texture
## assets/ui/cursor/arrow.png, golden tint on hover) / pixel-art I-beam drawn
## on a top CanvasLayer, so the pointer stays in the game's cartoon style and
## the OS cursor never peeks out of the window while playing or navigating
## menus (including after Esc / pause).
##
## How it is shown, per mouse mode:
##   * MOUSE_MODE_CAPTURED (gameplay / pointer lock): the fake cursor and the
##     OS cursor are both hidden; the pointer is locked to the window centre.
##     First-person view keeps using its own crosshair.
##   * Visible pointer in a focused window (title, pause menu, settings,
##     scoreboard/end screen): the overlay draws the fake cursor. On desktop
##     the real OS pointer is additionally hidden by installing a 1x1
##     transparent custom mouse cursor for every cursor shape (it stays
##     installed while the window is focused, so pausing never flashes the OS
##     pointer). On the Web
##     (custom OS cursor images are not supported by browsers) the pointer is
##     switched to MOUSE_MODE_HIDDEN while the free pointer is needed, so the
##     OS cursor is hidden there too.
##   * Unfocused window: the fake cursor hides and the real OS cursor is
##     restored (the player needs it to alt-tab / click other windows).
##
## The node is a single autoload-like singleton added to the window root by
## ensure(tree); the settings panel / pause menu / player controller call it,
## and repeated calls reuse the existing node.
##

const LAYER := 128
const CELL := 2  # logical pixels per bitmap cell (chunky cartoon pointer)
const SHAPE_ARROW := 0
const SHAPE_HOVER := 1
const SHAPE_IBEAM := 2
const CURSOR_SHAPE_FIRST := 0   # Input.CURSOR_ARROW
const CURSOR_SHAPE_LAST := 16   # Input.CURSOR_HELP (inclusive)

const COLOR_OUTLINE := Color(0.06, 0.07, 0.11, 1.0)
const COLOR_FILL := Color(1.0, 1.0, 1.0, 1.0)
const COLOR_HOVER := Color(1.0, 0.86, 0.38, 1.0)
const COLOR_SHADOW := Color(0.0, 0.0, 0.0, 0.35)

## 12 x 19 pixel arrow, hotspot at the top-left tip (0, 0).
## "O" = outline, "W" = fill, "." = transparent.
const ARROW_BITMAP := [
	"O...........",
	"OO..........",
	"OWO.........",
	"OWWO........",
	"OWWWO.......",
	"OWWWWO......",
	"OWWWWWO.....",
	"OWWWWWWO....",
	"OWWWWWWWO...",
	"OWWWWWWWWO..",
	"OWWWWWWWWWO.",
	"OWWWWWWWWWWO",
	"OWWWWWOOOOOO",
	"OWWOWWO.....",
	"OWO.OWWO....",
	"OO...OWWO...",
	"......OWWO..",
	".......OWWO.",
	"........OO..",
]

## 9 x 17 pixel I-beam, hotspot at its centre (4, 8).
const IBEAM_BITMAP := [
	"OO.....OO",
	".OO...OO.",
	"..OO.OO..",
	"...OWO...",
	"...OWO...",
	"...OWO...",
	"...OWO...",
	"...OWO...",
	"...OWO...",
	"...OWO...",
	"...OWO...",
	"...OWO...",
	"...OWO...",
	"...OWO...",
	"..OO.OO..",
	".OO...OO.",
	"OO.....OO",
]

## Web: pointer lock is granted asynchronously, so right after a capture
## request Input.mouse_mode still reads VISIBLE for a few frames. Keep the
## free-pointer "hide + fake cursor" behaviour away for this long after the
## request (otherwise MOUSE_MODE_HIDDEN would release the pending pointer
## lock and break mouse-look on Web).
const CAPTURE_GRACE_MS := 600

## Semi-3D arrow cursor (transparent PNG, classic pointer orientation: the
## sharp tip is the top apex of the arrow). arrow_hover.png is the same shape
## with the light faces tinted gold for clickable buttons.
const ARROW_TEX_PATH := "res://assets/ui/cursor/arrow.png"
const HOVER_TEX_PATH := "res://assets/ui/cursor/arrow_hover.png"
const ARROW_HEIGHT := 54.0
## Hot point = the arrow tip (topmost apex of arrow.png, pixel (22, 0) on the
## 178x204 texture), so a click lands exactly on the point the player aims with.
const ARROW_HOTSPOT_FRAC := Vector2(22.0 / 178.0, 0.0)

## Emitted when the pointer lock is lost without the game asking for it
## (Web: the browser releases the lock when the player presses Esc, and Chrome
## consumes that key). The pause menu listens and opens itself so the game
## does not keep running with a normal mouse pointer.
signal capture_lost

static var _instance: CanvasLayer = null
static var _capture_requested_ms: int = -1000000
static var _expect_release: bool = false

var _canvas: Control
var _pos: Vector2 = Vector2.ZERO
var _shape: int = SHAPE_ARROW
var _os_hidden: bool = false
var _blank_cursor: Image
var _arrow_tex: Texture2D
var _hover_tex: Texture2D
var _was_captured: bool = false


## Returns the single GameCursor instance, creating and attaching it to the
## window root on first use. The attach is deferred: callers run inside _ready()
## while the root is still setting up the scene, and a direct add_child() there
## fails with "Parent node is busy setting up children".
static func ensure(tree: SceneTree) -> CanvasLayer:
	if tree == null or tree.root == null:
		return null
	if _instance != null and is_instance_valid(_instance) and not _instance.is_queued_for_deletion():
		return _instance
	var existing := tree.root.get_node_or_null("GameCursor")
	if existing != null and is_instance_valid(existing) and existing is CanvasLayer:
		_instance = existing as CanvasLayer
		return _instance
	var script := load("res://scripts/ui/game_cursor.gd") as GDScript
	if script == null:
		return null
	var cursor: CanvasLayer = script.new()
	cursor.name = "GameCursor"
	_instance = cursor
	tree.root.add_child.call_deferred(cursor)
	return cursor


## Requests mouse capture (pointer lock) from gameplay code. Use this instead
## of assigning Input.mouse_mode = MOUSE_MODE_CAPTURED directly: it records
## the request so the Web cursor logic waits for the browser to grant the
## lock instead of immediately switching to MOUSE_MODE_HIDDEN (which releases
## the pending lock and leaves the mouse-look dead on Web).
static func capture(_tree: SceneTree = null) -> void:
	_expect_release = false
	_capture_requested_ms = Time.get_ticks_msec()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Frees the pointer on purpose (menus, pause, title screen). Marks the release
## as expected so the capture_lost signal does not fire for it. Use this
## instead of assigning Input.mouse_mode = MOUSE_MODE_VISIBLE directly.
static func release() -> void:
	_expect_release = true
	_capture_requested_ms = -1000000
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _init() -> void:
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if ResourceLoader.exists(ARROW_TEX_PATH):
		_arrow_tex = load(ARROW_TEX_PATH) as Texture2D
	if ResourceLoader.exists(HOVER_TEX_PATH):
		_hover_tex = load(HOVER_TEX_PATH) as Texture2D
	_canvas = Control.new()
	_canvas.name = "CursorCanvas"
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.focus_mode = Control.FOCUS_NONE
	_canvas.draw.connect(_draw_cursor)
	add_child(_canvas)
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.visible = false


func _exit_tree() -> void:
	if _instance == self:
		_instance = null
	if _os_hidden:
		_set_os_cursor_hidden(false)


func _process(_delta: float) -> void:
	if _canvas == null:
		return
	var focused := _window_focused()
	var mode := Input.mouse_mode
	var captured := mode == Input.MOUSE_MODE_CAPTURED
	if captured:
		# Lock is active: any pending request is settled.
		_capture_requested_ms = -1000000
		_was_captured = true
	elif _was_captured:
		_was_captured = false
		if _expect_release:
			_expect_release = false
		else:
			# Lost the lock without asking (Web: browser Esc).
			capture_lost.emit()
	# Only the Web grants pointer lock asynchronously; desktop locks on the spot
	# so the grace window would just delay the cursor after a quick release.
	var capture_pending := OS.has_feature("web") and Time.get_ticks_msec() - _capture_requested_ms < CAPTURE_GRACE_MS
	if _needs_hidden_mouse_mode():
		# Browsers do not honour custom OS cursor images, so hide the free
		# pointer with MOUSE_MODE_HIDDEN while the overlay draws the cursor.
		# (Pointer lock already hides it in CAPTURED mode.) While a capture
		# request is pending (Web grants pointer lock asynchronously) leave
		# the pointer alone so the request is not cancelled.
		if focused and not captured and not capture_pending and mode == Input.MOUSE_MODE_VISIBLE:
			Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
		elif not focused and mode == Input.MOUSE_MODE_HIDDEN:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var show := focused and not captured and not capture_pending
	# Desktop: keep the OS pointer blanked whenever the window is focused (even
	# while CAPTURED, where the engine hides it anyway), so switching back to a
	# free pointer (pause, settings) never flashes the OS cursor for a frame.
	_set_os_cursor_hidden(focused)
	if _canvas.visible != show:
		_canvas.visible = show
	if not show:
		return
	var vp := get_viewport()
	if vp == null:
		return
	var mouse_pos := vp.get_mouse_position().round()
	var hovered := vp.gui_get_hovered_control()
	var shape := _shape_for(hovered)
	if mouse_pos != _pos or shape != _shape:
		_pos = mouse_pos
		_shape = shape
		_canvas.queue_redraw()


func _window_focused() -> bool:
	var w := get_window()
	if w == null:
		return false
	return w.has_focus()


func _needs_hidden_mouse_mode() -> bool:
	# Web pointer lock (CAPTURED) hides the OS cursor; for the free pointer the
	# browser cannot load a transparent cursor image, so use HIDDEN + overlay.
	return OS.has_feature("web")


func _set_os_cursor_hidden(hidden: bool) -> void:
	if _needs_hidden_mouse_mode():
		return
	if hidden == _os_hidden:
		return
	_os_hidden = hidden
	if hidden:
		if _blank_cursor == null:
			_blank_cursor = Image.create(1, 1, false, Image.FORMAT_RGBA8)
			_blank_cursor.fill(Color(0.0, 0.0, 0.0, 0.0))
		for shape in range(CURSOR_SHAPE_FIRST, CURSOR_SHAPE_LAST + 1):
			Input.set_custom_mouse_cursor(_blank_cursor, shape, Vector2.ZERO)
	else:
		for shape in range(CURSOR_SHAPE_FIRST, CURSOR_SHAPE_LAST + 1):
			Input.set_custom_mouse_cursor(null, shape, Vector2.ZERO)


func _shape_for(hovered: Control) -> int:
	if hovered == null or not is_instance_valid(hovered):
		return SHAPE_ARROW
	if hovered is LineEdit or hovered is TextEdit:
		return SHAPE_IBEAM
	if hovered is BaseButton:
		# Buttons are clickable -> golden hover pointer (disabled ones stay
		# the plain white arrow).
		return SHAPE_ARROW if (hovered as BaseButton).disabled else SHAPE_HOVER
	var cursor_shape := hovered.mouse_default_cursor_shape
	if cursor_shape == Control.CURSOR_IBEAM:
		return SHAPE_IBEAM
	if cursor_shape == Control.CURSOR_POINTING_HAND:
		return SHAPE_HOVER
	return SHAPE_ARROW


func _draw_cursor() -> void:
	if _canvas == null:
		return
	if _shape == SHAPE_IBEAM:
		var beam := _pos - Vector2(4 * CELL, 8 * CELL)
		_draw_bitmap(IBEAM_BITMAP, beam + Vector2(1, 1), COLOR_FILL, true)
		_draw_bitmap(IBEAM_BITMAP, beam, COLOR_FILL, false)
		return
	var tex: Texture2D = _hover_tex if _shape == SHAPE_HOVER else _arrow_tex
	if tex != null:
		var s := ARROW_HEIGHT / float(tex.get_height())
		var size := Vector2(tex.get_width(), tex.get_height()) * s
		_canvas.draw_texture_rect(tex, Rect2(_pos - ARROW_HOTSPOT_FRAC * size, size), false)
		return
	# Fallback: the original pixel-art arrow bitmap.
	var fill := COLOR_HOVER if _shape == SHAPE_HOVER else COLOR_FILL
	_draw_bitmap(ARROW_BITMAP, _pos + Vector2(1, 1), fill, true)
	_draw_bitmap(ARROW_BITMAP, _pos, fill, false)


func _draw_bitmap(rows: Array, origin: Vector2, fill: Color, shadow: bool) -> void:
	for y in rows.size():
		var row: String = rows[y]
		for x in row.length():
			var ch := row[x]
			if ch == ".":
				continue
			var color := COLOR_SHADOW if shadow else (COLOR_OUTLINE if ch == "O" else fill)
			var rect := Rect2(
				origin + Vector2(x * CELL, y * CELL),
				Vector2(CELL, CELL)
			)
			_canvas.draw_rect(rect, color)
