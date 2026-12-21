extends Node3D
##
## Dustin ("Dustice") procedural rig.
##
## Walk: a goofy honour-guard goose-step march (high straight-leg kicks, back
## heel snapping up) with a Boatship-style sassy hip sway and stiff arm swings.
## Normal attack: a caster point - he sticks out his right arm at a ground
## spot (cursor aim, see player_controller.play_attack) and calls a missile
## down from the sky. The body does not move, only the pose plays; the missile
## itself is spawned by player_controller when `spawned_missile` fires.
## Q / R are not implemented yet.
##

signal spawned_missile(target: Vector3)

const PB := preload("res://scripts/characters/pose_builder.gd")

const ATTACK_TIME := 0.60
const CAST_RAISE_END := 0.14
const CAST_RELEASE := 0.22
const CAST_HOLD_END := 0.34
## Q signal gesture: raises the right hand 45 degrees toward the sky.
const SIGNAL_TIME := 0.50
const SIGNAL_RAISE_END := 0.12
const SIGNAL_HOLD_END := 0.30

const BONE_SUFFIXES: Array = [
	"Hips", "Spine", "Spine1", "Spine2", "Neck", "Head",
	"LeftShoulder", "LeftArm", "LeftForeArm", "LeftHand",
	"RightShoulder", "RightArm", "RightForeArm", "RightHand",
	"LeftUpLeg", "LeftLeg", "LeftFoot",
	"RightUpLeg", "RightLeg", "RightFoot",
]

# Character-space hand targets. This rig is ~0.98 units tall: shoulders at
# y~=0.557, rest hands at y~=0.533.
const IDLE_HAND_L := Vector3(-0.150, 0.345, -0.010)
const IDLE_HAND_R := Vector3(0.150, 0.345, -0.010)
const IDLE_ELBOW_L := Vector3(-1.0, -0.1, 0.2)
const IDLE_ELBOW_R := Vector3(1.0, -0.1, 0.2)
const WALK_ELBOW_L := Vector3(-1.0, 0.25, 0.35)
const WALK_ELBOW_R := Vector3(1.0, 0.25, 0.35)
const HIP_HAND_L := Vector3(-0.158, 0.360, 0.010)
const HIP_ELBOW_L := Vector3(-1.0, 0.0, 0.25)
const POINT_ELBOW_R := Vector3(1.0, 0.12, 0.15)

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
## Shoulder and arm reach in character space, used to place the pointing hand.
var _sh_r_char: Vector3 = Vector3(0.05, 0.56, 0.0)
var _arm_len: float = 0.21

var _time: float = 0.0
var _speed: float = 0.0
var _phase: float = 0.0
var _cast_time: float = -1.0
var _cast_released: bool = false
var _cast_target: Vector3 = Vector3.ZERO
var _signal_time: float = -1.0
## Direction from the shoulder to the aim point, expressed in character space
## (x right, y up, -z front).
var _cast_dir: Vector3 = Vector3(0.0, 0.0, -1.0)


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
	# on character -X.
	var arm_bone: int = int(_idx.get("LeftArm", -1))
	var hand_bone: int = int(_idx.get("LeftHand", -1))
	if arm_bone >= 0 and hand_bone >= 0:
		var span: Vector3 = _rest_head[hand_bone] - _rest_head[arm_bone]
		if absf(span.z) > absf(span.x):
			_rig_fix = Quaternion(Vector3.UP, -PI * 0.5 * signf(span.z))
		elif span.x > 0.0:
			_rig_fix = Quaternion(Vector3.UP, PI)

	var r_arm: int = int(_idx.get("RightArm", -1))
	var r_fore: int = int(_idx.get("RightForeArm", -1))
	var r_hand: int = int(_idx.get("RightHand", -1))
	if r_arm >= 0:
		_sh_r_char = _rig_fix * _rest_head[r_arm]
		if r_fore >= 0:
			_arm_len = (_rest_head[r_fore] - _rest_head[r_arm]).length()
		if r_hand >= 0 and r_fore >= 0:
			_arm_len += (_rest_head[r_hand] - _rest_head[r_fore]).length()


func _process(delta: float) -> void:
	if _skel == null:
		return
	_advance(delta)
	_pose()
	_skel.force_update_all_bone_transforms()


# --- public triggers --------------------------------------------------------

func set_speed(speed: float) -> void:
	_speed = speed


## Start the pointing cast toward `target_world` (the ground spot the cursor
## picked). Returns false while a cast is still playing.
func start_point(target_world: Vector3) -> bool:
	if _cast_time >= 0.0 or _signal_time >= 0.0:
		return false
	_cast_time = 0.0
	_cast_released = false
	_cast_target = target_world
	var shoulder_world: Vector3 = _visual.global_position + Vector3(0.0, 0.97, 0.0)
	var d_world: Vector3 = target_world - shoulder_world
	if d_world.length() < 0.05:
		d_world = -_visual.global_basis.z
	# Character space is the Visual node's local space (x right, -z front).
	_cast_dir = (_visual.global_basis.inverse() * d_world).normalized()
	return true


