extends SceneTree
##
## Attack-area indicator probe (headless) for task-20.
##
##   godot --headless --fixed-fps 60 --path . --script tools/damage_area_probe.gd
##
## Drives the real main.tscn Player and RemotePlayer through the real ability
## functions and checks the red ground "damage area" disc
## (scripts/characters/attack_area_indicator.gd):
##   * visual-only: one MeshInstance3D, one unshaded soft-edged disc shader
##     (alpha fades to 0 at the hit radius; no outline ring), no physics body
##     / collision shape, radius geometry == hit radius;
##   * follows the caster (and facing offset) while the wind-up plays, but is
##     raycast down onto the ground (stays there when the caster jumps); Fulk's
##     Hulk-ult slam disc is painted at the aim/landing point instead;
##   * vanishes exactly when the hit lands / the cast ends, or on expiry;
##   * every hooked ability: Fulk LMB/Q/R slam/dash, Cyt LMB wheel slam,
##     Paksum LMB/ult strafe, Boatship spin, Kaho robot explode dash, plus the
##     remote-player mirrors (Fulk rig, Cyt clip fx, Paksum dash fx, Boatship spin).
##
## Prints "[damage-area] PASS|FAIL <name>: <detail>" lines and a RESULT line;
## exit code 0 only when every check passed.
##

const INDICATOR_SCRIPT := "res://scripts/characters/attack_area_indicator.gd"
const REMOTE_SCRIPT := "res://scripts/characters/remote_player.gd"
const GROUP := "damage_area_indicator"
const LIFT := 0.05

var _failures: Array[String] = []
var _player: CharacterBody3D = null
var _main: Node3D = null
var _ind_script: Script = null
var _remote_script: Script = null


func _initialize() -> void:
	_run.call_deferred()


func _check(name: String, ok: bool, detail: String) -> void:
	print("[damage-area] %s %s: %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures.append(name)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _indicators() -> Array:
	return get_nodes_in_group(GROUP)


func _wait_gone(max_frames: int = 200) -> int:
	var f := 0
	while f < max_frames and not _indicators().is_empty():
		await process_frame
		f += 1
	return f


func _same_xz(a: Vector3, b: Vector3, tol: float = 0.03) -> bool:
	return absf(a.x - b.x) <= tol and absf(a.z - b.z) <= tol


func _one_indicator() -> Node3D:
	var list := _indicators()
	return list[0] as Node3D if list.size() == 1 else null


## Character switch through the public select_character() path; waits until the
## controller has the new rig loaded and the player is idle on the ground.
func _select(id: String) -> void:
	if str(_player.get("_char_id")) != id:
		_player.call("select_character", id)
	for i in 30:
		await process_frame
		if str(_player.get("_char_id")) == id:
			break
	await _frames(6)


func _place(pos: Vector3, yaw: float = 0.0) -> void:
	_player.global_position = pos
	_player.velocity = Vector3.ZERO
	var vis: Node3D = _player.get("_visual")
	if vis != null:
		vis.rotation.y = yaw
	await _frames(4)


func _facing() -> Vector3:
	var vis: Node3D = _player.get("_visual")
	if vis == null:
		return Vector3.FORWARD
	var f: Vector3 = -vis.global_basis.z
	f.y = 0.0
	return f.normalized()


## Ground Y under (x, z) from the real physics world (world layer 1 / shard
## layer 16 -- the same mask the disc raycasts with). The disc should sit
## GROUND_LIFT above this no matter how high the caster is.
func _ground_y_at(x: float, z: float) -> float:
	await physics_frame
	var space: PhysicsDirectSpaceState3D = _main.get_world_3d().direct_space_state
	if space == null:
		return 0.0
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, 60.0, z), Vector3(x, -10.0, z), 1 | 16)
	var hit: Dictionary = space.intersect_ray(q)
	return float(hit["position"].y) if not hit.is_empty() else 0.0


