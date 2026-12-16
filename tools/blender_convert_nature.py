"""Converts the selected Quaternius "Ultimate Nature Pack" assets (OBJ) to
per-asset GLBs for the game, plus extracts the "floor set" (terrain, walking
paths, pond water, pond shoreline, pond fountain) from the Mini Cozy Park
environment GLB.

Outputs:
  assets/models/environment/nature/<name>.glb          (Quaternius assets)
  assets/models/environment/nature/cozy/<name>.glb     (Mini Cozy Park pieces)

The source files stay in Downloads (they are not copied into the repo).

Run headless:
  blender.exe --background --python tools/blender_convert_nature.py
"""
import os
import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
NATURE_DIR = os.path.join(ROOT, "assets", "models", "environment", "nature")
COZY_DIR = os.path.join(NATURE_DIR, "cozy")

NATURE_SRC = os.path.join(os.path.expanduser("~"), "Downloads",
                          "Ultimate Nature Pack by Quaternius", "OBJ")
COZY_SRC = os.path.join(os.path.expanduser("~"), "Downloads",
                        "Mini_Cozy_Park_itchio", "Mini_Cozy_Park")

# Trees, rocks and flowers/plants picked for the garden + city greenery.
NATURE = [
    # trees (10)
    "CommonTree_1", "CommonTree_3", "CommonTree_5", "CommonTree_Autumn_2",
    "BirchTree_2", "BirchTree_4", "PineTree_1", "PineTree_3",
    "Willow_2", "TreeStump_Moss",
    # rocks (8)
    "Rock_1", "Rock_2", "Rock_4", "Rock_6",
    "Rock_Moss_1", "Rock_Moss_3", "Rock_Moss_5", "Rock_Moss_7",
    # bushes / plants / flowers (12)
    "Bush_1", "Bush_2", "BushBerries_1", "Plant_1", "Plant_3", "Plant_5",
    "Flowers", "Grass", "Grass_Short", "WoodLog", "WoodLog_Moss", "Lilypad",
]

# Pieces of the Mini Cozy Park environment to extract ("floor set" + pond).
COZY_PIECES = [
    "Park_Terrain", "Park_Walking_Paths", "Pond_Water", "Pond_Shoreline",
    "Pond_Fountain",
]


def bounds_of(obj):
    bb = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
    mn = Vector((min(v.x for v in bb), min(v.y for v in bb), min(v.z for v in bb)))
    mx = Vector((max(v.x for v in bb), max(v.y for v in bb), max(v.z for v in bb)))
    return mn, mx


def export_selection(dst):
    bpy.ops.export_scene.gltf(
        filepath=dst, export_format="GLB", use_selection=True,
        export_apply=True)


def convert_nature(only=None):
    os.makedirs(NATURE_DIR, exist_ok=True)
    for name in NATURE:
        if only and name not in only:
            continue
        src = os.path.join(NATURE_SRC, name + ".obj")
        if not os.path.exists(src):
            print("[nature] missing source:", src)
            continue
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.wm.obj_import(filepath=src)
        meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
        if not meshes:
            print("[nature] no mesh in", name)
            continue
        # Join (should be one object) and drop the model onto z = 0.
        bpy.ops.object.select_all(action="DESELECT")
        for o in meshes:
            o.select_set(True)
        bpy.context.view_layer.objects.active = meshes[0]
        if len(meshes) > 1:
            bpy.ops.object.join()
        obj = bpy.context.view_layer.objects.active
        mn, mx = bounds_of(obj)
        obj.location.z -= mn.z
        bpy.context.view_layer.update()
        mn, mx = bounds_of(obj)
        tris = sum(len(p.vertices) - 2 for p in obj.data.polygons)
        dst = os.path.join(NATURE_DIR, name + ".glb")
        export_selection(dst)
        print("[nature] %-18s verts=%d tris=%d dims=(%.2f,%.2f,%.2f) mats=%s %d KB" % (
            name, len(obj.data.vertices), tris, mx.x - mn.x, mx.y - mn.y,
            mx.z - mn.z, [m.name for m in obj.data.materials][:3],
            os.path.getsize(dst) / 1024.0))


def extract_cozy(only=None):
    os.makedirs(COZY_DIR, exist_ok=True)
    glb = os.path.join(COZY_SRC, "Environment", "Mini_Cozy_Park.glb")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=glb)
    for name in COZY_PIECES:
        if only and name not in only:
            continue
        obj = bpy.data.objects.get(name)
        if obj is None:
            print("[cozy] missing object:", name)
            continue
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        mn, mx = bounds_of(obj)
        dst = os.path.join(COZY_DIR, name.lower() + ".glb")
        export_selection(dst)
        print("[cozy] %-20s dims=(%.2f,%.2f,%.2f) min=(%.2f,%.2f,%.2f) %d KB" % (
            name, mx.x - mn.x, mx.y - mn.y, mx.z - mn.z, mn.x, mn.y, mn.z,
            os.path.getsize(dst) / 1024.0))
    # the single street lamp prop of the pack (already a standalone GLB)
    lamp_src = os.path.join(COZY_SRC, "Individual_Assets", "Furniture", "Street_Lamp.glb")
    if os.path.exists(lamp_src):
        import shutil
        dst = os.path.join(COZY_DIR, "street_lamp.glb")
        shutil.copyfile(lamp_src, dst)
        print("[cozy] street_lamp copied")


if __name__ == "__main__":
    argv = bpy.app.driver_namespace.get("argv", [])
    import sys
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if args and args[0] == "cozy":
        extract_cozy(args[1:] or None)
    else:
        convert_nature(args or None)
