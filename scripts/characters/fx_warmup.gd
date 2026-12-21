extends Node
##
## Central first-draw warm-up for ability FX (task-19).
##
## Why: on the Web export (GL Compatibility / WebGL2) a material's shader
## program is compiled the FIRST TIME an object using it is DRAWN, not when the
## object is created. Each ability's `warm_up()` only built caches, and
## `NetGame.warm_up_cosmetics()` never drew anything, so the first Yoga puddle /
## Boatship cola spill froze the browser while WebGL compiled its shader.
##
## What: `run(host)` adds this runner under `host` (NetGame, at load / match
## start). On the next idle frame it
##   1. builds every shared cache (meshes, pooled materials, shader + glyph
##      caches) and preloads the ability SFX streams,
##   2. builds one preview of every ability FX in a tiny off-screen SubViewport
##      (160x160, own world: meshes, materials, a Label3D and the two
##      full-screen overlays),
##   3. lets that viewport actually render for `DRAW_FRAMES` frames, then frees
##      everything.
## On a headless run nothing can compile, so only step 1 runs (the preview is
## built for its resource report and torn down in the same frame).
##
## The preview never spawns a real ability: no groups, no sounds, no damage,
## no players trapped, no pooled material / live slot consumed. It sits at
## `STAGE_ORIGIN`, far from the playfield, so scripts that compare world
## positions (the cola blind check) cannot see it.
##

const YogaVomitScript := preload("res://scripts/characters/yoga_vomit.gd")
const YogaVomitGlobScript := preload("res://scripts/characters/yoga_vomit_glob.gd")
const ColaSpillScript := preload("res://scripts/characters/cola_spill.gd")
const CrossShieldScript := preload("res://scripts/characters/cross_shield.gd")
const DomainExpansionScript := preload("res://scripts/characters/domain_expansion.gd")
const McCupScript := preload("res://scripts/characters/mc_cup.gd")
const KahoLaserScript := preload("res://scripts/characters/kaho_laser.gd")
const ColaOverlayScript := preload("res://scripts/ui/cola_overlay.gd")
const DrunkOverlayScript := preload("res://scripts/ui/drunk_overlay.gd")
const ThrowCrossScene := preload("res://scenes/characters/throw_cross.tscn")
const BeerCanScene := preload("res://scenes/characters/beer_can.tscn")
const CombProjectileScene := preload("res://scenes/characters/comb_projectile.tscn")
const SpiderBotScene := preload("res://scenes/characters/spiderbot.tscn")
const PoliceCarScene := preload("res://scenes/vehicles/police_car.tscn")

const SELF_PATH := "res://scripts/characters/fx_warmup.gd"
const VIEW_SIZE := 160
const DRAW_FRAMES := 3
## Preview world offset: keeps the inert preview instances far away from every
## real entity coordinate (the cola preview runs the real blind distance test).
const STAGE_ORIGIN := Vector3(0.0, -500.0, 0.0)
const BG_COLOR := Color(0.04, 0.05, 0.07, 1.0)
const SFX_IDS := [
	"sfx_vomit_splat", "sfx_yoga_drink", "sfx_swing_light", "sfx_john_ult_cast",
	"sfx_shield_block", "sfx_boatship_cola", "sfx_boatship_comb_throw",
	"sfx_boatship_spin", "sfx_boatship_grow", "sfx_cola_blind",
	"sfx_kaho_boot", "sfx_kaho_laser", "sfx_kaho_boom",
	"sfx_police_siren", "sfx_police_car_launch",
	"sfx_cyt_domain_open", "sfx_cyt_domain_close", "sfx_cyt_slam_impact",
	"sfx_fulk_punch", "sfx_fulk_transform", "sfx_fulk_slam_impact",
	"sfx_fulk_ult_jump", "sfx_fulk_ult_slam",
	"sfx_paksum_slap", "sfx_paksum_dash", "sfx_paksum_ult_dash", "sfx_paksum_zone",
	"sfx_dustin_tank_shot",
	"sfx_stun",
]

## Result of the most recent completed run (read by tools/fx_warmup_probe.gd).
static var last_report: Dictionary = {}
static var _running: bool = false
static var _done: bool = false

var _report: Dictionary = {}
var _viewport: SubViewport = null
var _overlays: Array = []
var _t0: int = 0
var _finished: bool = false