## Q: raise the right hand 45 degrees toward the sky (calls the missile strike).
## Returns false while another gesture is still playing.
func start_signal() -> bool:
	if _cast_time >= 0.0 or _signal_time >= 0.0:
		return false
	_signal_time = 0.0
	return true


func is_casting() -> bool:
	return _cast_time >= 0.0 or _signal_time >= 0.0


# --- timers -----------------------------------------------------------------

func _advance(delta: float) -> void:
	_time += delta

	if _cast_time >= 0.0:
		_cast_time += delta
		if not _cast_released and _cast_time >= CAST_RELEASE:
			_cast_released = true
			spawned_missile.emit(_cast_target)
		if _cast_time >= ATTACK_TIME:
			_cast_time = -1.0
			_cast_released = false

	if _signal_time >= 0.0:
		_signal_time += delta
		if _signal_time >= SIGNAL_TIME:
			_signal_time = -1.0

	var moving: bool = _speed > 0.15
	if moving:
		_phase += delta * TAU * clampf(_speed / 2.0, 1.2, 3.6)
	else:
		_phase = 0.0


# --- pose -------------------------------------------------------------------

func _pose() -> void:
	_skel.reset_bone_poses()
	if _hips_idx >= 0:
		_skel.set_bone_pose_position(_hips_idx, _hips_rest_pos)
	if _signal_time >= 0.0:
		_pose_signal()
		return
	if _cast_time >= 0.0:
		_pose_cast()
		return
	if _speed > 0.15:
		_pose_march()
	else:
		_pose_idle()


