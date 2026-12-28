# Trades — Patch Notes & Build Reports

All build reports and patch notes are recorded here and in every commit message going forward.

---

## MOD-31 — Gameplay-Loop Swarm Build (28 Dec 2026 — QA Verdict: SHIP)

- **Place file:** `Trades-Starter.rbxlx` (`994,785` bytes, md5 `336efd9b5a6b6e6393945b29b4219928`, valid XML, `StreamingEnabled = false`, Baseplate `Y = -22`, 30/30 scripts synced & compiling with 0 errors). Protected files (`MapCatalog.luau`, `CityBuilder.server.luau`) untouched.
- **4 Qualifying Sign-Off Missions & Startup Grant (Model + Layout Guy):**
  - Added `qual_electrical` (`(-64.8, 0, 151.7)` HighStreet), `qual_civil` (`(1540.0, 0, 51.5)` Eastbrook), `qual_hvac` (`(853.5, 0, 435.5)` Docklands), and `qual_plumbing` (`(-461.8, 0, -334.2)` Suburbs) to `TradeJobsCatalog.Jobs` (`isQualifying = true`, `unlockAfter = "patel_breaker"`, 3 steps, 2 tools each, £330–£380 & 140–160 XP).
  - Persisted `completedQualifying`, `startupGrantClaimed`, and `beltMigrated` in `TradesPlayerData_v1`; `pushState` sends `completedQualifying`, `qualifyingCount` (0..4), and `startupGrantClaimed`.
  - One-time `+£1,500` / `+250 XP` Startup Grant awarded automatically on completing all 4 qualifying jobs (or on `SelectBranch` if unclaimed).
- **Toolbelt & Pegboard Polish (Model):**
  - Auto-holsters held tool on `Humanoid.Seated` (server + client respawn re-hook).
  - Guarded MOD-29 legacy default-loan belt clear with one-time `beltMigrated` flag.
  - Wired nil-safe `AudioManifest.Toolbelt` SFX hooks into `ToolbeltController` (`Equip`/`Holster`) and `PegboardController` (`PegboardSwap`).
- **Phone & Tutorial UX (UI Guy):**
  - Added `QualifyingSignOff` progress + `+£1,500 Startup Grant` badge to the Phone Career/Firm drawer; bumped final two 10px labels (`:916, :1170`) to 12px; moved Tutorial pill/toast to `y = 124` (clears `PhoneToast`). `Modal = true` verified ONLY on `PhoneController:1474`.
- **Met Warning Weather Hook (Atmosphere Guy):**
  - Added nil-safe `Workspace:GetAttribute("TradesWeatherOverride")` in `AtmosphereConfig.luau` + `AtmosphereController.client.luau` for server-driven storm call-outs (5s cosine crossfade & clean restore).
