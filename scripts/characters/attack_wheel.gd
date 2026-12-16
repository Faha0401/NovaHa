@tool
class_name AttackWheel
extends RefCounted
##
## Hand-authored "wheel" slam: both arms swing together through one full circle,
## from behind and overhead, down in front of the body.
##
## Why hand-authored: a text-to-animation model gives you a rough silhouette and
## then fights you on timing. A wheel swing is five poses and a speed curve, so
## authoring it here is faster to iterate and costs one script instead of a
## round trip through an external generator.
##
## How the angles work: every key describes the pose in CHARACTER space (X = the
## character's left, Y = up, Z = forward), not in bone space - Mixamo bone axes
## point along each bone and are unintuitive to author in. Each delta is
## converted to the bone's own frame with the parent's rest orientation:
##
##     q = R_parent^-1 * D * R_parent * rest_rotation
##
## which is "rotate this bone by D in character space, whatever its local axes
## happen to be". Roll is mirrored per side automatically, derived from which way
## each arm points at rest, so a mirrored rig still swings inward.

## Length of the whole swing, seconds. Slow wind-up, fast strike, short recovery.
const DURATION := 0.9
## Keys are baked at this rate; dense keys mean the arc is exactly what the
## table below says, with no interpolation surprises between them.
const FPS := 30

## Key poses. Pitch is degrees about +X (positive swings a limb BACKWARD), roll
## about +Z (mirrored per side), knee is a symmetric crouch amount. `curve` is
## how this key is approached from the previous one.
const KEYS: Array[Dictionary] = [
	{"t": 0.00, "spine": 2.0, "arm": 4.0, "roll": 74.0, "knee": 4.0, "head": 0.0, "hips_y": 0.000, "curve": "smooth"},
	{"t": 0.20, "spine": -10.0, "arm": 24.0, "roll": 40.0, "knee": 12.0, "head": -8.0, "hips_y": -0.030, "curve": "ease_out"},
	{"t": 0.36, "spine": -16.0, "arm": 92.0, "roll": 20.0, "knee": 18.0, "head": -14.0, "hips_y": -0.045, "curve": "smooth"},
	{"t": 0.50, "spine": 4.0, "arm": 6.0, "roll": 20.0, "knee": 12.0, "head": 4.0, "hips_y": -0.020, "curve": "ease_in"},
	{"t": 0.62, "spine": 18.0, "arm": -112.0, "roll": 24.0, "knee": 7.0, "head": 12.0, "hips_y": -0.005, "curve": "ease_out"},
	{"t": 0.74, "spine": 12.0, "arm": -66.0, "roll": 45.0, "knee": 5.0, "head": 8.0, "hips_y": 0.000, "curve": "smooth"},
	{"t": 0.90, "spine": 2.0, "arm": 4.0, "roll": 74.0, "knee": 4.0, "head": 0.0, "hips_y": 0.000, "curve": "smooth"},
]

## How the spine lean is spread over the three spine bones.
const TORSO_SHARE: Array[float] = [0.30, 0.35, 0.35]
## Crouch split: thigh forward, shin back, foot flat.
const KNEE_UPLEG := -0.45
const KNEE_SHIN := 0.90
const KNEE_FOOT := -0.45
## Shoulders follow the arms a little, which stops the swing looking like it
## starts at the elbow.
const SHOULDER_SHARE := 0.28
## Constant elbow bend, so the arms are not ruler-straight.
const ELBOW_BEND := 14.0
## The hips lean into the swing slightly more than the spine does.
const HIPS_SHARE := 0.12

# Preloaded rather than referenced by class_name: global class registration
# depends on the editor's scan cache, which a fresh clone will not have yet.
const PoseBuilder := preload("res://scripts/characters/pose_builder.gd")


static func build(skeleton: Skeleton3D, source: Animation, with_run_legs := true) -> Animation:
	var space := PoseBuilder.space(skeleton)
	var arm_sign: Dictionary = space["arm_sign"]

	var anim := Animation.new()
	anim.length = DURATION
	anim.loop_mode = Animation.LOOP_NONE

	var prefix := _path_prefix(source)
	var specs := _build_specs(skeleton)

	var rot_tracks := {}
	for spec in specs:
		var bone: int = spec["idx"]
		if bone < 0:
			continue
		var path := NodePath("%s:%s" % [prefix, skeleton.get_bone_name(bone)])
		rot_tracks[bone] = anim.add_track(Animation.TYPE_ROTATION_3D)
		anim.track_set_path(rot_tracks[bone], path)

	var frames := int(round(DURATION * FPS))
	for f in frames + 1:
		var t := float(f) / float(FPS)
		var params := sample(t)
		for spec in specs:
			var bone: int = spec["idx"]
			if bone < 0 or not rot_tracks.has(bone):
				continue
			var delta := _delta_for(spec, params, arm_sign)
			var local := PoseBuilder.local_for(space, skeleton, bone, delta)
			anim.rotation_track_insert_key(rot_tracks[bone], t, local)

	if with_run_legs:
		_bake_legs_from_run(anim, source, prefix, frames)
	else:
		PoseBuilder.bake_standing_legs(anim, skeleton, space, prefix, frames, FPS)
	return anim


