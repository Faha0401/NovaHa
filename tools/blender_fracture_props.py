"""Batch Cell Fracture for the non-building assets of the Building Set.

Runs the same pipeline as the buildings (tools/blender_fracture.py):
recalc normals -> Solidify (offset -1) -> concrete material slot -> jittered
grid seeds -> Voronoi cells -> Boolean INTERSECT (MANIFOLD, FLOAT) -> GLB.

Usage (headless):
  blender.exe --background --python tools/blender_fracture_props.py

Outputs: assets/models/environment/fractured/<name>_fractured.glb
Thickness is in model units; the city renders these at the same net scale as
the buildings (model units * 5 / 3).
"""
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import blender_fracture as bf

ROOT = os.path.dirname(HERE)
SRC_DIR = os.path.join(ROOT, "assets", "models", "environment", "Building Set A")
OUT_DIR = os.path.join(ROOT, "assets", "models", "environment", "fractured")

# name -> (count, thickness in model units)
PROPS = [
    ("bench", 5, 0.005),
    ("box_A", 4, 0.004),
    ("box_B", 3, 0.004),
    ("bush", 8, 0.004),
    ("dumpster", 8, 0.008),
    ("firehydrant", 6, 0.004),
    ("streetlight", 6, 0.004),
    ("trafficlight_A", 6, 0.004),
    ("trafficlight_B", 6, 0.004),
    ("trafficlight_C", 6, 0.004),
    ("trash_A", 3, 0.002),
    ("trash_B", 2, 0.002),
    ("watertower", 8, 0.008),
]


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    only = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    summary = []
    for name, count, thickness in PROPS:
        if only and name not in only:
            continue
        src = os.path.join(SRC_DIR, name + ".gltf")
        dst = os.path.join(OUT_DIR, name + "_fractured.glb")
        t0 = time.time()
        try:
            shards = bf.fracture_building(
                src, count=count, margin=0.0, thickness=thickness,
                spacing=0.0, rng_seed=1, floors=0, reset_scene=True)
            if not shards:
                print("[props] FAILED %s: no shards" % name)
                summary.append("%-14s FAILED (no shards)" % name)
                continue
            bf.export_glb(shards, dst)
            verts = sum(len(o.data.vertices) for o in shards)
            tris = sum(sum(len(p.vertices) - 2 for p in o.data.polygons) for o in shards)
            summary.append("%-14s shards=%2d verts=%5d tris=%5d  %.1fs  %.0f KB" % (
                name, len(shards), verts, tris, time.time() - t0,
                os.path.getsize(dst) / 1024.0))
        except Exception as exc:  # keep going, report at the end
            import traceback
            traceback.print_exc()
            summary.append("%-14s ERROR: %s" % (name, exc))
    print("[props] ===== summary =====")
    for line in summary:
        print("[props]", line)


if __name__ == "__main__":
    main()
