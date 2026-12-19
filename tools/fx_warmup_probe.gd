extends SceneTree
##
## task-19 probe: central ability-FX first-draw warm-up (scripts/characters/fx_warmup.gd).
##
## Headless (structural, uses the real main scene so NetGame wiring is covered):
##   godot --headless --path . --script tools/fx_warmup_probe.gd
##   - warm-up ran from NetGame._ready, built the preview and tore it down in
##     the same frame (no preview nodes left in the main scene), all caches are
##     filled, the preview covered every FX (12 items, shaders/meshes/label),
##     the first real puddle uses the pooled material + the warm shader.
## Windowed (rendering, uses a minimal host):
##   godot --path . --script tools/fx_warmup_probe.gd
##   - same run, plus: the off-screen preview was really drawn (drawn_pixels>0,
##     overlays visible with full intensity, 3 rendered frames).
## Windowed cold baseline (no warm-up; builds & draws the same preview cold):
##   godot --path . --script tools/fx_warmup_probe.gd -- --cold
##   - prints the cold first-draw cost (cache + build + first rendered frames)
##     for comparison with the warm run's total_ms.
##
## NOTE: FX scripts are loaded at runtime (not preloaded) because they reference
## the Sfx autoload, which only exists once the SceneTree is up.
##

var _fx: GDScript
var _yoga: GDScript
var _cola: GDScript
var _shield: GDScript
var _domain: GDScript
var _cup: GDScript
var _kaho: GDScript

var _pass: int = 0
var _fail: int = 0
var _ok: bool = true


func _initialize() -> void:
	_main.call_deferred()


func _check(cond: bool, label: String) -> void:
	if cond:
		_pass += 1
		print("  PASS  " + label)
	else:
		_fail += 1
		_ok = false
		print("  FAIL  " + label)


func _load_scripts() -> void:
	_fx = load("res://scripts/characters/fx_warmup.gd")
	_yoga = load("res://scripts/characters/yoga_vomit.gd")
	_cola = load("res://scripts/characters/cola_spill.gd")
	_shield = load("res://scripts/characters/cross_shield.gd")
	_domain = load("res://scripts/characters/domain_expansion.gd")
	_cup = load("res://scripts/characters/mc_cup.gd")
	_kaho = load("res://scripts/characters/kaho_laser.gd")


func _main() -> void:
	var headless: bool = DisplayServer.get_name() == "headless"
	var cold: bool = false
	for a in OS.get_cmdline_user_args():
		if a == "--cold":
			cold = true
	print("=== fx_warmup_probe (%s%s) ===" % ["headless" if headless else "windowed", " / cold" if cold else ""])
	# Let autoloads finish starting before touching the FX scripts.
	await process_frame
	_load_scripts()
	var loaded: bool = _fx != null and _yoga != null and _cola != null and _shield != null and _domain != null and _cup != null and _kaho != null
	if not loaded:
		_check(false, "FX scripts loaded")
		_finish()
		return
	if cold:
		await _cold_baseline()
		_finish()
		return
	if headless:
		await _headless_structural()
	else:
		await _windowed_draw()
	_finish()


func _finish() -> void:
	print("=== fx_warmup_probe: %d passed, %d failed ===" % [_pass, _fail])
	quit(0 if _ok else 1)