## The legs are not authored: they are copied from the run cycle on the same
## frame grid, wrapped to the run's own length. That is what lets the attack play
## while the character is running instead of planting him mid-stride.
static func _bake_legs_from_run(anim: Animation, source: Animation, prefix: String, frames: int) -> void:
	if source == null or source.length <= 0.0:
		return
	var run_length := source.length
	var leg_tracks: Array[int] = []
	for t in source.get_track_count():
		var bone := String(source.track_get_path(t))
		bone = bone.substr(bone.find(":") + 1)
		var kind := int(source.track_get_type(t))
		var hips_offset := bone.ends_with("Hips") and kind == Animation.TYPE_POSITION_3D
		if _is_leg_bone(bone) or hips_offset:
			leg_tracks.append(t)
	if leg_tracks.is_empty():
		return

	var into := {}
	for track in leg_tracks:
		var path := NodePath("%s:%s" % [prefix, String(source.track_get_path(track)).substr(
				String(source.track_get_path(track)).find(":") + 1)])
		var out := anim.add_track(int(source.track_get_type(track)))
		anim.track_set_path(out, path)
		into[track] = out

	for f in frames + 1:
		var t := float(f) / float(FPS)
		var source_time := fposmod(t, run_length)
		for track in leg_tracks:
			var out: int = into[track]
			var kind := int(source.track_get_type(track))
			if kind == Animation.TYPE_ROTATION_3D:
				anim.rotation_track_insert_key(out, t, _sample_rotation(source, track, source_time))
			elif kind == Animation.TYPE_POSITION_3D:
				anim.position_track_insert_key(out, t, _sample_position(source, track, source_time))


## Lower-body bones whose motion comes from the run cycle rather than the table.
static func _is_leg_bone(bone: String) -> bool:
	for suffix in ["UpLeg", "Leg", "Foot", "ToeBase"]:
		if bone.ends_with(suffix):
			return true
	return false


## Slerped rotation sample that wraps around the loop instead of clamping.
static func _sample_rotation(source: Animation, track: int, time: float) -> Quaternion:
	var count := source.track_get_key_count(track)
	if count == 0:
		return Quaternion.IDENTITY
	var first := source.track_get_key_time(track, 0)
	var last := source.track_get_key_time(track, count - 1)
	if count == 1 or last <= first:
		return source.track_get_key_value(track, 0)
	var t := time
	if t < first or t > last:
		t = fposmod(t - first, last - first) + first
	for i in range(1, count):
		if t <= source.track_get_key_time(track, i):
			var t0 := source.track_get_key_time(track, i - 1)
			var t1 := source.track_get_key_time(track, i)
			var w := 0.0 if t1 <= t0 else (t - t0) / (t1 - t0)
			var a: Quaternion = source.track_get_key_value(track, i - 1)
			var b: Quaternion = source.track_get_key_value(track, i)
			return a.slerp(b, w)
	return source.track_get_key_value(track, count - 1)


## Linear position sample, wrapping the same way.
static func _sample_position(source: Animation, track: int, time: float) -> Vector3:
	var count := source.track_get_key_count(track)
	if count == 0:
		return Vector3.ZERO
	var first := source.track_get_key_time(track, 0)
	var last := source.track_get_key_time(track, count - 1)
	if count == 1 or last <= first:
		return source.track_get_key_value(track, 0)
	var t := time
	if t < first or t > last:
		t = fposmod(t - first, last - first) + first
	for i in range(1, count):
		if t <= source.track_get_key_time(track, i):
			var t0 := source.track_get_key_time(track, i - 1)
			var t1 := source.track_get_key_time(track, i)
			var w := 0.0 if t1 <= t0 else (t - t0) / (t1 - t0)
			var a: Vector3 = source.track_get_key_value(track, i - 1)
			var b: Vector3 = source.track_get_key_value(track, i)
			return a.lerp(b, w)
	return source.track_get_key_value(track, count - 1)


