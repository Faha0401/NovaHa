extends Node3D
##
## Boatship's procedural rig (the glasses guy). The T-pose glb ships a
## Mixamo-style skeleton and no animations; every pose is built here from
## PoseBuilder deltas and two-bone arm IK.
##
##  - idle       : relaxed standing pose with a small sway.
##  - walking    : the "crazy strut" - huge high-knee stride, bent arms
##                 swinging wide, torso twisting, hips bouncing (refs 1-2).
##  - normal atk : overhand comb throw with the right arm; his body twists
##                 into it and he keeps strutting while throwing.
##  - special    : takes out a McDonald's cup (right hand), tilts it and pours
##                 cola (brown stream). `spilled_cola` fires at SPILL_POUR and
##                 the controller drops the cola puddles.
##  - ultimate   : takes out a huge comb (about twice his body size). While in
##                 the ultimate his normal attack is a 360-degree spinning slash
##                 with that comb (`start_spin()`), everything else is the same
##                 crazy walk.
##
## Skeleton space of this Tripo export: arms run along +-Z, the face looks down
## +X (skeleton-local). RIG_FIX maps skeleton space to character space
## (x right, y up, z back; front = -z) - detected from the rest T-pose.
##

signal spawned_comb(origin: Vector3, facing: Vector3)
signal spilled_cola(origin: Vector3, facing: Vector3)

const PB := preload("res://scripts/characters/pose_builder.gd")
const COMB_SCENE := preload("res://assets/models/characters/Boatship/comb.glb")
const CupScript := preload("res://scripts/characters/mc_cup.gd")
const AttackAreaIndicatorScript := preload("res://scripts/characters/attack_area_indicator.gd")

const ATTACK_TIME := 0.55
const THROW_WINDUP_END := 0.16
const THROW_FLING_END := 0.28
const THROW_RELEASE := 0.30
const SPILL_TIME := 1.15
const SPILL_POUR := 0.45
const SPILL_POUR_END := 0.95
const SPIN_TIME := 0.60
const SPIN_HIT := 0.20
const ULT_TIME := 10.0
## Normal-attack comb is ~3x its old size (was 1.45) to read clearly on
## screen; the thrown projectile uses the same scale (comb_projectile.tscn).
const COMB_HELD_SCALE := 4.35
const COMB_BIG_SCALE := 11.5

const BONE_SUFFIXES: Array = [
	"Hips", "Spine", "Spine1", "Spine2", "Neck", "Head",
	"LeftShoulder", "LeftArm", "LeftForeArm", "LeftHand",
	"RightShoulder", "RightArm", "RightForeArm", "RightHand",
	"LeftUpLeg", "LeftLeg", "LeftFoot",
	"RightUpLeg", "RightLeg", "RightFoot",
]

# Arm targets in CHARACTER space (x right, y up, z back; front = -z), model
# units (0.98 m model -> x1.75 in game).
const IDLE_HAND_L := Vector3(-0.148, 0.335, -0.010)
const IDLE_HAND_R := Vector3(0.148, 0.335, -0.010)
const IDLE_ELBOW_L := Vector3(-1.0, -0.1, 0.2)
const IDLE_ELBOW_R := Vector3(1.0, -0.1, 0.2)

const WALK_ELBOW_L := Vector3(-1.0, 0.25, 0.35)
const WALK_ELBOW_R := Vector3(1.0, 0.25, 0.35)

const THROW_WINDUP_R := Vector3(0.185, 0.565, 0.100)
const THROW_FLING_R := Vector3(0.050, 0.470, -0.170)
const THROW_ELBOW_R := Vector3(1.0, 0.3, 0.4)
const THROW_BALANCE_L := Vector3(-0.190, 0.420, -0.100)
const THROW_BALANCE_L2 := Vector3(-0.150, 0.410, 0.050)

const SPILL_HAND_R := Vector3(0.085, 0.505, -0.135)
const SPILL_ELBOW_R := Vector3(1.0, 0.2, 0.4)
const HIP_HAND_L := Vector3(-0.155, 0.360, 0.010)
const HIP_ELBOW_L := Vector3(-1.0, 0.0, 0.25)

