extends Node
##
## Renders transparent-background HUD skill icons for item-based abilities from
## the real 3D models (or the same procedural builders the game uses), then
## writes them to res://assets/ui/skills/<char>_<q|r>.png (256x256 RGBA).
##
## Run (needs a rendering window, NOT --headless):
##     godot --path . tools/skill_icon_render.tscn
##     godot --path . tools/skill_icon_render.tscn cyt_q kaho_r   # subset
##
## Motion-based abilities (paksum_q/r, fulk_q/r, yoga_r) are not rendered here;
## use tools/ability_capture.tscn for those.
##

const OUT_DIR := "res://assets/ui/skills/"
const SIZE := 512

const WOOD := Color(0.46, 0.31, 0.17)
const WOOD_DARK := Color(0.28, 0.18, 0.10)
const PAPER := Color(0.93, 0.90, 0.82)
const GOLD := Color(1.0, 0.80, 0.30)

var _vp: SubViewport
var _camera: Camera3D
var _holder: Node3D
var _key_light: DirectionalLight3D

## dir = camera offset from the subject (unit-ish vector: +x right, +y up, +z front).
## rot = extra rotation (degrees) applied to the item before framing.
## fill = empty-space margin around the bounding sphere (1.0 = tight).
const VIEWS := {
	"cyt_q": {"dir": Vector3(-0.78, 0.50, 1.05), "rot": Vector3(0, 0, 0), "fill": 0.80},
	"cyt_r": {"dir": Vector3(-0.55, 0.55, 1.00), "rot": Vector3(0, 0, 0), "fill": 0.82},
	"john_q": {"dir": Vector3(0.55, 0.30, 1.00), "rot": Vector3(0, 18, 0), "fill": 0.84},
	"john_r": {"dir": Vector3(0.42, 0.42, 1.00), "rot": Vector3(0, -14, 0), "fill": 0.84},
	"kaho_q": {"dir": Vector3(-0.58, 0.78, 0.95), "rot": Vector3(0, 20, 0), "fill": 0.82},
	"kaho_r": {"dir": Vector3(-0.52, 0.88, 0.92), "rot": Vector3(0, -18, 0), "fill": 0.82},
	"yoga_q": {"dir": Vector3(0.62, 0.38, 1.00), "rot": Vector3(0, -24, 0), "fill": 0.82},
	"boatship_q": {"dir": Vector3(0.45, 0.36, -1.00), "rot": Vector3(0, 0, 0), "fill": 0.82},
	"boatship_r": {"dir": Vector3(-0.55, 0.52, 1.00), "rot": Vector3(0, 30, 0), "fill": 0.82},
}

var _only: Array = []


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		_only.append(arg)

	_vp = SubViewport.new()
	_vp.size = Vector2i(SIZE, SIZE)
	_vp.transparent_bg = true
	_vp.own_world_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_4X
	add_child(_vp)

	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.86, 0.88, 0.94)
	env.ambient_light_energy = 0.52
	var we := WorldEnvironment.new()
	we.environment = env
	_vp.add_child(we)

	_key_light = DirectionalLight3D.new()
	_key_light.rotation_degrees = Vector3(-38, -35, 0)
	_key_light.light_energy = 1.55
	_key_light.light_color = Color(1.0, 0.98, 0.94)
	_key_light.shadow_enabled = false
	_vp.add_child(_key_light)

	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(20, 140, 0)
	fill.light_energy = 0.38
	fill.light_color = Color(0.82, 0.88, 1.0)
	fill.shadow_enabled = false
	_vp.add_child(fill)

	# Back light: gives dark models (robot, cars) a readable rim on dark HUD slots.
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-8, 195, 0)
	rim.light_energy = 0.75
	rim.light_color = Color(0.78, 0.86, 1.0)
	rim.shadow_enabled = false
	_vp.add_child(rim)

	_camera = Camera3D.new()
	_camera.fov = 26.0
	_camera.near = 0.01
	_camera.far = 100.0
	_vp.add_child(_camera)
	_camera.current = true

	_holder = Node3D.new()
	_vp.add_child(_holder)

	await get_tree().process_frame
	await get_tree().process_frame

	var names: Array = []
	for n in VIEWS.keys():
		if _only.is_empty() or _only.has(n):
			names.append(n)
	var ok := 0
	for name in names:
		if await _render_icon(name):
			ok += 1
	print("[icons] rendered %d / %d" % [ok, names.size()])
	get_tree().quit(0 if ok == names.size() else 1)


func _render_icon(icon_name: String) -> bool:
	var spec: Dictionary = VIEWS[icon_name]
	var item: Node3D = _build_item(icon_name)
	if item == null:
		print("[icons] no builder for ", icon_name)
		return false
	_holder.add_child(item)
	item.rotation_degrees = spec["rot"]
	await get_tree().process_frame
	await get_tree().process_frame

	# Combined AABB of every mesh (in viewport/world space; holder sits at origin).
	var bounds := AABB()
	var first := true
	for mi in _all_meshes(item):
		var a: AABB = mi.global_transform * mi.get_aabb()
		if first:
			bounds = a
			first = false
		else:
			bounds = bounds.merge(a)
	# The cup's "M" label is a Label3D (no mesh AABB): pad the cup a little.
	var center: Vector3 = bounds.get_center()
	var radius: float = maxf(bounds.size.length() * 0.5, 0.001)
	var dir: Vector3 = (spec["dir"] as Vector3).normalized()
	var half_fov: float = deg_to_rad(_camera.fov * 0.5)
	var dist: float = radius / sin(half_fov) * float(spec["fill"])
	_camera.global_position = center + dir * dist
	_camera.look_at(center, Vector3.UP)

	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img: Image = _vp.get_texture().get_image()
	if img == null:
		print("[icons] no image for ", icon_name)
		return false
	img.convert(Image.FORMAT_RGBA8)
	var corner_a: int = img.get_pixel(0, 0).a8
	img.resize(256, 256, Image.INTERPOLATE_LANCZOS)
	var path: String = ProjectSettings.globalize_path(OUT_DIR + icon_name + ".png")
	var err: int = img.save_png(path)
	print("[icons] %-12s -> %s  corner_alpha=%d  err=%d" % [icon_name, path, corner_a, err])

	_holder.remove_child(item)
	item.queue_free()
	await get_tree().process_frame
	return err == OK


