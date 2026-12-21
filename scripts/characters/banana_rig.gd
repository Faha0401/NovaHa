extends Node3D
##
## Banana Man procedural rig.
##
## Walk: an over-the-top sassy/fabulous runway strut - hips swinging and
## twisting hard, legs crossing over each other, torso and arms swaying out,
## head rolling. Normal attack: two bananas in a row, the first from the
## right then the left hand (the next attack starts with the left hand).
## Q / R are not implemented yet.
##

signal spawned_banana(origin: Vector3, direction: Vector3, side: String)

const PB := preload("res://scripts/characters/pose_builder.gd")
const BalanceScript := preload("res://autoload/balance.gd")

const ATTACK_TIME := 0.62
## First throw window (arm A): wind-up [0, WINDUP_A_END], fling up to
## FLING_A_END, then settles back until RECOVER_A_END.
const WINDUP_A_END := 0.09
const FLING_A_END := 0.17
const RECOVER_A_END := 0.30
## Second throw window (arm B): starts while arm A is still settling.
const WINDUP_B_START := 0.16
const WINDUP_B_END := 0.28
const FLING_B_END := 0.36
const RELEASE_A := 0.17
const RELEASE_B := 0.36

const BONE_SUFFIXES: Array = [
	"Hips", "Spine", "Spine1", "Spine2", "Neck", "Head",
	"LeftShoulder", "LeftArm", "LeftForeArm", "LeftHand",
	"RightShoulder", "RightArm", "RightForeArm", "RightHand",
	"LeftUpLeg", "LeftLeg", "LeftFoot",
	"RightUpLeg", "RightLeg", "RightFoot",
]

# Character-space hand targets (this rig is ~0.98 units tall: shoulders at
# y~=0.473, rest hands at y~=0.466).
const IDLE_HAND_L := Vector3(-0.160, 0.310, -0.008)
const IDLE_HAND_R := Vector3(0.160, 0.310, -0.008)
const IDLE_ELBOW_L := Vector3(-1.0, -0.1, 0.15)
const IDLE_ELBOW_R := Vector3(1.0, -0.1, 0.15)
const WALK_ELBOW_L := Vector3(-1.0, 0.35, 0.25)
const WALK_ELBOW_R := Vector3(1.0, 0.35, 0.25)
const HIP_HAND_L := Vector3(-0.150, 0.330, 0.010)
const HIP_ELBOW_L := Vector3(-1.0, 0.0, 0.25)
## Throw hand targets.
const WINDUP_R := Vector3(0.215, 0.500, 0.090)
const WINDUP_L := Vector3(-0.215, 0.500, 0.090)
const FLING_R := Vector3(0.105, 0.380, -0.185)
const FLING_L := Vector3(-0.105, 0.380, -0.185)
const WINDUP_ELBOW_R := Vector3(1.0, 0.25, 0.35)
const WINDUP_ELBOW_L := Vector3(-1.0, 0.25, 0.35)
const FLING_ELBOW_R := Vector3(1.0, 0.20, 0.20)
const FLING_ELBOW_L := Vector3(-1.0, 0.20, 0.20)

var in_ult: bool = false
var cosmetic: bool = false

var _skel: Skeleton3D
var _model: Node3D
var _visual: Node3D
var _space: Dictionary = {}
var _idx: Dictionary = {}
var _rest_rot: Array[Quaternion] = []
var _rest_global: Array[Quaternion] = []
var _rest_head: Array[Vector3] = []
var _rig_fix: Quaternion = Quaternion.IDENTITY
var _hips_idx: int = -1
var _hips_rest_pos: Vector3 = Vector3.ZERO

var _time: float = 0.0
var _speed: float = 0.0
var _phase: float = 0.0

var _throw_time: float = -1.0
var _throw_dir: Vector3 = Vector3.ZERO
var _first_side: String = "Right"
var _released_a: bool = false
var _released_b: bool = false
## Q peel toss (single underhand/overhand toss, no banana spawn signal).
var _peel_time: float = -1.0


