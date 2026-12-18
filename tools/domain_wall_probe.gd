extends SceneTree
##
## Cyt domain-wall probe (headless, ~10 s).
##
##   godot --headless --path . --script tools/domain_wall_probe.gd
##
## Verifies the Cyt ultimate dome (scripts/characters/domain_expansion.gd) is a
## real two-way barrier:
##   T1 physical wall only (bodies NOT in "playable", so the backstop is
##      skipped): the "Wall" StaticBody3D alone stops walking, flying and a
##      body standing outside; a fast body is reported too.
##   T2 playable bodies (Wall + per-frame backstop): inside cannot get out
##      (walking, running, flying up, a scripted lunge through the wall),
##      outside cannot get in, the whole capsule stays inside the hemisphere,
##      and after the dome expires movement is free again.
##   T3 NetGame remote "domain" fx paints one dome that blocks the same way.
##   T4 the real main.tscn Player: Cyt's play_ult(), sprint into the wall,
##      the third-person camera spring arm stays inside the dome, John's
##      flight cannot go over the top, and after expiry the player walks out.
##
## Prints "[domain-wall] PASS|FAIL <name>: <detail>" lines and a RESULT line;
## exit code 0 only when every check passed.
##

## Loaded lazily in _run(): a preload here compiles before the autoload names
## (Sfx, ...) are resolvable in a --script SceneTree run.
var _dome_script: Script = null

## Player.tscn capsule: radius 0.35, height 1.75 -> top sphere centre at 1.4.
const CAP_R := 0.35
const CAP_H := 1.75
const TOP_H := CAP_H * 0.5 - CAP_R
## Dome radius (default export value).
const R := 8.0
## Analytic backstop limits for the player capsule: top sphere centre within
## reach = R - r; at ground height (top_y = TOP_H) the horizontal limit is
## sqrt(reach^2 - TOP_H^2).
const REACH := R - CAP_R
const GROUND_H := 7.50
const EPS := 0.03

var _failures: Array[String] = []
var _world: Node3D


## Scripted CharacterBody3D: holds `vel` through move_and_slide() each physics
## frame, like a controller holding a direction. collision_mask = 1 (World
## layer only) so the synthetic bodies never collide with each other.
class Mover extends CharacterBody3D:
	var vel := Vector3.ZERO
	var drive := true

	func _physics_process(_delta: float) -> void:
		if not drive:
			return
		velocity = vel
		move_and_slide()


func _initialize() -> void:
	_run.call_deferred()


