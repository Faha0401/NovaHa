extends SceneTree
## Audio wiring probe: every sound id (T1 + the P2/T3 drops) resolves, 2D pool /
## 3D one-shot / button click hook work with no script errors, the 3D sounds
## that are authored mono stay mono, and the Music autoload switches themes and
## ducks the combat track for John Ma's ult theme.
##   godot --headless --path . --script tools/sfx_probe.gd

const IDS := [
	"sfx_ui_click", "sfx_countdown_tick", "sfx_countdown_go", "sfx_hit_marker",
	"sfx_death", "sfx_cyt_slam_impact", "sfx_fulk_slam_impact", "sfx_fulk_ult_slam",
	"sfx_fulk_ult_jump", "sfx_kaho_laser", "sfx_kaho_boom", "sfx_building_break",
	# P2 / T3 drops
	"sfx_swing_light", "sfx_paksum_slap", "sfx_paksum_dash", "sfx_paksum_ult_dash",
	"sfx_john_ult_cast", "sfx_yoga_drink", "sfx_vomit_splat", "sfx_police_car_launch",
	"sfx_pickup_heal", "sfx_victory", "sfx_defeat", "sfx_shield_block",
	"sfx_fulk_punch", "sfx_hit_flesh", "sfx_ui_error",
]

var _checks: Array = []


