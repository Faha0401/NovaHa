extends SceneTree
##
## First-person head-shadow probe (task-23).
##
## Headless (logic + mesh invariants, all characters):
##   godot --headless --path . --script tools/fp_shadow_probe.gd
## Windowed (also renders the FP shadow into an off-screen SubViewport and
## proves the head silhouette is in it; saves PNGs into --render=<dir>):
##   godot --path . --script tools/fp_shadow_probe.gd -- --render=<out_dir>
##
## Verify:
##   * every FP-cutout mesh has exactly one SHADOWS_ONLY proxy under Visual,
##     using the ORIGINAL full mesh (head vertices included) + same skin /
##     skeleton / materials / layers;
##   * the visible cutout mesh has no head triangles and cast_shadow OFF;
##   * proxies are NOT under Model (3rd-person / rig overlays / after-image
##     clone never see them);
##   * _apply_fp_cutout() is idempotent (no stacked proxies);
##   * set_first_person(false) restores original meshes + cast_shadow and
##     removes every proxy; 3rd person has no proxies;
##   * switching characters in FP leaves exactly one proxy per new cutout;
##   * windowed (also auto-runs when a display is available): renders the FP
##     shadow into an off-screen SubViewport and proves the head silhouette is
##     in the shadow: FP-with-proxy shadow adds pixels over the old headless
##     (cutout-only) shadow and matches the third-person full-body shadow
##     outside the visible body.

const PLAYER_SCENE := "res://scenes/characters/player.tscn"
const CHAR_ORDER: Array = ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship"]
const SHADOWS_ONLY := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
const SHADOW_OFF := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

var _failures: Array = []
var _passes: int = 0
var _render_dir: String = ""
var _player: Node3D
var _head_y: Dictionary = {}


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--render="):
			_render_dir = a.substr("--render=".length())
	_run.call_deferred()


func _check(name: String, ok: bool, detail: String) -> void:
	if ok:
		_passes += 1
	else:
		_failures.append(name)
	print("[fp-shadow] %s %s: %s" % ["PASS" if ok else "FAIL", name, detail])


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	_player = load(PLAYER_SCENE).instantiate()
	root.add_child(_player)
	await _frames(3)
	_player.set_physics_process(false)
	await physics_frame
	_player.select_character("cyt")
	await _frames(1)

	await _test_all_characters_toggle()
	await _test_fp_character_switch()
	await _test_idempotent()
	_check("third person leaves no proxies", _proxies(_player).is_empty() and _proxy_nodes(_player).is_empty() and _cutouts(_player).is_empty(),
		"proxies=%d nodes=%d cutouts=%d" % [_proxies(_player).size(), _proxy_nodes(_player).size(), _cutouts(_player).size()])

	if _render_dir != "":
		await _render_proof()
	elif DisplayServer.get_name() != "headless":
		await _render_proof()

	print("[fp-shadow] RESULT %d pass, %d fail %s" % [_passes, _failures.size(), str(_failures)])
	quit(0 if _failures.is_empty() else 1)


# --- helpers -----------------------------------------------------------------

func _visual() -> Node3D:
	return _player.get_node("Visual") as Node3D


func _model() -> Node3D:
	return _player.get_node("Visual/Model") as Node3D


func _proxies(p: Node) -> Array:
	return p.get("_fp_shadow_proxies") as Array


func _proxy_nodes(p: Node) -> Array:
	var out: Array = []
	for m in p.get_node("Visual").find_children("*", "MeshInstance3D", true, false):
		if (m as Node).has_meta("fp_shadow_proxy"):
			out.append(m)
	return out


func _cutouts(p: Node) -> Array:
	var out: Array = []
	for m in p.get_node("Visual/Model").find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi != null and mi.has_meta("fp_cutout"):
			out.append(mi)
	return out


