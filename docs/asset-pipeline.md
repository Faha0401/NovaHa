# Asset pipeline

Everything under `res://assets/` is a **GLB**. Everything else — Tripo downloads, FBX packs, .blend files — goes through `raw/` first, which Godot ignores because of the `.gdignore` in it. That way an un-importable FBX never throws errors in the editor.

## Formats

| Source | Ship as | Why |
|---|---|---|
| Tripo character | GLB with rig | native import; skeleton, skin weights and textures in one file |
| FBX prop (asset pack) | → Blender → GLB | Godot can't read FBX at all; the FBX2glTF sidecar is an extra install and fails on some exports |
| Animation | one GLB, one clip per action | gives you one AnimationPlayer with a clip per action |
| Textures | embedded in the GLB | loose PNGs only when several models share an atlas |

## FBX → GLB pass (police car)

1. `raw/police_car/` — drop the FBX **and** its texture folder in there together.
2. Blender → File > Import > FBX, leave *Image Search* on, so textures actually attach.
3. Check scale: a car is about **4.5 m long**. If it imports 450 m, the file was authored in cm — scale by 0.01 and apply.
4. Origin on the ground, centred; `Ctrl+A` → All Transforms.
5. File > Export > glTF 2.0 (`.glb`), +Y up, Apply Modifiers, Selected Objects.
6. Save to `assets/models/props/police_car.glb`.

## Tripo character pass (Cyt)

1. Export **GLB, rigged, no animation** first. You want to see him standing next to the car at the right scale before spending credits on clips.
2. → `assets/models/characters/cyt.glb`.
3. Import in Godot with Root Type `Node3D`, scale 1.0. Wrong size means the source is wrong — fix in Blender, not with the import scale.
4. Characters must face **−Z** (Godot forward). Tripo usually exports facing +Z: rotate 180° in Blender and apply.

## Animation

- Locomotion (idle / walk / run / hit / death) can come from Tripo presets.
- Punch, slam, dome, ult: no preset gives you these. Key them yourself on the same rig.
- **In-place only.** A clip with forward translation fights your movement code and the character drifts.
- Export every clip in **one GLB**: Blender's glTF exporter → Animation mode `Actions` → each action lands in Godot as its own animation.
- Each character keeps its own skeleton, so clips don't transfer for free. Godot retargets via BoneMap + SkeletonProfileHumanoid, set once per character in the import dock. Until you have 2–3 characters sharing a state set, per-character clips are the cheaper path.

## Locomotion clips: the import pass

Two things break on every Tripo/Mixamo locomotion export. Both are fixed at **import time**, by one `EditorScenePostImport` script — `scripts/editor/prepare_locomotion.gd` — so nothing has to be worked around in gameplay code, and re-imports stay correct.

### 1. Travelled root motion

**Every locomotion clip must be in place.** If the animation translates the character, the mesh walks out of its own collision shape and drags behind the camera, because movement belongs to the controller (`scripts/characters/player_controller.gd`), not to the clip.

The exporter authors that travel on the hips bone. On `Cyt_Run.glb` it was **+1.90 m of Z over 2.96 s**. The script pins X and Z of any `Hips` position track to its first key and keeps Y — the vertical bob survives, the horizontal travel does not.

### 2. The "loopable" clip isn't loopable

Tripo ships clips tagged loopable that are not. Measured on `Cyt_Run.glb`, comparing the last key to the first:

| bone | gap |
|---|---|
| RightLeg | 53.3° |
| RightFoot | 38.2° |
| LeftUpLeg | 26.0° |
| Hips | 20.6° |
| Head | 8.4° |

The cause: the 2.96 s clip contains about **4.6 strides**, so it ends mid-stride. Looping it snaps the entire skeleton, and the head is just the most visible part.

No trim point fixes this on its own — the best stride boundary still leaves up to 10° of residual. So the import pass does both halves:

1. Search the clip at 60 Hz (slerped) for the time whose *whole-skeleton* pose is closest to frame 0. That's the real stride boundary — 0.646 s here.
2. Cut there, then ease **every** rotation and position track's tail back onto its frame-0 pose over the last ~15% of the cycle, ending exactly on it.

Result: the clip loops bone-for-bone (worst residual 0.04°, i.e. float noise) and still runs forward. Reversing the clip (ping-pong) also hides the seam, but it makes the legs backpedal for half of every cycle, so don't.

### Wiring a clip up

Per file — either **Import dock → Advanced Import Settings → Import Script**, or by adding this line to the `.glb.import` file:

```
import_script/path="res://scripts/editor/prepare_locomotion.gd"
```

Do this for **every** locomotion GLB (idle, walk, run). Edit `.import` files in the editor or with a text editor, never with shell one-liners — losing the newlines corrupts the file.

Only clips whose name contains `loop` get the loop treatment (`loop_name_hint`). Clips that are *supposed* to move the body (a dash, a knockback) should not use this script — those want the `AnimationPlayer`'s `root_motion_track` fed into the controller instead.

### Verifying

```
godot --headless --path . --script res://tools/probe_loop.gd     # is the clip a closed loop?
godot --path . tools/motion_test.tscn --write-movie <dir>/f.png --fixed-fps 30
```

The first prints the worst first-vs-last bone delta and a SEAMLESS/GAP verdict. The second presses `move_forward` through the real input map for 240 frames and prints `travelled` (should climb) against `drift` (distance between the hips bone and the body — must stay flat, not accumulate).

## Generated clips (stand-in idle and attack)

Two clips do not exist as GLB files; they are built at runtime into a separate
`generated` AnimationLibrary, so replacing them later is a one-file change and no
import settings are involved.

- `scripts/characters/idle_pose.gd` — upright stand-in idle from the rig's rest
  pose plus a time-averaged arm pose from the run clip.
- `scripts/characters/attack_wheel.gd` — the two-handed wheel-swing attack, baked
  from the `KEYS` table at 30 fps. Two things about it are load-bearing:
  - The pose table is in **character space**: pitch swings a limb backward, roll
    is mirrored per side. Armature rotations sit above the bone chain, so the
    builder derives that extra rotation from the rest pose (`rig`) before
    conjugating any delta; without it pitch and roll land on the wrong axes.
  - The **legs are never authored**. Two variants are built from the same arm
    keys: `AttackWheel` copies the run cycle's leg and hip-height tracks onto the
    attack's frame grid (wrapped to its 0.646 s length) so the swing works while
    moving, and `AttackWheelStand` holds the legs at rest so a stationary
    character does not jog in place. The controller picks between them at the
    moment of the swing from the movement input — never mid-clip, which would
    pop.

Two one-shot gestures are authored the same way, by a small key table in
`scripts/characters/gesture_pose.gd` (no run clip is borrowed, legs stay planted):

- `SpecialCall` (1.10 s) — left hand up beside the ear like taking a call, right arm
  swung straight out in front like giving directions; holds, then returns to rest.
- `UltDomain` (0.85 s, shortened; non-rooting — the controller plays it while Cyt can still move/jump) — right fist raised in front of the face for the domain
  sign, holds, then returns to rest.

The table is a dozen numbers per key — spine pitch, head pitch, and per arm a swing, a
sideways roll, a horizontal yaw, an elbow bend and a "undo the rig's rest curl" factor,
plus the timing curve. Yaw is what points an arm forward; the rest pose holds the arms
out to the sides, so pitch alone only lifts them.

Both are verified with `tools/pose_test.tscn` (side view, prints lean) and
`tools/attack_test.tscn` (prints hand height, foot separation and lean for a
standing attack and then a moving one); `tools/gesture_test.tscn` prints the same
measurements for the two gestures.


## Budgets

- Character: 3–8k tris, 1024 texture, one material.
- Prop: 1–3k tris, 512–1024 texture.
- Static props get a box or convex hull collision added in Godot — never the Tripo mesh as collision.

## Environment: Building Set and breakable shards

`assets/models/environment/Building Set A/` holds a Kenney-style city kit
(`building_A.gltf` .. `building_H.gltf`, `base`, boxes, roads, cars, street props),
each building a single mesh using `citybits_texture.png`. Each one is wrapped as a
plain scene with the same filename under `scenes/world/buildings/`:

```
scenes/world/buildings/building_{A..H}.tscn   (Node3D, script fractured_building.gd)
  |-- Model                              (fractured glb, 16-24 shard meshes, baked scale 5/3)
  |-- Base                               (base.gltf, baked scale 5/3 -> 3.33 x 3.33 x 0.167 m)
  `-- StaticBody3D                       (layer 1)
        |-- BaseSlab (BoxShape3D, y 0..0.167)
