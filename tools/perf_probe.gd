extends SceneTree
##
## Browser-perf probe (headless, < 30 s).
##
## Measures the web-sensitive cosmetic bursts (Yoga puddles, John's cross
## shield, Cyt's domain, Kaho lasers, fractured-building debris and NetGame's
## remote cosmetic mirrors): node counts, distinct materials/meshes/shaders,
## resource-count deltas and per-spawn timings. Also checks the structural
## invariants the caps/pools/warm-up are supposed to keep:
##   * a small burst keeps every effect alive (low-count behaviour unchanged)
##   * an oversized burst is capped (puddles, remote fx, debris)
##   * pooled/cached resources are not re-allocated on a second burst
##   * every effect still frees itself after its lifetime
##   * warm_up() builds the shared caches before the first spawn
##
##   godot --headless --path . --script tools/perf_probe.gd [-- --out=file.json]
##
## Prints "[perfprobe] <section>: k=v ..." metric lines, "[perfprobe] ok|FAIL
## <name>" check lines (parsed by tools/run_pvp_checks.ps1) and a RESULT line.
## RenderingServer draw-call info is 0 headless; run with a window for that.
##

const PUDDLE_N := 12
const SHIELD_N := 12
const DOMAIN_N := 8
const LASER_N := 12
const BUILDING_SCENE := "res://scenes/world/buildings/building_A.tscn"

var _checks: Array = []
var _metrics: Dictionary = {}
var _scripts: Dictionary = {}
var _out_path: String = ""
var _laser_scene: PackedScene = null
var _building_scene: PackedScene = null
var _probe_origin: float = 0.0


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			_out_path = arg.trim_prefix("--out=")
	await process_frame
	var t_start := Time.get_ticks_msec()
	_scripts["yoga"] = load("res://scripts/characters/yoga_vomit.gd")
	_scripts["shield"] = load("res://scripts/characters/cross_shield.gd")
	_scripts["domain"] = load("res://scripts/characters/domain_expansion.gd")
	_scripts["kaho"] = load("res://scripts/characters/kaho_laser.gd")
	_scripts["cross"] = load("res://scripts/characters/throw_cross.gd")
	_scripts["can"] = load("res://scripts/characters/beer_can.gd")
	_scripts["car"] = load("res://scripts/vehicles/police_car.gd")
	_scripts["building"] = load("res://scripts/world/fractured_building.gd")
	_scripts["net_game"] = load("res://scripts/net/net_game.gd")
	_laser_scene = load("res://scenes/characters/kaho_laser.tscn") as PackedScene
	_building_scene = load(BUILDING_SCENE) as PackedScene

	# 1. cold first spawns, BEFORE main.tscn (and its warm-up) has been loaded.
	await _cold_tests()
	# 2. the city itself: load time, node / resource counts.
	await _main_scene_stats()
	# 3. warm-up calls (match-start hook), then the bursts.
	_warm_tests()
	await _puddle_tests()
	await _shield_tests()
	await _domain_tests()
	await _laser_tests()
	# 4. lifetime cleanup for every effect (one short timer for all of them).
	await _cleanup_tests()
	# 5. fractured-building debris: low-count + global cap.
	await _debris_tests()
	# 6. NetGame remote cosmetic mirrors (cosmetic = true): caps per kind.
	await _remote_fx_tests()
	_finish(Time.get_ticks_msec() - t_start)


# ---------------------------------------------------------------- helpers ---

func _mon() -> Dictionary:
	return {
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"resources": int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
		"mem_mb": snappedf(float(Performance.get_monitor(Performance.MEMORY_STATIC)) / 1048576.0, 0.1),
	}


func _new_container(cname: String) -> Node3D:
	var c := Node3D.new()
	c.name = cname
	root.add_child(c)
	return c


func _release(cont: Node) -> void:
	if cont != null and is_instance_valid(cont):
		cont.queue_free()
	await process_frame
	await process_frame


func _counts(n: Node) -> Dictionary:
	var out := {}
	var stack: Array = [n]
	while not stack.is_empty():
		var x: Node = stack.pop_back()
		var cls := x.get_class()
		out[cls] = int(out.get(cls, 0)) + 1
		for ch in x.get_children():
			stack.append(ch)
	return out


func _collect_mat(m: Material, ids: Dictionary) -> void:
	if m == null:
		return
	var mats: Dictionary = ids["materials"]
	var shaders: Dictionary = ids["shaders"]
	var codes: Dictionary = ids["shader_codes"]
	mats[m.get_instance_id()] = true
	if m is ShaderMaterial:
		var sh: Shader = (m as ShaderMaterial).shader
		if sh != null:
			shaders[sh.get_instance_id()] = true
			# A new Shader object with the same code still shares the cached
			# GPU program; track the source text too so a recompiled variant is
			# distinguishable from a stale one.
			codes[sh.code] = true


## Distinct resources referenced by the MeshInstance3D nodes under `cont`.
## NB: Performance.OBJECT_RESOURCE_COUNT does not track materials/shaders in
## headless (verified: stays flat while they are created), so reuse is measured
## by instance ids across waves instead (see `_new_res`).
func _res_ids(cont: Node) -> Dictionary:
	var ids := {"materials": {}, "meshes": {}, "shaders": {}, "shader_codes": {}}
	var stack: Array = [cont]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			_collect_mat(mi.material_override, ids)
			for i in mi.get_surface_override_material_count():
				_collect_mat(mi.get_surface_override_material(i), ids)
			if mi.mesh != null:
				var meshes: Dictionary = ids["meshes"]
				meshes[mi.mesh.get_instance_id()] = true
				for s in mi.mesh.get_surface_count():
					_collect_mat(mi.mesh.surface_get_material(s), ids)
		for ch in n.get_children():
			stack.append(ch)
	return ids


