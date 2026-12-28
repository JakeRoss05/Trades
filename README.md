# Trades — UK Electrician & Tradesperson Simulator (Roblox)

**Trades** is an open-world, non-crime UK electrician and tradesperson simulator for Roblox.
You start as an apprentice at Dave's Engineering, take electrical repair jobs around a
4,000 × 4,000 stud city, earn cash and XP, level up through 7 UK Trade Ranks, drive your own
Trade Van, and eventually buy properties and launch your own engineering firm.

Wiring follows UK BS 7671 colour conventions: **Live = Brown**, **Neutral = Blue**,
**Earth/CPC = Green & Yellow**. All money, XP and progress are decided on the server.

---

## Quick start: open & play

### Option A — open the ready-to-play place file (easiest)
1. Open **Roblox Studio**.
2. Choose **File → Open from File…** and pick `Trades-Starter.rbxlx` from this repo.
3. Press **Play** (F5). This file is the QA-approved build (27 Dec 2026, 30/30 scripts)
   and already contains every script from `src/`.

### Option B — edit the code with Rojo
[Rojo](https://rojo.space) keeps the `.luau` files in `src/` in sync with Roblox Studio, so you
can edit code in a normal text editor and see it update live in Studio.

`default.project.json` maps the folders like this:

| Folder on disk   | Where it appears in Roblox Studio                         | What runs there |
|------------------|-----------------------------------------------------------|-----------------|
| `src/shared/`    | `ReplicatedStorage → Shared`                              | Modules both server and client can `require` |
| `src/server/`    | `ServerScriptService → Server`                            | Server `Script`s (game logic, world, economy) |
| `src/client/`    | `StarterPlayer → StarterPlayerScripts → Client`           | `LocalScript`s (UI, camera, controls, sound) |

File naming tells Roblox what each file is:
- `Name.server.luau` → a server **Script**
- `Name.client.luau` → a **LocalScript**
- `Name.luau` → a **ModuleScript**

To sync: run `rojo serve` in this folder, then click **Connect** in the Rojo plugin in Studio.

> If you change a script in `src/`, the `.rbxlx` file is **not** updated automatically.
> Rebuild/sync it with Rojo (`rojo build -o Trades-Starter.rbxlx`) or paste the change into Studio.

---

## Folder & script guide

```text
Trades/
├── Trades-Starter.rbxlx     # Ready-to-play Roblox Studio place file (QA-approved build)
├── default.project.json     # Rojo mapping of src/ into Studio services
├── README.md                # This file
├── .gitignore               # Keeps backups/temp files out of git
├── src/
│   ├── shared/              # ReplicatedStorage/Shared — data & helpers used by both sides
│   ├── server/              # ServerScriptService/Server — server-side game logic
│   └── client/              # StarterPlayerScripts/Client — UI, camera, controls, audio
└── assets/
    ├── 3d/vehicles/         # v1.2 exported 3D vehicle models (FBX/GLB/OBJ/Blend) + previews
    ├── 3d/tools/            # Hero props: trades_heavy_spanner + trades_uk_consumer_unit + trades_multimeter (FBX/GLB)
    └── audio/               # All 40 final .ogg clips (SFX + 4 district music tracks + 4 toolbelt/pegboard foley clips)
```

### `src/shared/` — shared data & helpers
| File | What it does |
|------|--------------|
| `MapCatalog.luau` | The world map data: terrain heights, road network, districts, POIs, and the A* GPS route finder. |
| `BrandConfig.luau` | TRADES branding (title screen, map header, van livery). Paste your logo asset ID here. |
| `AudioManifest.luau` | List of every sound clip and its Roblox `SoundId`. Paste uploaded `rbxassetid://` IDs here. |
| `AtmosphereConfig.luau` | Lighting, weather and day/night cycle tuning. |
| `TradeJobsCatalog.luau` | Apprentice tools, 2-slot toolbelt rules, 4 discipline taster jobs, Dave's story jobs, repeatable call-outs and business split-off paths. |
| `JobCatalog.luau` | Starter electrical/engineering jobs across Tiers 1–4. |
| `PropertyCatalog.luau` | Buyable properties and business tiers. |
| `CircuitSimulator.luau` | Checks wiring jobs: continuity, short circuits, polarity and overloads (BS 7671). |
| `VehicleDamage.luau` | 6-zone crash damage and £ repair bill calculator. |

### `src/server/` — server logic
| File | What it does |
|------|--------------|
| `CityBuilder.server.luau` | Builds the whole 3D world: terrain, hills, roads, pavements, crossings, buildings, props. |
| `TradeBoardService.server.luau` | Apprentice economy, XP & Trade Ranks, saving (DataStore), global leaderboard, Starter House tool pegboard & 2-slot toolbelt, handheld tools (1 / 2), 4 discipline tasters, tool shop, playable jobs, [R] unstuck. |
| `JobService.server.luau` | Job lifecycle, circuit inspection and payouts. |
| `PropertyService.server.luau` | Property purchases, the visitable Starter House and city property plots, saving. |
| `VehicleService.server.luau` | Per-player Trade Vans, physics doors, [E] Push Van, [R] recovery. |
| `TrafficService.server.luau` | AI traffic cars on the roads and their reactions/crashes. |
| `PedestrianService.server.luau` | Pedestrians walking pavements, chatting, and panicking near vans. |
| `TutorialService.server.luau` | First-login Starter House circuit board tutorial (one-time per account via DataStore, +£75 / +50 XP). |

### `src/client/` — player-side UI & controls
| File | What it does |
|------|--------------|
| `IntroController.client.luau` | Opening title screen + 3-stage asset & world readiness loader (PLAY unlocks once verified). |
| `CameraController.client.luau` | GTA-style camera, [V] views, [Left Shift] sprint, driving camera. |
| `VehicleController.client.luau` | Driving: suspension, steering, handbrake, doors, driving HUD. |
| `MinimapController.client.luau` | Corner minimap, [M] full map and GPS routes. |
| `PhoneController.client.luau` | [P] frosted-glass phone: Jobs, Tools shop, Messages, Recovery, and Settings (crosshair toggle). |
| `AtmosphereController.client.luau` | Day/night cycle, weather, lighting. |
| `AmbientOcclusion.luau` | Soft contact shadows at the base of buildings and under props. |
| `AmbienceController.client.luau` | City ambience and foot-synced footsteps. |
| `MusicController.client.luau` | District background music, [K] mute. |
| `WiringController.client.luau` | Wiring job requests and [J] Studio playtest of a Tier 1 job. |
| `TutorialController.client.luau` | Frosted iOS wiring modal for the first-login Starter House circuit board tutorial. |
| `PegboardController.client.luau` | Starter House Tool Pegboard UI: swap tools onto the 2-slot toolbelt and run the 4 discipline taster jobs. |
| `ToolbeltController.client.luau` | Frosted iOS 2-slot toolbelt HUD (bottom centre): press **1** / **2** or click a slot to hold that toolbelt tool in your right hand, press again to holster. Hidden on the main menu, while driving and while an overlay is open. |

Every script starts with a comment block explaining what it does, so open the file and read the top first.

### Recommended reading order for studying the codebase
1. **Data first (`src/shared/`)** — start with `TradeJobsCatalog.luau` and `BrandConfig.luau` to see how tools, jobs, and branding are defined as plain Luau tables.
2. **Server rules (`src/server/`)** — read `TutorialService.server.luau` (short, self-contained RemoteEvent + DataStore example), then `TradeBoardService.server.luau` for economy, saving, and pegboard state.
3. **Client UI (`src/client/`)** — read `PegboardController.client.luau` or `TutorialController.client.luau` to see how frosted UI panels talk to the server via `ReplicatedStorage/Remotes`.

---

## Controls

| Key | Action |
|-----|--------|
| **W A S D** / Arrow keys | Move on foot / drive the van |
| **Left Shift** | Sprint on foot |
| **Space** | Handbrake drift while driving |
| **Mouse** | Look around (cursor is locked to the centre) |
| **V** | Cycle camera views (close → medium → far → first person) |
| **E** | Interact with prompts: open doors, Push Van, Inspect & Repair panels, visit properties |
| **F** | Open the van door / get in / get out of the van |
| **G** | Close the van door (works from the seat or on foot next to a van) |
| **H** | Repair the van (while seated) |
| **R** | Recover / flip the van, or unstick your character |
| **1** / **2** | Equip / holster toolbelt slot 1 or 2 (hold the tool in your right hand) |
| **P** | Open / close the Phone |
| **M** | Open / close the full map |
| **N** | Toggle minimap Heading-up / North-up |
| **Space** (map open) | Set a GPS waypoint at the map crosshair |
| **K** | Mute / unmute music |
| **Esc** | Close the map or phone |

Studio-only testing shortcuts: **J** runs a Tier 1 wiring job test, **Shift+O** cycles weather presets, **Shift+L** pauses/resumes the day/night cycle.

---

## Custom audio (Sound Guy's clips)

Roblox can't play sound files straight from this repo. To hear the custom sounds:

1. `assets/audio/` holds all 40 final `.ogg` clips (footsteps, electrical SFX, UI clicks, toolbelt/pegboard foley,
   phone notification, job complete, pedestrian voices, indoor room tone, plus the 4 district
   music tracks `trades_district_01.ogg`–`trades_district_04.ogg`).
2. In Roblox Studio open **Asset Manager → Bulk Import** (or upload via the Creator Dashboard)
   and upload each `.ogg` file.
3. Copy each uploaded asset ID and paste it as `"rbxassetid://<id>"` into the matching
   `SoundId = ""` slot in `src/shared/AudioManifest.luau`. The `File` field next to each slot
   tells you which `.ogg` it belongs to.
4. Until an ID is pasted, that sound simply stays silent — Roblox's default footsteps keep
   playing until the footstep clips are added.

All 4 district music tracks (`trades_district_01.ogg`–`trades_district_04.ogg`) are included in `assets/audio/` and mapped in `src/shared/AudioManifest.luau`.

---

## 3D vehicle models

`assets/3d/vehicles/` contains the v1.2 watertight vehicle exports (`.fbx`, `.glb`, `.obj`, `.blend` + previews) ready to import into Studio
(**Asset Manager → Import** or the 3D Importer):
- `trades_starter_van.fbx` — the Starter Trade Van, with `preview_van.png` showing how it looks
- `npc_hatchback.fbx`, `npc_saloon.fbx`, `npc_estate.fbx` — traffic cars

The game currently builds its vehicles from parts in `VehicleService.server.luau`; these meshes
are ready for when you want to swap them in.