const SPIN_HAND_R := Vector3(0.292, 0.480, -0.015)
const SPIN_HAND_L := Vector3(-0.290, 0.470, 0.010)
const SPIN_ELBOW_R := Vector3(1.0, 0.1, 0.1)
const SPIN_ELBOW_L := Vector3(-1.0, 0.1, 0.1)

const ULT_HAND_R := Vector3(0.190, 0.430, -0.060)
const ULT_ELBOW_R := Vector3(1.0, 0.15, 0.15)

var in_ult: bool = false
## Set on RemotePlayer rigs: the animation still plays; the comb comes from an
## "fx" packet instead of the spawned_comb signal (unconnected there).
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

var _hand_r_char: Vector3 = Vector3.ZERO
var _hand_l_char: Vector3 = Vector3.ZERO

var _time: float = 0.0
var _speed: float = 0.0
var _phase: float = 0.0
var _throw_time: float = -1.0
var _throw_released: bool = false
var _throw_dir: Vector3 = Vector3.ZERO
var _spin_time: float = -1.0
var _spin_angle: float = 0.0
## Red ground disc for the spinning-comb slash (pure visual, see attack_area_indicator.gd).
var _area_indicator = null
var _spill_time: float = -1.0
var _spill_released: bool = false
var _ult_time: float = 0.0

var _comb_small: Node3D
var _comb_big: Node3D
var _cup: Node3D
var _stream: MeshInstance3D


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

	# Detect the armature rotation from the rest T-pose (arms lie along +-Z in
	# skeleton-local space). The left arm must land on character -X.
	var arm_bone: int = int(_idx.get("LeftArm", -1))
	var hand_bone: int = int(_idx.get("LeftHand", -1))
	if arm_bone >= 0 and hand_bone >= 0:
		var span: Vector3 = _rest_head[hand_bone] - _rest_head[arm_bone]
		if absf(span.z) > absf(span.x):
			_rig_fix = Quaternion(Vector3.UP, -PI * 0.5 * signf(span.z))
	_hand_r_char = _rig_fix * Vector3(_rest_head[int(_idx.get("RightHand", 0))])
	_hand_l_char = _rig_fix * Vector3(_rest_head[int(_idx.get("LeftHand", 0))])

	# Props: the small comb (normal throw), the huge comb (ultimate), the
	# McDonald's cup (special) and the cola pour stream.
	if COMB_SCENE != null:
		_comb_small = COMB_SCENE.instantiate() as Node3D
		if _comb_small != null:
			add_child(_comb_small)
			_comb_small.scale = Vector3.ONE * COMB_HELD_SCALE
			_comb_small.visible = false
		_comb_big = COMB_SCENE.instantiate() as Node3D
		if _comb_big != null:
			add_child(_comb_big)
			_comb_big.scale = Vector3.ONE * COMB_BIG_SCALE
			_comb_big.visible = false
	if CupScript != null:
		_cup = CupScript.new() as Node3D
		if _cup != null:
			add_child(_cup)
			_cup.visible = false
	var stream_mesh := CylinderMesh.new()
	stream_mesh.top_radius = 0.012
	stream_mesh.bottom_radius = 0.022
	stream_mesh.height = 0.52
	stream_mesh.radial_segments = 8
	stream_mesh.rings = 1
	var stream_mat := StandardMaterial3D.new()
	stream_mat.albedo_color = Color(0.24, 0.12, 0.045, 0.92)
	stream_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	stream_mat.roughness = 0.15
	stream_mesh.material = stream_mat
	_stream = MeshInstance3D.new()
	_stream.mesh = stream_mesh
	_stream.visible = false
	add_child(_stream)


func _process(delta: float) -> void:
	if _skel == null:
		return
	_advance(delta)
	_pose()
	_skel.force_update_all_bone_transforms()
	_update_props()


# --- public triggers --------------------------------------------------------

