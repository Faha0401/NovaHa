extends Node3D
##
## A beer can thrown by Yoga's normal attack. Flies straight, tumbles, damages
## destructible shards it touches and punts kickable props (the basketball),
## then frees itself.
##
## `size_multiplier` is random (4x - 6x) while Yoga is drunk; the model root
## is scaled and the hit radius grows with it. Damage stays constant.
##

@export var speed: float = 14.0
@export var damage: float = 60.0
@export var hit_radius: float = 0.55
@export var lifetime: float = 1.6
@export var tumble_speed: float = 11.0
@export var base_scale: float = 0.075
## Set on copies spawned on other clients to mirror Yoga's throw: the copy
## only flies, it never deals damage or kicks anything.
var cosmetic: bool = false

var _velocity: Vector3 = Vector3.ZERO
var _time_left: float = 0.0
var _hit_radius: float = 0.55


func _ready() -> void:
	scale = Vector3.ONE * base_scale
	set_physics_process(false)


## Launch the can. `size_multiplier` 1.0 = normal, 0.6-4.0 while drunk.
func launch(direction: Vector3, size_multiplier: float = 1.0) -> void:
	var mult: float = clampf(size_multiplier, 0.05, 8.0)
	var dir := direction.normalized()
	if dir.length() < 0.001:
		dir = Vector3.FORWARD
	_velocity = dir.normalized() * speed
	_time_left = lifetime
	scale = Vector3.ONE * base_scale * mult
	_hit_radius = hit_radius * mult
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	_time_left -= delta
	global_position += _velocity * delta
	rotate_object_local(Vector3.RIGHT, tumble_speed * delta)
	if not cosmetic:
		WorldDamage.hit(self, global_position, _hit_radius, damage, "yoga_beer")
		var dir := _velocity.normalized()
		for body in get_tree().get_nodes_in_group("kickable"):
			if body is Node3D and body.has_method("kick"):
				var pos: Vector3 = (body as Node3D).global_position
				var off := pos - global_position
				if Vector2(off.x, off.z).length() <= _hit_radius and absf(off.y) <= 1.2:
					body.kick(dir, 1.0)
	if _time_left <= 0.0:
		queue_free()
