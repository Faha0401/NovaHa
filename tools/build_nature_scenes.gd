extends SceneTree
##
## Builds Godot scenes for the converted nature assets:
##   res://scenes/world/nature/<name>.tscn          (breakable, low shard counts)
##   res://scenes/world/nature/cozy_<piece>.tscn    (breakable park floor set / lamp)
##
## Run headless:
##   godot --headless --path . --script res://tools/build_nature_scenes.gd
##
## Breakable scenes use the same structure as the created set:
##   root (Node3D, fractured_building.gd) + Model (fractured GLB instance)
## The cozy park pieces use the fractured GLBs produced by
## tools/blender_fracture_cozy_park.py, scaled to PARK_SCALE (lamp to LAMP_SCALE)
## so the whole park is destructible.

const FRACTURED_DIR := "res://assets/models/environment/fractured/nature/"
const COZY_FRACTURED_DIR := "res://assets/models/environment/fractured/nature/cozy/"
const OUT_DIR := "res://scenes/world/nature/"
const SCRIPT := "res://scripts/world/fractured_building.gd"
const PARK_SCALE := 0.4
const LAMP_SCALE := 1.0

const TREES := [
	"CommonTree_1", "CommonTree_3", "CommonTree_5", "CommonTree_Autumn_2",
	"BirchTree_2", "BirchTree_4", "PineTree_1", "PineTree_3", "Willow_2",
]
const STUMPS := ["TreeStump_Moss"]
const ROCKS := [
	"Rock_1", "Rock_2", "Rock_4", "Rock_6",
	"Rock_Moss_1", "Rock_Moss_3", "Rock_Moss_5", "Rock_Moss_7",
]
const PLANTS := [
	"Bush_1", "Bush_2", "BushBerries_1", "Plant_1", "Plant_3", "Plant_5",
	"Flowers", "Grass", "Grass_Short", "WoodLog", "WoodLog_Moss", "Lilypad",
]

# name -> debris_mass
const MASS_OVERRIDE := {
	"Plant_5": 2.0, "Flowers": 1.0, "Grass": 1.0, "Grass_Short": 1.0,
	"Lilypad": 1.0, "WoodLog": 6.0, "WoodLog_Moss": 6.0, "TreeStump_Moss": 8.0,
	"Bush_1": 4.0, "Bush_2": 4.0, "BushBerries_1": 4.0,
}

# cozy piece -> [model scale, debris_mass]
const COZY := {
	"park_terrain": [PARK_SCALE, 40.0],
	"park_walking_paths": [PARK_SCALE, 20.0],
	"pond_shoreline": [PARK_SCALE, 12.0],
	"pond_water": [PARK_SCALE, 4.0],
	"pond_fountain": [PARK_SCALE, 25.0],
	"street_lamp": [LAMP_SCALE, 5.0],
}


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var made := 0
	var failed: Array[String] = []
	made += _build_nature(failed)
	made += _build_cozy(failed)
	print("[naturescene] built %d scenes, failed=%s" % [made, str(failed)])
	quit(0)


func _build_nature(failed: Array[String]) -> int:
	var script: Script = load(SCRIPT)
	var made := 0
	var groups := [
		[TREES, 20.0, 0],
		[STUMPS, 8.0, 0],
		[ROCKS, 10.0, 0],
		[PLANTS, 4.0, 0],
	]
	for g in groups:
		for name in g[0]:
			var glb: String = FRACTURED_DIR + name + "_fractured.glb"
			if not ResourceLoader.exists(glb):
				push_error("missing fractured GLB: %s" % glb)
				failed.append(name)
				continue
			var root := Node3D.new()
			root.name = name
			root.set_script(script)
			root.set("debris_mass", float(MASS_OVERRIDE.get(name, g[1])))
			root.set("collapse_layers", 0)
			var model := (load(glb) as PackedScene).instantiate() as Node3D
			model.name = "Model"
			root.add_child(model)
			model.owner = root
			var packed := PackedScene.new()
			if packed.pack(root) != OK:
				failed.append(name)
				root.free()
				continue
			var dst: String = OUT_DIR + name + ".tscn"
			if ResourceSaver.save(packed, dst) != OK:
				failed.append(name)
			else:
				made += 1
				print("[naturescene] %s (%.2f x %.2f x %.2f m)" % [dst, _bounds(model).size.x, _bounds(model).size.y, _bounds(model).size.z])
			root.free()
	return made


func _build_cozy(failed: Array[String]) -> int:
	var script: Script = load(SCRIPT)
	var made := 0
	for piece in COZY:
		var cfg: Array = COZY[piece]
		var glb: String = COZY_FRACTURED_DIR + String(piece) + "_fractured.glb"
		if not ResourceLoader.exists(glb):
			push_error("missing fractured cozy GLB: %s" % glb)
			failed.append(piece)
			continue
		var root := Node3D.new()
		root.name = "cozy_" + String(piece)
		root.set_script(script)
		root.set("debris_mass", float(cfg[1]))
		root.set("collapse_layers", 0)
		var model := (load(glb) as PackedScene).instantiate() as Node3D
		model.name = "Model"
		model.transform = Transform3D(Basis.IDENTITY * float(cfg[0]), Vector3.ZERO)
		root.add_child(model)
		model.owner = root
		var packed := PackedScene.new()
		if packed.pack(root) != OK:
			failed.append(piece)
			root.free()
			continue
		var dst: String = OUT_DIR + "cozy_" + String(piece) + ".tscn"
		if ResourceSaver.save(packed, dst) != OK:
			failed.append(piece)
		else:
			made += 1
			var b := _bounds(model)
			print("[naturescene] %s (%.2f x %.2f x %.2f m, scale %.2f)" % [dst, b.size.x, b.size.y, b.size.z, cfg[0]])
		root.free()
	return made


func _bounds(node: Node, xf: Transform3D = Transform3D.IDENTITY) -> AABB:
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
