"""Batch Cell Fracture for the 5 kit cars of the Building Set.

Runs the same pipeline as the buildings (tools/blender_fracture.py): the 5 mesh
objects of a car (body + 4 wheels) are joined, then recalc normals -> Solidify
(offset -1) -> concrete material slot -> jittered grid seeds -> Voronoi cells ->
Boolean INTERSECT (MANIFOLD, FLOAT) -> GLB.

Usage (headless):
  blender.exe --background --python tools/blender_fracture_cars.py

Outputs: assets/models/environment/fractured/<car>_fractured.glb
(Thickness is in model units; the city renders assets at 5/3 scale.)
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
CARS = [
    ("car_hatchback", 8, 0.004),
    ("car_police", 8, 0.004),
    ("car_sedan", 8, 0.004),
    ("car_stationwagon", 8, 0.004),
    ("car_taxi", 8, 0.004),
]


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    only = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    summary = []
    for name, count, thickness in CARS:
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
                print("[cars] FAILED %s: no shards" % name)
                summary.append("%-18s FAILED (no shards)" % name)
                continue
            bf.export_glb(shards, dst)
            verts = sum(len(o.data.vertices) for o in shards)
            tris = sum(sum(len(p.vertices) - 2 for p in o.data.polygons) for o in shards)
            summary.append("%-18s shards=%2d verts=%5d tris=%5d  %.1fs  %.0f KB" % (
                name, len(shards), verts, tris, time.time() - t0,
                os.path.getsize(dst) / 1024.0))
        except Exception as exc:  # keep going, report at the end
            import traceback
            traceback.print_exc()
            summary.append("%-18s ERROR: %s" % (name, exc))
    print("[cars] ===== summary =====")
    for line in summary:
        print("[cars]", line)


if __name__ == "__main__":
    main()