## Start the warm-up once per process. Idempotent: returns null when a warm-up
## already ran or is running, or when `host` is not in the tree yet.
static func run(host: Node) -> Node:
	if _done or _running or host == null or not host.is_inside_tree():
		return null
	_running = true
	var script = load(SELF_PATH)
	var runner: Node = script.new()
	runner.name = "FxWarmup"
	host.add_child(runner)
	return runner


## True once a full warm-up (caches + drawn preview when a renderer exists)
## has completed in this process.
static func is_warm() -> bool:
	return _done


func _ready() -> void:
	# Defer so NetGame._ready() (and the main-scene instantiation that called
	# it) finishes before the preview nodes are added.
	_run.call_deferred()


func _exit_tree() -> void:
	# Freed before finishing (e.g. a probe frees the main scene mid-warm-up):
	# allow a later host to run the warm-up again.
	if not _finished:
		_finished = true
		_running = false


func _run() -> void:
	_t0 = Time.get_ticks_usec()
	_report = {
		"ran": true,
		"done": false,
		"ok": false,
		"headless": DisplayServer.get_name() == "headless",
		"drawn": false,
		"frames": 0,
		"cache_ms": 0.0,
		"build_ms": 0.0,
		"total_ms": 0.0,
		"items": [],
		"mesh_instances": 0,
		"materials": 0,
		"shaders": 0,
		"meshes": 0,
		"labels": 0,
		"canvas_shaders": 0,
		"overlays": 0,
		"overlays_visible": [],
		"sfx": 0,
		"drawn_pixels": -1,
	}

	# 1) Shared caches + SFX streams (headless-safe, never drawn).
	var tc: int = Time.get_ticks_usec()
	YogaVomitScript.warm_up()
	YogaVomitGlobScript.warm_up()
	ColaSpillScript.warm_up()
	CrossShieldScript.warm_up()
	DomainExpansionScript.warm_up()
	McCupScript.warm_up()
	KahoLaserScript.warm_up()
	_report["cache_ms"] = snappedf(float(Time.get_ticks_usec() - tc) / 1000.0, 0.01)
	_report["sfx"] = _warm_sfx()

	# 2) One preview of every ability FX in an off-screen viewport.
	var tb: int = Time.get_ticks_usec()
	var stage: Node3D = _build_stage()
	if stage == null:
		_finish(false)
		return
	_report["build_ms"] = snappedf(float(Time.get_ticks_usec() - tb) / 1000.0, 0.01)
	_count_preview()

	if bool(_report["headless"]):
		# No renderer: nothing can compile. Tear the preview down in the same
		# frame so it never shows up in a scene's node / resource counts.
		_teardown()
		_finish(true)
		return

	# 3) Let the viewport actually render the preview for a few frames.
	_report["drawn"] = true
	var frame_ms: Array = []
	for i in DRAW_FRAMES:
		var f0: int = Time.get_ticks_usec()
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		_report["frames"] = int(_report["frames"]) + 1
		frame_ms.append(snappedf(float(Time.get_ticks_usec() - f0) / 1000.0, 0.1))
	_report["frame_ms"] = frame_ms
	_report["overlays_visible"] = _overlay_visibility()
	_report["drawn_pixels"] = _count_drawn_pixels()
	_teardown()
	_finish(true)


func _finish(ok: bool) -> void:
	if _finished:
		return
	_finished = true
	_report["done"] = ok
	_report["ok"] = ok
	_report["total_ms"] = snappedf(float(Time.get_ticks_usec() - _t0) / 1000.0, 0.01)
	if ok:
		last_report = _report.duplicate(true)
		_done = true
	_running = false
	queue_free()


func _teardown() -> void:
	if _viewport != null and is_instance_valid(_viewport):
		_viewport.queue_free()
	_viewport = null
	_overlays.clear()


func _warm_sfx() -> int:
	var n: int = 0
	var sfx: Node = get_node_or_null("/root/Sfx")
	if sfx == null:
		return 0
	for id in SFX_IDS:
		if sfx.call("get_stream", id) != null:
			n += 1
	return n


# ---------------------------------------------------------------- preview ---

