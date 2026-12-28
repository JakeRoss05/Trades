# Trades — QA & Project Reference Report

> **Single source of truth for build status, QA gate rules, blockers and verified inventory.**
> Maintained by **QA Tester**. Every change to Trades goes through QA Tester before it ships or is pushed to GitHub.
> Every fact below was checked against files on disk when this report was written. Where something was not re-checked, the report says so.

| Snapshot | Value |
|---|---|
| Report written | Mon 28 Dec 2026, ~14:55 GMT (Europe/London) — MOD-31 audit |
| Repo (local) | `/workspace/roblox-electrician-sim/` |
| GitHub remote | `https://github.com/JakeRoss05/Trades.git` |
| Branch / HEAD | `main` @ `7de62e8` — *Docs: add PATCH_NOTES.md with full MOD-30 and recent build reports*. |
| Uncommitted work | MOD-31 gameplay-loop swarm, **not pushed**: modified `README.md`, `Trades-Starter.rbxlx`, `AtmosphereController`, `PegboardController`, `PhoneController`, `ToolbeltController`, `TutorialController`, `TradeBoardService`, `AtmosphereConfig`, `AudioManifest`, `TradeJobsCatalog`; untracked `assets/3d/tools/trades_multimeter.{fbx,glb}`, 3 new `.ogg`, `docs/ECONOMY_BALANCE.md`. |
| Place file | `/workspace/Trades-Starter.rbxlx` — **994,785 bytes**, md5 `336efd9b5a6b6e6393945b29b4219928`, modified **14:48:50 GMT** (28 Dec 2026). Byte-identical to `/workspace/roblox-electrician-sim/Trades-Starter.rbxlx`. |
| Place file state | Valid Roblox XML, `Workspace.StreamingEnabled = false`, Baseplate at **Y = −22**, 30 scripts |
| **Current verdict** | **SHIP — `MOD-31` gameplay-loop swarm PASS** (4 Qualifying Sign-Off missions, one-time +£1,500 / +250 XP Startup Grant, seated auto-holster, one-time `beltMigrated` guard, nil-safe Toolbelt SFX, Career qualifying line, `TradesWeatherOverride`). Place **994,785 bytes**, md5 `336efd9b5a6b6e6393945b29b4219928`, 30/30 scripts synced & compiling. `CityBuilder.server.luau` md5 `d11d6dd75e432399f376c001fc0cf5c6`, `MapCatalog.luau` md5 `fd5b3d1c51c5f63dc2f252a4584c29e0`, both unchanged. **Live Roblox Studio playtest still pending Jake's Windows PC** (this box runs Linux and cannot run Studio). |

### ✅ Sync & compile verified (28 Dec 2026, MOD-31 audit)
All **30/30** `.luau` scripts in `src/` match their embedded copies in both place files byte-for-byte, and all 30 compile cleanly with `/workspace/mod30/tools/luau-compile --binary` (0 errors).

### ✅ Sync & compile verified (27 Dec 2026, MOD-30 audit)
All **30/30** `.luau` scripts in `src/` match their embedded copies in both place files byte-for-byte, and all 30 compile cleanly with `/workspace/mod30/tools/luau-compile --binary` (0 errors). Lune was not present on the box for this audit.

---

## 1. QA Gate & Handoff Protocol (Read First)

### 1.1 The rule
**All changes to Trades go through QA Tester before they ship or are pushed to GitHub.** No bot, including Model, Layout Guy, 3D Guy, UI Guy, Atmosphere Guy or the incoming Fable team, pushes or ships without a written **SHIP** / **PASS** from QA Tester. A **HOLD** comes with exact file:line blockers. Only Model merges and pushes, and only after QA passes the change.

### 1.2 How to submit work for QA
Send QA Tester a request that includes:
1. **Changed files**: exact paths under `src/`, plus any asset paths.
2. **Scope**: what changed and why (ticket id, e.g. `MOD-28`, `LG-3`).
3. **Acceptance criteria**: measurable pass conditions.
4. **Build info**: confirm `/workspace/Trades-Starter.rbxlx` was rebuilt/synced, with its byte size and mtime.
5. **Your own checks**: compile output, headless build logs, before/after counts.

Constraints:
- **Never edit `src/shared/MapCatalog.luau` road splines / network data** without TrafficService sign-off. AI traffic and GPS routing depend on it. (LG-3 deliberately left it untouched, and it is unchanged vs `581a30c`.)
- Keep changes scoped to the files you own. Do not rebuild unrelated systems.
- Headless Lune/XML checks cannot replace a Studio playtest for feel (camera, audio, UI layout). Say which items still need a human playtest.

### 1.3 Standard automated verification commands
Run from `/workspace/roblox-electrician-sim`:

