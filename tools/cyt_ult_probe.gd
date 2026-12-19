extends SceneTree
##
## Cyt ult twin police car + ult speed bonus, and Fulk ult slam cooldown probe
## (task-21, headless).
##
##   godot --headless --fixed-fps 60 --path . --script tools/cyt_ult_probe.gd
##
## Drives the real main.tscn Player through the real skill entry points
## (play_special / play_ult / play_attack) and checks:
##   A  Q outside the ult: exactly ONE real police car, aimed at the cursor.
##   B  Q while Cyt's own ult domain is up: TWO real police cars. The aimed car
##      still follows the cursor aim; the second car has a random heading at
##      least `cyt_ult_twin_car_min_angle_deg` (35 deg) away from the aimed
##      one, starts on the dome boundary (distance = dome radius, the maximum)
##      and drives through the dome centre. Both cars get their own sweep
##      action id (> 0, distinct) and both emit their own "car" fx (position +
##      heading) for replication.
##   C  Cyt walks `cyt_ult_speed_mult` (1.3x) faster while the domain is up.
##   D  after the dome expires Q is back to ONE car.
##   E  Fulk Hulk-ult slam: the first slam starts `fulk_ult_slam_cooldown`
##      (1.0 s); a slam attempt inside that cooldown is refused (no dash, no
##      new slam); the normal Q ground slam still works while the ult-slam
##      cooldown runs; after the cooldown a new ult slam is allowed again.
##
## Prints "[cyt-ult] PASS|FAIL <name>: <detail>" lines and a RESULT line;
## exit code 0 only when every check passed.
##

const MIN_ANGLE_DEG := 35.0

## Records player fx broadcasts so the probe can prove both cars are replicated.
## (While the real NetGame sits the group out, WorldDamage also finds this spy;
## submit_world_damage returns false so the local destruction path still runs.)
class FxSpy extends Node:
	var events: Array = []

	func broadcast_fx(fx_kind: String, fx_data: Dictionary = {}) -> void:
		events.append({"k": fx_kind, "d": fx_data.duplicate(true)})

	func submit_world_damage(_center: Vector3, _radius: float, _damage: float) -> bool:
		return false


var _failures: Array[String] = []
var _player: CharacterBody3D = null
var _main: Node3D = null
var _gm: Node = null
var _police_script: Script = null
var _spy: FxSpy = null
var _real_ng: Node = null
var _start_pos := Vector3(0.0, 0.05, 26.0)


func _initialize() -> void:
	_run.call_deferred()


