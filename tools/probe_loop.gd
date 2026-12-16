@tool
extends SceneTree
##
## Dev-only check: is the imported clip now a closed loop, bone for bone?

const TARGET := "res://assets/models/characters/Cyt/Animation/Cyt_Run.glb"


func _init() -> void:
	var root := (load(TARGET) as PackedScene).instantiate()
	var ap := root.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var clip := ""
	for lib in ap.get_animation_library_list():
		var names := ap.get_animation_library(lib).get_animation_list()
		if names.size() > 0:
			clip = names[0]
	var anim := ap.get_animation(clip)
	print("clip='%s'  length=%.3f s  loop_mode=%d  tracks=%d" % [
		clip, anim.length, anim.loop_mode, anim.get_track_count()])

	var worst := 0.0
	var worst_name := ""
	var checked := 0
	for i in anim.get_track_count():
		var n := anim.track_get_key_count(i)
		if n < 2:
			continue
		var type := anim.track_get_type(i)
		if type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_POSITION_3D:
			continue
		var first = anim.track_get_key_value(i, 0)
		var last = anim.track_get_key_value(i, n - 1)
		var d := 0.0
		if type == Animation.TYPE_ROTATION_3D:
			d = rad_to_deg((first as Quaternion).angle_to(last as Quaternion))
		else:
			d = ((first as Vector3) - (last as Vector3)).length()
		checked += 1
		if d > worst:
			worst = d
			worst_name = String(anim.track_get_path(i)).get_slice(":", 1)

	print("checked %d tracks. worst first-vs-last delta: %.4f  (%s)" % [checked, worst, worst_name])
	print("verdict: %s" % ("SEAMLESS" if worst < 0.5 else "STILL HAS A GAP"))

	var hips := -1
	var skel := root.find_child("Skeleton3D", true, false) as Skeleton3D
	if skel:
		hips = skel.find_bone("mixamorig_Hips")
	for i in anim.get_track_count():
		if i == 0:
			continue
	root.free()
	quit()
