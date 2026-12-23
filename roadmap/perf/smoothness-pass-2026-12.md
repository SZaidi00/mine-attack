# Smoothness perf pass — before / after (2026-12-22)

Branch `perf/smoothness-pass`, cut from `origin/main` @ `7fdef0a`.

## How this was measured

- Machine: the dev Windows PC (NVIDIA RTX 4080 SUPER, D3D12, Forward+), windowed 1920×1080.
  **This is a high-end machine.** Treat the numbers as relative (before vs after); slower CPUs
  and GPUs, and Macs, will have higher absolute frame times. None of these numbers were
  measured on a Mac.
- Tool: `tools/capture/run_bench.sh` (new). Same seed (777), difficulty Normal, Arcane,
  `--fixed-fps 60 --disable-vsync`, 25 × 60 = 1500 frames per run after a 300-frame
  warm-up. "Before" = `main`'s game scripts with the same bench tooling; "after" = this branch.
- "stress" = 100 extra live units per team (the 200-unit cap) on the surface, half the
  player army selected so HP bars draw.
- Column meanings: **avg / p95 / max** = wall-clock frame time in ms (lower is better;
  16.7 ms = 60 fps, 33 ms = 30 fps). **>33 ms** = frames slower than 30 fps out of 1500
  (visible stutter). **GPU** = measured GPU render time in ms.
- No temperatures or power draw were recorded; only frame and script timings.
- Run-to-run noise is roughly ±15% on the stress runs (combat plays out differently from
  run to run), most of all on the forced-preset rows.

## Results

| Run | Before avg | After avg | Before p95 | After p95 | Before max | After max | >33 ms before → after | GPU before → after |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Idle match (surface) | 5.39 | **2.94** | 16.57 | **7.58** | 28.3 | 21.7 | 0 → 0 | 1.48 → 0.83 |
| Stress 200 units (auto = Fancy) | 65.02 | **17.53** | 78.62 | **24.25** | 102.1 | 35.6 | **1201 → 1** | 10.99 → 6.24 |
| Stress, Potato | 38.33 | **16.99** | 56.71 | **22.90** | 77.0 | 38.1 | 889 → 2 | 3.46 → 3.44 |
| Stress, Standard | 66.32 | **22.62** | 81.52 | **34.78** | 112.6 | 59.1 | 1201 → 75 | 6.08 → 6.17 |
| Stress, Fancy (forced) | 47.66 | **20.98** | 70.44 | **31.46** | 110.9 | 49.7 | 1055 → 33 | 11.90 → 7.38 |
| Underground | 6.18 | **2.72** | 12.07 | **5.29** | 57.0 | 32.9 | 2 → 0 | 1.65 → 0.65 |
| Tab toggles (surface ↔ underground ×4) | 5.35 | **3.01** | 11.16 | **7.40** | **137.6** | **30.4** | 2 → 0 | 1.44 → 0.79 |
| Stress at 2× speed | 59.29 | **16.36** | 81.12 | **25.05** | 102.4 | 39.3 | 1166 → 4 | 12.02 → 5.10 |
| Stress at 3× speed | 39.87 | **22.56** | 79.60 | **31.46** | 138.1 | 45.7 | 576 → 30 | 11.06 → 9.03 |
| Idle at 10× speed (surface) | 14.83 | **5.37** | 26.56 | **11.61** | 46.2 | 18.6 | 14 → 0 | 4.41 → 1.64 |
| Stress at 10× speed (surface) | 19.30 | 19.59 | 39.91 | **26.96** | 53.9 | 43.0 | 206 → 6 | 6.14 → 6.65 |
| Underground at 3× speed | 6.52 | **3.66** | 12.18 | **7.83** | 42.1 | 42.0 | 1 → 1 | 1.89 → 0.82 |

In fps terms, the 200-unit stress match went from **~15 fps to ~57 fps** on this machine,
and stutter frames (>33 ms) dropped from essentially every frame to 1 in 1500.