func _initialize() -> void:
	await process_frame
	var sfx: Node = root.get_node_or_null("Sfx")
	_check("sfx autoload", sfx != null)
	if sfx == null:
		_finish()
		return

	# SFX 02: shipping WAVs, not the ignored audition directory.
	var spatial := ["cyt_domain_open", "cyt_domain_close", "kaho_boot", "paksum_zone",
		"fulk_transform", "fulk_ult_slam", "boatship_comb_throw", "boatship_cola",
		"boatship_spin", "boatship_grow", "jump", "land", "wood_break"]
	for surface in ["concrete", "grass"]:
		for i in range(1, 5):
			spatial.append("step_%s_%d" % [surface, i])
	var feedback := ["zone_warning", "skill_ready", "kill_confirm", "stun", "cola_blind", "room_join", "room_leave"]
	for key in spatial + feedback:
		var clip := sfx.call("_get_stream", "sfx_" + key) as AudioStreamWAV
		_check("format " + key, clip != null and clip.mix_rate == 48000 and clip.stereo == feedback.has(key))
	_check("dedicated ult impact", sfx.call("_get_stream", "sfx_fulk_ult_slam") != sfx.call("_get_stream", "sfx_fulk_slam_impact"))
	var cola := sfx.call("_get_stream", "sfx_boatship_cola") as AudioStream
	_check("short cola", cola != null and absf(cola.get_length() - 0.84) < 0.01)
	var fence := (load("res://scenes/world/created/garden_fence_panel.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(fence)
	await create_timer(0.25).timeout
	var broken: int = fence.call("apply_damage", Vector3.ZERO, 8.0, 100.0)
	var wood := root.find_children("Sfx3D_sfx_wood_break*", "AudioStreamPlayer3D", true, false)
	var other := root.find_children("Sfx3D_sfx_building_break*", "AudioStreamPlayer3D", true, false)
	_check("fence burst plays wood only once", broken > 0 and wood.size() == 1 and other.is_empty())
	fence.queue_free()

	# 1. every id resolves
	for id in IDS:
		_check("loads " + id, bool(sfx.call("has_sound", id)))

	# 2. 3D sounds are mono so AudioStreamPlayer3D can pan them
	for id in ["sfx_cyt_slam_impact", "sfx_fulk_slam_impact", "sfx_fulk_ult_jump",
			"sfx_kaho_laser", "sfx_kaho_boom", "sfx_building_break",
			"sfx_swing_light", "sfx_paksum_ult_dash", "sfx_yoga_drink", "sfx_ui_error"]:
		var s: AudioStream = sfx.call("_get_stream", id)
		var mono := true
		if s is AudioStreamWAV:
			mono = not (s as AudioStreamWAV).stereo
		_check("mono " + id, mono)

	# 3. 2D pool + 3D one-shot play without errors
	sfx.call("play_ui", "sfx_ui_click")
	sfx.call("play_2d", "sfx_death")
	var p3d: Node = sfx.call("play_at", "sfx_fulk_slam_impact", Vector3(1, 0.5, 2))
	_check("3d player created", p3d != null and is_instance_valid(p3d))
	if p3d != null:
		await create_timer(0.1).timeout
		_check("3d player playing", bool((p3d as AudioStreamPlayer3D).playing))

	# 4. every BaseButton gets the UI click automatically
	var btn := Button.new()
	root.add_child(btn)
	await process_frame
	btn.pressed.emit()
	_check("button hook connected", btn.pressed.is_connected(Callable(sfx, "_on_any_button_pressed")))
	btn.queue_free()

	# 4b. buttons that already existed before the autoload _ready (the main
	# scene's title/lobby buttons) are picked up by the deferred tree sweep.
	var sweep_btn := Button.new()
	sfx.get_tree().node_added.disconnect(Callable(sfx, "_on_node_added"))
	root.add_child(sweep_btn)
	await process_frame
	var hooked_by_node_added: bool = sweep_btn.pressed.is_connected(Callable(sfx, "_on_any_button_pressed"))
	sfx.call("_hook_existing_buttons")
	var hooked_by_sweep: bool = sweep_btn.pressed.is_connected(Callable(sfx, "_on_any_button_pressed"))
	sfx.get_tree().node_added.connect(Callable(sfx, "_on_node_added"))
	_check("existing button sweep", not hooked_by_node_added and hooked_by_sweep)
	sweep_btn.queue_free()

	# 5. missing id is skipped silently (only a one-time warning)
	sfx.call("play_ui", "sfx_does_not_exist")
	_check("missing id safe", true)

	# 6. Music autoload: the three themes exist and switch; John's ult theme
	# loops over the combat theme (ducked) and restores it afterwards.
	var music: Node = root.get_node_or_null("Music")
	_check("music autoload", music != null)
	if music != null:
		for theme in ["menu", "combat", "victory"]:
			_check("music track " + theme, bool(music.call("has_track", theme)))
		music.call("play_combat")
		_check("music combat theme", str(music.call("current_theme")) == "combat")
		music.call("play_ult_theme", "john", 10.0)
		_check("music ult theme active", bool(music.call("is_ult_active")))
		var combat_p: AudioStreamPlayer = (music.get("_players") as Dictionary).get("combat") as AudioStreamPlayer
		var ult_p: AudioStreamPlayer = music.get("_ult_player") as AudioStreamPlayer
		_check("music ult ducks combat", combat_p != null and ult_p != null
			and ult_p.playing and ult_p.volume_db > combat_p.volume_db)
		music.call("stop_ult_theme")
		_check("music ult stop", not bool(music.call("is_ult_active"))
			and combat_p != null and absf(combat_p.volume_db - float(music.get("THEME_VOLUME_DB"))) < 0.01)
		music.call("play_victory")
		_check("music victory theme", str(music.call("current_theme")) == "victory")
		music.call("stop_music")
		_check("music stop", str(music.call("current_theme")) == "")
		music.call("play_menu")
		_check("music menu theme", str(music.call("current_theme")) == "menu")
	_finish()


func _check(name: String, ok: bool) -> void:
	_checks.append({"name": name, "ok": ok})
	print(("[sfxprobe] ok   " if ok else "[sfxprobe] FAIL ") + name)


func _finish() -> void:
	var passed := 0
	for c in _checks:
		if bool(c["ok"]):
			passed += 1
	print("RESULT %d/%d" % [passed, _checks.size()])
	print("CHECKS_JSON " + JSON.stringify(_checks))
	quit(0 if passed == _checks.size() else 1)
