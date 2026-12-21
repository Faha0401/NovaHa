extends Node3D
##
## A banana thrown by Banana Man's normal attack. Flies straight, tumbles,
## damages destructibles it touches and punts kickable props, then frees
## itself. Uses the same swept hit report as the comb so fast bananas cannot
## tunnel through players.
##

const BalanceScript := preload("res://autoload/balance.gd")
const MODEL_PATH := "res://assets/models/characters/Banana Man/Banana.glb"
const VISUAL_SCALE := 0.075

@export var speed: float = 17.0
@export var damage: float = 45.0
@export var hit_radius: float = 0.55
@export var lifetime: float = 1.4
@export var tumble_speed: float = 11.0
## Set on copies spawned on other clients to mirror another player's throw:
## the copy only flies, it never deals damage or kicks.
var cosmetic: bool = false

var _velocity: Vector3 = Vector3.ZERO
var _time_left: float = 0.0
var _action_id: int = 0
var _visual: Node3D = null


func _ready() -> void:
	BalanceScript.apply_exports(self, "banana.throw")
	damage = BalanceScript.num("banana.damage", damage)
	_build_visual()
	set_physics_process(false)


func _build_visual() -> void:
	if not ResourceLoader.exists(MODEL_PATH):
		return
	var packed := load(MODEL_PATH) as PackedScene
	if packed == null:
		return
	var mdl := packed.instantiate() as Node3D
	if mdl == null:
		return
	var bounds := _bounds_of(mdl)
	mdl.position = -bounds.get_center()
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	_visual.add_child(mdl)
	_visual.scale = Vector3.ONE * VISUAL_SCALE
	# Tilt the banana so it flies as a slanted arc, not lying flat.
	_visual.rotation = Vector3(0.35, 0.0, 0.55)


func _bounds_of(root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var stack: Array = [[root, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var node: Node3D = item[0]
		var xf: Transform3D = item[1]
		if node != root:
			xf = xf * node.transform
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			if mi.mesh != null:
				var box: AABB = xf * mi.get_aabb()
				if first:
					out = box
					first = false
				else:
					out = out.merge(box)
		for child in node.get_children():
			if child is Node3D:
				stack.append([child, xf])
	return out


func launch(direction: Vector3) -> void:
	var dir := direction.normalized()
	if dir.length() < 0.001:
		dir = Vector3.FORWARD
	_velocity = dir.normalized() * speed
	_time_left = lifetime
	_action_id = 0 if cosmetic else _next_action_id()
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	_time_left -= delta
	var prev := global_position
	global_position += _velocity * delta
	if _visual != null:
		_visual.rotate_object_local(Vector3.RIGHT, tumble_speed * delta)
	if not cosmetic:
		WorldDamage.hit(self, global_position, hit_radius, damage, "banana_throw")
		_sweep(prev, global_position)
		var dir := _velocity.normalized()
		for body in get_tree().get_nodes_in_group("kickable"):
			if body is Node3D and body.has_method("kick"):
				var pos: Vector3 = (body as Node3D).global_position
				var off := pos - global_position
				if Vector2(off.x, off.z).length() <= hit_radius and absf(off.y) <= 1.2:
					body.kick(dir, 0.8)
	if _time_left <= 0.0:
		_sweep_end()
		queue_free()


func _next_action_id() -> int:
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("next_action_id"):
		return int(gm.call("next_action_id"))
	return 0


func _sweep(prev: Vector3, cur: Vector3) -> void:
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm == null or not gm.has_method("local_sweep_hit"):
		return
	gm.call("local_sweep_hit", prev, cur, hit_radius, damage, "banana_throw", _action_id)


func _sweep_end() -> void:
	if cosmetic or _action_id <= 0:
		return
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_sweep_end"):
		gm.call("local_sweep_end", _action_id)