## Headless: real main.tscn → NetGame._ready → warm_up_cosmetics → FxWarmupScript.run.
func _headless_structural() -> void:
	var main_scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = main_scene.instantiate()
	root.add_child(main)
	current_scene = main
	var warm_ok: bool = await _wait_warm(120)
	_check(warm_ok, "warm-up completed in process")
	var rep: Dictionary = _fx.last_report
	print("  report: " + str(rep))
	_check(bool(rep.get("ran", false)) and bool(rep.get("done", false)) and bool(rep.get("ok", false)), "report ran/done/ok")
	_check(bool(rep.get("headless", false)) and not bool(rep.get("drawn", false)), "headless: caches only, no draw claimed")
	_check(int(rep.get("items", []).size()) == 12, "preview covered 12 FX items (got %d)" % int(rep.get("items", []).size()))
	_check(int(rep.get("mesh_instances", 0)) > 10, "preview mesh instances > 10 (got %d)" % int(rep.get("mesh_instances", 0)))
	_check(int(rep.get("materials", 0)) >= 8, "preview materials >= 8 (got %d)" % int(rep.get("materials", 0)))
	_check(int(rep.get("shaders", 0)) >= 1, "preview ShaderMaterials (yoga liquid shader) >= 1 (got %d)" % int(rep.get("shaders", 0)))
	_check(int(rep.get("meshes", 0)) >= 10, "preview distinct meshes >= 10 (got %d)" % int(rep.get("meshes", 0)))
	_check(int(rep.get("labels", 0)) >= 1, "preview Label3D 'M' covered (got %d)" % int(rep.get("labels", 0)))
	_check(int(rep.get("canvas_shaders", 0)) == 2, "preview overlays covered 2 canvas shaders (got %d)" % int(rep.get("canvas_shaders", 0)))
	_check(int(rep.get("sfx", 0)) >= 25, "ability SFX streams preloaded (got %d)" % int(rep.get("sfx", 0)))
	for item in rep.get("items", []):
		var sz: Array = item.get("size", [0, 0, 0])
		var tiny: bool = float(sz[0]) < 0.05 and float(sz[1]) < 0.05 and float(sz[2]) < 0.05
		_check(not tiny, "item %s has visible size %s" % [str(item.get("name", "?")), str(sz)])

	# The preview must be gone from the main tree after the headless same-frame teardown.
	var leftovers: Array = []
	_collect_names(main, ["FxWarmup", "FxWarmupViewport", "Stage", "YogaVomitPreview", "ColaSpillPreview", "CrossShieldPreview", "DomainPreview", "KahoLaserPreview", "McCupPreview", "BoomFlashPreview"], leftovers)
	_check(leftovers.is_empty(), "no warm-up nodes left in main tree (found %s)" % str(leftovers))
	_check(_fx.is_warm(), "is_warm() true")
	_check(_fx.run(main) == null, "run() idempotent (second call returns null)")

	# Shared caches filled.
	_check(_yoga._mat_pool.size() == _yoga.POOL_PREWARM, "yoga pool at POOL_PREWARM=%d after warm-up (got %d)" % [_yoga.POOL_PREWARM, _yoga._mat_pool.size()])
	_check(_cola._shared_mat != null and _cola._shared_rim_mat != null and _cola._shared_mesh != null, "cola shared mesh + 2 materials built")
	_check(_shield._wood_mat != null and not _shield._mesh_cache.is_empty(), "shield wood material + box meshes built")
	_check(_domain._dome_mat_pool.size() == _domain.MAT_PREWARM and _domain._ring_mat_pool.size() == _domain.MAT_PREWARM, "domain material pools at MAT_PREWARM=%d" % _domain.MAT_PREWARM)
	_check(_cup._mat_body != null and _cup._mesh_body != null and _cup._mesh_straw != null, "mc_cup shared materials + meshes built")
	_check(not _kaho._mat_cache.is_empty() and not _kaho._mesh_cache.is_empty(), "kaho laser material + mesh caches built")

	# First real puddle consumes the pooled material (warm pool unchanged before it).
	var pool_before: int = _yoga._mat_pool.size()
	var puddle: Node3D = _yoga.new()
	puddle.set("cosmetic", true)
	puddle.set("lifetime", 2.0)
	root.add_child(puddle)
	await process_frame
	var puddle_mat: Material = null
	for ch in puddle.get_children():
		if ch is MeshInstance3D and (ch as MeshInstance3D).material_override != null:
			puddle_mat = (ch as MeshInstance3D).material_override
			break
	var first_mat_shader: Shader = null
	if puddle_mat is ShaderMaterial:
		first_mat_shader = (puddle_mat as ShaderMaterial).shader
	_check(puddle_mat != null and puddle_mat is ShaderMaterial, "first real puddle gets a ShaderMaterial")
	_check(first_mat_shader != null and first_mat_shader == _yoga._get_shader(), "first real puddle uses the warm-up shader instance")
	_check(_yoga._mat_pool.size() == pool_before - 1, "first real puddle took a pooled material (%d -> %d)" % [pool_before, _yoga._mat_pool.size()])
	puddle.queue_free()
	await process_frame

	# First real cola puddle reuses the shared materials.
	var cpool_before: Material = _cola._shared_mat
	var cola: Node3D = _cola.new()
	cola.set("cosmetic", true)
	root.add_child(cola)
	await process_frame
	var uses_shared: bool = false
	for ch in cola.get_children():
		for g in ch.get_children():
			if g is MeshInstance3D and (g as MeshInstance3D).material_override == cpool_before:
				uses_shared = true
	_check(uses_shared and _cola._shared_mat == cpool_before, "first real cola puddle reuses the warm shared material")
	cola.queue_free()
	await process_frame

	main.queue_free()
	await process_frame


