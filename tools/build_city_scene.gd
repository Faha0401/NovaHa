extends SceneTree
##
## Rebuilds res://scenes/world/city.tscn from the layout table below.
##
## Run headless:
##   godot --headless --path . --script tools/build_city_scene.gd
##
## The saved scene is a normal static scene: open city.tscn in the editor to
## see the ground, the greybox props and every breakable building, and move /
## duplicate the buildings by hand. Re-running this script overwrites hand
## edits in city.tscn.

const GROUND_SIZE := 120.0
const GROUND_COLOR := Color(0.30, 0.31, 0.33)
const BOX_COLOR := Color(0.38, 0.42, 0.46)

## Breakable buildings (pre-fractured in Blender). Each building scene is
## already at its final small size (Model/Base baked at 5/3), so the city
## instances sit at root scale 1 — drag-and-drop a building scene in the editor
## and it lands at the right size. Height ~1.5x player: A/B ~2.6 m, C-G ~3.8 m,
## H ~4.9 m. "pos" is the building root position, "yaw" rotation around Y in
## degrees. The player spawns at z=30 looking toward -Z; the centre row at z=14
## faces the spawn and z=6 sits behind it (4.2 m spacing keeps the small
## footprints readable).
const BUILDING_ROOT_SCALE := 1.0
const BUILDINGS := [
	{"name": "BuildingA", "scene": "res://scenes/world/buildings/building_A.tscn", "pos": Vector3(-8.4, 0.0, 14.0), "yaw": 0.0},
	{"name": "BuildingC", "scene": "res://scenes/world/buildings/building_C.tscn", "pos": Vector3(-4.2, 0.0, 14.0), "yaw": 0.0},
	{"name": "BuildingH", "scene": "res://scenes/world/buildings/building_H.tscn", "pos": Vector3(0.0, 0.0, 14.0), "yaw": 0.0},
	{"name": "BuildingB", "scene": "res://scenes/world/buildings/building_B.tscn", "pos": Vector3(4.2, 0.0, 14.0), "yaw": 0.0},
	{"name": "BuildingD", "scene": "res://scenes/world/buildings/building_D.tscn", "pos": Vector3(8.4, 0.0, 14.0), "yaw": 0.0},
	{"name": "BuildingE", "scene": "res://scenes/world/buildings/building_E.tscn", "pos": Vector3(-4.2, 0.0, 6.0), "yaw": 0.0},
	{"name": "BuildingF", "scene": "res://scenes/world/buildings/building_F.tscn", "pos": Vector3(0.0, 0.0, 6.0), "yaw": 0.0},
	{"name": "BuildingG", "scene": "res://scenes/world/buildings/building_G.tscn", "pos": Vector3(4.2, 0.0, 6.0), "yaw": 0.0},
]

