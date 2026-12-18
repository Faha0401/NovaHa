extends RefCounted
## Distance-based stride shared by the local body and interpolated avatars.
## Sample the actual floor only on a footfall; no per-step network packets.
var _previous := Vector3.INF
var _travel := 0.0
var _last := 0
var _rng := RandomNumberGenerator.new()


func advance(actor: Node3D, delta: float, moving: bool) -> void:
	var pos := actor.global_position
	var offset := pos - _previous
	_previous = pos
	var distance := Vector2(offset.x, offset.z).length()
	if not moving or distance > maxf(0.4, 10.0 * delta) or absf(offset.y) > 0.35:
		_travel = 0.0
		return
	_travel += distance
	var speed := distance / maxf(delta, 0.001)
	var stride := clampf(0.78 + speed * 0.11, 0.85, 1.65)
	if _travel < stride:
		return
	_travel = fmod(_travel, stride)
	var ray := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.2, pos + Vector3.DOWN * 0.16, 17)
	var hit := actor.get_world_3d().direct_space_state.intersect_ray(ray)
	if hit.is_empty():
		return
	var floor_node := hit.collider as Node
	var grass := floor_node != null and floor_node.is_in_group("grass_surface")
	var variant := _rng.randi_range(1, 4 if _last == 0 else 3)
	if _last > 0 and variant >= _last:
		variant += 1
	_last = variant
	var sound := "sfx_step_%s_%d" % ["grass" if grass else "concrete", variant]
	Sfx.play_at(sound, pos, -7.0 if speed < 4.0 else -5.0, _rng.randf_range(0.95, 1.05), 4.5, 17.0)