func _fx_stats(cont: Node) -> Dictionary:
	var ids := _res_ids(cont)
	var nodes := 0
	var mesh_instances := 0
	var stack: Array = [cont]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		nodes += 1
		if n is MeshInstance3D:
			mesh_instances += 1
		for ch in n.get_children():
			stack.append(ch)
	return {
		"nodes": nodes,
		"mesh_instances": mesh_instances,
		"materials": (ids["materials"] as Dictionary).size(),
		"meshes": (ids["meshes"] as Dictionary).size(),
		"shaders": (ids["shaders"] as Dictionary).size(),
	}


## Resource ids seen by any earlier cold spawn / wave. A wave that reports
## new_materials == 0 (etc.) reused every resource it references.
var _seen_res := {"materials": {}, "meshes": {}, "shaders": {}, "shader_codes": {}}


## Counts resources under `cont` never seen before and records them as seen.
func _new_res(cont: Node) -> Dictionary:
	var ids := _res_ids(cont)
	var out := {"new_materials": 0, "new_meshes": 0, "new_shaders": 0, "new_shader_codes": 0}
	for k in ["materials", "meshes", "shaders"]:
		var seen: Dictionary = _seen_res[k]
		var n := 0
		for id in ids[k]:
			if not seen.has(id):
				n += 1
			seen[id] = true
		out["new_" + k] = n
	var codes: Dictionary = ids["shader_codes"]
	var seen_codes: Dictionary = _seen_res["shader_codes"]
	for c in codes:
		if not seen_codes.has(c):
			out["new_shader_codes"] += 1
		seen_codes[c] = true
	return out


## Roots under `cont` whose script is exactly `scr` (the spawned effect roots).
func _count_by_script(cont: Node, scr: Script) -> int:
	var n := 0
	var stack: Array = [];
	for ch in cont.get_children():
		stack.append(ch)
	while not stack.is_empty():
		var x: Node = stack.pop_back()
		if x.get_script() == scr:
			n += 1
		for ch in x.get_children():
			stack.append(ch)
	return n


func _timing(times: Array, extra: Dictionary = {}) -> Dictionary:
	var total := 0.0
	for t in times:
		total += float(t)
	var first := float(times[0]) if times.size() > 0 else 0.0
	var rest := 0.0
	if times.size() > 1:
		rest = (total - first) / float(times.size() - 1)
	var out := {
		"n": times.size(),
		"total_ms": snappedf(total, 0.001),
		"first_ms": snappedf(first, 0.001),
		"rest_avg_ms": snappedf(rest, 0.001),
	}
	for k in extra:
		out[k] = extra[k]
	return out


func _line(section: String, data: Dictionary) -> void:
	_metrics[section] = data
	var parts: PackedStringArray = []
	for k in data:
		parts.append("%s=%s" % [str(k), _fmt(data[k])])
	print("[perfprobe] %s: %s" % [section, " ".join(parts)])


func _fmt(v: Variant) -> String:
	if v is float:
		return "%.3f" % float(v)
	if v is Array:
		var sp: PackedStringArray = []
		for x in v:
			sp.append(str(x))
		return "[" + ",".join(sp) + "]"
	return str(v)


func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks.append({"n": name, "ok": ok, "d": detail})
	print("[perfprobe] %s %s" % ["ok" if ok else "FAIL", name])
	if not ok and detail != "":
		print("[perfprobe]   detail: %s" % detail)


func _script_has(scr: Script, fname: String) -> bool:
	if scr == null:
		return false
	if scr.has_method(fname):
		return true
	# `Script.has_method` only resolves static functions; instance methods are
	# listed by get_script_method_list().
	for m in scr.get_script_method_list():
		if str(m.get("name", "")) == fname:
			return true
	return false


func _new_building(pos: Vector3, lifetime: float, fade: float, layers: int) -> Node3D:
	var scr: Script = _scripts["building"]
	var b: Node3D = _building_scene.instantiate() as Node3D
	b.set("debris_lifetime", lifetime)
	b.set("debris_fade", fade)
	b.set("collapse_layers", layers)
	b.position = pos
	return b


# ------------------------------------------------------------ cold spawns ---

## Stats row shared by cold spawns and waves: live distinct resources + how
## many of their ids were never seen in an earlier cold spawn / wave.
func _stats_extra(st: Dictionary, nr: Dictionary) -> Dictionary:
	var out := {
		"nodes": st["nodes"], "mesh_instances": st["mesh_instances"],
		"materials": st["materials"], "meshes": st["meshes"], "shaders": st["shaders"],
	}
	out.merge(nr)
	return out