## Static boxes: "pos" is the centre of the box, "size" is full extents.
## Everything sits on y = 0 (top of the ground plane).
## End / side blocks close the 120 x 120 block; the fountain and the small
## crates are the plaza centrepiece and cover from the greybox layout.
const BOXES := [
	# --- blocks closing the north / south ends ----------------------------
	{"name": "EndNorth", "pos": Vector3(0, 4.5, -52), "size": Vector3(30, 9, 12), "color": Color(0.55, 0.52, 0.45)},
	{"name": "EndSouth", "pos": Vector3(0, 6.0, 52), "size": Vector3(30, 12, 12), "color": Color(0.42, 0.44, 0.47)},
	# --- east / west walls ------------------------------------------------
	{"name": "SideWest", "pos": Vector3(-52, 4.0, 0), "size": Vector3(12, 8, 30), "color": Color(0.48, 0.49, 0.52)},
	{"name": "SideEast", "pos": Vector3(52, 10.0, 0), "size": Vector3(12, 20, 30), "color": Color(0.50, 0.46, 0.43)},
	# --- plaza centrepiece (the GDD's fountain) ---------------------------
	{"name": "Fountain", "pos": Vector3(0, 0.5, 0), "size": Vector3(6, 1, 6), "color": Color(0.38, 0.42, 0.46)},
	# --- cover / things to jump on ----------------------------------------
	{"name": "Crate01", "pos": Vector3(6, 0.6, 14), "size": Vector3(1.2, 1.2, 1.2), "color": Color(0.72, 0.52, 0.28)},
	{"name": "Crate02", "pos": Vector3(7.4, 0.6, 15.5), "size": Vector3(1.2, 1.2, 1.2), "color": Color(0.72, 0.52, 0.28)},
	{"name": "Crate03", "pos": Vector3(-8.4, 0.6, 22.4), "size": Vector3(1.2, 1.2, 1.2), "color": Color(0.72, 0.52, 0.28)},
	{"name": "Crate04", "pos": Vector3(-9.8, 0.6, 22.4), "size": Vector3(1.2, 1.2, 1.2), "color": Color(0.72, 0.52, 0.28)},
	{"name": "Crate05", "pos": Vector3(14, 0.6, -8), "size": Vector3(1.2, 1.2, 1.2), "color": Color(0.72, 0.52, 0.28)},
	{"name": "CoverBar01", "pos": Vector3(2.5, 0.35, -12), "size": Vector3(3.0, 0.7, 1.2), "color": Color(0.6, 0.6, 0.58)},
	{"name": "CoverBar02", "pos": Vector3(-14, 0.35, 6), "size": Vector3(1.2, 0.7, 3.0), "color": Color(0.6, 0.6, 0.58)},
]

## Road tiles (plain static scenes from tools/build_road_car_scenes.gd, NOT
## breakable for now). One tile is 3.333 m square, snapping on a 3.333 m grid.
## Road scenes sit on the ground at y = 0 exactly like the building base slabs
## (no y offset): the kit tile's kerbs and the building base slabs are both
## 0.1667 m above the ground, so roads and buildings line up; the asphalt
## (collider top, 0.1217 m) is a small lip the controller's 0.3 m step-up
## climbs without jumping.
## Default yaw 0: road_straight runs along Z (north-south).
##   yaw 90  -> east-west straight (sidewalks on both sides)
##   road_tsplit at yaw 270 -> openings west / east / south (branch to +Z)
const ROAD_TILE := 3.333333
const ROAD_SCENE_DIR := "res://scenes/world/roads/"
## Asphalt top of the kit road tile at 5/3 scale (0.073 x 5/3).
const ROAD_TOP_Y := 0.073 * 5.0 / 3.0
## Road / building scenes are all placed at ground level y = 0.
const ROAD_Y := 0.0
const MAIN_ROAD_Z := 19.0
const MAIN_ROAD_HALF_TILES := 5
const BRANCH_TILES := 3

## Parked cars from the Building Set kit (breakable scenes from
## tools/build_road_car_scenes.gd; shards on layer 16, collapse_layers = 0).
## The car scene origin is the tyre contact, so y is the surface it parks on
## (ROAD_TOP_Y = on the road asphalt, 0.0 = on the ground).
const CARS := [
	{"name": "CarSedan", "scene": "res://scenes/vehicles/cars/car_sedan.tscn", "pos": Vector3(-13.333, ROAD_TOP_Y, 19.55), "yaw": 90.0},
	{"name": "CarTaxi", "scene": "res://scenes/vehicles/cars/car_taxi.tscn", "pos": Vector3(-10.0, ROAD_TOP_Y, 19.55), "yaw": 90.0},
	{"name": "CarHatchback", "scene": "res://scenes/vehicles/cars/car_hatchback.tscn", "pos": Vector3(10.0, ROAD_TOP_Y, 19.55), "yaw": 270.0},
	{"name": "CarStationwagon", "scene": "res://scenes/vehicles/cars/car_stationwagon.tscn", "pos": Vector3(13.333, ROAD_TOP_Y, 19.55), "yaw": 270.0},
	{"name": "CarPolice", "scene": "res://scenes/vehicles/cars/car_police.tscn", "pos": Vector3(0.75, ROAD_TOP_Y, 26.4), "yaw": 0.0},
]


