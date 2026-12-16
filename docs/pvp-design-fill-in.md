# NovaHa PvP — Design fill-in (Phase 2/3)

Fill in each `[ ]` (or answer with the number + option). Recommended defaults are
marked **(rec)**. When this is filled the answers become the implementation spec
for `PlayerStats`, `NetGame`, `GameMode` and the match HUD.

## 1. Game mode / win condition

1.1 Primary mode — pick one:
- [ ] A. **Deathmatch** — first to X kills or highest kills when time runs out **(rec)**
- [ ] B. **Best of N rounds** — last player alive each round wins the round
- [ ] C. **Destroy-the-city score** — points for broken shards / buildings
- [ ] D. Hybrid: kill = 1 pt, destruction = bonus points
- [ ] E. Other: ____________

1.2 Players / teams:
- [ ] A. Free-for-all, 2–4 players **(rec)**
- [ ] B. 1v1 only
- [ ] C. 2v2 teams
- [ ] D. 2–6 FFA (room has 6 slots)

1.3 Match target (number + time):
- Kills to win: ____ (rec 5)
- Time limit: ____ min (rec 3)
- Rounds to win (if 1.1 B): ____ (rec best of 3)
- Tie-break at time up: [ ] sudden death [ ] higher kills [ ] draw

## 2. Match flow / states

2.1 State list (check the ones we keep): Lobby → Countdown(3s) → Round → RoundEnd(3s) → MatchEnd → back to Lobby / Rematch
- [ ] countdown before round start **(rec 3 s)**
- [ ] short inter-round pause showing score **(rec 3 s)**
- [ ] rematch vote / host clicks Rematch **(rec host clicks)**
- [ ] free-roam warmup before match? (rec no)

2.2 Who starts the match?
- [ ] host-only START (current) **(rec)**
- [ ] auto-start when all ready (2+ players)
- [ ] voting

2.3 City reset between rounds:
- [ ] restore every broken building/prop/car at round start **(rec)**
- [ ] keep damage across rounds
- [ ] reset only when starting a new match

## 3. Player combat (HP / damage / death)

3.1 HP:
- Starting HP: ____ (rec 100)
- HP regen? [ ] none **(rec)** [ ] after X s out of combat: ____
- Show HP in HUD: [ ] bar [ ] number [ ] both **(rec both)**

3.2 Damage rules:
- PvP damage scale: same numbers as world damage, ×0.___ for players (rec ×1.0, we balance per ability later)
- [ ] abilities that damage the world also damage players the same way **(rec)**

3.3 Per-character PvP effect (tick if ON):
| Ability | Hits players? | Notes |
|---|---|---|
| Fulk punch 110 / slam 140 / ult slam 230 | [ ] | |
| John thrown cross 60 | [ ] | |
| John cross shield 40 | [ ] | |
| Kaho robot charge 80 / boom 150 / laser 45 | [ ] | |
| Paksum envelope 90 / dash 80 / snake strafe 160 | [ ] | |
| Yoga beer can 60 (4×–6× size) | [ ] | |
| Yoga vomit puddle | [ ] stun 5 s (current) | also damage? [ ] |
| Cyt slam 60 / police car | [ ] | |
| Cyt domain traps inside | [ ] | |
| Fulk ult camera shake | all cameras (already global) | |

3.4 Stun / status:
- Yoga vomit stun 5 s: [ ] keep **(rec)** [ ] shorten to ___ s
- Cyt domain trap: [ ] blocks enemies from leaving **(rec)**; [ ] also slows them
- Fulk camera shake: [ ] when any Fulk slams (current) [ ] only for players near (< __ m)

3.5 Invulnerability / safety:
- Respawn protection: ____ s (rec 2)
- Can you be hit while stunned? [ ] yes **(rec)** [ ] no

## 4. Death & respawn

- Death trigger: HP ≤ 0
- Respawn delay: ____ s (rec 3)
- Respawn point: [ ] fixed per-player spawn **(rec)** [ ] random **(rec alt)** [ ] chosen from list
- [ ] death camera / "You died" text for respawn delay
- Kill credit: [ ] last attacker **(rec)** [ ] environment/self kill = nobody

## 5. Disconnect / join / leave

- Host leaves: [ ] room closes for everyone **(rec, simpler)** [ ] host auto-migrates
- Client leaves: [ ] leaves match, counts as kill for nobody; room continues **(rec)**
- Rejoin mid-match: [ ] not supported in v1 **(rec)** [ ] allow with same code
- Late join while match running: [ ] refused **(rec)** [ ] joins as spectator [ ] joins playing
- Character duplicates: [ ] allowed **(rec)** [ ] unique per room

## 6. Character balance baseline (fill if anything must change)

- Movement speed same for all? [ ] yes **(rec)** [ ] per-character: ______
- Flight (John R) allowed in PvP: [ ] yes **(rec)** [ ] no
- Infinite/free flying outside ult: [ ] as current
- Kaho robot count per player: ____ (current 3)
- Cooldowns: keep current numbers? [ ] yes **(rec)** [ ] change: ______

## 7. What must be synced (host authority)

- [x] player position/yaw/speed/character @20 Hz (done)
- [x] world destruction (done: `WorldDamage` → host `dmg`)
- [ ] player HP / hit / stun / death / respawn (via host `hit` / `hp` / `dead` / `spawn`)
- [ ] ability effects so every peer sees the same outcome (host validates each action)
- [ ] projectiles (beer can, thrown cross, laser, robot): visual on all peers?
- [ ] Fulk ult camera shake: global (current, done)
- [ ] stun / domain trap: authoritative flags from host
- [ ] broken-shard state for mid-match joiners: n/a if late join refused
- [ ] basketball: [ ] local cosmetic only **(rec)** [ ] sync position
- [ ] parked ambient cars: [ ] leave client-side **(rec)** [ ] sync

## 8. HUD / UI needed for v1 (Antigravity contract)

- [ ] HP bar (self) + stun icon
- [ ] kill feed (top-right/left: "A killed B")
- [ ] scoreboard (Tab): kills / deaths / ping
- [ ] round timer + round score (top-centre)
- [ ] "You died — respawning in 3"
- [ ] match end screen: winner + Rematch (host) / Leave
- [ ] (optional) damage numbers / hit marker

## 9. Audio / polish (later — Phase 5)

- [ ] hit / death sounds
- [ ] emotes
- [ ] spectator mode
- [ ] other modes: ______

## My proposed defaults (if you just say "use defaults")
- FFA 2–4 players, first to 5 kills or 3 min, 3 s countdown, 3 s respawn, HP 100.
- All abilities deal PvP damage using the same numbers as the world damage (we
  tune per ability after first playtest).
- Yoga vomit stuns 5 s and also deals its 200 dmg; Cyt domain traps enemies;
  Fulk shake global.
- Host leaves = room closes; no late join/rejoin in v1; duplicates allowed.
- City fully resets at the start of every round.
- HUD: HP + stun icon, kill feed, Tab scoreboard, timer/score, death countdown,
  match-end + rematch.

Fill in anything different and I'll implement straight from the table.
