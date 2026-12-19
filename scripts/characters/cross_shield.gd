extends Node3D
##
## John Ma's special: a ring of wooden crosses pinned around him for a few
## seconds. Each cross cuts through destructible shards in reach (damage_at) and
## punts kickable props (the basketball) out of the way; the ring slowly orbits
## the holder. The controller spawns one and only lets one be active at a time.
##

const BalanceScript := preload("res://autoload/balance.gd")

@export var duration: float = 5.0
@export var radius: float = 1.15
@export var cross_count: int = 5
@export var hit_radius: float = 0.55
@export var damage: float = 40.0
@export var spin_speed: float = 1.15

var holder: Node3D = null
## Set on copies spawned on other clients to mirror John's shield: purely
## visual, never cuts/damages and never joins the "john_shield" group.
var cosmetic: bool = false

const WOOD := Color(0.46, 0.31, 0.17)
const WOOD_DARK := Color(0.28, 0.18, 0.10)
const GROW_TIME := 0.18
const FADE_TIME := 0.3

var _time: float = 0.0
var _crosses: Array[Node3D] = []
## PvP: every blocked attack consumes one cross (spec answer 3). Consumed
## crosses are hidden from the end of the ring.
var _consumed: int = 0


## Called by GameMode when this shield blocks an incoming attack.
func consume_one() -> void:
	_consumed = mini(_consumed + 1, _crosses.size())


func _ready() -> void:
	BalanceScript.apply_exports(self, "john.shield")
	BalanceScript.apply_if_default(self, "duration", "john.shield_duration")
	BalanceScript.apply_if_default(self, "radius", "john.shield_radius")
	if not cosmetic:
		add_to_group("john_shield")
	for i in cross_count:
		var c := _make_cross(0.55)
		add_child(c)
		_crosses.append(c)


func _physics_process(delta: float) -> void:
	if holder == null or not is_instance_valid(holder):
		queue_free()
		return
	_time += delta
	if _time >= duration:
		queue_free()
		return
	var base: Vector3 = holder.global_position
	var yaw0: float = _time * spin_speed
	var grow: float = clampf(_time / GROW_TIME, 0.0, 1.0)
	var fade: float = clampf((duration - _time) / FADE_TIME, 0.0, 1.0)
	var size_factor: float = 0.55 + 0.45 * minf(grow, fade)
	var alive_crosses := _crosses.size() - _consumed
	for i in _crosses.size():
		var c: Node3D = _crosses[i]
		if i >= alive_crosses:
			c.visible = false
			continue
		var ang: float = yaw0 + TAU * float(i) / float(maxi(1, alive_crosses))
		var pos := base + Vector3(cos(ang) * radius, 0.95 + 0.10 * sin(_time * 2.6 + float(i)), sin(ang) * radius)
		c.global_position = pos
		c.rotation = Vector3(0.22 * sin(_time * 1.8 + float(i)), ang + PI * 0.5, 0.0)
		c.scale = Vector3.ONE * size_factor
		c.visible = fade > 0.02
		if grow >= 1.0 and fade >= 0.3 and not cosmetic:
			_cut(pos)


func _cut(pos: Vector3) -> void:
	WorldDamage.hit(self, pos, hit_radius, damage, "john_shield")
	var dir := Vector3(pos.x - global_position.x, 0.0, pos.z - global_position.z)
	if dir.length() < 0.01:
		dir = Vector3.FORWARD
	dir = dir.normalized()
	for body in get_tree().get_nodes_in_group("kickable"):
		if body is Node3D and body.has_method("kick"):
			var bp: Vector3 = (body as Node3D).global_position
			var off := bp - pos
			if Vector2(off.x, off.z).length() <= hit_radius + 0.3 and absf(off.y) <= 1.4:
				body.kick(dir, 1.2)


## One wood material + one pair of box meshes for all crosses/shields in the
## session. Creating 5 new materials per cast meant 5 new GPU resources on Web.
static var _wood_mat: StandardMaterial3D = null
static var _mesh_cache: Dictionary = {}
## Standing cross height the controller spawns (pre-warmed by warm_up).
const CROSS_HEIGHT := 0.55


## Pre-build the shared wood material + box meshes during loading / match
## start so the first shield never allocates GPU resources mid-fight.
static func warm_up() -> void:
	if _wood_mat == null:
		_wood_mat = _build_wood_mat()
	_get_box_meshes(CROSS_HEIGHT)


## One drawn, inert shield for the central first-draw warm-up (fx_warmup.gd):
## a cosmetic shield around a dummy holder (so it never expires); cosmetic
## skips the "john_shield" group and the damage cuts.
static func warmup_preview(parent: Node3D) -> Node3D:
	warm_up()
	var root := Node3D.new()
	root.name = "CrossShieldPreview"
	var holder := Node3D.new()
	holder.name = "Holder"
	root.add_child(holder)
	var p: Node3D = new()
	p.name = "Shield"
	p.set("cosmetic", true)
	p.set("duration", 60.0)
	p.set("radius", 0.55)
	p.set("holder", holder)
	root.add_child(p)
	parent.add_child(root)
	return root


static func _build_wood_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = WOOD
	m.roughness = 0.9
	return m


static func _get_box_meshes(height: float) -> Array:
	var key := "%.4f" % height
	var meshes: Array = _mesh_cache.get(key, [])
	if meshes.is_empty():
		var bv := BoxMesh.new()
		bv.size = Vector3(height * 0.085, height, maxf(height * 0.07, 0.045))
		var bh := BoxMesh.new()
		bh.size = Vector3(height * 0.44, height * 0.085, maxf(height * 0.07, 0.045))
		meshes = [bv, bh]
		_mesh_cache[key] = meshes
	return meshes


func _make_cross(height: float) -> Node3D:
	var root := Node3D.new()
	if _wood_mat == null:
		_wood_mat = _build_wood_mat()
	var meshes: Array = _get_box_meshes(height)
	var vertical := MeshInstance3D.new()
	vertical.mesh = meshes[0]
	vertical.material_override = _wood_mat
	root.add_child(vertical)
	var horizontal := MeshInstance3D.new()
	horizontal.mesh = meshes[1]
	horizontal.position = Vector3(0.0, height * 0.26, 0.0)
	horizontal.material_override = _wood_mat
	root.add_child(horizontal)
	return root
