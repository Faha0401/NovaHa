extends SceneTree
##
## Builds one breakable Godot scene per fractured asset of the City Street
## Props / Downtown streets set:
##   res://scenes/world/street_props/<Name>.tscn
##
## Run headless:
##   godot --headless --path . --script res://tools/build_street_prop_scenes.gd
##
## Structure (same as the other prop scenes, no base slab):
##   root (Node3D, fractured_building.gd, collapse_layers = 0)
##     +-- Model (instance of <Name>_fractured.glb, scale 1/3)
##
## Source models are 1 unit = 1 m. The city is miniature (~1/3 real size:
## road tile 3.33 m, buildings ~3.3 m footprint, old kit props at 5/3), so the
## scenes display the new set at 1/3: drop a scene at root scale 1 on y = 0
## and it matches the existing buildings / roads / props.

const FRACTURED_DIR := "res://assets/models/environment/fractured/street_props/"
const OUT_DIR := "res://scenes/world/street_props/"
const SCRIPT := "res://scripts/world/fractured_building.gd"
const DISPLAY_SCALE := 1.0 / 3.0


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var script: Script = load(SCRIPT)
	var dir := DirAccess.open(FRACTURED_DIR)
	var made := 0
	var failed: Array[String] = []
	for f in dir.get_files():
		if not f.ends_with("_fractured.glb"):
			continue
		var name: String = f.trim_suffix("_fractured.glb")
		var glb: String = FRACTURED_DIR + f
		if not ResourceLoader.exists(glb):
			failed.append(name)
			continue
		var root := Node3D.new()
		root.name = name
		root.set_script(script)
		root.set("collapse_layers", 0)
		var model := (load(glb) as PackedScene).instantiate() as Node3D
		model.name = "Model"
		model.scale = Vector3.ONE * DISPLAY_SCALE
		root.add_child(model)
		model.owner = root
		# debris mass scales with the asset's largest dimension
		var bounds := _model_bounds(model)
		var longest: float = maxf(bounds.size.x, maxf(bounds.size.y, bounds.size.z))
		root.set("debris_mass", clampf(2.0 * longest * longest, 2.0, 40.0))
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
			print("[street_props] saved %s (%.2f x %.2f x %.2f m)" % [dst, bounds.size.x, bounds.size.y, bounds.size.z])
		root.free()
	print("[street_props] built %d scenes, failed=%s" % [made, str(failed)])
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
