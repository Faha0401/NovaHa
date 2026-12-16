extends SceneTree
##
## Builds one breakable Godot scene per fractured Building Set prop:
##   res://scenes/world/props/<name>.tscn
##
## Run headless:
##   godot --headless --path . --script res://tools/build_prop_scenes.gd
##
## Same structure as the building scenes but without the base slab:
##   root (Node3D, fractured_building.gd, collapse_layers = 0)
##     +-- Model (instance of <name>_fractured.glb, scale 5/3)
##
## The Model scale 5/3 equals the net scale of the buildings placed in
## city.tscn (scene 5x * city root scale 1/3), so a prop dropped into the city
## at root scale 1 already matches the buildings.

const FRACTURED_DIR := "res://assets/models/environment/fractured/"
const OUT_DIR := "res://scenes/world/props/"
const SCRIPT := "res://scripts/world/fractured_building.gd"
const MODEL_SCALE := 5.0 / 3.0

## name -> debris_mass (smaller props get lighter debris)
const PROPS := {
	"bench": 5.0,
	"box_A": 4.0,
	"box_B": 3.0,
	"bush": 2.0,
	"dumpster": 12.0,
	"firehydrant": 8.0,
	"streetlight": 8.0,
	"trafficlight_A": 6.0,
	"trafficlight_B": 8.0,
	"trafficlight_C": 10.0,
	"trash_A": 1.5,
	"trash_B": 1.0,
	"watertower": 15.0,
}


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var script: Script = load(SCRIPT)
	var made := 0
	var failed: Array[String] = []
	for name in PROPS.keys():
		var glb: String = FRACTURED_DIR + str(name) + "_fractured.glb"
		if not ResourceLoader.exists(glb):
			failed.append(name)
			continue
		var root := Node3D.new()
		root.name = _pascal(name)
		root.set_script(script)
		root.set("collapse_layers", 0)
		root.set("debris_mass", float(PROPS[name]))
		var model := (load(glb) as PackedScene).instantiate() as Node3D
		model.name = "Model"
		model.scale = Vector3.ONE * MODEL_SCALE
		root.add_child(model)
		model.owner = root
		var packed := PackedScene.new()
		var err := packed.pack(root)
		if err != OK:
			push_error("pack failed for %s: %d" % [name, err])
			failed.append(name)
			root.free()
			continue
		var dst: String = OUT_DIR + str(name) + ".tscn"
		err = ResourceSaver.save(packed, dst)
		if err != OK:
			push_error("save failed for %s: %d" % [name, err])
			failed.append(name)
		else:
			made += 1
			print("[props] saved %s" % dst)
		root.free()
	print("[props] built %d prop scenes, failed=%s" % [made, str(failed)])
	quit(0)


func _pascal(s: String) -> String:
	var out := ""
	for part in s.split("_"):
		if part.length() > 0:
			out += part.substr(0, 1).to_upper() + part.substr(1)
	return out