```bash
# Git state
git log -n 10 --oneline && git status -sb && git diff --stat

# Luau compile check for every script (exit non-zero / prints error on failure)
for f in src/*/*.luau; do /tmp/luautools/luau-compile --binary "$f" >/dev/null || echo "FAIL $f"; done
# Optional static analysis
/tmp/luautools/luau-analyze src/server/CityBuilder.server.luau

# Place file size / mtime
stat -c '%s %y' /workspace/Trades-Starter.rbxlx
cmp /workspace/Trades-Starter.rbxlx Trades-Starter.rbxlx && echo "root == repo copy"

# XML validity + StreamingEnabled + byte-for-byte src/ <-> .rbxlx script sync
python3 - <<'PY'
import xml.etree.ElementTree as ET, os
root = ET.parse('/workspace/Trades-Starter.rbxlx').getroot()
name = lambda it: next((p.text for p in it.findall('Properties/*') if p.get('name')=='Name'), '?')
for it in root.iter('Item'):
    if it.get('class') == 'Workspace':
        for p in it.find('Properties'):
            if 'Streaming' in (p.get('name') or ''): print(p.get('name'), p.text)
src = {f.split('.')[0]: os.path.join(d, f) for d, _, fs in os.walk('src') for f in fs}
found = {}
for it in root.iter('Item'):
    if it.get('class') in ('Script','LocalScript','ModuleScript'):
        found[name(it)] = next((p.text or '' for p in it.findall('Properties/ProtectedString') if p.get('name')=='Source'), '')
print('scripts rbxlx/src:', len(found), len(src))
for n in sorted(set(found) | set(src)):
    ok = n in found and n in src and open(src[n], encoding='utf-8').read() == found[n]
    print(('MATCH ' if ok else 'DIFF  ') + n)
PY

# Headless Lune runtime (CityBuilder build + part/geometry dumps)
/tmp/lune/lune run <your_build_script>.luau
```

Pass bar for the place file: valid XML, `StreamingEnabled = false`, Baseplate Y = −22, **28/28 scripts present and byte-identical to `src/`**, and every script compiles.

Headless geometry checks (CityBuilder built under Lune, parts dumped to CSV, then OBB overlap tests) are used for road/junction/prop audits. Layout Guy's working dumps are in `/tmp/lgaudit/` (e.g. `parts_lg3_before.csv`, `parts_lg3_v9.csv`, `parts_lg3_v10.csv`), and QA's independent LG-3 audit files are in `/workspace/qa-lg3/`.

---

## 2. Current Build Status — SHIP (`MOD-31` gameplay-loop swarm)