func _head_info(skel: Skeleton3D) -> Dictionary:
	# Same rule as player_controller._apply_fp_cutout().
	var head_bone: int = -1
	for i in skel.get_bone_count():
		if skel.get_bone_name(i).ends_with("Head"):
			head_bone = i
			break
	if head_bone < 0:
		return {"ok": false}
	return {"ok": true, "bone": head_bone, "cut_y": skel.get_bone_global_rest(head_bone).origin.y - 0.04}


func _head_binds(skin: Skin, head_bone: int) -> Array:
	var out: Array = []
	for b in skin.get_bind_count():
		var bname := skin.get_bind_name(b)
		if skin.get_bind_bone(b) == head_bone or (bname != "" and bname.ends_with("Head")):
			out.append(b)
	return out


func _mesh_stats(mesh: Mesh, skin: Skin, head_binds: Array, cut_y: float) -> Dictionary:
	# Rest-pose vertex y vs the neck cut; head-weighted triangles vs geometric.
	var tris: int = 0
	var head_tris: int = 0
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var bones_raw = arr[Mesh.ARRAY_BONES]
		var weights_raw = arr[Mesh.ARRAY_WEIGHTS]
		var head: PackedFloat32Array = PackedFloat32Array()
		head.resize(verts.size())
		head.fill(0.0)
		if bones_raw != null and weights_raw != null:
			var bones: PackedInt32Array = bones_raw
			var weights: PackedFloat32Array = weights_raw
			@warning_ignore("integer_division")
			var per_vert: int = bones.size() / maxi(verts.size(), 1)
			if per_vert > 0:
				for v in verts.size():
					var w: float = 0.0
					for k in per_vert:
						if head_binds.has(bones[v * per_vert + k]):
							w += weights[v * per_vert + k]
					head[v] = w
		var idx_raw = arr[Mesh.ARRAY_INDEX]
		var idx: PackedInt32Array = PackedInt32Array()
		if idx_raw == null:
			idx.resize(verts.size())
			for v in verts.size():
				idx[v] = v
		else:
			idx = idx_raw
		for t in range(0, idx.size() - 2, 3):
			var a: int = idx[t]
			var b: int = idx[t + 1]
			var c: int = idx[t + 2]
			var cy: float = (verts[a].y + verts[b].y + verts[c].y) / 3.0
			tris += 1
			if head[a] + head[b] + head[c] > 1.0 or cy > cut_y:
				head_tris += 1
	return {"tris": tris, "head_tris": head_tris}


func _scan_above(mesh: Mesh, cut_y: float) -> Dictionary:
	var out: Dictionary = {}
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx_raw = arr[Mesh.ARRAY_INDEX]
		var n: int = verts.size()
		var refd: Array = []
		if idx_raw == null:
			for v in n:
				refd.append(v)
		else:
			var idx: PackedInt32Array = idx_raw
			var seen: Dictionary = {}
			for i in idx.size():
				if not seen.has(idx[i]):
					seen[idx[i]] = true
					refd.append(idx[i])
		var above: int = 0
		var max_y: float = -1e9
		for v in refd:
			var y: float = verts[v].y
			if y > max_y:
				max_y = y
			if y > cut_y + 0.12:
				above += 1
		out[s] = {"above": above, "max_y": max_y, "verts": n, "refd": refd.size()}
	return out


func _mesh_head_above(mesh: Mesh, cut_y: float) -> int:
	var total: int = 0
	var stats := _scan_above(mesh, cut_y)
	for s in stats:
		total += int(stats[s]["above"])
	return total


func _mesh_max_y(mesh: Mesh) -> float:
	var m: float = -1e9
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for v in verts.size():
			if verts[v].y > m:
				m = verts[v].y
	return m


# --- tests -------------------------------------------------------------------

