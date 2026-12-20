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

## 8. Round 1 — intact-merge + shadow budget (2026-12-16)

Measured on the desktop build (RTX 3060, 1280x720 window, `tools/_perf.gd` probe,
headless scene breakdown):

| metric | before | after |
|---|---|---|
| draw calls / frame | 15,449 | 2,441 |
| primitives / frame | 4,567,236 | 4,009,878 |
| avg FPS (6 s, idle city) | 53.6 | 120.2 (vsync cap) |
| static bodies / shapes | 2,408 / 2,414 | 2,408 / 2,414 (unchanged) |
| mesh instances (nodes) | 2,410 | 2,410 shards (hidden) + 328 `IntactMesh` |
| video memory | 118.3 MB | 165.8 MB |

What changed:
- **`scripts/world/fractured_building.gd`** — intact visual merge. At `_ready` all shard
  `MeshInstance3D`s are merged per material into one `ArrayMesh` (via `SurfaceTool.append_from`,
  cached per scene path so instances share it) and added as `IntactMesh`; shard views are
  hidden (`visible = false`, collision is unaffected). The first `_break` calls
  `_show_shards()` which shows the remaining shard views again and frees `IntactMesh` —
  damage/debris/collapse behaviour is unchanged. Small objects (< 300 tris) don't cast
  shadows into the sun cascade.
- **`scenes/main.tscn`**: Sun `directional_shadow_max_distance` 100 → 45 m; all cameras
  `far` 4000 → 180 m (the map is ~120 m across).
- **`project.godot`**: `rendering/lights_and_shadows/directional_shadow/size=2048`
  (`size.mobile=1024`).
- The web "Fast Web GFX" toggle (settings) still disables the sun shadow entirely and
  sets `scaling_3d/scale = 0.78` on top of this.

City triangle budget (sum of all rendered geometry, fractured interiors included):
Cars 1.19 M (37 cars, ~32 k tris each — the worst offender), Buildings 0.88 M,
Props 0.49 M, TrafficLights 0.19 M, Park 0.17 M, Lights 0.15 M, Nature 0.11 M.
Next round candidates: decimate the heavy car/prop fracture meshes or reuse intact
low-poly source meshes for `IntactMesh`; merge static `Roads`/`Fill` tiles with a
MultiMesh; cap debris rigid bodies; merge per-shard colliders into one trimesh per
object (2,408 static bodies today).
### Spawn-time hitch (projectile / effect spawning) — Perf round 1b

User report: spawning projectiles (Yoga puddles, John's thrown cross, Kaho's robot
lasers, Fulk jumps/ults) hitched, worst on Web. Causes + fixes:

- **Damage scan**: every projectile called `call_group("destructible", "damage_at", ...)`
  each physics frame. The group holds 328 destructibles / 2,204 shards, so one call
  walked every shard. `fractured_building.gd` now caches the object's world-space
  AABB (`_world_bounds`) once at setup and rejects hits outside `radius` first.
  Measured (headless desktop): far-point group call 1.309 ms -> 0.142 ms (~9x).
- **Yoga vomit** (`yoga_vomit.gd`): used to build a brand-new `Shader` +
  `ShaderMaterial` + 9 `SphereMesh` per puddle (2 puddles per attack). On WebGL2 a
  new Shader compiles a new GPU program on first draw, freezing the tab every spawn.
  Now one static `Shader` + one shared low-poly `SphereMesh` per session; Web uses
  a cheap single-noise shader (`LIQUID_SHADER_FAST`), 4 blobs, 10x4 sphere; desktop
  keeps the 3-noise shader, 9 blobs, 16x6 sphere.
- **Kaho laser** (`kaho_laser.gd`): cached the two unshaded materials + box meshes
  statically (was 2 new StandardMaterial3D + 2 BoxMesh per beam).
- **John cross shield** (`cross_shield.gd`): one shared wood material + cached box
  meshes per height (was 5 new materials per cast).
- **Kaho boom** (`player_controller.gd`): shared sphere mesh for the explosion flash.
- **Cyt domain** (`domain_expansion.gd`): hemisphere + rim torus meshes cached per
  size instead of rebuilt per cast.

Verified: far hit breaks nothing, a real hit still breaks BuildingA 18 -> 0 shards;
main scene 35-frame render clean. Still first-time-only per session: the first use of
any new Shader variant compiles once on Web (cannot be avoided, only amortized).

