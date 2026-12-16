extends RefCounted
##
## Two hand-authored gestures, baked at startup the same way the idle and the
## wheel slam are: a table of character-space angles in, an Animation out.
##
## Vocabulary (measured on Cyt, not assumed): `arm` 0 hangs the arm at the side
## and positive values raise the hand backward, negative values swing it forward;
## `roll` 74 is the hanging arm and smaller values pull it into the sagittal
## plane; `elbow` folds the forearm upward, so a hanging arm with elbow ~115 puts
## the hand next to the ear.
##
## Both gestures keep the legs at rest: you stand still while making a phone call
## or signing a domain, and a jogging leg during either would look broken.

const PoseBuilder := preload("res://scripts/characters/pose_builder.gd")

const FPS := 30.0

## Shoulders carry a share of the arm pitch so the gesture does not look like it
## starts at the elbow; the upper arm carries the rest.
const SHOULDER_SHARE := 0.28
const ARM_SHARE := 0.72
## Spine lean shared over three bones.
const SPINE_SHARE: Array[float] = [0.30, 0.35, 0.35]
const HIPS_SHARE := 0.15
const NECK_SHARE := 0.35
const HEAD_SHARE := 0.65
## Forearm folded up next to the head: the "on the phone" angle.
const ELBOW_EAR := 114.0

## Left hand to the ear (calling), right arm out in front pointing the way.
const SPECIAL := {
	"duration": 1.10,
	"keys": [
		{
			"t": 0.00, "spine": 0.0, "head": 0.0,
			"arm_l": 0.0, "roll_l": 74.0, "elbow_l": 0.0, "straight_l": 0.0,
			"arm_r": 0.0, "roll_r": 74.0, "elbow_r": 0.0, "straight_r": 0.0,
			"curve": "linear",
		},
		{
			# Left hand up at the ear like taking a call; right arm swung out
			# straight in front of him. yaw swings in the horizontal plane, which
			# is what "point forward" needs - pitch alone only lifts the arm.
			"t": 0.26, "spine": -2.0, "head": 4.0,
			"arm_l": 0.0, "roll_l": 52.0, "elbow_l": 70.0, "straight_l": 0.0,
			"arm_r": 0.0, "roll_r": 30.0, "elbow_r": 0.0, "yaw_r": -70.0, "straight_r": 1.0,
			"curve": "ease_out",
		},
		{
			"t": 0.80, "spine": -2.0, "head": 4.0,
			"arm_l": 0.0, "roll_l": 51.0, "elbow_l": 72.0, "straight_l": 0.0,
			"arm_r": 1.0, "roll_r": 29.0, "elbow_r": 1.0, "yaw_r": -69.0, "straight_r": 1.0,
			"curve": "linear",
		},
		{
			"t": 1.10, "spine": 0.0, "head": 0.0,
			"arm_l": 0.0, "roll_l": 74.0, "elbow_l": 0.0, "straight_l": 0.0,
			"arm_r": 0.0, "roll_r": 74.0, "elbow_r": 0.0, "straight_r": 0.0,
			"curve": "smooth",
		},
	],
}

## Right hand raised in front of the face - the domain-expansion hand sign.
## Short and snappy (0.85 s) so it barely eats into the 8 s domain window.
const ULT := {
	"duration": 0.85,
	"keys": [
		{
			"t": 0.00, "spine": 0.0, "head": 0.0,
			"arm_l": 0.0, "roll_l": 74.0, "elbow_l": 0.0,
			"arm_r": 0.0, "roll_r": 74.0, "elbow_r": 0.0,
			"curve": "linear",
		},
		{
			"t": 0.22, "spine": 3.0, "head": 8.0,
			"arm_l": 0.0, "roll_l": 10.0, "elbow_l": 0.0, "straight_l": 0.0,
			"arm_r": 0.0, "roll_r": 40.0, "elbow_r": 110.0,
			"curve": "ease_out",
		},
		{
			"t": 0.60, "spine": 3.0, "head": 8.0,
			"arm_l": 0.0, "roll_l": 10.0, "elbow_l": 0.0, "straight_l": 0.0,
			"arm_r": 1.0, "roll_r": 39.0, "elbow_r": 112.0,
			"curve": "linear",
		},
		{
			"t": 0.85, "spine": 0.0, "head": 0.0,
			"arm_l": 0.0, "roll_l": 74.0, "elbow_l": 0.0,
			"arm_r": 0.0, "roll_r": 74.0, "elbow_r": 0.0,
			"curve": "smooth",
		},
	],
}


static func build_special(skeleton: Skeleton3D, prefix_source: Animation) -> Animation:
	return build(skeleton, prefix_source, SPECIAL)


static func build_ult(skeleton: Skeleton3D, prefix_source: Animation) -> Animation:
	return build(skeleton, prefix_source, ULT)