func setup(skeleton: Skeleton3D, model_container: Node3D, visual: Node3D) -> void:
	_skel = skeleton
	_model = model_container
	_visual = visual

	_skel.reset_bone_poses()
	_skel.force_update_all_bone_transforms()
	_space = PB.space(_skel)
	var count: int = _skel.get_bone_count()
	_rest_rot.clear()
	_rest_global.clear()
	_rest_head.clear()
	for i in count:
		_rest_rot.append(_skel.get_bone_pose_rotation(i))
	for i in count:
		_rest_global.append(_skel.get_bone_global_pose(i).basis.get_rotation_quaternion())
		_rest_head.append(_skel.get_bone_global_pose(i).origin)
	for suffix in BONE_SUFFIXES:
		for i in count:
			if _skel.get_bone_name(i).ends_with(suffix):
				_idx[suffix] = i
				break
	_hips_idx = int(_idx.get("Hips", -1))
	if _hips_idx >= 0:
		_hips_rest_pos = _skel.get_bone_pose_position(_hips_idx)

	# Detect the armature rotation from the rest T-pose. The left arm must land
	# on character -X (this rig's rest pose has both arms along +-X).
	var arm_bone: int = int(_idx.get("LeftArm", -1))
	var hand_bone: int = int(_idx.get("LeftHand", -1))
	if arm_bone >= 0 and hand_bone >= 0:
		var span: Vector3 = _rest_head[hand_bone] - _rest_head[arm_bone]
		if absf(span.z) > absf(span.x):
			_rig_fix = Quaternion(Vector3.UP, -PI * 0.5 * signf(span.z))
		elif span.x > 0.0:
			_rig_fix = Quaternion(Vector3.UP, PI)


func _process(delta: float) -> void:
	if _skel == null:
		return
	_advance(delta)
	_pose()
	_skel.force_update_all_bone_transforms()


# --- public triggers --------------------------------------------------------

func set_speed(speed: float) -> void:
	_speed = speed


## Starts the double banana throw toward `direction` (world). `first_side` is
## the hand that throws first ("Right" or "Left"); the other hand follows.
func start_throw(direction: Vector3 = Vector3.ZERO, first_side: String = "Right") -> bool:
	if _throw_time >= 0.0 or _peel_time >= 0.0:
		return false
	_throw_time = 0.0
	_released_a = false
	_released_b = false
	_throw_dir = direction
	_first_side = "Left" if first_side == "Left" else "Right"
	return true


## Q: toss a single banana peel toward `direction` (world). No banana is
## spawned by this gesture - the controller handles the peel itself.
func start_peel(direction: Vector3 = Vector3.ZERO) -> bool:
	if _throw_time >= 0.0 or _peel_time >= 0.0:
		return false
	_peel_time = 0.0
	_throw_dir = direction
	return true


## R: ultra-sassy mode (attack speed multiplier applied to the throw timer).
func start_ult() -> void:
	in_ult = true


func stop_ult() -> void:
	in_ult = false


func is_in_ult() -> bool:
	return in_ult


func is_throwing() -> bool:
	return _throw_time >= 0.0 or _peel_time >= 0.0


# --- timers -----------------------------------------------------------------

func _advance(delta: float) -> void:
	_time += delta

	if _throw_time >= 0.0:
		var rate: float = BalanceScript.num("banana.ult_as_mult", 1.3) if in_ult else 1.0
		_throw_time += delta * maxf(0.1, rate)
		if not _released_a and _throw_time >= RELEASE_A:
			_released_a = true
			_release_banana(_first_side)
		if not _released_b and _throw_time >= RELEASE_B:
			_released_b = true
			_release_banana(_other(_first_side))
		if _throw_time >= ATTACK_TIME:
			_throw_time = -1.0
			_released_a = false
			_released_b = false

	if _peel_time >= 0.0:
		_peel_time += delta
		if _peel_time >= maxf(0.1, BalanceScript.num("banana.peel_throw_time", 0.45)):
			_peel_time = -1.0

	var moving: bool = _speed > 0.15
	if moving:
		_phase += delta * TAU * clampf(_speed / 2.0, 1.2, 3.6)
	else:
		_phase = 0.0


func _other(side: String) -> String:
	return "Left" if side == "Right" else "Right"


# --- pose -------------------------------------------------------------------

func _pose() -> void:
	_skel.reset_bone_poses()
	if _hips_idx >= 0:
		_skel.set_bone_pose_position(_hips_idx, _hips_rest_pos)
	if _throw_time >= 0.0 or _peel_time >= 0.0:
		_pose_throw()
		return
	if _speed > 0.15:
		_pose_walk()
	else:
		_pose_idle()


