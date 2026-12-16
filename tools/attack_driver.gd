extends Node
##
## Dev-only harness: drives the hand-authored wheel-swing attack on the real
## player scene and prints the things that decide whether it reads as an
## overhead windmill — where the hands are relative to the head, how far the
## torso leans — plus `feet`, the distance between the two foot bones, which is
## the tell for "are the legs animating at all".
##
## It fires the attack twice: once standing still (legs must stay put) and once
## while holding move_forward (legs must run).

var _player: CharacterBody3D
var _skel: Skeleton3D
var _anim: AnimationPlayer
var _idx := {}
var _frames := 0
var _phase := "stand"


func _ready() -> void:
	_player = get_parent().get_node("Main/Player") as CharacterBody3D
	_skel = _player.find_child("Skeleton3D", true, false) as Skeleton3D
	_anim = _player.find_child("AnimationPlayer", true, false) as AnimationPlayer
	for bone_name in ["mixamorig_Hips", "mixamorig_Head", "mixamorig_LeftHand", "mixamorig_RightHand",
			"mixamorig_LeftFoot", "mixamorig_RightFoot"]:
		_idx[bone_name] = _skel.find_bone(bone_name)
	for clip_name in ["generated/AttackWheel", "generated/AttackWheelStand"]:
		var clip: Animation = _anim.get_animation(clip_name)
		print("clip=%-26s tracks=%d length=%.2f" % [clip_name, clip.get_track_count(), clip.length])


func _process(_delta: float) -> void:
	_frames += 1

	# 20-49: attack from standstill, legs expected to hold still.
	if _frames == 20:
		_phase = "stand"
		_player.play_attack()
	elif _frames >= 40 and _frames <= 49 and _frames % 3 == 0:
		_print_pose("stand", _frames - 20)

	# 60+: hold move_forward, then attack; legs expected to keep running.
	elif _frames == 60:
		Input.action_press("move_forward")
	elif _frames == 63:
		_phase = "run"
		_player.play_attack()
	elif _frames >= 66 and _frames <= 75 and _frames % 3 == 0:
		_print_pose("run  ", 30 + (_frames - 66))
	elif _frames > 78:
		Input.action_release("move_forward")
		get_tree().quit()


func _print_pose(label: String, clip_frame: int) -> void:
	var hip := _origin("mixamorig_Hips").y
	var head := _origin("mixamorig_Head").y
	var hand := maxf(_origin("mixamorig_LeftHand").y, _origin("mixamorig_RightHand").y)
	print(
		"%-6s f%02d t=%.2f clip=%-22s handAboveHead=%+.2f feet=%.3f lean=%.1f"
		% [
			label,
			clip_frame,
			clip_frame / 30.0,
			String(_anim.current_animation),
			hand - head,
			_origin("mixamorig_LeftFoot").distance_to(_origin("mixamorig_RightFoot")),
			_lean(),
		]
	)


func _origin(bone_name: String) -> Vector3:
	var b: int = _idx[bone_name]
	return _skel.get_bone_global_pose(b).origin if b >= 0 else Vector3.ZERO


func _lean() -> float:
	var hips := _origin("mixamorig_Hips")
	var head := _origin("mixamorig_Head")
	return rad_to_deg((head - hips).angle_to(Vector3.UP))
