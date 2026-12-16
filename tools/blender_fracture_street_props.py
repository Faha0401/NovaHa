"""Batch Cell Fracture for the City Street Props / Downtown streets set.

Same pipeline as the buildings (tools/blender_fracture.py):
recalc normals -> Solidify (offset -1) -> concrete cut material -> jittered
grid seeds -> Voronoi cells -> Boolean INTERSECT (MANIFOLD, FLOAT) -> GLB.

These models are authored 1 unit = 1 m, origin on the ground. Scenes display
them at 1/3 (see tools/build_street_prop_scenes.gd) so they fit the miniature
city (road tile 3.33 m, buildings ~3.3 m footprint).

Shard counts are deliberately small (3-10) and use an explicit seed grid so
small / long-thin props do not explode into dozens of crumbs.

Usage (headless):
  blender.exe --background --python tools/blender_fracture_street_props.py [-- name ...]

Outputs: assets/models/environment/fractured/street_props/<name>_fractured.glb
"""
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import blender_fracture as bf

ROOT = os.path.dirname(HERE)
SRC_DIR = os.path.join(ROOT, "assets", "models", "environment", "StreetProps")
OUT_DIR = os.path.join(ROOT, "assets", "models", "environment", "fractured", "street_props")

# name -> (seed grid (nx, ny, nz), thickness in model metres[, decimate ratio])
# grid product == target shard count (3-10, larger prop -> more pieces)
# decimate < 1 only for the two heavy vehicle models (87k / 139k tris source).
PROPS = [
    ("Prop_Barrier", (4, 1, 2), 0.010),        # 8  (1.90 x 0.60 x 1.12)
    ("Prop_Bench", (4, 1, 2), 0.008),          # 8  (2.00 x 0.59 x 0.90)
    ("Prop_Bicycle", (3, 1, 2), 0.006),        # 6  (1.72 x 0.50 x 0.94)
    ("Prop_BikeRack", (3, 1, 2), 0.008),       # 6  (1.85 x 0.65 x 0.80)
    ("Prop_Bollard", (1, 1, 3), 0.010),        # 3  (0.24 x 0.24 x 0.97)
    ("Prop_BusStopSign", (1, 1, 5), 0.008),    # 5  (0.60 x 0.08 x 2.80)
    ("Prop_Cone", (1, 1, 3), 0.008),           # 3  (0.36 x 0.36 x 0.71)
    ("Prop_Crates", (2, 1, 2), 0.010),         # 4  (1.09 x 0.51 x 0.56)
    ("Prop_Dumpster", (2, 2, 2), 0.012),       # 8  (2.02 x 1.57 x 1.42)
    ("Prop_Dumpster_Blue", (2, 2, 2), 0.012),  # 8
    ("Prop_ElectricBox", (2, 1, 2), 0.010),    # 4  (1.32 x 0.84 x 1.58)
    ("Prop_FruitStand", (2, 2, 2), 0.010),     # 8  (2.20 x 1.40 x 2.25)
    ("Prop_HotDogCart", (2, 2, 2), 0.010),     # 8  (2.25 x 2.00 x 2.25)
    ("Prop_Hydrant", (1, 1, 3), 0.008),        # 3  (0.34 x 0.32 x 0.88)
    ("Prop_LampClassic", (1, 1, 6), 0.008),    # 6  (0.44 x 0.44 x 4.52)
    ("Prop_Mailbox", (1, 1, 3), 0.008),        # 3  (0.50 x 0.45 x 1.27)
    ("Prop_NewsBoxes", (3, 1, 2), 0.008),      # 6  (1.60 x 0.44 x 1.09)
    ("Prop_ParkingMeter", (1, 1, 3), 0.008),   # 3  (0.20 x 0.19 x 1.50)
    ("Prop_Planter", (2, 1, 2), 0.008),        # 4  (1.56 x 0.84 x 1.38)
    ("Prop_StopSign", (1, 1, 5), 0.008),       # 5  (0.61 x 0.09 x 2.55)
    ("Prop_StreetLamp", (1, 1, 8), 0.008),     # 8  (0.40 x 2.05 x 5.60)
    ("Prop_TrashBags", (2, 1, 2), 0.010),      # 4  (1.43 x 1.01 x 0.83)
    ("Prop_TrashCan", (1, 1, 3), 0.008),       # 3  (0.62 x 0.62 x 0.94)
    ("Prop_Tree_Round", (2, 2, 2), 0.020),     # 8  (6.41 x 5.73 x 5.92)
    ("Prop_Vending_Cola", (1, 1, 4), 0.010),   # 4  (0.90 x 0.81 x 1.90)
    ("Prop_Vending_Water", (1, 1, 4), 0.010),  # 4
    ("Veh_BoxTruck", (4, 1, 2), 0.015, 0.10),   # 8  (7.21 x 2.68 x 3.40)
    ("Veh_Van_Bakery", (3, 1, 2), 0.015, 0.10), # 6  (5.99 x 2.50 x 2.53)
]


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    only = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    summary = []
    for entry in PROPS:
        name, grid, thickness = entry[0], entry[1], entry[2]
        decimate = entry[3] if len(entry) > 3 else 1.0
        if only and name not in only:
            continue
        src = os.path.join(SRC_DIR, name + ".glb")
        dst = os.path.join(OUT_DIR, name + "_fractured.glb")
        t0 = time.time()
        try:
            shards = bf.fracture_building(
                src, count=0, margin=0.0, thickness=thickness,
                spacing=0.0, rng_seed=1, floors=0, reset_scene=True,
                grid=grid, decimate=decimate)
            if not shards:
                print("[street_props] FAILED %s: no shards" % name)
                summary.append("%-20s FAILED (no shards)" % name)
                continue
            bf.export_glb(shards, dst)
            tris = sum(sum(len(p.vertices) - 2 for p in o.data.polygons) for o in shards)
            summary.append("%-20s shards=%2d tris=%6d  %.1fs  %.0f KB" % (
                name, len(shards), tris, time.time() - t0,
                os.path.getsize(dst) / 1024.0))
        except Exception as exc:  # keep going, report at the end
            import traceback
            traceback.print_exc()
            summary.append("%-20s ERROR: %s" % (name, exc))
    print("[street_props] ===== summary =====")
    for line in summary:
        print("[street_props]", line)


if __name__ == "__main__":
    main()