func _test_all_characters_toggle() -> void:
	_player.select_character("cyt")
	await _frames(1)
	for id in CHAR_ORDER:
		_player.select_character(id)
		await _frames(1)
		var model := _model()
		var skel := model.find_child("Skeleton3D", true, false) as Skeleton3D
		var hi := _head_info(skel)
		if not bool(hi["ok"]):
			_check("char %s has Head bone" % id, false, "no Head bone in %s" % id)
			continue
		var cut_y: float = float(hi["cut_y"])
		var head_bone: int = int(hi["bone"])
		# Third-person baseline: record every mesh's cast_shadow + mesh.
		var baseline: Dictionary = {}
		for m in model.find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi != null and mi.mesh != null:
				baseline[mi] = {"cast": mi.cast_shadow, "mesh": mi.mesh}
		_player.set_first_person(true)
		await _frames(1)
		_check_char_fp(id, skel, cut_y, head_bone, baseline)
		_player.set_first_person(false)
		await _frames(1)
		_check_char_restored(id, baseline)


func _check_char_fp(id: String, skel: Skeleton3D, cut_y: float, head_bone: int, baseline: Dictionary) -> void:
	var cutouts := _cutouts(_player)
	var proxies := _proxies(_player)
	var pnodes := _proxy_nodes(_player)
	_check("char %s fp has cutout meshes" % id, cutouts.size() > 0, "cutouts=%d proxies=%d" % [cutouts.size(), proxies.size()])
	_check("char %s proxy count == cutout count" % id, proxies.size() == cutouts.size() and pnodes.size() == proxies.size(),
		"cutouts=%d proxies=%d proxy_nodes=%d" % [cutouts.size(), proxies.size(), pnodes.size()])
	# Map original mesh -> cutout mi so we can pair proxies with their cutout.
	var by_orig: Dictionary = {}
	for mi in cutouts:
		if mi.has_meta("fp_orig_mesh"):
			by_orig[mi.get_meta("fp_orig_mesh")] = mi
	var bad_cast: int = 0
	var bad_mesh: int = 0
	var bad_parent: int = 0
	var bad_skel: int = 0
	var bad_skin: int = 0
	var bad_layers: int = 0
	var bad_mat: int = 0
	var cut_head_tris: int = 0
	var cut_above: int = 0
	var orig_head_tris: int = 0
	var orig_above: int = 0
	var proxy_head_above: int = 0
	var cut_cast_on: int = 0
	var missing_meta: int = 0
	var matched_proxies: int = 0
	var vis := _visual()
	var model := _model()
	for p in proxies:
		if p == null or not is_instance_valid(p):
			continue
		if p.mesh == null:
			continue
		if p.cast_shadow != SHADOWS_ONLY:
			bad_cast += 1
		if p.get_parent() != vis:
			bad_parent += 1
		if not by_orig.has(p.mesh):
			bad_mesh += 1
			continue
		matched_proxies += 1
		var src: MeshInstance3D = by_orig[p.mesh]
		if not src.has_meta("fp_orig_cast_shadow"):
			missing_meta += 1
		if src.cast_shadow != SHADOW_OFF:
			cut_cast_on += 1
		if p.skin != src.skin:
			bad_skin += 1
		if p.layers != src.layers:
			bad_layers += 1
		if p.material_override != src.material_override or p.material_overlay != src.material_overlay:
			bad_mat += 1
		var skel_node: Node = model.find_child("Skeleton3D", true, false)
		if not String(src.skeleton).is_empty():
			var bound: Node = src.get_node_or_null(src.skeleton)
			if bound != null:
				skel_node = bound
		if String(p.skeleton).is_empty() or p.get_node_or_null(p.skeleton) != skel_node:
			bad_skel += 1
		var binds := _head_binds(src.skin, head_bone)
		var orig: Mesh = src.get_meta("fp_orig_mesh")
		orig_head_tris += _mesh_stats(orig, src.skin, binds, cut_y)["head_tris"]
		orig_above += _mesh_head_above(orig, cut_y)
		cut_head_tris += _mesh_stats(src.mesh, src.skin, binds, cut_y)["head_tris"]
		cut_above += _mesh_head_above(src.mesh, cut_y)
		proxy_head_above += _mesh_head_above(p.mesh, cut_y)
	_check("char %s proxy cast_shadow is SHADOWS_ONLY" % id, bad_cast == 0, "bad=%d proxies=%d" % [bad_cast, proxies.size()])
	_check("char %s proxy parented under Visual (not Model)" % id, bad_parent == 0 and not _is_under_model(proxies),
		"bad_parent=%d under_model=%s" % [bad_parent, str(_is_under_model(proxies))])
	_check("char %s proxy uses the full original mesh" % id, bad_mesh == 0 and matched_proxies == proxies.size(),
		"matched=%d proxies=%d bad_mesh=%d" % [matched_proxies, proxies.size(), bad_mesh])
	_check("char %s proxy keeps skin/layers/material" % id, bad_skin == 0 and bad_layers == 0 and bad_mat == 0,
		"skin=%d layers=%d mat=%d" % [bad_skin, bad_layers, bad_mat])
	_check("char %s proxy skeleton resolves to the same Skeleton3D" % id, bad_skel == 0, "bad_skel=%d" % bad_skel)
	_check("char %s cutout mesh cast_shadow OFF + meta saved" % id, cut_cast_on == 0 and missing_meta == 0,
		"cut_cast_on=%d missing_meta=%d" % [cut_cast_on, missing_meta])
	_check("char %s cutout mesh has no head triangles" % id, cut_head_tris == 0 and cut_above == 0,
		"cut_head_tris=%d cut_above_neck=%d (orig head_tris=%d above=%d)" % [cut_head_tris, cut_above, orig_head_tris, orig_above])
	_check("char %s proxy mesh includes the head" % id, orig_above > 0 and proxy_head_above == orig_above and orig_head_tris > 0,
		"proxy_above_neck=%d orig_above=%d orig_head_tris=%d" % [proxy_head_above, orig_above, orig_head_tris])
	_check("char %s baseline had full meshes" % id, baseline.size() > 0, "meshes=%d" % baseline.size())


