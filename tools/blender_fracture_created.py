"""Fractures the procedural NovaHa assets (tools/blender_make_assets.py) with
deliberately LOW shard counts, and exports the shard GLBs for the game.

The sources are already closed solids, so no Solidify is applied (thickness 0)
and no floor slabs are added (floors 0). Outputs go to
  assets/models/environment/fractured/created/<name>_fractured.glb

Run headless:
  blender.exe --background --python tools/blender_fracture_created.py [-- name ...]
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)

import blender_fracture as bf  # noqa: E402

SRC_DIR = os.path.join(ROOT, "assets", "models", "environment", "created")
DST_DIR = os.path.join(ROOT, "assets", "models", "environment", "fractured", "created")

# name -> seed grid (shards). Kept low on purpose ("keep the fracture low").
TARGETS = [
    ("skyscraper_A", (2, 2, 3)),
    ("skyscraper_B", (2, 2, 3)),
    ("commercial_building", (2, 2, 2)),
    ("commercial_modern", (2, 2, 1)),
    ("office_glass", (2, 2, 3)),
    ("hotel", (2, 2, 2)),
    ("warehouse", (2, 2, 1)),
    ("basketball_court", (2, 2, 2)),
]


def main():
    only = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    os.makedirs(DST_DIR, exist_ok=True)
    ok = True
    for name, grid in TARGETS:
        if only and name not in only:
            continue
        src = os.path.join(SRC_DIR, name + ".glb")
        dst = os.path.join(DST_DIR, name + "_fractured.glb")
        if not os.path.exists(src):
            print("[created] missing source:", src)
            ok = False
            continue
        shards = bf.fracture_building(
            src, count=0, margin=0.0, thickness=0.0, spacing=0.0,
            rng_seed=1, floors=0, reset_scene=True, grid=grid, decimate=1.0)
        if not shards:
            print("[created] FAILED (no shards):", name)
            ok = False
            continue
        bf.export_glb(shards, dst)
        print("[created] %-20s grid=%s shards=%d %.0f KB" % (
            name, grid, len(shards), os.path.getsize(dst) / 1024.0))
    print("[created] done ok=%s" % ok)


if __name__ == "__main__":
    main()
