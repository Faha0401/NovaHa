extends PanelContainer
##
## Shared Controls & Roster cheat-sheet modal used by Title Screen and Pause Menu.
##

signal closed

const UiStyle := preload("res://scripts/ui/ui_style.gd")

const BINDINGS := [
	["WASD / Arrows", "Move"],
	["Shift", "Sprint"],
	["Space / Ctrl", "Jump / Fly Up & Down"],
	["Left Click", "Attack (cursor-aimed)"],
	["Q", "Special Ability"],
	["R", "Ultimate Ability"],
	["1 - 6", "Switch Character"],
	["V", "Toggle First-Person View"],
	["Esc", "Pause / Cursor Menu"],
]


func _ready() -> void:
	theme = UiStyle.get_theme()
	custom_minimum_size = Vector2(580, 0)
	add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.11, 0.14, 0.21, 0.96), 20, 5, 8))

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 12)
	add_child(root)

	var title := Label.new()
	title.text = "CONTROLS"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(title, 42, Color.WHITE, 14)
	root.add_child(title)

	for pair in BINDINGS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 18)
		root.add_child(row)

		var key_lbl := Label.new()
		key_lbl.text = pair[0]
		key_lbl.custom_minimum_size = Vector2(210, 0)
		UiStyle.style_label(key_lbl, 22, Color(1.0, 0.86, 0.38), 8)
		row.add_child(key_lbl)

		var act_lbl := Label.new()
		act_lbl.text = pair[1]
		act_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UiStyle.style_label(act_lbl, 22, Color.WHITE, 8)
		row.add_child(act_lbl)

	var close_btn := Button.new()
	close_btn.text = "BACK"
	close_btn.custom_minimum_size = Vector2(0, 64)
	UiStyle.style_button(close_btn, Color(0.22, 0.56, 0.92), 30, 10)
	close_btn.pressed.connect(func() -> void:
		visible = false
		closed.emit()
	)
	root.add_child(close_btn)