func _check(name: String, ok: bool, detail: String) -> void:
	print("[domain-wall] %s %s: %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures.append(name)


func _frames(n: int) -> void:
	for i in n:
		await physics_frame


func _new_world() -> void:
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
		await process_frame
		await process_frame
	_world = Node3D.new()
	_world.name = "DomainWallProbeWorld"
	root.add_child(_world)


func _spawn_dome(center: Vector3, r: float, dur: float) -> Node3D:
	var dome: Node3D = _dome_script.new()
	dome.set("radius", r)
	dome.set("duration", dur)
	_world.add_child(dome)
	dome.global_position = center
	return dome


func _capsule_mover(pos: Vector3, vel: Vector3, playable: bool) -> Mover:
	var b := Mover.new()
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = CAP_R
	cap.height = CAP_H
	cs.shape = cap
	cs.position.y = CAP_H * 0.5
	b.add_child(cs)
	b.collision_layer = 2
	b.collision_mask = 1
	b.global_position = pos
	b.vel = vel
	if playable:
		b.add_to_group("playable")
	_world.add_child(b)
	return b


## Vector(distance of the top capsule sphere centre from the dome centre,
## capsule top height relative to the dome floor, horizontal distance).
func _extent(body: Node3D, c: Vector3) -> Vector3:
	var rel: Vector3 = body.global_position - c
	var top := Vector3(rel.x, rel.y + TOP_H, rel.z)
	return Vector3(top.length(), rel.y + CAP_H, Vector2(rel.x, rel.z).length())


# --------------------------------------------------------------- T1 + T2 ---

func _synthetic_tests() -> void:
	print("== T1: physical wall only (bodies not in 'playable', backstop skipped) ==")
	await _new_world()
	_spawn_dome(Vector3.ZERO, R, 30.0)
	await _frames(1)
	var pa := _capsule_mover(Vector3.ZERO, Vector3(8, 0, 0), false)      # inside -> out
	var pb := _capsule_mover(Vector3(14, 0, 0), Vector3(-8, 0, 0), false) # outside -> in
	var pc := _capsule_mover(Vector3.ZERO, Vector3(0, 8, 0), false)       # flyer up
	var pd := _capsule_mover(Vector3(0, 0, 3), Vector3(0, 0, 8), false)   # inside -> out (+Z)
	var pf := _capsule_mover(Vector3.ZERO, Vector3(60, 0, 0), false)      # fast (60 m/s)
	var a_max := 0.0
	var a_top := 0.0
	var b_min := 99.0
	var c_top := 0.0
	var d_max := 0.0
	var f_max := 0.0
	var f_start := pf.global_position.x
	for i in 180:
		await physics_frame
		a_max = maxf(a_max, pa.global_position.x)
		a_top = maxf(a_top, _extent(pa, Vector3.ZERO).y)
		b_min = minf(b_min, pb.global_position.x)
		c_top = maxf(c_top, pc.global_position.y + CAP_H)
		d_max = maxf(d_max, pd.global_position.z)
		f_max = maxf(f_max, pf.global_position.x)
	_check("phys_inside_out_x", a_max <= R - 0.02, "max body x=%.3f (wall r=%.1f; expect <= %.2f)" % [a_max, R, R - 0.02])
	_check("phys_inside_out_top", a_top <= R + 0.02, "max capsule top=%.3f (expect <= %.2f)" % [a_top, R + 0.02])
	_check("phys_outside_in", b_min >= 7.5, "min body x=%.3f (expect >= 7.5: blocked outside)" % b_min)
	_check("phys_flyer_top", c_top <= R + 0.02, "max capsule top y=%.3f (expect <= %.2f)" % [c_top, R + 0.02])
	_check("phys_inside_out_z", d_max <= R - 0.02, "max body z=%.3f (expect <= %.2f)" % [d_max, R - 0.02])
	_check("phys_fast_sprint", f_max <= R + 0.05, "60 m/s body max x=%.3f (start %.1f)" % [f_max, f_start])
	if f_max > R + 0.05:
		print("[domain-wall] INFO physical trimesh alone lets a 60 m/s body tunnel (max x=%.1f) -> backstop covers it" % f_max)

	print("== T2: playable bodies (Wall + per-frame backstop) ==")
	await _new_world()
	var dome := _spawn_dome(Vector3.ZERO, R, 30.0)
	await _frames(1)
	var a := _capsule_mover(Vector3.ZERO, Vector3(8, 0, 0), true)       # inside walks out
	var b := _capsule_mover(Vector3(14, 0, 0), Vector3(-8, 0, 0), true)  # outside walks in
	var c := _capsule_mover(Vector3.ZERO, Vector3(0, 6, 0), true)        # inside flies up
	var d := _capsule_mover(Vector3(0, 0, 0), Vector3(0, 0, 9), true)    # inside runs +Z
	var q_top := 0.0
	var q_h := 0.0
	var b_ball := 99.0
	var b_h := 99.0
	var q_c_top := 0.0
	var c_cap := 0.0
	var c_h := 0.0
	var d_top := 0.0
	var d_h := 0.0
	for i in 180:
		await physics_frame
		var ea := _extent(a, Vector3.ZERO)
		q_top = maxf(q_top, ea.x)
		q_h = maxf(q_h, ea.z)
		var eb := _extent(b, Vector3.ZERO)
		b_ball = minf(b_ball, eb.x)
		b_h = minf(b_h, eb.z)
		var ec := _extent(c, Vector3.ZERO)
		q_c_top = maxf(q_c_top, ec.x)
		c_cap = maxf(c_cap, ec.y)
		c_h = maxf(c_h, ec.z)
		var ed := _extent(d, Vector3.ZERO)
		d_top = maxf(d_top, ed.x)
		d_h = maxf(d_h, ed.z)
	_check("play_inside_out_ground", q_h <= GROUND_H + EPS, "max horizontal=%.3f (limit %.2f)" % [q_h, GROUND_H])
	_check("play_inside_out_top", q_top <= REACH + EPS, "max top-sphere dist=%.3f (reach %.2f)" % [q_top, REACH])
	_check("play_outside_in", b_ball >= REACH - 0.15 and b_h >= GROUND_H - 0.15,
		"min top-sphere dist=%.3f, min horizontal=%.3f (must stay outside reach %.2f)" % [b_ball, b_h, REACH])
	_check("play_flyer_top", c_cap <= R + EPS and q_c_top <= REACH + EPS,
		"max capsule top=%.3f, max top-sphere dist=%.3f, max horizontal=%.3f (top <= %.2f)" % [c_cap, q_c_top, c_h, R])
	_check("play_inside_out_z", d_h <= GROUND_H + EPS and d_top <= REACH + EPS,
		"max horizontal=%.3f, max top-sphere dist=%.3f" % [d_h, d_top])

	# A scripted lunge through the wall: one frame jumps 1.3 m past the wall
	# (below TELEPORT_STEP, so it is movement, not a teleport) -> pushed back.
	a.vel = Vector3.ZERO
	a.global_position = Vector3(GROUND_H - 0.1, 0.0, 0.0)
	await _frames(3)
	a.global_position = Vector3(GROUND_H + 1.3, 0.0, 0.0)
	await _frames(2)
	var lunge_x: float = a.global_position.x
	await _frames(6)
	var lunge_x2: float = a.global_position.x
	_check("play_lunge_through_wall", lunge_x <= GROUND_H + EPS and lunge_x2 <= GROUND_H + EPS,
		"x after lunge=%.3f, 6 frames later=%.3f (limit %.2f)" % [lunge_x, lunge_x2, GROUND_H])

	# A body at the wall that is moved 0.9 m past the wall by a scripted write
	# (below TELEPORT_STEP, simulates a controller that bypasses
	# move_and_slide): it is pulled back, never leaves.
	a.global_position = Vector3(0.0, 0.0, 0.0)
	a.vel = Vector3(10, 0, 0)
	for i in 60:
		await physics_frame
	var at_wall_x: float = a.global_position.x
	var scripted_max := 0.0
	for i in 40:
		if i == 10:
			a.global_position = Vector3(at_wall_x + 0.9, 0.0, 0.0)
		await physics_frame
		scripted_max = maxf(scripted_max, Vector2(a.global_position.x, a.global_position.z).length())
	_check("play_scripted_writes", at_wall_x >= GROUND_H - 0.2 and scripted_max <= GROUND_H + EPS,
		"body at wall x=%.3f, max horizontal after 0.9 m scripted push=%.3f (limit %.2f)" % [at_wall_x, scripted_max, GROUND_H])

	# Expiry: a body inside the dome runs at the wall, then the dome frees and
	# it keeps going straight through where the wall was.
	await _new_world()
	var short_dome := _spawn_dome(Vector3.ZERO, R, 1.0)
	await _frames(1)
	var e := _capsule_mover(Vector3.ZERO, Vector3(8, 0, 0), true)
	var e_during_max := 0.0
	var e_freed_at := -1
	for i in 300:
		await physics_frame
		if is_instance_valid(short_dome) and not short_dome.is_queued_for_deletion():
			e_during_max = maxf(e_during_max, e.global_position.x)
		elif e_freed_at < 0:
			e_freed_at = i
	var e_final: float = e.global_position.x
	_check("expiry_held_while_active", e_during_max <= GROUND_H + EPS, "max x while active=%.3f" % e_during_max)
	_check("expiry_freed_after", e_freed_at > 0 and e_final > 15.0,
		"dome freed at frame %d, final x=%.2f (expect > 15)" % [e_freed_at, e_final])
	await _new_world()


# --------------------------------------------------------------------- T3 ---

func _remote_dome_test() -> void:
	print("== T3: remote dome via NetGame._apply_fx('domain') ==")
	await _new_world()
	var ngscr: Script = load("res://scripts/net/net_game.gd")
	var ng: Node = ngscr.new()
	ng.name = "ProbeNetGame"
	_world.add_child(ng)
	await process_frame
	var avatars := {}
	var av := Node3D.new()
	av.name = "Avatar_1"
	_world.add_child(av)
	avatars[1] = av
	ng.set("_avatars", avatars)
	var center := Vector3(1200.0, 0.5, 1200.0)
	for i in 3:
		ng.call("_apply_fx", 1, "domain", {"p": center, "r": R, "t": 8.0})
	await process_frame
	await process_frame
	var domes := get_nodes_in_group("domain_zone")
	_check("remote_one_dome", domes.size() == 1, "domain_zone=%d after 3 fx (expect 1)" % domes.size())
	if domes.is_empty():
		return
	var dome: Node3D = domes[0] as Node3D
	var wall: Node = dome.get_node_or_null("Wall")
	var has_shape: bool = wall != null and wall is StaticBody3D and wall.get_node_or_null("WallShape") != null \
		and (wall.get_node("WallShape") as CollisionShape3D).shape is ConcavePolygonShape3D
	_check("remote_dome_has_wall", has_shape and int(wall.get("collision_layer")) == 1,
		"wall=%s layer=%d" % [str(wall), int(wall.get("collision_layer")) if wall != null else -1])
	var center2: Vector3 = dome.global_position
	_check("remote_dome_at_fx_pos", center2.distance_to(center) < 0.01, "dome at %s, fx p=%s" % [center2, center])
	var m := _capsule_mover(center2, Vector3(8, 0, 0), true)
	var max_h := 0.0
	for i in 120:
		await physics_frame
		max_h = maxf(max_h, Vector2(m.global_position.x - center2.x, m.global_position.z - center2.z).length())
	_check("remote_dome_blocks", max_h <= GROUND_H + EPS, "playable body max horizontal=%.3f (limit %.2f)" % [max_h, GROUND_H])
	await _new_world()


# --------------------------------------------------------------------- T4 ---

func _real_player_test() -> void:
	print("== T4: real main.tscn Player ==")
	await _new_world()
	# The probe world is not needed for the player; keep it empty.
	await process_frame
	var packed: PackedScene = load("res://scenes/main.tscn") as PackedScene
	var main: Node3D = packed.instantiate() as Node3D
	root.add_child(main)
	await _frames(20)
	var player: CharacterBody3D = main.get_node_or_null("Player") as CharacterBody3D
	if player == null:
		_check("real_player", false, "Player node missing in main.tscn")
		return
	player.global_position = Vector3(0.0, 0.05, 26.0)
	player.set("_yaw", 0.0)
	player.set("_pitch", 0.0)
	await _frames(20)
	_check("real_player_char_cyt", str(player.get("_char_id")) == "cyt", "char=%s" % str(player.get("_char_id")))
	player.call("play_ult")
	await _frames(2)
	var domes := get_nodes_in_group("domain_zone")
	if domes.is_empty():
		_check("real_dome_spawned", false, "no domain_zone after play_ult")
		return
	var dome: Node3D = domes[0] as Node3D
	var c: Vector3 = dome.global_position
	var wall: Node = dome.get_node_or_null("Wall")
	_check("real_dome_spawned", true, "dome at %s (player at %s), wall=%s wall_layer=%s" % [
		c, player.global_position, str(wall != null), str(int(wall.get("collision_layer")) if wall != null else -1)])
	var cam: Camera3D = player.get_node_or_null("CameraPivot/SpringArm3D/Camera3D") as Camera3D
	_check("real_camera_found", cam != null, "Camera3D under CameraPivot/SpringArm3D: %s" % str(cam != null))

	# (a) Sprint into the wall (-Z side). Forward at yaw 0 is -Z.
	Input.action_press("move_forward")
	Input.action_press("sprint")
	var max_h := 0.0
	var max_top := 0.0
	var max_cap := 0.0
	var min_h := 99.0
	for i in 150:
		await physics_frame
		var ex := _extent(player, c)
		max_h = maxf(max_h, ex.z)
		max_top = maxf(max_top, ex.x)
		max_cap = maxf(max_cap, ex.y)
		min_h = minf(min_h, ex.z)
	Input.action_release("move_forward")
	Input.action_release("sprint")
	var at_wall: Vector3 = player.global_position - c
	_check("real_sprint_blocked", max_h <= GROUND_H + 0.06 and max_top <= REACH + 0.06,
		"max horizontal=%.3f (limit %.2f), max top-sphere dist=%.3f (reach %.2f), max capsule top=%.3f, final rel=(%.2f, %.2f, %.2f)" % [
			max_h, GROUND_H, max_top, REACH, max_cap, at_wall.x, at_wall.y, at_wall.z])
	_check("real_reached_wall", max_h >= GROUND_H - 0.3, "max horizontal=%.3f (player got to the wall)" % max_h)

	# (b) Turn around so the camera spring arm points at the wall: the camera
	# must stay inside the dome (it used to sit 2.6 m outside the wall at 10.1).
	player.set("_yaw", PI)
	if player.has_method("_apply_camera_rotation"):
		player.call("_apply_camera_rotation")
	var cam_h := 0.0
	var cam_y := 0.0
	for i in 90:
		await physics_frame
		if cam != null:
			var cr: Vector3 = cam.global_position - c
			cam_h = maxf(cam_h, Vector2(cr.x, cr.z).length())
			cam_y = maxf(cam_y, cr.y)
	var pl: Vector3 = player.global_position - c
	_check("real_camera_inside_dome", cam != null and cam_h <= R - 0.05,
		"camera max horizontal from dome centre=%.3f, max y=%.3f, player horizontal=%.3f (dome r=%.1f)" % [
			cam_h, cam_y, Vector2(pl.x, pl.z).length(), R])

	# (c) John's flight ult: fly up and forward at the wall; the capsule top
	# must never leave the hemisphere (no going over the top).
	player.call("select_character", "john")
	await _frames(2)
	var rig: Node = player.get("_john") as Node
	var flying_started := false
	if rig != null and rig.has_method("start_ult"):
		flying_started = bool(rig.call("start_ult"))
	Input.action_press("move_forward")
	Input.action_press("jump")
	var fly_h := 0.0
	var fly_top := 0.0
	var fly_cap := 0.0
	var fly_y := 0.0
	for i in 150:
		await physics_frame
		var ex2 := _extent(player, c)
		fly_h = maxf(fly_h, ex2.z)
		fly_top = maxf(fly_top, ex2.x)
		fly_cap = maxf(fly_cap, ex2.y)
		fly_y = maxf(fly_y, player.global_position.y - c.y)
	Input.action_release("jump")
	Input.action_release("move_forward")
	_check("real_john_flight_started", flying_started, "John rig in_ult=%s" % str(rig.get("in_ult") if rig != null else "no rig"))
	_check("real_john_fly_blocked", fly_cap <= R + 0.06 and fly_top <= REACH + 0.06 and fly_h <= GROUND_H + 0.06,
		"max horizontal=%.3f (limit %.2f), max top-sphere dist=%.3f (reach %.2f), max capsule top=%.3f (r %.1f), max feet y=%.3f" % [
			fly_h, GROUND_H, fly_top, REACH, fly_cap, R, fly_y])

	# (d) Stop the flight, wait for the dome to expire, walk out freely.
	if rig != null:
		rig.set("in_ult", false)
	await _frames(3)
	var waited := 0
	while is_instance_valid(dome) and not dome.is_queued_for_deletion() and waited < 400:
		await physics_frame
		waited += 1
	var freed := not is_instance_valid(dome) or dome.is_queued_for_deletion()
	await _frames(5)
	Input.action_press("move_forward")
	Input.action_press("sprint")
	var out_h := 0.0
	for i in 120:
		await physics_frame
		out_h = maxf(out_h, Vector2(player.global_position.x - c.x, player.global_position.z - c.z).length())
	Input.action_release("move_forward")
	Input.action_release("sprint")
	_check("real_expiry_free", freed and out_h > R + 2.0,
		"dome freed=%s (waited %d frames), player reached horizontal=%.2f from dome centre (r=%.1f)" % [freed, waited, out_h, R])
	if main != null and is_instance_valid(main):
		main.queue_free()
	await process_frame
	await process_frame


func _run() -> void:
	await process_frame
	_dome_script = load("res://scripts/characters/domain_expansion.gd") as Script
	await _synthetic_tests()
	await _remote_dome_test()
	await _real_player_test()
	print("[domain-wall] RESULT failures=%d %s" % [_failures.size(), str(_failures) if not _failures.is_empty() else "ALL PASS"])
	quit(0 if _failures.is_empty() else 1)
