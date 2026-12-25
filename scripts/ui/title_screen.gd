extends Node3D
##
## 3D Title Screen:
## - City background with a zoomed-in random character standing on the right
## - Large "NovaHa" title near 1/3 down on the left
## - Sliding button stages:
##     Main: PLAY / SETTINGS / QUIT
##     Play: CREATE ROOM / JOIN ROOM / TRAINING / BACK
## - Blurred LobbyOverlay for Create Room / Join Room / Waiting List
##

const UiStyle := preload("res://scripts/ui/ui_style.gd")
const SettingsPanelScript := preload("res://scripts/ui/settings_panel.gd")
const InfoPanelScript := preload("res://scripts/ui/info_panel.gd")
const SocialLinksScript := preload("res://scripts/ui/social_links.gd")
const LobbyOverlayScript := preload("res://scripts/ui/lobby_overlay.gd")
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")
const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")
const FracturedBuildingScript := preload("res://scripts/world/fractured_building.gd")
const AppUpdaterScript := preload("res://scripts/ui/app_updater.gd")

const SLIDE_OFF_X := -580.0
const CITY_SCENE := "res://scenes/world/city.tscn"
const GITHUB_ICON_PATH := "res://assets/ui/icons/github.svg"
const DISCORD_ICON_PATH := "res://assets/ui/icons/discord.svg"

const CHARACTER_MODELS: Dictionary = {
	"cyt": "res://assets/models/characters/Cyt/Animation/Cyt_Run.glb",
	"john": "res://assets/models/characters/JohnMa/JohnMa.glb",
	"kaho": "res://assets/models/characters/Kaho/Kaho.glb",
	"paksum": "res://assets/models/characters/Paksum/Pakzi.glb",
	"fulk": "res://assets/models/characters/Fulk/Fulk.glb",
	"yoga": "res://assets/models/characters/Yoga/Untitled #17.glb",
	"boatship": "res://assets/models/characters/Boatship/boatship.glb",
	"dustin": "res://assets/models/characters/Dustice/dustin.glb",
	"banana": "res://assets/models/characters/Banana Man/Banana Man.glb",
}

@onready var _char_anchor: Node3D = $CharacterAnchor
@onready var _camera: Camera3D = $TitleCamera
@onready var _theme_root: Control = $UI/ThemeRoot
@onready var _title_label: Label = $UI/ThemeRoot/LeftColumn/TitleLabel
@onready var _main_buttons: VBoxContainer = $UI/ThemeRoot/LeftColumn/MenuStage/MenuButtons
@onready var _play_buttons: VBoxContainer = $UI/ThemeRoot/LeftColumn/MenuStage/PlayButtons
@onready var _play_btn: Button = $UI/ThemeRoot/LeftColumn/MenuStage/MenuButtons/PlayButton
@onready var _settings_btn: Button = $UI/ThemeRoot/LeftColumn/MenuStage/MenuButtons/SettingsButton
@onready var _quit_btn: Button = $UI/ThemeRoot/LeftColumn/MenuStage/MenuButtons/QuitButton
@onready var _campaign_btn: Button = $UI/ThemeRoot/LeftColumn/MenuStage/PlayButtons/CampaignButton
@onready var _create_room_btn: Button = $UI/ThemeRoot/LeftColumn/MenuStage/PlayButtons/CreateRoomButton
@onready var _join_room_btn: Button = $UI/ThemeRoot/LeftColumn/MenuStage/PlayButtons/JoinRoomButton
@onready var _training_btn: Button = $UI/ThemeRoot/LeftColumn/MenuStage/PlayButtons/TrainingButton
@onready var _back_btn: Button = $UI/ThemeRoot/LeftColumn/MenuStage/PlayButtons/BackButton
@onready var _info_btn: Button = $UI/ThemeRoot/InfoButton
@onready var _github_btn: Button = $UI/ThemeRoot/GithubButton
@onready var _discord_btn: Button = $UI/ThemeRoot/DiscordButton
@onready var _version_label: Label = $UI/ThemeRoot/VersionLabel
@onready var _modal_backdrop: ColorRect = $UI/ThemeRoot/ModalBackdrop
@onready var _modal_center: CenterContainer = $UI/ThemeRoot/ModalCenter

var _settings_panel: PanelContainer = null
var _info_panel: PanelContainer = null
var _lobby_overlay: Control
var _city: Node3D = null
var _city_loading: bool = false
var _current_char_id: String = "cyt"
var _base_yaw: float = -0.40
var _time: float = 0.0
var _slide_tween: Tween = null
var _toast: Label = null
var _toast_tween: Tween = null
var _app_updater: Node = null
var _update_btn: Button = null


