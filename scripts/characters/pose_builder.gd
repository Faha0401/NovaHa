extends RefCounted
##
## Shared machinery for the hand-authored clips (idle, wheel slam, the special
## and the ultimate). Nothing here knows what a clip is about: it converts a
## delta expressed in CHARACTER space into the bone-local rotation an
## AnimationPlayer wants, and it can freeze the legs.
##
## Two facts about this rig decide the whole design:
##
## 1. Bone poses are local to a chain that hangs under an armature node, and the
##    armature is rotated relative to the character. A character-space delta
##    conjugated with the chain alone lands on the wrong axes (pitch and roll
##    swap, the arm pumps instead of swinging). `space()` derives that extra
##    rotation from the rest pose and `local_for()` conjugates with it.
## 2. The clips are baked from tables at 30 fps, not authored frame by frame, so
##    every value in the tables is a degree in character space: pitch swings a
##    limb fore/aft, roll pulls it toward the body, yaw twists it.

const AXIS_X := Vector3.RIGHT
const AXIS_Y := Vector3.UP
const AXIS_Z := Vector3.BACK


## Rest pose, per-bone rest world orientations and the armature rotation, with the
## live pose restored before returning (the player keeps animating meanwhile).
static func space(skeleton: Skeleton3D) -> Dictionary:
	var count := skeleton.get_bone_count()
	var live_rot: Array[Quaternion] = []
	var live_pos: Array[Vector3] = []
	for i in count:
		live_rot.append(skeleton.get_bone_pose_rotation(i))
		live_pos.append(skeleton.get_bone_pose_position(i))

	skeleton.reset_bone_poses()

	var rest_rot: Array[Quaternion] = []
	var rest_pos: Array[Vector3] = []
	var rest_world: Array[Quaternion] = []
	var rest_head: Array[Vector3] = []
	for i in count:
		rest_rot.append(skeleton.get_bone_pose_rotation(i))
		rest_pos.append(skeleton.get_bone_pose_position(i))
	for i in count:
		var parent := skeleton.get_bone_parent(i)
		var parent_world := rest_world[parent] if parent >= 0 else Quaternion.IDENTITY
		rest_world.append(parent_world * rest_rot[i])

	skeleton.force_update_all_bone_transforms()
	# Rest head positions, so a bone's authored direction can be measured.
	for i in count:
		rest_head.append(skeleton.get_bone_global_pose(i).origin)
	var rig := Quaternion.IDENTITY
	var hips := find_bone(skeleton, "Hips")
	if hips >= 0:
		var actual := skeleton.get_bone_global_pose(hips).basis.get_rotation_quaternion()
		rig = actual * rest_world[hips].inverse()

	# Which way each arm points at rest, so "roll toward the body" can mirror.
	# Read here, while the rest pose is still on the skeleton.
	var arm_sign := {"Left": 1.0, "Right": -1.0}
	for side in ["Left", "Right"]:
		var idx := find_bone(skeleton, side + "Arm")
		if idx < 0:
			continue
		var parent := skeleton.get_bone_parent(idx)
		var parent_head := (
			skeleton.get_bone_global_pose(parent).origin if parent >= 0 else Vector3.ZERO
		)
		arm_sign[side] = 1.0 if (skeleton.get_bone_global_pose(idx).origin - parent_head).x >= 0.0 else -1.0

	for i in count:
		skeleton.set_bone_pose_rotation(i, live_rot[i])
		skeleton.set_bone_pose_position(i, live_pos[i])

	return {
		"count": count,
		"rest_rot": rest_rot,
		"rest_pos": rest_pos,
		"rest_world": rest_world,
		"rest_head": rest_head,
		"rig": rig,
		"arm_sign": arm_sign,
	}


## The direction a bone points at rest: its own head to its first child's head.
static func rest_dir(space: Dictionary, skeleton: Skeleton3D, bone: int) -> Vector3:
	var heads: Array = space["rest_head"]
	var child := -1
	for i in int(space["count"]):
		if skeleton.get_bone_parent(i) == bone:
			child = i
			break
	if child < 0 or bone < 0:
		return Vector3.ZERO
	return (Vector3(heads[child]) - Vector3(heads[bone])).normalized()


