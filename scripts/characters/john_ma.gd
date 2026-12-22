extends Node3D
##
## John Ma's procedural rig.
##
##  - normal state: the raw T-pose. Nothing drives the skeleton, so walking
##    looks like a mannequin gliding around (as requested).
##  - normal attack: a wooden cross thrown with the RIGHT arm only. The rest of
##    the skeleton stays put. The controller roots the body while it throws.
##  - special: a ring of crosses (cross shield) pinned around him for 5 s that
##    cuts through destructibles. See scripts/characters/cross_shield.gd.
##  - ultimate (10 s): left hand raised holding the bible up to show it, right
##    hand holding a cross in front of the chest, golden halo above the head.
##    Flight is handled by the player controller, and the throw can still be
##    triggered while it lasts (without rooting him).
##
## Skeleton space of these Tripo rigs: +X is forward, +Y up, +Z right. We read
## every bone's rest pose once and solve the arms with a two-bone IK so the
## hands land where the pose wants them.
##

signal spawned_cross(origin: Vector3, facing: Vector3)

const ULT_TIME := 10.0
const THROW_TIME := 0.62
const THROW_WINDUP_END := 0.18
const THROW_FLING_END := 0.32
const THROW_RELEASE := THROW_FLING_END

const WOOD := Color(0.46, 0.31, 0.17)
const WOOD_DARK := Color(0.28, 0.18, 0.10)
const PAPER := Color(0.93, 0.90, 0.82)
const GOLD := Color(1.0, 0.80, 0.30)

const BONE_SUFFIXES: Array = [
	"Hips", "Spine", "Spine1", "Spine2", "Neck", "Head",
	"LeftShoulder", "LeftArm", "LeftForeArm", "LeftHand",
	"RightShoulder", "RightArm", "RightForeArm", "RightHand",
]

var in_ult: bool = false
## Set on RemotePlayer rigs: the animation still plays; nothing to suppress
## here since this rig deals no damage itself (the cross signal is unconnected
## on remote copies and the flying cross comes from an "fx" packet).
var cosmetic: bool = false
## Only the local John Ma's own ultimate swaps the shared Music track. Remote
## copies replay the pose silently, otherwise every peer's speaker would start
## the choir theme whenever someone else ults.
var play_ult_music: bool = true

var _skel: Skeleton3D
var _model: Node3D
var _visual: Node3D
var _base_model_yaw: float = PI

var _bone_count: int = 0
var _rest_rot: Array[Quaternion] = []
var _rest_global: Array[Quaternion] = []
var _rest_head: Array[Vector3] = []
var _idx: Dictionary = {}

# hands / targets in skeleton space (0.98 m model; x1.75 in game)
var _rest_hand_l: Vector3
var _rest_hand_r: Vector3
# ultimate: the bible hand is raised up to show the book, the cross hand sits in
# front of the chest.
const ULT_HAND_L := Vector3(0.17, 0.70, -0.17)
const ULT_HAND_R := Vector3(0.135, 0.32, 0.06)
const THROW_WINDUP := Vector3(-0.06, 0.50, 0.20)
const THROW_FLING := Vector3(0.23, 0.42, 0.10)

var _throw_time: float = -1.0
var _throw_released: bool = false
var _throw_dir: Vector3 = Vector3.ZERO
var _ult_time: float = 0.0

var _ult_cross: Node3D
var _book: Node3D
var _halo: Node3D


func setup(skeleton: Skeleton3D, model_container: Node3D, visual: Node3D) -> void:
	_skel = skeleton
	_model = model_container
	_visual = visual
	_base_model_yaw = _model.rotation.y

	# Capture the rest (T) pose.
	_skel.reset_bone_poses()
	_skel.force_update_all_bone_transforms()
	_bone_count = _skel.get_bone_count()
	_rest_rot.clear()
	_rest_global.clear()
	_rest_head.clear()
	for i in _bone_count:
		_rest_rot.append(_skel.get_bone_pose_rotation(i))
	for i in _bone_count:
		_rest_global.append(_skel.get_bone_global_pose(i).basis.get_rotation_quaternion())
		_rest_head.append(_skel.get_bone_global_pose(i).origin)

	for suffix in BONE_SUFFIXES:
		for i in _bone_count:
			if _skel.get_bone_name(i).ends_with(suffix):
				_idx[suffix] = i
				break
	_rest_hand_l = _rest_head[_idx["LeftHand"]]
	_rest_hand_r = _rest_head[_idx["RightHand"]]
	_build_props()


func _process(delta: float) -> void:
	if _skel == null or not is_inside_tree():
		return
	_advance(delta)
	_pose()
	_update_props()