func _ready() -> void:
	# Back on the title screen: any solo training session is over.
	if has_node("/root/NetSession") and NetSession.has_method("end_solo"):
		NetSession.end_solo()
	# The custom in-game cursor must exist on the title too (fresh boot).
	GameCursorScript.ensure(get_tree())
	GameCursorScript.release()
	SettingsPanelScript.apply_saved_graphics(get_tree())
	SettingsPanelScript.apply_saved_audio()
	# Returning from a match (leave / room master left) lands here: make sure
	# the menu theme plays again instead of the combat / victory track.
	Music.play_menu()
	_start_city_background()
	if _camera != null:
		_camera.look_at(Vector3(-0.05, 1.38, 28.9), Vector3.UP)
	_spawn_random_character()
	_setup_ui()
	# An unexpected disconnect while in a room lands here (GameMode routes
	# through the loading screen): tell the player the room was lost.
	if has_node("/root/NetSession") and NetSession.has_method("consume_notice") and _lobby_overlay != null:
		var notice := str(NetSession.consume_notice())
		if notice != "" and _lobby_overlay.has_method("show_notice"):
			_lobby_overlay.call("show_notice", notice)


## The city backdrop is by far the heaviest part of the title screen (thousands
## of nodes). `_ready` only builds the light UI shell and never waits for the
## city: the scene is loaded synchronously two frames later, so the menu paints
## first and then the backdrop appears. (It used to be an embedded instance in
## title_screen.tscn, which made every title load pay for the whole city up
## front. load_threaded_request() was tried, but Godot cannot compile a scene's
## scripts on a worker thread — the first load printed "Parse Error: Failed"
## and silently dropped the city, so it was reverted to a deferred sync load.)
func _start_city_background() -> void:
	if _city != null or _city_loading:
		return
	_city_loading = true
	_load_city_deferred()


func _load_city_deferred() -> void:
	await get_tree().process_frame
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if not is_inside_tree():
		return
	_city_loading = false
	_add_city_background(load(CITY_SCENE) as PackedScene)


func _add_city_background(packed: PackedScene) -> void:
	if _city != null or packed == null:
		return
	# The title backdrop never needs physics: skip every shard collider build
	# (the slowest part of building the city — ~2.5k colliders on Web) while
	# the backdrop enters the tree, then restore the flag for the match.
	var prev_build: bool = FracturedBuildingScript.build_colliders
	FracturedBuildingScript.build_colliders = false
	_city = packed.instantiate() as Node3D
	if _city != null:
		_city.name = "City"
		add_child(_city)
	FracturedBuildingScript.build_colliders = prev_build
	if _city == null:
		return
	_strip_title_city_colliders()


func _strip_title_city_colliders() -> void:
	if _city == null:
		return
	for body in _city.find_children("ShardCollider", "StaticBody3D", true, false):
		body.queue_free()


func _process(delta: float) -> void:
	_time += delta
	if _char_anchor != null:
		_char_anchor.rotation.y = _base_yaw + sin(_time * 1.1) * 0.12


func get_lobby_overlay() -> Control:
	return _lobby_overlay


func _spawn_random_character() -> void:
	var ids := CHARACTER_MODELS.keys()
	_set_preview_character(ids[randi() % ids.size()])


func _set_preview_character(char_id: String) -> void:
	if not CHARACTER_MODELS.has(char_id):
		return
	_current_char_id = char_id
	for child in _char_anchor.get_children():
		child.queue_free()
	var path: String = CHARACTER_MODELS[char_id]
	if ResourceLoader.exists(path):
		var packed: PackedScene = load(path)
		if packed != null:
			_char_anchor.add_child(packed.instantiate())
	_char_anchor.scale = Vector3.ONE * 1.75
	_base_yaw = _char_anchor.rotation.y


