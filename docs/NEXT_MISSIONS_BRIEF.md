# TRADES — Next Missions & Co-Op Design Brief

**Status:** Ready for Jake's morning greenlight  
**Scope:** 4 flagship progression missions bridging Starter House tasters (`taster_*`) → founding your own firm, plus 3 non-crime UK multiplayer hooks.  
**Design guardrails:** Clean, restrained UK feel (BS 7671, frosted iOS UI, 2-slot toolbelt, zero grief/crime). Every mechanic maps onto existing `TradeJobsCatalog`, `MapCatalog`, `CircuitSimulator`, and `AtmosphereController` hooks.

---

## 1. Flagship Progression Missions ("Qualifying Sign-Offs")

**Bridge rule:** Finish a discipline's Starter House bench taster → unlock its **Qualifying Sign-Off** on TradeBoard. Completing **any 1** Qualifying Sign-Off triggers Dave's split-off call, unlocks **Register Your Firm** (custom firm name + van livery) and a **£1,500 Startup Grant** toward the £18,000 Lock-Up Garage. Completing **all 4** awards **Multi-Trade Contractor** (+10% payout across all branches).

### 1) Electrical — *High Street Consumer Unit Upgrade & EICR*
- **District / Site:** `HighStreet` — *Kemp's Coffee Roasters*
- **Why it's fun:** Elevates `taster_electrical` into a real live-venue job where a tripping espresso circuit is costing the shop morning trade.
- **2-Slot Loadout:** `voltage_tester` + `digital_multimeter` (swappable via Starter House pegboard / van boot)
- **Playable Steps:**
  1. Isolate main switch at the rear storeroom board and prove dead (GS38 check).
  2. Wire the replacement split-load RCBO circuit in `CircuitSimulator` (Brown Live, Blue Neutral, Green/Yellow CPC).
  3. Trace and clear an earth-leakage fault on the espresso ring final using the multimeter.
  4. Re-energise, run final polarity/RCD trip test, and issue the digital EICR on the frosted Phone.
- **Reward:** £650 · +60 Rep · +140 XP · Unlocks **Electrical Firm** branch.

### 2) Civil — *Eastbrook Storm Culvert Re-Lay & Kerb Sign-Off*
- **District / Site:** `Eastbrook` — *Trades Creek Footway & Culvert*
- **Why it's fun:** Takes `taster_civil`'s 1:80 fall check out onto a live UK street with traffic management and a crisp Council Inspector sign-off.
- **2-Slot Loadout:** `site_level` + `insulated_screwdrivers` *(or new Tier-1 Civil tool: Chapter 8 Barrier Kit)*
- **Playable Steps:**
  1. Unload and place 3 Chapter 8 cones/barriers along the kerb lane (`[E]` snap points) to divert `TrafficService` safely.
  2. Measure the subsided 15 m storm-drain run with `site_level` to pinpoint the back-fall section.
  3. Re-bed the displaced pipe cradle and adjust gradient until the frosted level gauge locks on **1:80**.
  4. Call the Council Clerk of Works via Phone for live sign-off and clear barriers.
- **Reward:** £620 · +60 Rep · +140 XP · Unlocks **Civil Firm** branch.

### 3) Mechanical & HVAC — *Docklands Cold-Store Chiller Recovery*
- **District / Site:** `Docklands` — *Harbourside Fish & Cold Store*
- **Why it's fun:** Turns `taster_mechanical_hvac`'s bench gauges into a tense, tactile commercial breakdown with a soft stock-temperature bonus (no harsh fail state).
- **2-Slot Loadout:** `manifold_gauge` + `voltage_tester`
- **Playable Steps:**
  1. Prove the 3-phase roof condenser isolator dead and inspect the frosted evaporator coil.
  2. Connect `manifold_gauge` to high/low service ports and read live suction vs. discharge pressure.
  3. Diagnose the fault (blocked expansion valve vs. low refrigerant) from the frosted spec sheet and clear/recharge to target bar.
  4. Restart plant and verify bay temp pulls down to **+2 °C** (bonus +£150 if completed before bay hits +8 °C).
