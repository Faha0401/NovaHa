extends Node
##
## Dev-only: measures how upright the character is (hips -> head axis vs world up)
## while idle and while running, and forces a side-view camera so the lean is
## visible in the captured frames.

var _player: CharacterBody3D
var _skel: Skeleton3D
var _hips := -1
var _head := -1
var _cam: Camera3D
var _frames := 0


func _ready() -> void:
	_player = get_parent().get_node("Main/Player") as CharacterBody3D
	_skel = _player.find_child("Skeleton3D", true, false) as Skeleton3D
	_hips = _skel.find_bone("mixamorig_Hips")
	_head = _skel.find_bone("mixamorig_Head")
	_cam = get_parent().get_node("SideCamera") as Camera3D
	_cam.position = Vector3(2.9, 0.95, 30.0)
	_cam.make_current()


func _process(_delta: float) -> void:
	_frames += 1
	# Track the character: he settles onto the ground after spawning in the air.
	_cam.look_at(_player.global_position + Vector3(0.0, 0.85, 0.0))
	if _frames == 45:
		Input.action_press("move_forward")
	if _frames == 105:
		Input.action_release("move_forward")
	if _frames % 15 == 0:
		var phase := "idle" if _frames < 45 else ("run " if _frames < 105 else "stop")
		var anim := _player.get("_anim") as AnimationPlayer
		print("frame %3d %s lean=%6.1f deg  has_idle=%s  clip=%s" % [
			_frames, phase, _lean_degrees(),
			str(_player.get("_has_idle")),
			anim.current_animation if anim else "none",
		])
	if _frames >= 150:
		get_tree().quit()


func _lean_degrees() -> float:
	var hip_world: Vector3 = _skel.global_transform * _skel.get_bone_global_pose(_hips).origin
	var head_world: Vector3 = _skel.global_transform * _skel.get_bone_global_pose(_head).origin
	var up := (head_world - hip_world).normalized()
	return rad_to_deg(up.angle_to(Vector3.UP))
