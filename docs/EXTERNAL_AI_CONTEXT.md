# Trades — External AI Context Pack (master handoff)

> Paste this whole file into Astra GPT (ChatGPT Astra) or Claude before giving it a Trades task.
> Snapshot: Sun 27 Dec 2026, 22:58 GMT (Europe/London), checked against the live repo on disk.
> Other agents were editing the working tree during this snapshot (see §2). Re-check `git status -sb` before relying on §2.

## 1. Project identity
- **Project:** "Trades", a Roblox open-world, non-crime UK electrician & tradesperson simulator by **Jake Ross**.
- **GitHub:** https://github.com/JakeRoss05/Trades
- **Local repo:** `/workspace/roblox-electrician-sim/`
- **Branch:** `main`, level with `origin/main` (0 ahead / 0 behind).
- **Latest commit:** `3a8bb515ff9cd509657be5fe89733ccbbf99fb30` (`3a8bb51`), 26 Dec 2026 19:34 GMT: *Docs: update README script guide and study reading order for MOD-29*.
- **Last code commit:** `f2b3cc7`, 26 Dec 2026 19:26 GMT: *QA-verified MOD-29: v1.2 vehicles & district audio sync, Starter House tool pegboard, 2-slot toolbelt, and 4-discipline apprentice tasters*.
- History: `1826cf4` initial → `7ecad90` playtest pass → `581a30c` urgent patch + first-login tutorial → `336e6bd` MOD-28 loading screen + LG-3 junctions → `f2b3cc7` MOD-29 → `3a8bb51` docs.

## 2. Current build & QA status
**Committed baseline (QA-verified): MOD-29 SHIP / PASS.**
- `QA_REPORT.md` verdict: **SHIP — MOD-29 PASS** (pegboard, 2-slot toolbelt, 4 apprentice tasters). MOD-28 (3-stage loading screen + HUD hidden on main menu) and LG-3 (junction edge trim, 0 stubs) remain intact.
- Committed `Trades-Starter.rbxlx`: 938,791 bytes, 26 Dec 2026 19:20 GMT, **29/29** scripts byte-identical to `src/` and compiling. `Workspace.StreamingEnabled = false`.
- Protected-file hashes at MOD-29 (still current): `CityBuilder.server.luau` md5 `d11d6dd75e432399f376c001fc0cf5c6`; `MapCatalog.luau` md5 `fd5b3d1c51c5f63dc2f252a4584c29e0`.

**Uncommitted work in progress (not committed, not QA-signed-off):**
- **MOD-30 handheld tools:** `src/server/TradeBoardService.server.luau` (new `Remotes/ToolbeltHold`, in-memory `heldToolId`, loan tools no longer auto-fill a fresh belt), `src/client/PhoneController.client.luau` (job cards show "on belt" / "on pegboard"), new `src/client/ToolbeltController.client.luau` (frosted 2-slot toolbelt HUD, keys **1** / **2**), `README.md` (says 30/30 scripts, 27 Dec).
- **UK weather polish:** `src/shared/AtmosphereConfig.luau`, `src/client/AtmosphereController.client.luau`.
- Working `Trades-Starter.rbxlx`: 966,060 bytes, 27 Dec 22:56 GMT, 30 scripts embedded. At snapshot time `AtmosphereConfig` and `AtmosphereController` inside it did **not** match `src/` (sync still in progress).
- Untracked `docs/NEXT_MISSIONS_BRIEF.md` (proposed retention missions, not approved work).
- Rule for external models: treat MOD-30 and the weather polish as **in flight**. Do not build on, rewrite, or revert those files unless the task says so; ask Model for the current state first.

