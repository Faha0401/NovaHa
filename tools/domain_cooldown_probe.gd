extends SceneTree
##
## Cyt ultimate cooldown / active-dome gate probe (headless).
##
##   godot --headless --fixed-fps 60 --path . --script tools/domain_cooldown_probe.gd
##
## Regression for D3 (v1.0 audit): casting Cyt's R while a domain dome was
## already active ran _begin_skill("r", 20, 8) BEFORE _spawn_domain(), and
## _spawn_domain() silently refused to create a second dome. A Cyt whose R was
## ready while a peer's dome stood (PvP, two Cyts) lost the full 20 s cooldown
## and got no dome. Drives the real main.tscn Player through the real
## "ultimate" InputMap key and checks both the skill timers AND the R slot of
## the skill HUD (SkillHud.update_slots -> SkillSlot.cooldown / duration):
##   A foreign dome active while R is ready: R is refused -> no second dome,
##     no duration, NO cooldown, no ult pose, HUD R slot stays idle; the R
##     stays ready once the foreign dome expires.
##   B own cast: one dome, duration running, cooldown not started yet.
##   C mashing R while the own dome is active: still one dome, the duration
##     keeps counting down (no reset), no cooldown, HUD duration continues.
##   D own dome expires: duration ran out -> the 20 s cooldown starts (timers
##     and HUD).
##   E R during that cooldown: refused, no dome, the cooldown keeps counting
##     (not restarted), HUD cooldown continues.
##   F cooldown over: R casts again -> a second dome with a fresh duration and
##     the HUD shows the new duration.
##
## Prints "[domain-cooldown] PASS|FAIL <name>: <detail>" lines and a RESULT
## line; exit code 0 only when every check passed.
##

const KEY := "cyt_r"
const CD_TOTAL := 20.0
const DUR_TOTAL := 8.0

var _failures: Array[String] = []
var _player: CharacterBody3D = null
var _dome_script: Script = null


func _initialize() -> void:
	_run.call_deferred()