func _cold_tests() -> void:
	# Yoga puddle: the first puddle in a fresh process.
	var yoga: Script = _scripts["yoga"]
	var cont := _new_container("PerfColdPuddle")
	var t0 := Time.get_ticks_usec()
	var p: Node3D = yoga.new()
	p.set("cosmetic", true)
	p.set("lifetime", 60.0)
	p.position = Vector3(700.0, 0.02, 700.0)
	cont.add_child(p)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	_line("cold_puddle", _timing([ms], _stats_extra(_fx_stats(cont), _new_res(cont))))
	await _release(cont)

	# Cross shield: the first shield in a fresh process.
	var shield: Script = _scripts["shield"]
	cont = _new_container("PerfColdShield")
	var holder := Node3D.new()
	cont.add_child(holder)
	t0 = Time.get_ticks_usec()
	var s: Node3D = shield.new()
	s.set("cosmetic", true)
	s.set("holder", holder)
	s.set("duration", 60.0)
	cont.add_child(s)
	ms = float(Time.get_ticks_usec() - t0) / 1000.0
	_line("cold_shield", _timing([ms], _stats_extra(_fx_stats(cont), _new_res(cont))))
	await _release(cont)

	# Domain expansion: the first dome in a fresh process.
	var domain: Script = _scripts["domain"]
	cont = _new_container("PerfColdDomain")
	t0 = Time.get_ticks_usec()
	var d: Node3D = domain.new()
	d.set("duration", 60.0)
	cont.add_child(d)
	ms = float(Time.get_ticks_usec() - t0) / 1000.0
	var tris := _domain_tris(d)
	var row_d: Dictionary = _timing([ms], _stats_extra(_fx_stats(cont), _new_res(cont)))
	row_d["dome_tris"] = tris[0]
	row_d["rim_tris"] = tris[1]
	_line("cold_domain", row_d)
	await _release(cont)

	# Kaho laser: the first laser in a fresh process.
	var kaho: Script = _scripts["kaho"]
	cont = _new_container("PerfColdLaser")
	t0 = Time.get_ticks_usec()
	var l: Node3D = _laser_scene.instantiate() as Node3D
	l.set("cosmetic", true)
	l.position = Vector3(700.0, 1.0, 700.0)
	cont.add_child(l)
	l.call("launch", Vector3.FORWARD)
	ms = float(Time.get_ticks_usec() - t0) / 1000.0
	var row_l: Dictionary = _timing([ms], _stats_extra(_fx_stats(cont), _new_res(cont)))
	row_l["capable_warm_up"] = _script_has(kaho, "warm_up")
	_line("cold_laser", row_l)
	await _release(cont)

	# Fractured building: the first break in a fresh process.
	var bscr: Script = _scripts["building"]
	cont = _new_container("PerfColdBuilding")
	var b := _new_building(Vector3(700.0, 0.0, 700.0), 30.0, 0.2, 0)
	cont.add_child(b)
	await process_frame
	var shards := int(b.call("shards_total"))
	var m0 := _mon()
	t0 = Time.get_ticks_usec()
	var broke := int(b.call("apply_damage", Vector3(700.0, 0.5, 700.0), 1000.0))
	ms = float(Time.get_ticks_usec() - t0) / 1000.0
	await process_frame
	var m1 := _mon()
	var debris_alive := get_nodes_in_group("debris").size()
	_line("cold_debris", _timing([ms], {
		"shards": shards, "broke": broke, "debris_alive": debris_alive,
		"nodes_delta": m1["nodes"] - m0["nodes"],
		"capable_max_debris": _script_has(bscr, "max_debris"),
	}))
	await _release(cont)


func _domain_tris(d: Node3D) -> Array:
	var dome_tris := -1
	var rim_tris := -1
	for ch in d.get_children():
		if ch is MeshInstance3D:
			var mi := ch as MeshInstance3D
			if mi.mesh != null:
				var n := mi.mesh.get_faces().size() / 3
				if mi.name == "Dome":
					dome_tris = n
				elif mi.name == "Rim":
					rim_tris = n
	return [dome_tris, rim_tris]


# -------------------------------------------------------------- city load ---

func _main_scene_stats() -> void:
	var t0 := Time.get_ticks_usec()
	var ps := load("res://scenes/main.tscn") as PackedScene
	var main := ps.instantiate()
	root.add_child(main)
	current_scene = main
	await process_frame
	await physics_frame
	var load_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var counts := _counts(main)
	var st := _fx_stats(main)
	var mon := _mon()
	var destructibles := get_nodes_in_group("destructible")
	var city_shards := 0
	for n in destructibles:
		if n.has_method("shards_total"):
			city_shards += int(n.call("shards_total"))
	var draws := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
	var prims := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
	var video := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED))
	_line("main_scene", {
		"load_ms": snappedf(load_ms, 0.1),
		"nodes_total": mon["nodes"], "objects": mon["objects"], "resources": mon["resources"], "mem_mb": mon["mem_mb"],
		"mesh_instances": int(counts.get("MeshInstance3D", 0)),
		"static_bodies": int(counts.get("StaticBody3D", 0)),
		"collision_shapes": int(counts.get("CollisionShape3D", 0)),
		"rigid_bodies": int(counts.get("RigidBody3D", 0)),
		"canvas_layers": int(counts.get("CanvasLayer", 0)),
		"back_buffer_copy": int(counts.get("BackBufferCopy", 0)),
		"audio_players": int(counts.get("AudioStreamPlayer", 0)) + int(counts.get("AudioStreamPlayer3D", 0)),
		"destructible_nodes": int(counts.get("Node3D", 0)),
		"destructibles": destructibles.size(),
		"city_shards": city_shards,
		"playable": get_nodes_in_group("playable").size(),
		"materials": st["materials"], "meshes": st["meshes"], "shaders": st["shaders"],
		"draw_calls": draws, "primitives": prims, "video_mem_kb": video,
	})
	_check("camera_and_player", int(counts.get("Camera3D", 0)) >= 1 and get_nodes_in_group("playable").size() == 1)
	_check("city_destructibles", destructibles.size() > 0 and city_shards > 0,
		"destructibles=%d shards=%d" % [destructibles.size(), city_shards])
	current_scene = null
	await _release(main)