func _check(name: String, ok: bool, detail: String) -> void:
	print("[cyt-ult] %s %s: %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures.append(name)


func _frames(n: int) -> void:
	for i in n:
		await physics_frame


func _finish() -> void:
	if _spy != null and _spy.is_inside_tree():
		_spy.remove_from_group("net_game")
	if _real_ng != null and is_instance_valid(_real_ng):
		_real_ng.add_to_group("net_game")
	print("[cyt-ult] RESULT failures=%d %s" % [_failures.size(), str(_failures) if not _failures.is_empty() else "ALL PASS"])
	quit(0 if _failures.is_empty() else 1)


## Puts the cursor at the centre of the viewport (what the captured mouse does
## in real play) so aim_hit()/aim_flat_direction() have a ground hit in headless.
func _aim_cursor_center() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var vp: Viewport = _player.get_viewport()
	var size: Vector2 = vp.get_visible_rect().size
	var ev := InputEventMouseMotion.new()
	ev.position = size * 0.5
	ev.global_position = ev.position
	Input.parse_input_event(ev)
	Input.flush_buffered_events()


## The real (non-cosmetic) police cars currently parented under main.
func _cars_real() -> Array:
	var out: Array = []
	if _main == null or _police_script == null:
		return out
	for c in _main.get_children():
		if c.get_script() == _police_script and not bool(c.get("cosmetic")):
			out.append(c)
	return out


func _new_cars(before: Array) -> Array:
	var out: Array = []
	for c in _cars_real():
		if not before.has(c):
			out.append(c)
	return out


func _dir(car: Node) -> Vector3:
	var d: Vector3 = car.get("_direction")
	return d


## World position where the car was spawned (position rolled back along its
## heading by the distance it has travelled so far).
func _spawn_of(car: Node) -> Vector3:
	return (car as Node3D).global_position - _dir(car) * float(car.get("_travelled"))


func _fx_cars(from_idx: int) -> Array:
	var out: Array = []
	if _spy == null:
		return out
	for i in range(from_idx, _spy.events.size()):
		var e: Dictionary = _spy.events[i]
		if str(e.get("k", "")) == "car":
			out.append(e.get("d", {}))
	return out


func _wait_castable(kind: String) -> bool:
	for i in 600:
		if bool(_player.call("_skill_ready", kind)) and not bool(_player.get("_acting")):
			return true
		await physics_frame
	return false


## Holds a movement action for `frames` physics frames and returns the flat
## speed reached; the player is put back at `start` afterwards.
func _walk_speed(key: String, start: Vector3, frames: int = 40) -> float:
	_player.global_position = start
	_player.velocity = Vector3.ZERO
	await _frames(4)
	Input.action_press(key)
	await _frames(frames)
	var v := Vector2(_player.velocity.x, _player.velocity.z).length()
	Input.action_release(key)
	await _frames(4)
	_player.global_position = start
	_player.velocity = Vector3.ZERO
	await _frames(4)
	return v


## Makes sure the cursor ray hits something so Fulk's Hulk-ult dash can start.
func _ensure_aim() -> bool:
	if not (_player.call("aim_hit") as Dictionary).is_empty():
		return true
	_player.set("_pitch", deg_to_rad(-55.0))
	_player.call("_apply_camera_rotation")
	await _frames(3)
	return not (_player.call("aim_hit") as Dictionary).is_empty()


## Puts Fulk in the air above the ground and triggers the attack path (LMB).
func _airborne_attack() -> void:
	_player.velocity = Vector3.ZERO
	_player.global_position = _player.global_position + Vector3(0.0, 1.6, 0.0)
	await _frames(2)
	_player.call("play_attack")


func _free_cars(cars: Array) -> void:
	for c in cars:
		if c != null and is_instance_valid(c):
			(c as Node).queue_free()
	await _frames(3)


func _run() -> void:
	await process_frame
	_police_script = load("res://scripts/vehicles/police_car.gd") as Script
	var packed: PackedScene = load("res://scenes/main.tscn") as PackedScene
	if packed == null or _police_script == null:
		_check("setup_load", false, "main.tscn / police_car.gd failed to load")
		_finish()
		return
	_main = packed.instantiate() as Node3D
	root.add_child(_main)
	await _frames(20)
	_player = _main.get_node_or_null("Player") as CharacterBody3D
	if _player == null:
		_check("setup_player", false, "Player node missing in main.tscn")
		_finish()
		return
	_gm = get_first_node_in_group("game_mode")
	# Spy on fx broadcasts: take the real NetGame out of the group for the probe
	# so player._net_fx() lands in the spy instead (restored in _finish).
	_real_ng = get_first_node_in_group("net_game")
	if _real_ng != null:
		_real_ng.remove_from_group("net_game")
	_spy = FxSpy.new()
	_spy.name = "CytUltFxSpy"
	root.add_child(_spy)
	_spy.add_to_group("net_game")
	_player.global_position = _start_pos
	await _frames(10)
	if str(_player.get("_char_id")) != "cyt":
		_player.call("select_character", "cyt")
		await _frames(4)
	await _frames(10)
	_aim_cursor_center()
	await _frames(2)
	_check("setup_cyt", str(_player.get("_char_id")) == "cyt" and _gm != null, "char=%s gm=%s" % [str(_player.get("_char_id")), str(_gm != null)])
	var walk_speed: float = float(_player.get("walk_speed"))
	var mult: float = float(_player.get("cyt_ult_speed_mult"))
	_check("setup_config", mult >= 1.2 and mult <= 1.4 and absf(float(_player.get("cyt_ult_twin_car_start_scale")) - 1.0) < 0.001 and absf(float(_player.get("cyt_ult_twin_car_min_angle_deg")) - MIN_ANGLE_DEG) < 0.001,
		"mult=%.2f start_scale=%.2f min_angle=%.1f walk=%.2f" % [mult, float(_player.get("cyt_ult_twin_car_start_scale")), float(_player.get("cyt_ult_twin_car_min_angle_deg")), walk_speed])
	var aim_probe: Dictionary = _player.call("aim_hit")
	_check("setup_aim_hit", not aim_probe.is_empty(), "aim_hit=%s" % str(not aim_probe.is_empty()))

	# --- baseline walk speed (no ult) -----------------------------------------
	var walk_key := "move_forward"
	var v_base: float = await _walk_speed("move_forward", _start_pos)
	if v_base < 2.0:
		var v_back: float = await _walk_speed("move_back", _start_pos)
		if v_back > v_base:
			walk_key = "move_back"
			v_base = v_back
	_check("speed_base_walk", absf(v_base - walk_speed) <= walk_speed * 0.1, "measured=%.2f expected=%.2f key=%s" % [v_base, walk_speed, walk_key])

	# --- A: Q outside the ult -> one aimed car --------------------------------
	await _wait_castable("q")
	var aim_a: Vector3 = _player.call("aim_flat_direction", _player.global_position)
	var fx0: int = _spy.events.size()
	var before_a: Array = _cars_real()
	_player.call("play_special")
	await _frames(24)
	var new_a: Array = _new_cars(before_a)
	_check("a_one_car_without_ult", new_a.size() == 1, "cars=%d" % new_a.size())
	var car_a: Node = new_a[0] if new_a.size() > 0 else null
	_check("a_aimed_car_follows_cursor", car_a != null and _dir(car_a).dot(aim_a) > 0.9999, "dot=%.5f" % (_dir(car_a).dot(aim_a) if car_a != null else -2.0))
	_check("a_first_car_action_id", car_a != null and int(car_a.get("_action_id")) > 0 and not bool(car_a.get("cosmetic")), "action_id=%s cosmetic=%s" % [str(car_a.get("_action_id") if car_a != null else -1), str(car_a.get("cosmetic") if car_a != null else true)])
	var fx_a: Array = _fx_cars(fx0)
	_check("a_first_car_fx", fx_a.size() == 1, "car_fx=%d" % fx_a.size())
	await _free_cars(new_a)

	# --- B: Q while Cyt's own ult domain is up -> two cars ---------------------
	await _frames(2)
	var r_ready: bool = await _wait_castable("r")
	_check("b_r_castable", r_ready, "r_ready=%s" % str(r_ready))
	_player.call("play_ult")
	await _frames(4)
	var domes: Array = get_nodes_in_group("domain_zone")
	var dome: Node3D = _player.get("_domain") as Node3D
	_check("b_ult_dome_spawned", domes.size() == 1 and dome != null and dome == domes[0] and bool(_player.call("cyt_ult_active")),
		"domes=%d dome=%s active=%s" % [domes.size(), str(dome != null), str(_player.call("cyt_ult_active"))])
	var dome_centre: Vector3 = dome.global_position if dome != null else Vector3.ZERO
	var dome_radius: float = float(dome.get("radius")) if dome != null else 0.0
	_check("b_dome_is_own", dome != null and dome.get_parent() == _main, "dome_parent=%s radius=%.2f" % [str(dome.get_parent().name if dome != null else "null"), dome_radius])

	# speed while the dome is up
	var v_ult: float = await _walk_speed(walk_key, _start_pos)
	var ratio: float = v_ult / maxf(v_base, 0.001)
	_check("c_cyt_faster_in_ult", absf(ratio - mult) <= 0.08 and absf(v_ult - walk_speed * mult) <= walk_speed * mult * 0.1,
		"base=%.2f ult=%.2f ratio=%.3f expected=%.3f (x%.2f)" % [v_base, v_ult, ratio, mult, mult])

	# Q cast with the dome up
	await _wait_castable("q")
	_aim_cursor_center()
	await _frames(2)
	var aim_b: Vector3 = _player.call("aim_flat_direction", _player.global_position)
	var fx1: int = _spy.events.size()
	var before_b: Array = _cars_real()
	_player.call("play_special")
	await _frames(24)
	var new_b: Array = _new_cars(before_b)
	_check("b_two_cars_during_ult", new_b.size() == 2, "cars=%d" % new_b.size())
	var aimed: Node = null
	var twin: Node = null
	if new_b.size() == 2:
		var d0: float = _dir(new_b[0]).dot(aim_b)
		var d1: float = _dir(new_b[1]).dot(aim_b)
		if d0 >= d1:
			aimed = new_b[0]
			twin = new_b[1]
		else:
			aimed = new_b[1]
			twin = new_b[0]
	_check("b_aimed_car_follows_cursor", aimed != null and _dir(aimed).dot(aim_b) > 0.9999, "dot=%.5f" % (_dir(aimed).dot(aim_b) if aimed != null else -2.0))
	if aimed != null and twin != null:
		var aimed_dir: Vector3 = _dir(aimed)
		var twin_dir: Vector3 = _dir(twin)
		var angle_deg: float = rad_to_deg(acos(clampf(aimed_dir.dot(twin_dir), -1.0, 1.0)))
		_check("b_twin_heading_differs_from_aimed", angle_deg >= MIN_ANGLE_DEG - 0.01 and twin_dir.dot(aim_b) <= cos(deg_to_rad(MIN_ANGLE_DEG)) + 0.001,
			"angle=%.2f deg (min %.1f) dot_aim=%.4f" % [angle_deg, MIN_ANGLE_DEG, twin_dir.dot(aim_b)])
		var spawn_t: Vector3 = _spawn_of(twin)
		var c_dx: float = spawn_t.x - dome_centre.x
		var c_dz: float = spawn_t.z - dome_centre.z
		var start_dist: float = Vector2(c_dx, c_dz).length()
		_check("b_twin_starts_on_dome_boundary", absf(start_dist - dome_radius) <= 0.1 and start_dist <= dome_radius + 0.01,
			"start_dist=%.3f dome_radius=%.3f (max at boundary)" % [start_dist, dome_radius])
		var to_centre := Vector3(-c_dx, 0.0, -c_dz).normalized()
		_check("b_twin_drives_through_centre", to_centre.dot(twin_dir) > 0.9999, "dot=%.5f" % to_centre.dot(twin_dir))
		var id_aim: int = int(aimed.get("_action_id"))
		var id_twin: int = int(twin.get("_action_id"))
		_check("b_both_cars_own_action_id", id_aim > 0 and id_twin > 0 and id_aim != id_twin and not bool(aimed.get("cosmetic")) and not bool(twin.get("cosmetic")),
			"aimed_id=%d twin_id=%d cosmetic=%s/%s" % [id_aim, id_twin, str(aimed.get("cosmetic")), str(twin.get("cosmetic"))])
		var fx_b: Array = _fx_cars(fx1)
		var fx_match := 0
		var fx_aim_ok := false
		var fx_twin_ok := false
		for e in fx_b:
			var ed: Array = e.get("d", [])
			if ed.size() != 3:
				continue
			var ev := Vector3(float(ed[0]), float(ed[1]), float(ed[2]))
			if absf(ev.dot(aim_b)) > 0.999 and absf(ev.dot(twin_dir)) <= cos(deg_to_rad(MIN_ANGLE_DEG)) + 0.001:
				fx_aim_ok = true
				fx_match += 1
			elif absf(ev.dot(twin_dir)) > 0.999:
				fx_twin_ok = true
				fx_match += 1
		var pos_gap := 0.0
		if fx_b.size() == 2:
			var p0: Array = fx_b[0].get("p", [])
			var p1: Array = fx_b[1].get("p", [])
			if p0.size() == 3 and p1.size() == 3:
				pos_gap = Vector3(float(p0[0]) - float(p1[0]), float(p0[1]) - float(p1[1]), float(p0[2]) - float(p1[2])).length()
		_check("b_both_cars_replicated_fx", fx_b.size() == 2 and fx_aim_ok and fx_twin_ok and fx_match == 2 and pos_gap > 1.0,
			"car_fx=%d aim_ok=%s twin_ok=%s spawn_gap=%.2f m" % [fx_b.size(), str(fx_aim_ok), str(fx_twin_ok), pos_gap])
	elif twin == null:
		_check("b_twin_present", false, "twin car missing (cars=%d)" % new_b.size())
	await _free_cars(new_b)

	# --- D: after the dome expires Q is back to one car -------------------------
	var waited := 0
	while bool(_player.call("cyt_ult_active")) and waited < 700:
		await physics_frame
		waited += 1
	_check("d_dome_expired", not bool(_player.call("cyt_ult_active")) and get_nodes_in_group("domain_zone").is_empty(), "waited=%d frames domes=%d" % [waited, get_nodes_in_group("domain_zone").size()])
	await _frames(2)
	await _wait_castable("q")
	var before_d: Array = _cars_real()
	_player.call("play_special")
	await _frames(24)
	var new_d: Array = _new_cars(before_d)
	_check("d_one_car_after_dome", new_d.size() == 1, "cars=%d" % new_d.size())
	await _free_cars(new_d)

	# --- E: Fulk Hulk-ult slam cooldown ----------------------------------------
	_player.global_position = _start_pos
	_player.velocity = Vector3.ZERO
	await _frames(4)
	_player.call("select_character", "fulk")
	await _frames(8)
	var fulk_rig: Node = _player.get("_fulk")
	_check("e_setup_fulk", str(_player.get("_char_id")) == "fulk" and fulk_rig != null, "char=%s rig=%s" % [str(_player.get("_char_id")), str(fulk_rig != null)])
	if fulk_rig == null:
		_finish()
		return
	var ult_ok: bool = bool(fulk_rig.call("start_ult"))
	await _frames(2)
	_check("e_hulk_on", ult_ok and bool(fulk_rig.get("in_ult")), "start_ult=%s in_ult=%s" % [str(ult_ok), str(fulk_rig.get("in_ult"))])
	var cd_total: float = float(_player.get("fulk_ult_slam_cooldown"))
	_check("e_cd_config", cd_total >= 0.8 and cd_total <= 1.2, "fulk_ult_slam_cooldown=%.2f" % cd_total)
	var aim_ok: bool = await _ensure_aim()
	_check("e_aim_hit", aim_ok, "aim_hit=%s" % str(aim_ok))

	# first slam
	await _airborne_attack()
	await _frames(2)
	var dashing1: bool = bool(_player.get("_fulk_dash"))
	_check("e_slam1_starts_dash", dashing1, "dash=%s cd=%.2f" % [str(dashing1), float(_player.get("_fulk_ult_slam_cd"))])
	var dash_wait := 0
	while bool(_player.get("_fulk_dash")) and dash_wait < 200:
		await physics_frame
		dash_wait += 1
	await _frames(2)
	var cd1: float = float(_player.get("_fulk_ult_slam_cd"))
	_check("e_slam1_sets_cooldown", cd1 > cd_total * 0.7 and cd1 <= cd_total + 0.01, "cd_left=%.3f total=%.2f dash_frames=%d" % [cd1, cd_total, dash_wait])

	# second attempt inside the cooldown -> refused
	await _airborne_attack()
	await _frames(2)
	var dashing2: bool = bool(_player.get("_fulk_dash"))
	var cd2: float = float(_player.get("_fulk_ult_slam_cd"))
	_check("e_slam_spam_refused", not dashing2 and cd2 > 0.0 and cd2 <= cd1,
		"dash=%s cd_left=%.3f (was %.3f) in_ult=%s" % [str(dashing2), cd2, cd1, str(fulk_rig.get("in_ult"))])

	# normal Q ground slam still works while the ult-slam cooldown runs
	var q_ready := await _wait_castable("q")
	var cd_before_q: float = float(_player.get("_fulk_ult_slam_cd"))
	_player.call("play_special")
	await _frames(3)
	var slam_time_q: float = float(fulk_rig.get("_slam_time"))
	var cd_after_q: float = float(_player.get("_fulk_ult_slam_cd"))
	_check("e_normal_q_slam_while_cd", q_ready and slam_time_q >= 0.0 and cd_before_q > 0.0 and cd_after_q > 0.0,
		"q_ready=%s slam_time=%.2f ult_cd_before=%.2f after=%.2f" % [str(q_ready), slam_time_q, cd_before_q, cd_after_q])

	# wait out the ult-slam cooldown and the Q slam, then a new ult slam is allowed
	var cool_wait := 0
	while (float(_player.get("_fulk_ult_slam_cd")) > 0.0 or bool(_player.get("_acting")) or float(fulk_rig.get("_slam_time")) >= 0.0 or bool(_player.get("_fulk_dash"))) and cool_wait < 240:
		await physics_frame
		cool_wait += 1
	await _frames(2)
	var cd_ready: float = float(_player.get("_fulk_ult_slam_cd"))
	var in_ult_now: bool = bool(fulk_rig.get("in_ult"))
	var aim_ok2: bool = await _ensure_aim()
	await _airborne_attack()
	await _frames(2)
	var dashing3: bool = bool(_player.get("_fulk_dash"))
	_check("e_slam_after_cooldown_allowed", cd_ready <= 0.0 and in_ult_now and aim_ok2 and dashing3,
		"cd_left=%.2f in_ult=%s aim=%s dash=%s waited=%d frames" % [cd_ready, str(in_ult_now), str(aim_ok2), str(dashing3), cool_wait])
	var dash_wait3 := 0
	while bool(_player.get("_fulk_dash")) and dash_wait3 < 200:
		await physics_frame
		dash_wait3 += 1
	await _frames(2)
	var cd3: float = float(_player.get("_fulk_ult_slam_cd"))
	_check("e_second_slam_sets_cooldown", cd3 > cd_total * 0.7 and cd3 <= cd_total + 0.01, "cd_left=%.3f total=%.2f" % [cd3, cd_total])

	_finish()
