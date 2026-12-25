<div align="center">

<img src="docs/screenshots/gameplay.png" alt="NovaHa gameplay — third-person view down a smashable city street" width="860">

# NovaHa

**A 3D multiplayer battle royale in one small, smashable city block — right in your browser.**

[![Play in browser](https://img.shields.io/badge/%E2%96%B6%20PLAY%20IN%20BROWSER-GitHub%20Pages-2ea44f?style=for-the-badge)](https://faha0401.github.io/NovaHa/)
[![Play on Cloudflare](https://img.shields.io/badge/%E2%96%B6%20PLAY%20ON%20CLOUDFLARE-Workers-f38020?style=for-the-badge)](https://novaha-web.novaha.workers.dev/)
[![Version](https://img.shields.io/badge/version-2.0.6-1f6feb?style=flat-square)](#release-notes)
[![Godot](https://img.shields.io/badge/Godot-4.8-478cbf?style=flat-square&logo=godotengine&logoColor=white)](https://godotengine.org)
[![Made with GDScript](https://img.shields.io/badge/made%20with-GDScript-355570?style=flat-square)]()
[![Platforms](https://img.shields.io/badge/platforms-Web%20%7C%20Windows%20%7C%20macOS%20%7C%20Linux-8a8a8a?style=flat-square)]()

*Nine playable characters · buildings · every car, crate and streetlight can be smashed*

</div>

---

## Play now

**Primary — always the latest release:** **[▶ GitHub Pages — faha0401.github.io/NovaHa](https://faha0401.github.io/NovaHa/)**

**Mirror — may lag behind the latest release:** **[▶ Cloudflare — novaha-web.novaha.workers.dev](https://novaha-web.novaha.workers.dev/)**

**Windows desktop build:** **[Download NovaHa-v2.0.6-win64.zip](https://github.com/Faha0401/NovaHa/releases/download/v2.0.2/NovaHa-v2.0.6-win64.zip)** - unzip and run NovaHa.exe (no install needed; same game as the web build, saves to its own local profile).

Free, runs in the browser, nothing to install.

Desktop browser with mouse + keyboard recommended (Chrome / Edge). On first load the game downloads about **91 MB** (game data plus the engine) and builds the city — give it a moment. Press **F11** for fullscreen so the browser's `Esc` does not release the mouse pointer.

| | |
|---|---|
| **Move / Sprint / Jump** | `WASD` · `Shift` · `Space` |
| **Look** | Mouse |
| **Attack** | Left click (aimed at the cursor for thrown / targeted attacks) |
| **Special / Ultimate** | `Q` · `R` |
| **Switch character** | `1` – `9` (Training only) |
| **First-person view** | `V` |
| **Campaign tools** | `F` · `G` (campaign stages only) |
| **Scoreboard / Pause** | `Tab` · `Esc` |

**TRAINING** is a solo playground — every character is available with `1`–`9`. **CREATE ROOM / JOIN ROOM** starts an online match: **Battle Royale** (shrinking zone, last one standing) or **Brawl** (first to 15 eliminations). Every match starts at 100 HP; health packs restore +30 HP and respawn every 40 s. **PLAY → CAMPAIGN** opens the solo campaign — Chapter 1: Corner Block, four stages rated out of 3 stars for coin rewards, plus a branching upgrade tree. Your coins, stars, upgrades and hero choice save automatically to a profile (editable display name, no sign-up).

---

## Features

- 💥 **A city block you can actually level.** Buildings A–H are pre-fractured into chunky shards with solid concrete cut faces and interior floor slabs. Hit a wall and the pieces break loose as debris while the slabs above come tumbling down. Cars, crates, benches, fences, trees, lamps and traffic lights break too — and you can walk *through* the holes you make. Invisible boundary walls keep the fight inside the block.
- 🎭 **Nine playable characters, each with a special and an ultimate.** From a face-covered domain expansion and a cross shield to spider-bots, a giant comb spin, cola puddles, a Hulk that jumps 13 m into the air, a monster truck of a tank and a slippery banana-man duelist.
- 🗺️ **Campaign and upgrade tree.** Four solo stages on the same block (timed demolition, robot waves, a tank boss, a final brawl) with 3-star ratings and coin rewards, plus a branching upgrade tree: `F` throws a demolition bomb at the cursor, `G` raises a 3 s Aegis shield (and knocks back on activation), and passive perks boost speed, cooldowns and finishing damage.
- 🌐 **Online multiplayer.** Create a room, pick your character, ready up, and the host starts the match. The same city block also runs natively on desktop with local-room play for two players on one network.
- 🕹️ **Built to feel good.** Custom in-game cursor, rebindable keys, mouse sensitivity, volume sliders, fullscreen, third- and first-person cameras, scoreboard, kill feed, hit markers, red damage vignette, automatic pause if the browser steals the pointer, 3 illustrated loading backgrounds with tips, and patch notes built into the title screen.
- 🌍 **Runs where you are.** Playable in the browser and as a native desktop game (Windows, macOS, Linux).

---

## Screenshots

<p align="center">
  <img src="docs/screenshots/title.png" alt="NovaHa title screen with Play, Settings and Quit" width="88%">
</p>
<p align="center">
  <img src="docs/screenshots/destroy.png" alt="A building breaking apart" width="43.5%">
  <img src="docs/screenshots/action.png" alt="A building collapsing after an attack" width="43.5%">
</p>

---

## Characters

| # | Character | Special — `Q` | Ultimate — `R` |
|---|---|---|---|
| 1 | **on9 man** | Calls a fast police car that drives along the aimed direction | 8 s face-domain dome — a walled arena with a face-covered interior that blocks attacks in both directions |
| 2 | **John Ma** | Orbiting cross shield that blocks hits and cuts through props (50 energy) | Book / cross / halo pose, flight and free aimed throws (100 energy) |
| 3 | **wong gau** | Sends the newest spider-bot dashing at the cursor to explode | Builds a squad of spider-bots (max 3); left click commands them to fire lasers |
| 4 | **justsome** | Fast ear-dash in the input direction | One slower AI clone — it rushes the nearest enemy (and only lands hits when truly in reach) and chips 3 damage per hit; 35 HP, 10 s lifetime, 20 s cooldown; it can be killed and shows a hit marker |
| 5 | **Fulk** | Charge ram (30 energy) — crouches for 0.55 s, then lunges 12 m in 0.42 s behind a wide air-wave lane; takes 70% less damage while casting | 5 s Hulk (30 energy, 10 s cooldown after) — turns green, huge jumps; ground attack punches, and an airborne attack hurls the body at the cursor spot for 15 energy (no separate slam cooldown) |
| 6 | **Yoga** | Beer throw; drinks for 0.8 s then goes drunk for 5 s (beer hits ×1.5) | 4 s drunk stagger — each attack lobs two long-range beer globs aimed at the cursor (up to 20 m) that splash on contact (3 m radius, 2.5 s stun) |
| 7 | **Boatship** | Cola spill — brown puddles blind anyone who steps into them | 10 s giant-comb strut — left click spins the comb for a 360° slash |
| 8 | **Dustin** | Missile salvo — fires up to 3 curved, auto-aimed missiles from his shoulder; they leave 0.04 s apart, bank up over the street on a composite Bézier (launch pop → turn → steep dive) and chase the enemies in front of him for 0.7 s before committing to the spot they had reached, landing 0.8 s after cast, or follow your cursor if none are in range — with fewer than 3 enemies the spare missiles lock onto the last one | Calls a tank (150 HP, plus 30 HP for every extra player in the match — 2 players 180, 3 players 210) — it is slow, blocks and crushes street props, and you can peek out of the cupola in first person (`V`); hold left click to fill the red charge bar — it fires on its own when the bar is full, then release and hold again for the next shot; `R` again to climb out |
| 9 | **Banana Man** | Tosses a banana peel at the cursor — whoever steps on it slips and is stunned | 10 s sassy stealth — press `R` again during the window to turn invisible for 1.5 s (1 s cooldown between casts, shown as a ring timer above the `R` slot; the blue filter only lasts while you are invisible), +30% attack speed; every banana hit stacks a banana over the target's head (5 stacks burst) |

John Ma and Fulk run on an energy meter (starts full, refills 2/s) shown as a slim bar above `Q` / `R` with cost hints — a cast is refused if the meter is short: John's meter is 1–100 with `Q` 50 and `R` 100; Fulk's is 1–60 and his `Q` (charge ram) costs 30 (5 s cooldown). His `R` shows `30/15` — 30 to enter Hulk mode (10 s cooldown) plus 15 for the airborne body slam; while Hulk is active the `R` hint shows only `15`, and ground punches stay free. A short 0.2 s beat separates the Hulk dash landing from the slam impact, and slam/Q/speed values are all editable in the balance panel. Dustin's tank reuses the same bar with the tank's HP.

Each character also has a normal attack tied to left click — the classics: wheel-slam, cross throw, envelope swing, spider-bot laser command, Hulk punch, beer-can hurl and comb throw — plus a sky missile aimed at the cursor (Dustin) and a pair of alternating-hand banana throws (Banana Man).

---

## Modes & multiplayer

| Mode | What it is |
|---|---|
| **Training** | Offline solo practice in the same city block. Switch characters freely (`1`–`9`), no score, no pressure. Character select appears only here. |
| **Battle Royale** | Online last-man-standing. After a short grace period a shrinking ring closes in; the zone hurts outside it until one player remains (sudden death close). |
| **Brawl** | Online deathmatch — first to 15 eliminations or highest score at 5:00. Quick respawns with brief protection. |
| **Campaign** | Solo chapter mode — Chapter 1: Corner Block (4 stages, 3-star ratings, coins, upgrade tree, cloud-saved campaign profile). |

- **Rooms:** the title screen **PLAY → CREATE ROOM / JOIN ROOM** flow handles the lobby (room code, owner can edit their name, character pick, ready, host-only mode picker). Matches end on a VICTORY / DEFEAT screen with the final standings: the host can hit **REMATCH** (everyone returns to the waiting room), guests can **RETURN TO ROOM** to wait for the host, or anyone can **RETURN TO MENU**. Rooms stay open after a match; a player who drops mid-match keeps their seat for 30 s and rejoins with the same character and stats. If the room owner leaves, everyone returns to the title.
- **Online & LAN:** Create Room / Join Room works over the internet out of the box. On desktop the same city block runs natively with local-room play for two players on one network.

---

## Release notes

**v2.0.6 - 2026-12-25**
- **Self-update test build**: no gameplay changes; this release verifies the Windows in-app update.

**v2.0.5 - 2026-12-25**
- **Windows self-update fix**: the update helper retries the exe swap until Windows unlocks the file (it used to fail silently when the file stayed locked for a moment) and logs its progress to `%TEMP%\novaha_update.log`.

**v2.0.4 - 2026-12-25**
- **Upgrade tree UI fix**: the trait detail panel no longer widens past the screen edge on locked nodes (shortened + clipped locked button label).

**v2.0.3 - 2026-12-25**
- **Windows app self-update.** When a newer release is on GitHub, the title screen shows an update button that downloads the new build, swaps the app and restarts automatically.
- **Harder, longer campaign stages**: 3 buildings in 75 s, 4 robot waves, a 500 HP tank, and a 4-building stage with clone harassers in 120 s.
- **Skill tree rebuilt**: rounded icon nodes with 3 levels each; click a node to read its effect and level it up on the same panel.
- A fresh campaign profile always starts with 0 coins and only the free root node.

**v2.0.2 - 2026-12-25**
- **Windows app now cross-plays with the browser.** The desktop build joins the same hosted room server as the web version, so app players and web players can meet in the same rooms.
- App and web still keep separate campaign profiles (each device has its own save).

**v2.0.1 — 2026-12-25**
- **Cosmetics — the SKINS shop.** Six global skins — Gold, Chrome, Shadow, Radioactive, Sunset and Midnight — bought with campaign coins and applied as a tint to every hero. Purely cosmetic: no stats, no PvP effect.
- **Where:** PLAY → CAMPAIGN → SKINS. Click a tile to buy & equip, click an owned skin to equip or remove it. The equipped skin is saved with your campaign profile and shows on your own character in Campaign, Training and online rooms.
- The Windows desktop build was refreshed (NovaHa-v2.0.6-win64.zip) and now joins the same hosted room server as the web version, so app and web players can play together.

**v2.0.0 — 2026-12-25**
- **Campaign — Chapter 1: Corner Block.** Four solo stages — First Wreck (timed demolition), Robots Out (spider-robot waves), Tank Trouble (tank boss) and Block Breaker (final brawl) — each rated out of 3 stars and paying coins.
- **Upgrade tree.** Spend coins in the tree starting from City Breaker and its three branches (bomb, shield, passives). `F` lobs a demolition bomb at the cursor; `G` raises a 3 s Aegis shield and bashes nearby enemies on activation; passives boost world damage, speed, cooldowns and finishing damage.
- **Cloud-saved campaign profile.** Coins, stars, upgrade nodes, hero choice and display name are saved automatically per browser / PC (anonymous profile, no sign-up).
- **Campaign enemies.** Spider robots that rush and self-destruct, a tank that shells from range, and Justsome clones, with stage objectives and a countdown shown on screen.
- **All nine characters** keep their `Q` / `R` abilities in campaign stages.

**v1.5.2 — 2026-12-22**
- **Fulk retune**: his energy pool is now 60 (max and start), the charge ram and the Hulk entry both cost 30 and the body slam costs 15 — the `R` slot shows `30/15` outside Hulk and only `15` inside it, the `Q` slot shows `30` — and a short 0.2 s beat now separates the Hulk dash landing from the slam impact.
- **Justsome clone rework**: now a single slower clone (speed 4.5, 35 HP) that only deals its 3 damage when a target is truly within reach (jumping over it no longer counts), clones no longer stand on each other's capsules, can be killed with a visible hit marker, and spawn beside the caster instead of on top of him.
- **Dustin's `Q` stops homing after 0.7 s**: the missiles commit to the spot the target had reached at that moment and finish their dive there.
- **Dustin tank health**: 150 HP, plus 30 HP for every extra player in the match (2 players 180, 3 players 210, ...).
- **Multiplayer Dustin tank**: his whole head now pokes out of the turret cupola for other players and he no longer shows the walking animation while riding.
- **Speeds are tunable for everyone**: walk and sprint speed multipliers exist for all nine characters in the balance panel/config (the existing slow-downs for John Ma, wong gau, Dustin, Banana Man and Yoga are now visible there too).

**v1.5.1 — 2026-12-22**
- **Fulk Hulk slam rework**: inside Hulk mode the body slam costs 15 energy (no separate cooldown) and only happens when airborne — on the ground left click punches, or press `Q` to charge ram; `Q` (5 s) and `R` (10 s) cooldowns show their digits on the HUD.
- **Justsome clones fixed**: the two clones now have a real body that blocks players, stand on the ground instead of floating, and no longer have the blue tint.

**v1.5 — 2026-12-22**
- **Fulk's `Q` is now a charge ram**: he crouches for 0.55 s (glowing hands) then launches forward 12 m in 0.42 s, leaving a wide air-wave lane that marks the hit area. It flattens buildings and street props and hits enemy players (piercing; 16 PvP damage), his punches hit harder, and he takes 70% less damage while casting. Energy costs: Hulk (`R`) 30, charge ram (`Q`) 45 — `Q` is a cooldown ability again and `R` keeps its 10 s cooldown.
- **Hulk can attack now**: inside Hulk mode the left click punches on the ground or body-slams the cursor spot while airborne (jump first, then attack); `Q` (charge ram) also works during the ult.
- **Justsome's `R` is now two distraction clones**: two fast AI copies rush the nearest enemy and chip 3 damage per hit (0.8 s attack rhythm, 1.8 m reach); each has 35 HP and lasts 10 s (20 s cooldown). Their job is to split attention — they deal no world damage and do not explode.

**v1.4.5 — 2026-12-22**
- **Fulk now runs on energy** (same rate as John: 1–100, starts full, refills 2/s). His Hulk ultimate costs 75, so he can no longer enter and leave Hulk mode back to back, and the ground slam costs 25. A slim bar above `Q` / `R` shows his energy with the cost hints.

**v1.4.4 — 2026-12-22**
- **Dustin's `Q` homing**: enemies picked by auto-aim are now tracked while the 3 missiles are in the air — each missile curves onto the target's current position (spare missiles stay on the last enemy) instead of the spot it stood on at cast time. The hit lands where the enemy actually is after 0.8 s, and everyone in the room sees the same chase.

**v1.4.3 — 2026-12-22**
- **Dustin's `Q` — real curves**: each of the 3 missiles now follows a composite Bézier — launch pop from his shoulder, a banked turn, then a steep dive into the target — and they leave 0.04 s apart like a salvo while all landing together 0.8 s after the cast.
- **Dustin's `Q` — 1v1 pressure**: when fewer than 3 enemies are in front, the spare missiles now land around the last auto-aimed enemy instead of falling at your cursor, so a single target takes the whole volley.

**v1.4.2 — 2026-12-21**
- **Dustin's `Q` revamped**: the 3 auto-aimed missiles now really leave his launcher — each one fans out from his shoulder on a Bezier arc, dives onto the nearest enemies in front (or your cursor if none), and lands 0.8 s after the cast. You can now see the volley fly in and curve down, both for you and for everyone else in the room.

**v1.4.1 — 2026-12-21**
- Fixed: Dustin's sky missile and tank cannon shots now deal damage at long range in online matches — a client hit used to be rejected unless the blast landed within 4 m of the shooter.

**v1.4 — 2026-12-21**
- **Dustin** joins the roster: his special (`Q`) fires 3 curved, auto-aimed missiles that arc from his launcher onto enemies in front (or your cursor if none are in range), landing 0.8 s after the cast. His ultimate (`R`) calls a 180 HP tank that blocks and crushes street props and drives slowly — its cannon booms with recoil, a map shake and a red charge bar; hold left click to charge, it fires by itself at full charge, and you must release and hold again for the next shot. Press `V` to peek out of the cupola in first person; `R` again climbs out and a destroyed tank ejects him.
- **Banana Man** joins the roster: `Q` tosses a banana peel at the cursor that trips and stuns whoever steps on it. His ultimate (`R`) opens a 10 s sassy stealth window (30% faster throws): press `R` again to turn invisible for 1.5 s, with a 1 s cooldown before the next recast — a ring timer sits above the `R` icon and the blue filter shows only while invisible. Each banana hit stacks a banana above the target's head and the 5th stack bursts.
- Both newcomers are in the training character switch (`1`–`9`), the lobby picker and online rooms, and both have new 3D-model ability icons. Dustin's and Banana Man's walk/sprint speed multipliers can be tuned in the balance config like the other characters.

**v1.3.2 — 2026-12-21**
- Yoga: thrown beer globs now aim at your cursor (up to 20 m) instead of firing in two fixed lanes; they are bigger (0.6 m) with a 3 m splash. After drinking (`Q`), the next thrown beer hits 1.5× harder — 7.5 PvP damage instead of 5.
- Map boundary: the invisible arena wall is now 60 m tall with a ceiling, so Fulk can no longer fly out of the map.
- Network: rejoining after a disconnect no longer fails when match traffic arrives while the socket is closing, and a fast reconnect can no longer lose the seat to a server timing race.

**v1.3.1 — 2026-12-21**
- John Ma: energy now refills more slowly (2/s instead of 7/s), while his cross shield is 30% stronger and 30% faster.
- Yoga: her beer globs now fly four times farther, are bigger and faster, and fire in two straight lanes — splash radius 2.4 m.
- Cyt: the police car his ultimate calls now drives faster (46 m/s).

**v1.3 — 2026-12-21**
- Rematch and return to room: rooms stay open after a match — the host gets **REMATCH** (everyone back to the waiting room), guests get **RETURN TO ROOM** to wait for the host, and anyone can **RETURN TO MENU**.
- Rejoin: a player who drops mid-match keeps their seat for 30 s and rejoins the room with the same character and stats.
- John Ma now runs on an energy meter: 1–100, starts full, `Q` costs 50, `R` costs 100, refills 7/s and refuses casts when short — a slim energy bar above `Q`/`R` shows the costs.
- Yoga's ultimate is now a 4 s stagger: attacking lobs two flying beer globs per press that splash on contact and stun for 2 s in a 2 m radius; no more ground puddles.
- Cyt's face domain now blocks attacks in both directions (Cyt's own pass through); health packs respawn every 40 s; John Ma, wong gau and Yoga move 15% slower; invisible boundary walls enclose the playable area.

**v1.2 — 2026-12-20**
- Web build slimmed from ~92 MB to ~55 MB of game data (full first load is now about 88 MB) — faster first load on slow connections; gameplay unchanged.

---

## Credits

- **Game, code, characters, sound and music:** Faha0401.
- **UI font:** Kaph (see `assets/fonts/Kaph_License.txt`).
- **Engine:** Godot Engine 4.8 (MIT). 3D tools: Blender.

Released under the [MIT License](LICENSE) — © 2026 Faha0401.