**Open / caveat items (from `QA_REPORT.md` and source):**
- Non-blocking backlog: profile save uses `SetAsync` (`TradeBoardService.server.luau`; `UpdateAsync` suggested); tutorial wiring modal has no Esc-to-close; taster steps are client-side only (server pays on `CompleteTaster`).
- `QA_REPORT.md` is partly stale below its verdict line: its snapshot table still cites `581a30c`, §4 says 28/28 scripts, §5 says repo vehicle files are older and lists 29 audio clips, and §7 lists LG-3 next steps. Later MOD-29 audit lines and the live tree supersede these (29 scripts committed, 22 vehicle files matched to v1.2, 33 `.ogg`). Trust `git log` + live files over those sections.
- Atmosphere Guy's earlier motion-blur work was never re-verified by QA.
- Vehicles are still built from parts in `VehicleService.server.luau`; the v1.2 meshes in `assets/3d/vehicles/` are not swapped in yet.
- Audio stays silent until uploaded `rbxassetid://` ids are pasted into `src/shared/AudioManifest.luau`.

## 3. Architecture map
**Rojo (`default.project.json`, project name `TradesElectricianSim`):**
| Disk | Roblox Studio |
|---|---|
| `src/shared/` | `ReplicatedStorage/Shared` (ModuleScripts) |
| `src/server/` | `ServerScriptService/Server` (Scripts) |
| `src/client/` | `StarterPlayer/StarterPlayerScripts/Client` (LocalScripts; `AmbientOcclusion.luau` is a ModuleScript) |

Naming: `*.server.luau` = Script, `*.client.luau` = LocalScript, `*.luau` = ModuleScript. Remotes live in `ReplicatedStorage/Remotes` (plus `ReplicatedStorage/TradeBoardRemotes/GetGlobalLeaderboard`).

**Server (`src/server/`)**
- `CityBuilder.server.luau`: builds the 4,000 × 4,000 world (terrain, spline roads, pavements, crossings, buildings, props, Starter House); sets `TradesCityReady` / `TradesCityPartCount`. **Protected.**
- `TradeBoardService.server.luau`: apprentice economy, XP & Trade Ranks, profile DataStore, global leaderboards, tool shop, playable jobs, pegboard & 2-slot toolbelt, tasters, [R] unstuck, MOD-30 handheld tools; sets `TradesRemotesReady`.
- `JobService.server.luau`: server-authoritative job lifecycle, circuit inspection (`CircuitSimulator`), payouts.
- `PropertyService.server.luau`: property purchases, Starter House / plots, rent £180/week, property DataStore.
- `TutorialService.server.luau`: first-login Starter House circuit board tutorial (+£75 / +50 XP once), backup DataStore; sets `TradesTutorialReady`.
- `VehicleService.server.luau`: per-player Trade Vans, physics doors, F/G enter/exit, push / recovery.
- `TrafficService.server.luau`: 34 AI traffic cars, UK left-hand lanes, pedestrian braking; sets `TradesTrafficReady`.
- `PedestrianService.server.luau`: pedestrians, chatting pairs, panic behaviour, ragdolls, spatial voices; sets `TradesPedestriansReady`.

**Client (`src/client/`)**
- `IntroController.client.luau`: title screen + MOD-28 3-stage loading verification.
- `CameraController.client.luau`: locked-mouse GTA-style camera, [V] views, sprint; frees cursor while `UIOverlayOpen`.
- `VehicleController.client.luau`: driving, suspension, handbrake, doors, frosted driving HUD.
- `MinimapController.client.luau`: corner minimap, [M] full map, crosshair, GPS routes.
- `PhoneController.client.luau`: [P] frosted phone (Jobs, Tools, Messages, Recovery, Settings), Mini-Repair Modal, `ModalUnlocker`.
- `PegboardController.client.luau`: Starter House pegboard UI, belt swaps, 4 taster jobs.
- `ToolbeltController.client.luau`: **MOD-30, uncommitted.** 2-slot toolbelt HUD, 1 / 2 hold or holster.
- `TutorialController.client.luau`: tutorial objective pill, beacon, frosted wiring modal.
- `WiringController.client.luau`: wiring job requests, [J] Studio Tier 1 test.
- `AtmosphereController.client.luau`: day/night cycle, weather, lighting (weather polish in progress).
- `AmbientOcclusion.luau`: procedural contact shadows (client module).
- `AmbienceController.client.luau`: city ambience, footsteps.
- `MusicController.client.luau`: 4-district crossfading music, [K] mute.