func _is_under_model(proxies: Array) -> bool:
	var model := _model()
	for p in proxies:
		if p != null and is_instance_valid(p) and model.is_ancestor_of(p):
			return true
	return false


func _check_char_restored(id: String, baseline: Dictionary) -> void:
	var cutouts := _cutouts(_player)
	var proxies := _proxies(_player)
	var pnodes := _proxy_nodes(_player)
	var bad_mesh: int = 0
	var bad_cast: int = 0
	var checked: int = 0
	for mi in baseline:
		if not is_instance_valid(mi):
			continue
		checked += 1
		var b: Dictionary = baseline[mi]
		if mi.mesh != b["mesh"]:
			bad_mesh += 1
		if mi.cast_shadow != int(b["cast"]):
			bad_cast += 1
	_check("char %s fp-off restores meshes + cast_shadow" % id, cutouts.is_empty() and bad_mesh == 0 and bad_cast == 0,
		"cutouts=%d bad_mesh=%d bad_cast=%d checked=%d" % [cutouts.size(), bad_mesh, bad_cast, checked])
	_check("char %s fp-off removes every proxy" % id, proxies.is_empty() and pnodes.is_empty(),
		"proxies=%d proxy_nodes=%d" % [proxies.size(), pnodes.size()])


func _test_fp_character_switch() -> void:
	_player.select_character("cyt")
	await _frames(1)
	_player.set_first_person(true)
	await _frames(1)
	var c0 := _cutouts(_player).size()
	var p0 := _proxies(_player).size()
	_check("fp switch setup on cyt", c0 > 0 and p0 == c0, "cutouts=%d proxies=%d" % [c0, p0])
	for id in ["fulk", "paksum", "yoga"]:
		_player.select_character(id)
		await _frames(1)
		var model := _model()
		var skel := model.find_child("Skeleton3D", true, false) as Skeleton3D
		var hi := _head_info(skel)
		var cut_y: float = float(hi.get("cut_y", 0.0))
		var cutouts := _cutouts(_player)
		var proxies := _proxies(_player)
		var pnodes := _proxy_nodes(_player)
		# proxy meshes must belong to the NEW model's meshes (no stale ones)
		var new_meshes: Dictionary = {}
		for m in model.find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi != null and mi.has_meta("fp_cutout"):
				new_meshes[mi.get_meta("fp_orig_mesh")] = true
		var stale: int = 0
		var valid: int = 0
		for p in proxies:
			if p == null or not is_instance_valid(p):
				stale += 1
			elif not new_meshes.has(p.mesh):
				stale += 1
			else:
				valid += 1
		var proxy_above: int = 0
		for p in proxies:
			if p != null and is_instance_valid(p):
				proxy_above += _mesh_head_above(p.mesh, cut_y)
		_check("fp switch to %s: one fresh proxy per cutout, no stale" % id,
			cutouts.size() > 0 and proxies.size() == cutouts.size() and pnodes.size() == proxies.size() and stale == 0 and valid == proxies.size(),
			"cutouts=%d proxies=%d nodes=%d stale=%d valid=%d" % [cutouts.size(), proxies.size(), pnodes.size(), stale, valid])
		_check("fp switch to %s: proxies keep the head" % id, proxy_above > 0, "proxy_above_neck=%d cut_y=%.3f" % [proxy_above, cut_y])
	_player.set_first_person(false)
	await _frames(1)
	_player.select_character("cyt")
	await _frames(1)
	_check("fp switch then off: clean third person", _proxies(_player).is_empty() and _proxy_nodes(_player).is_empty() and _cutouts(_player).is_empty(),
		"proxies=%d nodes=%d cutouts=%d" % [_proxies(_player).size(), _proxy_nodes(_player).size(), _cutouts(_player).size()])