func set_speed(speed: float) -> void:
	_speed = speed


func start_throw(direction: Vector3 = Vector3.ZERO) -> bool:
	if _throw_time >= 0.0 or in_ult:
		return false
	_throw_time = 0.0
	_throw_released = false
	_throw_dir = direction
	Sfx.play_at("sfx_boatship_comb_throw", global_position + Vector3(0.0, 1.0, 0.0),
		-3.0, randf_range(0.97, 1.03), 7.0, 32.0)
	return true


func is_throwing() -> bool:
	return _throw_time >= 0.0


func start_spin(radius: float = 2.6) -> bool:
	if not in_ult or _spin_time >= 0.0:
		return false
	_spin_time = 0.0
	_spin_angle = 0.0
	_clear_area_indicator()
	# The slash damage lands at SPIN_HIT seconds; the disc lives exactly that
	# long, so it vanishes on the hit (early cancels clear it in stop_ult/_exit_tree).
	_area_indicator = AttackAreaIndicatorScript.spawn_following(self, self, radius, 0.0, _visual, SPIN_HIT)
	Sfx.play_at("sfx_boatship_spin", global_position + Vector3(0.0, 1.0, 0.0),
		-1.0, randf_range(0.96, 1.04), 8.0, 36.0)
	return true


func _clear_area_indicator() -> void:
	if _area_indicator != null and is_instance_valid(_area_indicator):
		_area_indicator.finish()
	_area_indicator = null


func _exit_tree() -> void:
	_clear_area_indicator()


func is_spinning() -> bool:
	return _spin_time >= 0.0


func start_spill() -> bool:
	if _spill_time >= 0.0 or in_ult:
		return false
	_spill_time = 0.0
	_spill_released = false
	_throw_time = -1.0
	Sfx.play_at("sfx_boatship_cola", global_position + Vector3(0.0, 0.9, 0.0),
		0.0, 1.0, 9.0, 44.0)
	return true


func is_spilling() -> bool:
	return _spill_time >= 0.0


func start_ult() -> bool:
	if in_ult:
		return false
	in_ult = true
	_ult_time = 0.0
	_throw_time = -1.0
	_spill_time = -1.0
	_spin_time = -1.0
	_spin_angle = 0.0
	Sfx.play_at("sfx_boatship_grow", global_position + Vector3(0.0, 0.9, 0.0),
		0.0, 1.0, 9.0, 40.0)
	return true


func stop_ult() -> void:
	if not in_ult:
		return
	in_ult = false
	_ult_time = 0.0
	_spin_time = -1.0
	_spin_angle = 0.0
	_clear_area_indicator()


# --- timers -----------------------------------------------------------------

func _advance(delta: float) -> void:
	_time += delta

	if in_ult:
		_ult_time += delta
		if _ult_time >= ULT_TIME:
			in_ult = false
			_ult_time = 0.0
			_spin_time = -1.0
			_spin_angle = 0.0
			_clear_area_indicator()

	if _throw_time >= 0.0:
		_throw_time += delta
		if not _throw_released and _throw_time >= THROW_RELEASE:
			_throw_released = true
			_release_comb()
		if _throw_time >= ATTACK_TIME:
			_throw_time = -1.0
			_throw_released = false

	if _spin_time >= 0.0:
		_spin_time += delta
		if _spin_time >= SPIN_TIME:
			_spin_time = -1.0
			_spin_angle = 0.0
			_clear_area_indicator()

	if _spill_time >= 0.0:
		_spill_time += delta
		if not _spill_released and _spill_time >= SPILL_POUR:
			_spill_released = true
			_release_cola()
		if _spill_time >= SPILL_TIME:
			_spill_time = -1.0
			_spill_released = false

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
	if _spin_time >= 0.0:
		_pose_spin()
		return
	if _spill_time >= 0.0:
		_pose_spill()
		return
	if _throw_time >= 0.0:
		_pose_throw()
		return
	if in_ult:
		_pose_ult()
		return
	if _speed > 0.15:
		_pose_walk()
	else:
		_pose_idle()