## Rotation that makes a forearm continue straight out of its upper arm.
##
## This rig's REST pose is already curled: the forearm sits 78-89 degrees off the
## upper arm (tools/rig_probe.gd), so no shoulder rotation can straighten the arm
## and folding the elbow only adds to the curl. This delta is the opposite
## rotation, taken from the rest geometry itself, so the arm starts straight and
## a positive elbow value then means "bend this much from straight".
static func straighten_delta(space: Dictionary, skeleton: Skeleton3D, forearm: int) -> Quaternion:
	var upper := skeleton.get_bone_parent(forearm)
	if upper < 0 or forearm < 0:
		return Quaternion.IDENTITY
	var fore_dir := rest_dir(space, skeleton, forearm)
	var upper_dir := rest_dir(space, skeleton, upper)
	if fore_dir.length_squared() < 0.5 or upper_dir.length_squared() < 0.5:
		return Quaternion.IDENTITY
	return Quaternion(fore_dir, upper_dir)


## Character-space delta for one bone -> the local rotation that produces it.
static func local_for(space: Dictionary, skeleton: Skeleton3D, bone: int, delta: Quaternion) -> Quaternion:
	var rest_world: Array = space["rest_world"]
	var rest_rot: Array = space["rest_rot"]
	var rig: Quaternion = space["rig"]
	var parent := skeleton.get_bone_parent(bone)
	var parent_world: Quaternion = rest_world[parent] if parent >= 0 else Quaternion.IDENTITY
	var in_rig := rig.inverse() * delta * rig
	return parent_world.inverse() * in_rig * parent_world * rest_rot[bone]


## Pitch/roll/yaw in degrees, composed in the order the pose tables read them.
static func axis_delta(pitch: float, roll: float, yaw: float) -> Quaternion:
	return (
		Quaternion(AXIS_X, deg_to_rad(pitch))
		* Quaternion(AXIS_Y, deg_to_rad(yaw))
		* Quaternion(AXIS_Z, deg_to_rad(roll))
	)


## Legs held at rest, so a character standing still does not run in place.
## Hips height is frozen too, otherwise he bobs.
static func bake_standing_legs(
	anim: Animation,
	skeleton: Skeleton3D,
	space: Dictionary,
	prefix: String,
	frames: int,
	fps: float
) -> void:
	var rest_rot: Array = space["rest_rot"]
	var rest_pos: Array = space["rest_pos"]
	for bone in int(space["count"]):
		var bone_name := skeleton.get_bone_name(bone)
		var is_hips := bone_name.ends_with("Hips")
		if not is_hips and not is_leg_bone(bone_name):
			continue
		var path := NodePath("%s:%s" % [prefix, bone_name])
		if is_hips:
			var pos_track := anim.add_track(Animation.TYPE_POSITION_3D)
			anim.track_set_path(pos_track, path)
			for f in frames + 1:
				anim.position_track_insert_key(pos_track, float(f) / fps, rest_pos[bone])
		var rot_track := anim.add_track(Animation.TYPE_ROTATION_3D)
		anim.track_set_path(rot_track, path)
		for f in frames + 1:
			anim.rotation_track_insert_key(rot_track, float(f) / fps, rest_rot[bone])


static func is_leg_bone(bone: String) -> bool:
	for suffix in ["UpLeg", "Leg", "Foot", "ToeBase"]:
		if bone.ends_with(suffix):
			return true
	return false


static func find_bone(skeleton: Skeleton3D, suffix: String) -> int:
	for i in skeleton.get_bone_count():
		if skeleton.get_bone_name(i).ends_with(suffix):
			return i
	return -1


static func path_prefix(source: Animation) -> String:
	for t in source.get_track_count():
		var text := String(source.track_get_path(t))
		var colon := text.find(":")
		if colon > 0:
			return text.substr(0, colon)
	return "Skeleton3D"


static func ease(t: float, kind: String) -> float:
	match kind:
		"ease_in":
			# Slow start, fast finish: a strike accelerates into the hit.
			return t * t
		"ease_out":
			# Fast start, slow finish: anticipation settling, follow-through.
			return 1.0 - (1.0 - t) * (1.0 - t)
		"linear":
			return t
		_:
			# Smoothstep: no velocity discontinuity at either end.
			return t * t * (3.0 - 2.0 * t)