**Shared (`src/shared/`)**
- `MapCatalog.luau`: world data, road splines, 9 districts, 27 POIs, A* GPS routes. **Protected.**
- `TradeJobsCatalog.luau`: tools, pegboard/toolbelt rules (`TOOLBELT_SLOTS = 2`), tasters, story jobs, call-outs, branches, ranks, `STARTING_CASH = 650`.
- `JobCatalog.luau`: starter jobs Tiers 1–4. `PropertyCatalog.luau`: buyable properties, business tiers.
- `CircuitSimulator.luau`: BS 7671 circuit validation (continuity, shorts, polarity, overload, colour coding).
- `VehicleDamage.luau`: 6-zone crash damage and £ repair bills.
- `BrandConfig.luau`: TRADES branding and logo ids. `AudioManifest.luau`: sound list and `SoundId` slots. `AtmosphereConfig.luau`: lighting/weather tuning.

**Assets:** `assets/3d/vehicles/` (22 files: starter van + 3 NPC traffic cars as .blend/.fbx/.glb/.obj/.mtl + 2 previews). `assets/audio/` (33 final `.ogg`, incl. `trades_district_01`–`04`). Build artifact: `Trades-Starter.rbxlx`.

**Existing remotes (do not rename; reuse before adding):** `BuyTool`, `AcceptJob`, `CompleteJob`, `SelectBranch`, `SyncPlayerState`, `RecoverPlayer`, `PegboardState`, `PegboardAction`, `ToolbeltHold` (MOD-30), `TutorialStateChanged`, `TutorialCompleteRequest`, `PurchaseProperty`, `GetOwnedProperties`, `PropertyUpdated`, `VehicleAction`, `RecoverVan`, `GetAvailableJobs`, `RequestJob`, `SubmitWiring`, `JobUpdated`; `TradeBoardRemotes/GetGlobalLeaderboard`; server-only `ServerStorage/TradesTutorialAPI` (BindableFunction).

## 4. Protected files & hard boundaries
- `src/shared/MapCatalog.luau`: **never edit road splines / network data** without TrafficService sign-off. AI traffic and GPS routing depend on it.
- `src/server/CityBuilder.server.luau`: protected world builder (LG-3 junction trim, pegboard, tutorial board, Starter House geometry). Do not rewrite or restructure it; any change needs explicit scope and QA re-audit.
- Keep the MOD-28 readiness flags intact: `TradesCityReady`, `TradesCityPartCount`, `TradesTrafficReady`, `TradesPedestriansReady`, `TradesTutorialReady`, `TradesRemotesReady`.
- Keep `Workspace.StreamingEnabled = false`. Keep the nil-safe intro guards (`TradesIntroOpen ~= false or TradesIntroSeen ~= true`) that hide HUDs on the menu.
- `PedestrianService.server.luau` ground raycasts must keep excluding models with `IsTradesVehicle == true`.
- Never rename or remove existing DataStore names/keys or saved fields (would wipe player progress).
- Stay in scope: touch only the files the task names; do not rebuild unrelated systems.