### Vivid light grade (2026-12-16) — "SDR looks pale / HDR?"
- The Web export (and this project's renderer) is `gl_compatibility` (WebGL2): it
  renders in 8-bit LDR, so there is **no HDR framebuffer, no glow/bloom** — setting
  `Environment.glow_enabled` on Compatibility made no visible difference in a
  render test (mean diff 1.7/255). True HDR/glow would need Forward+ or Mobile,
  which the Web export cannot use (and would not be "lightweight").
- What we CAN do for free: colour-grade inside the **existing ACES tonemap pass**
  (`Environment.adjustment_*` — no extra pass, no extra draw calls). Applied to
  `scenes/main.tscn` (WorldEnvironment + Sun):
  - `adjustment_enabled = true`, `adjustment_saturation = 1.22`,
    `adjustment_contrast = 1.07`
  - `ambient_light_color = Color(0.43, 0.50, 0.60)`, `ambient_light_energy = 0.29`
  - `fog_density = 0.0018` (less haze = deeper contrast at distance)
  - Sun: `light_color = Color(1, 0.98, 0.94)` (slightly warm), `light_energy = 1.1`
- Tested variants (screens in `%TEMP%` during the session): ACES + adjustments
  (chosen, vivid & natural), Filmic + adjustments (flatter/orange), Linear (paler),
  glow attempt (ignored), extra cool fill DirectionalLight (adds depth but one
  more per-pixel light; skipped to stay light on Web).
- Title screen has its own Environment in `scenes/ui/title_screen.tscn` (UI-owned);
  the same values were posted to Antigravity as a `[REQUEST]` in `AGENT_SYNC.md`.
- Web `Fast Web GFX` still renders 3D at `scaling_3d_scale = 0.78` (bilinear) +
  MSAA off; keep in mind raising it to 0.85–1.0 on capable GPUs would also
  sharpen textures (cost: more fill).


## 9. Round 2 — Web load-time investigation (2026-12-20)

User report: the Web build takes "a whole minute" on Windows vs ~15 s on a Mac.
Measured in headless Chrome on the dev PC (GPU / ANGLE D3D11, RTX 3060; local HTTP server, no CDN):

| build | title ready | main.tscn (TRAINING) ready | index.pck |
|---|---|---|---|
| before | 43.0 s | 64.3 s | 91.7 MB |
| after slimming | ~38–41 s | ~58–64 s | 54.7 MB |

Engine start itself is 1–6 s (wasm fetch/compile + pck download: 0.65 s for the slimmed pck).

Per-frame timing in the title screen after the slimming (temporary console probes, since removed):
- first title frame (UI + character + camera) **8.3 s**; the frame that first draws the city backdrop **22.1 s**; steady frames afterwards **12 ms**.
- `main.tscn` adds 0.8 s load + 0.02 s instantiate + 1.9 s add_child, then ~15 s for the first two rendered frames + 0.25 s fade.
- `city.tscn`: **7,009 surfaces, 684 meshes, 317 distinct material resources, 57 textures**. Native headless instantiate is ~3–5 s, so the Web-only cost is the GL Compatibility (WebGL2 → ANGLE) first-draw setup: one-time shader/pipeline + buffer/VAO creation for the many materials and meshes. That is also why Windows (ANGLE/D3D11) is much slower than Mac.

Changes shipped in v1.2:
- The 26 fractured GLBs (`assets/models/environment/fractured/*_fractured.glb`) no longer embed their own copy of the city atlas: each glb's `images[0]` is now `{"uri": "citybits_texture.png"}` and one shared `fractured/citybits_texture.png` (19,885 B) replaces 26 extracted `*_fractured_citybits_texture.png` (26 × 0.67 MB = 17 MB).
- 9 character basecolor textures: import `process/size_limit=1024` (24 MB → ~6 MB VRAM-compressed).
- `fractured_building.gd`: collider shapes are cached per mesh (`_shape_cache`, `_face_count_cache`) and shared across instances; `static var build_colliders` lets the title backdrop skip collider construction (`title_screen.gd` sets it false while instantiating the backdrop, then restores it).
- `index.pck` 91.7 MB → **54.7 MB** (`index.wasm` 32.0 MB unchanged); native render check confirms buildings/title look the same.

Still slow (next round):
- The ~22 s + ~15 s first-draw costs come from the ~317 material instances / 7,009 surfaces of the city, not from download size. Next step: merge static city geometry per material (or replace the per-glb materials with a handful of shared materials) and give the title backdrop a light city variant, then re-measure.
- Cloudflare Worker could serve pre-compressed pck/wasm (gzip/brotli) with longer caching; GitHub Pages serves the raw pck.
- Seen once in headless Chrome at click time: `Uncaught (in promise) WrongDocumentError: The root document of this element is not valid for pointer lock.` — not verified in a real browser.
