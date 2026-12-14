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

## Budgets

- Character: 3–8k tris, 1024 texture, one material.
- Prop: 1–3k tris, 512–1024 texture.
- Static props get a box or convex hull collision added in Godot — never the Tripo mesh as collision.
