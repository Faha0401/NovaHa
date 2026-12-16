extends Node3D
##
## A wooden cross thrown by John Ma's special (and during his ultimate).
## Flies straight, damages destructible shards it touches and punts kickable
## props (the basketball) out of the way, then frees itself.
##

@export var speed: float = 13.0
@export var damage: float = 60.0
@export var hit_radius: float = 0.6
@export var lifetime: float = 1.4
@export var tumble_speed: float = 10.0
## Set on copies spawned on other clients to mirror another player's throw:
## the copy only flies/kicks nothing, it never deals damage.
var cosmetic: bool = false

var _velocity: Vector3 = Vector3.ZERO
var _time_left: float = 0.0


func _ready() -> void:
	set_physics_process(false)


func launch(direction: Vector3) -> void:
	# The controller aims the throw at the cursor, including the vertical part,
	# so the cross can be sent at something above or below eye level.
	var dir := direction.normalized()
	if dir.length() < 0.001:
		dir = Vector3.FORWARD
	dir = dir.normalized()
	_velocity = dir * speed
	_time_left = lifetime
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	_time_left -= delta
	global_position += _velocity * delta
	rotate_object_local(Vector3.RIGHT, tumble_speed * delta)
	if not cosmetic:
		WorldDamage.hit(self, global_position, hit_radius, damage, "john_cross")
		var dir := _velocity.normalized()
		for body in get_tree().get_nodes_in_group("kickable"):
			if body is Node3D and body.has_method("kick"):
				var pos: Vector3 = (body as Node3D).global_position
				var off := pos - global_position
				if Vector2(off.x, off.z).length() <= hit_radius and absf(off.y) <= 1.2:
					body.kick(dir, 1.0)
	if _time_left <= 0.0:
		queue_free()
