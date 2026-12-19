extends Node3D
##
## Cola spilled by Boatship's special (McDonald's cup). A brown, glossy puddle
## that stays on the ground for `lifetime` seconds; any other player stepping
## into it gets blinded: a strong brown filter (`player_controller.apply_blind`)
## for `blind_time` seconds. Works on every peer: the caster spawns the real
## puddle locally and mirrors a cosmetic copy to the others, and each copy
## blinds whichever local player steps into it.
##

const BalanceScript := preload("res://autoload/balance.gd")

@export var radius: float = 1.5
@export var lifetime: float = 3.0
@export var blind_time: float = 2.5
## Set by the caster (diagnostics only); the cola blinds every player who
## steps into it, including the one who spilled it.
var caster: Node = null
var cosmetic: bool = false

const BLOB_COUNT := 7
const FADE_TIME := 0.45
const CHECK_INTERVAL := 0.10

static var _shared_mesh: SphereMesh = null
static var _shared_mat: StandardMaterial3D = null
static var _shared_rim_mat: StandardMaterial3D = null

var _age: float = 0.0
var _check_accum: float = 0.0
var _visual: Node3D = null
var _base_scale: float = 1.0


func _ready() -> void:
	# radius is rolled per puddle by the caster, so only the fixed timings are
	# taken from the balance file here.
	BalanceScript.apply_if_default(self, "lifetime", "boatship.cola_duration")
	BalanceScript.apply_if_default(self, "blind_time", "boatship.cola_blind")
	_ensure_shared()
	_build_visual()
	set_physics_process(true)


static func _ensure_shared() -> void:
	if _shared_mesh == null:
		var mesh := SphereMesh.new()
		mesh.radius = 0.5
		mesh.height = 1.0
		mesh.radial_segments = 14
		mesh.rings = 6
		_shared_mesh = mesh
	if _shared_mat == null:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.20, 0.095, 0.030, 0.90)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.roughness = 0.08
		mat.metallic = 0.15
		mat.metallic_specular = 0.9
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_shared_mat = mat
	if _shared_rim_mat == null:
		var rim := StandardMaterial3D.new()
		rim.albedo_color = Color(0.42, 0.23, 0.08, 0.55)
		rim.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		rim.roughness = 0.2
		rim.cull_mode = BaseMaterial3D.CULL_DISABLED
		_shared_rim_mat = rim


## Pre-build the shared puddle mesh + the two alpha materials at load / match
## start (task-19: the first drawn cola puddle used to compile both shaders on
## Web mid-fight).
static func warm_up() -> void:
	_ensure_shared()


## One drawn, inert puddle for the central first-draw warm-up (fx_warmup.gd).
## A real (cosmetic) puddle node so the exact blobs + rim materials are drawn;
## blind_time 0 and the warm-up stage far from the playfield keep it harmless.
static func warmup_preview(parent: Node3D) -> Node3D:
	_ensure_shared()
	var p: Node3D = new()
	p.name = "ColaSpillPreview"
	p.set("cosmetic", true)
	p.set("radius", 0.9)
	p.set("lifetime", 60.0)
	p.set("blind_time", 0.0)
	parent.add_child(p)
	return p


func _build_visual() -> void:
	_visual = Node3D.new()
	_visual.name = "Cola"
	add_child(_visual)
	# Deterministic blob layout (a main body + lobes around it) so the puddle
	# has an organic, uneven edge without any random cost per frame.
	var lobes: Array = [
		[Vector2(0.0, 0.0), 1.00],
		[Vector2(0.62, 0.18), 0.62],
		[Vector2(-0.58, 0.32), 0.58],
		[Vector2(0.22, -0.62), 0.66],
		[Vector2(-0.36, -0.52), 0.50],
		[Vector2(0.78, -0.34), 0.44],
		[Vector2(-0.82, -0.10), 0.38],
	]
	var count: int = mini(lobes.size(), BLOB_COUNT)
	for i in count:
		var off: Vector2 = lobes[i][0]
		var sc: float = float(lobes[i][1]) * radius
		var blob := MeshInstance3D.new()
		blob.mesh = _shared_mesh
		blob.material_override = _shared_mat
		blob.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		blob.position = Vector3(off.x * radius * 0.72, 0.012 + 0.004 * (i % 2), off.y * radius * 0.72)
		blob.scale = Vector3(sc * 2.0, 0.018 + 0.006 * (i % 3), sc * 2.0)
		_visual.add_child(blob)
		# a lighter, thinner rim under the main body for depth
		if i <= 2:
			var rim := MeshInstance3D.new()
			rim.mesh = _shared_mesh
			rim.material_override = _shared_rim_mat
			rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			rim.position = Vector3(off.x * radius * 0.72, 0.006, off.y * radius * 0.72)
			rim.scale = Vector3(sc * 2.18, 0.010, sc * 2.18)
			_visual.add_child(rim)


func _physics_process(delta: float) -> void:
	_age += delta
	_check_accum += delta
	if _check_accum >= CHECK_INTERVAL:
		_check_accum = 0.0
		_check_blind()
	if _age >= lifetime - FADE_TIME and _visual != null:
		var u: float = clampf((lifetime - _age) / FADE_TIME, 0.0, 1.0)
		_visual.scale = Vector3(1.0, 1.0, 1.0) * (0.25 + 0.75 * u) * _base_scale
	if _age >= lifetime:
		queue_free()


func _check_blind() -> void:
	var tree := get_tree()
	if tree == null:
		return
	var r2: float = radius * radius
	for node in tree.get_nodes_in_group("playable"):
		if not (node is Node3D):
			continue
		var n := node as Node3D
		if not n.has_method("apply_blind"):
			continue
		var off := n.global_position - global_position
		if off.y < -1.2 or off.y > 2.2:
			continue
		var dxz := Vector2(off.x, off.z)
		if dxz.length_squared() <= r2:
			n.call("apply_blind", blind_time)