func _setup_ui() -> void:
	UiStyle.style_label(_title_label, 108, Color.WHITE, 24)

	UiStyle.style_button(_play_btn, Color(0.22, 0.76, 0.34), 40, 12)
	UiStyle.style_button(_settings_btn, Color(0.22, 0.56, 0.92), 38, 12)
	UiStyle.style_button(_quit_btn, Color(0.88, 0.28, 0.28), 38, 12)

	UiStyle.style_button(_campaign_btn, Color(0.16, 0.62, 0.68), 34, 11)
	UiStyle.style_button(_create_room_btn, Color(0.22, 0.76, 0.34), 34, 11)
	UiStyle.style_button(_join_room_btn, Color(0.22, 0.56, 0.92), 34, 11)
	UiStyle.style_button(_training_btn, Color(0.95, 0.62, 0.14), 34, 11)
	UiStyle.style_button(_back_btn, Color(0.88, 0.28, 0.28), 26, 9)

	# Row of small utility buttons, right to left: GitHub icon | Discord icon | !
	# (The controls list lives in SETTINGS > CONTROLS and the pause menu.)
	UiStyle.style_button(_info_btn, Color(0.22, 0.56, 0.92), 34, 10)
	UiStyle.style_button(_github_btn, Color(0.30, 0.35, 0.47), 17, 8)
	UiStyle.style_button(_discord_btn, Color(0.36, 0.40, 0.86), 17, 8)
	_setup_icon_button(_github_btn, GITHUB_ICON_PATH)
	_setup_icon_button(_discord_btn, DISCORD_ICON_PATH)

	# Version tag in the bottom-left corner. Patch notes live on "!".
	_version_label.text = InfoPanelScript.version_short()
	_version_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	UiStyle.style_label(_version_label, 30, Color(0.93, 0.95, 0.99), 10)

	if OS.has_feature("web"):
		_quit_btn.visible = false
	_setup_updater()

	_play_buttons.visible = false
	_play_buttons.position.x = SLIDE_OFF_X

	_play_btn.pressed.connect(func() -> void: _slide_menu(_main_buttons, _play_buttons))
	_back_btn.pressed.connect(func() -> void: _slide_menu(_play_buttons, _main_buttons))
	_settings_btn.pressed.connect(_on_settings_pressed)
	_quit_btn.pressed.connect(_on_quit_pressed)
	_info_btn.pressed.connect(_on_info_pressed)
	_github_btn.pressed.connect(func() -> void: SocialLinksScript.open_github())
	_discord_btn.pressed.connect(_on_discord_pressed)
	_campaign_btn.pressed.connect(_on_campaign_pressed)
	_create_room_btn.pressed.connect(func() -> void: _lobby_overlay.open_create_room(_current_char_id))
	_join_room_btn.pressed.connect(func() -> void: _lobby_overlay.open_join_room(_current_char_id))
	_training_btn.pressed.connect(_on_training_pressed)

	# Settings / Info panels are built on first use (see
	# _ensure_settings_panel / _ensure_info_panel)
	# so the title's first frame stays light.
	_lobby_overlay = LobbyOverlayScript.new()
	_lobby_overlay.character_selected.connect(_set_preview_character)
	_theme_root.add_child(_lobby_overlay)

	_close_modals()


func _setup_updater() -> void:
	# Desktop app only: a small UPDATE button above the version tag, shown when
	# GitHub publishes a newer release. The web build always runs the latest
	# uploaded pages and the editor cannot swap itself.
	if OS.has_feature("web") or OS.has_feature("editor"):
		return
	_update_btn = Button.new()
	_update_btn.name = "UpdateButton"
	_update_btn.text = "CHECKING FOR UPDATES..."
	_update_btn.visible = false
	_update_btn.position = Vector2(32.0, 594.0)
	_update_btn.size = Vector2(448.0, 46.0)
	_update_btn.focus_mode = Control.FOCUS_NONE
	_update_btn.mouse_filter = Control.MOUSE_FILTER_STOP
	UiStyle.style_button(_update_btn, Color(0.95, 0.72, 0.16), 18, 9)
	_update_btn.pressed.connect(_on_update_pressed)
	_theme_root.add_child(_update_btn)
	_app_updater = AppUpdaterScript.new()
	_app_updater.name = "AppUpdater"
	add_child(_app_updater)
	_app_updater.update_available.connect(_on_update_available)
	_app_updater.status.connect(_on_update_status)
	_app_updater.update_prepared.connect(_on_update_prepared)
	_app_updater.update_failed.connect(_on_update_failed)
	_app_updater.up_to_date.connect(_on_update_up_to_date)
	_app_updater.check_for_update()


func _on_update_available(version: String) -> void:
	if _update_btn == null:
		return
	_update_btn.text = "UPDATE AVAILABLE: v%s  -  CLICK TO INSTALL" % version
	_update_btn.disabled = false
	_update_btn.visible = true


func _on_update_pressed() -> void:
	if _app_updater == null or _update_btn == null:
		return
	_update_btn.disabled = true
	_update_btn.text = "STARTING UPDATE..."
	_app_updater.call("start")


func _on_update_status(text: String, progress: float) -> void:
	if _update_btn == null:
		return
	var t := text
	if progress >= 0.0:
		t = "%s  %d%%" % [text, int(round(progress * 100.0))]
	_update_btn.text = t
	_update_btn.disabled = true
	_update_btn.visible = true


