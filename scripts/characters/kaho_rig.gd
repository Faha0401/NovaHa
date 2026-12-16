extends Node3D
##
## Kaho's pose rig: goofy run (huge arm/leg swings, head steady) + the
## "command" pose (right arm straight forward pointing the way) used by all
## three of his skills.
##

const PB := preload("res://scripts/characters/pose_builder.gd")

## The armature of the Mixamo rig is rotated 90 degrees (arms extend along Z in
## skeleton space); this maps character-space deltas onto it.
const RIG_FIX := Quaternion(Vector3.UP, -PI * 0.5)

const COMMAND_TIME := 0.65
const ATTACK_TIME := 0.45

const BONE_SUFFIXES: Array = [
	"Spine", "Spine1", "Spine2", "Neck", "Head",
	"LeftArm", "LeftForeArm", "LeftHand",
	"RightArm", "RightForeArm", "RightHand",
	"LeftUpLeg", "LeftLeg", "LeftFoot",
	"RightUpLeg", "RightLeg", "RightFoot",
]

# Character-space hand targets.
const STAND_HAND_L := Vector3(-0.150, 0.320, -0.015)
const STAND_HAND_R := Vector3(0.150, 0.320, -0.015)
const STAND_ELBOW_L := Vector3(-1.0, 0.2, 0.2)
const STAND_ELBOW_R := Vector3(1.0, 0.2, 0.2)
const POINT_HAND_R := Vector3(0.120, 0.490, -0.170)
const POINT_ELBOW_R := Vector3(1.0, -0.1, -0.25)
const POINT_HAND_L := Vector3(-0.175, 0.360, 0.030)
const POINT_ELBOW_L := Vector3(-1.0, -0.1, 0.25)

## Set on RemotePlayer rigs: the command animation still plays; no damage
## originates in this rig (the robots/lasers are local-only).
var cosmetic: bool = false

var _skel: Skeleton3D
var _model: Node3D
var _visual: Node3D
var _space: Dictionary = {}
var _idx: Dictionary = {}
var _bone_count: int = 0
var _rest_global: Array[Quaternion] = []
var _rest_head: Array[Vector3] = []
var _rest_pos: Array[Vector3] = []
var _rig_fix: Quaternion = Quaternion.IDENTITY

var _speed: float = 0.0
var _phase: float = 0.0
var _command_time: float = -1.0


func setup(skeleton: Skeleton3D, model_container: Node3D, visual: Node3D) -> void:
	_skel = skeleton
	_model = model_container
	_visual = visual
	_skel.reset_bone_poses()
	_skel.force_update_all_bone_transforms()
	_space = PB.space(_skel)
	_bone_count = _skel.get_bone_count()
	_rest_global.clear()
	_rest_head.clear()
	_rest_pos.clear()
	for i in _bone_count:
		_rest_global.append(_skel.get_bone_global_pose(i).basis.get_rotation_quaternion())
		_rest_head.append(_skel.get_bone_global_pose(i).origin)
		_rest_pos.append(_skel.get_bone_pose_position(i))
	for suffix in BONE_SUFFIXES:
		for i in _bone_count:
			if _skel.get_bone_name(i).ends_with(suffix):
				_idx[suffix] = i
				break
	var arm_bone: int = int(_idx.get("LeftArm", -1))
	if arm_bone >= 0:
		var hand_bone: int = int(_idx.get("LeftHand", -1))
		if hand_bone >= 0:
			var span: Vector3 = _rest_head[hand_bone] - _rest_head[arm_bone]
			if absf(span.z) > absf(span.x):
				_rig_fix = RIG_FIX


func _process(delta: float) -> void:
	if _skel == null:
		return
	_advance(delta)
	_pose()
	_skel.force_update_all_bone_transforms()


func set_speed(speed: float) -> void:
	_speed = speed


func start_command(seconds: float = COMMAND_TIME) -> bool:
	if _command_time >= 0.0:
		return false
	_command_time = 0.0
	_command_total = maxf(seconds, 0.05)
	return true


var _command_total: float = COMMAND_TIME


func _advance(delta: float) -> void:
	if _command_time >= 0.0:
		_command_time += delta
		if _command_time >= _command_total:
			_command_time = -1.0
	if _speed > 0.15:
		var rate: float = 5.5 + _speed * 1.15
		_phase += delta * rate
	else:
		_phase = 0.0


func _pose() -> void:
	_skel.reset_bone_poses()
	if _command_time >= 0.0:
		_pose_command()
	elif _speed > 0.15:
		_pose_run()
	else:
		_pose_stand()
	# Legs run during the command only when moving.
	if _command_time >= 0.0 and _speed > 0.15:
		_run_legs()


func _pose_stand() -> void:
	_pose_arm("Left", STAND_HAND_L, STAND_ELBOW_L)
	_pose_arm("Right", STAND_HAND_R, STAND_ELBOW_R)


func _pose_command() -> void:
	_pose_arm("Right", POINT_HAND_R, POINT_ELBOW_R)
	_pose_arm("Left", POINT_HAND_L, POINT_ELBOW_L)


func _pose_run() -> void:
	_run_legs()
	# Goofy big arm swings (opposite the legs); the head/neck stay untouched so
	# they do not bob with the run.
	var s: float = sin(_phase)
	var swing: float = s
	var base: Vector3 = Vector3(0.175, 0.365, 0.0)
	var el_l: Vector3 = Vector3(-1.0, -0.2, 0.1)
	var el_r: Vector3 = Vector3(1.0, -0.2, 0.1)
	_pose_arm(
		"Left",
		Vector3(-base.x, base.y + 0.085 * swing, -0.14 * swing),
		el_l,
	)
	_pose_arm(
		"Right",
		Vector3(base.x, base.y - 0.085 * swing, 0.14 * swing),
		el_r,
	)
	# Slight forward lean, constant (so his head stays steady, not nodding).
	_spine(8.0, 7.0, 5.0)


func _run_legs() -> void:
	var s: float = sin(_phase)
	_set_rot("LeftUpLeg", PB.axis_delta(52.0 * s, 0.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(-52.0 * s, 0.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-(18.0 + 82.0 * maxf(0.0, -s)), 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-(18.0 + 82.0 * maxf(0.0, s)), 0.0, 0.0))
	_set_rot("LeftFoot", PB.axis_delta(12.0 * s, 0.0, 0.0))
	_set_rot("RightFoot", PB.axis_delta(-12.0 * s, 0.0, 0.0))


func _spine(s0: float, s1: float, s2: float) -> void:
	_set_rot("Spine", PB.axis_delta(s0, 0.0, 0.0))
	_set_rot("Spine1", PB.axis_delta(s1, 0.0, 0.0))
	_set_rot("Spine2", PB.axis_delta(s2, 0.0, 0.0))


func _set_rot(suffix: String, delta: Quaternion) -> void:
	var i: int = int(_idx.get(suffix, -1))
	if i < 0:
		return
	var q: Quaternion = _rig_fix * delta * _rig_fix.inverse()
	_skel.set_bone_pose_rotation(i, PB.local_for(_space, _skel, i, q))


## Two-bone IK for one arm. Targets are in character space; mapped through
## `_rig_fix` into skeleton space here.
func _pose_arm(side: String, target: Vector3, hint: Vector3) -> void:
	var target_s: Vector3 = _rig_fix * target
	var hint_s: Vector3 = _rig_fix * hint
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
