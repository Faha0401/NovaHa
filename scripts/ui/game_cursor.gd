extends CanvasLayer
##
## NovaHa in-game cursor.
##
## Replaces the OS mouse pointer with a small pixel-art arrow / I-beam drawn on
## a top CanvasLayer, so the pointer stays in the game's cartoon style and the
## OS cursor never peeks out of the window while playing or navigating menus
## (including after Esc / pause).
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

static var _instance: CanvasLayer = null

var _canvas: Control
var _pos: Vector2 = Vector2.ZERO
var _shape: int = SHAPE_ARROW
var _os_hidden: bool = false
var _blank_cursor: Image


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


func _init() -> void:
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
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
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if _needs_hidden_mouse_mode():
		# Browsers do not honour custom OS cursor images, so hide the free
		# pointer with MOUSE_MODE_HIDDEN while the overlay draws the cursor.
		# (Pointer lock already hides it in CAPTURED mode.)
		if focused and not captured and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
			Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
		elif not focused and Input.mouse_mode == Input.MOUSE_MODE_HIDDEN:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var show := focused and not captured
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
	var rows: Array = ARROW_BITMAP
	var hotspot := Vector2.ZERO
	if _shape == SHAPE_IBEAM:
		rows = IBEAM_BITMAP
		hotspot = Vector2(4 * CELL, 8 * CELL)
	var origin := _pos - hotspot
	var fill := COLOR_HOVER if _shape == SHAPE_HOVER else COLOR_FILL
	_draw_bitmap(rows, origin + Vector2(1, 1), fill, true)
	_draw_bitmap(rows, origin, fill, false)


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