# --- public triggers --------------------------------------------------------

func start_throw(direction: Vector3 = Vector3.ZERO) -> bool:
	if _throw_time >= 0.0:
		return false
	_throw_time = 0.0
	_throw_released = false
	# Aim direction supplied by the controller (cursor aim); ZERO falls back to
	# the body facing below.
	_throw_dir = direction
	Sfx.play_at("sfx_swing_light", global_position + Vector3(0.0, 1.05, 0.0),
		-4.0, randf_range(0.97, 1.03), 6.0, 30.0)
	return true


func start_ult() -> bool:
	if in_ult:
		return false
	in_ult = true
	_ult_time = 0.0
	# The whole ~10 s track loops for the duration of the ultimate while the
	# combat theme is ducked underneath (local player only — see play_ult_music).
	if play_ult_music:
		Music.play_ult_theme("john", ULT_TIME)
	return true


## True while the right-hand throw animation is playing. The controller uses
## this to keep the aimed facing locked so steering doesn't fight the aim.
func is_throwing() -> bool:
	return _throw_time >= 0.0


# --- timers / animation state -----------------------------------------------

func _advance(delta: float) -> void:
	if in_ult:
		_ult_time += delta
		if _ult_time >= ULT_TIME:
			in_ult = false
			_ult_time = 0.0
			if play_ult_music:
				Music.stop_ult_theme()

	if _throw_time >= 0.0:
		_throw_time += delta
		if not _throw_released and _throw_time >= THROW_RELEASE:
			_throw_released = true
			_release_cross()
		if _throw_time >= THROW_TIME:
			_throw_time = -1.0
			_throw_released = false


# --- pose -------------------------------------------------------------------

func _pose() -> void:
	_skel.reset_bone_poses()
	var throwing := _throw_time >= 0.0

	if in_ult:
		_pose_arm("Left", ULT_HAND_L, Vector3(0.2, -0.5, -0.8))

	if throwing:
		var base: Vector3 = ULT_HAND_R if in_ult else _rest_hand_r
		var t := _throw_time
		var target: Vector3
		if t < THROW_WINDUP_END:
			var u := clampf(t / THROW_WINDUP_END, 0.0, 1.0)
			target = base.lerp(THROW_WINDUP, _smooth(u))
		elif t < THROW_FLING_END:
			var u2 := clampf((t - THROW_WINDUP_END) / (THROW_FLING_END - THROW_WINDUP_END), 0.0, 1.0)
			target = THROW_WINDUP.lerp(THROW_FLING, u2 * u2)
		else:
			var u3 := clampf((t - THROW_FLING_END) / (THROW_TIME - THROW_FLING_END), 0.0, 1.0)
			target = THROW_FLING.lerp(base, _smooth(u3))
		_pose_arm("Right", target, Vector3(0.2, -0.5, 0.8))
	elif in_ult:
		_pose_arm("Right", ULT_HAND_R, Vector3(0.2, -0.5, 0.8))

	_skel.force_update_all_bone_transforms()


## Two-bone IK for one arm. Targets are in skeleton space (character-local).
func _pose_arm(side: String, target: Vector3, hint: Vector3) -> void:
	var arm: int = _idx[side + "Arm"]
	var fore: int = _idx[side + "ForeArm"]
	var hand: int = _idx[side + "Hand"]
	var sh_pos: Vector3 = _rest_head[arm]
	var v1: Vector3 = _rest_head[fore] - _rest_head[arm]
	var v2: Vector3 = _rest_head[hand] - _rest_head[fore]
	var l1: float = v1.length()
	var l2: float = v2.length()
	var to_t: Vector3 = target - sh_pos
	var dist: float = clampf(to_t.length(), 0.02, l1 + l2 - 0.002)
	var dir_st: Vector3 = to_t.normalized()
	var cos_a: float = clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
	var a: float = acos(cos_a)
	var perp: Vector3 = hint - dir_st * hint.dot(dir_st)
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


# --- held props -------------------------------------------------------------

## The palm centre in skeleton space: the hand bone plus half the hand along the
## forearm direction, so props sit in the hand rather than at the wrist.
func _palm_point(side: String) -> Vector3:
	var hand: int = _idx[side + "Hand"]
	var fore: int = _idx[side + "ForeArm"]
	var hand_pos: Vector3 = _skel.get_bone_global_pose(hand).origin
	var fore_pos: Vector3 = _skel.get_bone_global_pose(fore).origin
	var dir := (hand_pos - fore_pos).normalized()
	return hand_pos + dir * 0.055


