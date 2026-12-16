@tool
extends EditorScenePostImport
##
## Turns a raw Tripo/Mixamo locomotion export into a clip the game can use, at
## import time, for the whole skeleton.
##
## Two problems are fixed here, both of which otherwise have to be worked around
## in gameplay code:
##
## 1. TRAVELLED ROOT MOTION
##    The exporter authors forward travel on the hips bone. In Godot the hips are
##    a bone *inside* the Skeleton3D, so the mesh walks out of its own collision
##    shape and drags behind the camera. Movement belongs to the controller, so
##    horizontal (X/Z) travel is pinned to the first key; Y is kept, because the
##    vertical bob is what makes a run read as a run.
##
## 2. LOOP DISCONTINUITY
##    Clips tagged "loopable" are not. On Cyt_Run.glb the legs ended 53 deg out of
##    phase with the first frame, so every loop snapped. Worse, the 2.96 s clip
##    holds ~4.6 strides, so no trim point lines the skeleton up exactly either.
##    So: find the stride boundary that best matches frame 0, cut the clip there,
##    then ease every rotation track's tail back onto its frame-0 pose. The result
##    loops exactly - bone for bone - without reversing the animation.
##
## Wire it up per file in the import dock (Advanced Import Settings > Import
## Script), or by adding this line to the .glb.import:
##     import_script/path="res://scripts/editor/prepare_locomotion.gd"
## It re-runs on every re-import, so the fix survives re-imports and clones.
## Apply it to every locomotion GLB (idle, walk, run). Do NOT apply it to clips
## that are meant to move the body (a dash, a knockback) - those want the
## AnimationPlayer's root_motion_track instead.

## Imported bone names lose their namespace separator: "mixamorig:Hips" arrives
## as "mixamorig_Hips". Matching on the suffix keeps this rig-agnostic.
@export var root_bone_hint: String = "Hips"

## Only clips whose name contains this are treated as cycles. Tripo names them
## things like "A running animation, loopable".
@export var loop_name_hint: String = "loop"

## Seconds of easing applied at the end of a cycle. 0 = pick automatically from
## the cut length (see auto_blend_fraction).
@export var loop_blend_seconds: float = 0.0

## Automatic blend size, as a fraction of the trimmed cycle length.
@export var auto_blend_fraction: float = 0.15


func _post_import(scene: Node) -> Object:
	var player := _find_animation_player(scene)
	if player == null:
		push_warning("prepare_locomotion: no AnimationPlayer under '%s'." % scene.name)
		return scene

	for lib_name in player.get_animation_library_list():
		var lib := player.get_animation_library(lib_name)
		for anim_name in lib.get_animation_list():
			var anim := lib.get_animation(anim_name)
			var is_cycle := loop_name_hint != "" and String(anim_name).to_lower().contains(loop_name_hint.to_lower())
			var stripped := _strip_horizontal_travel(anim)
			if is_cycle:
				_close_loop(anim, scene.name, anim_name)
				anim.loop_mode = Animation.LOOP_LINEAR
			if stripped > 0:
				print("prepare_locomotion: baked travel out of %d track(s) in '%s'." % [stripped, anim_name])
	return scene


# --- 1. root motion ---------------------------------------------------------

func _strip_horizontal_travel(anim: Animation) -> int:
	var stripped := 0
	for i in anim.get_track_count():
		if anim.track_get_type(i) != Animation.TYPE_POSITION_3D:
			continue
		if not String(anim.track_get_path(i)).contains(root_bone_hint):
			continue
		var key_count := anim.track_get_key_count(i)
		if key_count < 2:
			continue
		var anchor: Vector3 = anim.track_get_key_value(i, 0)
		var moved := false
		for k in key_count:
			var v: Vector3 = anim.track_get_key_value(i, k)
			if not is_equal_approx(v.x, anchor.x) or not is_equal_approx(v.z, anchor.z):
				anim.track_set_key_value(i, k, Vector3(anchor.x, v.y, anchor.z))
				moved = true
		if moved:
			stripped += 1
	return stripped


# --- 2. loop closure --------------------------------------------------------

