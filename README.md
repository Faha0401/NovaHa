# NovaHa

3D multiplayer battle royale in one small, smashable city block. Godot 4.8, **GL Compatibility renderer** (the project has to run in a browser, so don't switch renderers).

Design doc: [docs/NovaHa-GDD.md](docs/NovaHa-GDD.md).

## Run it

Open `project.godot` in Godot 4.8 and press F5. The main scene is a bare world — sky, sun, camera. No gameplay yet, that's the point of a clean start.

## Folder map

```
scenes/
  main.tscn            entry point
  characters/          one scene per character (Cyt.tscn, Fulk.tscn, ...)
  world/               map pieces, props, destructible panels
  ui/                  HUD, lobby, character select
scripts/
  characters/          movement, abilities, state machines
  world/               map, destruction, match rules
  ui/                  HUD and menu logic
assets/
  models/characters/   GLB exports from Tripo/Blender, one per character
  models/props/        street furniture, cars, debris chunks
  models/environment/  buildings, ground, landmark
  textures/            shared atlases and decals
  materials/           shared .tres materials
  audio/music/         one track per match, maybe a menu loop
  audio/sfx/           impacts, slams, breaks, UI clicks
  audio/voice/         character barks, ult lines, taunts
  fonts/
docs/                  design docs
```

## Conventions

- **1 unit = 1 metre.** Player capsule is 1.8–2.0 m. If the character looks like a building when imported, the import is wrong, not the map.
- **Characters face −Z**, +Y is up. Godot's convention — a model that faces +Z will moonwalk.
- **Poly budget:** 3–8k triangles per character, 512–1024 px textures. Six characters on screen in a browser is the constraint.
- **One shared humanoid rig** for all characters; characters differ by silhouette props, not skeleton.
- **Crappy on purpose is a style**, so it needs rules: flat shading, one material per character, no smooth normals.

## Physics layers (already named in project settings)

| Layer | Name | Used for |
|---|---|---|
| 1 | World | ground, buildings, walls |
| 2 | Players | character bodies |
| 3 | Damageable | players and breakables that take hits |
| 4 | Props | street furniture, cars |
| 5 | Destructible | wall panels, breakable cover |

## Audio buses

`Master → Music / SFX / Voice` in `default_bus_layout.tres`. Route everything through these from the start; adding buses later means re-checking every player.

## Status

- [x] Project skeleton, layers, buses
- [ ] Greybox block + Cyt controller
- [ ] Fulk kit
- [ ] Host-authoritative netcode (WebRTC or WebSocket — web export can't use ENet)
- [ ] Destructible panels
