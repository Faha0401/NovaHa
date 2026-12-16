extends RefCounted
##
## Shared cartoon UI styling helper: loads the stored Kaph rounded font and
## cartoon Theme resource, and applies chunky borders + white text with thick
## dark outlines.
##

const OUTLINE_COLOR := Color(0.06, 0.07, 0.11, 1.0)
const FONT_PATH := "res://assets/fonts/Kaph-Regular.ttf"
const THEME_PATH := "res://assets/ui/cartoon_theme.tres"


static func get_font() -> Font:
	return load(FONT_PATH) as Font


static func get_theme() -> Theme:
	return load(THEME_PATH) as Theme


static func style_label(label: Label, font_size: int, text_color: Color = Color.WHITE, outline_size: int = 12) -> void:
	var font := get_font()
	if font != null:
		label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", text_color)
	label.add_theme_color_override("font_outline_color", OUTLINE_COLOR)
	label.add_theme_constant_override("outline_size", outline_size)


static func make_box(bg_color: Color, corner_radius: int = 18, border_width: int = 5, shadow_size: int = 5) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg_color
	box.border_color = OUTLINE_COLOR
	box.set_border_width_all(border_width)
	box.set_corner_radius_all(corner_radius)
	box.set_content_margin_all(14)
	if shadow_size > 0:
		box.shadow_color = Color(0.0, 0.0, 0.0, 0.48)
		box.shadow_size = shadow_size
		box.shadow_offset = Vector2(0, 5)
	return box


static func style_button(btn: Button, base_color: Color, font_size: int = 36, outline_size: int = 12) -> void:
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var font := get_font()
	if font != null:
		btn.add_theme_font_override("font", font)
	btn.add_theme_font_size_override("font_size", font_size)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.97, 0.82))
	btn.add_theme_color_override("font_pressed_color", Color(0.92, 0.92, 0.92))
	btn.add_theme_color_override("font_outline_color", OUTLINE_COLOR)
	btn.add_theme_constant_override("outline_size", outline_size)

	var normal := make_box(base_color, 18, 5, 5)
	var hover := make_box(base_color.lightened(0.14), 18, 5, 6)
	var pressed := make_box(base_color.darkened(0.15), 18, 5, 2)
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("disabled", make_box(Color(0.35, 0.37, 0.42, 0.8), 18, 5, 0))


static func style_line_edit(edit: LineEdit, font_size: int = 24) -> void:
	edit.focus_mode = Control.FOCUS_ALL
	var font := get_font()
	if font != null:
		edit.add_theme_font_override("font", font)
	edit.add_theme_font_size_override("font_size", font_size)
	edit.add_theme_color_override("font_color", Color.WHITE)
	edit.add_theme_color_override("font_placeholder_color", Color(0.75, 0.80, 0.88, 0.65))
	edit.add_theme_color_override("font_outline_color", OUTLINE_COLOR)
	edit.add_theme_constant_override("outline_size", 6)
	edit.add_theme_stylebox_override("normal", make_box(Color(0.16, 0.20, 0.29, 0.96), 14, 4, 2))
	edit.add_theme_stylebox_override("focus", make_box(Color(0.20, 0.26, 0.38, 0.98), 14, 4, 3))
