# NovaHa — Game Design Doc

**v0.1 — pre-production · working doc**
3D multiplayer battle royale · Godot 4 · small destructible city block · characters are the FD group

> Status: scope and character kits are locked enough to build against. Numbers marked `~` are guesses to tune, not decisions.
>
> **Historical concept doc — superseded where it disagrees with the build.** It was written for a 3-character
> (Fulk / John Ma / Cyt) v1 on a ~120 m block. The shipped roster is 7 characters (on9 man / John Ma / wong gau /
> justsome / Fulk / Yoga / Boatship) on the 8-building `scenes/world/city.tscn` block, with the real kits and
> numbers in [README.md](../README.md) and `docs/asset-pipeline.md`.

---

## 1. Pitch

Drop into one small city block with 3–6 friends. Everyone picks a person from the group chat. Punch, beam, and police-car each other until one is left standing. The buildings are made of stuff you're allowed to break.

The joke is the point: the characters are your friends, the abilities sound like your friends, and the map is a toy instead of a wall.

---

## 2. Design pillars

1. **Readable chaos.** Silly, but you can always tell who hit you and with what. Big silhouettes, loud telegraphs, one colour per character.
2. **The kit sounds like the person.** Fulk punches because he's Fulk. Christian shoots bible verses. Cyt calls the police. If an ability needs a paragraph to explain, it's wrong.
3. **The map is a toy.** Destruction is for goofs and for opening sightlines, not for simulating structural engineering.
4. **Small and finished.** One map, three characters, six players. Ship that before adding a fourth character.

---

## 3. Match loop

- 3–6 players, one city block, no respawns (spectate on death).
- Win = last player alive.
- Length target: **4–7 minutes**.
- **Shrinking play area** (v1 = yes, but cheap): a damage ring closes over the block on a timer, forcing the last two players into the same street. Without it, a 3-player match can stall for ten minutes while everyone hides in a shop.
- Lobby: character select with the three portraits, then host starts. No matchmaking, no accounts, no progression.

---

## 4. The city

