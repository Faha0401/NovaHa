@tool
class_name IdlePose
extends RefCounted
##
## Builds a stand-in "Idle" clip at runtime, until a real idle animation exists.
##
## Why this is needed: the only clip is a run cycle, and freezing it mid-stride
## leaves the character hunched forward with a bent spine - it reads as "running
## in place", not "standing". There is no idle clip to fall back on.
##
## How it works: the skeleton's REST pose is upright (straight legs, level
## spine) but has the arms out in a T/A pose. The run clip has the arms near the
## body, so the generated idle takes the rest pose for the torso and legs and a
## time-averaged arm pose from the source clip (averaging the swing keeps the
## arms hanging instead of frozen mid-swing). Values are read back off the live
## skeleton after `reset_bone_poses()`, so the clip is written in exactly the
## same space the AnimationPlayer reads - no assumptions about how bone poses
## compose with rest transforms.
##
## Delete this the day a real idle GLB lands: a hand-keyed idle is better than
## any generated one.

## Bones taken from the source clip rather than the rest pose. Matched as
## substrings of the bone name, which covers any `mixamorig_`-style rig.
const KEEP_FROM_SOURCE: Array[String] = [
	"Shoulder", "Arm", "Hand",
	"Thumb", "Index", "Middle", "Pinky", "Ring",
]

## Samples used when averaging the arm swing.
const SWING_SAMPLES := 24


static func build(skeleton: Skeleton3D, source: Animation) -> Animation:
	var bone_count := skeleton.get_bone_count()

	# Snapshot the live pose so we can put it back afterwards.
	var live_rot: Array[Quaternion] = []
	var live_pos: Array[Vector3] = []
	for i in bone_count:
		live_rot.append(skeleton.get_bone_pose_rotation(i))
		live_pos.append(skeleton.get_bone_pose_position(i))

	# Rest pose = upright stand.
	skeleton.reset_bone_poses()
	var rest_rot: Array[Quaternion] = []
	var rest_pos: Array[Vector3] = []
	for i in bone_count:
		rest_rot.append(skeleton.get_bone_pose_rotation(i))
		rest_pos.append(skeleton.get_bone_pose_position(i))

	# Put the live pose back; the player keeps running until the swap.
	for i in bone_count:
		skeleton.set_bone_pose_rotation(i, live_rot[i])
		skeleton.set_bone_pose_position(i, live_pos[i])

	var anim := Animation.new()
	anim.length = 0.1
	anim.loop_mode = Animation.LOOP_LINEAR

	# Reuse the source clip's track paths verbatim: they are already relative to
	# the AnimationPlayer's root_node, so they resolve exactly as the run clip does.
	for t in source.get_track_count():
		var type := source.track_get_type(t)
		if type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_POSITION_3D:
			continue
		var path := source.track_get_path(t)
		# Bone tracks are "Armature/Skeleton3D:bone_name"; take everything after
		# the colon. (String.get_slice with a negative index does not count from
		# the end here, so slice manually.)
		var path_text := String(path)
		var colon := path_text.find(":")
		if colon < 0:
			continue
		var bone := skeleton.find_bone(path_text.substr(colon + 1))
		if bone < 0:
			continue
		var from_source := _keep_from_source(skeleton.get_bone_name(bone))

		var nt := anim.add_track(type)
		anim.track_set_path(nt, path)
		var value
		if type == Animation.TYPE_ROTATION_3D:
			value = _average_rotation(source, t) if from_source else rest_rot[bone]
		else:
			# Only the hips carry a position track; a standing pose wants the
			# rest offset (no vertical bob), not the run's bobbing hips.
			value = rest_pos[bone]
		anim.track_insert_key(nt, 0.0, value)
		anim.track_insert_key(nt, anim.length, value)

	return anim


## Mean of a rotation track over the whole clip, so a swinging limb settles at
## its middle position instead of at whatever frame happens to be first.
static func _average_rotation(source: Animation, track: int) -> Quaternion:
	var key_count := source.track_get_key_count(track)
	if key_count == 0:
		return Quaternion.IDENTITY
	if key_count == 1:
		return source.track_get_key_value(track, 0)

	# Sample inside this track's own key range: trimming leaves some tracks
	# starting after t=0.
	var start := source.track_get_key_time(track, 0)
	var end := source.track_get_key_time(track, key_count - 1)
	var acc := Quaternion(0.0, 0.0, 0.0, 0.0)
	var reference := Quaternion.IDENTITY
	var samples := 0
	for i in SWING_SAMPLES:
		var time := lerpf(start, end, float(i) / float(SWING_SAMPLES - 1))
		var q := _sample_rotation(source, track, time)
		if samples == 0:
			reference = q
		# Keep every sample in the same hemisphere, or the sum cancels out.
		elif q.dot(reference) < 0.0:
			q = Quaternion(-q.x, -q.y, -q.z, -q.w)
		acc = Quaternion(acc.x + q.x, acc.y + q.y, acc.z + q.z, acc.w + q.w)
		samples += 1
	if samples == 0:
		return source.track_get_key_value(track, 0)
	return acc.normalized()


## SlERP between the two neighbouring keys, so this works on any track type.
## (Animation.value_track_interpolate refuses TYPE_ROTATION_3D tracks: it errors
## with "t->type != TYPE_VALUE" and returns null.)
static func _sample_rotation(source: Animation, track: int, time: float) -> Quaternion:
	var count := source.track_get_key_count(track)
	var first := source.track_get_key_time(track, 0)
	var last := source.track_get_key_time(track, count - 1)
	var t := clampf(time, first, last)
	var i := 0
	while i < count - 2 and source.track_get_key_time(track, i + 1) < t:
		i += 1
	var t0 := source.track_get_key_time(track, i)
	var t1 := source.track_get_key_time(track, i + 1)
	var a: Quaternion = source.track_get_key_value(track, i)
	var b: Quaternion = source.track_get_key_value(track, i + 1)
	if t1 <= t0:
		return a
	return a.slerp(b, (t - t0) / (t1 - t0))


static func _keep_from_source(bone_name: String) -> bool:
	for part in KEEP_FROM_SOURCE:
		if bone_name.contains(part):
			return true
	return false
