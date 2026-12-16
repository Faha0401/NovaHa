"""Builds the wooden garden fence (panel + post) as GLBs and fractures them so
the park fence can be destroyed at runtime.

The geometry matches the old procedural build (tools/build_garden_fence.gd):
  panel: 2 rails (3.18 x 0.075 x 0.045 at y 0.30 / 0.64) + 13 pickets
         (0.11 x 0.80 x 0.035 at y 0.50, x -1.44 + i * 0.24)
  post : 0.14 x 1.06 x 0.14 at y 0.53 + cap 0.18 x 0.05 x 0.18 at y 1.08

Outputs:
  assets/models/environment/created/garden_fence_panel.glb          (source)
  assets/models/environment/created/garden_fence_post.glb           (source)
  assets/models/environment/fractured/created/garden_fence_panel_fractured.glb
  assets/models/environment/fractured/created/garden_fence_post_fractured.glb

Run headless:
  blender.exe --background --python tools/blender_garden_fence.py
"""
import os
import sys

import bmesh
import bpy
from mathutils import Matrix

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)

import blender_fracture as bf  # noqa: E402

SRC_DIR = os.path.join(ROOT, "assets", "models", "environment", "created")
DST_DIR = os.path.join(ROOT, "assets", "models", "environment", "fractured", "created")

PANEL_LEN = 3.2
RAIL_Y = [0.30, 0.64]
PICKET_COUNT = 13


def _srgb_to_linear(c):
    return tuple((v / 12.92) if v <= 0.04045 else (((v + 0.055) / 1.055) ** 2.4) for v in c)


def _make_material(name, srgb, roughness=0.9):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf is not None:
        r, g, b = _srgb_to_linear(srgb)
        bsdf.inputs["Base Color"].default_value = (r, g, b, 1.0)
        bsdf.inputs["Roughness"].default_value = roughness
    return mat


def _boxes_object(name, boxes, mat):
    """boxes: list of (godot_center(x,y,z), godot_size(sx,sy,sz))."""
    bm = bmesh.new()
    for center, size in boxes:
        # Godot (x, y up, z) -> Blender (x, -z, y) so the GLB round-trips back.
        b_center = (center[0], -center[2], center[1])
        b_size = (size[0], size[2], size[1])
        m = Matrix.Translation(b_center) @ Matrix.Diagonal((b_size[0], b_size[1], b_size[2], 1.0))
        bmesh.ops.create_cube(bm, size=1.0, matrix=m)
    mesh = bpy.data.meshes.new(name + "_mesh")
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def _export_source(obj, path):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_apply=True, use_selection=True)
    print("[fencebl] source", path, os.path.getsize(path) // 1024, "KB")


def _panel_boxes():
    boxes = []
    for ry in RAIL_Y:
        boxes.append(((0.0, ry, 0.0), (PANEL_LEN - 0.02, 0.075, 0.045)))
    for i in range(PICKET_COUNT):
        x = -1.44 + i * 0.24
        boxes.append(((x, 0.50, 0.0), (0.11, 0.80, 0.035)))
    return boxes


def _post_boxes():
    return [
        ((0.0, 0.53, 0.0), (0.14, 1.06, 0.14)),
        ((0.0, 1.08, 0.0), (0.18, 0.05, 0.18)),
    ]


def main():
    os.makedirs(SRC_DIR, exist_ok=True)
    os.makedirs(DST_DIR, exist_ok=True)
    specs = [
        ("garden_fence_panel", _panel_boxes(), ("fence_wood_panel", (0.57, 0.39, 0.23)), (3, 1, 1)),
        ("garden_fence_post", _post_boxes(), ("fence_wood_post", (0.42, 0.27, 0.16)), (1, 2, 1)),
    ]
    ok = True
    for name, boxes, mat_spec, grid in specs:
        # read_factory_settings inside fracture_building wipes every data
        # block, so build the material fresh for each piece.
        bpy.ops.wm.read_factory_settings(use_empty=True)
        mat = _make_material(mat_spec[0], mat_spec[1])
        src = os.path.join(SRC_DIR, name + ".glb")
        dst = os.path.join(DST_DIR, name + "_fractured.glb")
        obj = _boxes_object(name, boxes, mat)
        _export_source(obj, src)
        shards = bf.fracture_building(
            src, count=0, margin=0.0, thickness=0.0, spacing=0.0,
            rng_seed=1, floors=0, reset_scene=True, grid=grid, decimate=1.0)
        if not shards:
            print("[fencebl] FAILED (no shards):", name)
            ok = False
            continue
        bf.export_glb(shards, dst)
        print("[fencebl] %-18s grid=%s shards=%d %.0f KB" % (
            name, grid, len(shards), os.path.getsize(dst) / 1024.0))
    print("[fencebl] done ok=%s" % ok)


if __name__ == "__main__":
    main()
