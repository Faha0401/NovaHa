"""Prepare the Boatship character model and its comb weapon (headless Blender).

Usage:
  blender --background --python tools/blender_boatship_assets.py

Outputs:
  assets/models/characters/Boatship/boatship.glb  - character cleaned (stray
      Icosphere removed, texture resized to 2048 to keep the web pck small).
  assets/models/characters/Boatship/comb.glb      - simple wooden comb.
"""

import os
import sys
import bpy
import bmesh
from mathutils import Vector

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(os.environ.get("USERPROFILE", ""), "Downloads", "Boatship.glb")
OUT_DIR = os.path.join(ROOT, "assets", "models", "characters", "Boatship")
OUT_CHAR = os.path.join(OUT_DIR, "boatship.glb")
OUT_COMB = os.path.join(OUT_DIR, "comb.glb")


def clean_character() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=SRC)
    # Tripo exports sometimes include a giant stray icosphere; drop it.
    removed = []
    for obj in list(bpy.data.objects):
        if obj.type == "MESH" and not obj.vertex_groups:
            removed.append(obj.name)
            bpy.data.objects.remove(obj, do_unlink=True)
    for img in bpy.data.images:
        if img.size[0] > 2048:
            img.scale(2048, 2048)
            img.pack()
    body = next(o for o in bpy.data.objects if o.type == "MESH")
    body.name = "BoatshipBody"
    body.data.name = "BoatshipBody"
    os.makedirs(OUT_DIR, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=OUT_CHAR, export_format="GLB", export_apply=True, use_selection=False)
    print("[boatship] removed stray:", removed)
    print("[boatship] exported:", OUT_CHAR, os.path.getsize(OUT_CHAR), "bytes")


def wood_material() -> bpy.types.Material:
    mat = bpy.data.materials.new("CombWood")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = (0.56, 0.32, 0.14, 1.0)
        bsdf.inputs["Roughness"].default_value = 0.72
    mat.diffuse_color = (0.56, 0.32, 0.14, 1.0)
    return mat


def add_box(bm: bmesh.types.BMesh, center, size) -> None:
    cx, cy, cz = center
    sx, sy, sz = size
    verts = []
    for dx in (-1, 1):
        for dy in (-1, 1):
            for dz in (-1, 1):
                verts.append(bm.verts.new((cx + dx * sx * 0.5, cy + dy * sy * 0.5, cz + dz * sz * 0.5)))
    # indices: (dx,dy,dz) in binary order above
    faces = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    for f in faces:
        bm.faces.new([verts[i] for i in f])


def build_comb() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bm = bmesh.new()
    # Spine: 0.30 long (x), 0.045 tall (z), 0.03 thick (y); body origin near the
    # grip. Teeth hang downward (-z) along the front edge.
    add_box(bm, (0.0, 0.0, 0.022), (0.30, 0.030, 0.044))
    # Rounded ends.
    for sx in (-1, 1):
        add_box(bm, (sx * 0.155, 0.0, 0.022), (0.026, 0.032, 0.050))
    # Teeth.
    teeth = 15
    for i in range(teeth):
        x = -0.128 + i * (0.256 / (teeth - 1))
        add_box(bm, (x, 0.0, -0.020), (0.0105, 0.022, 0.050))
    bm.normal_update()
    mesh = bpy.data.meshes.new("Comb")
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("Comb", mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.data.materials.append(wood_material())
    os.makedirs(OUT_DIR, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=OUT_COMB, export_format="GLB", export_apply=True, use_selection=False)
    print("[boatship] comb verts:", len(mesh.vertices), "tris:", sum(max(1, len(p.vertices) - 2) for p in mesh.polygons))
    print("[boatship] exported:", OUT_COMB, os.path.getsize(OUT_COMB), "bytes")


if __name__ == "__main__":
    clean_character()
    build_comb()
