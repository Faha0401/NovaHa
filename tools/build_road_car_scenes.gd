extends SceneTree
##
## Builds the scenes for the road tiles and cars of the Building Set A kit:
##   res://scenes/world/roads/<name>.tscn      (6 road tiles + road_plain, static)
##   res://scenes/vehicles/cars/<name>.tscn    (5 parked cars, breakable)
##
## Run headless:
##   godot --headless --path . --script res://tools/build_road_car_scenes.gd
##
## Road tiles are 2 x 2 x 0.1 in model units. Baking the 5/3 scale into the
## scene makes every tile 3.333 x 3.333 x 0.1667 m, the same footprint as the
## building base slabs, so tiles snap together on a 3.333 m grid. Scene origin
## is the ground: the tile sits on it (bottom y=0) like building base slabs, so
## roads and buildings line up at the same node y (0). The kit tile's asphalt
## is recessed below its kerbs: collider top = asphalt (0.073 * 5/3 = 0.1217),
## road_plain top = 0.1667. The player controller has a 0.3 m step-up, so that
## lip is walkable without jumping.
##
## Road scene:
##   root (StaticBody3D, layer 1 = World, mask 0)
##     +-- Model (gltf instance, scale 5/3, at y 0)
##     +-- Shape (BoxShape3D 3.333 x 0.121667 x 3.333 at y 0.060833)
##
## Car scene (breakable, same shape as the fractured props):
##   root (Node3D, fractured_building.gd, collapse_layers = 0)
##     +-- Model (fractured glb instance, scale 5/3, lifted so tyres rest on the
##                road asphalt = 0.121667 m above the scene origin)
## The scene origin is the ground like every other placeable scene, so dropping a
## car at y = 0 parks it on a road tile placed at y = 0. Car shards get their own
## trimesh colliders on layer 16 (Destructible) at runtime, so an intact car
## blocks the player and a broken one leaves debris.

const KIT_DIR := "res://assets/models/environment/Building Set A/"
const ROAD_OUT_DIR := "res://scenes/world/roads/"
const CAR_OUT_DIR := "res://scenes/vehicles/cars/"
const FRACTURED_DIR := "res://assets/models/environment/fractured/"
const FRACTURED_SCRIPT := "res://scripts/world/fractured_building.gd"
const CAR_DEBRIS_MASS := 12.0
const MODEL_SCALE := 5.0 / 3.0
const TILE := 2.0 * MODEL_SCALE
## Height of the drivable asphalt surface in model units (the kit road tile is
## a 0..0.1 block: bottom 0.0, asphalt top 0.073, raised kerbs/sidewalks top
## 0.1). The collider top sits at the asphalt, not at the kerb rim.
const ROAD_SURFACE_Z := 0.073

## Car name -> bounding-box size in model units (x, y, z) and lowest point (z)
## from tools/blender_probe.py / Blender bounds probe. Blender Z-up maps to
## Godot Y-up (Blender Y -> Godot -Z), so model y-extents become height.
const CARS := {
	"car_hatchback": {"width": 0.42, "height": 0.37, "length": 0.81, "bottom": -0.06},
	"car_police": {"width": 0.42, "height": 0.41, "length": 0.94, "bottom": -0.06},
	"car_sedan": {"width": 0.42, "height": 0.37, "length": 0.94, "bottom": -0.06},
	"car_stationwagon": {"width": 0.42, "height": 0.37, "length": 0.94, "bottom": -0.06},
	"car_taxi": {"width": 0.42, "height": 0.43, "length": 0.94, "bottom": -0.06},
}
const ROADS := ["road_straight", "road_corner", "road_corner_curved", "road_junction", "road_straight_crossing", "road_tsplit"]
## The kit's plain grey 2x2x0.1 slab (base.gltf, top z = 0.1) doubles as the
## default "no markings" road tile. It sits at its natural height on the ground
## (top = 0.1667 m at 5/3 scale, same as building base slabs and road kerbs);
## its collider top is its own top surface.
const PLAIN_ROAD_SRC := "base"
const PLAIN_ROAD_NAME := "road_plain"
const PLAIN_TOP_Z := 0.1


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ROAD_OUT_DIR))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CAR_OUT_DIR))
	var made := 0
	var failed: Array[String] = []
	for name in ROADS:
		var glb: String = KIT_DIR + str(name) + ".gltf"
		if not ResourceLoader.exists(glb):
			failed.append(name)
			continue
		if _build_road(name, glb):
			made += 1
			print("[roads] saved %s%s.tscn" % [ROAD_OUT_DIR, name])
		else:
			failed.append(name)
	var plain_glb: String = KIT_DIR + PLAIN_ROAD_SRC + ".gltf"
	if ResourceLoader.exists(plain_glb) and _build_plain_road(PLAIN_ROAD_NAME, plain_glb):
		made += 1
		print("[roads] saved %s%s.tscn" % [ROAD_OUT_DIR, PLAIN_ROAD_NAME])
	else:
		failed.append(PLAIN_ROAD_NAME)
	for name in CARS.keys():
		var glb: String = KIT_DIR + str(name) + ".gltf"
		if not ResourceLoader.exists(glb):
			failed.append(name)
			continue
		if _build_car(name, glb, CARS[name]):
			made += 1
			print("[roads] saved %s%s.tscn" % [CAR_OUT_DIR, name])
		else:
			failed.append(name)
	print("[roads] built %d scenes, failed=%s" % [made, str(failed)])
	quit(0)