func _close_loop(anim: Animation, scene_name: String, anim_name: String) -> void:
	var original_length := anim.length
	var cut := _find_best_cut(anim)
	if cut <= 0.0 or cut >= original_length - 0.02:
		print("prepare_locomotion: '%s' already closes (cut %.3f / %.3f s), left as is." % [anim_name, cut, original_length])
		return

	var blend: float = loop_blend_seconds
	if blend <= 0.0:
		blend = clampf(cut * auto_blend_fraction, 0.05, 0.25)
	blend = minf(blend, cut * 0.5)

	_trim_after(anim, cut)
	anim.length = cut

	for i in anim.get_track_count():
		var type := anim.track_get_type(i)
		if type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_POSITION_3D:
			continue
		var key_count := anim.track_get_key_count(i)
		if key_count == 0:
			continue
		var first = anim.track_get_key_value(i, 0)
		var blend_start := cut - blend

		# Ease the tail onto the frame-0 pose.
		for k in key_count:
			var t: float = anim.track_get_key_time(i, k)
			if t < blend_start:
				continue
			var w: float = smoothstep(blend_start, cut, t)
			var v = anim.track_get_key_value(i, k)
			anim.track_set_key_value(i, k, _blend(type, v, first, w))

		# Guarantee a key exactly at the cut, equal to the frame-0 pose, so that
		# wrapping to t=0 is bone-for-bone continuous.
		var last_t: float = anim.track_get_key_time(i, key_count - 1)
		if last_t < cut - 0.0001:
			anim.track_insert_key(i, cut, first)
		else:
			anim.track_set_key_value(i, key_count - 1, first)

	print("prepare_locomotion: '%s' cut %.3f -> %.3f s (blend %.3f s) in '%s'." % [
		anim_name, original_length, cut, blend, scene_name])


func _trim_after(anim: Animation, cut: float) -> void:
	for i in anim.get_track_count():
		for k in range(anim.track_get_key_count(i) - 1, -1, -1):
			if anim.track_get_key_time(i, k) > cut + 0.0001:
				anim.track_remove_key(i, k)


func _blend(type: int, a, b, w: float):
	if type == Animation.TYPE_ROTATION_3D:
		return (a as Quaternion).slerp(b as Quaternion, w)
	return (a as Vector3).lerp(b as Vector3, w)


## Finds the time inside the clip whose whole-skeleton pose is closest to the
## pose at t=0 - i.e. the stride boundary. Sampling is slerped, at 60 Hz.
func _find_best_cut(anim: Animation) -> float:
	var tracks := []
	for i in anim.get_track_count():
		if anim.track_get_type(i) == Animation.TYPE_ROTATION_3D:
			tracks.append(i)
	if tracks.size() == 0:
		return anim.length

	var base := []
	for i in tracks:
		base.append(_quat_at(anim, i, 0.0))

	var step := 1.0 / 60.0
	var lower := maxf(0.25, anim.length * 0.1)
	var best_t := anim.length
	var best_score := INF
	var t := lower
	while t < anim.length - step:
		var score := 0.0
		for k in tracks.size():
			score += rad_to_deg(base[k].angle_to(_quat_at(anim, tracks[k], t)))
		if score < best_score:
			best_score = score
			best_t = t
		t += step
	return best_t


## Slerped sample of a rotation track at an arbitrary time.
func _quat_at(anim: Animation, track: int, t: float) -> Quaternion:
	var n := anim.track_get_key_count(track)
	if n == 0:
		return Quaternion.IDENTITY
	if n == 1 or t <= anim.track_get_key_time(track, 0):
		return anim.track_get_key_value(track, 0)
	if t >= anim.track_get_key_time(track, n - 1):
		return anim.track_get_key_value(track, n - 1)

	var lo := 0
	var hi := n - 1
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if anim.track_get_key_time(track, mid) <= t:
			lo = mid
		else:
			hi = mid
	var t0: float = anim.track_get_key_time(track, lo)
	var t1: float = anim.track_get_key_time(track, hi)
	var f := 0.0 if is_equal_approx(t1, t0) else (t - t0) / (t1 - t0)
	var q0: Quaternion = anim.track_get_key_value(track, lo)
	var q1: Quaternion = anim.track_get_key_value(track, hi)
	return q0.slerp(q1, f)


func _find_animation_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child in node.get_children():
		var found := _find_animation_player(child)
		if found != null:
			return found
	return null
