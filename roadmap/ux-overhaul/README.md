# Above-Ground UX Overhaul: Research Findings and Roadmap

Branch: `feat/ux-overhaul-research` (cut from `feat/3d-conversion`).
Scope: the **above-ground** layer only. Below-ground is a later workshop; notes for it are at the end.
Method: REA static inspection of They Are Billions (TAB) plus hands-on runtime capture of TAB and Frostpunk 1.
Frostpunk 2 was **not** captured yet. We study design patterns only. No assets or code are copied.

## 1. What the references do

### They Are Billions (base setup and map movement)
Evidence: `TheyAreBillions.exe` is unobfuscated .NET 4.6 on a custom engine; runtime capture of a Survival save at 3440x1440.

| Area | Observation |
|---|---|
| HUD layout | One bottom bar holds everything: minimap (left), day/hour clock + play/pause dial, selection panel (centre), resources (right). The map above stays almost uncovered. |
| Selection panel | Name, HP, description, then a fixed 5x3 command grid. Numbered group strip (1-8) at the left edge. |
| Resources | Per-resource bar + count + live income ("+673"). |
| Build flow | Build tab -> category -> building. Tooltip shows cost and what it provides, with green checks for what you can afford. |
| Placement mode | A grid overlays the whole map, hint line "Select a free area to build", panel swaps to name + instruction + Cancel. Esc cancels and returns to the category grid. |
| Camera | Smooth wheel zoom. Vignette darkens screen edges at max zoom-out. Layouts: `CameraWASD` or arrows, `CenterCamera`, optional mouse camera control. |
| Commands | Data-driven command system: Attack, Hold, Patrol, Stop, Chase, Repair, Upgrade, SetRallyPoint, PauseProduction, UndoBuilding. 8 selection groups. |
| Alerts | Minimap indicators (with a dedicated infected-swarm one) plus a notification system. |

### Frostpunk 1 (storm look, HUD, zoom)
Evidence: runtime capture of an Endless save during a -80C storm.

| Area | Observation |
|---|---|
| Storm | Whole-screen colour shift to cyan-white, strong single wind direction (streaks sweep the ice), snow plumes raking the settlement, frost/whiteout at screen edges. Warm lights are the only warm colour in frame. |
| Focal number | A huge temperature dial sits top-centre. It is the loudest element on screen. |
| HUD | Sparse, at the edges: resources top, day timeline and speed under the thermometer, four round buttons bottom (Technology, Construction, Laws, Overview) with two mood bars between them, objective bottom-left. |
| Notifications | Short banners, not modal popups. |
| Zoom | Wheel zoom flows from the city into a world map with no loading screen. Map sites open a side panel. |

## 2. Where mine-attack stands (on `feat/3d-conversion`)

Already good, so do not redo:
- WASD pan, wheel zoom (x1.1 steps, 0.65-2.0), edge pan with a 24 px margin in `main_3d.gd`, minimap, control groups, attack-move, formations, threat-alert arrows, radial build menu, build ghost + range discs, per-mood lighting with storm/volcano moods and gust-modulated fog (`lighting_3d.gd`), storm snow and volcano ember/ash particles (`effects_3d.gd`).

Gaps compared with the references:
- Zoom already dollies toward the cursor (`_zoom_toward` in `main_3d.gd`), but each wheel tick applied instantly and there was no vignette at far zoom. *(Correction: an earlier draft of this report said zoom-to-cursor was missing; it was not.)*
- Edge pan already existed, but with a fixed 24 px margin, full speed immediately, and its bounds read from the physical window size rather than the viewport.
- Build menu is a radial fan from one button; TAB's category -> grid -> tooltip flow shows cost and outcome before commit.
- Placement mode does not appear to dim or grid the whole world, and has no persistent hint line or Cancel affordance (to verify).
- Storm and volcano change colour and particles, but not the whole-screen read: no directional wind streaks across the ground, no edge frost/ash vignette, no focal readout.
- HUD is two bottom rows (train + command) with many buttons; no single "selection panel" that adapts to what is selected.
- Mouse + keyboard only.

## 3. Recommendations (ranked by value over effort)

### A. Camera and map movement (high value, low risk)
1. **Smooth zoom with zoom-to-cursor**: tween the zoom factor, keep the world point under the cursor fixed. Add an ultrawide-aware margin for edge pan and a speed ramp.
2. **Edge vignette tied to zoom** (TAB) so far zoom reads as "map view".
3. **Camera bookmarks / Space-to-base**: a `CenterCamera` key that jumps to the base, plus F-key bookmarks for 2-3 spots.
4. **Alert click-to-jump**: clicking a threat arrow or a minimap alert pings and moves the camera there.

