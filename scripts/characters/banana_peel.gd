extends Node3D
##
## Banana Man's Q peel: a slippery banana skin dropped on the ground by the
## host's "peel" fx. Purely cosmetic on clients (the host owns the slip rules);
## it removes itself after its lifetime or when the host sends peel_remove /
## peel_slip.
##

const MODEL_PATH := "res://assets/models/characters/Banana Man/gorilla_tag_banana_peel.glb"
const VISUAL_SCALE := 2.2

var owner_id: int = 0
var _time_left: float = 8.0
var _visual: Node3D = null


func _ready() -> void:
	add_to_group("banana_peel")
	_build_visual()


func _build_visual() -> void:
	if not ResourceLoader.exists(MODEL_PATH):
		return
	var packed := load(MODEL_PATH) as PackedScene
	if packed == null:
		return
	var mdl := packed.instantiate() as Node3D
	if mdl == null:
		return
	_strip_scene_nodes(mdl)
	var bounds := _bounds_of(mdl)
	if bounds.size.length() > 0.0001:
		mdl.position = -bounds.get_center()
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	_visual.add_child(mdl)
	_visual.scale = Vector3.ONE * VISUAL_SCALE
	# Model is centred on the node origin; lift it so the skin rests on the
	# ground instead of sinking half-way into the road.
	if bounds.size.length() > 0.0001:
		_visual.position = Vector3(0.0, bounds.size.y * VISUAL_SCALE * 0.5, 0.0)
	# Deterministic small yaw so stacked peels do not look identical.
	if owner_id != 0:
		_visual.rotation.y = float((owner_id * 37) % 360) * PI / 180.0


## Drops stray cameras / lights bundled in the Sketchfab export.
func _strip_scene_nodes(node: Node) -> void:
	for child in node.get_children():
		if child is Camera3D or child is Light3D:
			node.remove_child(child)
			child.queue_free()
		else:
			_strip_scene_nodes(child)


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


## Places the peel: `owner` is the caster peer id, `lifetime` seconds until it
## fades on its own (host already removed it from the slip rules by then).
func place(owner: int, lifetime: float) -> void:
	owner_id = owner
	_time_left = maxf(0.1, lifetime)
	if _visual != null:
		_visual.rotation.y = float((owner * 37) % 360) * PI / 180.0


func remove_now() -> void:
	queue_free()


func _process(delta: float) -> void:
	_time_left -= delta
	if _time_left <= 0.0:
		queue_free()
