extends CanvasLayer
##
## Top-right character roster: shows which character each number key selects
## and highlights the one the player is currently controlling.
##

const ORDER := ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship", "dustin", "banana"]
const SettingsStore := preload("res://scripts/ui/settings_store.gd")
const LABELS := {
	"cyt": "on9 man",
	"john": "John Ma",
	"kaho": "wong gau",
	"paksum": "justsome",
	"fulk": "Fulk",
	"yoga": "Yoga",
	"boatship": "Boatship",
	"dustin": "Dustin",
	"banana": "Banana Man",
}

var _rows: Dictionary = {}
var _current: String = ""


func _ready() -> void:
	layer = 10

	var panel := PanelContainer.new()
	panel.name = "CharacterPanel"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.13, 0.72)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(10)
	style.border_color = Color(1.0, 1.0, 1.0, 0.16)
	style.set_border_width_all(1)
	panel.add_theme_stylebox_override("panel", style)
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.0
	panel.anchor_bottom = 0.0
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.offset_left = -16.0
	panel.offset_right = -16.0
	panel.offset_top = 16.0
	panel.offset_bottom = 16.0
	add_child(panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 3)
	panel.add_child(column)

	var title := Label.new()
	title.text = "CHARACTER"
	title.add_theme_font_size_override("font_size", 13)
	title.add_theme_color_override("font_color", Color(0.72, 0.78, 0.86))
	column.add_child(title)

	for i in ORDER.size():
		var id: String = ORDER[i]
		var row := Label.new()
		row.text = _row_text(i, id, id == _current)
		row.add_theme_font_size_override("font_size", 19)
		row.add_theme_color_override("font_color", Color(0.86, 0.90, 0.95))
		row.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
		row.add_theme_constant_override("outline_size", 4)
		column.add_child(row)
		_rows[id] = row


## The number keycap follows the player's bindings (Settings > CONTROLS), so
## a rebound character key shows up here (defaults are "1".."7").
func _key_text(index: int) -> String:
	SettingsStore.ensure_loaded()
	return SettingsStore.get_keycap_text("character_%d" % (index + 1))


func _row_text(index: int, id: String, selected: bool) -> String:
	var base := "%s   %s" % [_key_text(index), LABELS[id]]
	return ("> " + base) if selected else base


## Rebuilds the row texts from the current bindings / selection. Cheap enough
## to call every frame while the roster is visible; only assigns changed text.
func refresh_key_labels() -> void:
	for key in _rows:
		var row: Label = _rows[key]
		var index: int = ORDER.find(key)
		var new_text := _row_text(index, str(key), str(key) == _current)
		if row.text != new_text:
			row.text = new_text


func _process(_delta: float) -> void:
	if visible:
		refresh_key_labels()


## Shows/hides the roster panel. It is a training/solo character picker: in
## multiplayer matches the character is fixed by the lobby pick, so
## player_controller hides this panel (and ignores the number keys there).
func set_selector_visible(show_selector: bool) -> void:
	visible = show_selector
	if show_selector:
		refresh_key_labels()


func set_current(id: String) -> void:
	if _current == id:
		return
	_current = id
	for key in _rows:
		var row: Label = _rows[key]
		var index: int = ORDER.find(key)
		var selected: bool = key == id
		row.text = _row_text(index, str(key), selected)
		row.add_theme_color_override(
			"font_color",
			Color(1.0, 0.86, 0.38) if selected else Color(0.86, 0.90, 0.95),
		)