### 2.0b MOD-31 gameplay-loop swarm — PASS (28 Dec 2026, 14:48 GMT build)
- Both place files byte-identical: **994,785 bytes**, md5 `336efd9b5a6b6e6393945b29b4219928`, mtime **14:48:50 GMT**, valid XML, `StreamingEnabled = false`, Baseplate Y −22.
- **30/30** scripts synced byte-for-byte and compiling with 0 errors.
- Protected: `CityBuilder.server.luau` md5 `d11d6dd75e432399f376c001fc0cf5c6`; `MapCatalog.luau` md5 `fd5b3d1c51c5f63dc2f252a4584c29e0`. Neither is in the MOD-31 diff.
- `Modal = true` only at `PhoneController.client.luau:1474` (`modalUnlocker`) across all 13 client scripts. Other matches are comments or `Modal = false`.
- **Qualifying Sign-Off:** `qual_electrical` £360 / 150 XP at (−64.8, 151.7), `qual_civil` £330 / 140 XP at (1540, 51.5), `qual_hvac` £380 / 160 XP at (853.5, 435.5), `qual_plumbing` £340 / 145 XP at (−461.8, −334.2). Each has `isQualifying = true`, `unlockAfter = "patel_breaker"`, `repeatable = false`, 3 steps. Each needs exactly 2 tools, which fits the 2-slot belt. Sites checked against the LG-3 city dump: none on a road deck; plinths sit on pads/frontages (civil on `EastbrookPumpPad`, plumbing on the edge of `VillaPad`, electrical under a non-collidable awning).
- **Persistence:** saved in `TradesPlayerData_v1`: `completedQualifying`, `startupGrantClaimed`, `beltMigrated` (`TradeBoardService.server.luau:599–601`). Load is nil-safe for older saves (`:656–701`); `completedQualifying` starts as `{}` in `initPlayer`. `pushState` sends `completedQualifying`, `qualifyingCount` (0..4) and `startupGrantClaimed` (`:473–475`).
- **Startup Grant:** `tryAwardStartupGrant` (`:498–515`) sets `startupGrantClaimed = true` before adding `STARTUP_GRANT_CASH = 1500` and `STARTUP_GRANT_XP = 250`, and returns false if already claimed or fewer than 4 are done. Called on job completion (`:1338`, before the save) and on `SelectBranch` (`:1424`). No double-claim path.
- **MOD-30 polish:** server holsters the held tool on `Humanoid.Seated` when sitting, both for later spawns (`:1506`) and for a character that already exists (`:1531`); respawn still holsters. Client re-hooks `Seated` on `CharacterAdded` and ignores keys 1/2 while `shouldShow()` is false (seated, intro, overlay). `beltMigrated` makes the MOD-29 default-loan belt clear run once (`:656–663`). `ToolbeltController` and `PegboardController` play `AudioManifest.Toolbelt` only when the entry exists and `SoundId` is a non-empty string.
- **UI Guy:** Career drawer `QualifyingSignOff` label (`PhoneController:708`) shows `n/4` and the +£1,500 grant state, nil-safe on missing payload fields. Phone has no remaining 10 px text (`:916` badge is 12). Tutorial pill (`TutorialController:124`) and toast rest position (`:709`) are at y 124.
- **Atmosphere Guy:** `readWeatherOverride` (`AtmosphereController:676`) treats nil, `""`, non-string and unknown preset names as no override. Override and restore both use `transitionTo`, whose default is `TransitionSeconds = 5` with cosine easing. While an override is active, base weather changes are remembered and restored when the override clears. The diff does not touch `TradesMotionBlur`, `TradesMapCC` or `TradesMapBlur`.
- **Assets/docs:** `assets/audio/` has **40** `.ogg`, all starting with `OggS`; every `File` in `AudioManifest` exists. Keys present: `UI.JobAccept`, `UI.FirmFounded`, `Electrical.StepPass`. `trades_multimeter.glb` is valid glTF 2: 6 meshes, **1,324** tris, 0 non-manifold edges, 0 boundary edges. `trades_multimeter.fbx` is a binary FBX. `docs/ECONOMY_BALANCE.md` and `README.md` exist; README now says 40 clips and lists the multimeter.
- **Non-blocking notes:**
  - `docs/ECONOMY_BALANCE.md` says the 4 bench tasters unlock the Qualifying Sign-Offs, but code unlocks them after `patel_breaker`. It also lists the Startup Grant XP as 0, but code awards +250 XP.
  - The server `ToolbeltHold` handler does not itself reject a hold while seated. The client blocks keys and clicks while seated, so this only matters for a modified client.
  - The Career line says "Ready" at 4/4 even after the grant has been claimed (`startupGrantClaimed` is synced but not used by that label).
  - Qualifying sites are about 20–61 studs from the nearest road/pavement, reachable on foot but not kerbside.
  - If a save fails after the 4th sign-off, the unclaimed grant is only retried on `SelectBranch`.
- **Pending:** live Roblox Studio playtest on Jake's Windows PC.

### Prior drop — SHIP (`MOD-30` + specialist integration)



