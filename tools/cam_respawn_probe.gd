extends SceneTree
## Throwaway probe: does the camera return to a clean 3rd-person view after the
## PvP spectate/follow camera (death -> respawn)?
## Run: godot --headless --path . --script tools/cam_respawn_probe.gd

var _checks: Array = []

func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks.append({"name": name, "ok": ok, "detail": detail})


func _forward(cam: Node3D) -> Vector3:
	return -cam.global_transform.basis.z.normalized()


func _initialize() -> void:
	_run()


func _run() -> void:
	var ps: PackedScene = load("res://scenes/characters/player.tscn")
	var p: Node3D = ps.instantiate()
	root.add_child(p)
	await process_frame
	await physics_frame
	var cam: Camera3D = p.get_node("CameraPivot/SpringArm3D/Camera3D")
	var pivot: Node3D = p.get_node("CameraPivot")
	var spring: SpringArm3D = p.get_node("CameraPivot/SpringArm3D")
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

	# 1. baseline: camera local transform is identity rotation
	_check("baseline_clean", cam.transform.basis.is_equal_approx(Basis.IDENTITY), str(cam.transform.basis))

	# 2. follow camera (what GameMode does while dead / at match end)
	p.call("pvp_set_dead", true)
	for i in 4:
		await process_frame
	p.call("pvp_camera_follow", Vector3(9.0, 4.0, 9.0), Vector3(0.0, 1.0, 30.0))
	for i in 4:
		await process_frame
	var fwd_follow: Vector3 = _forward(cam)
	var want_follow: Vector3 = (Vector3(0.0, 1.0, 30.0) - Vector3(9.0, 4.0, 9.0)).normalized()
	_check("follow_looks_at_target", fwd_follow.dot(want_follow) > 0.999, "dot=%.4f" % fwd_follow.dot(want_follow))
	_check("follow_twists_local_basis", not cam.transform.basis.is_equal_approx(Basis.IDENTITY), str(cam.transform.basis))

	# 3. respawn: local camera transform must be clean again
	p.call("pvp_respawn", Vector3(0.0, 1.2, 30.0))
	await process_frame
	await physics_frame
	var local_ok: bool = cam.transform.basis.is_equal_approx(Basis.IDENTITY)
	_check("respawn_local_basis_identity", local_ok, str(cam.transform.basis))
	var pos_ok: bool = cam.position.is_equal_approx(Vector3(0.0, 0.0, spring.spring_length))
	_check("respawn_local_pos_spring", pos_ok, "pos=%s len=%.2f" % [str(cam.position), spring.spring_length])
	var fwd_after: Vector3 = _forward(cam)
	var pivot_fwd: Vector3 = -pivot.global_transform.basis.z.normalized()
	_check("respawn_cam_matches_pivot", fwd_after.dot(pivot_fwd) > 0.999, "dot=%.4f" % fwd_after.dot(pivot_fwd))
	_check("respawn_follow_off", not bool(p.get("_pvp_follow")), "follow=%s" % str(p.get("_pvp_follow")))

	# 4. mouse-look after respawn rotates the view cleanly (no roll / twist)
	var ev := InputEventMouseMotion.new()
	ev.relative = Vector2(140.0, -70.0)
	p.call("_unhandled_input", ev)
	await process_frame
	var fwd_look: Vector3 = _forward(cam)
	var pivot_fwd2: Vector3 = -pivot.global_transform.basis.z.normalized()
	var cam_up: Vector3 = cam.global_transform.basis.y.normalized()
	var pivot_up: Vector3 = pivot.global_transform.basis.y.normalized()
	_check("look_after_respawn_matches_pivot", fwd_look.dot(pivot_fwd2) > 0.999, "dot=%.4f" % fwd_look.dot(pivot_fwd2))
	_check("look_after_respawn_no_roll", cam_up.dot(pivot_up) > 0.999, "dot=%.4f" % cam_up.dot(pivot_up))

	# 5. second death/respawn cycle still clean
	p.call("pvp_set_dead", true)
	for i in 3:
		await process_frame
	p.call("pvp_camera_follow", Vector3(-6.0, 3.0, 24.0), Vector3(0.0, 1.0, 10.0))
	for i in 3:
		await process_frame
	p.call("pvp_respawn", Vector3(4.0, 1.2, 20.0))
	await process_frame
	await physics_frame
	_check("second_cycle_clean", cam.transform.basis.is_equal_approx(Basis.IDENTITY) and not bool(p.get("_pvp_follow")), str(cam.transform.basis))

	var passed := 0
	for c in _checks:
		if bool(c.ok):
			passed += 1
	print("[camfix] ", passed, "/", _checks.size(), " checks")
	for c in _checks:
		print("  ", "PASS" if bool(c.ok) else "FAIL", " ", str(c.name), " ", str(c.detail))
	print("[camfix] ", "OK" if passed == _checks.size() else "SOME FAILED")
	quit(0 if passed == _checks.size() else 1)
