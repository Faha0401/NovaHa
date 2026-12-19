extends PanelContainer
##
## "INFO" modal on the Title Screen: version / build date, Early Access notice,
## what you can play in this build, what is not in yet (known issues) and the
## feedback link. Keep VERSION in sync with project.godot `config/version`.
##

signal closed

const UiStyle := preload("res://scripts/ui/ui_style.gd")

const VERSION := "1.0.0"
const BUILD_DATE := "2026-12-19"
const REPO_URL := "https://github.com/Faha0401/NovaHa"
const ISSUES_URL := "https://github.com/Faha0401/NovaHa/issues"

const PLAY_NOW := [
	"7 characters — Q Special + R Ultimate for each",
	"Breakable city block — buildings, cars, street props",
	"TRAINING — solo practice, press 1–7 to switch character",
	"CREATE ROOM / JOIN ROOM — online Battle Royale & Brawl",
]

const NOT_YET := [
	"Hide & Seek mode and extra maps are coming in a future update",
	"Touch controls not supported — desktop Web, mouse + keyboard",
	"First load can take a while on slow connections (~90 MB)",
	"Some audio, icons and effects are still being polished",
	"More vehicles and props are planned",
]

const SECTION_HEADER_COLOR := Color(1.0, 0.86, 0.38)
const BODY_COLOR := Color(0.93, 0.95, 0.99)


func _ready() -> void:
	theme = UiStyle.get_theme()
	custom_minimum_size = Vector2(720, 0)
	add_theme_stylebox_override("panel", UiStyle.make_box(Color(0.11, 0.14, 0.21, 0.96), 20, 5, 8))

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 4)
	add_child(root)

	var title := Label.new()
	title.text = "INFO"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(title, 34, Color.WHITE, 12)
	root.add_child(title)

	var version_lbl := Label.new()
	version_lbl.text = "VERSION %s  ·  BUILD %s  ·  EARLY ACCESS" % [VERSION, BUILD_DATE]
	version_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.style_label(version_lbl, 18, SECTION_HEADER_COLOR, 6)
	root.add_child(version_lbl)

	var note_lbl := Label.new()
	note_lbl.text = "EARLY ACCESS — still in progress; features and balance may change."
	note_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	UiStyle.style_label(note_lbl, 15, BODY_COLOR, 5)
	root.add_child(note_lbl)

	_add_section(root, "PLAY NOW", PLAY_NOW)
	_add_section(root, "NOT IN THIS BUILD YET / KNOWN ISSUES", NOT_YET)

	var feedback := Label.new()
	feedback.text = "FEEDBACK & BUGS:  %s" % ISSUES_URL
	feedback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	UiStyle.style_label(feedback, 15, SECTION_HEADER_COLOR, 5)
	root.add_child(feedback)

	var close_btn := Button.new()
	close_btn.text = "BACK"
	close_btn.custom_minimum_size = Vector2(0, 50)
	UiStyle.style_button(close_btn, Color(0.22, 0.56, 0.92), 24, 9)
	close_btn.pressed.connect(_on_close_pressed)
	root.add_child(close_btn)


func _add_section(root: VBoxContainer, header: String, lines: Array) -> void:
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 4)
	root.add_child(gap)

	var head := Label.new()
	head.text = header
	UiStyle.style_label(head, 18, SECTION_HEADER_COLOR, 6)
	root.add_child(head)

	for line in lines:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		root.add_child(row)

		var bullet := Label.new()
		bullet.text = "•"
		bullet.custom_minimum_size = Vector2(16, 0)
		UiStyle.style_label(bullet, 15, SECTION_HEADER_COLOR, 5)
		row.add_child(bullet)

		var lbl := Label.new()
		lbl.text = str(line)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		UiStyle.style_label(lbl, 15, BODY_COLOR, 5)
		row.add_child(lbl)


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