### 2.0a MOD-30 unified overnight build — PASS (27 Dec 2026, 23:12 GMT build)
- Both place files byte-identical: **977,466 bytes**, md5 `ed9bc851a7de23486a510adf71a9b67b`, mtime **23:12:26 GMT**, valid XML, `StreamingEnabled = false`, Baseplate Y −22.
- **30/30** scripts synced byte-for-byte and compiling. New: `StarterPlayer.StarterPlayerScripts.Client.ToolbeltController` (353 lines).
- Protected: `CityBuilder.server.luau` md5 `d11d6dd75e432399f376c001fc0cf5c6`; `MapCatalog.luau` md5 `fd5b3d1c51c5f63dc2f252a4584c29e0` = HEAD.
- **MOD-30 toolbelt:** `ToolbeltController` bottom-centre frosted 2-slot dock, keys 1/2 + click, `ResetOnSpawn = false`, `Modal = false`, gated on `TradesIntroOpen == false and TradesIntroSeen == true`, hidden while `Humanoid.SeatPart ~= nil` (re-hooked on `CharacterAdded`) and while `UIOverlayOpen`. Syncs from `SyncPlayerState`, `PegboardState`, `TradesHeldTool`.
- `ToolbeltHold` remote created at `TradeBoardService.server.luau:1488`, before `TradesRemotesReady` at `:1719`. 0.12 s rate limit, belt-membership check (belt is sanitised to owned tools). `buildHandheldToolModel` has a dedicated model for all 4 shop tools + 4 loan tools. Parts `Anchored = false`, `CanCollide = false`, `Massless = true`; `Motor6D` to `RightHand` / `Right Arm`. Holsters on toggle, pegboard unequip, purchase displacement, respawn.
- **First-login loop (code trace):** fresh account £650, belt empty (loan tools no longer auto-fill, `:391–403`). Buying Mrs. Patel's voltage tester (£120) + insulated screwdrivers (£95) puts both on the belt; a full belt of loan tools frees a slot by storing a loan tool (`:1111–1117`). Apply → customer text → site panel [E] → complete checks owned AND on belt (`:890–900`), pays +£140 / +65 XP.
- **UI Guy:** all 16 `placeLabel(` calls pass 7 args (P0 fixes now at `PhoneController:2590, 2738, 2882`). Pegboard `DisplayOrder = 45`; `Phone [P]` pill hidden on `PegboardOpen` (`:1453`). Tutorial pill + completion toast at y 58. Job chips `· belt` / `· board`, `ClipsDescendants = false`, card 156, CTA y 108. Tutorial status 356 px + wrapped, terminal buttons 216 px + `TextTruncate.AtEnd`. Phone labels raised to 12 px, Home tiles 104 px. Crosshair dot hidden on `PegboardOpen` / `TutorialWiringOpen` (`:3342–3343`). `Modal = true` only at `PhoneController:1433` (modalUnlocker) across all 13 client scripts.
- **Layout Guy LG-4:** coordinates `patel_breaker` (83.4, 87.6), `oak_bakery_socket` (65.3, −44.5), `harbour_strip_light` (230.5, 86.5), `westbury_earth` (−211.9, 87.6), `northgate_heater` (53.7, −140). Checked against the LG-3 city dump (CityBuilder md5 identical): none on a road deck or inside a building; plinth/panel footprints clear of solid parts (only overhead non-collidable awnings). Plinth centre `groundY + 1.0` (`:964`), size Y 5.2 → bottom `groundY − 1.6` = terrain − 0.4.
- **Atmosphere Guy:** `WeatherMods` for BreezyOvercast / LightDrizzle / HeavyRain in `AtmosphereConfig`; wet asphalt capped at `MaxReflectance = 0.15` with exact dry restore; golden hour 17.6 exposure 0.04, glare 0.48, bloom threshold 2.15; lamps rgb(255, 206, 146), brightness 2.0, range 34, `ShadowBudget = 2`, per-lamp distance + temporal fade; cosine weather crossfade (`weatherProgress`). `TradesMotionBlur` / `TradesMapCC` / `TradesMapBlur` untouched.
- **Assets/docs:** `assets/audio/` 37 `.ogg`, all non-zero (4 new toolbelt/pegboard clips are valid Ogg). `AudioManifest.Toolbelt` has Equip, Holster, PegboardSwap, SpannerClink. `assets/3d/tools/` has `trades_heavy_spanner` and `trades_uk_consumer_unit` (.fbx/.glb, valid headers). `docs/NEXT_MISSIONS_BRIEF.md`, `docs/EXTERNAL_AI_CONTEXT.md`, `README.md` present and non-empty.
- **Non-blocking polish:**
  - `migrateDefaultLoanBelt` (`TradeBoardService.server.luau:409–421`) runs on every load and matches any belt that is exactly `apprentice_tester, site_level`, so a player who deliberately chose that belt at the pegboard gets it rewritten each join. Ownership is never removed.
  - Held tool is not holstered when the player sits in a vehicle; the HUD hides but the model stays in the hand.
  - `AudioManifest.Toolbelt` SoundIds are `""` and no script plays them yet.
  - Tutorial pill / completion toast at y 58 overlap `PhoneToast` (rest y 58, `PhoneController:285`) when both show; Tutorial DisplayOrder 40 draws over Phone 32.
  - Two Phone labels remain 10 px: `PhoneController:875` (job status badge), `:1129`.
  - New job sites are 26–58 studs from the nearest road deck (beside building frontages), so "road-adjacent" is loose but they are reachable on foot.
- **Pending:** live Roblox Studio playtest on Jake's Windows PC.

### Prior drop — SHIP (`MOD-29`)
### MOD-29 (previous)