# ------------------------------------------------------------- warm-up -----

func _warm_tests() -> void:
	var out := {}
	for key in ["yoga", "shield", "domain"]:
		var scr: Script = _scripts[key]
		if _script_has(scr, "warm_up"):
			var t0 := Time.get_ticks_usec()
			if key == "domain":
				scr.call("warm_up", 8.0)
			else:
				scr.call("warm_up")
			out[key] = snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.001)
		else:
			out[key] = -1.0
	# kaho_laser.gd is not owned by this pass; it exposes its two caches and the
	# game warms them at load (see NetGame.warm_up_cosmetics).
	var kaho: Script = _scripts["kaho"]
	var t1 := Time.get_ticks_usec()
	if _script_has(kaho, "_cached_materials"):
		kaho.call("_cached_materials")
	if _script_has(kaho, "_cached_meshes"):
		kaho.call("_cached_meshes", 3.2, 0.09)
	out["kaho"] = snappedf(float(Time.get_ticks_usec() - t1) / 1000.0, 0.001)
	var ng: Script = _scripts["net_game"]
	out["net_game_warm_up_cosmetics"] = _script_has(ng, "warm_up_cosmetics")
	_line("warm_up_ms", out)
	_check("yoga_warm_up", _script_has(_scripts["yoga"], "warm_up"))
	_check("shield_warm_up", _script_has(_scripts["shield"], "warm_up"))
	_check("domain_warm_up", _script_has(_scripts["domain"], "warm_up"))
	_check("net_game_warm_up", _script_has(ng, "warm_up_cosmetics"))


# --------------------------------------------------------------- puddles ---

func _puddle_burst(yoga: Script, cont: Node3D, count: int, lifetime: float) -> Dictionary:
	var times: Array = []
	for i in count:
		var p: Node3D = yoga.new()
		p.set("cosmetic", true)
		p.set("lifetime", lifetime)
		p.set("radius", 1.0)
		p.position = Vector3(700.0 + float(i) * 3.0, 0.02, 700.0)
		var t0 := Time.get_ticks_usec()
		cont.add_child(p)
		times.append(float(Time.get_ticks_usec() - t0) / 1000.0)
	return _timing(times)


func _puddle_tests() -> void:
	var yoga: Script = _scripts["yoga"]
	var cap := 0
	if _script_has(yoga, "max_live"):
		cap = int(yoga.call("max_live"))

	var cont := _new_container("PerfPuddlesA")
	var a := _puddle_burst(yoga, cont, PUDDLE_N, 60.0)
	await process_frame
	var alive_a := get_nodes_in_group("yoga_vomit").size()
	var st_a := _fx_stats(cont)
	var nr_a := _new_res(cont)
	var row_a := {
		"n": PUDDLE_N, "spawn_total_ms": a["total_ms"], "first_ms": a["first_ms"], "rest_avg_ms": a["rest_avg_ms"],
	}
	row_a.merge(_stats_extra(st_a, nr_a))
	row_a["alive"] = alive_a
	row_a["cap"] = cap
	_line("puddles_wave_a", row_a)
	_check("puddles_low_count_alive", alive_a == PUDDLE_N, "alive %d of %d (cap %d)" % [alive_a, PUDDLE_N, cap])
	await _release(cont)
	var alive_after := get_nodes_in_group("yoga_vomit").size()
	_check("puddles_release_clean", alive_after == 0, "alive %d after container free" % alive_after)

	# Second burst: pooled materials must not be allocated again.
	var cont_b := _new_container("PerfPuddlesB")
	var b := _puddle_burst(yoga, cont_b, PUDDLE_N, 60.0)
	await process_frame
	var st_b := _fx_stats(cont_b)
	var nr_b := _new_res(cont_b)
	var row_b := {"n": PUDDLE_N, "spawn_total_ms": b["total_ms"], "first_ms": b["first_ms"], "rest_avg_ms": b["rest_avg_ms"]}
	row_b.merge(_stats_extra(st_b, nr_b))
	_line("puddles_wave_b", row_b)
	_check("puddles_reuse_no_new_resources",
		nr_b["new_materials"] == 0 and nr_b["new_shaders"] == 0 and nr_b["new_shader_codes"] == 0,
		"new materials=%d meshes=%d shaders=%d codes=%d" % [nr_b["new_materials"], nr_b["new_meshes"], nr_b["new_shaders"], nr_b["new_shader_codes"]])
	await _release(cont_b)

	# Over the cap: the oldest puddles are retired (the newest `cap` stay).
	if cap > 0:
		var cont_c := _new_container("PerfPuddlesC")
		var n_c := cap + 12
		var c := _puddle_burst(yoga, cont_c, n_c, 60.0)
		await process_frame
		await process_frame
		var alive_c := get_nodes_in_group("yoga_vomit").size()
		_line("puddles_wave_c", {"requested": n_c, "cap": cap, "alive": alive_c, "spawn_total_ms": c["total_ms"]})
		_check("puddles_capped", alive_c == cap, "alive %d, cap %d, requested %d" % [alive_c, cap, n_c])
		await _release(cont_c)
	else:
		_check("puddles_capped", false, "yoga_vomit has no max_live() cap")

	# Local (gameplay) puddles must NOT be retired by the remote-mirror cap:
	# offline they carry the stun zone, so MORE than the remote cap stays live.
	var cont_l := _new_container("PerfPuddlesLocal")
	var cap_l := 0
	if _script_has(yoga, "max_local"):
		cap_l = int(yoga.call("max_local"))
	var n_l := 30
	var total_l := 0.0
	for i in n_l:
		var lp: Node3D = yoga.new()
		lp.set("cosmetic", false)
		lp.set("break_damage", 0.0)
		lp.set("stun_time", 0.0)
		lp.set("lifetime", 60.0)
		lp.position = Vector3(760.0 + float(i) * 3.0, 0.02, 700.0)
		var tl0 := Time.get_ticks_usec()
		cont_l.add_child(lp)
		total_l += float(Time.get_ticks_usec() - tl0) / 1000.0
	await process_frame
	await process_frame
	var alive_l := get_nodes_in_group("yoga_vomit").size()
	var expect_l := n_l if cap_l <= 0 else mini(n_l, cap_l)
	_line("puddles_local", {"n": n_l, "alive": alive_l, "remote_cap": cap, "local_cap": cap_l,
		"spawn_total_ms": snappedf(total_l, 0.001)})
	_check("puddles_local_not_retired_by_remote_cap", alive_l == expect_l and cap_l > cap,
		"alive %d, expect %d (remote cap %d, local cap %d)" % [alive_l, expect_l, cap, cap_l])
	await _release(cont_l)
	var alive_l_after := get_nodes_in_group("yoga_vomit").size()
	_check("puddles_local_release_clean", alive_l_after == 0, "alive %d after container free" % alive_l_after)


