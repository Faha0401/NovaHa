extends Node3D
##
## The police car the special calls in.
##
## Deliberately dumb: it drives in a straight line along the heading it was
## launched with and deletes itself once it has covered its distance. There is
## no steering and no homing - "undodgeable" is a speed choice, not an AI.
## At 34 m/s it crosses 45 m in 1.3 s, which is faster than a 6.5 m/s sprint.
##
## The heading is Cyt's facing at the moment of the cast (the caller passes it),
## not the camera's, so the car goes where the character points.

## Metres per second. The one number to turn if it needs to be more or less
## dodgable; everything else is presentation.
@export var speed: float = 34.0
## How far it travels before it disappears, in metres.
@export var travel_distance: float = 45.0
## How long the car ends up being, in metres. Tripo picks its own export scale,
## so the car is normalised from its own bounds on spawn instead of trusting it.
@export var target_length: float = 3.8
## Tripo/Mixamo exports face +Z; Godot forward is -Z.
@export var model_faces_positive_z: bool = true

@export_group("Damage")
## Radius around the car that hits destructible shards along its path.
@export var hit_radius: float = 1.0
## Damage applied every physics frame to destructibles in range.
@export var hit_damage: float = 500.0

var _direction: Vector3 = Vector3.FORWARD
var _travelled: float = 0.0
var _launched: bool = false
## Set on copies spawned on other clients to mirror Cyt's special: the copy
## only drives, it never deals damage.
var cosmetic: bool = false
## Hit action id (backlog §3): one id per car, so the host can sweep the car's
## path (holder-reported segments) and damage each target at most once.
var _action_id: int = 0

@onready var _model: Node3D = $Model


func _ready() -> void:
	_model.rotation.y = PI if model_faces_positive_z else 0.0
	_fit_model()


## Starts the drive. `direction` is a world-space heading, normally Cyt's
## facing at the moment the special was cast.
func launch(direction: Vector3) -> void:
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length_squared() < 0.0001:
		flat = Vector3.FORWARD
	_direction = flat.normalized()
	# Body forward is -Z, so this is the yaw that points -Z along _direction.
	rotation.y = atan2(-_direction.x, -_direction.z)
	_travelled = 0.0
	_launched = true
	_action_id = 0 if cosmetic else _next_action_id()
	# The siren/engine sound belongs to the car itself (positioned at the car,
	# not at Cyt); it keeps ringing at the spawn spot after the car drives on.
	Sfx.play_at("sfx_police_car_launch", global_position + Vector3(0.0, 1.0, 0.0),
		-3.0, 1.0, 12.0, 60.0)


func _physics_process(delta: float) -> void:
	if not _launched:
		return
	var step := speed * delta
	var prev: Vector3 = global_position
	global_position += _direction * step
	_travelled += step
	_damage_along_path(prev)
	if _travelled >= travel_distance:
		_sweep_end()
		queue_free()


func _damage_along_path(prev: Vector3) -> void:
	if cosmetic:
		return
	var cur_center: Vector3 = global_position + Vector3(0.0, 1.0, 0.0)
	# World damage stays the per-frame sphere; player damage is the swept
	# segment of the car centre (prev -> now) reported to the host.
	WorldDamage.hit(self, cur_center, hit_radius, hit_damage)
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_sweep_hit"):
		gm.call("local_sweep_hit", prev + Vector3(0.0, 1.0, 0.0), cur_center, hit_radius, hit_damage, "police_car", _action_id)


func _next_action_id() -> int:
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("next_action_id"):
		return int(gm.call("next_action_id"))
	return 0


func _sweep_end() -> void:
	if cosmetic or _action_id <= 0:
		return
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_sweep_end"):
		gm.call("local_sweep_end", _action_id)


## Scales the model so it is `target_length` long and sits on the ground.
func _fit_model() -> void:
	var bounds := _model_bounds()
	if bounds.size.length_squared() < 0.000001:
		return
	var longest := maxf(bounds.size.x, maxf(bounds.size.y, bounds.size.z))
	if longest <= 0.001:
		return
	_model.scale = Vector3.ONE * (target_length / longest)
	# Re-measure at the new scale and drop the car onto y = 0.
	var scaled := _model_bounds()
	_model.position.y -= scaled.position.y


func _model_bounds() -> AABB:
	var result := AABB()
	var first := true
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		var world := mesh_instance.global_transform * mesh_instance.get_aabb()
		result = world if first else result.merge(world)
		first = false
	return result