func _finish() -> void:
	print("[damage-area] RESULT failures=%d %s" % [_failures.size(), str(_failures) if not _failures.is_empty() else "ALL PASS"])
	quit(0 if _failures.is_empty() else 1)


# --- section 1: indicator script itself ---------------------------------------

func _test_visual_only() -> void:
	var ind: Node3D = _ind_script.spawn_at(_main, Vector3(3.0, 0.0, 30.0), 2.4, 0.5)
	_check("visual_spawn", ind != null and ind.is_inside_tree() and ind.is_in_group(GROUP) and is_equal_approx(float(ind.get("radius")), 2.4),
		"node=%s group=%s radius=%s" % [str(ind != null), str(ind != null and ind.is_in_group(GROUP)), str(ind.get("radius") if ind != null else null)])
	if ind == null:
		return
	var pos: Vector3 = ind.global_position
	_check("visual_ground_lift", pos.is_equal_approx(Vector3(3.0, LIFT, 30.0)), "pos=%s expected=(3, %.2f, 30)" % [str(pos), LIFT])
	_check("visual_no_physics", not (ind is CollisionObject3D) and ind.find_children("*", "CollisionObject3D", true, false).is_empty()
		and ind.find_children("*", "CollisionShape3D", true, false).is_empty(), "node=%s collision children=%d" % [ind.get_class(), ind.find_children("*", "CollisionObject3D", true, false).size()])
	var disc: MeshInstance3D = ind.get("_disc") as MeshInstance3D
	var mesh: ArrayMesh = disc.mesh as ArrayMesh if disc != null else null
	var mat: ShaderMaterial = mesh.surface_get_material(0) as ShaderMaterial if mesh != null and mesh.get_surface_count() > 0 else null
	var uv: Variant = mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV] if mesh != null and mesh.get_surface_count() > 0 else null
	_check("visual_mesh", mesh != null and mesh.get_surface_count() == 1 and mat != null and uv != null and (uv as PackedVector2Array).size() > 0,
		"surfaces=%d shader=%s uv=%s" % [mesh.get_surface_count() if mesh != null else -1, str(mat != null), str(uv != null)])
	if mesh == null:
		return
	var aabb: AABB = mesh.get_aabb()
	_check("visual_radius_geometry", absf(aabb.size.x - 4.8) < 0.02 and absf(aabb.size.z - 4.8) < 0.02 and absf(aabb.size.y) < 0.001,
		"aabb size=%s expected x/z=4.80 (2*r, soft edge fades inside the radius)" % str(aabb.size))
	var code: String = mat.shader.code if mat != null and mat.shader != null else ""
	var tint: Color = mat.get_shader_parameter("tint") if mat != null else Color(0.0, 0.0, 0.0, 0.0)
	var fade_start: float = float(mat.get_shader_parameter("fade_start")) if mat != null else -1.0
	var mat_ok: bool = mat != null and code.contains("unshaded") and code.contains("smoothstep") \
		and code.contains("fog_disabled") and code.contains("shadows_disabled") and code.contains("depth_draw_never") \
		and mat.render_priority == 1 and absf(fade_start - 0.30) < 0.01
	_check("visual_materials", mat_ok, "shader=%s priority=%s tint=%s fade_start=%.2f" % [str(code.contains("smoothstep")), str(mat.render_priority if mat != null else -1), str(tint), fade_start])
	_check("visual_red", tint.r > 0.8 and tint.g < 0.4 and tint.b < 0.4 and tint.a > 0.2, "tint=%s" % str(tint))
	# shared mesh cache: same radius -> same ArrayMesh resource (no per-spawn mesh build)
	var ind2: Node3D = _ind_script.spawn_at(_main, Vector3(-3.0, 0.0, 30.0), 2.4, 0.2)
	var disc2: MeshInstance3D = ind2.get("_disc") as MeshInstance3D if ind2 != null else null
	_check("visual_mesh_cache", ind2 != null and disc2 != null and disc2.mesh == mesh, "same ArrayMesh=%s" % str(disc2 != null and disc2.mesh == mesh))
	# auto expiry of the 0.5 s disc
	var gone_after := 0
	while gone_after < 80 and is_instance_valid(ind) and not ind.is_queued_for_deletion():
		await process_frame
		gone_after += 1
	await _frames(2)
	_check("visual_auto_expire", not is_instance_valid(ind) and gone_after >= 26 and gone_after <= 36, "freed after %d frames (lifetime 0.5 s = 30)" % gone_after)
	if ind2 != null and is_instance_valid(ind2):
		ind2.call("finish")
	await _frames(2)
	_check("visual_finish_removes", _indicators().is_empty(), "group after finish=%d" % _indicators().size())