func _test_idempotent() -> void:
	_player.set_first_person(true)
	await _frames(1)
	var cut := _cutouts(_player).size()
	var px := _proxies(_player).size()
	_player.call("_apply_fp_cutout")
	_player.call("_apply_fp_cutout")
	await _frames(1)
	var cut2 := _cutouts(_player).size()
	var px2 := _proxies(_player).size()
	var pnodes2 := _proxy_nodes(_player).size()
	_check("_apply_fp_cutout is idempotent (no stacked proxies)",
		cut > 0 and cut == cut2 and px == px2 and px2 == cut2 and pnodes2 == px2,
		"before cutouts=%d proxies=%d; after 2 calls cutouts=%d proxies=%d nodes=%d" % [cut, px, cut2, px2, pnodes2])
	_player.set_first_person(false)
	await _frames(1)


# --- windowed render proof -----------------------------------------------------

func _render_proof() -> void:
	if DisplayServer.get_name() == "headless":
		print("[fp-shadow] render proof skipped: headless display server")
		return
	var vp := SubViewport.new()
	vp.size = Vector2i(320, 320)
	vp.own_world_3d = true
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.60, 0.68, 0.78)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.78, 0.85)
	env.ambient_light_energy = 0.55
	we.environment = env
	vp.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.light_energy = 1.5
	sun.rotation_degrees = Vector3(-55.0, 25.0, 0.0)
	sun.directional_shadow_max_distance = 40.0
	vp.add_child(sun)
	var plane := PlaneMesh.new()
	plane.size = Vector2(24, 24)
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.86, 0.84, 0.78)
	gmat.roughness = 1.0
	gmat.metallic = 0.0
	plane.material = gmat
	var ground := MeshInstance3D.new()
	ground.mesh = plane
	ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	vp.add_child(ground)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 4.6
	cam.near = 0.05
	cam.far = 40.0
	vp.add_child(cam)
	cam.position = Vector3(0.7, 12.0, 0.7)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	var pl: Node3D = load(PLAYER_SCENE).instantiate()
	vp.add_child(pl)
	pl.set_physics_process(false)
	pl.set_process_input(false)
	pl.set_process_unhandled_input(false)
	pl.select_character("fulk")
	await _frames(2)
	cam.current = true
	await _frames(2)
	# Let the renderer settle before measuring.
	for i in 6:
		await process_frame
	await RenderingServer.frame_post_draw
	var visual := pl.get_node("Visual") as Node3D
	var model := pl.get_node("Visual/Model") as Node3D
	# 1) baseline: no player at all (used only for the third-person body mask).
	visual.visible = false
	var base: Image = await _grab(vp)
	# 2) FP on, proxy casting (SHADOWS_ONLY), visible cutout hidden: isolates the
	#    shadow pass (a SHADOWS_ONLY mesh is not rendered in the color pass).
	pl.set_first_person(true)
	visual.visible = true
	model.visible = false
	await _frames(2)
	var on_img: Image = await _grab(vp)
	# 3) hide the shadow proxies, model still hidden: FP reference with no
	#    shadow at all (same UI/crosshair as on_img, so only the shadow differs).
	var proxies := _proxies(pl)
	for p in proxies:
		if p != null and is_instance_valid(p):
			p.visible = false
	await _frames(2)
	var fp_noshadow: Image = await _grab(vp)
	var fp_on_proxies: int = _proxies(pl).size()
	var fp_on_cutouts: int = _cutouts(pl).size()
	# 4) old behaviour: FP on, proxies hidden, visible cutout mesh casting its
	#    original (ON) shadow while the head is cut out -> "headless" shadow.
	model.visible = true
	var cutouts_now := _cutouts(pl)
	for mi in cutouts_now:
		if mi.has_meta("fp_orig_cast_shadow"):
			mi.cast_shadow = int(mi.get_meta("fp_orig_cast_shadow")) as GeometryInstance3D.ShadowCastingSetting
	await _frames(2)
	var old_img: Image = await _grab(vp)
	# 5) same but cutout meshes not casting: reference for the old shadow.
	for mi in cutouts_now:
		mi.cast_shadow = SHADOW_OFF
	await _frames(2)
	var old_noshadow: Image = await _grab(vp)
	# 6) FP off: full-body third-person shadow reference. Render the visible body
	#    with every player mesh NOT casting (so the body silhouette is in both
	#    images and cancels out), then re-enable the meshes' original cast mode.
	pl.set_first_person(false)
	model.visible = true
	var orig_casts: Dictionary = {}
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi != null:
			orig_casts[mi] = mi.cast_shadow
			mi.cast_shadow = SHADOW_OFF
	await _frames(2)
	var full_noshadow: Image = await _grab(vp)
	for mi in orig_casts:
		if is_instance_valid(mi):
			mi.cast_shadow = orig_casts[mi]
	await _frames(2)
	var full: Image = await _grab(vp)
	visual.visible = false

	var m_on := _shadow_mask(fp_noshadow, on_img, Vector2i(24, 24))
	var m_old := _shadow_mask(old_noshadow, old_img, Vector2i(24, 24))
	var m_cutbody := _shadow_mask(fp_noshadow, old_noshadow, Vector2i(24, 24))
	var m_full := _shadow_mask(full_noshadow, full, Vector2i(24, 24))
	var m_body := _shadow_mask(base, full_noshadow, Vector2i(24, 24))
	var area_on := _mask_count(m_on, Vector2i(320, 320))
	var area_old := _mask_count(m_old, Vector2i(320, 320))
	var area_full := _mask_count(m_full, Vector2i(320, 320))
	var area_cutbody := _mask_count(m_cutbody, Vector2i(320, 320))
	var area_body := _mask_count(m_body, Vector2i(320, 320))
	# Visible bodies occlude part of their own shadow in the visible-mesh shots;
	# compare only the pixels not covered by the visible body.
	var m_on_vis := _mask_and_not(m_on, m_body)
	var m_full_vis := _mask_and_not(m_full, m_body)
	var m_old_vis := _mask_and_not(m_old, m_cutbody)
	var area_on_vis := _mask_count(m_on_vis, Vector2i(320, 320))
	var area_full_vis := _mask_count(m_full_vis, Vector2i(320, 320))
	var area_old_vis := _mask_count(m_old_vis, Vector2i(320, 320))
	var head_added := _mask_count(_mask_and_not(m_on_vis, m_old_vis), Vector2i(320, 320))
	print("[fp-shadow] render: shadow_px fp_on_proxy=%d old_headless_fp=%d third_person_full=%d (body-free: new_fp=%d old_fp=%d tp=%d); head_added_px=%d; cutout_body_px=%d tp_body_px=%d" % [area_on, area_old, area_full, area_on_vis, area_old_vis, area_full_vis, head_added, area_cutbody, area_body])
	print("[fp-shadow] render: fp_on proxies=%d cutouts=%d; after fp-off proxies=%d cutouts=%d" % [fp_on_proxies, fp_on_cutouts, _proxies(pl).size(), _cutouts(pl).size()])
	_check("render: FP proxy shadow adds the head over the old headless shadow",
		head_added > 0 and area_on_vis > area_old_vis,
		"new_fp=%d old_headless_fp=%d head_added_px=%d" % [area_on_vis, area_old_vis, head_added])
	_check("render: FP proxy shadow matches third-person full shadow outside the visible body",
		area_on_vis > 0 and abs(area_on_vis - area_full_vis) <= 12,
		"new_fp=%d third_person=%d delta=%d" % [area_on_vis, area_full_vis, area_on_vis - area_full_vis])
	var dir := _render_dir
	if dir == "":
		dir = ProjectSettings.globalize_path("user://fp_shadow_proof")
	DirAccess.make_dir_recursive_absolute(dir)
	_save_png(on_img, dir.path_join("shadow_fp_on_proxy.png"))
	_save_png(old_img, dir.path_join("shadow_fp_old_headless.png"))
	_save_png(full, dir.path_join("shadow_third_person_full.png"))
	_save_png(full_noshadow, dir.path_join("shadow_third_person_body_only.png"))
	_save_png(base, dir.path_join("shadow_baseline.png"))
	print("[fp-shadow] render: PNGs saved in %s" % dir)
	# Leave the renderer clean.
	pl.queue_free()
	vp.queue_free()
	await _frames(2)