Target block: **~120 × 120 m**, 3 streets, 6–8 enterable buildings, one landmark (suggest: a plaza with a fountain — flat, open, good for the final fight and for Fulk's slam).

### Destruction tiers

| Tier | What | Behaviour |
|---|---|---|
| 0 | Props: bins, fences, signs, parked cars, crates | Full rigidbody gibs, no gameplay effect. Cheap and funny. |
| 1 | Wall panels, shopfront glass, interior partitions | Each panel has HP. Breaks into debris. **Building stays standing.** |
| 2 | Structural (columns, floors) | **v1: none**, except maybe one scripted "this building collapses" set-piece later. |

This is the important scope decision: **panels, not voxels.** A building is a shell of ~20–40 breakable panels with a solid collision hull behind them. A slam or explosion damages panels in radius, each broken panel spawns 3–5 debris chunks and disables its collider. You get 90% of the "wreck the map" feeling for maybe 10% of the cost, and it networks in about six bytes ("panel 17 broke").

Full voxel destruction is a different, much bigger project. Don't let it in through the back door.

### Greybox first

Build the whole block with CSG or a GridMap and untextured materials. Play it. Only then replace walls with panel meshes. If the block isn't fun in grey, no street asset will save it.

---

## 5. Characters

| Character | Player | Role | Range | Reads as |
|---|---|---|---|---|
| Fulk | Faha | Brawler / demolition | Melee + radial AoE | Big, loud, green |
| Fake Christian | John Ma | **Troll** / sustain-zoner | Mid-long beam | Holy, glowing, white-gold |
| Dr. White Card | Cyt | Control / setup | Melee + summoned car | Card-themed, police blue |

Three characters, three different jobs: Fulk wrecks the map and everything standing on it, Christian is there to be infuriating and hard to pin down, Cyt decides where the fight happens. That spread is good — keep the next character out of these lanes.

**Three archetypes, three win conditions.** Fulk wins by making the arena smaller. Christian wins by making you chase him somewhere bad. Cyt wins by choosing the arena. If a change makes those three the same, something's wrong.

---

### Fulk (Faha) — Brawler

**Body:** heaviest silhouette in the game. Wide shoulders, big fists, short legs. Reads as a threat from across the block.

**Identity: the map-changer.** If a fight has been going for 30 seconds and the street looks the same, he isn't doing his job. Destruction is his resource — he opens shortcuts, deletes cover, and turns a building into a pile of debris you can't hide behind. Balance him by making him the **slowest character with zero escape tools**: you don't out-trade Fulk, you outrun him. If he catches you, you lose the exchange, and that's correct.

- **Attack — Punch.** 3-hit combo, ~2 m reach. Third hit knocks back and staggers. Fast enough to chain into a slam.
- **Special — Ground Slam.** Short wind-up (0.35–0.5 s, visible crouch + dust ring), then radial AoE ~6 m. Damage falls off with distance. **Breaks Tier 0 and Tier 1 in the radius.**
- **Ult — "Green Mode", 15 s.** Turns green, grows ~1.3×, gains move speed and damage, slam radius grows to ~9 m. Everything in the radius goes, including wall panels and parked cars.
- **Notes.** The 15 s is long on purpose — the ult should feel like *the map lost*. Don't shorten it to balance him; balance the base form instead (slower walk, no gap-closer, slam on a real cooldown). Keep the slam's wind-up even in the ult, but let it chain: ult Fulk should be able to walk through a shopfront, slam, and do it again.
- **Deliberate unfairness:** his ult is the single strongest window in the game. That's the fantasy. The counter is that everyone can see it coming and he can't catch anyone who runs.

---

### Fake Christian (John Ma) — Troll / Mage

**Body:** tall and thin, floats slightly when idle. Pale robe, gold trim, halo. He should look like he's not taking this seriously.

**Identity: the troll.** He isn't trying to win the damage race — he's trying to make you angry enough to make a mistake. The whole kit is "undo your work, then be somewhere you can't reach":
- You land a good hit → he heals it back and floats away.
- You chase him → he leads you into Cyt's dome, off a roof, or into Fulk's slam.
- You're fighting someone else → he's pecking at you with beams and text.

**Rule for a troll character: he must be weak in a straight fight.** Lowest DPS in the game. If Christian wins a face-to-face trade, he's not a troll anymore, he's just a strong character who happens to be annoying, and the joke dies. His win condition is *you getting frustrated*, not his damage numbers.

- **Attack — Text Beam.** Fires a beam carrying floating holy text (the text is cosmetic; the beam is the hitbox). **Use a fast projectile, not hitscan** — a projectile is visible, dodgeable, and replicates cleanly over P2P without server-side hit confirmation. Low damage, fast fire rate: death by a thousand verses.
- **Special — Prayer.** Heals himself over ~3 s, but **deals ~30% less damage while the heal is active**. The troll move: heal *while* you're swinging at him, so your good hit looks like it did nothing.
- **Ult — "Ascension", 10 s.** Halo ring + wings, flight, extra speed, and the beam becomes a 3-beam spread while airborne. Pure "can't touch me" mode — he's up there, you're down here, he's typing scripture at you.
- **Taunt (suggested).** A dedicated taunt key that spams text above his head. Cheap to build, does nothing mechanically, and is exactly what a troll needs. Cosmetic only, never synced as gameplay.
- **Notes.** He's the only character who can leave the ground, so he's also the only one who can escape Cyt's dome early by flying over it — that's counterplay, not a bug. Give the dome a ceiling once his ult is up, or the dome becomes useless the moment Christian pops.
- **The text matters.** Use real, ridiculous lines (and his actual group-chat quotes if you can get away with it). The text is 80% of why he's funny — a generic "HOLY BEAM" is a wasted character.

---

### Dr. White Card (Cyt) — "stupid" / Control

**Body:** normal build, but with an oversized playing card as a weapon and a permanent "done with this" posture.

- **Attack — Card Swing.** Plain melee arc, no combo, slightly slower than Fulk's.
- **Special — Call Police.** Long cooldown. A police car arrives along the nearest street, slow, and hits hard — either it drives through and plows anyone in its path, or it stops and fires. Pick one; "drives through" is funnier and simpler to build.
- **Ult — Domain Expansion.** Drops a dome over an area. **Anyone inside cannot leave** for the duration. Inside the dome, his special cooldown is heavily reduced, so the police car can come back around before the dome drops.
- **Notes.** The dome + police car is the best-designed interaction in this doc: one ability creates the arena, the other is the payoff. That means the dome **must** be telegraphed (a growing ring on the ground for ~1.5 s before it snaps shut), or it reads as an unavoidable instant death.
- **Parked question:** does Cyt get trapped in his own dome? (Suggestion: yes, but he keeps the reduced cooldown — that's his edge inside.)

---

## 6. Networking

**"P2P" in practice = a host-authoritative listen server.** One player's game is the server; everyone else connects to them over ENet. This is what Godot gives you with `ENetMultiplayerPeer` and it's the right call for 3–6 friends. A full mesh (everyone authoritative over everything) means conflicting damage and duplication bugs you do not want to debug.

### Who owns what

- **Host owns:** player positions (or at least validates them), damage, ability activation, panel breaks, police car path, dome timer, storm timer, match state.
- **Clients own:** input. Clients send *intent* ("I pressed slam at this position"), never *results* ("I dealt 30 damage").
- **Not replicated:** debris physics, VFX, cosmetic text. Those are local and deterministic from an event.

### The bits that actually bite

- **NAT.** Friends on different home networks will not connect by IP without port forwarding. Plan for a relay: Steam Datagram Relay (if on Steam), Epic Online Services, or something like playit.gg / Tailscale for testing. **This is the #1 practical blocker for "P2P with friends" and it has nothing to do with your gameplay code** — decide your relay story before you write netcode.
- **Debris.** Never sync rigidbodies. Sync "panel 17 broke at t" and let every client spawn its own debris with a seed derived from the panel index. Same reason: deterministic, tiny.
- **Bandwidth budget.** 10–20 KB/s per client is plenty for this game. If you're above that, something is being synced that shouldn't be.
- **Cheating.** Don't care for v1. Friends-only. Note it and move on.

Godot pieces to use: `MultiplayerSpawner` + `MultiplayerSynchronizer` for player nodes, `@rpc` for events, `set_multiplayer_authority` on the player's own inputs.

### If the target is the web

Browsers can't open UDP sockets, so `ENetMultiplayerPeer` is **desktop-only**. A web build has to use **WebRTC** (`WebRTCMultiplayerPeer`) or **WebSocket** (`WebSocketMultiplayerPeer`) — and both still need something running:

- **WebRTC** needs a tiny **signaling server** (just swaps connection info between players) plus STUN, and a TURN relay for players behind strict NAT. So "no server" doesn't survive the browser — but it's a cheap signaling service, not a game server.
- **WebSocket** needs a relay. At that point you're paying for a server anyway, and a **headless Godot server on a ~€4/mo VPS** is simpler and more reliable than WebRTC + TURN. This is the option to seriously consider if web is the target.
- **Renderer:** the web export must use the **Compatibility** renderer (Forward+ / Mobile don't run in browsers). Low-poly helps a lot here — test on a real laptop browser early, that's the actual performance limit.
- **Hosting:** itch.io or a static host serves the game fine, but connects nobody on its own. Decide the multiplayer transport *before* the web export, or you'll rewrite the netcode.

---

## 7. Art & animation plan

**"Crappy on purpose" only works if it's consistent.** Deliberately low-poly reads as a style when proportions, shading, and scale are uniform, and as "unfinished" when they're not. Rules:

- One shared humanoid rig (~8 bones, blocky segments) for all three characters. One animation set (idle, run, jump, attack, special, ult, hit, death). Differentiate with **silhouette props**: Fulk's fists, Christian's halo/wings, Cyt's giant card.
  This is the single biggest time saver in the project — three unique rigs and three animation sets is weeks of work you don't need.
- One material per character plus a tint. Flat shading, no normal maps, no smoothing groups.
- Build the crappy model in Blender, export **glTF**, import into Godot 4. (See the Tripo pipeline below.)
- Character animation via `AnimationPlayer` + `AnimationTree` (StateMachine or BlendTree); drive ability timing off animation events rather than hardcoded timers where possible.
- Street assets: Kenney (city kits), Quaternius, Poly Pizza are all CC0 and low-poly flat-shaded, so they'll sit next to your blocky characters without a style clash. Pick **one** source family and stick to it.
- Model order: blockout capsule → body proportions → silhouette prop → one material → idle + run. Get a character *moving* before you detail it.

### Tripo3D → Godot pipeline

Tripo offers several export formats. **Take GLB** (binary glTF) every time.

- **GLB** is one file containing mesh + material + textures + skeleton + animations, and Godot 4 imports it natively — drag it in, done.
- **FBX** works but Godot 4 needs the external FBX2glTF converter: one more install and one more failure point for zero benefit.
- **OBJ** carries no rig, no materials, no animation — useless for a character.
- **USDZ** is Apple's format. Not for games.

Then fix the things Tripo won't fix for you:

- **Poly count.** Tripo output is typically 50k–200k triangles with a 2K/4K baked texture. For six players in a browser, decimate to **~3–8k tris per character** and one **512–1024 px** texture. A 200k-tri character isn't "crappy on purpose", it's just slow — and on the web it's slow for everyone in the lobby.
- **Scale.** Drop the import next to a 1.8 m capsule. Tripo isn't guaranteed to export in metres; fix the scale in Blender and apply the transform, so the skeleton doesn't inherit a weird scale.
- **Rig.** Tripo's auto-rig is fine for a static pose, but its skeletons won't match between characters. **Retarget onto your shared 8-bone rig in Blender** — that's what makes one animation set work for all three. Skip this and every character ends up with its own animation set, and the time saving is gone.
- **Body only.** Keep the Tripo mesh as the body, and add the silhouette prop (Fulk's fists, Christian's halo/wings, Cyt's card) as a separate mesh parented to a bone, so you can swap and tint it without re-exporting the body.
- Export from Blender as GLB with modifiers applied, one material, and check it in Godot's import dock before it goes in a scene.

---

## 8. Build order (vertical slice)

1. **Greybox block + controller.** `CharacterBody3D`, third-person `SpringArm3D` camera, run/jump. No networking.
2. **Fulk, complete.** All three abilities, damage, death, against a dummy. This validates the whole ability architecture.
3. **Host-authoritative netcode, 2 players.** Movement + one ability + damage. If this works, the rest is content.
4. **Destructible Tier 0/1 panels** with seeded debris.
5. **Christian, then Cyt.**
6. **Match layer:** lobby, character select, storm, win screen, spectate.

Stop and playtest after step 2. If punching a dummy through a wall isn't fun on its own, fix that before adding characters.

---

## 9. v1 scope cuts (deliberate)

- 1 map, 3 characters, max 6 players.
- No full building collapse. No player ragdolls (simple death animation + gib is enough and funnier).
- No cosmetics, progression, accounts, matchmaking, voice chat.
- No bots in v1 — though you'll want one dumb chase-and-punch bot purely so you can test solo. Call it a test tool, not a feature.

---

## 10. Open questions (parked)

- Storm or no storm? (Leaning yes — 4-minute timer, see §3.)
- Does Cyt get trapped in his own dome? (§5)
- Fulk's ult stays at 15 s; the open question is how much *reach* he gets inside it — does he get any gap-closer at all, or is catching people purely their mistake?
- Christian's beam: projectile (recommended) or hitscan?
- Christian's taunt: separate key, or bound to the special while standing still?
- Police car: drive-through or stop-and-shoot? (Recommended: drive-through.)
- Do we need a dedicated "test bot" as an actual character slot, or a debug toggle?