func _pose_idle() -> void:
	var sway := sin(_time * 1.6)
	_set_rot("Spine", PB.axis_delta(2.0, 2.0 * sway, 0.0))
	_set_rot("Spine1", PB.axis_delta(1.5, 1.5 * sway, 0.0))
	_set_rot("Neck", PB.axis_delta(1.0, -1.0 * sway, 0.0))
	_set_rot("Head", PB.axis_delta(2.0 + 1.5 * sin(_time * 1.1 + 0.7), -1.5 * sway, 0.0))
	_set_rot("LeftUpLeg", PB.axis_delta(3.0, -3.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(-3.0, 2.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-5.0, 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-5.0, 0.0, 0.0))
	_pose_arm("Left", IDLE_HAND_L + Vector3(0.0, 0.0, 0.006 * sway), IDLE_ELBOW_L)
	_pose_arm("Right", IDLE_HAND_R + Vector3(0.0, 0.0, -0.006 * sway), IDLE_ELBOW_R)


## The crazy strut: giant high-knee strides, bent arms pumping wide, torso
## twisting, shoulders rolling and the hips bouncing.
func _pose_walk() -> void:
	_pose_strut(1.0, false)


## Core strut with a `gain` so the ultimate can reuse it for its legs (the
## right arm holds the huge comb instead of pumping).
func _pose_strut(gain: float, hold_comb: bool) -> void:
	var s := sin(_phase)
	var sway := sin(_phase * 0.5 + 0.3)
	var s2 := sin(_phase * 2.0 + 0.6)

	_set_rot("Spine", PB.axis_delta(6.0, 9.0 * sway * gain, 16.0 * s * gain))
	_set_rot("Spine1", PB.axis_delta(4.0, 6.0 * sway * gain, 10.0 * s * gain))
	_set_rot("Spine2", PB.axis_delta(2.0, 4.0 * sway * gain, 6.0 * s * gain))
	_set_rot("Neck", PB.axis_delta(-2.0, -4.0 * sway * gain, -8.0 * s * gain))
	_set_rot("Head", PB.axis_delta(-3.0 + 4.0 * s2, -5.0 * sway * gain, -10.0 * s * gain))

	# Crazy legs: high knees, knees snapping up on the back swing.
	_set_rot("LeftUpLeg", PB.axis_delta(46.0 * s * gain, 5.0, 3.0 * s))
	_set_rot("RightUpLeg", PB.axis_delta(-46.0 * s * gain, -5.0, -3.0 * s))
	_set_rot("LeftLeg", PB.axis_delta(-(12.0 + 62.0 * maxf(0.0, -s)), 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-(12.0 + 62.0 * maxf(0.0, s)), 0.0, 0.0))

	# Hips bounce twice per stride.
	if _hips_idx >= 0:
		var bob: float = 0.024 * absf(s) * gain
		_skel.set_bone_pose_position(_hips_idx, _hips_rest_pos + Vector3(0.0, bob, 0.0))

	var l_y: float = 0.440 + 0.050 * absf(s)
	var r_y: float = 0.440 + 0.050 * absf(s)
	if hold_comb:
		_pose_arm("Left", Vector3(-0.195, l_y, -0.020 + 0.150 * s), WALK_ELBOW_L)
		_pose_arm("Right", ULT_HAND_R + Vector3(0.0, 0.010 * absf(s), 0.0), ULT_ELBOW_R)
	else:
		_pose_arm("Left", Vector3(-0.195, l_y, -0.020 + 0.150 * s), WALK_ELBOW_L)
		_pose_arm("Right", Vector3(0.195, r_y, -0.020 - 0.150 * s), WALK_ELBOW_R)


## Full-body overhand throw with the right arm (the comb leaves the hand at
## THROW_RELEASE). Legs keep strutting when moving, planted stance otherwise.
func _pose_throw() -> void:
	var t: float = _throw_time
	var base_r: Vector3 = IDLE_HAND_R
	var arm_t: Vector3
	var elbow_t: Vector3
	var arm_l: Vector3
	var yaw: float
	var lean: float
	if t < THROW_WINDUP_END:
		var u: float = _smooth(clampf(t / THROW_WINDUP_END, 0.0, 1.0))
		arm_t = base_r.lerp(THROW_WINDUP_R, u)
		elbow_t = IDLE_ELBOW_R.lerp(THROW_ELBOW_R, u)
		arm_l = IDLE_HAND_L.lerp(THROW_BALANCE_L, u)
		yaw = -18.0 * u
		lean = -7.0 * u
	elif t < THROW_FLING_END:
		var u2: float = clampf((t - THROW_WINDUP_END) / (THROW_FLING_END - THROW_WINDUP_END), 0.0, 1.0)
		u2 = u2 * u2
		arm_t = THROW_WINDUP_R.lerp(THROW_FLING_R, u2)
		elbow_t = THROW_ELBOW_R
		arm_l = THROW_BALANCE_L.lerp(THROW_BALANCE_L2, u2)
		yaw = -18.0 + 34.0 * u2
		lean = -7.0 + 18.0 * u2
	else:
		var u3: float = clampf((t - THROW_FLING_END) / (ATTACK_TIME - THROW_FLING_END), 0.0, 1.0)
		var rec: float = _smooth(u3)
		arm_t = THROW_FLING_R.lerp(base_r, rec)
		elbow_t = THROW_ELBOW_R.lerp(IDLE_ELBOW_R, rec)
		arm_l = THROW_BALANCE_L2.lerp(IDLE_HAND_L, rec)
		yaw = 16.0 * (1.0 - rec)
		lean = 11.0 * (1.0 - rec)

	_set_rot("Spine", PB.axis_delta(lean * 0.45, 4.0, yaw * 0.45))
	_set_rot("Spine1", PB.axis_delta(lean * 0.30, 2.0, yaw * 0.35))
	_set_rot("Spine2", PB.axis_delta(lean * 0.25, 0.0, yaw * 0.20))
	_set_rot("Neck", PB.axis_delta(-lean * 0.25, 0.0, -yaw * 0.30))
	_set_rot("Head", PB.axis_delta(-lean * 0.25, 0.0, -yaw * 0.30))

	if _speed > 0.15:
		var sg := sin(_phase)
		_set_rot("LeftUpLeg", PB.axis_delta(46.0 * sg, 5.0, 0.0))
		_set_rot("RightUpLeg", PB.axis_delta(-46.0 * sg, -5.0, 0.0))
		_set_rot("LeftLeg", PB.axis_delta(-(12.0 + 62.0 * maxf(0.0, -sg)), 0.0, 0.0))
		_set_rot("RightLeg", PB.axis_delta(-(12.0 + 62.0 * maxf(0.0, sg)), 0.0, 0.0))
	else:
		_set_rot("LeftUpLeg", PB.axis_delta(12.0, 0.0, 0.0))
		_set_rot("RightUpLeg", PB.axis_delta(-10.0, 0.0, 0.0))
		_set_rot("LeftLeg", PB.axis_delta(-14.0, 0.0, 0.0))
		_set_rot("RightLeg", PB.axis_delta(-8.0, 0.0, 0.0))

	_pose_arm("Right", arm_t, elbow_t)
	_pose_arm("Left", arm_l, IDLE_ELBOW_L)


## Special: takes out the McDonald's cup (right hand) and pours cola - cup
## raised, tilted over, leaning forward while the brown stream runs.
func _pose_spill() -> void:
	var t: float = _spill_time
	var raise: float = _smooth(clampf(t / 0.25, 0.0, 1.0))
	var leave: float = 1.0
	if t > SPILL_TIME - 0.22:
		leave = _smooth(clampf((SPILL_TIME - t) / 0.22, 0.0, 1.0))
	var u: float = raise * leave
	var lean: float = 10.0 * _smooth(clampf((t - 0.25) / 0.3, 0.0, 1.0)) * leave

	_set_rot("Spine", PB.axis_delta(lean * 0.5, 0.0, 0.0))
	_set_rot("Spine1", PB.axis_delta(lean * 0.35, 0.0, 0.0))
	_set_rot("Spine2", PB.axis_delta(lean * 0.25, 0.0, 0.0))
	_set_rot("Neck", PB.axis_delta(5.0 * u, 0.0, 0.0))
	_set_rot("Head", PB.axis_delta(9.0 * u, 0.0, 0.0))
	_set_rot("LeftUpLeg", PB.axis_delta(4.0, -5.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(-2.0, 5.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-8.0, 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-8.0, 0.0, 0.0))

	_pose_arm("Right", IDLE_HAND_R.lerp(SPILL_HAND_R, u), IDLE_ELBOW_R.lerp(SPILL_ELBOW_R, u))
	_pose_arm("Left", IDLE_HAND_L.lerp(HIP_HAND_L, u), IDLE_ELBOW_L.lerp(HIP_ELBOW_L, u))


## Ultimate stance: same crazy strut, right arm holds the giant comb upright.
func _pose_ult() -> void:
	if _speed > 0.15:
		_pose_strut(1.0, true)
		return
	var sway := sin(_time * 1.6)
	_set_rot("Spine", PB.axis_delta(3.0, 2.0 * sway, 0.0))
	_set_rot("Spine1", PB.axis_delta(2.0, 1.5 * sway, 0.0))
	_set_rot("Head", PB.axis_delta(1.0, -1.5 * sway, 0.0))
	_set_rot("LeftUpLeg", PB.axis_delta(6.0, -6.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(-4.0, 5.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-8.0, 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-8.0, 0.0, 0.0))
	_pose_arm("Right", ULT_HAND_R, ULT_ELBOW_R)
	_pose_arm("Left", IDLE_HAND_L + Vector3(0.0, 0.0, 0.006 * sway), IDLE_ELBOW_L)


## Ultimate attack: a full 360-degree spinning slash with the big comb held
## straight out to the right. The Hips carry the whole body around.
func _pose_spin() -> void:
	var u: float = clampf(_spin_time / SPIN_TIME, 0.0, 1.0)
	var ease_u: float = 1.0 - (1.0 - u) * (1.0 - u)
	_spin_angle = TAU * ease_u
	_set_rot("Hips", PB.axis_delta(5.0, 0.0, rad_to_deg(_spin_angle)))
	_set_rot("Spine", PB.axis_delta(8.0, 4.0, 0.0))
	_set_rot("Spine1", PB.axis_delta(5.0, 3.0, 0.0))
	_set_rot("Head", PB.axis_delta(-4.0, 0.0, 0.0))
	_set_rot("LeftUpLeg", PB.axis_delta(22.0, -14.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(18.0, 14.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-30.0, 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-28.0, 0.0, 0.0))
	_pose_arm("Right", SPIN_HAND_R, SPIN_ELBOW_R)
	_pose_arm("Left", SPIN_HAND_L, SPIN_ELBOW_L)
	if _hips_idx >= 0:
		_skel.set_bone_pose_position(_hips_idx, _hips_rest_pos + Vector3(0.0, 0.012, 0.0))


# --- pose helpers (character-space deltas) ----------------------------------

func _set_rot(suffix: String, delta: Quaternion) -> void:
	var i: int = int(_idx.get(suffix, -1))
	if i < 0:
		return
	var q: Quaternion = _rig_fix * delta * _rig_fix.inverse()
	_skel.set_bone_pose_rotation(i, PB.local_for(_space, _skel, i, q))


## Two-bone IK for one arm. Targets are in character space; mapped through
## `_rig_fix` into skeleton space here.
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


# --- hand props -------------------------------------------------------------

func _palm_point(side: String) -> Vector3:
	var hand: int = int(_idx.get(side + "Hand", -1))
	var fore: int = int(_idx.get(side + "ForeArm", -1))
	if hand < 0 or fore < 0:
		return Vector3.ZERO
	var hand_pos: Vector3 = _skel.get_bone_global_pose(hand).origin
	var fore_pos: Vector3 = _skel.get_bone_global_pose(fore).origin
	var dir := (hand_pos - fore_pos).normalized()
	return hand_pos + dir * 0.04


func _palm_world(side: String) -> Vector3:
	return _skel.global_transform * _palm_point(side)


func _yaw() -> float:
	return _visual.global_rotation.y


func _release_comb() -> void:
	var rw: Vector3 = _palm_world("Right")
	var facing: Vector3 = _throw_dir
	if facing.length() < 0.001:
		facing = -_visual.global_basis.z
	facing = facing.normalized()
	var origin: Vector3 = rw + facing * 0.20 + Vector3(0.0, 0.03, 0.0)
	spawned_comb.emit(origin, facing)


func _release_cola() -> void:
	var facing: Vector3 = -_visual.global_basis.z
	facing.y = 0.0
	if facing.length() < 0.001:
		facing = Vector3.FORWARD
	spilled_cola.emit(global_position, facing.normalized())


func _update_props() -> void:
	var yaw: float = _yaw()
	# --- small comb in the throwing hand (until release)
	if _comb_small != null:
		var hold: bool = not in_ult and _throw_time >= 0.0 and not _throw_released
		_comb_small.visible = hold
		if hold:
			_comb_small.global_position = _palm_world("Right") + Vector3(0.0, 0.015, 0.0)
			# global_basis replaces the whole basis (scale included), so bake
			# the prop's size into it or the held comb collapses to 1x.
			_comb_small.global_basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, 0.35) \
				* Basis.from_scale(Vector3.ONE * COMB_HELD_SCALE)

	# --- huge comb in the right hand for the whole ultimate
	if _comb_big != null:
		_comb_big.visible = in_ult
		if in_ult:
			var palm: Vector3 = _palm_world("Right")
			if _spin_time >= 0.0:
				var spin_yaw: float = yaw + _spin_angle
				var out: Vector3 = Basis(Vector3.UP, spin_yaw) * Vector3(1.0, 0.0, 0.0)
				_comb_big.global_position = palm + out * 1.45 + Vector3(0.0, 0.02, 0.0)
				_comb_big.global_basis = Basis(Vector3.UP, spin_yaw) \
					* Basis.from_scale(Vector3.ONE * COMB_BIG_SCALE)
			else:
				_comb_big.global_position = palm + Vector3(0.0, 1.45, 0.0)
				_comb_big.global_basis = Basis(Vector3.UP, yaw) * Basis(Vector3(0.0, 0.0, 1.0), PI * 0.5) \
					* Basis.from_scale(Vector3.ONE * COMB_BIG_SCALE)

	# --- McDonald's cup + cola stream during the special
	if _cup != null:
		var pour: bool = _spill_time >= 0.0
		_cup.visible = pour
		if pour:
			var t: float = _spill_time
			var tilt: float = _smooth(clampf((t - 0.22) / 0.23, 0.0, 1.0))
			if t > SPILL_POUR_END:
				tilt *= 1.0 - _smooth(clampf((t - SPILL_POUR_END) / 0.20, 0.0, 1.0))
			var cup_pos: Vector3 = _palm_world("Right") + Vector3(0.0, 0.035, 0.0)
			_cup.global_position = cup_pos
			_cup.global_basis = Basis(Vector3.UP, yaw + 0.25) * Basis(Vector3.RIGHT, -deg_to_rad(150.0) * tilt)
	if _stream != null:
		var pouring: bool = _spill_time >= SPILL_POUR - 0.04 and _spill_time <= SPILL_POUR_END + 0.05
		_stream.visible = pouring
		if pouring:
			var mouth: Vector3 = _palm_world("Right") + Vector3(0.0, 0.03, 0.0) \
				+ Basis(Vector3.UP, yaw) * Vector3(0.0, 0.0, -0.06)
			_stream.global_position = Vector3(mouth.x, 0.27, mouth.z)
			_stream.global_rotation = Vector3(0.0, yaw, 0.0)