func _build_stage() -> Node3D:
	var headless: bool = bool(_report["headless"])
	var vp := SubViewport.new()
	vp.name = "FxWarmupViewport"
	vp.size = Vector2i(VIEW_SIZE, VIEW_SIZE)
	vp.own_world_3d = true
	vp.transparent_bg = false
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED if headless else SubViewport.UPDATE_ALWAYS
	add_child(vp)
	_viewport = vp

	var cam := Camera3D.new()
	cam.name = "WarmupCamera"
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 8.0
	cam.near = 0.05
	cam.far = 40.0
	vp.add_child(cam)
	cam.position = STAGE_ORIGIN + Vector3(0.0, 1.4, 14.0)
	cam.look_at(STAGE_ORIGIN + Vector3(0.0, 0.6, 0.0))
	cam.current = true

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
	light.light_energy = 1.4
	vp.add_child(light)

	# A lit environment so lit materials (the common world/rig program) are
	# exercised with the same feature set as in the city.
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = BG_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.62, 0.68, 1.0)
	env.ambient_light_energy = 0.7
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)

	var stage := Node3D.new()
	stage.name = "Stage"
	stage.position = STAGE_ORIGIN
	vp.add_child(stage)

	# Row 1: the liquid puddles (worst offenders), the shield, the laser and
	# the cup from Boatship's cola stream.
	_place(stage, "yoga_puddle", YogaVomitScript.warmup_preview(stage), Vector3(-3.05, 0.0, 0.8))
	_place(stage, "yoga_vomit_glob", YogaVomitGlobScript.warmup_preview(stage), Vector3(-2.15, 0.35, 0.05))
	_place(stage, "cola_puddle", ColaSpillScript.warmup_preview(stage), Vector3(-1.25, 0.0, 0.9))
	_place(stage, "cross_shield", CrossShieldScript.warmup_preview(stage), Vector3(0.35, 0.0, 0.8))
	_place(stage, "kaho_laser", KahoLaserScript.warmup_preview(stage), Vector3(1.75, 0.45, 0.4), 0.5, PI * 0.5)
	_place(stage, "mc_cup", McCupScript.warmup_preview(stage), Vector3(3.35, 0.3, 0.8), 3.0)
	# Row 2: the domain dome + rim and Kaho's boom flash.
	_place(stage, "domain", DomainExpansionScript.warmup_preview(stage), Vector3(-2.9, 0.0, -1.2), 0.14)
	_place(stage, "kaho_boom_flash", _build_boom_preview(), Vector3(0.45, 0.55, -1.2), 1.4)
	# Row 3: the projectile / prop scenes (GLB models + their materials).
	var throw_cross: Node3D = ThrowCrossScene.instantiate() as Node3D
	stage.add_child(throw_cross)
	_place(stage, "throw_cross", throw_cross, Vector3(2.3, 0.65, -0.9), 0.8)
	var beer_can: Node3D = BeerCanScene.instantiate() as Node3D
	stage.add_child(beer_can)
	_place(stage, "beer_can", beer_can, Vector3(-0.5, 0.5, 2.2), 0.7)
	var comb: Node3D = CombProjectileScene.instantiate() as Node3D
	stage.add_child(comb)
	_place(stage, "comb", comb, Vector3(1.1, 0.5, 2.2), 0.6)
	var spiderbot: Node3D = SpiderBotScene.instantiate() as Node3D
	stage.add_child(spiderbot)
	_place(stage, "spiderbot", spiderbot, Vector3(2.7, 0.35, 2.2), 1.0)
	var police_car: Node3D = PoliceCarScene.instantiate() as Node3D
	stage.add_child(police_car)
	_place(stage, "police_car", police_car, Vector3(-2.7, 0.45, 2.3), 0.28)

	# Full-screen overlays: first visible draw compiles their canvas_item shaders.
	var cola_ov = ColaOverlayScript.new()
	vp.add_child(cola_ov)
	cola_ov.call("set_active", true)
	_overlays.append(["cola_overlay", cola_ov])
	var drunk_ov = DrunkOverlayScript.new()
	vp.add_child(drunk_ov)
	drunk_ov.call("set_active", true)
	_overlays.append(["drunk_overlay", drunk_ov])
	_report["overlays"] = _overlays.size()
	return stage


