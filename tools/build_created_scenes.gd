extends SceneTree
##
## Builds one breakable Godot scene per procedural asset created by
## tools/blender_make_assets.py + tools/blender_fracture_created.py:
##   res://scenes/world/created/<name>.tscn
##
## Run headless:
##   godot --headless --path . --script res://tools/build_created_scenes.gd
##
## Structure:
##   root (Node3D, fractured_building.gd)
##     +-- Model (instance of <name>_fractured.glb, scale 1.0)
##
## The created GLBs are authored in real metres (tile 3.333 m, tower ~13 m),
## so the display scale is 1.0: drop a scene at root scale 1 on y = 0.
## Shard counts stay low (3-12) on purpose.

const FRACTURED_DIR := "res://assets/models/environment/fractured/created/"
const OUT_DIR := "res://scenes/world/created/"
const SCRIPT := "res://scripts/world/fractured_building.gd"
const MODEL_SCALE := 1.0

# name: [debris_mass, collapse_layers]
const SETTINGS := {
	"skyscraper_A": [80.0, 1],
	"skyscraper_B": [70.0, 1],
	"commercial_building": [60.0, 1],
	"commercial_modern": [50.0, 1],
	"office_glass": [70.0, 1],
	"hotel": [55.0, 1],
	"warehouse": [60.0, 1],
	"basketball_court": [40.0, 0],
}


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var script: Script = load(SCRIPT)
	var made := 0
	var failed: Array[String] = []
	for name in SETTINGS:
		var glb: String = FRACTURED_DIR + name + "_fractured.glb"
		if not ResourceLoader.exists(glb):
			push_error("missing fractured GLB: %s" % glb)
			failed.append(name)
			continue
		var root := Node3D.new()
		root.name = name
		root.set_script(script)
		root.set("debris_mass", float(SETTINGS[name][0]))
		root.set("collapse_layers", int(SETTINGS[name][1]))
		var model := (load(glb) as PackedScene).instantiate() as Node3D
		model.name = "Model"
		model.scale = Vector3.ONE * MODEL_SCALE
		root.add_child(model)
		model.owner = root
		var bounds := _model_bounds(model)
		var packed := PackedScene.new()
		var err := packed.pack(root)
		if err != OK:
			push_error("pack failed for %s: %d" % [name, err])
			failed.append(name)
			root.free()
			continue
		var dst: String = OUT_DIR + name + ".tscn"
		err = ResourceSaver.save(packed, dst)
		if err != OK:
			push_error("save failed for %s: %d" % [name, err])
			failed.append(name)
		else:
			made += 1
			print("[created] saved %s (%.2f x %.2f x %.2f m)" % [dst, bounds.size.x, bounds.size.y, bounds.size.z])
		root.free()
	print("[created] built %d scenes, failed=%s" % [made, str(failed)])
	quit(0)


func _model_bounds(node: Node, xf: Transform3D = Transform3D.IDENTITY) -> AABB:
	var out := AABB()
	var first := true
	var stack: Array = [[node, xf]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var n: Node = item[0]
		var cur: Transform3D = item[1]
		if n is Node3D:
			cur = cur * (n as Node3D).transform
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			var ab: AABB = (n as MeshInstance3D).mesh.get_aabb()
			for i in 8:
				var p: Vector3 = cur * ab.get_endpoint(i)
				if first:
					out = AABB(p, Vector3.ZERO)
					first = false
				else:
					out = out.expand(p)
		for c in n.get_children():
			stack.append([c, cur])
	return out
