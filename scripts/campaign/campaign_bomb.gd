## Demolition Charge bomb (campaign tree node "demolition_charge", F key).
## Travels a Bézier arc from the player's shoulder to the cursor target, waits
## for the fuse, then explodes (world + enemies). With Cluster Bombs it spawns
## two delayed bomblets around the blast.
extends Node3D

const MissileScript := preload("res://scripts/characters/dustin_missile.gd")
const WorldDamageScript := preload("res://scripts/world/world_damage.gd")

var _runner: Node = null
var _player: Node3D = null
var _from: Vector3 = Vector3.ZERO
var _target: Vector3 = Vector3.ZERO
var _ctrl: Vector3 = Vector3.ZERO
var _arc_time: float = 0.0
var _t: float = 0.0
var _fuse: float = 0.0
var _phase: int = 0
var _radius: float = 5.0
var _world_damage: float = 240.0
var _enemy_damage: float = 80.0
var _cluster: bool = false
var _cluster_count: int = 2
var _cluster_offset: float = 2.0
var _cluster_radius: float = 2.5
var _cluster_world: float = 120.0
var _cluster_enemy: float = 40.0
var _cluster_fuse: float = 0.35
var _pulse: float = 0.0
var _view: MeshInstance3D = null


func launch(p_runner: Node, p_player: Node3D, p_from: Vector3, p_target: Vector3, arc_time: float, fuse: float, radius: float, world_damage: float, enemy_damage: float, cluster: bool, cfg: Dictionary = {}) -> void:
	_runner = p_runner
	_player = p_player
	_from = p_from
	_target = p_target
	_arc_time = maxf(0.0, arc_time)
	_fuse = maxf(0.01, fuse)
	_radius = radius
	_world_damage = world_damage
	_enemy_damage = enemy_damage
	_cluster = cluster
	if not cfg.is_empty():
		_cluster_count = clampi(int(cfg.get("cluster_count", _cluster_count)), 0, 8)
		_cluster_offset = float(cfg.get("cluster_offset", _cluster_offset))
		_cluster_radius = float(cfg.get("cluster_radius", _cluster_radius))
		_cluster_world = float(cfg.get("cluster_world_damage", _cluster_world))
		_cluster_enemy = float(cfg.get("cluster_enemy_damage", _cluster_enemy))
		_cluster_fuse = float(cfg.get("cluster_fuse", _cluster_fuse))
	var flat := Vector3(_target.x - _from.x, 0.0, _target.z - _from.z)
	var dist := flat.length()
	var mid := (_from + _target) * 0.5
	_ctrl = mid + Vector3(0.0, 1.6 + dist * 0.18, 0.0)
	global_position = _from
	add_to_group("campaign_bomb")
	if _arc_time <= 0.0:
		_phase = 1
		global_position = _target


func _ready() -> void:
	var mesh := SphereMesh.new()
	mesh.radius = 0.16
	mesh.height = 0.32
	mesh.radial_segments = 12
	mesh.rings = 6
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.26, 0.36, 0.24)
	mat.roughness = 0.7
	mesh.material = mat
	_view = MeshInstance3D.new()
	_view.mesh = mesh
	add_child(_view)


func _physics_process(delta: float) -> void:
	if _phase == 0:
		_t += delta
		var u := clampf(_t / _arc_time, 0.0, 1.0)
		var inv := 1.0 - u
		global_position = _from * (inv * inv) + _ctrl * (2.0 * inv * u) + _target * (u * u)
		if u >= 1.0:
			_phase = 1
			global_position = _target
		return
	_fuse -= delta
	_pulse += delta
	if _view != null:
		var s := 1.0 + 0.25 * absf(sin(_pulse * 16.0 + float(_fuse) * 24.0))
		_view.scale = Vector3.ONE * s
	if _fuse <= 0.0:
		_explode()


func _explode() -> void:
	var c := global_position
	MissileScript.spawn_explosion(self, c, _radius)
	WorldDamageScript.hit(_player, c + Vector3(0.0, 0.5, 0.0), _radius, _world_damage, "campaign_bomb")
	if _runner != null and is_instance_valid(_runner):
		_runner.call("hit_enemies", c + Vector3(0.0, 0.5, 0.0), _radius, _enemy_damage, "campaign_bomb", true)
		_runner.call("shake", 0.35, 0.55)
	Sfx.play_at("sfx_fulk_slam_impact", c, 2.6, 1.0, 10.0, 45.0)
	if _cluster and _runner != null and is_instance_valid(_runner):
		var n: int = maxi(1, _cluster_count)
		for i in range(n):
			var ang := TAU * float(i) / float(n)
			var off := Vector3(cos(ang), 0.0, sin(ang)) * _cluster_offset
			if n == 1:
				off = Vector3.ZERO
			var b: Node3D = (get_script() as GDScript).new()
			_runner.add_child(b)
			b.call("launch", _runner, _player, c + off + Vector3(0.0, 0.4, 0.0),
				c + off, 0.0, _cluster_fuse, _cluster_radius, _cluster_world, _cluster_enemy, false)
	queue_free()