## Kaho's boom flash (player_controller.kaho_boom builds an equivalent
## unshaded + alpha + cull-disabled StandardMaterial3D sphere per boom).
func _build_boom_preview() -> Node3D:
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 16
	mesh.rings = 8
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1.0, 0.62, 0.20, 0.75)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mi := MeshInstance3D.new()
	mi.name = "BoomFlashPreview"
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _place(stage: Node3D, label: String, node: Node3D, pos: Vector3, scale: float = 1.0, yaw: float = 0.0) -> void:
	if node == null:
		return
	if node.get_parent() != stage:
		stage.add_child(node)
	node.position = pos
	node.rotation.y = yaw
	node.scale = Vector3.ONE * scale
	var box: AABB = _visual_aabb(node)
	_report["items"].append({
		"name": label,
		"size": [snappedf(box.size.x, 0.01), snappedf(box.size.y, 0.01), snappedf(box.size.z, 0.01)],
	})


func _visual_aabb(root: Node3D) -> AABB:
	var out := AABB()
	var first: bool = true
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for ch in n.get_children():
			stack.append(ch)
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh == null:
				continue
			var box: AABB = mi.global_transform * mi.mesh.get_aabb()
			if first:
				out = box
				first = false
			else:
				out = out.merge(box)
	return out


func _count_preview() -> void:
	if _viewport == null:
		return
	var mats := {}
	var shaders := {}
	var meshes := {}
	var mesh_instances: int = 0
	var labels: int = 0
	var canvas_shaders: int = 0
	var stack: Array = [_viewport]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for ch in n.get_children():
			stack.append(ch)
		if n is MeshInstance3D:
			mesh_instances += 1
			var mi := n as MeshInstance3D
			if mi.mesh != null:
				meshes[mi.mesh.get_rid()] = true
				if mi.material_override == null:
					for s in mi.mesh.get_surface_count():
						var sm: Material = mi.mesh.surface_get_material(s)
						if sm != null:
							mats[sm.get_instance_id()] = true
							if sm is ShaderMaterial and (sm as ShaderMaterial).shader != null:
								shaders[(sm as ShaderMaterial).shader.get_rid()] = true
			if mi.material_override != null:
				mats[mi.material_override.get_instance_id()] = true
				if mi.material_override is ShaderMaterial and (mi.material_override as ShaderMaterial).shader != null:
					shaders[(mi.material_override as ShaderMaterial).shader.get_rid()] = true
			for s in mi.get_surface_override_material_count():
				var om: Material = mi.get_surface_override_material(s)
				if om != null:
					mats[om.get_instance_id()] = true
					if om is ShaderMaterial and (om as ShaderMaterial).shader != null:
						shaders[(om as ShaderMaterial).shader.get_rid()] = true
		elif n is Label3D:
			labels += 1
	for entry in _overlays:
		var ov: Node = entry[1]
		var m = ov.get("_mat")
		if m is ShaderMaterial and (m as ShaderMaterial).shader != null:
			canvas_shaders += 1
	_report["mesh_instances"] = mesh_instances
	_report["materials"] = mats.size()
	_report["shaders"] = shaders.size()
	_report["meshes"] = meshes.size()
	_report["labels"] = labels
	_report["canvas_shaders"] = canvas_shaders


func _overlay_visibility() -> Array:
	var out: Array = []
	for entry in _overlays:
		var ov: Node = entry[1]
		var rect = ov.get("_rect")
		var intensity = ov.get("_intensity")
		out.append({
			"name": entry[0],
			"visible": rect != null and bool(rect.visible),
			"intensity": snappedf(float(intensity), 0.001) if intensity != null else -1.0,
		})
	return out


## Pixels in the preview viewport that differ from the clear colour. Proves the
## preview was really rasterised on the GPU (windowed runs only; -1 headless).
func _count_drawn_pixels() -> int:
	if _viewport == null:
		return -1
	var img: Image = _viewport.get_texture().get_image()
	if img == null:
		return -1
	if img.is_compressed():
		img.decompress()
	var w: int = img.get_width()
	var h: int = img.get_height()
	var n: int = 0
	for y in h:
		for x in w:
			var c: Color = img.get_pixel(x, y)
			if absf(c.r - BG_COLOR.r) + absf(c.g - BG_COLOR.g) + absf(c.b - BG_COLOR.b) > 0.08:
				n += 1
	return n
