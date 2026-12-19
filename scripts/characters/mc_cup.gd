extends Node3D
##
## Simple McDonald's-style soda cup built from primitives: white tapered cup,
## white lid, straw and a yellow "M" on the front. Used by Boatship's special
## (cola spill). Origin is at the cup's centre; local +Y is up, front is -Z.
##
## task-19: the materials + meshes are shared session-wide (warm_up() builds
## them at load) instead of 3 new materials + 3 new meshes per cup; the yellow
## "M" Label3D's glyphs are pre-rasterised by fx_warmup.gd's off-screen draw.
##

const CUP_HEIGHT := 0.13
const BODY_TOP_R := 0.045
const BODY_BOTTOM_R := 0.031

static var _mat_body: StandardMaterial3D = null
static var _mat_lid: StandardMaterial3D = null
static var _mat_straw: StandardMaterial3D = null
static var _mesh_body: CylinderMesh = null
static var _mesh_lid: CylinderMesh = null
static var _mesh_straw: CylinderMesh = null


## Pre-build the shared cup materials + meshes during loading / match start.
static func warm_up() -> void:
	if _mat_body != null:
		return
	_mat_body = StandardMaterial3D.new()
	_mat_body.albedo_color = Color(0.96, 0.96, 0.95)
	_mat_body.roughness = 0.55

	_mat_lid = StandardMaterial3D.new()
	_mat_lid.albedo_color = Color(0.90, 0.90, 0.90)
	_mat_lid.roughness = 0.45

	_mat_straw = StandardMaterial3D.new()
	_mat_straw.albedo_color = Color(0.92, 0.92, 0.92)
	_mat_straw.roughness = 0.35

	_mesh_body = CylinderMesh.new()
	_mesh_body.top_radius = BODY_TOP_R
	_mesh_body.bottom_radius = BODY_BOTTOM_R
	_mesh_body.height = CUP_HEIGHT
	_mesh_body.radial_segments = 20
	_mesh_body.rings = 4

	_mesh_lid = CylinderMesh.new()
	_mesh_lid.top_radius = 0.047
	_mesh_lid.bottom_radius = 0.043
	_mesh_lid.height = 0.016
	_mesh_lid.radial_segments = 20
	_mesh_lid.rings = 1

	_mesh_straw = CylinderMesh.new()
	_mesh_straw.top_radius = 0.0045
	_mesh_straw.bottom_radius = 0.0045
	_mesh_straw.height = 0.12
	_mesh_straw.radial_segments = 8
	_mesh_straw.rings = 1


## One drawn cup for the central first-draw warm-up (fx_warmup.gd): builds the
## real visual (shared materials/meshes + the Label3D glyphs) with no gameplay
## side effects.
static func warmup_preview(parent: Node3D) -> Node3D:
	warm_up()
	var c: Node3D = new()
	c.name = "McCupPreview"
	parent.add_child(c)
	return c


func _ready() -> void:
	warm_up()
	var body_inst := MeshInstance3D.new()
	body_inst.name = "Body"
	body_inst.mesh = _mesh_body
	body_inst.material_override = _mat_body
	add_child(body_inst)

	var lid_inst := MeshInstance3D.new()
	lid_inst.name = "Lid"
	lid_inst.mesh = _mesh_lid
	lid_inst.material_override = _mat_lid
	lid_inst.position = Vector3(0.0, CUP_HEIGHT * 0.5 + 0.006, 0.0)
	add_child(lid_inst)

	var straw_inst := MeshInstance3D.new()
	straw_inst.name = "Straw"
	straw_inst.mesh = _mesh_straw
	straw_inst.material_override = _mat_straw
	straw_inst.position = Vector3(0.012, CUP_HEIGHT * 0.5 + 0.055, 0.0)
	straw_inst.rotation = Vector3(0.0, 0.0, -0.28)
	add_child(straw_inst)

	# Yellow "M" on the front of the cup.
	var m_label := Label3D.new()
	m_label.name = "M"
	m_label.text = "M"
	m_label.font_size = 96
	m_label.pixel_size = 0.00062
	m_label.outline_size = 0
	m_label.modulate = Color(1.0, 0.80, 0.06)
	m_label.shaded = false
	m_label.double_sided = true
	m_label.position = Vector3(0.0, 0.002, -0.0445)
	m_label.rotation = Vector3(0.0, PI, 0.0)
	add_child(m_label)