func _init() -> void:
	var root := Node3D.new()
	root.name = "City"

	_add_box(root, {
		"name": "Ground",
		"pos": Vector3(0.0, -0.5, 0.0),
		"size": Vector3(GROUND_SIZE, 1.0, GROUND_SIZE),
		"color": GROUND_COLOR,
	})
	for box in BOXES:
		_add_box(root, box)
	for entry in BUILDINGS:
		var building := (load(entry["scene"]) as PackedScene).instantiate() as Node3D
		building.name = entry["name"]
		building.position = entry["pos"]
		building.rotation_degrees.y = float(entry["yaw"])
		building.scale = Vector3.ONE * BUILDING_ROOT_SCALE
		root.add_child(building)
		building.owner = root

	# --- road tiles: an east-west main street in front of the buildings,
	# with a T-junction feeding a branch south to the player spawn ----------
	var road_count := 0
	for i in (MAIN_ROAD_HALF_TILES * 2 + 1):
		var cx := (float(i) - float(MAIN_ROAD_HALF_TILES)) * ROAD_TILE
		var kind := "road_straight"
		var yaw := 90.0
		if absf(cx) < 0.001:
			kind = "road_tsplit"
			yaw = 270.0
		elif absf(cx - ROAD_TILE) < 0.001:
			kind = "road_straight_crossing"
		_add_scene(root, "RoadMain%02d" % (i + 1), ROAD_SCENE_DIR + kind + ".tscn", Vector3(cx, ROAD_Y, MAIN_ROAD_Z), yaw)
		road_count += 1
	for i in range(1, BRANCH_TILES + 1):
		_add_scene(root, "RoadBranch%02d" % i, ROAD_SCENE_DIR + "road_straight.tscn", Vector3(0.0, ROAD_Y, MAIN_ROAD_Z + ROAD_TILE * i), 0.0)
		road_count += 1
	for entry in CARS:
		_add_scene(root, entry["name"], entry["scene"], entry["pos"], float(entry["yaw"]))

	var packed := PackedScene.new()
	var err := packed.pack(root)
	if err != OK:
		push_error("pack failed: %d" % err)
		quit(1)
		return
	var dst := "res://scenes/world/city.tscn"
	err = ResourceSaver.save(packed, dst)
	if err != OK:
		push_error("save failed: %d" % err)
		quit(1)
		return
	print("[city] saved %s (%d boxes, %d buildings, %d roads, %d cars)" % [dst, BOXES.size() + 1, BUILDINGS.size(), road_count, CARS.size()])
	quit(0)


func _add_scene(root: Node3D, node_name: String, scene_path: String, pos: Vector3, yaw: float) -> Node3D:
	var inst := (load(scene_path) as PackedScene).instantiate() as Node3D
	inst.name = node_name
	inst.position = pos
	inst.rotation_degrees.y = yaw
	root.add_child(inst)
	inst.owner = root
	return inst


func _add_box(root: Node3D, box: Dictionary) -> void:
	var body := StaticBody3D.new()
	body.name = box["name"]
	body.position = box["pos"]
	body.collision_layer = 1  # World
	body.collision_mask = 0
	# Add to the tree first: `owner` only sticks for nodes that are inside the
	# scene tree with root as an ancestor.
	root.add_child(body)
	body.owner = root

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	var box_mesh := BoxMesh.new()
	box_mesh.size = box["size"]
	mesh_instance.mesh = box_mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = box["color"]
	mat.roughness = 0.9
	mat.metallic = 0.0
	mesh_instance.material_override = mat
	body.add_child(mesh_instance)
	mesh_instance.owner = root

	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var box_shape := BoxShape3D.new()
	box_shape.size = box["size"]
	shape.shape = box_shape
	body.add_child(shape)
	shape.owner = root
