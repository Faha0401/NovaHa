extends Node
##
## Dev-only harness for the two gestures. Prints, for each hand, how far it is
## from the head bone and how far in FRONT of the head it sits (the character
## faces -Z, so more negative z is more in front), plus the foot separation to
## prove the legs stay planted.
##
## Read the output as:
##   special - left hand close to the head (Ld small, Lz ~ 0), right hand far
##             away and well in front (Rd large, Rz strongly negative).
##   ult     - right hand close to the head and in front (Rd small, Rz < 0).

var _player: CharacterBody3D
var _skel: Skeleton3D
var _anim: AnimationPlayer
var _idx := {}
var _frames := 0
var _cam: Camera3D


func _ready() -> void:
	_player = get_parent().get_node("Main/Player") as CharacterBody3D
	_skel = _player.find_child("Skeleton3D", true, false) as Skeleton3D
	_anim = _player.find_child("AnimationPlayer", true, false) as AnimationPlayer
	for bone_name in ["mixamorig_Hips", "mixamorig_Head", "mixamorig_LeftHand", "mixamorig_RightHand",
			"mixamorig_LeftForeArm", "mixamorig_RightForeArm", "mixamorig_LeftFoot",
			"mixamorig_RightFoot", "mixamorig_LeftShoulder", "mixamorig_RightShoulder"]:
		_idx[bone_name] = _skel.find_bone(bone_name)
	_cam = get_parent().get_node("SideCamera") as Camera3D
	if _cam:
		_cam.make_current()
	for clip_name in ["generated/SpecialCall", "generated/UltDomain"]:
		var clip: Animation = _anim.get_animation(clip_name)
		print("clip=%-24s tracks=%d length=%.2f" % [clip_name, clip.get_track_count(), clip.length])


func _process(_delta: float) -> void:
	_frames += 1
	if _cam:
		# Frame every frame: he settles onto the ground after spawning in the air.
		_cam.look_at(_player.global_position + Vector3(0.0, 0.72, 0.0))

	if _frames == 20:
		_player.play_special()
	elif _frames >= 26 and _frames <= 50 and _frames % 6 == 0:
		_print_pose("special")

	elif _frames == 70:
		_player.play_ult()
	elif _frames >= 76 and _frames <= 116 and _frames % 8 == 0:
		_print_pose("ult    ")

	elif _frames > 126:
		get_tree().quit()


func _print_pose(label: String) -> void:
	# Everything below is WORLD space, measured against the character's own facing,
	# because the skeleton sits inside a model node that is rotated against the body.
	var head := _origin("mixamorig_Head")
	var lhand := _origin("mixamorig_LeftHand")
	var rhand := _origin("mixamorig_RightHand")
	var lsh := _origin("mixamorig_LeftShoulder")
	var rsh := _origin("mixamorig_RightShoulder")
	var fwd := -_player.global_basis.z.normalized()
	print(
		"%-8s clip=%-22s  L: d=%.2f front=%+.2f up=%+.2f | R: d=%.2f front=%+.2f up=%+.2f"
		% [
			label,
			String(_anim.current_animation),
			lhand.distance_to(head),
			(lhand - head).dot(fwd),
			lhand.y - head.y,
			rhand.distance_to(head),
			(rhand - head).dot(fwd),
			rhand.y - head.y,
		]
	)
	print("         around: R hand vs R shoulder  front=%+.2f up=%+.2f" % [
		(rhand - rsh).dot(fwd), rhand.y - rsh.y])


func _origin(bone_name: String) -> Vector3:
	var b: int = _idx[bone_name]
	if b < 0:
		return Vector3.ZERO
	return _skel.global_transform * _skel.get_bone_global_pose(b).origin
