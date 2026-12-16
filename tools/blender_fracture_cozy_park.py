"""Fractures the Mini Cozy Park static park pieces (pond, paths, terrain,
fountain, street lamp) so the whole park can be destroyed at runtime.

Sources: assets/models/environment/nature/cozy/<name>.glb
Outputs: assets/models/environment/fractured/nature/cozy/<name>_fractured.glb

The thin open sheets (walking paths, shoreline, pond water) are solidified first
so the Boolean gets a real solid; the closed solids are fractured as-is.
Shard counts stay low (2-9 per piece).

Run headless:
  blender.exe --background --python tools/blender_fracture_cozy_park.py [-- name ...]
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)

import blender_fracture as bf  # noqa: E402

SRC_DIR = os.path.join(ROOT, "assets", "models", "environment", "nature", "cozy")
DST_DIR = os.path.join(ROOT, "assets", "models", "environment", "fractured", "nature", "cozy")

# name -> (seed grid, solidify thickness in model units, margin, fill_holes)
TARGETS = [
    ("park_terrain", (3, 3, 1), 0.0, 0.0, True),
    ("park_walking_paths", (2, 2, 1), 0.06, 0.0, False),
    ("pond_shoreline", (2, 2, 1), 0.06, 0.0, False),
    ("pond_water", (2, 1, 1), 0.04, 0.0, False),
    ("pond_fountain", (2, 1, 2), 0.02, 0.0, False),
    ("street_lamp", (1, 3, 1), 0.0, 0.0, False),
]


def main():
    only = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    os.makedirs(DST_DIR, exist_ok=True)
    ok = True
    for name, grid, thickness, margin, fill_holes in TARGETS:
        if only and name not in only:
            continue
        src = os.path.join(SRC_DIR, name + ".glb")
        dst = os.path.join(DST_DIR, name + "_fractured.glb")
        if not os.path.exists(src):
            print("[cozyf] missing source:", src)
            ok = False
            continue
        shards = bf.fracture_building(
            src, count=0, margin=margin, thickness=thickness, spacing=0.0,
            rng_seed=1, floors=0, reset_scene=True, grid=grid, decimate=1.0,
            fill_holes=fill_holes)
        if not shards:
            print("[cozyf] FAILED (no shards):", name)
            ok = False
            continue
        bf.export_glb(shards, dst)
        print("[cozyf] %-20s grid=%s shards=%d %.0f KB" % (
            name, grid, len(shards), os.path.getsize(dst) / 1024.0))
    print("[cozyf] done ok=%s" % ok)


if __name__ == "__main__":
    main()
