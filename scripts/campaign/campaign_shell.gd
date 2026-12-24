## Hostile tank shell (campaign stage 1-3). Flies straight from the muzzle to
## the player's feet position at fire time; explodes on arrival (or when it
## would hit the ground) hurting the player and the world.
extends Node3D

const MissileScript := preload("res://scripts/characters/dustin_missile.gd")
const WorldDamageScript := preload("res://scripts/world/world_damage.gd")

var _runner: Node = null
var _owner: Node = null
var _from: Vector3 = Vector3.ZERO
var _target: Vector3 = Vector3.ZERO
var _dir: Vector3 = Vector3.FORWARD
var _dist: float = 1.0
var _travelled: float = 0.0
var _speed: float = 14.0
var _radius: float = 2.6
var _player_damage: float = 30.0
var _world_damage: float = 120.0
var _exploded: bool = false
var _view: MeshInstance3D = null


func launch(p_runner: Node, p_owner: Node, p_from: Vector3, p_target: Vector3, p_speed: float, p_radius: float, p_player_damage: float, p_world_damage: float, p_source: Node) -> void:
	_runner = p_runner
	_owner = p_owner
	_source = p_source
	_from = p_from
	_target = p_target
	_speed = maxf(1.0, p_speed)
	_radius = p_radius
	_player_damage = p_player_damage
	_world_damage = p_world_damage
	_dir = _target - _from
	_dist = maxf(0.5, _dir.length())
	_dir = _dir / _dist
	global_position = _from


var _source: Node = null


func _ready() -> void:
	# Small dark shell ball.
	var mesh := SphereMesh.new()
	mesh.radius = 0.16
	mesh.height = 0.32
	mesh.radial_segments = 10
	mesh.rings = 6
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.15, 0.14)
	mat.roughness = 0.8
	mesh.material = mat
	_view = MeshInstance3D.new()
	_view.mesh = mesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(_view)


func _physics_process(delta: float) -> void:
	if _exploded:
		return
	_travelled += _speed * delta
	if _travelled >= _dist:
		global_position = _target
		_explode()
		return
	global_position = _from + _dir * _travelled


func _explode() -> void:
	if _exploded:
		return
	_exploded = true
	var c := global_position
	MissileScript.spawn_explosion(self, c, _radius)
	Sfx.play_at("sfx_fulk_slam_impact", c, 2.4, 1.0, 10.0, 45.0)
	WorldDamageScript.hit(_source, c + Vector3(0.0, 0.5, 0.0), _radius, _world_damage, "")
	if _runner != null and is_instance_valid(_runner):
		_runner.call("hit_player_at", _player_damage, c, _radius, 2.5)
		_runner.call("shake", 0.22, 0.35)
	queue_free()