func _pose_idle() -> void:
	var sway := sin(_time * 1.6)
	_set_rot("Spine", PB.axis_delta(2.0, 4.0 * sway, 0.0))
	_set_rot("Spine1", PB.axis_delta(1.5, 2.5 * sway, 0.0))
	_set_rot("Neck", PB.axis_delta(1.0, -1.0 * sway, 0.0))
	_set_rot("Head", PB.axis_delta(1.0 + 1.5 * sin(_time * 1.1 + 0.7), -2.0 * sway, 0.0))
	_set_rot("LeftUpLeg", PB.axis_delta(2.0, -4.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(-2.0, 4.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-5.0, 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-5.0, 0.0, 0.0))
	_pose_arm("Left", IDLE_HAND_L + Vector3(0.0, 0.0, 0.006 * sway), IDLE_ELBOW_L)
	_pose_arm("Right", IDLE_HAND_R + Vector3(0.0, 0.0, -0.006 * sway), IDLE_ELBOW_R)


## Goofy honour-guard goose-step march: the swing leg kicks straight out high
## in front while the planted leg's heel snaps up behind, with the Boatship
## strut's hip wiggle and wide stiff arm swings.
func _pose_march() -> void:
	var s := sin(_phase)
	var s2 := sin(_phase * 2.0 + 0.6)
	var sway := sin(_phase * 0.5 + 0.3)

	# Hips: sassy side sway + bounce on every kick.
	if _hips_idx >= 0:
		var bob: float = 0.026 * absf(s)
		_skel.set_bone_pose_position(_hips_idx, _hips_rest_pos + Vector3(0.020 * sway, bob, 0.0))

	# Stiff upright torso, chest out, big side roll (the Boatship swagger).
	_set_rot("Spine", PB.axis_delta(-3.0, 11.0 * sway, 9.0 * s))
	_set_rot("Spine1", PB.axis_delta(-2.0, 7.0 * sway, 6.0 * s))
	_set_rot("Spine2", PB.axis_delta(-1.0, 4.0 * sway, 3.0 * s))
	_set_rot("Neck", PB.axis_delta(-3.0, -5.0 * sway, -5.0 * s))
	_set_rot("Head", PB.axis_delta(-7.0 + 4.0 * s2, -7.0 * sway, -6.0 * s))

	_pose_march_legs(s)

	# Stiff soldier arms swinging wide, opposite to the legs.
	var arm_y: float = 0.450 + 0.035 * absf(s)
	_pose_arm("Left", Vector3(-0.215, arm_y, 0.020 + 0.130 * s), WALK_ELBOW_L)
	_pose_arm("Right", Vector3(0.215, arm_y, 0.020 - 0.130 * s), WALK_ELBOW_R)


func _pose_march_legs(s: float) -> void:
	var lift_l: float = maxf(0.0, s)
	var lift_r: float = maxf(0.0, -s)
	var back_l: float = maxf(0.0, -s)
	var back_r: float = maxf(0.0, s)
	# High straight-leg kick forward, planted back leg's heel snapping up.
	_set_rot("LeftUpLeg", PB.axis_delta(58.0 * lift_l - 22.0 * back_l, 6.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(58.0 * lift_r - 22.0 * back_r, -6.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-5.0 - 62.0 * back_l, 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-5.0 - 62.0 * back_r, 0.0, 0.0))


## Pointing cast: right arm held straight at the aim spot, the other hand on
## the hip, chest leaning toward the target for a beat, then settling back.
func _pose_cast() -> void:
	var t: float = _cast_time
	var w: float = 0.0
	if t < CAST_RAISE_END:
		w = _smooth(clampf(t / CAST_RAISE_END, 0.0, 1.0))
	elif t < CAST_HOLD_END:
		w = 1.0
	else:
		w = 1.0 - _smooth(clampf((t - CAST_HOLD_END) / maxf(0.01, ATTACK_TIME - CAST_HOLD_END), 0.0, 1.0))

	if _speed > 0.15:
		_pose_march_legs(sin(_phase))
	else:
		_set_rot("LeftUpLeg", PB.axis_delta(4.0, -7.0, 0.0))
		_set_rot("RightUpLeg", PB.axis_delta(-4.0, 7.0, 0.0))
		_set_rot("LeftLeg", PB.axis_delta(-6.0, 0.0, 0.0))
		_set_rot("RightLeg", PB.axis_delta(-6.0, 0.0, 0.0))

	# Slight forward lean while pointing, with the sass roll kept small.
	var rise: float = clampf(_cast_dir.y, -0.6, 0.8)
	var lean: float = (6.0 + rad_to_deg(asin(rise)) * 0.25) * w
	_set_rot("Spine", PB.axis_delta(lean * 0.5, -3.0 * w, 0.0))
	_set_rot("Spine1", PB.axis_delta(lean * 0.3, -2.0 * w, 0.0))
	_set_rot("Spine2", PB.axis_delta(lean * 0.2, 0.0, 0.0))
	_set_rot("Neck", PB.axis_delta(-lean * 0.35, 0.0, 0.0))
	_set_rot("Head", PB.axis_delta(-lean * 0.35 - 3.0 * w, 0.0, 0.0))

	# Pointing arm: straight toward the target; keep it in front of the body
	# even if the target sits high above or straight below.
	var dir: Vector3 = _cast_dir
	dir.z = minf(dir.z, -0.35)
	dir.y = clampf(dir.y, -0.25, 0.55)
	dir = dir.normalized()
	var point_target: Vector3 = _sh_r_char + dir * (_arm_len * 0.97)
	_pose_arm("Right", IDLE_HAND_R.lerp(point_target, w), IDLE_ELBOW_R.lerp(POINT_ELBOW_R, w))
	_pose_arm("Left", IDLE_HAND_L.lerp(HIP_HAND_L, w), IDLE_ELBOW_L.lerp(HIP_ELBOW_L, w))


## Q signal: right arm raised 45 degrees toward the sky, chest puffed, left
## hand on the hip; settles back over SIGNAL_TIME.
func _pose_signal() -> void:
	var t: float = _signal_time
	var w: float = 0.0
	if t < SIGNAL_RAISE_END:
		w = _smooth(clampf(t / SIGNAL_RAISE_END, 0.0, 1.0))
	elif t < SIGNAL_HOLD_END:
		w = 1.0
	else:
		w = 1.0 - _smooth(clampf((t - SIGNAL_HOLD_END) / maxf(0.01, SIGNAL_TIME - SIGNAL_HOLD_END), 0.0, 1.0))

	if _speed > 0.15:
		_pose_march_legs(sin(_phase))
	else:
		_set_rot("LeftUpLeg", PB.axis_delta(4.0, -7.0, 0.0))
		_set_rot("RightUpLeg", PB.axis_delta(-4.0, 7.0, 0.0))
		_set_rot("LeftLeg", PB.axis_delta(-6.0, 0.0, 0.0))
		_set_rot("RightLeg", PB.axis_delta(-6.0, 0.0, 0.0))

	# Chest pushed out, slight backward lean, head tilted up at the sky.
	var lean: float = -5.0 * w
	_set_rot("Spine", PB.axis_delta(lean * 0.5, -3.0 * w, 0.0))
	_set_rot("Spine1", PB.axis_delta(lean * 0.3, -2.0 * w, 0.0))
	_set_rot("Spine2", PB.axis_delta(lean * 0.2, 0.0, 0.0))
	_set_rot("Neck", PB.axis_delta(lean * 0.35 + 4.0 * w, 0.0, 0.0))
	_set_rot("Head", PB.axis_delta(lean * 0.35 + 8.0 * w, 0.0, 0.0))

	# Right arm up at 45 degrees toward the sky (a little forward + outward).
	var up_dir: Vector3 = Vector3(0.42, 0.78, -0.32).normalized()
	var up_target: Vector3 = _sh_r_char + up_dir * (_arm_len * 0.97)
	_pose_arm("Right", IDLE_HAND_R.lerp(up_target, w), IDLE_ELBOW_R.lerp(POINT_ELBOW_R, w))
	_pose_arm("Left", IDLE_HAND_L.lerp(HIP_HAND_L, w), IDLE_ELBOW_L.lerp(HIP_ELBOW_L, w))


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