- **Reward:** £680 (+£150 temp bonus) · +65 Rep · +150 XP · Unlocks **Mechanical & HVAC Firm** branch.

### 4) Plumbing & Utilities — *Westbury Mains Pressure & Unvented Cylinder*
- **District / Site:** `Suburbs` — *14 Westbury Terrace*
- **Why it's fun:** Bridges `taster_plumbing_utilities`'s bench stopcock into a multi-room domestic call-out (street pit → airing cupboard → radiator bleed).
- **2-Slot Loadout:** `pipe_wrench` + `site_level` *(or new Tier-1 Plumbing tool: Pressure Test Gauge)*
- **Playable Steps:**
  1. Locate and shut off the external pavement boundary stopcock (`[E]` street pit).
  2. Drain down the airing cupboard unvented cylinder and swap the weeping pressure-relief valve using `pipe_wrench`.
  3. Re-pressurise the mains and hold a clean **3.0 bar** 10-second static pressure test (zero needle drop).
  4. Bleed the upstairs radiator and hand the homeowner their G3 sign-off receipt.
- **Reward:** £640 · +60 Rep · +140 XP · Unlocks **Plumbing & Utilities Firm** branch.

---

## 2. Three High-Retention Multiplayer / Co-Op Hooks

### Hook 1 — Multi-Trade Site Tenders & Subcontract Pings
- **Loop:** Every 20 minutes, a **Commercial Fit-Out Tender** spawns in `Downtown` or `Industrial` (2–4 players) with 4 parallel/staged trade lanes: Civil ducting → Plumbing mains → Electrical 3-phase DB → HVAC commissioning.
- **Subcontract Ping:** A solo firm owner can tap **Subcontract** on their Phone to ping online players from another discipline; accepting splits the bonus (+35% co-op multiplier) and awards mutual **Trusted Subbie** rep.
- **Why it retains:** Gives players a genuine reason to specialise, hire friends, and play together without turning the game into chaos.

### Hook 2 — "Amber Met Warning" Server-Wide Storm Call-Outs
- **Loop:** Hooks straight into `AtmosphereController`. Twice an hour (or on heavy rain/gale cycles), a **Council Emergency Call-Out** triggers 6–10 live faults across the city (tripped feeder pillars, flooded culverts, failed care-home boilers, burst mains).
- **Shared goal:** Every completed incident pushes a server-wide **City Uptime %** bar on the Phone. Reaching 100% before the storm clears pays everyone who contributed a **Council Emergency Retainer (£500+)** and rolls for a clean cosmetic unlock (Hi-Vis Storm Parka / amber van lightbar).
- **Why it retains:** High-energy, non-violent public events that make the 4,000 × 4,000 city feel alive and heroic.

### Hook 3 — Morning Wholesaler Rush & Five-Star Trade Ratings
- **Loop:** At the existing `Wholesaler` and `Repair` POIs, when 3+ Trade Vans park in the yard during the morning window (07:00–09:00 in-game), everyone in the yard unlocks a **15% Bulk Trade Discount** for 15 minutes and can inspect each other's custom van liveries and firm plates.
- **Clean competition:** Weekly **Five-Star Firm Board** ranks firms on *craft*, not grind: first-time test pass rate, zero van-damage deliveries (`VehicleDamage`), and on-time sign-offs.
- **Why it retains:** Organic social gathering spot (classic UK trade-counter vibe) + prestige loop that fits Trades' restrained, premium tone.

---

## 3. Recommended Build Order (if greenlit)
1. **Phase 1 (Quick win):** Add the 4 Qualifying Sign-Offs to `TradeJobsCatalog.luau` + Startup Grant trigger in `TradeBoardService.server.luau` (reuses existing step UI, `CircuitSimulator`, and GPS routing).
2. **Phase 2 (Retention spike):** Wire **Amber Met Warning** server events into `AtmosphereController` + `TradeBoardService` (highest multiplayer impact per line of code).
3. **Phase 3 (Social endgame):** Multi-Trade Tenders + Subcontract Pings + Wholesaler Morning Rush.