- **Assets & Docs (Sound Guy, 3D Guy, Idea Guy):**
  - Added 3 gameplay-loop `.ogg` clips (`trades_job_accept.ogg`, `trades_step_pass.ogg`, `trades_firm_founded.ogg`) to `assets/audio/` (40 total) + `AudioManifest` keys (`UI.JobAccept`, `UI.FirmFounded`, `Electrical.StepPass`).
  - Added watertight `trades_multimeter.{fbx,glb}` (6 sub-meshes, 1,324 tris, 0 non-manifold edges) to `assets/3d/tools/`.
  - Added `docs/ECONOMY_BALANCE.md`; updated `README.md` and `QA_REPORT.md` (**SHIP**; live Roblox Studio playtest pending Jake's Windows PC).

---

## MOD-30 — Unified Overnight Build (`2f17ef8`, 27 Dec 2026 — QA Verdict: SHIP)

- **Place file:** `Trades-Starter.rbxlx` (`977,466` bytes, md5 `ed9bc851a7de23486a510adf71a9b67b`, valid XML, `StreamingEnabled = false`, Baseplate `Y = -22`, 30/30 scripts synced & compiling with 0 errors).
- **Handheld Toolbelt HUD & Physical Tools (Model):**
  - Added `src/client/ToolbeltController.client.luau` (353 lines): frosted iOS 2-slot dock (`1` / `2` keys + click, `Modal = false`), hidden on main menu (`TradesIntroOpen == false and TradesIntroSeen == true`), while seated/driving, and during `UIOverlayOpen`.
  - Added `ToolbeltHold` remote and `buildHandheldToolModel` in `src/server/TradeBoardService.server.luau` (8 handheld tool models welded via `Motor6D` to `RightHand`/`Right Arm`, `CanCollide = false`, `Massless = true`, auto-holsters on unequip/swap/respawn).
  - Moved `TradesRemotesReady` to fire after `PegboardState`, `PegboardAction`, and `ToolbeltHold` are created.
- **Phone-to-Mission First-Login Loop Fix (Model):**
  - Loan tools no longer auto-fill the 2-slot toolbelt on fresh accounts (fixes Mrs. Patel's first Phone job being blocked when newly bought tools overflowed to the pegboard); bought tools displace loan tools onto the pegboard.
- **Phone & Modal UX (UI Guy — 8 fixes):**
  - **P0:** Fixed 5-arg `placeLabel` crash in `PhoneController.client.luau` (`:2586, :2727, :2870`) that left Jobs, Messages, and Tools blank.
  - **P1:** Raised Pegboard `DisplayOrder` (`20 → 45`) + hid `Phone [P]` when `PegboardOpen == true`; moved Tutorial pill/toast to `y = 58`; wrapped job tool chips (`· belt` / `· board`, `156px` cards).
  - **P2:** Wrapped/clamped Tutorial status text, widened Tutorial terminal buttons (`176 → 216px`) with `TextTruncate.AtEnd`, bumped 9–10px Phone labels to `12px`, hid crosshair dot on `PegboardOpen` / `TutorialWiringOpen`.
- **Job-Site Layout & Plinth Grounding (Layout Guy):**
  - Updated all 5 job coordinates in `src/shared/TradeJobsCatalog.luau` to flush, road-accessible building walls (`patel_breaker`, `oak_bakery_socket`, `harbour_strip_light`, `westbury_earth`, `northgate_heater`).
  - Lowered `buildJobPanels` plinth centre (`groundY + 1.6 → groundY + 1.0`) so plinths embed `0.4` studs below terrain instead of floating.
- **UK Weather & Lighting (Atmosphere Guy):**
  - Tuned overcast/drizzle/rain readability, damp non-mirror wet asphalt (`0.15` reflectance), `17.6` golden hour, smooth distance-faded warm sodium streetlamps (`ShadowBudget = 2` for RTX 2060), and cosine weather crossfades in `AtmosphereConfig.luau` + `AtmosphereController.client.luau`.
- **Assets & Docs (Sound Guy, 3D Guy, Idea Guy, Context Guy):**
  - Added 4 toolbelt/pegboard `.ogg` clips to `assets/audio/` (37 total) + `AudioManifest.Toolbelt`.
  - Added watertight `trades_heavy_spanner` (2,000 tris) & `trades_uk_consumer_unit` (3,020 tris) `.fbx`/`.glb` + `preview_hero_props.png` to `assets/3d/tools/`.
  - Added `docs/NEXT_MISSIONS_BRIEF.md` and `docs/EXTERNAL_AI_CONTEXT.md`; updated `README.md` and `QA_REPORT.md`.
- **QA Note:** Live Roblox Studio playtest remains pending on Jake's Windows PC (shared computer runs Linux).

---

## MOD-29 — Starter House Pegboard, 2-Slot Toolbelt & Tasters (`f2b3cc7` / `3a8bb51`, 26 Dec 2026 — QA Verdict: SHIP)

- Added Starter House Tool Pegboard (`PegboardController.client.luau`, `TradeBoardService.server.luau`), 2-slot toolbelt, 4 free apprentice loan tools, and 4 one-off discipline taster jobs (Electrical, Civil, Mechanical & HVAC, Plumbing & Utilities; +£40 / +25 XP once per account via DataStore).
- Synced 22 v1.2 watertight vehicle files to `assets/3d/vehicles/` and 4 district music tracks (`trades_district_01–04.ogg`) to `assets/audio/`.
- Tightened nil-safe intro checks on `MinimapController` and `PhoneController`; updated `README.md` with full script guide and study reading order.

---

## MOD-28 — Rigorous Loading Screen, Main-Menu HUD Hide & Junction Trim (`336e6bd`, 21 Dec 2026 — QA Verdict: SHIP)

- Added 5 `Workspace` readiness flags and 3-stage verified preloader in `IntroController.client.luau` (locks PLAY until verified).
- Hidden all bottom-left HUD/location elements on main menu.
- Layout Guy (`LG-3`): added Section `5e` junction edge trim in `CityBuilder.server.luau` (`628 → 0` disc pokes, 39 `JunctionPavementLink` connectors, 13× faster build).
