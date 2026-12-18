extends PanelContainer
##
## Shared Controls cheat-sheet modal used by Title Screen and Pause Menu.
## Key labels are read live from settings_store.gd so any rebinding done in the
## Settings > CONTROLS tab is reflected here (and survives restarts).
##

signal closed

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const SettingsStore := preload("res://scripts/ui/settings_store.gd")

## Display rows. `actions` lists the InputMap actions printed for the row
## (joined with " / "); `text` is a fixed, non-rebindable line.
const ROWS := [
	{"label": "Move", "actions": ["move_forward", "move_back", "move_left", "move_right"]},
	{"label": "Sprint", "actions": ["sprint"]},
	{"label": "Jump / Fly Up", "actions": ["jump"]},
	{"label": "Fly Down (John ult)", "actions": ["descend"]},
	{"label": "Attack", "text": "Left Click"},
	{"label": "Special Ability", "actions": ["special"]},
	{"label": "Ultimate Ability", "actions": ["ultimate"]},
	{"label": "Toggle First-Person View", "actions": ["first_person"]},
	{"label": "Scoreboard (hold)", "actions": ["scoreboard"]},
	{"label": "Switch Character", "actions": ["character_1", "character_2", "character_3", "character_4", "character_5", "character_6", "character_7"]},
	{"label": "Pause / Cursor Menu", "actions": ["pause"]},
]

var _key_labels: Array[Label] = []


func _ready() -> void:
	SettingsStore.ensure_loaded()
	theme = UiStyle.get_theme()
	custom_minimum_size = Vector2(600, 0)
	add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.11, 0.14, 0.21, 0.96), 20, 5, 8))

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 12)
	add_child(root)

	var title := Label.new()
	title.text = "CONTROLS"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(title, 42, Color.WHITE, 14)
	root.add_child(title)

	for row_spec in ROWS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 18)
		root.add_child(row)

		var key_lbl := Label.new()
		key_lbl.custom_minimum_size = Vector2(250, 0)
		key_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		UiStyle.style_label(key_lbl, 20, Color(1.0, 0.86, 0.38), 8)
		row.add_child(key_lbl)
		_key_labels.append(key_lbl)

		var act_lbl := Label.new()
		act_lbl.text = str(row_spec["label"])
		act_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		act_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		UiStyle.style_label(act_lbl, 22, Color.WHITE, 8)
		row.add_child(act_lbl)

	var close_btn := Button.new()
	close_btn.text = "BACK"
	close_btn.custom_minimum_size = Vector2(0, 64)
	UiStyle.style_button(close_btn, Color(0.22, 0.56, 0.92), 30, 10)
	close_btn.pressed.connect(_on_close_pressed)
	root.add_child(close_btn)

	visibility_changed.connect(_on_visibility_changed)
	_refresh_bindings()


func _on_visibility_changed() -> void:
	if visible:
		_refresh_bindings()


func _refresh_bindings() -> void:
	SettingsStore.ensure_loaded()
	for i in ROWS.size():
		if i >= _key_labels.size():
			break
		var spec: Dictionary = ROWS[i]
		if spec.has("text"):
			_key_labels[i].text = str(spec["text"])
			continue
		var parts := PackedStringArray()
		for action in spec["actions"]:
			parts.append(SettingsStore.get_key_text(str(action)))
		_key_labels[i].text = " / ".join(parts)


func _on_close_pressed() -> void:
	visible = false
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key := event as InputEventKey
		var keycode: int = key.physical_keycode if key.physical_keycode != 0 else key.keycode
		if keycode == KEY_ESCAPE:
			_on_close_pressed()
			get_viewport().set_input_as_handled()