func _build_road(name: String, glb: String) -> bool:
	var body := StaticBody3D.new()
	body.name = _pascal(name)
	body.collision_layer = 1
	body.collision_mask = 0
	var model := (load(glb) as PackedScene).instantiate() as Node3D
	model.name = "Model"
	model.scale = Vector3.ONE * MODEL_SCALE
	body.add_child(model)
	model.owner = body
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var box := BoxShape3D.new()
	box.size = Vector3(TILE, ROAD_SURFACE_Z * MODEL_SCALE, TILE)
	shape.shape = box
	shape.position = Vector3(0.0, ROAD_SURFACE_Z * MODEL_SCALE * 0.5, 0.0)
	body.add_child(shape)
	shape.owner = body
	return _save(body, ROAD_OUT_DIR + name + ".tscn")


func _build_plain_road(name: String, glb: String) -> bool:
	var body := StaticBody3D.new()
	body.name = _pascal(name)
	body.collision_layer = 1
	body.collision_mask = 0
	var model := (load(glb) as PackedScene).instantiate() as Node3D
	model.name = "Model"
	model.scale = Vector3.ONE * MODEL_SCALE
	body.add_child(model)
	model.owner = body
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var box := BoxShape3D.new()
	var top := PLAIN_TOP_Z * MODEL_SCALE
	box.size = Vector3(TILE, top, TILE)
	shape.shape = box
	shape.position = Vector3(0.0, top * 0.5, 0.0)
	body.add_child(shape)
	shape.owner = body
	return _save(body, ROAD_OUT_DIR + name + ".tscn")


func _build_car(name: String, _glb: String, dims: Dictionary) -> bool:
	var fractured: String = FRACTURED_DIR + name + "_fractured.glb"
	if not ResourceLoader.exists(fractured):
		push_error("missing fractured car model for %s: %s" % [name, fractured])
		return false
	var root := Node3D.new()
	root.name = _pascal(name)
	root.set_script(load(FRACTURED_SCRIPT) as Script)
	root.set("collapse_layers", 0)
	root.set("debris_mass", CAR_DEBRIS_MASS)
	var model := (load(fractured) as PackedScene).instantiate() as Node3D
	model.name = "Model"
	model.scale = Vector3.ONE * MODEL_SCALE
	model.position = Vector3(0.0, (-float(dims["bottom"]) + ROAD_SURFACE_Z) * MODEL_SCALE, 0.0)
	root.add_child(model)
	model.owner = root
	return _save(root, CAR_OUT_DIR + name + ".tscn")


func _save(root: Node, dst: String) -> bool:
	var packed := PackedScene.new()
	var err := packed.pack(root)
	if err != OK:
		push_error("pack failed for %s: %d" % [dst, err])
		root.free()
		return false
	err = ResourceSaver.save(packed, dst)
	root.free()
	if err != OK:
		push_error("save failed for %s: %d" % [dst, err])
		return false
	return true


func _pascal(s: String) -> String:
	var out := ""
	for part in s.split("_"):
		if part.length() > 0:
			out += part.substr(0, 1).to_upper() + part.substr(1)
	return out