## Standing pose: hip popped to one side, one hand on the hip, the other
## dangling and swaying, head rolled.
func _pose_idle() -> void:
	var sway := sin(_time * 1.8)
	if _hips_idx >= 0:
		_skel.set_bone_pose_position(_hips_idx, _hips_rest_pos + Vector3(0.024, 0.0, 0.0))
	_set_rot("Spine", PB.axis_delta(2.0, 9.0 + 3.0 * sway, 3.0 * sway))
	_set_rot("Spine1", PB.axis_delta(1.0, 5.0, 2.0 * sway))
	_set_rot("Spine2", PB.axis_delta(0.0, 2.0, 0.0))
	_set_rot("Neck", PB.axis_delta(0.0, -4.0, 0.0))
	_set_rot("Head", PB.axis_delta(-2.0 + 3.0 * sin(_time * 1.2 + 0.4), -7.0, 5.0 * sway))
	_set_rot("LeftUpLeg", PB.axis_delta(3.0, 5.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(-5.0, 11.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-7.0, 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-15.0, 0.0, 0.0))
	_pose_arm("Left", HIP_HAND_L + Vector3(0.0, 0.0, 0.010 * sway), HIP_ELBOW_L)
	_pose_arm("Right", IDLE_HAND_R + Vector3(0.015 * sway, 0.0, 0.006 * sway), IDLE_ELBOW_R)


## The fabulous runway strut: hips swinging and twisting hard, legs crossing
## over the centre line, torso counter-twisting and rolling, arms flared out
## and swaying, head rolling with an attitude.
func _pose_walk() -> void:
	var s := sin(_phase)
	var sway := sin(_phase * 0.5 + 0.4)
	var s2 := sin(_phase * 2.0 + 0.2)

	_pose_catwalk_legs(s)

	# Big hip pop and twist (hips position sways side to side + bounce).
	if _hips_idx >= 0:
		_skel.set_bone_pose_position(_hips_idx,
			_hips_rest_pos + Vector3(0.030 * sway, 0.020 * absf(s) + 0.006, 0.0))

	_set_rot("Spine", PB.axis_delta(4.0 + 4.0 * s2, 16.0 * sway, -22.0 * s))
	_set_rot("Spine1", PB.axis_delta(2.0, 10.0 * sway, -13.0 * s))
	_set_rot("Spine2", PB.axis_delta(1.0, 5.0 * sway, -6.0 * s))
	_set_rot("Neck", PB.axis_delta(-2.0, -7.0 * sway, 10.0 * s))
	_set_rot("Head", PB.axis_delta(-3.0 + 4.0 * s2, -11.0 * sway, 16.0 * s))

	# Arms flared out, elbows bent, swaying like a runway walk.
	var base_y: float = 0.420 + 0.040 * absf(s)
	_pose_arm("Left", Vector3(-0.238, base_y + 0.035 * s, 0.015 + 0.100 * s), WALK_ELBOW_L)
	_pose_arm("Right", Vector3(0.238, base_y - 0.035 * s, 0.015 - 0.100 * s), WALK_ELBOW_R)


func _pose_catwalk_legs(s: float) -> void:
	# Legs swing across the centre line: the forward leg's foot lands on the
	# other side of the body's centre line.
	_set_rot("LeftUpLeg", PB.axis_delta(42.0 * s, 15.0 * s, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(-42.0 * s, 15.0 * s, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-(12.0 + 58.0 * maxf(0.0, -s)), 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-(12.0 + 58.0 * maxf(0.0, s)), 0.0, 0.0))


## One arm's throw motion at local time `t` (seconds since `start`). Returns
## {target, elbow, yaw, lean}: yaw/lean are degrees of torso twist/lean from
## this arm; 0 once the arm is back to its idle hang.
func _arm_throw_at(side: String, t: float, start: float, wind_end: float, fling_end: float, recover_end: float) -> Dictionary:
	var right: bool = side == "Right"
	var rest: Vector3 = IDLE_HAND_R if right else IDLE_HAND_L
	var wind: Vector3 = WINDUP_R if right else WINDUP_L
	var fling: Vector3 = FLING_R if right else FLING_L
	var elbow_idle: Vector3 = IDLE_ELBOW_R if right else IDLE_ELBOW_L
	var elbow_wind: Vector3 = WINDUP_ELBOW_R if right else WINDUP_ELBOW_L
	var elbow_fling: Vector3 = FLING_ELBOW_R if right else FLING_ELBOW_L
	# Boatship convention: wind-up twists the throwing shoulder back (negative
	# yaw for the right arm), the fling swings it forward.
	var yaw_sign: float = 1.0 if right else -1.0

	var target: Vector3 = rest
	var elbow: Vector3 = elbow_idle
	var yaw: float = 0.0
	var lean: float = 0.0
	if t < start or t >= recover_end:
		return {"target": target, "elbow": elbow, "yaw": 0.0, "lean": 0.0}
	if t < wind_end:
		var u: float = _smooth(clampf((t - start) / maxf(0.001, wind_end - start), 0.0, 1.0))
		target = rest.lerp(wind, u)
		elbow = elbow_idle.lerp(elbow_wind, u)
		yaw = yaw_sign * (-18.0 * u)
		lean = -7.0 * u
	elif t < fling_end:
		var u2: float = clampf((t - wind_end) / maxf(0.001, fling_end - wind_end), 0.0, 1.0)
		u2 = u2 * u2
		target = wind.lerp(fling, u2)
		elbow = elbow_wind.lerp(elbow_fling, u2)
		yaw = yaw_sign * (-18.0 + 34.0 * u2)
		lean = -7.0 + 18.0 * u2
	else:
		var u3: float = clampf((t - fling_end) / maxf(0.001, recover_end - fling_end), 0.0, 1.0)
		var rec: float = _smooth(u3)
		target = fling.lerp(rest, rec)
		elbow = elbow_fling.lerp(elbow_idle, rec)
		yaw = yaw_sign * 16.0 * (1.0 - rec)
		lean = 11.0 * (1.0 - rec)
	return {"target": target, "elbow": elbow, "yaw": yaw, "lean": lean}


## The double banana throw: arm A (first side) winds up/flings, then arm B
## (the other hand) follows while arm A settles back. Legs keep the catwalk
## going while moving, or take the popped-hip planted stance otherwise.
func _pose_throw() -> void:
	var peel: bool = _peel_time >= 0.0
	var t: float = _peel_time if peel else _throw_time
	var side_a: String = "Right" if peel else _first_side
	var side_b: String = _other(side_a)
	var pa: Dictionary = _arm_throw_at(side_a, t, 0.0, WINDUP_A_END, FLING_A_END, RECOVER_A_END)
	var pb: Dictionary = _arm_throw_at(side_b, t, WINDUP_B_START, WINDUP_B_END, FLING_B_END, ATTACK_TIME)
	if peel:
		# Single-hand toss: the off hand hangs at its idle position.
		pb = _arm_throw_at(side_b, -1.0, WINDUP_B_START, WINDUP_B_END, FLING_B_END, ATTACK_TIME)

	if _speed > 0.15:
		_pose_catwalk_legs(sin(_phase))
		if _hips_idx >= 0:
			_skel.set_bone_pose_position(_hips_idx,
				_hips_rest_pos + Vector3(0.030 * sin(_phase * 0.5 + 0.4), 0.020 * absf(sin(_phase)) + 0.006, 0.0))
	else:
		if _hips_idx >= 0:
			_skel.set_bone_pose_position(_hips_idx, _hips_rest_pos + Vector3(0.022, 0.0, 0.0))
		_set_rot("LeftUpLeg", PB.axis_delta(4.0, 5.0, 0.0))
		_set_rot("RightUpLeg", PB.axis_delta(-5.0, 11.0, 0.0))
		_set_rot("LeftLeg", PB.axis_delta(-7.0, 0.0, 0.0))
		_set_rot("RightLeg", PB.axis_delta(-15.0, 0.0, 0.0))

	var lean: float = float(pa["lean"]) + float(pb["lean"])
	var yaw: float = float(pa["yaw"]) + float(pb["yaw"])
	_set_rot("Spine", PB.axis_delta(lean * 0.45, 6.0, yaw * 0.45))
	_set_rot("Spine1", PB.axis_delta(lean * 0.30, 3.0, yaw * 0.35))
	_set_rot("Spine2", PB.axis_delta(lean * 0.25, 0.0, yaw * 0.20))
	_set_rot("Neck", PB.axis_delta(-lean * 0.25, -3.0, -yaw * 0.30))
	_set_rot("Head", PB.axis_delta(-lean * 0.25, -6.0, -yaw * 0.30 + 8.0 * 0.0))

	if side_a == "Right":
		_pose_arm("Right", pa["target"], pa["elbow"])
		_pose_arm("Left", pb["target"], pb["elbow"])
	else:
		_pose_arm("Left", pa["target"], pa["elbow"])
		_pose_arm("Right", pb["target"], pb["elbow"])


# --- pose helpers (character-space deltas) ----------------------------------

func _set_rot(suffix: String, delta: Quaternion) -> void:
	var i: int = int(_idx.get(suffix, -1))
	if i < 0:
		return
	var q: Quaternion = _rig_fix * delta * _rig_fix.inverse()
	_skel.set_bone_pose_rotation(i, PB.local_for(_space, _skel, i, q))


func _pose_arm(side: String, target: Vector3, hint: Vector3) -> void:
	var target_s: Vector3 = _rig_fix.inverse() * target
	var hint_s: Vector3 = _rig_fix.inverse() * hint
	var arm: int = int(_idx.get(side + "Arm", -1))
	var fore: int = int(_idx.get(side + "ForeArm", -1))
	var hand: int = int(_idx.get(side + "Hand", -1))
	if arm < 0 or fore < 0 or hand < 0:
		return
	var sh_pos: Vector3 = _rest_head[arm]
	var v1: Vector3 = _rest_head[fore] - _rest_head[arm]
	var v2: Vector3 = _rest_head[hand] - _rest_head[fore]
	var l1: float = v1.length()
	var l2: float = v2.length()
	var to_t: Vector3 = target_s - sh_pos
	var dist: float = clampf(to_t.length(), 0.02, l1 + l2 - 0.002)
	var dir_st: Vector3 = to_t.normalized()
	var cos_a: float = clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
	var a: float = acos(cos_a)
	var perp: Vector3 = hint_s - dir_st * hint_s.dot(dir_st)
	if perp.length() < 0.0001:
		perp = Vector3(0.0, -1.0, 0.0)
	perp = perp.normalized()
	var d_arm: Vector3 = (dir_st * cos(a) + perp * sin(a)).normalized()
	var elbow: Vector3 = sh_pos + d_arm * l1
	var hand_pos: Vector3 = sh_pos + dir_st * dist
	var d_fore: Vector3 = (hand_pos - elbow).normalized()

	var d_arm_q: Quaternion = _quat_between(v1.normalized(), d_arm)
	var d_fore_q: Quaternion = _quat_between(v2.normalized(), d_fore)
	var g_arm: Quaternion = d_arm_q * _rest_global[arm]
	var g_fore: Quaternion = d_fore_q * _rest_global[fore]
	var g_hand: Quaternion = d_fore_q * _rest_global[hand]
	var parent: int = _skel.get_bone_parent(arm)
	var g_parent: Quaternion = _rest_global[parent] if parent >= 0 else Quaternion.IDENTITY

	_skel.set_bone_pose_rotation(arm, g_parent.inverse() * g_arm)
	_skel.set_bone_pose_rotation(fore, g_arm.inverse() * g_fore)
	_skel.set_bone_pose_rotation(hand, g_fore.inverse() * g_hand)


func _quat_between(a: Vector3, b: Vector3) -> Quaternion:
	a = a.normalized()
	b = b.normalized()
	var d: float = clampf(a.dot(b), -1.0, 1.0)
	if d > 0.99999:
		return Quaternion.IDENTITY
	if d < -0.99999:
		var axis: Vector3 = a.cross(Vector3.UP)
		if axis.length() < 0.001:
			axis = a.cross(Vector3.RIGHT)
		return Quaternion(axis.normalized(), PI)
	return Quaternion(a.cross(b).normalized(), acos(d))


func _smooth(t: float) -> float:
	return t * t * (3.0 - 2.0 * t)


func _palm_point(side: String) -> Vector3:
	var hand: int = int(_idx.get(side + "Hand", -1))
	var fore: int = int(_idx.get(side + "ForeArm", -1))
	if hand < 0 or fore < 0:
		return Vector3.ZERO
	var hand_pos: Vector3 = _skel.get_bone_global_pose(hand).origin
	var fore_pos: Vector3 = _skel.get_bone_global_pose(fore).origin
	var dir := (hand_pos - fore_pos).normalized()
	return hand_pos + dir * 0.03


func _palm_world(side: String) -> Vector3:
	return _skel.global_transform * _palm_point(side)


func _release_banana(side: String) -> void:
	var palm: Vector3 = _palm_world(side)
	var facing: Vector3 = _throw_dir
	if facing.length() < 0.001:
		facing = -_visual.global_basis.z
	facing = facing.normalized()
	# One right + one left: fan the two bananas apart a little.
	var spread: float = deg_to_rad(maxf(0.0, BalanceScript.num("banana.spread_deg", 4.0)))
	var yaw_off: float = -spread if side == "Right" else spread
	var dir: Vector3 = Basis(Vector3.UP, yaw_off) * facing
	var origin: Vector3 = palm + facing * 0.10 + Vector3(0.0, 0.02, 0.0)
	spawned_banana.emit(origin, dir, side)