# --------------------------------------------------------------- shields ---

func _shield_burst(scr: Script, cont: Node3D, holder: Node3D, count: int, duration: float) -> Dictionary:
	var times: Array = []
	for i in count:
		var s: Node3D = scr.new()
		s.set("cosmetic", true)
		s.set("holder", holder)
		s.set("duration", duration)
		s.position = Vector3(800.0 + float(i) * 2.0, 0.0, 800.0)
		var t0 := Time.get_ticks_usec()
		cont.add_child(s)
		times.append(float(Time.get_ticks_usec() - t0) / 1000.0)
	return _timing(times)


func _shield_tests() -> void:
	var scr: Script = _scripts["shield"]
	var cont := _new_container("PerfShieldsA")
	var holder := Node3D.new()
	holder.name = "Holder"
	cont.add_child(holder)
	var a := _shield_burst(scr, cont, holder, SHIELD_N, 60.0)
	await physics_frame
	var alive_a := _count_by_script(cont, scr)
	var st_a := _fx_stats(cont)
	var nr_a := _new_res(cont)
	var row_a := {
		"n": SHIELD_N, "spawn_total_ms": a["total_ms"], "first_ms": a["first_ms"], "rest_avg_ms": a["rest_avg_ms"],
	}
	row_a.merge(_stats_extra(st_a, nr_a))
	row_a["alive"] = alive_a
	_line("shields_wave_a", row_a)
	_check("shields_low_count_alive", alive_a == SHIELD_N, "alive %d of %d" % [alive_a, SHIELD_N])
	_check("shields_shared_resources", st_a["materials"] == 1 and st_a["meshes"] == 2,
		"materials=%d meshes=%d" % [st_a["materials"], st_a["meshes"]])
	await _release(cont)
	var cont_b := _new_container("PerfShieldsB")
	holder = Node3D.new()
	cont_b.add_child(holder)
	var b := _shield_burst(scr, cont_b, holder, SHIELD_N, 60.0)
	await physics_frame
	var st_b := _fx_stats(cont_b)
	var nr_b := _new_res(cont_b)
	var row_b := {"n": SHIELD_N, "spawn_total_ms": b["total_ms"], "first_ms": b["first_ms"], "rest_avg_ms": b["rest_avg_ms"]}
	row_b.merge(_stats_extra(st_b, nr_b))
	_line("shields_wave_b", row_b)
	_check("shields_reuse_no_new_resources", nr_b["new_materials"] == 0 and nr_b["new_meshes"] == 0,
		"new materials=%d meshes=%d" % [nr_b["new_materials"], nr_b["new_meshes"]])
	await _release(cont_b)


# ---------------------------------------------------------------- domain ---

func _domain_burst(scr: Script, cont: Node3D, count: int, duration: float, radius: float) -> Dictionary:
	var times: Array = []
	for i in count:
		var d: Node3D = scr.new()
		d.set("duration", duration)
		d.set("radius", radius)
		d.position = Vector3(900.0 + float(i) * 30.0, 0.0, 900.0)
		var t0 := Time.get_ticks_usec()
		cont.add_child(d)
		times.append(float(Time.get_ticks_usec() - t0) / 1000.0)
	return _timing(times)