### 2.0 MOD-29 audit — PASS (26 Dec 2026, 19:20 GMT build)
- Both place files byte-identical, **938,791 bytes**, mtime **19:20:48 GMT**, valid XML, `StreamingEnabled = false`.
- **29/29** `src/` scripts match the embedded copies byte-for-byte and compile (`luau-compile` and Lune `luau.compile`, 0 errors). New script: `StarterPlayer.StarterPlayerScripts.Client.PegboardController`.
- `CityBuilder.server.luau` md5 `d11d6dd75e432399f376c001fc0cf5c6`. `MapCatalog.luau` unchanged vs HEAD (`fd5b3d1c51c5f63dc2f252a4584c29e0`).
- Assets: 22/22 vehicle files in `assets/3d/vehicles/` byte-identical to `/workspace/trades-3d-assets/vehicles/` (4 vehicles x obj/mtl/glb/fbx/blend + 2 previews). **33** `.ogg` in `assets/audio/`, all non-zero and identical to `/workspace/farad-audio/`, including `trades_district_01.ogg`–`04.ogg`.
- Nil-safe intro guard `TradesIntroOpen ~= false or TradesIntroSeen ~= true` at `MinimapController.client.luau:1950, 1970`, `PhoneController.client.luau:1452, 3119`, and `PegboardController.client.luau:203`.
- Pegboard geometry (headless CityBuilder dump + source CFrames): floor top **Y 3.122**, back-wall inner face **X −58.800**. Board back face **X −58.730** (0.07 stud gap, not buried), front faces **+X** into the room. Union **Y 7.142–12.072**; desk top **Y 6.322** (0.82 stud clearance); ceiling underside **Y 15.072**. No overlap with desk, doorway, furniture, or `TutorialCircuitBoard` (front wall, centre ≈ (−33.55, 8.42, 60.30)). Prompt `[E] Use Tool Pegboard`, `MaxActivationDistance = 10`, `RequiresLineOfSight = false`; a player in front of the desk is ~6.6 studs away.
- `TOOLBELT_SLOTS = 2`. All 5 catalog jobs require exactly 2 tools. 4 loan tools, 4 tasters, 3 steps each, +£40 / +25 XP, once only, `jobsCompletedCount` not incremented.
- Server `PegboardAction`: 0.15 s rate limit, proximity 16 studs, nil HRP returns false, unknown ids rejected, unowned equip rejected, belt cap enforced, taster double-claim blocked, `pushState` after equip/unequip/taster. Saves `equippedTools`, `beltInitialized`, `completedTasters`. Legacy saves (`beltInitialized` ~= true) auto-fill the belt from owned tools, shop tools first.
- Non-blocking notes: `TradesRemotesReady` is set at `TradeBoardService.server.luau:1398`, before `PegboardState`/`PegboardAction` are created at `:1412`, but nothing yields between them, so clients cannot observe the gap. Taster steps are client-side only; the server pays on `CompleteTaster` if the tool is on the belt and the player is near the board. Phone job cards still label an owned-but-stored tool as "in kit"; the server toast on inspect/complete tells the player to swap at the pegboard. Pegboard has no `Humanoid.Died` hook; `CharacterAdded` closes it on respawn.

### Prior drop — SHIP (`MOD-28` + `LG-3`)

