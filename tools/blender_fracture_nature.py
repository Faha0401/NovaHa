"""Fractures the converted Ultimate Nature Pack assets (assets/models/environment/nature)
with deliberately LOW shard counts and exports the shard GLBs for the game.

Outputs go to:
  assets/models/environment/fractured/nature/<name>_fractured.glb

Run headless:
  blender.exe --background --python tools/blender_fracture_nature.py [-- name ...]
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)

import blender_fracture as bf  # noqa: E402

SRC_DIR = os.path.join(ROOT, "assets", "models", "environment", "nature")
DST_DIR = os.path.join(ROOT, "assets", "models", "environment", "fractured", "nature")

TREES = [
    "CommonTree_1", "CommonTree_3", "CommonTree_5", "CommonTree_Autumn_2",
    "BirchTree_2", "BirchTree_4", "PineTree_1", "PineTree_3",
    "Willow_2",
]
STUMPS = ["TreeStump_Moss"]
ROCKS = [
    "Rock_1", "Rock_2", "Rock_4", "Rock_6",
    "Rock_Moss_1", "Rock_Moss_3", "Rock_Moss_5", "Rock_Moss_7",
]
PLANTS = [
    "Bush_1", "Bush_2", "BushBerries_1", "Plant_1", "Plant_3", "Plant_5",
    "Flowers", "Grass", "Grass_Short", "WoodLog", "WoodLog_Moss", "Lilypad",
]

# name -> seed grid (shards). Kept low: 4 shards for trees, 2 for everything else.
TARGETS = []
for n in TREES:
    TARGETS.append((n, (2, 1, 2)))
for n in STUMPS + ROCKS + PLANTS:
    TARGETS.append((n, (2, 1, 1)))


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
            print("[naturef] missing source:", src)
            ok = False
            continue
        shards = bf.fracture_building(
            src, count=0, margin=0.0, thickness=0.0, spacing=0.0,
            rng_seed=1, floors=0, reset_scene=True, grid=grid, decimate=1.0)
        if not shards:
            print("[naturef] FAILED (no shards):", name)
            ok = False
            continue
        bf.export_glb(shards, dst)
        print("[naturef] %-20s grid=%s shards=%d %.0f KB" % (
            name, grid, len(shards), os.path.getsize(dst) / 1024.0))
    print("[naturef] done ok=%s" % ok)


if __name__ == "__main__":
    main()