func _domain_tests() -> void:
	var scr: Script = _scripts["domain"]
	var cont := _new_container("PerfDomainsA")
	var a := _domain_burst(scr, cont, DOMAIN_N, 60.0, 8.0)
	await process_frame
	var alive_a := _count_by_script(cont, scr)
	var st_a := _fx_stats(cont)
	var first_d: Node3D = null
	for ch in cont.get_children():
		if ch.get_script() == scr:
			first_d = ch as Node3D
			break
	var tris := _domain_tris(first_d) if first_d != null else [-1, -1]
	var nr_a := _new_res(cont)
	var row_a := {
		"n": DOMAIN_N, "spawn_total_ms": a["total_ms"], "first_ms": a["first_ms"], "rest_avg_ms": a["rest_avg_ms"],
	}
	row_a.merge(_stats_extra(st_a, nr_a))
	row_a["alive"] = alive_a
	row_a["group"] = get_nodes_in_group("domain_zone").size()
	row_a["dome_tris"] = tris[0]
	row_a["rim_tris"] = tris[1]
	_line("domains_wave_a", row_a)
	_check("domains_low_count_alive", alive_a == DOMAIN_N, "alive %d of %d" % [alive_a, DOMAIN_N])
	_check("domains_meshes_cached", st_a["meshes"] == 2, "meshes=%d" % st_a["meshes"])
	await _release(cont)
	_check("domains_release_clean", get_nodes_in_group("domain_zone").size() == 0,
		"domain_zone=%d" % get_nodes_in_group("domain_zone").size())

	var cont_b := _new_container("PerfDomainsB")
	var b := _domain_burst(scr, cont_b, DOMAIN_N, 60.0, 8.0)
	await physics_frame
	var st_b := _fx_stats(cont_b)
	var nr_b := _new_res(cont_b)
	var row_b := {"n": DOMAIN_N, "spawn_total_ms": b["total_ms"], "first_ms": b["first_ms"], "rest_avg_ms": b["rest_avg_ms"]}
	row_b.merge(_stats_extra(st_b, nr_b))
	_line("domains_wave_b", row_b)
	_check("domains_reuse_no_new_resources",
		nr_b["new_materials"] == 0 and nr_b["new_meshes"] == 0 and nr_b["new_shader_codes"] == 0,
		"new materials=%d meshes=%d codes=%d" % [nr_b["new_materials"], nr_b["new_meshes"], nr_b["new_shader_codes"]])
	await _release(cont_b)


# ---------------------------------------------------------------- lasers ---

func _laser_burst(cont: Node3D, count: int, lifetime: float) -> Dictionary:
	var times: Array = []
	for i in count:
		var l: Node3D = _laser_scene.instantiate() as Node3D
		l.set("cosmetic", true)
		l.set("lifetime", lifetime)
		l.position = Vector3(1000.0 + float(i) * 3.0, 1.0, 1000.0)
		var t0 := Time.get_ticks_usec()
		cont.add_child(l)
		l.call("launch", Vector3.FORWARD)
		times.append(float(Time.get_ticks_usec() - t0) / 1000.0)
	return _timing(times)


func _laser_tests() -> void:
	var scr: Script = _scripts["kaho"]
	var cont := _new_container("PerfLasersA")
	var a := _laser_burst(cont, LASER_N, 60.0)
	await physics_frame
	var alive_a := _count_by_script(cont, scr)
	var st_a := _fx_stats(cont)
	var nr_a := _new_res(cont)
	var row_a := {
		"n": LASER_N, "spawn_total_ms": a["total_ms"], "first_ms": a["first_ms"], "rest_avg_ms": a["rest_avg_ms"],
	}
	row_a.merge(_stats_extra(st_a, nr_a))
	row_a["alive"] = alive_a
	_line("lasers_wave_a", row_a)
	_check("lasers_low_count_alive", alive_a == LASER_N, "alive %d of %d" % [alive_a, LASER_N])
	await _release(cont)
	var cont_b := _new_container("PerfLasersB")
	var b := _laser_burst(cont_b, LASER_N, 60.0)
	await physics_frame
	var st_b := _fx_stats(cont_b)
	var nr_b := _new_res(cont_b)
	var row_b := {"n": LASER_N, "spawn_total_ms": b["total_ms"], "first_ms": b["first_ms"], "rest_avg_ms": b["rest_avg_ms"]}
	row_b.merge(_stats_extra(st_b, nr_b))
	_line("lasers_wave_b", row_b)
	_check("lasers_reuse_no_new_resources", nr_b["new_materials"] == 0 and nr_b["new_meshes"] == 0,
		"new materials=%d meshes=%d" % [nr_b["new_materials"], nr_b["new_meshes"]])
	await _release(cont_b)


# --------------------------------------------------------------- cleanup ---

