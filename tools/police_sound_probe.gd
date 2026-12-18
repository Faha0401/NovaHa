extends SceneTree
## Police car audio probe (task-4): the siren is a real positional 3D sound
## riding on the car, for local and remote/cosmetic copies alike.
##   godot --headless --path . --script tools/police_sound_probe.gd

const CAR_SCENE := "res://scenes/vehicles/police_car.tscn"
const SIREN_WAV := "res://assets/audio/sfx/sfx_police_siren.wav"
const LAUNCH_WAV := "res://assets/audio/sfx/sfx_police_car_launch.wav"
const SIREN_ID := "sfx_police_siren"
const LAUNCH_ID := "sfx_police_car_launch"
# Mirrors the defaults exported by scripts/vehicles/police_car.gd.
const WANT_UNIT_SIZE := 5.0
const WANT_MAX_DISTANCE := 65.0
const WANT_VOLUME_DB := -7.0
const WANT_CUTOFF_HZ := 4000.0
const WANT_FILTER_DB := -20.0
const WANT_HEIGHT := 1.15

var _checks: Array = []


func _initialize() -> void:
	await process_frame
	var sfx: Node = root.get_node_or_null("Sfx")
	_check("Sfx autoload", sfx != null)
	if sfx == null:
		_finish()
		return

	# ---- 1. the two WAVs ---------------------------------------------------
	var siren := load(SIREN_WAV) as AudioStreamWAV
	_check("siren wav loads as AudioStreamWAV", siren != null)
	if siren != null:
		_check("siren 48 kHz mono", siren.mix_rate == 48000 and not siren.stereo)
		_check("siren length 2.40 s (got %.3f)" % siren.get_length(), absf(siren.get_length() - 2.4) < 0.01)
		_check("siren imported as forward loop", siren.loop_mode == AudioStreamWAV.LOOP_FORWARD)
		var siren_frames := int(round(siren.get_length() * float(siren.mix_rate)))
		# The importer writes loop_end = frames - 1; accept frames-1..frames.
		_check("siren loop spans whole clip (0..%d of %d)" % [siren.loop_end, siren_frames], siren.loop_begin == 0
			and siren.loop_end >= siren_frames - 1 and siren.loop_end <= siren_frames)
	var launch := load(LAUNCH_WAV) as AudioStreamWAV
	_check("launch wav loads as AudioStreamWAV", launch != null)
	if launch != null:
		_check("launch 48 kHz mono", launch.mix_rate == 48000 and not launch.stereo)
		_check("launch length 1.10 s (got %.3f)" % launch.get_length(), absf(launch.get_length() - 1.1) < 0.01)
		_check("launch is one-shot", launch.loop_mode == AudioStreamWAV.LOOP_DISABLED)
	_check("Sfx has_sound sfx_police_siren", bool(sfx.call("has_sound", SIREN_ID)))
	_check("Sfx has_sound sfx_police_car_launch", bool(sfx.call("has_sound", LAUNCH_ID)))
	_check("Sfx.get_stream shares the siren stream", sfx.call("get_stream", SIREN_ID) == siren)

	# as_loop() makes a non-looping WAV loop over its full length.
	var tmp := AudioStreamWAV.new()
	tmp.format = AudioStreamWAV.FORMAT_16_BITS
	tmp.mix_rate = 48000
	tmp.stereo = false
	var tmp_bytes := PackedByteArray()
	tmp_bytes.resize(9600)  # 4800 mono 16-bit frames = 0.1 s
	tmp.data = tmp_bytes
	var looped := sfx.call("as_loop", tmp) as AudioStreamWAV
	_check("as_loop enables forward loop over whole clip", looped == tmp
		and looped.loop_mode == AudioStreamWAV.LOOP_FORWARD and looped.loop_begin == 0
		and looped.loop_end >= 4799 and looped.loop_end <= 4800)

	# ---- 2. Sfx.play_at is genuinely positional -----------------------------
	var probe_pos := Vector3(35.0, 0.0, -20.0)
	var p3d := sfx.call("play_at", LAUNCH_ID, probe_pos, -6.0, 1.0, 5.0, 60.0) as AudioStreamPlayer3D
	_check("play_at returns AudioStreamPlayer3D", p3d != null)
	if p3d != null:
		await process_frame
		_check("play_at uses SFX bus + inverse distance", p3d.bus == &"SFX"
			and p3d.attenuation_model == AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE)
		_check("play_at applies unit_size/max_distance", is_equal_approx(p3d.unit_size, 5.0)
			and is_equal_approx(p3d.max_distance, 60.0))
		_check("play_at places player at pos (distance %.3f)" % p3d.global_position.distance_to(probe_pos),
			p3d.global_position.distance_to(probe_pos) < 0.01)
		_check("play_at is playing", p3d.playing)
		p3d.queue_free()
	await process_frame

	# ---- 3. local car: siren player exists and is configured ---------------
	var car_scene := load(CAR_SCENE) as PackedScene
	_check("police_car.tscn loads", car_scene != null)
	if car_scene == null:
		_finish()
		return
	var car := car_scene.instantiate() as Node3D
	root.add_child(car)
	await process_frame
	await process_frame
	var siren_player := car.get_node_or_null("Siren") as AudioStreamPlayer3D
	_check("car has AudioStreamPlayer3D child 'Siren'", siren_player != null)
	if siren_player == null:
		car.queue_free()
		_finish()
		return
	_check("siren uses the looping siren wav", siren_player.stream is AudioStreamWAV
		and (siren_player.stream as AudioStreamWAV).loop_mode == AudioStreamWAV.LOOP_FORWARD
		and (siren_player.stream as AudioStreamWAV).mix_rate == 48000
		and not (siren_player.stream as AudioStreamWAV).stereo)
	_check("siren on SFX bus", siren_player.bus == &"SFX")
	_check("siren attenuation = inverse distance", siren_player.attenuation_model == AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE)
	_check("siren unit_size %.1f" % siren_player.unit_size, is_equal_approx(siren_player.unit_size, WANT_UNIT_SIZE))
	_check("siren max_distance %.1f" % siren_player.max_distance, is_equal_approx(siren_player.max_distance, WANT_MAX_DISTANCE))
	_check("siren panning_strength 1.0", is_equal_approx(siren_player.panning_strength, 1.0))
	_check("siren distance low-pass %.0f Hz / %.0f dB" % [siren_player.attenuation_filter_cutoff_hz, siren_player.attenuation_filter_db],
		is_equal_approx(siren_player.attenuation_filter_cutoff_hz, WANT_CUTOFF_HZ)
		and is_equal_approx(siren_player.attenuation_filter_db, WANT_FILTER_DB))
	_check("siren doppler tracks physics", siren_player.doppler_tracking == AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP)
	_check("siren sits %.2f m above the car" % siren_player.position.y, is_equal_approx(siren_player.position.y, WANT_HEIGHT))
	_check("siren silent before launch", not siren_player.playing)

	# ---- 4. launch: siren starts, rides the car, whoop at spawn ------------
	var spawn := car.global_position
	car.call("launch", Vector3(1.0, 0.0, 0.0))
	await process_frame
	_check("siren playing after launch", siren_player.playing)
	_check("siren mixed at %.1f dB" % siren_player.volume_db, is_equal_approx(siren_player.volume_db, WANT_VOLUME_DB))
	_check("siren rides at car + (0, %.2f, 0)" % WANT_HEIGHT,
		siren_player.global_position.distance_to(car.global_position + Vector3(0.0, WANT_HEIGHT, 0.0)) < 0.001)
	var whoops := root.find_children("Sfx3D_" + LAUNCH_ID + "*", "AudioStreamPlayer3D", true, false)
	_check("spawn whoop burst plays (3D) at spawn", whoops.size() >= 1
		and (whoops[0] as AudioStreamPlayer3D).global_position.distance_to(spawn + Vector3(0.0, 1.0, 0.0)) < 0.01)

	var car0: Vector3 = car.global_position
	var siren0: Vector3 = siren_player.global_position
	var whoop0: Vector3 = (whoops[0] as AudioStreamPlayer3D).global_position if whoops.size() >= 1 else Vector3.ZERO
	for i in range(10):
		await physics_frame
	var car_moved: float = car.global_position.distance_to(car0)
	var siren_moved: float = siren_player.global_position.distance_to(siren0)
	_check("car drives during probe (%.2f m in 10 physics frames)" % car_moved, car_moved > 2.0)
	_check("siren moves with the car (%.2f m, car %.2f m)" % [siren_moved, car_moved],
		siren_moved > 2.0 and absf(siren_moved - car_moved) < 0.01)
	_check("siren tracks car exactly",
		siren_player.global_position.distance_to(car.global_position + Vector3(0.0, WANT_HEIGHT, 0.0)) < 0.001)
	_check("siren is no longer at the spawn point (%.1f m away)" % siren_player.global_position.distance_to(spawn + Vector3(0.0, WANT_HEIGHT, 0.0)),
		siren_player.global_position.distance_to(spawn) > 2.0)
	if whoops.size() >= 1 and is_instance_valid(whoops[0]):
		_check("spawn whoop stays at spawn", (whoops[0] as AudioStreamPlayer3D).global_position.distance_to(whoop0) < 0.01)

	# ---- 5. finish: siren fades, car frees, nothing left behind ------------
	var min_vol := 999.0
	var frames := 0
	while is_instance_valid(car) and frames < 600:
		await physics_frame
		frames += 1
		if is_instance_valid(siren_player):
			min_vol = minf(min_vol, siren_player.volume_db)
	_check("car freed after travel+%d physics frames" % frames, not is_instance_valid(car))
	_check("siren faded out before free (min volume %.1f dB)" % min_vol, min_vol < -10.0)
	_check("no Siren player left after finish", root.find_children("Siren", "AudioStreamPlayer3D", true, false).is_empty())
	await process_frame

	# ---- 6. mid-drive free stops the siren --------------------------------
	var car2 := car_scene.instantiate() as Node3D
	root.add_child(car2)
	car2.global_position = Vector3(-10.0, 0.0, 5.0)
	car2.call("launch", Vector3(0.0, 0.0, -1.0))
	await physics_frame
	await physics_frame
	var siren2 := car2.get_node_or_null("Siren") as AudioStreamPlayer3D
	_check("second car siren playing", siren2 != null and siren2.playing)
	car2.queue_free()
	await process_frame
	await process_frame
	_check("mid-drive free stops/frees the siren", siren2 == null or not is_instance_valid(siren2) or not siren2.playing)
	_check("no Siren player left after mid-drive free", root.find_children("Siren", "AudioStreamPlayer3D", true, false).is_empty())

	# ---- 7. remote/cosmetic car via net_game._apply_fx("car") -------------
	# net_game instantiates police_car.tscn, sets cosmetic, adds it and calls
	# launch() - the same script must give remote cars the same siren.
	var ngscr := load("res://scripts/net/net_game.gd") as Script
	_check("net_game.gd loads", ngscr != null)
	if ngscr != null:
		var cont := Node3D.new()
		cont.name = "PoliceProbeRemoteFx"
		root.add_child(cont)
		var ng: Node = ngscr.new()
		ng.name = "ProbeNetGame"
		cont.add_child(ng)
		await process_frame
		var fx_pos := Vector3(20.0, 0.5, 20.0)
		ng.call("_apply_fx", 1, "car", {"p": fx_pos, "d": Vector3(0.0, 0.0, -1.0)})
		await process_frame
		await process_frame
		var rs_list := cont.find_children("Siren", "AudioStreamPlayer3D", true, false)
		_check("remote cosmetic car has a siren player", rs_list.size() == 1)
		if rs_list.size() == 1:
			var rs := rs_list[0] as AudioStreamPlayer3D
			var rcar := rs.get_parent() as Node3D
			_check("remote car flagged cosmetic", rcar != null and bool(rcar.get("cosmetic")))
			_check("remote car no damage action id", rcar != null and int(rcar.get("_action_id")) == 0)
			_check("remote siren playing", rs.playing)
			_check("remote siren positional config", rs.bus == &"SFX"
				and rs.attenuation_model == AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
				and is_equal_approx(rs.unit_size, WANT_UNIT_SIZE)
				and is_equal_approx(rs.max_distance, WANT_MAX_DISTANCE)
				and is_equal_approx(rs.panning_strength, 1.0)
				and (rs.stream is AudioStreamWAV and (rs.stream as AudioStreamWAV).loop_mode == AudioStreamWAV.LOOP_FORWARD))
			var rs0 := rs.global_position
			var rc0 := rcar.global_position
			for i in range(6):
				await physics_frame
			_check("remote siren drives with the car (%.2f m)" % rs.global_position.distance_to(rs0),
				rs.global_position.distance_to(rs0) > 1.5
				and rcar.global_position.distance_to(rc0) > 1.5
				and rs.global_position.distance_to(rcar.global_position + Vector3(0.0, WANT_HEIGHT, 0.0)) < 0.001)
		# Wait for the remote car to finish and free itself.
		var rframes := 0
		while rframes < 600 and not cont.find_children("Siren", "AudioStreamPlayer3D", true, false).is_empty():
			await physics_frame
			rframes += 1
		_check("remote car finished and its siren is gone (%d frames)" % rframes, rframes < 600)
		cont.queue_free()
		await process_frame
		await process_frame
		_check("no Siren player left after remote container free", root.find_children("Siren", "AudioStreamPlayer3D", true, false).is_empty())

	# Give the audio server a moment to retire the last stopped playback so the
	# probe exits as cleanly as the existing sfx_probe does.
	await create_timer(0.35).timeout
	_finish()


func _check(name: String, ok: bool) -> void:
	_checks.append({"name": name, "ok": ok})
	print(("[policesfx] ok   " if ok else "[policesfx] FAIL ") + name)


func _finish() -> void:
	var passed := 0
	for c in _checks:
		if bool(c["ok"]):
			passed += 1
	print("RESULT %d/%d" % [passed, _checks.size()])
	quit(0 if passed == _checks.size() else 1)