func _on_update_prepared(version: String) -> void:
	if _app_updater == null:
		return
	if _update_btn != null:
		_update_btn.text = "INSTALLING v%s  -  RESTARTING..." % version
	_app_updater.call("apply_and_quit")


func _on_update_failed(reason: String) -> void:
	if _update_btn == null:
		return
	_update_btn.text = "UPDATE FAILED - CLICK TO RETRY"
	_update_btn.disabled = false
	_update_btn.visible = true
	_show_toast("UPDATE FAILED: " + reason.to_upper())


func _on_update_up_to_date() -> void:
	if _update_btn != null:
		_update_btn.visible = false


func _slide_menu(outgoing: Control, incoming: Control) -> void:
	if _slide_tween != null and _slide_tween.is_valid():
		_slide_tween.kill()
	incoming.visible = true
	incoming.position.x = SLIDE_OFF_X
	_slide_tween = create_tween()
	_slide_tween.tween_property(outgoing, "position:x", SLIDE_OFF_X, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	_slide_tween.tween_callback(func() -> void: outgoing.visible = false)
	_slide_tween.tween_property(incoming, "position:x", 0.0, 0.26).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _on_training_pressed() -> void:
	# Solo training: play main.tscn offline (no room / server) with the previewed
	# character. Enter through the loading screen so the city gets its load
	# transition like the first boot does.
	NetSession.start_solo(_current_char_id)
	Music.play_combat()
	LoadingScreenScript.load_scene(get_tree(), "res://scenes/main.tscn")


func _on_campaign_pressed() -> void:
	# v2.0 solo campaign: open the chapter map (stages / upgrade tree / hero).
	var c: Node = get_node_or_null("/root/Campaign")
	if c != null and c.has_method("end_stage"):
		c.call("end_stage")
	LoadingScreenScript.load_scene(get_tree(), "res://scenes/ui/campaign_map.tscn")


func _on_settings_pressed() -> void:
	_ensure_settings_panel()
	_modal_backdrop.visible = true
	_modal_center.visible = true
	if _info_panel != null:
		_info_panel.visible = false
	_settings_panel.visible = true


func _on_info_pressed() -> void:
	_ensure_info_panel()
	_modal_backdrop.visible = true
	_modal_center.visible = true
	if _settings_panel != null:
		_settings_panel.visible = false
	_info_panel.visible = true


func _ensure_settings_panel() -> void:
	if _settings_panel != null and is_instance_valid(_settings_panel):
		return
	_settings_panel = SettingsPanelScript.new()
	_settings_panel.visible = false
	_settings_panel.closed.connect(_close_modals)
	_modal_center.add_child(_settings_panel)


func _ensure_info_panel() -> void:
	if _info_panel != null and is_instance_valid(_info_panel):
		return
	_info_panel = InfoPanelScript.new()
	_info_panel.visible = false
	_info_panel.closed.connect(_close_modals)
	_modal_center.add_child(_info_panel)


func _on_quit_pressed() -> void:
	get_tree().quit()


func _close_modals() -> void:
	_modal_backdrop.visible = false
	_modal_center.visible = false
	if _settings_panel != null:
		_settings_panel.visible = false
	if _info_panel != null:
		_info_panel.visible = false


## Icon-only square button (Discord / GitHub logos): white SVG mark centred on
## the coloured rounded box.
func _setup_icon_button(btn: Button, icon_path: String) -> void:
	btn.text = ""
	if ResourceLoader.exists(icon_path):
		btn.icon = load(icon_path) as Texture2D
	btn.expand_icon = true
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
	btn.add_theme_constant_override("icon_max_width", 40)


func _on_discord_pressed() -> void:
	if SocialLinksScript.DISCORD_INVITE_URL != "":
		SocialLinksScript.open_discord()
	else:
		_show_toast("DISCORD LINK COMING SOON")


func _ensure_toast() -> void:
	if _toast != null and is_instance_valid(_toast):
		return
	_toast = Label.new()
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast.anchor_left = 0.5
	_toast.anchor_right = 0.5
	_toast.anchor_top = 1.0
	_toast.anchor_bottom = 1.0
	_toast.offset_left = -320.0
	_toast.offset_top = -156.0
	_toast.offset_right = 320.0
	_toast.offset_bottom = -108.0
	_toast.visible = false
	UiStyle.style_label(_toast, 20, Color(1.0, 0.86, 0.38), 8)
	_theme_root.add_child(_toast)


func _show_toast(text: String) -> void:
	_ensure_toast()
	_toast.text = text
	_toast.visible = true
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(2.4)
	_toast_tween.tween_callback(func() -> void: _toast.visible = false)