## Windowed: minimal host, warm-up + real GPU draw proof from the report.
func _windowed_draw() -> void:
	var host := Node.new()
	host.name = "WarmupHost"
	root.add_child(host)
	var t0: int = Time.get_ticks_usec()
	var runner: Node = _fx.run(host)
	_check(runner != null, "runner started")
	var warm_ok: bool = await _wait_warm(600)
	var wall_ms: float = float(Time.get_ticks_usec() - t0) / 1000.0
	_check(warm_ok, "warm-up completed in process")
	var rep: Dictionary = _fx.last_report
	print("  report: " + str(rep))
	print("  WARM wall_ms=%.1f total_ms=%.1f cache_ms=%.1f build_ms=%.1f" % [wall_ms, float(rep.get("total_ms", 0.0)), float(rep.get("cache_ms", 0.0)), float(rep.get("build_ms", 0.0))])
	_check(bool(rep.get("drawn", false)) and int(rep.get("frames", 0)) >= 3, "preview rendered 3 frames")
	_check(int(rep.get("drawn_pixels", -1)) > 0, "preview actually rasterised pixels (drawn_pixels=%d)" % int(rep.get("drawn_pixels", -1)))
	var ov: Array = rep.get("overlays_visible", [])
	var all_vis: bool = ov.size() == 2
	for e in ov:
		# The overlay is drawn (shader compiled) as soon as its ColorRect is
		# visible; the drunk overlay ramps intensity over ~6 frames.
		if not bool(e.get("visible", false)) or float(e.get("intensity", 0.0)) <= 0.0:
			all_vis = false
	_check(all_vis, "both overlays visible + drawn (intensity>0): %s" % str(ov))
	_check(int(rep.get("items", []).size()) == 12, "preview covered 12 FX items")
	_check(int(rep.get("shaders", 0)) >= 1 and int(rep.get("canvas_shaders", 0)) == 2, "preview shaders: 3D=%d canvas=%d" % [int(rep.get("shaders", 0)), int(rep.get("canvas_shaders", 0))])
	host.queue_free()
	await process_frame


## Windowed cold baseline: no central warm-up; build the same caches + preview
## cold and time its first rendered frames (for the warm-vs-cold comparison).
func _cold_baseline() -> void:
	# Let the window / renderer reach steady state first (like the real game
	# after the loading screen), so the cold frame time is the compile cost.
	for i in 30:
		await process_frame
	var host := Node.new()
	host.name = "ColdHost"
	root.add_child(host)
	var t0: int = Time.get_ticks_usec()
	_yoga.warm_up()
	_cola.warm_up()
	_shield.warm_up()
	_domain.warm_up()
	_cup.warm_up()
	_kaho.warm_up()
	var t_cache: int = Time.get_ticks_usec()
	var vp := SubViewport.new()
	vp.size = Vector2i(160, 160)
	vp.own_world_3d = true
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	host.add_child(vp)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 8.0
	cam.near = 0.05
	cam.far = 40.0
	vp.add_child(cam)
	cam.position = Vector3(0.0, 1.4, 14.0)
	cam.look_at(Vector3(0.0, 0.6, 0.0))
	cam.current = true
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
	vp.add_child(light)
	var stage := Node3D.new()
	stage.position = Vector3(0.0, -500.0, 0.0)
	vp.add_child(stage)
	var yp: Node3D = _yoga.warmup_preview(stage)
	yp.position = Vector3(-3.05, 0.0, 0.8)
	var cp: Node3D = _cola.warmup_preview(stage)
	cp.position = Vector3(-1.25, 0.0, 0.9)
	var sp: Node3D = _shield.warmup_preview(stage)
	sp.position = Vector3(0.35, 0.0, 0.8)
	var dp: Node3D = _domain.warmup_preview(stage)
	dp.position = Vector3(-2.9, 0.0, -1.2)
	dp.scale = Vector3.ONE * 0.14
	var kp: Node3D = _kaho.warmup_preview(stage)
	kp.position = Vector3(1.75, 0.45, 0.4)
	kp.scale = Vector3.ONE * 0.5
	kp.rotation.y = PI * 0.5
	var mp: Node3D = _cup.warmup_preview(stage)
	mp.position = Vector3(3.35, 0.3, 0.8)
	mp.scale = Vector3.ONE * 3.0
	var t_build: int = Time.get_ticks_usec()
	var frame_ms: Array = []
	for i in 3:
		var f0: int = Time.get_ticks_usec()
		await process_frame
		await RenderingServer.frame_post_draw
		frame_ms.append(snappedf(float(Time.get_ticks_usec() - f0) / 1000.0, 0.1))
	var t_end: int = Time.get_ticks_usec()
	print("  COLD total_ms=%.1f cache_ms=%.1f build_ms=%.1f frame1_ms=%.1f frames=%s" % [float(t_end - t0) / 1000.0, float(t_cache - t0) / 1000.0, float(t_build - t_cache) / 1000.0, float(frame_ms[0]), str(frame_ms)])
	_check(true, "cold baseline measured (cold first frame %.1f ms)" % float(frame_ms[0]))
	host.queue_free()
	await process_frame


func _wait_warm(max_frames: int) -> bool:
	for i in max_frames:
		if _fx.is_warm():
			return true
		await process_frame
	return _fx.is_warm()


func _collect_names(node: Node, names: Array, out: Array) -> void:
	if node.name in names:
		out.append(node.name)
	for ch in node.get_children():
		_collect_names(ch, names, out)