## 5. Mandatory conventions
1. **Luau `--!strict`** as line 1 of every script/module (all 30 current files have it).
2. **Clean, human-readable comments**: a header block saying what the file does, and short comments explaining *why*. Match the existing style.
3. **UK BS 7671 wiring colours:** Live = **Brown**, Neutral = **Blue**, Earth/CPC = **Green & Yellow**. Code uses `WireColour = "Live" | "Neutral" | "Earth"` (`CircuitSimulator.luau`). Tutorial board (`TutorialService.server.luau`): `COL_BROWN (122,78,46)`, `COL_BLUE (38,92,176)`, `COL_EARTH_GREEN (46,150,78)`, `COL_EARTH_YELLOW (226,206,62)`, `COL_AMBER (232,168,64)` for SW. Tutorial UI (`TutorialController.client.luau`): L (140,90,52), N (52,110,200), E (52,160,86) + stripe (226,206,62), SW (232,168,64). Never use US colours (black/white/green).
4. **Frosted iOS UI:** dark frosted glass (e.g. `GLASS_BG = Color3.fromRGB(18, 22, 30)`, map `GLASS_COLOUR = Color3.fromRGB(16, 18, 24)`), restrained, matching Phone/map/tutorial. **Zero `GuiButton.Modal = true`** in any new UI. The single existing exception is the invisible `ModalUnlocker` in `PhoneController.client.luau`, which is Modal only while the Phone or Repair Modal is open; every other button is forced `Modal = false`. New overlays free the cursor via Player attribute `UIOverlayOpen = true` (restored on close), as Pegboard, Tutorial and Toolbelt controllers do.
5. **Server-authoritative** economy, XP, jobs, tools/inventory, properties and progression. Clients only request; the server validates (ownership, belt, proximity, rate limits) and pays. Starting cash £650, rent £180/week, 7 ranks (Apprentice → Principal Contractor).
6. **QA & build rules:** every change goes through **QA Tester** before it ships or is pushed; only **Model** merges and pushes, after a written SHIP/PASS. After editing `src/`, rebuild with `rojo build -o Trades-Starter.rbxlx` so the place file matches `src/` byte-for-byte. External models never commit or push.

## 6. DataStore keys & persistence schema
| Store | Type | Key | Value |
|---|---|---|---|
| `TradesPlayerData_v1` | DataStore (`TradeBoardService`) | `"u_" .. UserId` | profile table (below) |
| `TradesGlobalLevel_v1` | OrderedDataStore | `tostring(UserId)` | level |
| `TradesGlobalCash_v1` | OrderedDataStore | `tostring(UserId)` | cash |
| `TradesPlayerProperties_v1` | DataStore (`PropertyService`) | `"props_" .. UserId` | array of owned property ids |
| `TradesTutorial_v1` | DataStore (`TutorialService` backup) | `"u_" .. UserId` | `{ completedTutorial = true, completedAt = os.time() }` |

`TradesPlayerData_v1` saved fields: `cash`, `reputation`, `xp`, `totalXp`, `level`, `ownedTools`, `equippedTools`, `beltInitialized`, `completedTasters`, `completedJobs`, `jobsCompletedCount`, `branch`, `completedTutorial`.
- MOD-30 `heldToolId` is in memory only and is **never saved**.
- Saves are throttled (dirty flag, ≥15 s apart) and written with `SetAsync`; all DataStore calls are pcall-wrapped for Studio.
- `leaderstats`: `Cash`, `Level`, `Rank`, `Reputation`.

## 7. External AI output contract (for Astra GPT / Claude)
- Start from this pack, then state which files you assume and flag anything that conflicts with it.
- Use **exact repo paths** (`src/server/...`, `src/client/...`, `src/shared/...`). Do not invent files, remotes, attributes, DataStore keys or APIs; reuse the lists in §3 and §6, and name any genuinely new remote explicitly with its direction and payload.
- Every Luau file/snippet begins with `--!strict`, is typed, and carries clean comments.
- Prefer **minimal diffs** (unified diff or clearly marked before/after blocks with surrounding anchor lines). Give a full drop-in file only for a new module or when asked.
- Follow §4 and §5 exactly: protected files, BS 7671 colours, frosted UI, no new `Modal = true`, server authority.
- List acceptance criteria and which checks need a human Studio playtest.
- Do not claim QA approval. Output goes to **Model**, who integrates, builds (`rojo build -o Trades-Starter.rbxlx`) and submits to QA Tester.
- End with a short summary: files changed, new remotes/attributes/saved fields (if any), risks, and test steps.