func _palm_world(side: String) -> Vector3:
	return _skel.global_transform * _palm_point(side)


func _facing_basis() -> Basis:
	return Basis(Vector3.UP, _visual.global_rotation.y + PI)


func _update_props() -> void:
	if _skel == null:
		return
	var item_basis: Basis = _facing_basis()
	if _book:
		_book.visible = in_ult
		_ult_cross.visible = in_ult
		_halo.visible = in_ult
		if in_ult:
			var facing: Vector3 = -item_basis.z
			var lw: Vector3 = _palm_world("Left")
			var rw: Vector3 = _palm_world("Right")
			# the bible is raised: hold it from below and show the cover forward
			_book.global_transform = Transform3D(item_basis, lw + facing * 0.02 + Vector3(0.0, 0.14, 0.0))
			# the cross rests in the right palm in front of the chest
			_ult_cross.global_transform = Transform3D(item_basis, rw + facing * 0.02 + Vector3(0.0, 0.10, 0.0))
			var head_top: Vector3 = _skel.global_transform * Vector3(0.0, 1.02, 0.0)
			_halo.global_transform = Transform3D(Basis(Vector3.UP, _visual.global_rotation.y), head_top + Vector3(0.0, 0.14, 0.0))


func _release_cross() -> void:
	var rw: Vector3 = _palm_world("Right")
	# Aim supplied by the cursor (player_controller.aim_direction); fall back to
	# the body facing when nothing was passed.
	var facing: Vector3 = _throw_dir
	if facing.length() < 0.001:
		facing = -_visual.global_basis.z
	facing = facing.normalized()
	var origin: Vector3 = rw + facing * 0.28 + Vector3(0.0, 0.05, 0.0)
	spawned_cross.emit(origin, facing)


func _build_props() -> void:
	_ult_cross = _make_cross(0.92)
	add_child(_ult_cross)
	_book = _make_book()
	add_child(_book)
	_halo = _make_halo()
	add_child(_halo)
	_ult_cross.visible = false
	_book.visible = false
	_halo.visible = false


func _make_material(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.9
	return m


func _make_cross(height: float) -> Node3D:
	var root := Node3D.new()
	var mat := _make_material(WOOD)
	var bar_h: float = height
	var bar_w: float = height * 0.44
	var thick: float = maxf(height * 0.07, 0.045)
	var vertical := MeshInstance3D.new()
	var bv := BoxMesh.new()
	bv.size = Vector3(height * 0.085, bar_h, thick)
	vertical.mesh = bv
	vertical.material_override = mat
	root.add_child(vertical)
	var horizontal := MeshInstance3D.new()
	var bh := BoxMesh.new()
	bh.size = Vector3(bar_w, height * 0.085, thick)
	horizontal.mesh = bh
	horizontal.position = Vector3(0.0, height * 0.26, 0.0)
	horizontal.material_override = mat
	root.add_child(horizontal)
	return root


func _make_book() -> Node3D:
	var root := Node3D.new()
	var cover := MeshInstance3D.new()
	var cb := BoxMesh.new()
	cb.size = Vector3(0.22, 0.30, 0.06)
	cover.mesh = cb
	cover.material_override = _make_material(Color(0.36, 0.16, 0.10))
	root.add_child(cover)
	var pages := MeshInstance3D.new()
	var pb := BoxMesh.new()
	pb.size = Vector3(0.20, 0.275, 0.04)
	pages.mesh = pb
	pages.position = Vector3(0.015, 0.0, 0.012)
	pages.material_override = _make_material(PAPER)
	root.add_child(pages)
	# a small golden cross on the cover
	var gold := _make_material(GOLD)
	var v := MeshInstance3D.new()
	var vb := BoxMesh.new()
	vb.size = Vector3(0.025, 0.13, 0.012)
	v.mesh = vb
	v.position = Vector3(0.0, 0.0, 0.036)
	v.material_override = gold
	root.add_child(v)
	var h := MeshInstance3D.new()
	var hb := BoxMesh.new()
	hb.size = Vector3(0.085, 0.025, 0.012)
	h.mesh = hb
	h.position = Vector3(0.0, 0.03, 0.036)
	h.material_override = gold
	root.add_child(h)
	return root


func _make_halo() -> Node3D:
	var root := Node3D.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = GOLD
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.75, 0.28)
	mat.emission_energy_multiplier = 2.2
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.20
	tm.outer_radius = 0.26
	tm.rings = 24
	tm.ring_segments = 8
	ring.mesh = tm
	ring.material_override = mat
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ring)
	return root