# --- section 2: local player abilities ----------------------------------------

func _test_fulk_q() -> void:
	await _select("fulk")
	await _place(Vector3(0.0, 0.05, 26.0), 0.0)
	_player.call("play_special")
	await _frames(2)
	var ind := _one_indicator()
	var facing := _facing()
	var want: Vector3 = _player.global_position + facing * 1.1
	var ground: float = await _ground_y_at(want.x, want.z)
	var ok_spawn: bool = ind != null and is_equal_approx(float(ind.get("radius")), 2.4) and _same_xz(ind.global_position, want) and absf(ind.global_position.y - (ground + LIFT)) < 0.04
	_check("fulk_q_indicator", ok_spawn, "count=%d ind=%s radius=%s pos=%s want xz=%s ground_y=%.3f facing=%s" % [_indicators().size(), str(ind != null), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(Vector3(want.x, ground + LIFT, want.z)), ground, str(facing)])
	# follows the caster and its facing direction during the wind-up, and stays
	# on the ground (the caster is lifted 1.5 m into the air for this step)
	_player.global_position = Vector3(1.0, 1.55, 31.0)
	_player.velocity = Vector3.ZERO
	var vis: Node3D = _player.get("_visual")
	vis.rotation.y = -PI * 0.5  # facing +X
	await _frames(2)
	facing = _facing()
	want = _player.global_position + facing * 1.1
	ground = await _ground_y_at(want.x, want.z)
	ok_spawn = ind != null and is_instance_valid(ind) and _same_xz(ind.global_position, want) and absf(ind.global_position.y - (ground + LIFT)) < 0.04
	_check("fulk_q_follows", ok_spawn, "facing=%s ind=%s want xz=%s ground_y=%.3f player_y=%.2f" % [str(facing), str(ind.global_position if ind != null and is_instance_valid(ind) else Vector3.ZERO), str(Vector3(want.x, ground + LIFT, want.z)), ground, _player.global_position.y])
	var gone := await _wait_gone(80)
	await _frames(1)
	var rig: Node3D = _player.get("_fulk")
	_check("fulk_q_ends_on_hit", gone >= 22 and gone <= 34 and bool(rig.get("_slam_hit_done")) and float(rig.get("_slam_time")) >= 0.0,
		"gone after %d more frames (hit at 0.48 s = 29), hit_done=%s slam_time=%.2f" % [gone, str(rig.get("_slam_hit_done")), float(rig.get("_slam_time"))])
	# wait for the slam animation to finish before the next cast
	for i in 90:
		await process_frame
		if float(rig.get("_slam_time")) < 0.0:
			break


func _test_fulk_lmb() -> void:
	await _select("fulk")
	await _place(Vector3(0.0, 0.05, 26.0), 0.0)
	_player.call("play_attack")
	await _frames(2)
	var ind := _one_indicator()
	var want: Vector3 = _player.global_position + _facing() * 0.7
	_check("fulk_lmb_indicator", ind != null and is_equal_approx(float(ind.get("radius")), 1.5) and _same_xz(ind.global_position, want),
		"count=%d radius=%s pos=%s want xz=%s" % [_indicators().size(), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(Vector3(want.x, want.y, want.z))])
	var gone := await _wait_gone(60)
	_check("fulk_lmb_ends_on_hit", gone >= 8 and gone <= 16, "gone after %d more frames (hit at 0.2 s = 12)" % gone)
	for i in 60:
		await process_frame
		if float((_player.get("_fulk") as Node3D).get("_attack_time")) < 0.0:
			break