The 10× stress row has a similar *average* before and after. In the "before" run the armies
traded and died off faster (839 vs 1095 draw calls at the end, i.e. fewer units left), so
less work was being done per frame. The tail is the honest comparison there:
206 → 6 stutter frames, p95 39.9 → 27.0 ms.

## What was slow, and what changed

Biggest first (200-unit stress, per frame, before → after):

1. **Idle fighters scanned every unit, every frame, twice** (~36 ms → ~1 ms).
   `UnitVisionTargeting._find_auto_attack_target` ran an attack-range pass *and* a
   sight-range pass over `get_nodes_in_group("units")` (a fresh 200-element array per call)
   for every idle fighter on every frame. Now it makes one pass, which returns the same
   result. Cheap rejects (team, layer, distance) run before the fog lookup, and the units
   come from a shared roster snapshot (`Unit.roster()`, invalidated on spawn/death/tree exit).
   An empty scan is retried after 0.10–0.15 s of game time (staggered per unit). Retaliation
   on damage is unchanged. Wizards' Blink threat check got the same 0.1 s retry.
2. **`_apply_research_bonuses` per unit per frame** (~10 ms → ~1 ms).
   `ResearchManager.get_stat_bonus` walked the whole tech tree on every call, several calls
   per unit per frame. It is now memoized per team, keyed on a hash of the level table, so
   even direct test writes to `_levels` invalidate it.
3. **Unit proxy spawn cost** (~11 ms → ~3 ms per newly trained unit, a hitch on every spawn).
   The model loader read every mesh surface back from the renderer (`surface_get_arrays`)
   just to count triangles, rebuilt badge/lamp primitive meshes, and re-validated the shared
   animation clips per instance. All three are now cached per model path.
4. **Terrain chunk rebuilds** (~10 ms → ~4.5 ms each; idle p95 16.6 → 7.6 ms).
   Most of the time went to height-field noise for every quad corner. Corners are now
   memoized per height-field revision.
5. **Tab (surface ↔ underground) stall** (worst frame 137 ms → 30 ms, and only on the first
   underground visit). Every chunk was rebuilt in one frame on each switch. Each view now
   keeps its last built meshes, so the swap is instant and stale chunks refresh under the
   existing 2 ms/frame budget.
6. **High game speeds multiplied presentation work** (idle 10×: 14.8 → 5.4 ms).
   Terrain/fog refresh timers counted *game* time, so at 10× the "every 5 s" full-board
   backstop sweep fired every half real second. These cadences now run on real time
   (`Presentation3D.real_delta`). Sim behaviour is untouched.
7. **Fog of war recompute** (~3.7 ms → ~2.5 ms). Identical vision circles (crowded armies)
   are stamped once, and the stamping loop is tightened.
8. **Research panel restyled every card on every coin change**, including the enemy's,
   while closed (~9 ms spikes on miner deposits). It now refreshes when opened.
9. **Settings were re-read from disk on every getter call.** That happened per frame
   (camera edge pan, touch bar) and per mouse-move event (touch-mode check in
   PlayerController). `SettingsManager` now keeps `settings.cfg` in memory, writes through
   on set, and has `reload_from_disk()` for code that edits the file directly.
10. **Bug fix:** `UnitModel3D._attack_aim` (and two combat checks) used `is` on a freed
    target before `is_instance_valid`, which spammed script errors with backtraces every
    frame after a kill.

### Mac-specific changes (not measured on a Mac yet)

- **Auto quality on macOS is now Standard** (was Fancy). Macs pair an integrated GPU with a
  Retina panel, and Fancy's shadows + SSAO + MSAA 2× at native Retina resolution was the most
  likely cause of the Mac lag. Players can still pick Fancy in Settings.