static func build(skeleton: Skeleton3D, prefix_source: Animation, table: Dictionary) -> Animation:
	var space := PoseBuilder.space(skeleton)
	var prefix := PoseBuilder.path_prefix(prefix_source)
	var keys: Array = table["keys"]
	var duration := float(table["duration"])

	var anim := Animation.new()
	anim.length = duration
	anim.loop_mode = Animation.LOOP_NONE

	var specs := _specs(skeleton)
	var tracks := {}
	for spec in specs:
		var bone: int = spec["idx"]
		if bone < 0:
			continue
		var path := NodePath("%s:%s" % [prefix, skeleton.get_bone_name(bone)])
		tracks[bone] = anim.add_track(Animation.TYPE_ROTATION_3D)
		anim.track_set_path(tracks[bone], path)

	var frames := int(round(duration * FPS))
	var arm_sign: Dictionary = space["arm_sign"]
	for f in frames + 1:
		var t := float(f) / FPS
		var p := _sample(keys, t, duration)
		for spec in specs:
			var bone: int = spec["idx"]
			if bone < 0 or not tracks.has(bone):
				continue
			var delta := _delta(spec, p, arm_sign, space, skeleton)
			var local := PoseBuilder.local_for(space, skeleton, bone, delta)
			anim.rotation_track_insert_key(tracks[bone], t, local)

	PoseBuilder.bake_standing_legs(anim, skeleton, space, prefix, frames, FPS)
	return anim


## The pose at a moment in the clip: eased between its two neighbouring keys.
static func _sample(keys: Array, t: float, duration: float) -> Dictionary:
	var clamped := clampf(t, 0.0, duration)
	var a: Dictionary = keys[0]
	var b: Dictionary = keys[0]
	for i in range(1, keys.size()):
		if clamped <= float(keys[i]["t"]):
			a = keys[i - 1]
			b = keys[i]
			break
		a = keys[i]
		b = keys[i]
	var span := float(b["t"]) - float(a["t"])
	var raw := 0.0 if span <= 0.0 else (clamped - float(a["t"])) / span
	var w := PoseBuilder.ease(raw, String(b.get("curve", "smooth")))
	var out := {}
	for key in [
		"spine", "head", "arm_l", "roll_l", "elbow_l", "yaw_l", "arm_r", "roll_r", "elbow_r", "yaw_r"
	]:
		out[key] = lerpf(float(a.get(key, 0.0)), float(b.get(key, 0.0)), w)
	# Per-arm "undo the rig's rest curl" amounts; tables may omit them.
	for side in ["l", "r"]:
		var key: String = "straight_" + String(side)
		out[key] = lerpf(float(a.get(key, 1.0)), float(b.get(key, 1.0)), w)
	return out


static func _specs(skeleton: Skeleton3D) -> Array[Dictionary]:
	var specs: Array[Dictionary] = []
	var spine_names := ["Spine", "Spine1", "Spine2"]
	for i in spine_names.size():
		specs.append({
			"idx": PoseBuilder.find_bone(skeleton, spine_names[i]),
			"part": "spine", "weight": SPINE_SHARE[i], "side": "",
		})
	specs.append({
		"idx": PoseBuilder.find_bone(skeleton, "Hips"),
		"part": "hips", "weight": 1.0, "side": "",
	})
	specs.append({
		"idx": PoseBuilder.find_bone(skeleton, "Neck"),
		"part": "head", "weight": NECK_SHARE, "side": "",
	})
	specs.append({
		"idx": PoseBuilder.find_bone(skeleton, "Head"),
		"part": "head", "weight": HEAD_SHARE, "side": "",
	})
	for side in ["Left", "Right"]:
		specs.append({
			"idx": PoseBuilder.find_bone(skeleton, side + "Shoulder"),
			"part": "shoulder", "weight": SHOULDER_SHARE, "side": side,
		})
		specs.append({
			"idx": PoseBuilder.find_bone(skeleton, side + "Arm"),
			"part": "arm", "weight": ARM_SHARE, "side": side,
		})
		specs.append({
			"idx": PoseBuilder.find_bone(skeleton, side + "ForeArm"),
			"part": "forearm", "weight": 1.0, "side": side,
		})
	return specs


static func _delta(
	spec: Dictionary, p: Dictionary, arm_sign: Dictionary, space: Dictionary, skeleton: Skeleton3D
) -> Quaternion:
	var part: String = spec["part"]
	var weight: float = spec["weight"]
	var side: String = spec["side"]
	var letter := "l" if side == "Left" else "r"
	var pitch := 0.0
	var roll := 0.0
	var yaw := 0.0
	match part:
		"spine":
			pitch = float(p["spine"]) * weight
		"hips":
			pitch = float(p["spine"]) * HIPS_SHARE
		"head":
			pitch = float(p["head"]) * weight
		"shoulder":
			pitch = -float(p["arm_" + letter]) * weight
			roll = float(p["roll_" + letter]) * weight * arm_sign[side]
			yaw = float(p.get("yaw_" + letter, 0.0)) * weight * arm_sign[side]
		"arm":
			pitch = -float(p["arm_" + letter]) * weight
			roll = float(p["roll_" + letter]) * weight * arm_sign[side]
			yaw = float(p.get("yaw_" + letter, 0.0)) * weight * arm_sign[side]
		"forearm":
			# The rest pose is curled, so the base is straightened first and the
			# authored elbow then folds it up toward the head from straight.
			var fold := PoseBuilder.axis_delta(-float(p["elbow_" + letter]) * weight, 0.0, 0.0)
			var straighten := PoseBuilder.straighten_delta(space, skeleton, int(spec["idx"]))
			var amount := clampf(float(p["straight_" + letter]), 0.0, 1.0)
			return fold * Quaternion.IDENTITY.slerp(straighten, amount)
	return PoseBuilder.axis_delta(pitch, roll, yaw)