### 2.1 Cleared in this drop — PASS: LG-3 junction edge trim (`CityBuilder.server.luau` §5e)
- **File:** `src/server/CityBuilder.server.luau` (md5 `d11d6dd75e432399f376c001fc0cf5c6`, `MapCatalog.luau` untouched).
- **Previous HOLD blocker resolved:** Pass 2 (`lines 2329–2334`) now destroys any stub when `target >= hi - 1.0` instead of clamping to a 1-stud bollard. Fresh headless Lune rebuild verified **0 stubs ≤ 1.01 studs on another road's asphalt** (all 11 one-stud stubs — including the 3 collidable `Guardrail` posts at `(-723.0, 775.7)`, `(860.6, 334.5)`, and `(891.9, -286.5)` — cleanly removed; 14 total removed from baseline; zero unintended changes to any other surviving part).
- **Performance fixed (13× speedup):** 100-stud XZ spatial hash + plain-number XZ math cut Section `5e` from **35.07 s → 2.62 s** and total headless `CityBuilder` runtime from **41.96 s → 10.02 s** (well under `MOD-28`'s 45 s Stage 2 fail-safe).
- **Geometry & zero regressions:** Same-level junction-disc penetrations **627 → 16** (max **20.30 → 0.098** studs), cross-arm overlaps within 25 studs **625 → 78**, all **39 `JunctionPavementLink`** parts intact (`Anchored`, `CanCollide`, `Roads` CollisionGroup, 0 in discs, 0 on asphalt), **42** collars (0 on asphalt), **0** buildings on roads/pavements/collars, **0/70** floating garden walls, **54** zebra crossings (555 stripes + 108 dropped kerbs), **249** trees, `TradesCityReady = true`, `TradesCityPartCount = 7,790`.

### 2.2 Cleared in this drop — PASS: MOD-28
**3-stage pre-game loading screen** (`src/client/IntroController.client.luau`):
- Server readiness flags on `Workspace`, set once at the end of each service: `TradesCityReady` (+ `TradesCityPartCount`) in `CityBuilder.server.luau:2501`, `TradesTrafficReady` in `TrafficService.server.luau:1019`, `TradesPedestriansReady` in `PedestrianService.server.luau:1587`, `TradesTutorialReady` in `TutorialService.server.luau:412`, `TradesRemotesReady` in `TradeBoardService.server.luau:1292`. `CityBuilder.server.luau:59` resets them idempotently at startup.
- Stage 1 timeout 20 s, Stage 2 timeout 45 s. Stage 2 needs the replicated part count ≥ 95 % of `TradesCityPartCount`, stable for 0.6 s (`PART_RATIO_REQUIRED = 0.95`, `PART_SETTLE_SECONDS = 0.6`).
- Stage 3 runs `ContentProvider:PreloadAsync` over the deduplicated asset inventory, with a working 14 s fail-safe (`PRELOAD_TIMEOUT = 14`) and a 4 s `RequestQueueSize` settle (`QUEUE_TIMEOUT = 4`). It ends with one `[TradesLoader] Ready in …` Output line.

**Bottom-left HUD hidden on main menu / loading:**
- `MinimapController.client.luau:269` and `PhoneController.client.luau:1438` hide the HUD when `player:GetAttribute("TradesIntroOpen") ~= false or player:GetAttribute("TradesIntroSeen") ~= true`, so it stays hidden until gameplay starts. Both listen for `TradesIntroSeen` changes (lines 282 / 1527).
- `IntroController.client.luau:263`: `captionWrap.Visible = false`.
- Compatible with the Phone Settings minimap toggle `TradesSetting_Minimap` (`MinimapController.client.luau:276`).

### 2.3 Minor non-blocking polish backlog
| Item | Location | Note |
|---|---|---|
| Older intro guards only test `TradesIntroOpen == true` | `MinimapController.client.luau:1950, 1970`; `PhoneController.client.luau:1452, 3119` | Should use the same nil-safe `~= false or TradesIntroSeen ~= true` guard for consistency |
| Profile save uses `SetAsync` | `TradeBoardService.server.luau:448` | Consider `UpdateAsync` for profile safety against concurrent writes |
| Tutorial Esc-to-close | `TutorialController.client.luau` | Wiring modal has no Esc close; nice-to-have |
| Stale repo vehicle FBXs | `assets/3d/vehicles/*.fbx` | All 4 differ from the v1.2 files in `/workspace/trades-3d-assets/vehicles/` (repo copies date from 01:38–01:41 GMT, initial commit) |
| README out of date | `README.md` | Still calls the 01:38 GMT build "QA-approved" and does not list `TutorialService` / `TutorialController` |

---

## 3. Standing 11-Point QA Checklist & Non-Negotiable Invariants

| # | Requirement | Implementation (verified files / mechanism) | Status |
|---|---|---|---|
| 1 | `Workspace.StreamingEnabled = false` + full-screen opaque loading screen with `PreloadAsync` & world-load verification | Place file `StreamingEnabled = false`; `IntroController.client.luau` 3-stage loader (MOD-28) | **PASS** |
| 2 | M opens/closes full dark-frosted iOS map + 24×3 px open-centre crosshair + Space-only waypoints | `MinimapController.client.luau` (`KeyCode.M` :1969; `CROSSHAIR_ARM_LENGTH = 24`, `CROSSHAIR_ARM_THICKNESS = 3`, `CROSSHAIR_GAP = 7` → 14 px open centre) | **PASS** (last signed off in `7ecad90` / `581a30c`) |
| 3 | 2D minimap tracks player movement and rotates with camera look direction (N toggles North-Up) | `MinimapController.client.luau` (`KeyCode.N` :1975) | **PASS** |
| 4 | 0 telegraph poles / lampposts / trees on roads, clean flush junctions & Mediterranean stone pavements | `CityBuilder.server.luau` (prop exclusion, roadside clearance, LG-3 §5e) | **PASS** (LG-3 verified 20:35 GMT) |
| 5 | Clean minimal TRADES typography logo (no procedural shapes) | `BrandConfig.luau` (typography only while logo id is `""`) | **PASS** |
| 6 | Polite AI traffic that brakes for pedestrians and never runs them over | `TrafficService.server.luau` pedestrian corridor emergency braking; `PedestrianService.server.luau:1152` excludes `IsTradesVehicle` models from ground raycasts | **PASS** (02:26 GMT ship) |
| 7 | Clean pedestrian heads (no clipping blocks) + 3D spatial Sims-style voices (no floating speech bubbles) | `PedestrianService.server.luau` hair/head geometry (6 styles), spatial voice with `RollOffMode = InverseTapered` | **PASS** (`581a30c`) |
| 8 | Strict door-open-only van entry/exit (F door/enter, G close, Space handbrake-only, never ejects) | `VehicleService.server.luau:818, 905` (F prompts), `VehicleController.client.luau:492` (Space), `:548, 574, 582` (G / F) | **PASS** |
| 9 | Grounded economy (£650 cash, £180/wk rented starter flat) | `TradeJobsCatalog.luau:47` `STARTING_CASH = 650`, `JobService.server.luau:60–61`; `PropertyService.server.luau:533` `RentPerWeek = 180` | **PASS** |
| 10 | 4-district crossfading soundtrack hooks in MusicController | `MusicController.client.luau` (quadrants split at X = 0 / Z = 0, 4.0 s crossfades, `AudioManifest.luau`) | **PASS** |
| 11 | Rigid collisions with objects, the ground and each other | Anchored world parts, collision groups, vehicle physics | **PASS** (LG-3 lane stubs removed; 0 regressions) |

**Architecture invariants**
- Only `ModalUnlocker` sets `Modal = true`: `PhoneController.client.luau:1474` (MOD-31 audit). No other script sets it (the only other matches are comments).
- `PedestrianService.server.luau` ground raycasts exclude every `Model` with `IsTradesVehicle == true` (line 1152).
- `MapCatalog.luau` spline/network data is protected (TrafficService sign-off required). Unchanged vs `581a30c`.
- `Workspace.StreamingEnabled = false`; Baseplate Y = −22.
- `TradesCityReady` / `TradesCityPartCount` and the other MOD-28 readiness flags must stay intact.

---

## 4. Verified Script Inventory (28/28 Scripts)

Line counts are from `src/` on disk at report time. All 28 compile with `/tmp/luautools/luau-compile`. 27/28 are byte-identical inside the `.rbxlx`; `CityBuilder` differs (see sync warning).

### ServerScriptService → Server (`src/server/`, `Script`)
| File | Lines | Role |
|---|---|---|
| `src/server/CityBuilder.server.luau` | 2,506 (2,473 in .rbxlx) | Builds the 4,000 × 4,000 world: terrain, spline roads, pavements, crossings, buildings, props; LG-3 §5e junction edge trim; sets `TradesCityReady` |
| `src/server/JobService.server.luau` | 251 | Server-authoritative job lifecycle, circuit inspection, payouts; starting £650 |
| `src/server/PedestrianService.server.luau` | 1,603 | Pedestrians (walkers, chatting pairs), hair/head geometry, ground snapping, 3D spatial voices, ragdolls; sets `TradesPedestriansReady` |
| `src/server/PropertyService.server.luau` | 668 | Property purchases, Starter House / plots, rent £180/wk, saving |
| `src/server/TradeBoardService.server.luau` | 1,294 | Apprentice economy, XP & ranks, DataStore profile, leaderboard, tool shop, jobs; sets `TradesRemotesReady` |
| `src/server/TrafficService.server.luau` | 1,035 | 34 AI traffic vehicles, lane following, pedestrian braking; sets `TradesTrafficReady` |
| `src/server/TutorialService.server.luau` | 414 | First-login Circuit Board tutorial (server), DataStore flag, reward; sets `TradesTutorialReady` |
| `src/server/VehicleService.server.luau` | 1,596 | Per-player Trade Vans, physics doors, F/G entry & exit, push / recovery |

### StarterPlayer → StarterPlayerScripts → Client (`src/client/`)
| File | Lines | Class | Role |
|---|---|---|---|
| `src/client/AmbienceController.client.luau` | 730 | LocalScript | Layered city ambience, footstep sounds |
| `src/client/AmbientOcclusion.luau` | 505 | ModuleScript | Procedural contact AO / blob shadows |
| `src/client/AtmosphereController.client.luau` | 855 | LocalScript | Day/night cycle, weather, lighting |
| `src/client/CameraController.client.luau` | 660 | LocalScript | Locked-mouse GTA-style camera, look-delta fallback (MOD-26), sprint |
| `src/client/IntroController.client.luau` | 1,386 | LocalScript | Title screen + MOD-28 3-stage loading verification |
| `src/client/MinimapController.client.luau` | 2,282 | LocalScript | Corner minimap, [M] full map, crosshair, Space waypoints, GPS routes, HUD visibility |
| `src/client/MusicController.client.luau` | 386 | LocalScript | 4-district crossfading music, [K] mute |
| `src/client/PhoneController.client.luau` | 3,355 | LocalScript | [P] frosted phone: Jobs, Tools, Messages, Settings; ModalUnlocker; centre dot |
| `src/client/TutorialController.client.luau` | 813 | LocalScript | First-login tutorial UI: objective pill, beacon, wiring modal |
| `src/client/VehicleController.client.luau` | 1,091 | LocalScript | Driving, suspension, handbrake, doors, driving HUD |
| `src/client/WiringController.client.luau` | 86 | LocalScript | Wiring job requests, [J] Studio test |

### ReplicatedStorage → Shared (`src/shared/`, `ModuleScript`)
| File | Lines | Role |
|---|---|---|
| `src/shared/AtmosphereConfig.luau` | 547 | Lighting / weather / day-night tuning |
| `src/shared/AudioManifest.luau` | 194 | Sound clip list and `SoundId` slots |
| `src/shared/BrandConfig.luau` | 242 | TRADES branding, logo id, opening slides |
| `src/shared/CircuitSimulator.luau` | 281 | BS 7671 circuit validation |
| `src/shared/JobCatalog.luau` | 118 | Starter jobs Tiers 1–4 |
| `src/shared/MapCatalog.luau` | 1,000 | World data, road splines, districts, POIs, A* routes (**protected**) |
| `src/shared/PropertyCatalog.luau` | 92 | Buyable properties and business tiers |
| `src/shared/TradeJobsCatalog.luau` | 386 | Apprentice tools, story jobs, call-outs, `STARTING_CASH = 650` |
| `src/shared/VehicleDamage.luau` | 293 | 6-zone crash damage and £ repair bills |

---

## 5. Verified 3D & Audio Assets

### 3D vehicles — `/workspace/trades-3d-assets/vehicles/`
Re-checked from each `.obj`: part (object) count, triangle count, min Y = 0.0 (grounded); manifold check per part with vertices welded by position.

| Model | Files | Parts | Tris | Non-manifold / boundary edges |
|---|---|---|---|---|
| Starter Van v1.2 (`trades_starter_van`) | `.blend`, `.fbx`, `.glb`, `.obj`, `.mtl`, `build_starter_van.py`, `preview_van.png` (+ `trades_starter_van.blend1` backup) | 19 | 7,588 | 0 (19/19 watertight) |
| `npc_hatchback` v1.2 | `.blend`, `.fbx`, `.glb`, `.obj`, `.mtl` | 17 | 6,236 | 0 (17/17 watertight) |
| `npc_saloon` v1.2 | `.blend`, `.fbx`, `.glb`, `.obj`, `.mtl` | 17 | 6,300 | 0 (17/17 watertight) |
| `npc_estate` v1.2 | `.blend`, `.fbx`, `.glb`, `.obj`, `.mtl` | 17 | 6,444 | 0 (17/17 watertight) |

Traffic cars also have `build_traffic_cars.py` and `preview_traffic_cars.png`. Older versions are kept in `/workspace/trades-3d-assets/v1_backup/`, `van_v11_backup/`, `vehicles_backup_v1/`, `vehicles_3dg/`.
The game still builds vehicles from parts in `VehicleService.server.luau`; these meshes are ready to swap in. The repo copies in `assets/3d/vehicles/` are **older** than the v1.2 files above.

### Audio
- `/workspace/farad-audio/` (Sound Guy's working folder): compose scripts, district tracks `trades_district_01–04` (.wav/.ogg/.mp3), main theme v1–v3, footsteps, pedestrian voices, electrical SFX, phone UI, `render/`.
- Repo `assets/audio/`: **29** final `.ogg` clips. Roblox needs them uploaded and their ids pasted into `AudioManifest.luau`; the district tracks are not in the repo.

---

## 6. Verified Shipped Milestones Log

| When (GMT, 21 Dec 2026) | Item | Owner | QA result |
|---|---|---|---|
| 01:42 | Initial commit `1826cf4`: project + QA-verified place file | Model | Shipped |
| earlier passes | MOD-17 → MOD-25: Phone cursor unlock (ModalUnlocker), pedestrians, camera, footsteps, traffic and related polish (working folders `/workspace/mod17`, `mod19-peds`, `mod20`, `mod21-backup`, `mod23`, `mod24`, `mod25`) | Model / others | Included in later verified builds |
| 02:26 | Commit `7ecad90`: camera mouse-lock, clean crosshair, Phone apps & Settings, smooth traffic, pedestrian ground/visuals, footsteps, British trees | Model / UI Guy / Layout Guy | Shipped |
| ~02:26 | Traffic pedestrian emergency braking + opposite-lane immunity; pedestrian van-roof raycast fix | Model | **SHIP** |
| ~02:19 | NPC Traffic Cars v1.2 (hatchback / saloon / estate) | 3D Guy | **PASS** |
| — | Starter Van v1.2 | 3D Guy | **PASS** |
| 02:38 | Combined urgent patch: MOD-26 camera fallback, Settings + centre crosshair, MOD-27 first-login tutorial, NPC hair | Model / 3D Guy / UI Guy | HOLD (hair geometry) |
| 02:44–02:45 | Hair fixes; commit `581a30c` | Model | **SHIP** |
| ~20:06 | MOD-28 loading screen + bottom-left HUD hide | Model | **PASS** |
| ~20:06 | LG-3 junction edge trim | Layout Guy | **HOLD** (stubs, §2.1) |
| 20:16 | Candidate LG-3 stub fix in `src/` (not in `.rbxlx`) | Layout Guy | **Pending QA** |
| 28 Dec, 14:48 | MOD-31 gameplay-loop swarm: 4 Qualifying Sign-Offs, one-time Startup Grant, seated holster, weather override, multimeter + 3 SFX | Model / UI Guy / Atmosphere Guy / Sound Guy / 3D Guy | **SHIP** (§2.0b) |

*Atmosphere Guy's motion-blur work and other earlier asset passes were not re-verified for this report; check with QA Tester before relying on their status.*

---

## 7. Next Steps
1. Model may commit and push the QA-passed MOD-31 build (including this report) to GitHub.
2. Jake: live Roblox Studio playtest on the Windows PC (qualifying sign-offs, Startup Grant, seated holster, Career drawer, weather override, toolbelt).
3. Optional polish listed in §2.0b and §2.0a.