```

The whole block is a **static scene**: `scenes/world/city.tscn`, instanced as
`Main/Level/City`. `tools/build_city_scene.gd` builds it from its layout table
(`godot --headless --path . --script tools/build_city_scene.gd`): ground 120×120,
boundary blocks, fountain, crates/cover, and the 8 building scenes as instanced
children — so buildings and props are visible, selectable and movable in the
Godot editor (no runtime spawning). Re-running the builder overwrites hand edits
in `city.tscn`. Current building placements (spawn at z=30 looking toward -Z):
front row z=14 — A (-8.4,0,14), C (-4.2,0,14), H (0,0,14), B (4.2,0,14),
D (8.4,0,14); back row z=6 — E (-4.2,0,6), F (0,0,6), G (4.2,0,6); all yaw 0.
The small size is **baked into the building scenes** (`Model`/`Base` scale 5/3,
`BaseSlab` 3.333×0.167×3.333 m), so every building instance, and every building
you drag from `scenes/world/buildings/` into the editor, has **root scale 1**
(`BUILDING_ROOT_SCALE := 1.0` in `tools/build_city_scene.gd`) and is already at
the city's size: A/B ≈2.75 m, C–G ≈3.92 m, H ≈5.08 m tall. Do not scale only
`Model`/`Base` — keep the whole scene at 1 and scale the root if you ever need
a different size. Scale history: 5× → 1.667× → 5× → root scale 1/3 → baked 5/3
with root scale 1 (current). The editor's free camera is not the game camera;
judge gaps through the `GameViewCamera` preview.

**Editor preview of the game camera:** `main.tscn` has a `GameViewCamera`
(Camera3D, `current = false`) at the player's exact spawn camera pose
(position 0, 2.674, 32.543; rotation -12° pitch; FOV 70; spring arm 2.6 m,
pivot height 1.35 m). Select it in the editor and click the Preview eye icon to
build the city exactly as the game frames it; it never takes over at runtime.

Each `Model` is a Cell Fracture result in
`assets/models/environment/fractured/building_{X}_fractured.glb` (16–24 shards,
baked as separate mesh objects `Shard_000…`; textured facade +
`fracture_concrete` cut faces + concrete floor slabs at the storey lines).
On `_ready`, `scripts/world/fractured_building.gd` gives every shard a
`StaticBody3D` collider on the Destructible layer (16) attached as a child of the
shard mesh, so the intact building collides exactly and a destroyed shard leaves a
real hole. Two things had to be fixed together (2026-12-15):

- **Collider shape is hybrid, not all convex hulls** (`scripts/world/fractured_building.gd`).
  A convex hull of a concave shard bulges outside the visible mesh, which made the
  player hit invisible walls in building recesses / next to lamp arms. `_collect_shards()`
  now counts faces per shard and uses `view.mesh.create_convex_shape()` only when the
  average tris per shard exceeds `@export var convex_hull_avg_tris: int = 2500`
  (otherwise exact `create_trimesh_shape()`). Measured averages: buildings/cars/
  trees/lamps stay trimesh; only the dense StreetProps `Veh_BoxTruck` (8 shards,
  62144 tris) and `Veh_Van_Bakery` (6 shards, 99742 tris) take the convex hull.
- **Physics engine is Jolt** (`project.godot` → `[physics] 3d/physics_engine="Jolt Physics"`).
  Under GodotPhysics, capsule-vs-trimesh `move_and_slide` against the intact shards
  cost 21 ms/frame at a traffic light, 10 ms at a streetlight, 2.9 ms at a building
  wall or car (`tools/_timing.gd` 110-frame walk probe, median frame). Jolt gives
  the same exact colliders at 0.46 / 0.58 / 0.16 ms (trafficlight / streetlight /
  building wall) and 0.30 ms at the sedan — no lag, no air walls. Debris keeps its
  convex-hull RigidBody3D shapes on layer 0.
The base platform stays walkable through its separate `BaseSlab` box.
Shards follow the `shards_total()` / `shards_standing()` counters used by
`tools/buildings_probe.gd` (all 8 load: A/B/E/F/G 18 shards, C 16, D/H 24; a hit
at local (0,0.8,1.3) radius 1.0 breaks 10–21 shards, all debris gone after ~4.8 s).
The un-fractured originals (models with base, no colliders; plain GLB for
inspection in Blender) are exported outside the project at
`NovaHa/unfractured_buildings/building_{A..H}_intact.glb`.

Runtime destruction flow:

- `damage_at(center_world, radius, damage)` is called through the `destructible`
  group. The wheel slam calls it 0.65 s into the swing at `player + facing`, radius
  1.8 m (`slam_radius`, `slam_hit_time` in `player_controller.gd`); the police car
  calls it every physics frame along its path with radius 1.0 m (`hit_radius`).
- A shard whose AABB is within the radius of the hit point breaks: its mesh is
  hidden, its static collider freed, and a `RigidBody3D` (`debris` group, layer 0,
  mask 1) with the same mesh and a convex-hull collider is spawned on the building's
  parent with a launch impulse away from the hit. Physics drops scale from a
  RigidBody3D, so the mesh scale is kept on the mesh child and baked into
  the hull points.
- Collapse: 0.15 s after a shard breaks, the intact shard above it with the largest
  XZ footprint overlap is also broken if the overlap is at least 30% of the smaller
  footprint. `collapse_layers` (default 2) caps how many levels above the hit a
  single impact can knock over, so a hit no longer sends a wave to the roof.
- Debris stays 3.5 s then scales to zero over 0.5 s and frees itself.

Measurements came from `tools/blender_probe.py`, a headless Blender probe (import
one glTF, print world bounds, z-band bounds and Cell Fracture availability):

```
blender.exe --background --factory-startup --python tools/blender_probe.py -- "assets/models/environment/Building Set A/building_H.gltf"
```

building_H: 3336 verts, 1885 tris, 1 material, 1 UV layer; model bounds 2.007 x 2.0 x
3.05 (x5 -> 10.03 x 10 x 15.25 m); base slab 2 x 2 x 0.105 (x5 -> 0.525 m tall);
walls above 0.118 are 6.5 m deep (z = -0.65..0.65 model units). Scaling a building is
one number on its `Model`/`Base` nodes and the `BaseSlab` box (currently 5).

### Fracture pieces: Cell Fracture headless (`tools/blender_fracture.py`)

The Cell Fracture extension (`bl_ext.blender_org.cell_fracture`, installed from
extensions.blender.org in the user's Blender 5.3 profile) is driven from a headless
script, so no Blender GUI or MCP is needed:

```
blender.exe --background --python tools/blender_fracture.py -- \
  "assets/models/environment/Building Set A/building_H_withoutBase.gltf" \
  assets/models/environment/fractured/building_H_fractured.glb \
  [count] [margin] [thickness] [spacing] [seed] [floors]