func _check(name: String, ok: bool, detail: String) -> void:
	print("[domain-cooldown] %s %s: %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures.append(name)


func _frames(n: int) -> void:
	for i in n:
		await physics_frame


func _dget(key: String) -> float:
	var d: Variant = _player.get(key)
	if d is Dictionary:
		return float((d as Dictionary).get(KEY, 0.0))
	return 0.0


func _cd() -> float:
	return _dget("_skill_cd")


func _dur() -> float:
	return _dget("_skill_dur")


func _total() -> float:
	return _dget("_skill_total")


func _dur_total() -> float:
	return _dget("_skill_dur_total")


func _ready_r() -> bool:
	return bool(_player.call("_skill_ready", "r"))


func _domes() -> Array:
	return get_nodes_in_group("domain_zone")


## The R slot of the skill HUD (scripts/ui/skill_hud.gd SkillSlot), or null.
func _hud_r() -> Object:
	var hud: Variant = _player.get("_skill_hud")
	if hud == null or not is_instance_valid(hud):
		return null
	var slot: Variant = (hud as Object).get("_r")
	if slot != null and is_instance_valid(slot):
		return slot as Object
	return null


func _hud_cd() -> float:
	var slot := _hud_r()
	return float(slot.get("cooldown")) if slot != null else -1.0


func _hud_dur() -> float:
	var slot := _hud_r()
	return float(slot.get("duration")) if slot != null else -1.0


## Presses the real "ultimate" key (R, physical keycode 82) through Input, the
## same path Player._unhandled_input sees when the R key is pressed.
func _press_ult() -> void:
	var down := InputEventKey.new()
	down.physical_keycode = KEY_R
	down.keycode = KEY_R
	down.pressed = true
	Input.parse_input_event(down)
	Input.flush_buffered_events()
	var up := InputEventKey.new()
	up.physical_keycode = KEY_R
	up.keycode = KEY_R
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()


func _make_dome(main: Node3D, pos: Vector3, dur: float) -> Node3D:
	var dome := _dome_script.new() as Node3D
	dome.set("radius", 8.0)
	dome.set("duration", dur)
	main.add_child(dome)
	dome.global_position = pos
	return dome


func _finish() -> void:
	print("[domain-cooldown] RESULT failures=%d %s" % [_failures.size(), str(_failures) if not _failures.is_empty() else "ALL PASS"])
	quit(0 if _failures.is_empty() else 1)


func _run() -> void:
	await process_frame
	_dome_script = load("res://scripts/characters/domain_expansion.gd") as Script
	var packed: PackedScene = load("res://scenes/main.tscn") as PackedScene
	if packed == null or _dome_script == null:
		_check("setup_load", false, "main.tscn / domain_expansion.gd failed to load")
		_finish()
		return
	var main: Node3D = packed.instantiate() as Node3D
	root.add_child(main)
	await _frames(20)
	_player = main.get_node_or_null("Player") as CharacterBody3D
	if _player == null:
		_check("setup_player", false, "Player node missing in main.tscn")
		_finish()
		return
	_player.global_position = Vector3(0.0, 0.05, 26.0)
	await _frames(10)
	if str(_player.get("_char_id")) != "cyt":
		_player.call("select_character", "cyt")
		await _frames(4)
	await _frames(10)
	_check("setup_cyt", str(_player.get("_char_id")) == "cyt", "char=%s" % str(_player.get("_char_id")))
	_check("setup_idle", _ready_r() and _domes().is_empty() and _cd() <= 0.0 and _dur() <= 0.0 and not bool(_player.get("_acting")),
		"ready=%s domes=%d cd=%.2f dur=%.2f acting=%s" % [str(_ready_r()), _domes().size(), _cd(), _dur(), str(_player.get("_acting"))])
	var hud_ok := _hud_r() != null
	_check("setup_hud_slot", hud_ok, "HUD R slot reachable=%s cd=%s dur=%s" % [str(hud_ok), str(_hud_cd()), str(_hud_dur())])

	# --- A: foreign (peer) dome active while the local R is ready -------------
	var foreign := _make_dome(main, Vector3(40.0, 0.0, 26.0), 3.0)
	await _frames(2)
	_check("a_foreign_dome_up", _domes().size() == 1 and _domes()[0] == foreign and _ready_r(),
		"domes=%d ready=%s cd=%.2f dur=%.2f" % [_domes().size(), str(_ready_r()), _cd(), _dur()])
	var acting_before := bool(_player.get("_acting"))
	var clip_before := str(_player.get("_action_clip"))
	_press_ult()
	await _frames(3)
	_check("a_no_second_dome", _domes().size() == 1 and _domes()[0] == foreign,
		"domes=%d (only the foreign dome, same instance=%s)" % [_domes().size(), str(not _domes().is_empty() and _domes()[0] == foreign)])
	_check("a_r_not_consumed", _ready_r() and _cd() <= 0.0 and _dur() <= 0.0 and _total() <= 0.0 and _dur_total() <= 0.0,
		"ready=%s cd=%.3f dur=%.3f total=%.2f dur_total=%.2f (was ready, must stay ready)" % [
			str(_ready_r()), _cd(), _dur(), _total(), _dur_total()])
	_check("a_no_ult_pose", bool(_player.get("_acting")) == acting_before and str(_player.get("_action_clip")) == clip_before,
		"acting=%s (was %s) clip='%s' (was '%s')" % [str(_player.get("_acting")), str(acting_before), str(_player.get("_action_clip")), clip_before])
	if hud_ok:
		_check("a_hud_idle", _hud_cd() <= 0.0 and _hud_dur() <= 0.0, "HUD R slot cd=%.3f dur=%.3f" % [_hud_cd(), _hud_dur()])

	# Let the foreign dome expire; R must still be ready (nothing was consumed).
	var waited := 0
	while is_instance_valid(foreign) and not foreign.is_queued_for_deletion() and waited < 400:
		await physics_frame
		waited += 1
	await _frames(3)
	var foreign_gone := not is_instance_valid(foreign) or foreign.is_queued_for_deletion()
	_check("a_foreign_expired_r_ready", foreign_gone and _ready_r() and _cd() <= 0.0 and _dur() <= 0.0,
		"foreign freed=%s (waited %d), ready=%s cd=%.3f dur=%.3f" % [str(foreign_gone), waited, str(_ready_r()), _cd(), _dur()])

	# --- B: own cast -----------------------------------------------------------
	_press_ult()
	await _frames(2)
	var domes_b := _domes()
	var own: Node3D = domes_b[0] if not domes_b.is_empty() else null
	var dur_b := _dur()
	_check("b_cast_spawns_dome", domes_b.size() == 1 and own != null and own != foreign,
		"domes=%d at %s" % [domes_b.size(), str(own.global_position) if own != null else "none"])
	_check("b_duration_started", dur_b > DUR_TOTAL - 0.2 and dur_b <= DUR_TOTAL and _total() == CD_TOTAL and _dur_total() == DUR_TOTAL,
		"dur=%.3f dur_total=%.2f total=%.2f" % [dur_b, _dur_total(), _total()])
	_check("b_cooldown_waits_for_duration", _cd() <= 0.0 and not _ready_r(), "cd=%.3f ready=%s" % [_cd(), str(_ready_r())])
	if hud_ok:
		_check("b_hud_duration", _hud_dur() > DUR_TOTAL - 0.2 and _hud_dur() <= DUR_TOTAL and _hud_cd() <= 0.0,
			"HUD R slot dur=%.3f cd=%.3f" % [_hud_dur(), _hud_cd()])

	# --- C: mash R while the own dome is active --------------------------------
	var max_rise := 0.0
	var max_dur := _dur()
	var dome_ok := true
	var presses := 0
	for i in 60:  # 1 s
		if i % 12 == 0:
			_press_ult()
			presses += 1
		await physics_frame
		var d := _dur()
		max_rise = maxf(max_rise, d - max_dur)
		if d > max_dur:
			max_dur = d
		if _domes().size() != 1 or _domes()[0] != own:
			dome_ok = false
	_check("c_still_one_dome", dome_ok, "domes=%d same_own=%s presses=%d" % [_domes().size(), str(not _domes().is_empty() and _domes()[0] == own), presses])
	_check("c_duration_not_reset", max_rise <= 0.001 and _dur() < dur_b - 0.9,
		"dur=%.3f (%.3f after cast), max rise=%.4f, total=%.2f" % [_dur(), dur_b, max_rise, _total()])
	_check("c_no_cooldown_yet", _cd() <= 0.0 and _total() == CD_TOTAL and _dur_total() == DUR_TOTAL and not _ready_r(),
		"cd=%.3f total=%.2f dur_total=%.2f ready=%s" % [_cd(), _total(), _dur_total(), str(_ready_r())])
	if hud_ok:
		_check("c_hud_duration_continues", _hud_dur() > 0.0 and _hud_dur() < dur_b - 0.9 and _hud_cd() <= 0.0,
			"HUD R slot dur=%.3f cd=%.3f" % [_hud_dur(), _hud_cd()])

	# --- D: own dome expires -> the 20 s cooldown starts -----------------------
	waited = 0
	while is_instance_valid(own) and not own.is_queued_for_deletion() and waited < 700:
		await physics_frame
		waited += 1
	await _frames(3)
	var own_gone := not is_instance_valid(own) or own.is_queued_for_deletion()
	var cd_d := _cd()
	_check("d_own_expired_cooldown_starts", own_gone and cd_d > CD_TOTAL - 0.5 and cd_d <= CD_TOTAL and _dur() <= 0.0 and not _ready_r(),
		"own freed=%s (waited %d), cd=%.3f dur=%.3f ready=%s" % [str(own_gone), waited, cd_d, _dur(), str(_ready_r())])
	_check("d_dome_gone", _domes().is_empty(), "domes=%d" % _domes().size())
	if hud_ok:
		_check("d_hud_cooldown", _hud_cd() > 0.0 and _hud_cd() <= CD_TOTAL and _hud_dur() <= 0.0,
			"HUD R slot cd=%.3f dur=%.3f" % [_hud_cd(), _hud_dur()])

	# --- E: R during the cooldown is refused and does not restart it ----------
	await _frames(120)  # 2 s into the cooldown
	var cd_before := _cd()
	_press_ult()
	await _frames(3)
	_check("e_cooldown_refuses_cast", _domes().is_empty() and not _ready_r() and _cd() <= cd_before + 0.001 and _cd() > 0.0,
		"domes=%d ready=%s cd=%.3f (before press %.3f, .total=%.2f)" % [_domes().size(), str(_ready_r()), _cd(), cd_before, _total()])
	if hud_ok:
		_check("e_hud_cooldown_continues", _hud_cd() > 0.0 and _hud_cd() <= cd_before + 0.001, "HUD R slot cd=%.3f (before %.3f)" % [_hud_cd(), cd_before])

	# --- F: cooldown over -> R casts again -------------------------------------
	waited = 0
	while not _ready_r() and waited < 1600:
		await physics_frame
		waited += 1
	_check("f_cooldown_over", _ready_r() and _cd() <= 0.0, "ready=%s cd=%.3f (waited %d frames)" % [str(_ready_r()), _cd(), waited])
	_press_ult()
	await _frames(2)
	var domes_f := _domes()
	var own2: Node3D = domes_f[0] if not domes_f.is_empty() else null
	_check("f_recsat_spawns_second_dome", domes_f.size() == 1 and own2 != null and own2 != own,
		"domes=%d at %s" % [domes_f.size(), str(own2.global_position) if own2 != null else "none"])
	_check("f_fresh_duration", _dur() > DUR_TOTAL - 0.2 and _dur() <= DUR_TOTAL and _total() == CD_TOTAL and _cd() <= 0.0,
		"dur=%.3f total=%.2f cd=%.3f" % [_dur(), _total(), _cd()])
	if hud_ok:
		_check("f_hud_duration_again", _hud_dur() > DUR_TOTAL - 0.2 and _hud_dur() <= DUR_TOTAL and _hud_cd() <= 0.0,
			"HUD R slot dur=%.3f cd=%.3f" % [_hud_dur(), _hud_cd()])

	if main != null and is_instance_valid(main):
		main.queue_free()
	await process_frame
	await process_frame
	_finish()