func _grab(vp: SubViewport) -> Image:
	for i in 3:
		await process_frame
		await RenderingServer.frame_post_draw
	return vp.get_texture().get_image()


func _save_png(img: Image, path: String) -> void:
	var err := img.save_png(path)
	if err != OK:
		print("[fp-shadow] save_png failed %s: %d" % [path, err])


func _luma(c: Color) -> float:
	return c.r * 0.299 + c.g * 0.587 + c.b * 0.114


func _shadow_mask(base: Image, img: Image, threshold_px: Vector2i) -> PackedByteArray:
	# 1 where the image is darker than the no-player baseline (shadow), else 0.
	var w: int = img.get_width()
	var h: int = img.get_height()
	var out := PackedByteArray()
	out.resize(w * h)
	for y in range(threshold_px.y, h - threshold_px.y):
		for x in range(threshold_px.x, w - threshold_px.x):
			var d: float = _luma(base.get_pixel(x, y)) - _luma(img.get_pixel(x, y))
			out[y * w + x] = 1 if d > 0.045 else 0
	return out


func _mask_count(mask: PackedByteArray, size: Vector2i) -> int:
	var n: int = 0
	for i in mask.size():
		n += int(mask[i])
	return n


func _mask_and_not(a: PackedByteArray, exclude: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(mini(a.size(), exclude.size()))
	for i in out.size():
		out[i] = 1 if int(a[i]) == 1 and int(exclude[i]) == 0 else 0
	return out