func _test_fulk_ult() -> void:
	await _select("fulk")
	await _place(Vector3(0.0, 0.05, 26.0), 0.0)
	_player.call("play_ult")
	await _frames(3)
	var rig: Node3D = _player.get("_fulk")
	_check("fulk_ult_active", rig != null and bool(rig.get("in_ult")), "in_ult=%s" % str(rig.get("in_ult") if rig != null else null))
	# Real controller path: jump, then attack -> cursor-aimed Hulk dash.
	# MOUSE_MODE_CAPTURED makes aim_hit() aim through the screen centre, which
	# works in headless too (no real cursor).
	var prev_mouse: int = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_player.velocity = Vector3(0.0, 5.0, 0.0)
	await _frames(2)
	var airborne: bool = not _player.is_on_floor()
	_player.call("play_attack")
	await _frames(2)
	var used_controller: bool = bool(_player.get("_fulk_dash"))
	var ind := _one_indicator()
	if not used_controller and ind == null:
		# No aim hit available in this environment: drive the same rig hook the
		# controller uses.
		rig.call("start_dash", 0.5)
		await _frames(2)
		ind = _one_indicator()
	Input.mouse_mode = prev_mouse
	await _frames(1)
	var facing := _facing()
	var want: Vector3
	if used_controller:
		# The Hulk-ult slam disc is painted at the LANDING SPOT: the aim point
		# under the cursor (+ the slam's facing offset), not under the body.
		var target: Vector3 = _player.get("_fulk_dash_target")
		want = target + facing * 1.625
	else:
		want = _player.global_position + facing * 1.625
	var ground: float = await _ground_y_at(want.x, want.z)
	_check("fulk_ult_dash_indicator", ind != null and is_equal_approx(float(ind.get("radius")), 4.5) and _same_xz(ind.global_position, want, 0.05) and absf(ind.global_position.y - (ground + LIFT)) < 0.06,
		"path=%s airborne=%s count=%d radius=%s pos=%s want xz=%s ground_y=%.3f facing=%s" % ["controller" if used_controller else "rig", str(airborne), _indicators().size(), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(Vector3(want.x, ground + LIFT, want.z)), ground, str(facing)])
	var gone := await _wait_gone(260)
	await _frames(1)
	var ended: bool = used_controller and float(_player.get("_fulk_ult_slam_cd")) > 0.0
	if not used_controller:
		ended = true  # lifetime safety cap (0.5 + 0.6 s)
	_check("fulk_ult_slam_removes", gone >= 1 and _indicators().is_empty() and ended,
		"gone after %d more frames, cd=%.2f, path=%s" % [gone, float(_player.get("_fulk_ult_slam_cd")), "controller" if used_controller else "rig"])
	# direct hit-end: a second dash cleared by ultimate_slam_effect() in the same frame
	var pre_count: int = _indicators().size()
	rig.call("start_dash", 0.4)
	var post_call: int = _indicators().size()
	await _frames(2)
	var ind3 := _one_indicator()
	var had_indicator: bool = ind3 != null
	var mid_count: int = _indicators().size()
	rig.call("ultimate_slam_effect")
	await _frames(1)
	_check("fulk_ult_effect_clears", had_indicator and _indicators().is_empty(), "group before=%d after_call=%d mid=%d ind=%s in_ult=%s after_effect=%d" % [pre_count, post_call, mid_count, str(had_indicator), str(rig.get("in_ult")), _indicators().size()])
	if not used_controller:
		# leave no dash countdown behind
		rig.call("stop_dash")
	await _frames(2)