### B. Base setup flow (high value, medium effort)
1. **Build panel in the HUD**: Build -> category -> grid of cards. Each card tooltip: cost (green check if affordable), what it does, and a "provides" line. Keep the radial menu as an optional fast path.
2. **Placement mode polish**: tint or dim the ground, show an on-screen hint line ("Click to place, Shift to keep placing, Esc to cancel"), green/red ghost with the reason when invalid, and range discs for everything in range.
3. **Selection panel**: one context-sensitive bar (name, HP, command grid) so the HUD shows only what applies.
4. **Resource strip**: show a live income delta next to coin and population.

### C. Storm and eruption presentation (the Frostpunk goal)
1. **Directional wind layer**: long streak particles and ground-scrolling streak texture along one wind vector; plume sprites raking across structures.
2. **Screen-space edge effect**: shader/overlay that whitens (storm) or blackens/reddens (volcano) the edges, scaled by storm intensity. Honour reduced-motion and reduced-flash.
3. **One focal readout**: a large intensity dial or temperature number at top-centre while an event is active; fade it out afterwards.
4. **Volcano mirror of the storm**: ash-dark sky, orange horizon glow, falling ash streaks along a wind vector, an ember-lit plume over structures, meteor telegraphs. Same layers, different palette.
5. **Sparse HUD during events**: shrink or hide non-essential panels so the weather fills the frame.

### D. Phone-readiness (plan now, build later)
- Input abstraction: route camera pan/zoom and select/command through actions that a touch layer can drive (drag to pan, pinch to zoom, tap to select, long-press for context order).
- Minimum touch-target size 48 dp in the HUD tokens; avoid hover-only tooltips (use tap-to-inspect).
- Mobile performance: the existing Potato/Standard presets already gate effects; storm/volcano layers need the same gating.

## 4. Proposed staged plan

| Stage | Contents | Risk |
|---|---|---|
| 1 | A1-A4: camera feel (**implemented**: smooth zoom, ramped ultrawide edge pan, zoom vignette, Home = base, End = last alert; click-to-jump on the arrows not done) | Low; no sim changes |
| 2 | B2: placement mode polish | Low-medium; `player_build_placement.gd` + ghost |
| 3 | C1-C3: storm presentation (**implemented**: edge frost/whiteout + wind-streak overlay, focal countdown readout; the 3D wind-driven snow particles already existed; screenshot: `stage3-storm.png`) | Medium; new shader/overlay, perf gating |
| 4 | C4-C5: volcano mirror (**implemented**: same overlay + readout in an ash palette: soot vignette, orange glow from the bottom edge, falling ash streaks, ERUPTION INCOMING / ERUPTION countdown; screenshot: `stage4-volcano.png`. Sparse-HUD-during-events (C5) not done) | Medium; reuses stage-3 plumbing |
| 5 | B1, B3, B4: build panel, selection panel, income readout | Higher; HUD restructure |
| 6 | D: touch input groundwork | Higher; cross-cutting |

Each stage should land as its own PR, keep the GUT suite green, and add a capture-harness screenshot (`tools/capture/`) for before/after.

## 5. Notes for the later below-ground workshop
- TAB-style alerts and Frostpunk-style whole-screen weather do not carry underground; lava and cave-ins need their own telegraph language (edge glow, shake, sound).
- Frostpunk's seamless zoom into a world map suggests a possible "mine overview" zoom level instead of the Tab bookmark jump.
- The layer indicator and minimap need a depth cue.

### Implemented (2026-12)
- **Relief:** undug rock stands above the tunnels with sloped, lit walls. Tunnels the player has never seen still look like solid rock.
- **Depth:** each layer has its own rock color. A ruler on the left names the layers, says what unlocks them, and draws the current mining limit.
- **Light:** crews carry headlamps, the shaft has a lamp, and unexplored rock is a clean dark void with no pale halo.
- **Camera:** closer 68 degree view; each layer remembers its own zoom.
- **Mine entrance:** timber portal with rails, an ore cart and a lamp. Ladders no longer lie across the snow.
- Screenshots: `stage7-underground.png`, `stage7-mine-entrance.png`, `stage7-mountains.png`.
- Not done: lava and cave-in telegraph language, mine overview zoom, minimap depth cue.

### Surface forest and performance (2026-12)
- **Forest:** groves at the foot of the mountains, and a dressed snowfield (pines, shrubs, logs, boulders, drifts) in front of the board. Denser pines and small companion props on the board itself. Screenshot: `stage8-forest.png`.
- **Underground stutter:** worst frame about 65 ms before, about 17 ms after, with 20 miners at 1080p on a desktop GPU.
- Not done: switching back to the surface with Tab still costs one frame of about 50 ms. The web build has not been measured.

## 6. Open items
- Capture Frostpunk 2 (district map, city view, storm) to fill in the storm and city-UI comparison.
- Verify the "to verify" gaps above by running the 3D build and capturing screenshots.
- Caveat on method: TAB ghost preview and edge-scroll behaviour were not captured at runtime; Frostpunk 1 was captured during one storm only.