func _all_meshes(root: Node) -> Array:
	var out: Array = []
	for c in root.get_children():
		if c is MeshInstance3D:
			out.append(c)
		out.append_array(_all_meshes(c))
	return out


func _mat(color: Color, roughness: float = 0.7) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	return m


func _mesh_node(mesh: Mesh, material: Material, pos: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	mi.position = pos
	return mi


func _build_item(icon_name: String) -> Node3D:
	match icon_name:
		"cyt_q", "kaho_q", "kaho_r":
			return _glb(_item_glb(icon_name))
		"yoga_q":
			return _glb("res://assets/models/props/beer_can/antartika_beer_can_closed.glb")
		"boatship_r":
			return _glb("res://assets/models/characters/Boatship/comb.glb")
		"boatship_q":
			return _make_cup()
		"john_q":
			return _make_cross(1.0)
		"john_r":
			return _make_bible_ult()
		"cyt_r":
			return _make_domain_dome()
	return null


func _glb(path: String) -> Node3D:
	var ps: PackedScene = load(path) as PackedScene
	if ps == null:
		return null
	return ps.instantiate() as Node3D


func _item_glb(icon_name: String) -> String:
	match icon_name:
		"cyt_q":
			return "res://assets/models/characters/Cyt/ability/Police Sports.glb"
		"kaho_q", "kaho_r":
			return "res://assets/models/characters/Robot/spiderbot_clean.glb"
	return ""


## Same procedural cup as Boatship's special (scripts/characters/mc_cup.gd).
func _make_cup() -> Node3D:
	var script: Script = load("res://scripts/characters/mc_cup.gd") as Script
	var node := Node3D.new()
	if script != null:
		node.set_script(script)
	return node


## John's wooden cross (same proportions/colour as cross_shield.gd / john_ma.gd).
func _make_cross(height: float) -> Node3D:
	var root := Node3D.new()
	var mat := _mat(Color(0.62, 0.42, 0.24), 0.72)
	var bv := BoxMesh.new()
	bv.size = Vector3(height * 0.10, height, height * 0.075)
	root.add_child(_mesh_node(bv, mat))
	var bh := BoxMesh.new()
	bh.size = Vector3(height * 0.48, height * 0.10, height * 0.075)
	root.add_child(_mesh_node(bh, mat, Vector3(0.0, height * 0.26, 0.0)))
	return root


## John's ultimate items: the bible (cover + pages + gold cross) with the halo.
func _make_bible_ult() -> Node3D:
	var root := Node3D.new()
	var book := Node3D.new()
	book.scale = Vector3.ONE * 1.30
	root.add_child(book)
	var cover_mat := _mat(Color(0.42, 0.20, 0.13), 0.62)
	var paper_mat := _mat(PAPER, 0.85)
	var gold_mat := _mat(GOLD, 0.30)
	gold_mat.metallic = 0.55

	var cb := BoxMesh.new()
	cb.size = Vector3(0.22, 0.30, 0.06)
	book.add_child(_mesh_node(cb, cover_mat))
	var pb := BoxMesh.new()
	pb.size = Vector3(0.202, 0.278, 0.04)
	book.add_child(_mesh_node(pb, paper_mat, Vector3(0.015, 0.0, 0.012)))
	var vb := BoxMesh.new()
	vb.size = Vector3(0.026, 0.14, 0.012)
	book.add_child(_mesh_node(vb, gold_mat, Vector3(0.0, 0.0, 0.038)))
	var hb := BoxMesh.new()
	hb.size = Vector3(0.09, 0.026, 0.012)
	book.add_child(_mesh_node(hb, gold_mat, Vector3(0.0, 0.032, 0.038)))

	var halo := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.185
	tm.outer_radius = 0.245
	tm.rings = 32
	tm.ring_segments = 10
	halo.mesh = tm
	var halo_mat := StandardMaterial3D.new()
	halo_mat.albedo_color = GOLD
	halo_mat.emission_enabled = true
	halo_mat.emission = Color(1.0, 0.75, 0.28)
	halo_mat.emission_energy_multiplier = 1.6
	halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	halo.material_override = halo_mat
	halo.position = Vector3(0.0, 0.34, 0.0)
	root.add_child(halo)
	return root


## Cyt's face-tile dome (simplified: the same hemisphere + face texture).
func _make_domain_dome() -> Node3D:
	var root := Node3D.new()
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 1.0
	mesh.is_hemisphere = true
	mesh.radial_segments = 32
	mesh.rings = 12
	mi.mesh = mesh
	var m := StandardMaterial3D.new()
	m.albedo_texture = load("res://assets/models/characters/Cyt/cyt_face_tile.png")
	m.uv1_scale = Vector3(8, 3, 1)
	m.roughness = 0.85
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	root.add_child(mi)
	return root