func _cleanup_tests() -> void:
	# Every effect with a short lifetime must free itself with no player input.
	var yoga: Script = _scripts["yoga"]
	var shield: Script = _scripts["shield"]
	var domain: Script = _scripts["domain"]
	var kaho: Script = _scripts["kaho"]
	var cont := _new_container("PerfCleanup")
	var holder := Node3D.new()
	holder.name = "Holder"
	cont.add_child(holder)

	var p: Node3D = yoga.new()
	p.set("cosmetic", true)
	p.set("lifetime", 0.3)
	p.position = Vector3(1100.0, 0.02, 1100.0)
	cont.add_child(p)

	var s: Node3D = shield.new()
	s.set("cosmetic", true)
	s.set("holder", holder)
	s.set("duration", 0.2)
	s.position = Vector3(1100.0, 0.0, 1100.0)
	cont.add_child(s)

	var d: Node3D = domain.new()
	d.set("duration", 0.2)
	d.position = Vector3(1100.0, 0.0, 1100.0)
	cont.add_child(d)

	var l: Node3D = _laser_scene.instantiate() as Node3D
	l.set("cosmetic", true)
	l.set("lifetime", 0.2)
	l.position = Vector3(1100.0, 1.0, 1100.0)
	cont.add_child(l)
	l.call("launch", Vector3.FORWARD)

	var b := _new_building(Vector3(1100.0, 0.0, 1100.0), 0.15, 0.05, 0)
	b.name = "CleanupBuilding"
	cont.add_child(b)
	await process_frame
	b.call("apply_damage", Vector3(1100.0, 0.5, 1100.0), 1000.0)
	await process_frame
	var debris_before := get_nodes_in_group("debris").size()
	_line("cleanup_before_wait", {
		"puddles": get_nodes_in_group("yoga_vomit").size(),
		"shields": _count_by_script(cont, shield),
		"domain_zone": get_nodes_in_group("domain_zone").size(),
		"lasers": _count_by_script(cont, kaho),
		"debris": debris_before,
	})
	await create_timer(0.8).timeout
	await process_frame
	var after := {
		"puddles": get_nodes_in_group("yoga_vomit").size(),
		"shields": _count_by_script(cont, shield),
		"domain_zone": get_nodes_in_group("domain_zone").size(),
		"lasers": _count_by_script(cont, kaho),
		"debris": get_nodes_in_group("debris").size(),
	}
	_line("cleanup_after_wait", after)
	_check("cleanup_puddle_lifetime", after["puddles"] == 0, "yoga_vomit=%d" % after["puddles"])
	_check("cleanup_shield_lifetime", after["shields"] == 0, "shields=%d" % after["shields"])
	_check("cleanup_domain_lifetime", after["domain_zone"] == 0, "domain_zone=%d" % after["domain_zone"])
	_check("cleanup_laser_lifetime", after["lasers"] == 0, "lasers=%d" % after["lasers"])
	_check("cleanup_debris_lifetime", after["debris"] == 0, "debris=%d (spawned %d)" % [after["debris"], debris_before])
	await _release(cont)


# ---------------------------------------------------------------- debris ---

func _debris_tests() -> void:
	var bscr: Script = _scripts["building"]
	var cap := 0
	if _script_has(bscr, "max_debris"):
		cap = int(bscr.call("max_debris"))

	# Low count: one building broken completely → every shard becomes debris.
	var cont := _new_container("PerfDebrisLow")
	var b := _new_building(Vector3(1200.0, 0.0, 1200.0), 30.0, 0.2, 0)
	cont.add_child(b)
	await process_frame
	var shards := int(b.call("shards_total"))
	var m0 := _mon()
	var t0 := Time.get_ticks_usec()
	var broke := int(b.call("apply_damage", Vector3(1200.0, 0.5, 1200.0), 1000.0))
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	await process_frame
	var m1 := _mon()
	var alive_low := get_nodes_in_group("debris").size()
	_line("debris_low", {
		"shards": shards, "broke": broke, "debris_alive": alive_low,
		"break_ms": snappedf(ms, 0.001), "res_new": m1["resources"] - m0["resources"],
		"nodes_delta": m1["nodes"] - m0["nodes"], "cap": cap,
	})
	_check("debris_low_count_all", alive_low == broke and broke == shards,
		"alive %d, broke %d, shards %d" % [alive_low, broke, shards])
	await _release(cont)
	_check("debris_release_clean", get_nodes_in_group("debris").size() == 0,
		"debris=%d after container free" % get_nodes_in_group("debris").size())

	# Over the cap: break enough buildings that the global cap must evict.
	if cap > 0 and shards > 0:
		var n_b := clampi(ceili(float(cap + 8) / float(shards)), 1, 16)
		var total := n_b * shards
		var cont_c := _new_container("PerfDebrisCap")
		var buildings: Array = []
		for i in n_b:
			var bb := _new_building(Vector3(1300.0 + float(i) * 40.0, 0.0, 1300.0), 30.0, 0.2, 0)
			cont_c.add_child(bb)
			buildings.append(bb)
		await process_frame
		m0 = _mon()
		t0 = Time.get_ticks_usec()
		for bb in buildings:
			var bp: Vector3 = (bb as Node3D).global_position
			(bb as Node3D).call("apply_damage", bp + Vector3(0.0, 0.5, 0.0), 1000.0)
		ms = float(Time.get_ticks_usec() - t0) / 1000.0
		await process_frame
		await process_frame
		m1 = _mon()
		var alive_cap := get_nodes_in_group("debris").size()
		var live := -1
		if _script_has(bscr, "live_debris_count"):
			live = int(bscr.call("live_debris_count"))
		_line("debris_cap", {
			"buildings": n_b, "shards_each": shards, "requested": total, "cap": cap,
			"alive": alive_cap, "live": live, "break_ms": snappedf(ms, 0.001),
			"res_new": m1["resources"] - m0["resources"],
		})
		_check("debris_capped", alive_cap == cap and live == cap,
			"alive %d, live %d, cap %d, requested %d" % [alive_cap, live, cap, total])
		await _release(cont_c)
		_check("debris_cap_release_clean", get_nodes_in_group("debris").size() == 0,
			"debris=%d after container free" % get_nodes_in_group("debris").size())
	else:
		_check("debris_capped", false, "fractured_building has no max_debris()/live_debris_count() cap")


