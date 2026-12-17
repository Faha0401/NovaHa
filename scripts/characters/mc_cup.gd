extends Node3D
##
## Simple McDonald's-style soda cup built from primitives: white tapered cup,
## white lid, straw and a yellow "M" on the front. Used by Boatship's special
## (cola spill). Origin is at the cup's centre; local +Y is up, front is -Z.
##

const CUP_HEIGHT := 0.13
const BODY_TOP_R := 0.045
const BODY_BOTTOM_R := 0.031


func _ready() -> void:
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.96, 0.96, 0.95)
	white.roughness = 0.55

	var lid_mat := StandardMaterial3D.new()
	lid_mat.albedo_color = Color(0.90, 0.90, 0.90)
	lid_mat.roughness = 0.45

	var straw_mat := StandardMaterial3D.new()
	straw_mat.albedo_color = Color(0.92, 0.92, 0.92)
	straw_mat.roughness = 0.35

	var body := CylinderMesh.new()
	body.top_radius = BODY_TOP_R
	body.bottom_radius = BODY_BOTTOM_R
	body.height = CUP_HEIGHT
	body.radial_segments = 20
	body.rings = 4
	var body_inst := MeshInstance3D.new()
	body_inst.name = "Body"
	body_inst.mesh = body
	body_inst.material_override = white
	add_child(body_inst)

	var lid := CylinderMesh.new()
	lid.top_radius = 0.047
	lid.bottom_radius = 0.043
	lid.height = 0.016
	lid.radial_segments = 20
	lid.rings = 1
	var lid_inst := MeshInstance3D.new()
	lid_inst.name = "Lid"
	lid_inst.mesh = lid
	lid_inst.material_override = lid_mat
	lid_inst.position = Vector3(0.0, CUP_HEIGHT * 0.5 + 0.006, 0.0)
	add_child(lid_inst)

	var straw := CylinderMesh.new()
	straw.top_radius = 0.0045
	straw.bottom_radius = 0.0045
	straw.height = 0.12
	straw.radial_segments = 8
	straw.rings = 1
	var straw_inst := MeshInstance3D.new()
	straw_inst.name = "Straw"
	straw_inst.mesh = straw
	straw_inst.material_override = straw_mat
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
