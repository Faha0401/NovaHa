extends Node
##
## Dev-only driver: presses "move_forward" through the real input map and prints
## how far the body travelled versus how far the *mesh* drifted away from it.
##
## That comparison is the whole point. Root motion lived on the hips bone, so
## the skin crept ahead of the CharacterBody3D while the capsule stayed put. If
## `drift` stays ~0 while `travelled` climbs, the clip is genuinely in place.

@export var run_frames: int = 240

var _player: CharacterBody3D
var _skeleton: Skeleton3D
var _hips := -1
var _frames := 0
var _start := Vector3.ZERO
var _offset0 := Vector3.ZERO


func _ready() -> void:
	_player = get_parent().get_node("Main/Player") as CharacterBody3D
	_skeleton = _player.find_child("Skeleton3D", true, false) as Skeleton3D
	if _skeleton:
		_hips = _skeleton.find_bone("mixamorig_Hips")
	print("input actions ok: move_forward=%s sprint=%s jump=%s" % [
		InputMap.has_action("move_forward"),
		InputMap.has_action("sprint"),
		InputMap.has_action("jump"),
	])
	print("hips bone index: %d" % _hips)
	_start = _player.global_position
	_offset0 = _hip_xz_offset()
	print("spawn body=%s hip_xz_offset=%s" % [_start, _offset0])
	Input.action_press("move_forward")


func _process(_delta: float) -> void:
	_frames += 1
	if _frames % 40 == 0:
		var off := _hip_xz_offset()
		print("frame %3d  body=%-28s travelled=%.2fm  hip_xz_offset=%-28s drift=%.4fm" % [
			_frames,
			str(_player.global_position.snapped(Vector3.ONE * 0.01)),
			(_player.global_position - _start).length(),
			str(off.snapped(Vector3.ONE * 0.001)),
			(off - _offset0).length(),
		])
	if _frames >= run_frames:
		Input.action_release("move_forward")
		print("DONE travelled=%.2fm drift=%.4fm" % [
			(_player.global_position - _start).length(),
			(_hip_xz_offset() - _offset0).length(),
		])
		get_tree().quit()


func _hip_xz_offset() -> Vector3:
	if _skeleton == null or _hips < 0:
		return Vector3.ZERO
	var hip_global: Vector3 = _skeleton.global_transform * _skeleton.get_bone_global_pose(_hips).origin
	var d := hip_global - _player.global_position
	return Vector3(d.x, 0.0, d.z)