# ------------------------------------------------------------ remote fx -----

func _fx_args(kind: String, i: int) -> Dictionary:
	var p := Vector3(1500.0 + float(i) * 3.0, 0.5, 1500.0)
	match kind:
		"puddle":
			return {"p": p, "r": 1.0}
		"cross", "laser", "car":
			return {"p": p, "d": Vector3.FORWARD}
		"can":
			return {"p": p, "d": Vector3.FORWARD, "s": 1.0}
		"shield":
			return {"t": 5.0, "r": 1.15, "n": 5}
		"domain":
			return {"p": p, "r": 8.0, "t": 8.0}
	return {}


func _remote_fx_tests() -> void:
	var ngscr: Script = _scripts["net_game"]
	var cont := _new_container("PerfRemoteFx")
	var ng: Node = ngscr.new()
	ng.name = "ProbeNetGame"
	cont.add_child(ng)
	await process_frame
	# Dummy remote avatars: the shield mirror needs an avatar for the sender.
	var avatars := {}
	for pid in range(1, 13):
		var a := Node3D.new()
		a.name = "Avatar_%d" % pid
		cont.add_child(a)
		avatars[pid] = a
	ng.set("_avatars", avatars)

	var script_of := {
		"puddle": _scripts["yoga"], "laser": _scripts["kaho"], "cross": _scripts["cross"],
		"can": _scripts["can"], "car": _scripts["car"], "shield": _scripts["shield"],
	}
	var bursts := {"puddle": 16, "laser": 16, "cross": 14, "can": 14, "car": 10}
	var has_cap_api := ng.has_method("fx_cap")
	for kind in bursts:
		var n := int(bursts[kind])
		var cap := int(ng.call("fx_cap", kind)) if has_cap_api else -1
		var t0 := Time.get_ticks_usec()
		for i in n:
			ng.call("_apply_fx", 1, kind, _fx_args(kind, i))
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		await process_frame
		var alive := _count_by_script(cont, script_of[kind])
		_line("remote_" + kind, {"sent": n, "alive": alive, "cap": cap, "apply_ms": snappedf(ms, 0.001)})
		_check("remote_%s_capped" % kind, has_cap_api and cap > 0 and alive <= cap and alive >= 1,
			"alive %d, cap %d, sent %d" % [alive, cap, n])

	# Shield mirror: the same sender replacing its own shield must not stack.
	var before_sh := _count_by_script(cont, _scripts["shield"])
	for i in 20:
		ng.call("_apply_fx", 7, "shield", _fx_args("shield", i))
	await process_frame
	var after_same := _count_by_script(cont, _scripts["shield"])
	_line("remote_shield_same_sender", {"before": before_sh, "after_20_more": after_same})
	_check("remote_shield_no_stack_same_sender", after_same <= before_sh + 1 and after_same >= 1,
		"before %d, after %d" % [before_sh, after_same])

	# Shield mirror: different senders are bounded by the kind cap.
	for pid in range(1, 13):
		ng.call("_apply_fx", pid, "shield", _fx_args("shield", pid))
	await process_frame
	var shields := _count_by_script(cont, _scripts["shield"])
	var sh_cap := int(ng.call("fx_cap", "shield")) if has_cap_api else -1
	_line("remote_shield_multi", {"senders": 12, "alive": shields, "cap": sh_cap})
	_check("remote_shield_capped", has_cap_api and sh_cap > 0 and shields <= sh_cap,
		"alive %d, cap %d" % [shields, sh_cap])

	# Domain mirror: the group guard keeps at most one dome.
	for i in 5:
		ng.call("_apply_fx", 1, "domain", _fx_args("domain", i))
	await process_frame
	var domes := get_nodes_in_group("domain_zone").size()
	_line("remote_domain", {"sent": 5, "domain_zone": domes})
	_check("remote_domain_single", domes == 1, "domain_zone=%d" % domes)

	# Dropping the net parent frees every cosmetic mirror node.
	await _release(cont)
	var left_p := get_nodes_in_group("yoga_vomit").size()
	var left_d := get_nodes_in_group("domain_zone").size()
	_line("remote_release", {"yoga_vomit": left_p, "domain_zone": left_d})
	_check("remote_release_clean", left_p == 0 and left_d == 0,
		"yoga_vomit=%d domain_zone=%d" % [left_p, left_d])


# ----------------------------------------------------------------- finish ---

func _finish(elapsed_ms: int) -> void:
	var ok := 0
	var fail := 0
	for c in _checks:
		if bool(c["ok"]):
			ok += 1
		else:
			fail += 1
	print("[perfprobe] RESULT: %d ok, %d fail, %d ms" % [ok, fail, elapsed_ms])
	if _out_path != "":
		var f := FileAccess.open(_out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify({"checks": _checks, "metrics": _metrics, "ok": ok, "fail": fail, "ms": elapsed_ms}, "  "))
			f.close()
	quit(0 if fail == 0 else 1)