```

Defaults: count 20, margin 0.0, thickness **0.010** (model units, ×5 → ~5 cm
wall), spacing 0 (auto = cube grid sized for `count`), seed 1, floors 0 (0/1 = no
slabs). The input is the `*_withoutBase` mesh so the base slab stays a separate
walkable model. Use **margin 0.0**: shards then meet exactly (watertight). A
positive margin (0.001) was tried to hide seam z-fighting and turned out to open
thin dark gaps/dashes along the cuts — that was the "z-fighting" in screenshots.
The real z-fighting cause was the wall thickness: the kit's window sills/trims are
zero-thickness or ~0.04 model units thick, so Solidify at 0.06 pushed the inner
shell past the outer face and the Boolean produced crossing/inverted shells →
hatched black patches on the sills. Dropping thickness to 0.010 removes it
(verified in Blender near renders and in Godot; Godot's Compatibility renderer has
no material-level depth bias for opaque faces, so fixing geometry is the way).
Result for building_H (thickness 0.010, floors 4): 24 shards, ~10k verts (glTF
~27k after split), ~16.6k tris, GLB ~1.0 MB. Shard counts after re-fracture:
A/B/E/F/G 18, C 16, D/H 24. Shards keep the building's `citybits_texture` outer
faces and use a second material (`fracture_concrete`, index 1) on the cut faces and
floor slabs, so the inside reads as plain concrete. The Boolean outputs are closed
solids (boundary edges 0 before export; the glTF import splits verts only because
of per-face normals).

Floor slabs (`add_floor_slabs`): closed concrete boxes appended to the building
mesh *after* Solidify and *before* the Boolean, at each storey line
`lo.z + (hi.z - lo.z)/floors * k` (slab_thickness 0.035, inset 0.012 so the slab
sits a hair inside the wall's inner face and never pokes through the facade nor
fuses with the walls). They are part of the shards, so floors break with the wall.
Storey counts: A/B 2, C–G 3, H 4.

The un-fractured models are exported to `NovaHa/unfractured_buildings/` (outside
the game project) as self-contained GLBs (base included; glTF has no colliders):
`blender.exe --background --python ...` — import `building_X.gltf`, export GLB.
Useful for comparing before/after in Blender or as a reference.

Things that were needed to make the addon behave on this kit (all in the script):

- Kit buildings are **single-surface shells**: 589 islands, 2459 non-manifold edges,
  mixed normals. The script recalcs normals outward and applies Solidify (thickness
  above, offset -1) so the Boolean gets a closed solid with real wall thickness.
- Cell Fracture's own Boolean modifier uses the default EXACT solver, which
  silently returns empty meshes for many cells on this mesh. The script does its
  own cell object + Boolean INTERSECT with solver `MANIFOLD` (fallback `FLOAT`).
  The solver choice is what turned "3 tiny fragments" into 24 full shards.
- Seeds come from a jittered grid (a small helper vertex cloud, or the addon's
  `VERT_CHILD` path) instead of random mesh vertices: random vertices cluster on
  trim/windows and produce one giant shard plus crumbs.
- The addon does not remove the source object in the installed version -
  `use_remove_original` only applies to recursion. The script removes it before
  export.
- `use_island_split` must be OFF: split-on gives 601 objects (one per window/trim
  island) instead of 12 shards.

Cell Fracture parameters worth tuning for shard look (Blender "Cell fracture"
panel): **Source Limit** = number of seeds (more = smaller, more pieces); **Noise**
jitters seeds (irregular sizes); **Recursion** (with Chance / Size selection)
subdivides chosen chunks again for small debris; **Scale** (cell_scale) stretches
cells per axis; **Margin** (0.001-0.005) adds a tiny gap between pieces; **Sharp
Edges / Apply Split Edge / Match Data** keep shading crisp; **Island Split** on for
disconnected windows; **Recenter** puts each shard origin at its own centre.
In this script those map to `count`, `spacing`/seed jitter, wall `thickness`
(Solidify), and `margin` (default 0.0 = flush seams; a positive margin opens a
visible dark gap at ×5).

### Breakable props (13 non-building assets)

The same pipeline is batch-run for the 13 street props of the kit by
`tools/blender_fracture_props.py` (headless: `blender.exe --background --python
tools/blender_fracture_props.py`, optional `-- <name>...` filter). Each prop becomes
`assets/models/environment/fractured/<name>_fractured.glb`, with the model's own
thickness (0.002–0.008 model units) and shard counts: bench 4, box_A 4, box_B 2,
bush 12, dumpster 12, firehydrant 12, streetlight 7, trafficlight_A 5,
trafficlight_B 5, trafficlight_C 4, trash_A 4, trash_B 2, watertower 8 (small
props use a smaller seed count so boxes/trash cans/bench break into a few pieces
instead of dust). Roads and `base` are not fractured; the 5 kit cars are (see the next section).

`tools/build_prop_scenes.gd` wraps each GLB as a scene under `scenes/world/props/`
(root Node3D with `scripts/world/fractured_building.gd`, `collapse_layers = 0`, so
a prop only breaks when directly hit — no "shard above" cascade — and a `debris_mass`
matched to the prop). `Model` is scaled **5/3** inside the scene, so a prop scene
dropped into the city at root scale 1 is already the same net size as the city's
buildings (building scenes are also baked at 5/3 with root scale 1). The props are
not placed in `city.tscn` yet — instantiate the scenes there from the editor.

Boolean pitfall fixed in `intersect_with_building`: cells that land in empty air
give an empty Boolean and are dropped (returns None); the helper cell object must
be deleted too, otherwise the scene still holds it and `export_scene.gltf(...,
use_selection=False)` writes it into the GLB as an unclipped slab ~0.05 units
outside the prop bounds. The script now removes rejected cells and validates every
result (inside the source bounds, has both facade material 0 and cut material),
and `export_glb` selects only the shards. Check after re-export: every shard's
world bounds stay inside the source prop's bounds (verified for all 13: max excess
≤ 0.008, no outliers).

### Roads (static) and cars (breakable)

Kit supply in `assets/models/environment/Building Set A/`: `road_straight`,
`road_corner`, `road_corner_curved`, `road_junction`, `road_straight_crossing`,
`road_tsplit` (one mesh, 2×2×0.1 model units, 58–172 tris — bottom z 0.0, asphalt
surface z 0.073, raised kerbs/sidewalk z 0.1) and `car_hatchback`, `car_police`,
`car_sedan`, `car_stationwagon`, `car_taxi` (5 objects: body + 4 wheels; width 0.42,
length 0.81–0.94, bottom z −0.06). Note the kit `car_police` is unrelated to
`scenes/vehicles/police_car.tscn` (the Q special's Cyt `Police Sports`).

`tools/build_road_car_scenes.gd` (run headless with `--script`) builds 12 scenes, all
with **scene origin = ground level** (place at y = 0):

- `scenes/world/roads/<name>.tscn` — root StaticBody3D (layer 1, mask 0), `Model` gltf
  instance scale **5/3** at y 0, `Shape` BoxShape3D `(3.333, 0.121667, 3.333)` at
  y 0.060833 so the collider top is the asphalt (`ROAD_SURFACE_Z = 0.073 × 5/3`).
  The kit's 0.1 model-unit kerbs/sidewalk rise 4.5 cm above the asphalt (visual only,
  no collider) and top out at 0.1667 m.
- `road_plain.tscn` — the kit's plain grey `base.gltf` slab (2×2×0.1 model units)
  reused as the default unmarked road tile, **not sunk**: `Model` at y 0, collider box
  `(3.333, 0.166667, 3.333)` at y 0.083333 → top 0.1667, flush with the kit kerbs and
  with the 0.1667 m building `BaseSlab` tops.
- `scenes/vehicles/cars/<name>.tscn` — root Node3D with `scripts/world/fractured_building.gd`
  (`collapse_layers = 0`, `debris_mass = 12`), `Model` = fractured glb instance scale 5/3
  lifted by `(-bottom + ROAD_SURFACE_Z) × 5/3 = 0.221667` so the tyres rest on the road
  asphalt 0.121667 m above the scene origin; no static box — shard colliders
  (layer 16; exact trimesh, convex hull only for high-poly shards — see the collider
  policy above) are built at runtime. Place a car at **y = 0**
  in the city, like a building
  or a road tile: drop it onto a road tile and it sits on the asphalt.

Road orientation at yaw 0: `road_straight` runs along **Z**; `road_corner` and the
rounded `road_corner_curved` open **south + east** (corner yaw map: 0 = S+E,
90 = E+N, 180 = N+W, 270 = W+S); `road_tsplit` opens north / south / east
(0 = N+S+E, 90 = W+E+N, 270 = W+E+S); `road_straight_crossing` is a straight Z road
with a zebra crossing; `road_junction` is a 4-way cross. Use yaw 90 for an east-west
straight. (All tiles are 3.3333 m squares, so on the 3.3333 grid neighbours touch
exactly.)

Car fracture: `tools/blender_fracture_cars.py` runs `fracture_building` on the 5 kit
cars (multi-object gltf is joined into one mesh first; count 8, thickness 0.004,
margin 0) → `assets/models/environment/fractured/car_*_fractured.glb`: hatchback 6
shards / 4960 verts / 8812 tris, police 12, sedan 8, stationwagon 8, taxi 12. The
builder scene is exported before Godot knows it: run `godot --headless --path . --import`
first; when the car scene had no fractured model the builder leaves the old static
box scene in place, so check every `car_*.tscn` has `script =` afterwards.

City placement: the original sample layout in `tools/build_city_scene.gd` is main
street z = 19.0, 11 tiles yaw 90 at x = −16.667 … 16.667, T-junction at x = 0 (yaw 270),
zebra at x = 3.333, branch along x = 0 at z = 22.333 / 25.667 / 29.0 (yaw 0), cars at
(−13.333, 19.55, 90), (−10.0, 19.55, 90), (10.0, 19.55, 270), (13.333, 19.55, 270),
police at (0.75, 26.4, 0), crates at (−8.4, 0.6, 22.4) / (−9.8, 0.6, 22.4).
`scenes/world/city.tscn` is hand-edited now: the user moved the buildings and the
roads must sit at the same layer as them. Do not re-run `tools/build_city_scene.gd`
unless you want the sample layout back.

Road network rebuilt in `scenes/world/city.tscn` (2026-12-15, text-level edit that kept
every building/prop/car/Ground as the user laid it out) — 73 road nodes on the
3.333 m grid, all at y = 0, replacing the earlier single loop:

- Central rounded loop around the building block: `RoadLoopSW` (−13.333, 19) yaw 90,
  `RoadLoopSE` (16.667, 19) yaw 180, `RoadLoopNE` (16.667, 9) yaw 270, `RoadLoopNW`
  (−13.333, 9) yaw 0 (`road_corner_curved`); west leg x = −13.333 (`RoadLoopWest1/2`
  z 15.667 / 12.333), east leg x = 16.667 (`RoadLoopEast1/2`), north leg z = 9
  (`RoadLoopNorth1..8`, x = −10 … 13.333, T-splits at −6.667 and 10 yaw 90).
- Main street z = 19: `RoadMain01..12`, x = −26.667 … 13.333; T-splits at x = −6.667 /
  0 / 10 (yaw 270), zebra at x = 3.333; branch `RoadBranch01..03` along x = 0 at
  z = 22.333 / 25.667 / 32.333 (runs off the south edge).
- West off-plane streets: `RoadWestA1..4` at z = 15.667, x = −16.667, −20, −23.333,
  −26.667; `RoadWestB1..3` at z = 12.333, x = −16.667, −20, −23.333.
- East off-plane streets: `RoadEastA1/A2` at (20, 15.667) / (23.333, 15.667);
  `RoadEastB1` at (20, 12.333).
- North off-plane roads: verticals x = −6.667 and 10 (`RoadNorthV1_1..5` /
  `RoadNorthV2_1..5`, z = 5.667, 2.333, −1, −4.333, −7.667) crossing the far-north
  street `RoadFarNorth01..14` at z = −4.333 (x = −23.333 … 20; junctions at −6.667, 10).
- South: verticals x = −6.667 and 10 (`RoadSouthV1_1/2`, `RoadSouthV2_1/2`, z 22.333 /
  25.667) turning at `RoadSouthCorner1` (−6.667, 29) yaw 90 and `RoadSouthCorner2`
  (10, 29) yaw 180 into cross street z = 29 (`RoadSouthStreet1..3`, 4-way junction
  `RoadSouthJunction` at (0, 29) where the branch passes).

Ext resources: `road_corner_curved.tscn` id `50_curve`, `road_junction.tscn` id
`60_junc`. The user's earlier off-grid east-loop attempts were removed. `RoadPlain` /
`RoadPlain2`, the Ground children and placement of buildings/props/cars are untouched.
Verified: top-down ortho render shows the rounded loop plus roads running off the
plane in all four directions; main render 35 frames clean under Jolt. Running
`tools/build_city_scene.gd` still overwrites the hand-edited city with the sample layout.

Invisible leftover colliders (same day): the greybox cover bodies whose visible `Mesh`
children were deleted (`Crate01`, `Crate02`, `Crate05`, `Fountain`, `CoverBar02` and
empty `CoverBar01`) kept only their `CollisionShape3D`, producing invisible blocks in
the city that could not be click-selected in the editor. Those six nodes were removed
from `scenes/world/city.tscn`; `EndNorth/EndSouth/SideWest/SideEast` at ±52 stay as
deliberate invisible map-boundary walls.

Ground-layer convention (the fix after the mismatch): roads, buildings, crates, the
plain tile and cars are all placed at **y = 0**; only the scene content carries the
height (asphalt top 0.1217, kerb / `road_plain` / building base-slab top 0.1667, car
tyres rest on the asphalt because the car scene lifts its own `Model`). Every
placeable scene is therefore self-contained: drop a road, a plain tile, a car or a
building at y = 0 and its content is at the right height — no per-node height fixing
needed. Roads used to be sunk by the asphalt height (`ROAD_Y ≈ −0.1017`, so the
asphalt was only 2 cm above the ground while buildings and the plain tile sat higher)
— that put the road and the buildings on different layers; both
`tools/build_road_car_scenes.gd` and the 19 hand-placed road/car nodes in
`scenes/world/city.tscn` were updated back to y = 0 (the city node list keeps the
user's own building/prop positions; only the y of `Road*` and `Car*` nodes was
rewritten). The player has `step_height = 0.3` in
`scripts/characters/player_controller.gd` (`_try_step_up`: test forward, up, forward,
then drop-down hit with a floor normal check via `test_move`, so it also works against
trimesh shards) — the 0.12 m asphalt step and the 0.167 m kerb/base step are walked
without jumping. Verified: spawn on branch road y 0.1219, road 0.1216, plain road
0.1668, base slab 0.1668, ground 0.0002, and main scene renders 35 frames clean.
If your Godot editor still has the old `city.tscn` open, use Scene → Reload Saved
Scene (saving the stale copy would undo the patch).

### Nature set (Ultimate Nature pack) + Mini Cozy Park garden (2026-12-15)

The old forest scenes (`scenes/world/forest/`, 61 breakable scenes) and the old kit
garden grid (grass tile / cobblestone / fence / flower clusters / old fountain) were
removed on 2026-12-15; the old forest builder scripts were deleted too.

Sources:
- Ultimate Nature pack folders (105 assets) → 30 picked and converted by
  `tools/blender_convert_nature.py` into `assets/models/environment/nature/<name>.glb`
  (OBJ/MTL, 1 unit = 1 m, bottom at z=0, closed): trees 10 (CommonTree_1/3/5,
  CommonTree_Autumn_2, BirchTree_2/4, PineTree_1/3, Willow_2, TreeStump_Moss),
  rocks 8 (Rock_1/2/4/6, Rock_Moss_1/3/5/7), plants 12 (Bush_1/2, BushBerries_1,
  Plant_1/3/5, Flowers, Grass, Grass_Short, WoodLog, WoodLog_Moss, Lilypad).
- `Mini_Cozy_Park.glb` → `-- cozy` extracts 5 pieces to
  `assets/models/environment/nature/cozy/` (park_terrain 25×25 m with pond bowl,
  park_walking_paths, pond_shoreline, pond_water, pond_fountain) + copies
  `street_lamp.glb` (3.58 m). `tools/build_nature_scenes.gd` scales them by
  PARK_SCALE 0.4 (tiles 10 m; pond parts keep their Blender offset: Godot z −1.2).

Fracture: `tools/blender_fracture_nature.py` uses `tools/blender_fracture.py`
(`fracture_building(..., count=0, margin=0, thickness=0, spacing=0, grid=grid,
decimate=1.0)` — grid product must be ≥2). Trees (2,1,2) = 4 shards; everything else
(2,1,1) = 2 shards (low on purpose, `collapse_layers = 0`).
Scenes: `tools/build_nature_scenes.gd` builds 30 breakable scenes
`scenes/world/nature/<name>.tscn` (root `fractured_building.gd`, Model = fractured glb,
`debris_mass`: trees 20, stump 8, rocks 10, plants 4 — Flowers/Grass/Grass_Short/Lilypad
1, WoodLog 6, Bush* 4) plus 6 breakable `cozy_<piece>.tscn` (see "Whole park destructible"
below; they were static trimesh scenes until 2026-12-16).

Garden in `scenes/world/city.tscn` (replaces the old 4×3 grid): `ParkTerrain` etc. at
(1.667, 0.167, 2.333); 4 `ParkLamp` (cozy street_lamp) at the path corners; 4 existing
`Prop_Bench` instances around the pond; 6 species of new trees, bushes/plants/flowers/
grass/rocks/log/stump; 2 `ParkLily` on the pond water (y 0.146). Trees elsewhere: 18
`CityTree*` (CommonTree/Birch/Pine/Autumn), 14 `CityBush*`, 6 `CityFlower*`, 6
`CityRock*` + `CityLog01`/`CityStump01` spread over the city (old kit cluster foliage
and old forest scenes removed).

### Ground fill + duplicate cleanup (2026-12-15)

- Old `RoadPlain` tiles (root and the one under `Ground`, y 0.045 / 0.5 local) removed;
  103 `PaveFill_ii_jj` instances of `road_plain.tscn` added at y = −0.003 on every 14×12
  grid cell (cell centres x = −23.333 + 3.333·i, z = −7.667 + 3.333·j) that has no road
  tile (68 road cells kept), so the whole plane is light-grey pavement flush with the
  roads and the dark ground never shows. `Ground` material albedo 0.30 → 0.47 grey-blue.
- Duplicates removed: `TrashA3`, `TL_SV2`, `LampNew28`, `RoadFarNorth11` (previously
  `TrafficlightA2` and a duplicate main-street tile).
- Verified: top-down render, main render 35 frames clean, probe destructibles = 288,
  ray hits ParkTerrain y=0.167 / PondShoreline 0.168 / PondFountain 0.311,
  ParkTree0 4→0 shards + 4 debris, rock 2→0.

### StreetProps set 2 (26 props + 2 vehicles, breakable, not placed in the city)

Source **`assets/models/environment/StreetProps/`** — 28 GLBs from the "new set"
pack (Barrier, Bench, Bicycle, BikeRack, Bollard, BusStopSign, Cone, Crates,
Dumpster, Dumpster_Blue, ElectricBox, FruitStand, HotDogCart, Hydrant,
LampClassic, Mailbox, NewsBoxes, ParkingMeter, Planter, StopSign, StreetLamp,
TrashBags, TrashCan, Tree_Round, Vending_Cola, Vending_Water, Veh_BoxTruck,
Veh_Van_Bakery). Palette texture + `M_DS_Glass` on a few; authored at **1 unit =
1 m** (unlike the Building Set, which is 5× off), origin on the ground, front −Y
in Blender (+Z in Godot). Many shells are open (e.g. Crates 1120, Tree_Round
1678 boundary edges), so the Solidify + Boolean fracture pipeline is still needed.

`tools/blender_fracture_street_props.py` → `assets/models/environment/fractured/street_props/<Name>_fractured.glb`.
It calls `blender_fracture.fracture_building` with two new parameters:

- `grid=(nx, ny, nz)` — explicit seed grid over the bounds, overriding the
  spacing-derived auto grid. Shards 3–10 by asset size: Bollard/Cone/Hydrant/
  Mailbox/ParkingMeter/TrashCan (1,1,3)=3, Crates/ElectricBox/Planter/
  TrashBags (2,1,2)=4, Vending boxes (1,1,4)=4, BusStopSign/StopSign (1,1,5)=5,
  Bicycle/BikeRack/NewsBoxes/LampClassic (3,1,2)/(1,1,6)=6, Barrier/Bench/
  Dumpster/Dumpster_Blue/FruitStand/HotDogCart/Tree_Round (2..4,1..2,2)=8,
  StreetLamp (1,1,8)=6 (two cells miss the pole), BoxTruck (4,1,2)=8,
  Van_Bakery (3,1,2)=6. Thickness 0.006–0.020 model units (1:1 here, so it is
  scaled down 1/3 with the display).
- `decimate=0.10` — Collapse modifier right after the normals fix (before
  Solidify). The vehicles ship ~87k / ~139k tris per source (BoxTruck 384k,
  Van 643k after fracture-boundary slicing — 22.6 / 40.1 MB GLBs without it);
  after Decimate the GLBs are 3.9 / 6.3 MB with 62k / 100k tris, matching the
  source's triangle density rather than the boolean's n-gon soup.

`tools/build_street_prop_scenes.gd` (run headless via `--script` after
`godot --import`) builds `scenes/world/street_props/<Name>.tscn` — root Node3D
named from the GLB (`Prop_Bench`, `Veh_BoxTruck`, …) with `fractured_building.gd`,
`collapse_layers = 0`, Model = fractured GLB scaled **`DISPLAY_SCALE = 1/3`** so
the pieces match the miniature city (bench 0.67 m, street lamp 1.87 m,
Tree_Round 2.15×1.98×1.92 m, BoxTruck 2.40×1.14×0.89 m — the old kit props are
about bench 0.67 m / old streetlight ~1.6 m), `debris_mass = clamp(2·longest², 2, 40)`.
Smoke probe (temp SceneTree): 28 scenes → 28 destructibles, 152 shards total
(3–8 per scene); a `damage_at` with radius 0.8 at +Y0.4 breaks 149 of 152
(3 far shards outside the radius stay standing), no script errors.


### Created set (garden, towers, storefront, fountain, court) + basketball

`tools/blender_make_assets.py` (headless Blender) procedurally builds thirteen
low-poly assets from box/cylinder/ring/arc/sphere primitives with per-face flat
materials (all closed, zero boundary/non-manifold edges) into
`assets/models/environment/created/`. The stone road tile is built separately
by `tools/blender_stone_path.py` (see below):

| asset | size (m) | verts / tris | fracture grid | shards |
|---|---|---|---|---|
| grass_tile | 3.33 x 3.33 x 0.09 | 64 / 108 | 2x2x1 | 4 |
| stone_path (stone road) | 3.33 x 3.33 x 0.12 | 134 stones / 7688 tris | 2x2x1 | 4 |
| fence | 3.33 x 1.06 x 0.17 | 152 / 228 | 3x1x1 | 3 |
| flowers_a (pink/white) | 0.77 x 0.77 x 0.05 | 518 / 868 | 2x2x1 | 4 |
| flowers_b (yellow/orange) | 0.79 x 0.68 x 0.04 | 516 / 864 | 2x2x1 | 4 |
| flowers_c (purple/white) | 0.87 x 0.79 x 0.05 | 592 / 992 | 2x2x1 | 4 |
| fountain | 3.40 x 3.40 x 2.34 | 398 / 748 | 2x2x2 | 8 |
| skyscraper_a | 3.33 x 3.33 x 13.25 | 520 / 780 | 2x2x3 | 12 |
| skyscraper_b | 3.33 x 3.33 x 10.33 | 400 / 600 | 2x2x3 | 12 |
| commercial_building | 3.33 x 3.68 x 4.59 | 1572 / 2392 | 2x2x2 | 8 |
| commercial_modern | 3.33 x 3.92 x 3.33 | 626 / 944 | 2x2x1 | 4 |
| office_glass | 3.33 x 3.94 x 6.42 | 984 / 1484 | 2x2x3 | 12 |
| hotel | 3.33 x 3.69 x 4.55 | 3172 / 4768 | 2x2x2 | 8 |
| warehouse | 3.33 x 3.64 x 2.67 | 988 / 1492 | 2x2x1 | 4 |
| basketball_court | 6.20 x 4.40 x 2.40 | 528 / 888 | 2x2x2 | 8 |

Details: `stone_path` is a **real stone road**, not hex plates: assembled from
the kit's own low-poly rock assets (`assets/models/environment/Trees/Rock_1_A..F`,
`Rock_2_A/B`, `Rock_3_A..D`) by `tools/blender_stone_path.py` — 12 rock shapes
squashed to cobbles (0.22-0.40 m wide, 0.035-0.085 m tall), laid in 134 wavy,
slightly rotated courses with irregular joints over a dark soil bed
(3.33 × 3.33 × 0.03 m; material `stone_road_soil`). Rock faces keep the kit
"forest" palette texture/UVs; the soil bed is a second flat-colour material.
The glTF UV-seam split verts are welded by position (`remove_doubles` 0.1 mm)
so every rock is a closed solid (boundary 0, non-manifold 0) before the
fracture step. Rebuild: `blender --background --python tools/blender_stone_path.py`
then `tools/blender_fracture_created.py -- garden_stone_path` (2x2x1 -> 4
shards, 8884 tris after cut).
`garden_flowers` was replaced by three **blossom-only** clusters (a/b/c:
7 / 6 / 8 flowers, 5 / 6 / 5 petals, no stems or leaf pad) so they can sit on
top of bushes; the lowest blossom bottom is z 0.001 (cluster height ~0.05 m).
`commercial_building` is now detailed like the kit buildings: window
lintels/sills/jambs, glass, mullions, shutters, storefront with wood door +
knob + step, framed shop windows, striped awning, sign strip, corner pilasters,
band courses, flower boxes, roof cornice + parapet + AC unit + vent pipe
(13 materials, 1572 verts).
The four commercial additions (reworked detail level, fronts AND backs detailed;
bases and plinths use the `road_base` material sampled from the kit `base.gltf` /
road tiles, sRGB ~(128,136,144), replacing the old near-white `concrete` base):
`commercial_modern` (single-storey white shop: 4 glazed bays with metal mullions,
double glass door at 0.32, wood/orange canopy + fascia + kick band, back glass bays
+ service door + step, side windows + sign panels, roof AC/vent; 12 materials),
`office_glass` (6 x 0.85 m floors: dark glass body, metal mullion grid + wrap floor
bands on all 4 sides, white corner piers, white portal + slim metal canopy + gold
sign, shop windows at ground, back service door + window, roof bulkhead/AC/mast),
`hotel` (4 x 0.90 m brick floors: concrete plinth, cream bands + cornice, framed
shuttered windows front / plain back / sides, small balconies with metal rails,
wood double-door lobby + sidelights + canopy + gold sign, back fire-escape
platforms + ladder, roof water tank on legs + AC + vent; 15 materials),
`warehouse` (grey panel hall 3.00 x 2.70 x 2.05 m: rib pilasters, white fascia
with orange sign bar, two slatted roller doors + loading aprons front, one roller
+ service door + high strip windows back, side strip windows + personnel doors,
skylights + vents + AC; 13 materials). Helpers `wall_window`, `wall_door`,
`wrap_band`, `_balcony`, `_face_box` keep the detail consistent on every side.
Base course detail: the lowest white floor ring on `skyscraper_a` and
`skyscraper_b` (f = 0 band/slab sitting at the base) is now `road_base` too, and
`commercial_building` has a `road_base` plinth course (0.36 m, out 0.055) wrapping
the walls above its base slab, with a road-coloured door step — so the bottom
ring reads road-grey rather than white on all three.

`tools/blender_fracture_created.py` calls `fracture_building(...)` with
**`thickness=0`** (no Solidify: the meshes are already closed solids), the
explicit `grid=(gx, gy, gz)` and `margin=0`; results go to
`assets/models/environment/fractured/created/<name>_fractured.glb`.
Pipeline notes: `tools/blender_fracture.py` now welds imported duplicate
vertices (`bmesh.ops.remove_doubles(dist=0.0005)`) before the fracture — glTF
splits vertices at material/normal seams, which made a closed mesh look
non-manifold to the Boolean solver (MANIFOLD refused, FLOAT returned nothing).
Fountain had touching vertical rings (pedestal/columns sharing radii at a
seam) -> shifted by 0.01 so it fractures cleanly. Cut faces use the
`fracture_concrete` material appended last.

`tools/build_created_scenes.gd` builds `scenes/world/created/<name>.tscn`
(root Node3D + `fractured_building.gd`, Model = fractured GLB at scale 1,
`debris_mass` 6/6/4/2/2/2/40/80/70/60/40 + commercial_modern 50 / office_glass 70
/ hotel 55 / warehouse 60, `collapse_layers` 1 for the buildings and 0 for the
rest). Placement in `scenes/world/city.tscn`:
SkyscraperA (-22, 0, 0.5), SkyscraperB (-18.2, 0, 0.5),
CommercialBuilding (-13.6, 0, 0.5), CommercialModern (-10.25, 0, 0.5),
CommercialHotel (15, 0, 0.5), CommercialGlassOffice (-21.5, 0, 24.5) yaw 180,
CommercialWarehouse (-17.2, 0, 24.5) yaw 180; garden grid x = -3.333..6.667,
z = -1.0..5.667 (12 path/grass tiles, Fountain at 0, 0, 2.333, flowers on
grass tiles, 10 fence segments); BasketballCourt (12, 0, 14) yaw 90;
Basketball (12.6, 0.3, 15.4). The 7 GardenFlowers nodes use the variants
A (default), B (GardenFlowers00/06/09/11) and C (02/08/10).
`build_created_scenes.gd` now reports "built 15 scenes, failed=[]" after the four
commercial additions; main scene render (35 frames) exit 0 with no script errors.

Basketball: `scenes/world/basketball.tscn` is a `RigidBody3D` (mass 0.6,
SphereShape3D radius 0.14, PhysicsMaterial bounce 0.66 / friction 0.9,
layer 1 / mask 19, group `kickable`, `scripts/world/basketball.gd`) whose
`Model` is the user-supplied `Basketball2.glb` (scaled 0.141, offset
(-0.1672, -0.3607, 0) to centre the ball on the origin). `kick(dir, strength)`
applies an impulse `(dir*5.0 + UP*0.9*strength)*mass` plus a rolling torque
and a 0.15 s cooldown. It is NOT in the destructible group: the wheel slam
(`_land_slam` in `player_controller.gd`) damages destructibles then kicks any
`kickable` within `slam_radius`, and `_kick_contacts(desired)` kicks a
`kickable` the player walks into (it must use the pre-slide velocity: the
collision zeroes `velocity` on that axis before `get_slide_collision` is read).
Verified headless probe (temp script): ball settles at (12.6, 0.272, 15.4) and
stays put; `kick(0,0,-1)` moved 1.62 m in 20 frames; walking into it moved it
2.99 m; SkyscraperA/Fountain/Court/GardenGrass00/GardenFence00 shard totals
12/8/8/4/3 and slam tests leave 4/0/2 standing respectively.

### Parking lot tile (static) + city fill (2026-12-15)

`parking_lot` is a **static** 3.3333 m ground tile (not fractured): built by
`asset_parking_lot` in `tools/blender_make_assets.py` ->
`assets/models/environment/created/parking_lot.glb` (56 verts / 84 tris, 3
materials: `asphalt`, `paint_white`, `concrete`). Slab top at z 0.12167 (same
as the road tile asphalt height), 3 bays on the north half (white bay lines
0.09 m wide × 2.45 m long × 0.09 m gap between bays, back line), concrete wheel
stops 0.95 × 0.16 × 0.09 m, open lane on the south edge (0.8 m). Wrapped in
`scenes/world/parking_lot.tscn` (StaticBody3D layer 1 mask 0, BoxShape3D
3.3333 × 0.12167 × 3.3333 at y 0.06083, model instance `Model`).

City fill applied by a one-off Python text edit to `scenes/world/city.tscn`
(backup `city_before_fill.tscn` in the temp dir; **never** regenerate the city
with `tools/build_city_scene.gd`, it wipes the user's hand layout). Not usable
through `build_city_scene.gd`. Added 212 nodes and removed the duplicate
`TrafficlightA2`; `TrafficlightA` moved from (1.73, 20.65) to (1.5, 0.1667,
20.5) yaw 180; `Crate03` / `Crate04` moved to (-21.8, 28.6) / (-20.1, 28.6):

- **Parking** at x = -16.667 / -13.333 / -10.0, z = 5.667 (`ParkingLot1..3`,
  the open ground between the tower row and the loop north road). 5 parked
  cars nose-north in bays (yaw 180, y 0): `CarSedanPark` (-17.445, 5.2),
  `CarHatchbackPark` (-15.895, 5.2), `CarTaxiPark` (-14.105, 5.2),
  `CarStationwagonPark` (-12.555, 5.2), `CarVanPark` (-10.775, 5.2); the
  (-9.225) bay is empty. Parking meters + planters at z 6.85..7.05.
- **House rows** (base buildings A–H, scale 1, y 0, yaw 0 = front faces +Z
  (south), yaw 180 = front faces -Z (north)): SW north row z 22.333 yaw 180 at
  x -23.333(A) -20(C) -16.667(E) -13.333(B) -10(D); SW south row z 25.667
  yaw 0 at x -23.333(F) -20(H) -16.667(G) -13.333(A) -10(C); SE north row
  z 22.333 yaw 180 at 13.333(E) 16.667(G); SE south row z 25.667 yaw 0 at
  13.333(H) 16.667(A); NE row z 5.667 yaw 0 at 13.333(C) 16.667(F); inner
  rows x -3.333 (B/E), 3.333 (A/G), 6.667 (D/H) with north row z 22.333
  yaw 180 and south row z 25.667 yaw 0. Rows are back-to-back touching at
  z 24.0, fronts face the main street / south street / loop north road.
- **Cars**: 21 street cars on lanes (far-north z -5.0/-3.55, loop north lanes
  z 8.4/9.9, loop east x 16.0/17.35, main z 18.35/20.0, WestA z 16.6/14.75,
  WestB z 13.3/11.4, south verticals x -7.4/-5.95/9.05/10.95, branch (-0.85,
  23.5), south street (-4.5, 28.1)/(5.2, 29.9)); all y 0.
- **Lights**: 22 new traffic lights (A/B/C scenes, kerb y 0.166667) at the
  intersections (far-north junctions, loop corners, branch junctions, south
  corners, tsplit corners); 36 streetlights (22 on house plinths + 14 on road
  kerbs / ground).
- **Street furniture**: 8 benches, 7 trash cans, 6 hydrants, 3 mailboxes,
  3 parking meters, 2 planters, 1 bus stop sign, 2 vending water, 2 barriers,
  4 cones (mostly y 0.166667 on plinths/kerbs).
- **Foliage**: 25 trees (forest Kit trees), 20 bushes, 15 flower clusters
  (A/B/C), 4 rocks (forest), placed on the open strips and around the parking
  lot (trees y 0.1, ground bushes/flowers y 0).

Verified: `tools/_maptop` top-down render (`map1`) shows parking + rows +
cars + lights + foliage on the grid with no overlaps; `tools/_fill_probe`
headless: `destructibles=312 shards=2420 bad=0`; breaking `CarTaxiPark` took
12 -> 0 shards and debris cleared after 4.2 s; main render 35 frames exit 0
with no script errors. Delete any temp tool scripts after use (`_maptop.*`,
`_fill_probe.*` already removed).

### Garden fence + block fill, parking row 2, NE houses (2026-12-15, later pass)

- `ParkTerrain` transform scale X 1.3333333 at (1.666667, 0.166667, 2.333333):
  the Cozy Park terrain (10 x 10 m) now spans x -5..8.333, z -2.667..7.333 = the
  full block between the road kerbs (paths/pond/fountain unchanged, 10 x 10
  design centred in the block).
- Fence: `tools/build_garden_fence.gd` (SceneTree, SurfaceTool box merge) saves
  two static scenes: `scenes/world/created/garden_fence_panel.tscn` (3.2 m
  nominal panel, rails y 0.30/0.64, 13 pickets, BoxShape3D 3.2 x 0.95 x 0.08,
  wood 0.57/0.39/0.23) and `garden_fence_post.tscn` (0.14 x 1.06 x 0.14 + cap,
  darker wood). In `city.tscn` (Park container): 16 panels (`ParkFenceP00..15`,
  north 4, south 4 split by a gate gap at x 0.92..2.42, west 3, east 3; vertical
  panels use basis (0,0,1, 0,1,0, -s,0,0); y 0.166667, fence line inset ~0.10
  from the block edges: x -4.90 / 8.2333, z -2.5667 / 7.2333) and 15 posts
  (`ParkFencePost00..14`) at corners / joints / gate. Colliders are layer 1 so
  the player is blocked by the fence but can walk through the south gate.
- Park items moved out of the path ring into the side strips: trees now at
  x -3.65..-3.7 / 6.8..7.2, bushes at -4.2..-4.1 / 6.9..7.3, plus extra
  ParkTree6..8, ParkBush8..9, ParkDeco15..19; ParkDeco00/01/02/03/11 moved off
  the benches / straight path. No more lamp-in-bush or bench-on-flowers overlap.
- City cleanup (text edit, backup `city_before_polish.tscn` in temp): duplicate
  `ParkingLot1..3` removed; row 2 `ParkingLot6..8` at x -16.657017 / -13.3611 /
  -10.011881, y 0.052493513, z 2.333333, yaw 180 with `CarSedanPark2`
  (-17.445), `CarHatchbackPark2` (-15.895), `CarTaxiPark2` (-14.105),
  `CarStationwagonPark2` (-12.555) yaw 0 z 2.70 and `CarVanPark2` (-10.775,
  y 0.1792) yaw 90; `CarVanPark` y 0.2014 -> 0.1792. `Ground/Veh_Van_Bakery`
  removed, `CityBush08` moved to (-18.9, 0.16367, 5.4). `BoxA` (-3.85, 14.55),
  `BoxB` (-3.62, 15.2), `Bush` (-3.35, 15.95), `Prop_Crates` (-3.72, 16.3)
  moved out of BuildingH into the alley.
- NE block: `HouseNE2_C_1333` / `HouseNE2_F_1667` at (13.333/16.667, 2.333)
  and `HouseNE3_C_1333` / `HouseNE3_F_1667` at (13.333/16.667, -1.0), all
  yaw 180 (front faces north); Nature `CityTree12` (19.4, 3.4), `CityBush03`
  (19.5, 0.4), `CityRock01` (19.2, 5.4), `CityFlower05` (19.6, 6.7) moved to
  the east strip, `CityTree18` added at (19.4, -1.3).
- Verified: top-down render (`polish2`), camera views gate/inside/corner, ray
  probe (gate no hit; west/east fence + south post hit layer 1; van 2 hit),
  main render 35 frames exit 0. Temp tools (`_mapview.*`, `_parkview.*`,
  `_probe_park.*`, `_gardview.*`, `_fenceprobe.*`) removed.

### Whole park destructible (2026-12-16, later pass)

- The 6 Cozy Park pieces are now breakable like the trees/bushes: `blender_fracture.py`
  `fracture_building` gained `fill_holes=False` (bmesh `holes_fill(sides=0)` on the
  boundary edges after weld; the MANIFOLD solver otherwise returns empty on open
  meshes). `tools/blender_fracture_cozy_park.py` (TARGETS = name, seed grid, solidify
  thickness, margin, fill_holes) writes to
  `assets/models/environment/fractured/nature/cozy/<piece>_fractured.glb`:
  park_terrain (3,3,1) th 0 fill=True → 9 shards (holes_fill closed 180 boundary
  edges into 4 zero-area side caps); park_walking_paths (2,2,1) th 0.06 → 4;
  pond_shoreline (2,2,1) th 0.06 → 4; pond_water (2,1,1) th 0.04 → 2;
  pond_fountain (2,1,2) th 0.02 → 4 (Solidify 0.02 seals its 9 islands; holes_fill
  alone leaves a non-manifold edge and MANIFOLD gives 0 faces); street_lamp (1,3,1)
  th 0 → 3. `tools/build_nature_scenes.gd` `_build_cozy` now builds root
  `fractured_building.gd` + Model (fractured GLB, scale PARK_SCALE 0.4 / lamp 1.0),
  `collapse_layers` 0, debris_mass terrain 40 / paths 20 / shoreline 12 / water 4 /
  fountain 25 / lamp 5.
- Fence: `tools/blender_garden_fence.py` builds the same box geometry (panel: 2 rails
  3.18×0.075×0.045 at y 0.30/0.64 + 13 pickets 0.11×0.80×0.035 at y 0.50, x -1.44+0.24i,
  wood sRGB 0.57/0.39/0.23; post: 0.14×1.06×0.14 y 0.53 + cap 0.18×0.05×0.18 y 1.08,
  wood 0.42/0.27/0.16) as source GLBs in `assets/models/environment/created/`, then
  fractures them (panel grid (3,1,1) → 3 shards, post (1,2,1) → 2 shards) to
  `assets/models/environment/fractured/created/garden_fence_{panel,post}_fractured.glb`.
  `tools/build_garden_fence.gd` now saves fracture-script scenes (Model = fractured
  GLB, debris_mass 3 / 2, collapse_layers 0) instead of StaticBody3D+ArrayMesh.
- Verified headless (`tools/_parkprobe.gd`, city.tscn): Park children=89,
  destructible=83 (the 6 `ParkingLot*` tiles stay static ground), 239 shards before →
  0 standing after a damage event, 239 debris; main render 30 frames clean.

## Characters: roster, John Ma, Paksum, Cyt domain (2026-12-15)

- Character switch: keys 1-4 (`CHARACTER_ORDER = ["cyt","john","kaho","paksum"]`)
  call `select_character()` on `player_controller.gd`; the model glbs live in
  `assets/models/characters/{Cyt/Animation/Cyt_Run,JohnMa/JohnMa,Kaho/Kaho,Paksum/Pakzi}.glb`.
  `Visual/Model` is always scale `model_scale` (1.75) and yaw PI (faces -Z).
  Cyt keeps its run-cycle AnimationPlayer + generated clips (Idle / AttackWheel /
  AttackWheelStand / SpecialCall / UltDomain). John and Paksum have no
  AnimationPlayer: `john_ma.gd` holds a rest T-pose and animates arms with IK,
  `paksum_rig.gd` generates every pose procedurally (run cycle, attack, ears
  pose). Kaho is movable only (rest pose).
- `scripts/ui/character_hud.gd`: CanvasLayer at layer 10, PanelContainer pinned
  top-right (offset -16), label rows `1 on9 man / 2 John Ma / 3 wong gau / 4 justsome / 5 Fulk`;
  `set_current()` turns the current row gold and prefixes `> `. (Display names
  renamed 2026-12-16; internal ids remain `cyt`, `kaho`, `paksum`.)
- `scripts/characters/john_ma.gd` (Node3D, child of the Player):
  - Every `_process`: `Skeleton3D.reset_bone_poses()` (T-pose) then optional
    two-bone IK: right arm for the throw, both arms for the ult pose. John's
    skeleton space matches character space (+X forward, +Y up, +Z right; rest
    hands at z ±0.285, y 0.375) — no rotation fix needed.
  - Normal state: rest T-pose, glides (no authored walk clip); the left hand
    holds the 0.62 m cross (`_held_cross`).
  - Normal attack (left click): `start_throw()` — 0.62 s right-arm throw
    (`THROW_TIME` 0.62, wind-up to `THROW_WINDUP_END` 0.18, fling to
    `THROW_FLING_END` 0.32, release at 0.32, recover to 0.62). Emits
    `spawned_cross(origin, facing)` once; the controller does NOT root the player for the throw any more (normal attacks keep the body free to move). The old horizontal spin attack was removed.
  - Special (Q): `player_controller._start_john_shield()` spawns
    `scripts/characters/cross_shield.gd` at the player for 5 s.
  - Ultimate (R, 10 s): `start_ult()` — static pose: LEFT arm raised showing
    `_book` (0.22×0.29 m, gold cross on the cover) beside the head, RIGHT hand
    holds `_ult_cross` (0.62 m) in front of the chest, `_halo` (torus + gem,
    gold emission) above the head. Controller physics branch: gravity off,
    Space +`ult_fly_speed` (3.2), Ctrl (action "descend", created at startup)
    -`ult_fly_speed`, otherwise hover; movement and throw stay enabled
    (throwing during the ult does not root him). Floor clamp y >= 0.
- `scripts/characters/cross_shield.gd` (John special): Node3D in group
  "john_shield"; 5 wooden crosses (0.55 m) orbit the holder at radius 1.15 m
  (`spin_speed` 1.15 rad/s, height ~0.95 m ±0.10), grow in 0.18 s and fade
  out 0.3 s before `queue_free()` at 5 s. While in reach (after grow, before
  fade) each cross calls `damage_at(pos, 0.55, 40)` on group "destructible"
  every physics frame and `kick(dir, 1.2)` on group "kickable" within 0.85 m.
  Only one shield at a time.
- `scripts/characters/paksum_rig.gd` (Paksum, Pakzi.glb has no clips):
  - Skeleton-local space is rotated 90° about Y vs character space (T-pose
    arms run along ±Z, face along +X). `RIG_FIX = Quaternion(UP, -PI/2)` is
    detected at setup from the rest LeftArm→LeftHand span; every
    character-space delta is conjugated (`RIG_FIX * delta * RIG_FIX.inverse()`)
    before `PB.local_for`, and IK targets are rotated by `RIG_FIX`. Character
    space: +X right, +Y up, -Z front.
  - `_arm_pose(side, arm_deg, roll_deg, elbow_deg, yaw_deg)`: roll +74 lowers
    the T-pose arm to the side, arm_deg > 0 swings it forward, elbow_deg folds
    the forearm up; lower-arm sign is Left +1 / Right -1 (not
    `_space.arm_sign`, which is wrong for this rig).
  - `_pose_arm(side, target, hint)`: two-bone IK (arm/forearm/hand), target &
    hint in character space (rotated by RIG_FIX internally). Ears pose targets
    are `_head_char + (±0.155, -0.012, 0.050)` (`_head_char` = rest Head bone
    converted to character space) with outward/down hints — hands behind the
    ears, elbows out, independent of the armature rotation.
  - Idle = relaxed arms at sides; moving = procedural run cycle (leg swing +
    opposite arm swing; `_speed` from controller); attack (left click, not rooted) = 0.55 s
    envelope-with-wax-seal sword swing, hit at 0.28 s (1.45 m, 90 damage);
    dash/strafe = hands-behind-ears run pose (`_pose_run(true)`); ghosts only
    while `dashing` (model duplicate every `GHOST_INTERVAL` 0.08 s, blue
    unshaded overlay alpha 0.42, fades over `GHOST_LIFE` 1.0 s); ZONE label
    (`Label3D`, no collision) shown while `in_ult` above the head.
  - `in_ult` only runs the 10 s timer + ZONE label — it does not force the
    dash/run pose or auto-movement; `start_attack()` is allowed in ult (blocked
    only while dashing).
- `player_controller.gd` Paksum flow: ZONE (`play_ult` -> `_start_paksum_ult`)
  just sets `_paksum_ult = true` and starts the rig timer; the physics loop
  ticks `_ult_time` and ends it at 10 s. During ZONE, `play_special` ->
  `_start_paksum_dash()` gives `_dash_left = paksum_strafe_time` (0.8 s) and
  the enhanced weave: forward `paksum_ult_speed` (11 m/s) + lateral
  `paksum_ult_side (2.4) * w * cos(w*t)` with `w = TAU / paksum_ult_period`
  (0.8 s period → ±2.4 m S-curve), hit radius 1.3 / damage 160; body faces
  the travel velocity; run cycle driven at `paksum_ult_speed`. Outside ZONE
  the same special is the straight 0.28 s dash (18 m/s, 80 damage). ZONE
  never dashes by itself and lasts its full 10 s even without a special.
  - Verified headless (probe `_zone_probe.gd`, removed after): normal dash
    start→end delta (0, -6.26, -10.78) incl. air slide; strafe duration
    0.783 s, forward 8.62 m, lateral range -2.55..+2.24 m; second strafe works.
- `scripts/characters/domain_expansion.gd` (Cyt ult, spawned by
  `_spawn_domain()` at (player.x, 0, player.z), radius 8 m, duration 8 s):
  SphereMesh hemisphere 64 seg / 24 rings, `StandardMaterial3D` unshaded,
  `TRANSPARENCY_ALPHA`, cull disabled, `uv1_scale = (8, 3, 1)` with
  `assets/models/characters/Cyt/cyt_face_tile.png` (512x512 crop of Cyt's face
  rendered front-on; background flood-filled with hair brown). Fades in 0.3 s,
  out 0.5 s at alpha 0.5. Gold TorusMesh rim (r 8) on the ground y 0.06.
  `_trap_playable()` clamps every CharacterBody3D in group "playable" (player
  joins it in `_ready`) to flat radius radius-0.45 = 7.55 m and height <=
  0.85*radius, kills outward velocity; `queue_free()` at duration. Only one
  zone at a time.
  - Verified headless (probe `_domain_probe.gd`, removed after): teleporting
    the player 25 m away snaps back to 7.55 m, zone count 1 -> 0 after 8 s,
    John flight rose 1.60 m and hovered, ult throw spawned the cross, movement
    in ult dx 0.685 m in 20 frames.
- LSP diagnostics clean for all character scripts (`player_controller.gd`,
  `john_ma.gd`, `paksum_rig.gd`, `cross_shield.gd`, `domain_expansion.gd`,
  `throw_cross.gd`, `character_hud.gd`).

## Cursor aiming (2026-12-15)

Aimed abilities follow roughly where the cursor is. `scripts/characters/player_controller.gd` exposes three helpers below `_facing()`:

- `aim_point(max_distance := 60.0)` — casts a ray from `get_viewport().get_camera_3d()` through `viewport.get_mouse_position()` (screen centre while `Input.mouse_mode == CAPTURED`), returns the first hit point from a `PhysicsRayQueryParameters3D` (excludes the player RID, ignores areas) or the far point along the ray.
- `aim_direction(from)` — unit 3D direction from `from` to the aim point (used by John Ma's thrown cross).
- `aim_flat_direction(from)` — same flattened to XZ (used by Cyt's police car).
- `_turn_visual_to(dir)` — turns the visual root so the cast reads as aimed.

Current users: John Ma left click (`play_attack` -> `_john.start_throw(aim)`, full 3D aim, body turns toward it); Cyt Q (`play_special` -> `_call_police_car(aim)`, flat aim captured at cast). `throw_cross.gd::launch` keeps the vertical component (velocity = direction.normalized() * speed). Fulk's normal attack and special slam are direction-locked to his current facing (no cursor turning); in Hulk ult (2 s, green), left click casts aim_hit() and shoots him at the hit point (needs a real hit; 36 m/s, 3D direction; the dash steers along the full 3D vector so looking straight down also lands; on arrival or collision only the big sphere slam effect fires). The dash is airborne-only (he must jump first) and repeatable while the 2 s ult lasts — the constraint is jump-then-attack, the ult is not ended by the slam.

## First-person view (V) — head cutout (2026-12-15)

- `set_first_person(enabled)` in `player_controller.gd` moves the pivot to `first_person_eye_height` (1.15 — the chibi arms sit at chest height, so the eye has to sit near the face), sets the spring arm length to 0 and toggles the crosshair. The model is **not** hidden.
- `_apply_fp_cutout()` builds an `ArrayMesh` copy of each skinned `MeshInstance3D` with every triangle whose three vertices each carry > 0.5 total weight on bones whose names end with `Head` removed (glTF-imported skins are name-bound, so binds are matched via `skin.get_bind_name(b)` because `get_bind_bone` returns -1). The original mesh is kept in meta `fp_orig_mesh`; `_restore_fp_cutout()` swaps it back when leaving first person. `_load_character` re-applies the cutout when switching characters in first person.
- Earlier shader-ellipsoid attempt (`fp_head_cutout.gdshader`, removed) discarded most of the head but left the glasses/mouth visible from inside — the weight-based triangle drop is exact.
- Verified with rendered first-person frames for all five characters (idle + attack): no head/glasses; Paksum's letter and John's thrown-cross hand stay visible.

## Kaho: procedural rig, spider-bots, skill HUD (2026-12-15)

- `scripts/characters/kaho_rig.gd` (Kaho.glb has no clips; same `pose_builder.gd` deltas + the same `RIG_FIX` conjugation as Fulk because the skeleton-local space is rotated 90°): stand = arms hang at the sides via two-bone IK; run = procedural "goofy" cycle — legs swing ±52° from the hip with strong knee bend, arms swing big and opposite (IK), torso leans slightly, Neck/Head are never touched; command (0.65 s, Q/R) = right arm straight forward, left arm out. No loops, all driven by `_process` while `_speed > 0.15` (`_physics_process` calls `_drive_animation` → `_kaho.set_speed`).
- `scenes/characters/spiderbot.tscn` (`scripts/characters/spiderbot.gd`): `Room2024` LowPoly_SpiderBot_Rzenn model converted/cropped to `assets/models/characters/Robot/spiderbot_clean.glb`, scaled 0.222 (~0.90 m tall, half Kaho's visual height). Follows in a **line behind Kaho along his walked trail**: `slot = 1.35 + 1.35 * index` m back (breadcrumb polyline in `player_controller.gd` `_kaho_trail`, sampled every 0.08 m, extrapolated behind the facing when it runs out), `follow_speed` 7.5, `min_separation` 1.15 m against the robot in front so they never overlap. While moving it hops (`_model.y = abs(sin)*0.16`, `hop_rate` 1.5 → hop period 1/(2·1.5) ≈ 0.33 s; was 9 rad/s = 18 hops/s and read as jitter); when idle it settles on the floor. It faces its movement direction with `atan2(vx, vz)` (and the same for the dash) because the robot glb faces +Z — the character Visual nodes use -Z, and the old `atan2(-x, -z)` made the robots run backwards.
- Skills: **Q** = newest alive, non-dashing robot dashes along `aim_flat_direction` (`dash_speed` 15, `dash_range` 7 — movement only: no damage and no kick on the way), then explodes (radius 2.6, 150 PvE world damage / 25 PvP, orange sphere visual through `kaho_boom`), emits `finished` and frees itself; Q is unlimited but the HUD greys it out when no robot is alive. **LMB** = every alive robot fires one `scenes/characters/kaho_laser.tscn` beam toward the cursor in 3D (`aim_direction` from each robot's muzzle, matching John's throw; `kaho_laser.launch` picks a safe up vector for near-vertical shots) (`kaho_laser.gd`: 3.2 m long, `beam_width` 0.09 — glow box ×2.2 = 0.198 m and core 0.063 m, was 0.20 — speed 21 (1.4x), 1.15 s, damage 45 from `kaho_laser_damage`, hit radius 0.9, hits destructibles + kicks the ball; it separates by half the beam length from the robot on spawn so it leaves the robot's own body). The command is gated by `kaho_attack_cooldown` (0.25 s, export in player_controller.gd; `_kaho_attack_cd` ticks in `_tick_skills`, reset in `_load_character`) and by the rig's `start_command` — a volley only fires when both accept, so holding the button no longer floods the scene with beams. **R** = spawn a robot (`kaho_robot_max` 3, `kaho_robot_cooldown` 10 s), slot = current robot count; blocked by the cooldown, not by the max count; robots are stored in `_kaho_robots` and re-indexed when one explodes.
- `scripts/ui/skill_hud.gd` (CanvasLayer layer 11, bottom-right, 112 px slots, margin 24): two `SkillSlot` squares `Q`/`R` showing `assets/ui/skills/<character>_q.png` / `_r.png` (generated with PIL: cyt = face tile + wheel / face tile + dome, john = cross + cross, paksum = envelope + ZONE, kaho = bot face + bot body, fulk = flex / slamming fist). Pure-cooldown abilities (Cyt Q, Paksum Q) show a veil + whole-second counter; duration+cooldown abilities (Cyt R, John Q/R, Paksum R, Fulk R) show the remaining duration counter + a thin inner cooldown ring that starts after the duration ends; unlimited ones (Kaho Q, Fulk Q) show no counter, greyed out when unavailable. Numbers live as exports in `player_controller.gd` (`*_cooldown`), driven by `_skill_cd` / `_skill_total` / `_skill_dur` / `_skill_dur_total` and refreshed in `_tick_skills(delta)`.
- Verified by a headless probe and rendered view (both temporary, deleted): 3 robots, gaps settle at 1.349/1.349 m while 2.08 m behind a moving Kaho, 3 lasers per attack, special removes one robot after dash/explosion, HUD R counter 10 / greyed, second ult blocked while cooling down; main scene render 35 frames clean.

## Fulk: procedural strongman rig (2026-12-15)

- `scripts/characters/fulk_rig.gd` — Fulk.glb already ships a rigged skeleton (no clips), so no skeleton is generated here. `BONE_SUFFIXES`: Hips/Spine/Spine1/Spine2/Neck/Head + arm/leg chains; `RIG_FIX = Quaternion(UP, -PI/2)` is applied when the rest arm span runs along Z (same 90°-rotated skeleton-local space as Paksum: rest T-pose arms along ±Z). Poses are built from `pose_builder.gd` deltas + two-bone IK `_pose_arm(side, target, hint)`: stand = most-muscular (hands in front of the chest at (±0.115, 0.415, −0.095), elbows flared out), walk = strongman double-biceps (fists at (±0.185, 0.545, −0.020), elbows out; the same `_run_legs()` stride keeps the legs walking), attack = heavy right-handed punch (0.5 s, hit at 0.2 s, 110 damage, radius 1.5 around a point 0.7 m in front), slam = arms overhead then down to the ground (1.0 s, hit at 0.48 s, 140 damage radius 2.4 at a point 0.5 + radius·0.25 in front, sphere range); ult dash = leaning forward, arms swept back.
- R (ult, 10 s cooldown, 5 s duration): `in_ult` switches on the green `material_overlay` (Color 0.08, 0.82, 0.16, alpha 0.74, unshaded, cull disabled), and the controller multiplies jump velocity by `fulk_ult_jump_mult` (3.2). While `in_ult`, left click in mid-air calls `aim_hit()`: with no hit (`{}`) the slam is refused; with a hit, `_start_fulk_dash` sets `_fulk_dash_target` and the dash moves 3D toward it at `fulk_dash_speed` (36 m/s, `fulk_dash_min_time` 0.04, `fulk_dash_max_time` 1.2) via `move_and_collide`; arriving (≤0.12 m) or hitting a wall ends it and calls `FulkRig.ultimate_slam_effect()` (big sphere radius 4.5, damage 230, center = front point). Ult ends by its 5 s timer, not by landing, and the slam does not end the ult. Every slam (Q ground slam, ult dash impact) calls `add_camera_shake(…)` on group `playable`, so every player's camera in the world shakes (Fulk's own included). Normal attack and Q slam are direction-locked to the current facing; only the ult dash follows the cursor.
- Verified with pose renders (`tools/_fulkv.gd`, deleted) and probes: jump apex ~13 m, cursor-miss refused, cursor-on-ground dash travelled (0.88, −0.70) m toward a (0.93, −0.74) target, dash unaffected by `max_speed`, ult ends after 2 s.
## Characters: Yoga (6), drunk brawler (2026-12-16)

- Roster row 6 is yoga (CHARACTER_ORDER in player_controller.gd), HUD row 6 Yoga.
  Models: assets/models/characters/Yoga/Untitled #17.glb (T-pose body) and
  Yoga_yeah.glb (posed "yeah" body for the ult). Both are the project's 0.98 m
  chibi scale, 48-52 mixamorig_ bones, no clips. Rest arms lie along +-Z, so
  yoga_rig.gd maps every character-space delta and IK target through RIG_FIX
  (Quaternion(UP, +PI/2)).
- scripts/characters/yoga_rig.gd (Node3D child of Player): procedural poses from
  pose_builder.gd deltas + two-bone IK: idle, drunk stagger walk (spine roll,
  short steps, balance arms), throw (windup 0.18 s / fling 0.32 s / release 0.34 s
  / end 0.62 s), drink (DRINK_TIME 0.8 s) and ult (yeah skeleton, pulsing
  forward lean, 10 s). start_throw(dir) / start_drink() / set_drunk(true) /
  start_ult(); signal spawned_can(origin, facing) at release; the rig keeps a
  held can in the right hand via _update_props().
- scripts/characters/beer_can.gd + scenes/characters/beer_can.tscn (glb
  assets/models/props/beer_can/antartika_beer_can_closed.glb, base_scale 0.075):
  launch(direction, size_multiplier) scales the can root and the hit radius by
  size_multiplier; 60 dmg, 1.6 s life, straight flight, hits destructibles via
  damage_at and punts kickable.
- Special Q (player_controller.gd): play_special() roots 0.8 s (drink) then
  starts the 5 s drunk window (yoga_drink_duration): _drunk_left counts down
  in _physics_process and drives scripts/ui/drunk_overlay.gd (CanvasLayer 12
  BackBufferCopy + ColorRect shader; blur, ghosting, wobble, warm tint, vignette);
  every 0.35-0.6 s _drunk_angle = randf_range(-PI*0.25, PI*0.25) re-rolls the
  walking heading, applied as wish = base_wish.normalized().rotated(UP, _drunk_angle)
  where base_wish is the camera-relative input wish (anchoring on _facing()
  drifted past the cone); while drunk, thrown cans roll randf_range(4.0, 6.0).
  Cooldown 5 s.
- Ultimate R: start_ult() swaps to Yoga_yeah.glb for 10 s (yoga_ult_duration)
  and makes him drunk for the whole window (_drunk_left = duration, same
  drunk_overlay screen filter and the same random stagger heading; the yeah
  skeleton swings its legs while walking). No root: he keeps staggering around.
  LMB during the ult is the throw-up attack: play_attack() -> _yoga_vomit_attack()
  (0.4 s cooldown, rig.vomit_pulse() adds a bigger forward lurch) fans two
  yoga_vomit.gd puddles 1.2-2.0 m and 3.2-4.6 m ahead at +-30 deg with radius
  0.7-1.15 * yoga_vomit_radius (2.4 -> 1.7-2.8 m); each puddle lives 15 s
  (fade in 0.12 s / out 0.55 s) and on spawn calls damage_at on every
  destructible within radius*0.85 (yoga_vomit_damage 200), so the splash breaks
  buildings; puddles also stun any other playable inside radius*0.9 and
  |dy| <= 1.6 for 5 s (apply_stun, once per puddle). Liquid look: 9 squashed
  spheres sharing one ShaderMaterial (LIQUID_SHADER in yoga_vomit.gd: swirling
  noise colour, TIME wobble of the shoreline, low roughness / high specular
  highlights, alpha 0.88 fading out) instead of the old flat discs.
  apply_stun(seconds) (stun timer in _physics_process, is_stunned()) blocks
  movement/jump/attack/special/ult. Cooldown 20 s. After the ult the base body,
  drunk state and overlay are restored.
- Probe numbers (tools/_yogault.gd, deleted): ult acting=false, in_ult=true,
  drunk_left=9.98, overlay=1.0; movement 5.1 m with headings -25..45 inside the
  cone; attack -> 2 puddles + 2 destructible hits (r 2.21 / 1.69, dmg 200),
  second attack rate-limited, after 0.4 s 4 puddles / 4 hits; puddle radius 2.6,
  9 blobs, shader ok; second player stunned; ult end restores base/yeah/overlay;
  normal attack outside ult still throws a can. Earlier probe: can scale 1.0
  normal, drunk 4.01-5.89, headings inside +-45 deg.

## 2026-12-16 character balance update (pre-web)
- **Cyt**: `cyt_special_cooldown` 4.0 → **2.0 s**; `UltDomain` gesture clip `GesturePoseBuilder.ULT` shortened 1.60 → **0.85 s** (keys 0.22 / 0.60 / 0.85); Cyt's ult does not root: `_start_action(ULT_CLIP, false)`.
- **Normal attacks no longer root**: `_start_action(clip, root := true)` + `_action_rooted`; `rooted := _acting and _action_rooted` in `_physics_process`. Cyt attack uses `root=false`; John / Paksum / Fulk / Yoga / Kaho normal attacks dropped their `_root_for(...)` calls (their rigs keep animating the attack pose while the body keeps moving). Specials (Cyt Q gesture, Fulk slam, Yoga drink, Kaho Q/R commands) still root.
- **Kaho (wong gau)**: lasers use `aim_direction(bot_pos + (0,0.42,0))` (full 3D, up/down like John's cross) instead of `aim_flat_direction`; `kaho_laser.launch` falls back to `Basis.looking_at(dir, Vector3.RIGHT)` when the beam is near-vertical; `kaho_attack_cooldown` 0.55 → **0.25 s**; normal attack unrooted.
- **Fulk**: `FulkRig.ULT_TIME` 2.0 → **5.0 s** (cooldown stays 10 s, starts after the duration); camera shake added: `player_controller.add_camera_shake(strength, seconds)` + `_update_camera_shake` (Camera3D h/v offset, `_process`), `fulk_rig._slam_hit()` and `ultimate_slam_effect()` call `get_tree().call_group("playable", "add_camera_shake", SLAM_SHAKE 0.10 / ULT_SLAM_SHAKE 0.26, 0.35 / 0.55 s)` so every player camera in the world shakes (Fulk included; works for future multiplayer since the group is per-player-node).
- Verified headless `tools/_fixprobe.gd` (deleted): Cyt ult clip 0.85 s, moved 1.65 m during ult, 0.90 m during attack; Fulk ULT_TIME 5.0, moved 0.71 m during ult, slam shake max self 0.12 / other player 0.114; vertical + tilted lasers have finite basis and dir.y != 0; john/paksum/yoga/kaho attacks move 1.04 m; cyt_special_cooldown 2.0, kaho_attack_cooldown 0.25.
- **John Ma / Yoga**: with normal attacks unrooted, spamming John's attack while steering kept flipping the facing — `play_attack()` now turns the visual only when `start_throw(aim)` returns true and `_face_movement()` returns early while `is_throwing()` is true (`john_ma.gd` / `yoga_rig.gd`); steering resumes after the throw. `_aimprobe.gd` (deleted): John/Yoga aim yaw stays 0.824 over 12 spam-attack frames while steering +Z, then steering moves it to 3.136 after the throw. **Kaho**: `kaho_laser.gd` speed 15 -> 21 (1.4x), lifetime 0.55 -> 1.15 s (~24 m travel).

## 2026-12-17 Boatship (7) — glasses guy, comb + cola (assets + rig)

- **Source**: user's `Boatship.glb` (chibi boy: glasses, white shirt with suspenders, black trousers, red hairband, T-pose). `tools/blender_boatship_assets.py` (headless Blender) cleans and exports two files:
  - `assets/models/characters/Boatship/boatship.glb` (3.45 MB): the stray Icosphere object removed, 36 Mixamo bones, 1550 verts / 1972 tris, height 0.984 model units, textures capped at 2048² (base colour, normal, roughness, metallic).
  - `assets/models/characters/Boatship/comb.glb` (12.8 KB): a wooden comb built from boxes — spine 0.30 m along X, ~20 teeth pointing −Z, material `CombWood` (0.56/0.32/0.14, roughness 0.62). Used 1.45× in the hand (0.435 m) and 11.5× in the ultimate (3.45 m, about twice the 1.75 m in-game body).
- **Rig**: `scripts/characters/boatship_rig.gd` (procedural, no clips; `pose_builder.gd` deltas + two-bone arm IK). Skeleton rest T-pose arms along ±Z / face down +X; `RIG_FIX` is detected from the rest arm span so IK targets map character-space → skeleton-space. Poses: idle (relaxed sway), walk = the "crazy strut" (high-knee strides, bent arms swinging wide, torso/hips bounce), overhand right-arm comb throw (windup 0.16 / fling 0.28 / release 0.30 s, the left arm balances, legs keep strutting), cola spill (right hand at chest tilts the cup; pour 0.45–0.95 s; cola stream cylinder 0.25 m), ult = strut with the giant comb floating upright in the right hand, and a 0.6 s 360° spin slash (hit 0.2 s, both arms open).
- **Props**: `scenes/characters/comb_projectile.tscn` + `comb_projectile.gd` (0.435 m comb, 20 m/s, 0.9 s, 40 dmg in 0.55 m, kicks basketball, twin-spin tumble, `cosmetic` skips damage); `scripts/characters/mc_cup.gd` (procedural cup: white body, yellow M arches on front/back, red cap, white lid & straw, `pour_alpha()` shows a cola fill; a brown stream cylinder is the pour); `scripts/characters/cola_spill.gd` (flat glossy brown puddle, radius, 3 s life, blend fade; `_check_blind` applies `apply_blind(2.5)` once per player within radius*0.92; animated caramel shader; shared material? per-puddle ShaderMaterial is fine — 2 puddles per cast); `scripts/ui/cola_overlay.gd` (CanvasLayer 11, shader-only brown filter with vignette + slosh, no BackBufferCopy so Web-safe; `set_active(bool)` / `set_intensity(v)` / `is_active()`, fade in ≈0.3 / out ≈0.6 s).
- **Gotchas learned**: assigning `global_basis` replaces the whole basis including scale — the comb collapsed to 1× until the scale was baked in with `Basis.from_scale(...)`; the player's `_aim_flat_direction` vs `aim_direction`: the comb throw aims 3D toward the cursor and locks the visual yaw while `is_throwing()` (same as John/Yoga); puddles spawn 2.0–3.5 m ahead so standing at the spill spot does not blind the caster (he is not immune once he walks in).
- **Numbers**: Q 3 s duration / 5 s cooldown; R 10 s duration / 15 s cooldown; spin 0.5 s internal cooldown, radius 3.4, damage 120; PvP damage `boatship_comb` 5 / `boatship_comb_spin` 15; `net_game.gd` FX_CAPS comb 12 / cola 12 with cosmetic `fx` handlers.
- Verified: `tools/_boatprobe.gd` (deleted) 32/32 checks; view renders of every pose.

## 3D skill icons + ability capture studio (2026-12-19)

- `assets/ui/skills/<char>_<q|r>.png` (14 icons, 256x256 RGBA, transparent) are now 3D model renders instead of the old flat vector icons (`tools/make_skill_icons.py` is obsolete for these).
- **Item / static abilities** - `tools/skill_icon_render.gd` + `tools/skill_icon_render.tscn` (`godot --path . tools/skill_icon_render.tscn [names]`): own SubViewport 512x512 (msaa 4x, transparent BG_CLEAR_COLOR), key/fill/rim lights, per-icon camera views (`VIEWS` dict), renders then saves 256x256 into `assets/ui/skills/`. Covers cyt_q (Police Sports glb), cyt_r (domain dome hemisphere with face tile), john_q (cross), john_r (book + halo), kaho_q / kaho_r (spiderbot_clean.glb), yoga_q (antartika beer can), boatship_q (procedural `mc_cup.gd`), boatship_r (comb.glb). Run windowed; prints `[icons] name -> path corner_alpha=0`.
- **Motion abilities** - `tools/ability_capture.gd` + `tools/ability_capture.tscn` studio: run `godot --path . tools/ability_capture.tscn`; it instantiates main.tscn in a transparent viewport, hides the city visuals (keeps its collision so the character can walk), hides HUD / pause / perf / cursor, and adds an orbit camera + two studio lights that follow the camera (warm key from the viewer's side + cool fill opposite; ambient raised to 0.55) so dark characters read. Controls: `1..7` switch character, WASD move, Space jump, Q special, R ultimate, LMB attack, RMB drag orbit, wheel zoom, `C` / `F12` capture, `H` hide help, `Esc` quit. Capture saves `dev-notes/ability-captures/capture_<ts>.png` (full RGBA 1280x720) and an auto-trimmed `icon_<ts>.png` (256x256). The 5 motion icons shipped (paksum_q dash + blue after-images, paksum_r ZONE label, fulk_q slam crouch, fulk_r green Hulk, yoga_r vomit puddle) were captured with the same studio (temp probe, deleted); recapture any time the VFX / poses change.
- `tools/make_boot_splash.py [bg_index]` regenerates `assets/ui/boot_splash.png` from `assets/ui/loading/loading_<n>.jpg` + NOVAHA title/tagline + vignette (the old cartoon loading artwork was still flashing as the engine boot splash before the loading screen).
