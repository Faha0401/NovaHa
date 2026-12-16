extends RigidBody3D
##
## Kickable basketball. Unlike the breakable props this body is NOT in the
## "destructible" group: it never shatters, it just bounces around. The player
## calls `kick()` when walking into it or when the wheel slam lands nearby.

@export var kick_speed: float = 5.0   # horizontal speed of a full-strength kick (m/s)
@export var kick_lift: float = 0.9    # upward speed added by a kick (m/s)
@export var kick_spin: float = 5.0    # backspin torque (rad/s)
@export var kick_cooldown: float = 0.15  # seconds between kicks

var _cooldown: float = 0.0


func _ready() -> void:
	add_to_group("kickable")


func _physics_process(delta: float) -> void:
	if _cooldown > 0.0:
		_cooldown -= delta


## Kick the ball in `direction` (only the horizontal part is used).
## `strength` scales the impulse; the slam uses 1.4, walking uses 1.0.
func kick(direction: Vector3, strength: float = 1.0) -> void:
	if _cooldown > 0.0 or not is_inside_tree():
		return
	var dir := Vector3(direction.x, 0.0, direction.z)
	if dir.length_squared() < 0.0001:
		return
	dir = dir.normalized()
	var power: float = kick_speed * strength
	apply_central_impulse((dir * power + Vector3.UP * kick_lift * strength) * mass)
	# A little rolling spin so the ball does not slide flat.
	apply_torque_impulse(Vector3.UP.cross(dir) * mass * kick_spin * strength)
	_cooldown = kick_cooldown
