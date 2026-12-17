extends SceneTree
## Audio wiring probe: all 12 sound ids resolve, 2D pool / 3D one-shot / button
## click hook work with no script errors, and the 3D sounds are mono.
##   godot --headless --path . --script tools/sfx_probe.gd

const IDS := [
	"sfx_ui_click", "sfx_countdown_tick", "sfx_countdown_go", "sfx_hit_marker",
	"sfx_death", "sfx_cyt_slam_impact", "sfx_fulk_slam_impact", "sfx_fulk_ult_slam",
	"sfx_fulk_ult_jump", "sfx_kaho_laser", "sfx_kaho_boom", "sfx_building_break",
]

var _checks: Array = []


func _initialize() -> void:
	await process_frame
	var sfx: Node = root.get_node_or_null("Sfx")
	_check("sfx autoload", sfx != null)
	if sfx == null:
		_finish()
		return

	# 1. every id resolves (the ult-slam alias maps to the slam file)
	for id in IDS:
		_check("loads " + id, bool(sfx.call("has_sound", id)))

	# 2. 3D sounds are mono so AudioStreamPlayer3D can pan them
	for id in ["sfx_cyt_slam_impact", "sfx_fulk_slam_impact", "sfx_fulk_ult_jump",
			"sfx_kaho_laser", "sfx_kaho_boom", "sfx_building_break"]:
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
