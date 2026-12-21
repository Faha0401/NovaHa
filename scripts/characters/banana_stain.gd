extends Node3D
##
## Banana Man's stain stacks: 1..5 little bananas bobbing over the target's
## head (set_stacks(0) clears). Purely visual, host-driven via "banana_stain".
##

const MODEL_PATH := "res://assets/models/characters/Banana Man/Banana.glb"
## Banana.glb is ~8.4 m long in model units; 0.04 → ~0.34 m little bananas.
const BANANA_SCALE := 0.04
const MAX_STACKS := 5

var _items: Array[Node3D] = []
var _packed: PackedScene = null
var _time: float = 0.0


func _ready() -> void:
	if ResourceLoader.exists(MODEL_PATH):
		_packed = load(MODEL_PATH) as PackedScene
	visible = false


func _process(delta: float) -> void:
	_time += delta
	for i in _items.size():
		var it: Node3D = _items[i]
		if it != null and is_instance_valid(it):
			it.position.y = float(it.get_meta("base_y", 0.0)) + 0.035 * sin(_time * 3.2 + float(i) * 0.9)


func set_stacks(n: int) -> void:
	var want: int = clampi(n, 0, MAX_STACKS)
	while _items.size() < want:
		var i: int = _items.size()
		var item: Node3D = _make_item()
		if item == null:
			break
		var base_y: float = 0.05 * float((i * 7) % 3)
		item.position = Vector3(-0.24 + 0.12 * float(i), base_y, 0.09 * sin(float(i) * 1.7))
		item.rotation.z = -0.25 + 0.12 * float(i % 3)
		item.set_meta("base_y", base_y)
		item.rotation.y = float(i) * 0.9
		add_child(item)
		_items.append(item)
	while _items.size() > want:
		var last: Node3D = _items.pop_back()
		if last != null and is_instance_valid(last):
			last.queue_free()
	visible = want > 0


func stack_count() -> int:
	return _items.size()


func _make_item() -> Node3D:
	if _packed == null:
		return null
	var mdl := _packed.instantiate() as Node3D
	if mdl == null:
		return null
	var bounds := _bounds_of(mdl)
	var holder := Node3D.new()
	holder.add_child(mdl)
	# Node3D applies scale before position: recenter with the scaled centre, or
	# the banana ends up (1 - scale) * centre off (it sank below the ground).
	mdl.scale = Vector3.ONE * BANANA_SCALE
	mdl.position = -bounds.get_center() * BANANA_SCALE
	return holder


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
