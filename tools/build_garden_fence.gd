extends SceneTree
##
## Builds the breakable wooden garden fence scenes:
##   res://scenes/world/created/garden_fence_panel.tscn
##   res://scenes/world/created/garden_fence_post.tscn
##
## Geometry and fractured GLBs come from tools/blender_garden_fence.py:
##   assets/models/environment/fractured/created/garden_fence_{panel,post}_fractured.glb
## Run headless:
##   godot --headless --path . --script res://tools/build_garden_fence.gd
##
## Scene structure matches the other created scenes:
##   root (Node3D, fractured_building.gd) + Model (fractured GLB instance, scale 1)

const SCRIPT := "res://scripts/world/fractured_building.gd"
const OUT_DIR := "res://scenes/world/created/"
const FRACTURED_DIR := "res://assets/models/environment/fractured/created/"

# scene name -> [source fractured glb, debris_mass]
const SPECS := {
	"garden_fence_panel": ["garden_fence_panel_fractured.glb", 3.0],
	"garden_fence_post": ["garden_fence_post_fractured.glb", 2.0],
}


func _initialize() -> void:
	var script: Script = load(SCRIPT)
	for name in SPECS:
		var spec: Array = SPECS[name]
		var glb: String = FRACTURED_DIR + String(spec[0])
		if not ResourceLoader.exists(glb):
			push_error("[fence] missing fractured GLB: %s" % glb)
			continue
		var root := Node3D.new()
		root.name = "GardenFencePanel" if String(name).ends_with("panel") else "GardenFencePost"
		root.set_script(script)
		root.set("debris_mass", float(spec[1]))
		root.set("collapse_layers", 0)
		var model := (load(glb) as PackedScene).instantiate() as Node3D
		model.name = "Model"
		root.add_child(model)
		model.owner = root
		var ps := PackedScene.new()
		var err := ps.pack(root)
		var path := OUT_DIR + String(name) + ".tscn"
		var save_err := ResourceSaver.save(ps, path) if err == OK else err
		print("[fence] saved %s err=%d" % [path, save_err])
		root.free()
	quit()
