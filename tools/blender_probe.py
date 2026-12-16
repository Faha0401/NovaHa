"""Headless Blender probe for ONE sample building.

Run:
  blender.exe --background --factory-startup --python tools/blender_probe.py -- <gltf path>

Prints: import time, object/mesh stats, world-space AABB, the slab (base) bounds
vs the walls bounds, and whether the built-in Cell Fracture operator is
available in background mode (tiny cube test, one fracture, 4 cells).
Nothing is saved or exported - this is a read-only probe.
"""
import sys
import time

import addon_utils
import bpy
from mathutils import Vector


def bounds(verts, filter_fn=None):
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    n = 0
    for v in verts:
        if filter_fn is not None and not filter_fn(v):
            continue
        n += 1
        for i in range(3):
            lo[i] = min(lo[i], v[i])
            hi[i] = max(hi[i], v[i])
    if n == 0:
        return None, None, 0
    return lo, hi, n


def fmt(b):
    if b[0] is None:
        return "none"
    lo, hi = b[0], b[1]
    return "min(%.3f, %.3f, %.3f) max(%.3f, %.3f, %.3f) size(%.3f, %.3f, %.3f) verts=%d" % (
        lo.x, lo.y, lo.z, hi.x, hi.y, hi.z,
        hi.x - lo.x, hi.y - lo.y, hi.z - lo.z, b[2])


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if not argv:
        raise SystemExit("usage: blender --background --python tools/blender_probe.py -- <gltf>")
    path = argv[0]

    bpy.ops.wm.read_factory_settings(use_empty=True)
    t0 = time.time()
    bpy.ops.import_scene.gltf(filepath=path)
    print("[probe] import seconds=%.2f" % (time.time() - t0))

    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    print("[probe] objects=%d meshes=%d" % (len(bpy.context.scene.objects), len(meshes)))
    world_verts = []
    for obj in meshes:
        me = obj.data
        tris = sum(len(p.vertices) - 2 for p in me.polygons)
        mat_names = [m.name if m else "None" for m in me.materials]
        print("[probe] mesh %s verts=%d faces=%d tris=%d uv=%d mats=%s scale=%s" % (
            obj.name, len(me.vertices), len(me.polygons), tris, len(me.uv_layers),
            mat_names, tuple(round(s, 3) for s in obj.scale)))
        for v in me.vertices:
            world_verts.append(obj.matrix_world @ v.co)

    print("[probe] world AABB:", fmt(bounds(world_verts)))

    # glTF is Y-up; Blender's importer converts to Z-up, so Z here is height.
    zs = [v.z for v in world_verts]
    if not zs:
        return
    zmin, zmax = min(zs), max(zs)
    height = zmax - zmin
    print("[probe] height=%.3f (z %.3f .. %.3f)" % (height, zmin, zmax))

    # The base slab in the kit is 0.1 model units tall (0.5 after x5 in Godot).
    slab_top = zmin + 0.11
    slab = bounds(world_verts, lambda v: v.z <= slab_top)
    walls = bounds(world_verts, lambda v: v.z > slab_top)
    print("[probe] slab (z<=%.2f): %s" % (slab_top, fmt(slab)))
    print("[probe] walls (z> %.2f): %s" % (slab_top, fmt(walls)))
    bands = [(0.11, 0.6), (0.6, 1.2), (1.2, 1.8), (1.8, 2.5), (2.5, 3.2)]
    for z0, z1 in bands:
        band = bounds(world_verts, lambda v, z0=z0, z1=z1: z0 < v.z <= z1)
        print("[probe] band z %.2f..%.2f: %s" % (z0, z1, fmt(band)))

    # Cell Fracture availability (the Quick Effects > Cell Fracture operator).
    mods = [m.__name__ for m in addon_utils.modules() if "fracture" in m.__name__.lower()]
    print("[probe] fracture addons:", mods)
    has_op = hasattr(bpy.ops.mesh, "fracture_cell")
    print("[probe] bpy.ops.mesh.fracture_cell exists:", has_op)
    if has_op:
        for name in mods:
            try:
                addon_utils.enable(name, default_set=True)
                print("[probe] enabled addon", name)
            except Exception as exc:  # noqa: BLE001
                print("[probe] enable failed", name, exc)
        try:
            print("[probe] fracture_cell poll:", bpy.ops.mesh.fracture_cell.poll())
        except Exception as exc:  # noqa: BLE001
            print("[probe] poll raised:", exc)


main()