## The pose at a moment in the clip: eased between the two neighbouring keys.
static func sample(t: float) -> Dictionary:
	var clamped := clampf(t, 0.0, DURATION)
	var a: Dictionary = KEYS[0]
	var b: Dictionary = KEYS[0]
	for i in range(1, KEYS.size()):
		if clamped <= float(KEYS[i]["t"]):
			a = KEYS[i - 1]
			b = KEYS[i]
			break
		a = KEYS[i]
		b = KEYS[i]
	var span := float(b["t"]) - float(a["t"])
	var raw := 0.0 if span <= 0.0 else (clamped - float(a["t"])) / span
	var w := _ease(raw, String(b.get("curve", "smooth")))
	var out := {}
	for key in ["spine", "arm", "roll", "knee", "head", "hips_y"]:
		out[key] = lerpf(float(a[key]), float(b[key]), w)
	return out


static func _build_specs(skeleton: Skeleton3D) -> Array[Dictionary]:
	var specs: Array[Dictionary] = []
	var spine_names := ["Spine", "Spine1", "Spine2"]
	for i in spine_names.size():
		if i < TORSO_SHARE.size():
			specs.append({
				"idx": _find_bone(skeleton, spine_names[i]),
				"kind": "spine",
				"weight": TORSO_SHARE[i],
			})
	specs.append({"idx": _find_bone(skeleton, "Hips"), "kind": "hips", "weight": 1.0})
	specs.append({"idx": _find_bone(skeleton, "Neck"), "kind": "head", "weight": 0.35})
	specs.append({"idx": _find_bone(skeleton, "Head"), "kind": "head", "weight": 0.65})
	for side in ["Left", "Right"]:
		var sign: float = 1.0 if side == "Left" else -1.0
		specs.append({
			"idx": _find_bone(skeleton, side + "Shoulder"),
			"kind": "shoulder", "weight": SHOULDER_SHARE, "side": sign,
		})
		specs.append({
			"idx": _find_bone(skeleton, side + "Arm"),
			"kind": "arm", "weight": 1.0, "side": sign,
		})
		specs.append({
			"idx": _find_bone(skeleton, side + "ForeArm"),
			"kind": "elbow", "weight": 1.0, "side": sign,
		})
	return specs


## Lower body is deliberately absent from _build_specs: the legs are copied from
## the run cycle instead (see _bake_legs_from_run), so the attack can play while
## the character is running.

## Character-space rotation for one bone, given the pose parameters.
static func _delta_for(spec: Dictionary, p: Dictionary, arm_sign: Dictionary) -> Quaternion:
	var kind: String = spec["kind"]
	var weight: float = spec["weight"]
	var pitch := 0.0
	var roll := 0.0
	var yaw := 0.0
	match kind:
		"spine":
			pitch = float(p["spine"]) * weight
		"hips":
			pitch = float(p["spine"]) * HIPS_SHARE
		"head":
			pitch = float(p["head"]) * weight
		"shoulder":
			# The clavicle carries a share of the same measured pitch, and the upper
			# arm carries the rest, so the two add up to exactly the table's value
			# instead of overshooting through it.
			pitch = -float(p["arm"]) * SHOULDER_SHARE
			roll = float(p["roll"]) * weight * arm_sign["Left" if float(spec["side"]) > 0.0 else "Right"]
		"arm":
			pitch = -float(p["arm"]) * weight * (1.0 - SHOULDER_SHARE)
			roll = float(p["roll"]) * weight * arm_sign["Left" if float(spec["side"]) > 0.0 else "Right"]
		"elbow":
			# Bend the elbow toward the front of the body.
			yaw = -ELBOW_BEND * float(spec["side"])
		"upleg":
			pitch = float(p["knee"]) * KNEE_UPLEG
		"shin":
			pitch = float(p["knee"]) * KNEE_SHIN
		"foot":
			pitch = float(p["knee"]) * KNEE_FOOT
	var qx := Quaternion(Vector3.RIGHT, deg_to_rad(pitch))
	var qy := Quaternion(Vector3.UP, deg_to_rad(yaw))
	var qz := Quaternion(Vector3.BACK, deg_to_rad(roll))
	return qx * qy * qz


static func _ease(t: float, kind: String) -> float:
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


static func _find_bone(skeleton: Skeleton3D, suffix: String) -> int:
	for i in skeleton.get_bone_count():
		if skeleton.get_bone_name(i).ends_with(suffix):
			return i
	return -1


static func _path_prefix(source: Animation) -> String:
	for t in source.get_track_count():
		var text := String(source.track_get_path(t))
		var colon := text.find(":")
		if colon > 0:
			return text.substr(0, colon)
	return "Skeleton3D"
