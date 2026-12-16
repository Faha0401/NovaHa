# NovaHa — Web Performance Workflow (store, not implemented yet)

Goal: keep the Godot 4.8 Web export (WebAssembly + WebGL2 / GL Compatibility) playable at
720p ~60 fps with render scale ~0.8. Web is single-threaded and CPU-fed; wasm will never
match the desktop build, so the target is "smooth enough for a troll fight".

## 0. Rule: measure first

Add a small overlay (toggle with F3 or always-on in debug builds) showing:

- FPS (`Engine.get_frames_per_second()`)
- Draw calls & primitives per frame:
  `RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)`,
  `RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)`
- Video memory: `RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)`
  / `..._VIDEO_MEM_USED`
- Physics load: `PhysicsServer3D` active body counts / our own debris + rigid body counters
- Timers: frame time breakdown if needed (Time.get_ticks_usec around sections)

Baseline facts we already measured (2026-12-16):

- `scenes/world/city.tscn`: **519 nodes, 490 instanced scenes, 88 Park children**
- Each fractured building: **18–24 shards × 2 materials** (2 draw calls per shard) + one
  StaticBody3D trimesh/convex collider per shard
- 6 characters, 3D textures up to 4096², web build ≈ 121 MB (wasm 30.5 + pck 90.0)

## 1. Draw calls (biggest suspect)

1. **Intact-merge**: while a building is not broken, show one merged mesh for the whole
   building; swap to the individual shard meshes only when the first shard breaks
   (per-building). Cuts e.g. 24 shards × 2 materials = 48 draws → 1–2.
2. **`MultiMeshInstance3D`** (or merged mesh) for repeated static props: garden fence
   (16 panels + 15 posts), trees/bushes/rocks with the same mesh+material, parking bay
   lines, lamps, street furniture.
3. **Distance culling**: `visibility_range_end` 60–80 m on small props/debris; low LOD
   (or cull) for far shards; `visibility_range_fade_mode` = DISABLED for hard cuts.
4. **Material count**: one material per surface where possible; reuse the same
   StandardMaterial3D across props. Avoid per-instance ShaderMaterial duplicates.
5. Transparent objects (Cyt domain sphere, drunk overlay, puddles, lasers) sort separately
   and break batching — see overdraw.

## 2. Shadows / resolution

- Directional shadow atlas: 2048 (not 4096), cascade 1–2 (project setting
  `rendering/lights_and_shadows/directional_shadow/size` and `.../directional_shadow/cascades`).
- `directional_shadow_max_distance` ≈ 50 m.
- `cast_shadow = off` on small props/debris/glass.
- MSAA off; FXAA/TAA off on web.
- `rendering/scaling_3d/scale` 0.75–0.85 (biggest single win; 0.8 at 720p ≈ 1024×576 3D).
- `rendering/scaling_3d/mode` bilinear; keep fonts/UI at full res (canvas_items stretch).
- Keep GL Compatibility; no Forward+ features, no SSAO/SSR/volumetrics.

## 3. Overdraw (transparent full-screen / big quads)

- Yoga drunk overlay (`scripts/ui/drunk_overlay.gd`): BackBufferCopy + full-screen blur
  shader. Only enabled for ~5 s; reduce blur taps (e.g. 9 → 5 samples) and/or render the
  blurred buffer at half resolution. Don't keep it alive when drunk_left == 0.
- Cyt domain sphere: translucent hemisphere with a face-textured atlas. Lower segments
  (16×8), avoid double-sided + transparent over large screen coverage; consider alpha
  hash / dithered instead of blend on web.
- Vomit puddles, laser beams, police-car lights: keep few and small; no full-screen
  transparent passes.
- Fog is fine; avoid huge overlapping transparent particles.

## 4. Physics (Jolt on Web = single thread)

- Cap concurrent debris RigidBody3D (e.g. 120–200): recycle oldest when over budget.
- Debris colliders: box/convex hull, never per-shard trimesh for debris.
- Let bodies sleep (`can_sleep`), don't wake sleeping debris every frame.
- Avoid per-frame `get_tree().call_group("destructible", "damage_at", ...)` scans
  (police car damage along path): only when a collision/event occurred or every N frames
  (e.g. 6) and only if nearby (AABB/group spatial lookup).
- `PhysicsServer3D` shapes: use convex hulls for high-tri shards (already in
  `fractured_building.gd` when avg shard tris > `convex_hull_avg_tris`), keep trimesh only
  where needed; `collision_layer/mask` already narrowed (17 / 16).
- Reduce physics ticks on web if needed (e.g. 30 Hz server/client physics tick setting
  `physics/common/physics_ticks_per_second`), don't pile up catch-up steps.

## 5. Textures / memory / download

- 4096² character textures → ≤ 2048 (web GPU memory + upload hitch).
- Mipmaps on; S3TC/BPTC for web (export preset `for_desktop = true` since imports are
  s3tc-only) — already set.
- Export filter: exclude `tools/*`, `addons/*`, `dev-notes/*` (already) and any unused raw
  assets; remove duplicate/unreferenced models if any.
- Target pck 90 MB → 20–30 MB (wasm 30 MB fixed); gzip/brotli on the CDN helps only if
  enabled for `.wasm`/`.pck` (GitHub Pages may not compress them; Cloudflare does).
- Show a loading screen / progress bar while pck loads.

## 6. Order of work

1. Add perf overlay & capture baseline (title + in-game, 1 player, city intact).
2. Draw-call merge / MultiMesh / visibility range for small props.
3. Shadows + render scale 0.8.
4. Overdraw pass (drunk overlay, domain sphere).
5. Physics caps (debris limit, event-driven damage).
6. Texture sizes + export slim + loading screen.

## 7. Web export gotchas already hit

- `vram_texture_compression/for_desktop = false` → missing S3TC textures on web (console:
  `Failed loading ... .png`, `No loader found for resource (CompressedTexture2D)`). Set
  `for_desktop = true`.
- `godot-mcp` editor plugin registers an autoload `McpRuntime` that gets baked into
  `project.binary` even when `addons/*` is excluded → web console
  `Failed to instantiate an autoload, can't load from path`. Temporarily set
  `[editor_plugins] enabled=PackedStringArray()` in `project.godot` while exporting,
  then restore.
- Web build requires HTTP(S) (not `file://`); threads off (no COOP/COEP on GitHub Pages).