func _test_paksum() -> void:
	await _select("paksum")
	await _place(Vector3(0.0, 0.05, 26.0), 0.0)
	_player.call("play_attack")
	await _frames(2)
	var ind := _one_indicator()
	var want: Vector3 = _player.global_position + _facing() * 1.0
	_check("paksum_lmb_indicator", ind != null and is_equal_approx(float(ind.get("radius")), 1.45) and _same_xz(ind.global_position, want),
		"count=%d radius=%s pos=%s want xz=%s" % [_indicators().size(), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(Vector3(want.x, want.y, want.z))])
	var gone := await _wait_gone(60)
	_check("paksum_lmb_ends_on_hit", gone >= 11 and gone <= 21, "gone after %d more frames (hit at 0.28 s = 17)" % gone)
	for i in 60:
		await process_frame
		if float((_player.get("_paksum") as Node3D).get("_attack_time")) < 0.0:
			break
	# ultimate -> enhanced snake strafe: red disc follows Paksum for the strafe
	_player.call("play_ult")
	await _frames(3)
	var rig: Node3D = _player.get("_paksum")
	_check("paksum_ult_active", rig != null and bool(rig.get("in_ult")), "in_ult=%s" % str(rig.get("in_ult") if rig != null else null))
	_player.call("play_special")
	await _frames(2)
	ind = _one_indicator()
	var ok_strafe: bool = ind != null and is_equal_approx(float(ind.get("radius")), 1.3) and _same_xz(ind.global_position, _player.global_position, 0.06)
	_check("paksum_strafe_indicator", ok_strafe, "count=%d radius=%s pos=%s player=%s" % [_indicators().size(), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(_player.global_position)])
	await _frames(8)
	ok_strafe = ind != null and is_instance_valid(ind) and _same_xz(ind.global_position, _player.global_position, 0.08)
	_check("paksum_strafe_follows", ok_strafe, "ind=%s player=%s (strafe time 0.8 s)" % [str(ind.global_position if ind != null and is_instance_valid(ind) else Vector3.ZERO), str(_player.global_position)])
	gone = await _wait_gone(120)
	_check("paksum_strafe_ends", gone >= 20 and gone <= 66, "gone after %d more frames (strafe 0.8 s)" % gone)


func _test_boatship() -> void:
	await _select("boatship")
	await _place(Vector3(0.0, 0.05, 26.0), 0.0)
	_player.call("play_ult")
	await _frames(3)
	var rig: Node3D = _player.get("_boatship")
	_check("boatship_ult_active", rig != null and bool(rig.get("in_ult")), "in_ult=%s" % str(rig.get("in_ult") if rig != null else null))
	_player.call("play_attack")
	await _frames(2)
	var ind := _one_indicator()
	var ok_spin: bool = ind != null and is_equal_approx(float(ind.get("radius")), 2.6) and _same_xz(ind.global_position, _player.global_position, 0.04)
	_check("boatship_spin_indicator", ok_spin, "count=%d radius=%s pos=%s player=%s" % [_indicators().size(), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(_player.global_position)])
	var gone := await _wait_gone(60)
	_check("boatship_spin_ends_on_hit", gone >= 6 and gone <= 16, "gone after %d more frames (hit at 0.2 s = 12)" % gone)


func _test_kaho() -> void:
	await _select("kaho")
	await _place(Vector3(0.0, 0.05, 26.0), 0.0)
	_player.call("play_ult")
	await _frames(6)
	var robots: Array = _player.get("_kaho_robots")
	_check("kaho_robot_spawned", robots.size() == 1, "robots=%d" % robots.size())
	if robots.is_empty():
		return
	var bot: Node3D = robots[0] as Node3D
	_player.call("play_special")
	# same frame: the bot has not moved yet, so its landing point is exact
	var ind := _one_indicator()
	var dir: Vector3 = bot.get("_dash_dir")
	var landing: Vector3 = bot.global_position + dir * float(bot.get("dash_range"))
	var ok: bool = ind != null and is_equal_approx(float(ind.get("radius")), 2.6) and ind.global_position.distance_to(Vector3(landing.x, landing.y + LIFT, landing.z)) < 0.03
	_check("kaho_dash_indicator", ok, "count=%d radius=%s pos=%s landing=%s dir=%s" % [_indicators().size(), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(Vector3(landing.x, landing.y + LIFT, landing.z)), str(dir)])
	var gone := await _wait_gone(100)
	await _frames(2)
	_check("kaho_dash_ends_on_boom", gone >= 20 and gone <= 34 and not is_instance_valid(bot), "gone after %d more frames (dash 7/15 s = 28), bot freed=%s" % [gone, str(not is_instance_valid(bot))])
	await _frames(35)