- **Per-preset 3D pixel budget** (`ArtStyle3D.render_scale_for`): when the window has more
  pixels than the preset's budget (Potato 1440×810, Standard 1920×1200, Fancy 2560×1440),
  the 3D render scale drops and FSR upscales. On a 3024×1964 Retina window that means
  ~5.9 MP → 3.7 MP shaded per frame on Fancy. 1080p screens stay native (unchanged).
  It is re-applied when the window is resized or moved between displays. *Unverified
  assumption:* Godot reports the Retina backing size in pixels for the root window. If the
  Mac run shows `3D scale 1.00` at a Retina resolution, that assumption is wrong and the cap
  is not engaging.

## Re-running on a Mac (or anywhere)

```bash
GODOT=/Applications/Godot.app/Contents/MacOS/Godot tools/capture/run_bench.sh /tmp/mineattack-bench
# subset / shorter:
RUNS="idle stress underground tab_toggles stress_10x" BENCH_SEC=20 tools/capture/run_bench.sh /tmp/mb
```

To compare against `main` on the same Mac, stash this branch's `scripts/` (keep `tools/`)
and run it again: `git stash push -- scripts`, run, `git stash pop`.

## Mac and mobile prep (round 2, before the first Mac run)

The M4 MacBook Air's GPU is far smaller than the RTX 4080 SUPER these numbers come from, so
GPU time matters there in a way it does not on the dev PC. I split the 200-unit stress frame
(Standard, 1080p) by switching one feature off at a time. GPU ms is the average per frame:

| Off | Forward+ (desktop, Mac) | Compatibility (phones, web) |
|---|---:|---:|
| Nothing (baseline) | 5.6 | 6.9 |
| Bloom | 4.3 | 6.4 |
| Mountain backdrop | 3.7 | 5.6 |
| All units | 5.3 | 4.0 |
| Skeletal rigs (procedural models instead) | 5.7 | 4.8 |
| Unit shadow blobs + team pools | 5.4 | 6.4 |
| Render at half resolution | 3.9 | — |
| Potato preset | — | 2.4 |

What I tried that did **not** help (all within ±0.3 ms noise): a coarser mountain mesh,
per-vertex or unshaded mountain lighting, a linear bloom upscale, and a stricter mesh LOD
(cut triangles by 30% but not GPU time). The 400 units are ~1.5 draw calls each on Standard
(950 total), so batching shadow blobs would save ~150 draw calls and almost no GPU time.

Changes made for Mac and mobile:

- **Phones/tablets cap at 60 fps** (`SettingsManager.MOBILE_MAX_FPS`). 120 Hz phones would
  otherwise render twice the frames, run hot and throttle.
- **Desktop caps at 30 fps while the window is in the background** (another app focused),
  restored on focus. The match keeps simulating. On a fanless Air this stops full-power
  rendering nobody is watching. Bench runs opt out (`SettingsManager.background_frame_cap`).
- **Phones/tablets get a tighter 3D pixel budget** (`ArtStyle3D.MOBILE_PIXEL_BUDGET`:
  Standard 1600×900, Potato 1280×720), on top of the existing 0.75 mobile render scale.
- **Bench tooling:** `run_bench.sh` takes `GODOT_ARGS` (for example `--fullscreen` or
  `--rendering-method gl_compatibility`), and the summary now reports triangles.

On the 45" ultrawide (3440×1440, fullscreen, Fancy), the pixel budget rendered 3D at 0.86 scale:
17.0 ms average, p99 28 ms, no stutter frames, 5.7 ms GPU.

**Open question for the Mac run:** if the M4 is GPU-bound on Standard, the biggest single
levers are bloom (~25% of GPU on Forward+) and the backdrop (~35%). Turning either down is a
visible change, so it is left as a decision once the real numbers are in. Potato already turns
bloom off.

## Still on the table (not done here)

- **Unit sim:** ~8 ms per frame for 200 units after this pass, now spread across combat,
  pathing and per-unit `_process` overhead with no single hot spot left.
- **Stress at 3× is the heaviest case left** (p95 31 ms here): at higher speeds the sim
  simply does 3× the combat per frame.