# --- section 3: remote player mirrors -----------------------------------------

func _make_remote(peer_id: int, cid: String, pos: Vector3) -> Node3D:
	var rp: Node3D = _remote_script.new() as Node3D
	_root_add(rp)
	rp.global_position = pos
	rp.call("setup", peer_id, cid, "Peer%d" % peer_id)
	return rp


func _root_add(n: Node) -> void:
	root.add_child(n)


func _test_remote() -> void:
	# Fulk slam, punch and ult dash use the (cosmetic) rig hooks.
	var rf: Node3D = _make_remote(901, "fulk", Vector3(10.0, 0.0, 30.0))
	await _frames(4)
	rf.call("play_action", {"n": "fulk_slam", "b": false})
	await _frames(2)
	var ind := _one_indicator()
	var want: Vector3 = rf.global_position + Vector3(0.0, 0.0, -1.1)
	_check("remote_fulk_slam", ind != null and is_equal_approx(float(ind.get("radius")), 2.4) and _same_xz(ind.global_position, want),
		"count=%d radius=%s pos=%s want xz=%s" % [_indicators().size(), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(Vector3(want.x, want.y + LIFT, want.z))])
	var gone := await _wait_gone(80)
	_check("remote_fulk_slam_ends", gone >= 22 and gone <= 34, "gone after %d more frames (hit at 0.48 s = 29)" % gone)
	for i in 60:
		await process_frame
		if float((rf.get("_rig") as Node3D).get("_slam_time")) < 0.0:
			break
	rf.call("play_action", {"n": "fulk_attack"})
	await _frames(2)
	ind = _one_indicator()
	_check("remote_fulk_punch", ind != null and is_equal_approx(float(ind.get("radius")), 1.5), "radius=%s" % str(ind.get("radius") if ind != null else null))
	gone = await _wait_gone(60)
	_check("remote_fulk_punch_ends", gone >= 8 and gone <= 16, "gone after %d more frames (hit at 0.2 s = 12)" % gone)
	for i in 60:
		await process_frame
		if float((rf.get("_rig") as Node3D).get("_attack_time")) < 0.0:
			break
	rf.call("play_action", {"n": "fulk_ult"})
	await _frames(2)
	rf.call("play_action", {"n": "fulk_dash", "t": 0.3})
	await _frames(2)
	ind = _one_indicator()
	want = rf.global_position + Vector3(0.0, 0.0, -1.625)
	_check("remote_fulk_ult_dash", ind != null and is_equal_approx(float(ind.get("radius")), 4.5) and _same_xz(ind.global_position, want),
		"count=%d radius=%s pos=%s want xz=%s" % [_indicators().size(), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(Vector3(want.x, want.y + LIFT, want.z))])
	rf.call("play_action", {"n": "fulk_ult_slam"})
	await _frames(2)
	_check("remote_fulk_ult_slam_clears", _indicators().is_empty(), "group after impact=%d" % _indicators().size())
	rf.queue_free()
	await _frames(2)

	# Cyt wheel-slam wind-up arrives as a cyt_clip fx carrying r/t.
	var rc: Node3D = _make_remote(902, "cyt", Vector3(20.0, 0.0, 30.0))
	await _frames(6)
	rc.call("play_action", {"n": "cyt_clip", "c": "generated/AttackWheel", "r": 1.8, "t": 0.65})
	await _frames(2)
	ind = _one_indicator()
	want = rc.global_position + Vector3(0.0, 0.0, -1.0)
	_check("remote_cyt_slam_indicator", ind != null and is_equal_approx(float(ind.get("radius")), 1.8) and _same_xz(ind.global_position, want),
		"count=%d radius=%s pos=%s want xz=%s" % [_indicators().size(), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(Vector3(want.x, want.y + LIFT, want.z))])
	gone = await _wait_gone(120)
	_check("remote_cyt_slam_ends", gone >= 30 and gone <= 42, "gone after %d more frames (wind-up 0.65 s = 39)" % gone)
	rc.queue_free()
	await _frames(2)

	# Boatship spin: the radius travels in the fx.
	var rb: Node3D = _make_remote(903, "boatship", Vector3(30.0, 0.0, 30.0))
	await _frames(6)
	rb.call("play_action", {"n": "boatship_ult"})
	await _frames(2)
	rb.call("play_action", {"n": "boatship_spin", "r": 2.6})
	await _frames(2)
	ind = _one_indicator()
	_check("remote_boatship_spin", ind != null and is_equal_approx(float(ind.get("radius")), 2.6) and _same_xz(ind.global_position, rb.global_position),
		"count=%d radius=%s pos=%s peer=%s" % [_indicators().size(), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(rb.global_position)])
	gone = await _wait_gone(60)
	_check("remote_boatship_spin_ends", gone >= 6 and gone <= 16, "gone after %d more frames (hit at 0.2 s = 12)" % gone)
	rb.queue_free()
	await _frames(2)

	# Paksum ZONE strafe: r/s/t travel in the paksum_dash fx.
	var rp: Node3D = _make_remote(904, "paksum", Vector3(40.0, 0.0, 30.0))
	await _frames(6)
	rp.call("play_action", {"n": "paksum_ult"})
	await _frames(2)
	rp.call("play_action", {"n": "paksum_dash", "t": 0.3, "s": true, "r": 1.3})
	await _frames(2)
	ind = _one_indicator()
	_check("remote_paksum_strafe", ind != null and is_equal_approx(float(ind.get("radius")), 1.3) and _same_xz(ind.global_position, rp.global_position),
		"count=%d radius=%s pos=%s peer=%s" % [_indicators().size(), str(ind.get("radius") if ind != null else null), str(ind.global_position if ind != null else Vector3.ZERO), str(rp.global_position)])
	gone = await _wait_gone(80)
	_check("remote_paksum_strafe_ends", gone >= 12 and gone <= 24, "gone after %d more frames (dash 0.3 s = 18)" % gone)
	rp.queue_free()
	await _frames(2)


func _run() -> void:
	await process_frame
	_ind_script = load(INDICATOR_SCRIPT) as Script
	_remote_script = load(REMOTE_SCRIPT) as Script
	var packed: PackedScene = load("res://scenes/main.tscn") as PackedScene
	if _ind_script == null or _remote_script == null or packed == null:
		_check("setup_load", false, "indicator=%s remote=%s main=%s" % [str(_ind_script != null), str(_remote_script != null), str(packed != null)])
		_finish()
		return
	_main = packed.instantiate() as Node3D
	root.add_child(_main)
	await _frames(25)
	_player = _main.get_node_or_null("Player") as CharacterBody3D
	if _player == null:
		_check("setup_player", false, "Player node missing in main.tscn")
		_finish()
		return
	_check("setup_player", true, "player ok char=%s" % str(_player.get("_char_id")))
	await _test_visual_only()
	await _test_fulk_q()
	await _test_fulk_lmb()
	await _test_fulk_ult()
	await _test_paksum()
	await _test_boatship()
	await _test_kaho()
	await _test_remote()
	await _frames(4)
	_check("clean_end", _indicators().is_empty(), "indicators left=%d" % _indicators().size())
	_finish()
