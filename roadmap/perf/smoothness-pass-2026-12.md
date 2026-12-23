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

## Mac results (M4 MacBook Air)

Measured 2026-12-22, 21:51–23:30 local time.

- **Machine:** 15" MacBook Air (Mac16,13), Apple M4, 16 GB, fanless. On AC power, battery
  100%, Low Power Mode off (`pmset`: `lowpowermode 0`), other heavy apps closed.
- **OS / engine:** macOS 27.3.1 (26C91). Godot 4.7.1.stable.official.a13da4feb.
  Forward+ ran on `Metal 4.0 - Forward+ - Apple M4 (Apple9)`. Set D ran on
  `OpenGL API 4.1 Metal - 91.7 - Compatibility`.
- **Display:** built-in Liquid Retina panel (2880×1864 native), set as the main display.
  Windowed runs used the bench default `--resolution 1920x1080`, and Godot reported a
  1920×1080 viewport. Fullscreen runs reported **3420×2146** (the 1710×1073-point display
  mode at 2× backing). The external ultrawide was not available, so **Set C was not run**.
- **Tool:** `tools/capture/run_bench.sh` from this branch, the same matrix, seed and
  settings as the Windows runs. "Before" is `7fdef0a` in a throwaway worktree with this
  branch's `tools/capture/` copied in. One shim was added there: `7fdef0a` has no
  `SettingsManager.background_frame_cap`, so the driver sets it only if the property
  exists. No game scripts were changed in the worktree.
- **Run-to-run noise:** each row is one run. Combat plays out differently from run to run,
  as on Windows.

### Measurement caveats specific to this Mac

1. **GPU time is not reported on Metal.** `viewport_get_measured_render_time_gpu` returned
   0.00 on every Forward+ (Metal) and Compatibility run, so the GPU column is empty below.
   A Vulkan (MoltenVK, `--rendering-driver vulkan`) subset did report GPU time. It read
   13.4–13.8 ms for idle, 200-unit Standard and 200-unit Fancy alike (Potato: 7.70), so
   those timestamps include the wait for the display interval. They are not usable as
   render cost (table below, for the record).
2. **Windowed Forward+ runs were capped at 60 fps for most of the session.** Every
   windowed Forward+ run from 21:55 to 23:00 averaged exactly 16.67 ms despite
   `--disable-vsync`: Set A, the soak (Set E), the Vulkan subset and the baseline. In those
   rows the average and p95 show the cap, not the cost. Frames over 33 ms, p99 and max are
   still valid. Windowed Compatibility runs (Set D, 22:10) were uncapped. At 23:2x two
   windowed check runs on the same build were uncapped too (idle 4.55 ms avg, stress
   12.76 ms avg), and the cause of the earlier cap was not identified. **Fullscreen runs
   were uncapped throughout, so the fullscreen before/after table is the one to read for
   frame cost.**
3. **The `process` monitor is not per-frame CPU cost here.** `Performance.TIME_PROCESS`
   read higher than wall-clock frame time on every run (e.g. 15.67 ms on an 11.46 ms
   frame), so it is left out.
4. **Thermals:** `pmset -g therm` reported "No thermal warning level has been recorded"
   before and after every set, and in all 41 samples taken every 30 s during the soaks.
   It does not show the throttling seen in the fullscreen soak (below). `powermetrics`
   was not recorded.

### Set A — built-in display, default window (1920×1080), before → after

Windowed and **capped at 60 Hz** (caveat 2): the averages are pinned at 16.67 ms, so read
the >33 ms, p95 and max columns. Auto quality resolved to **Fancy before** and **Standard
after**. 3D scale was 1.00 at this size in both, except Potato (0.75).

| Run | Before avg | After avg | Before p95 | After p95 | Before max | After max | >33 ms before → after | GPU before → after |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Idle match (surface) | 16.68 | 16.67 | 18.34 | 17.94 | 34.1 | 29.7 | 1 → 0 | n/a |
| Stress 200 units (auto: Fancy → Standard) | 34.01 | **16.67** | 39.02 | **17.16** | 45.6 | 22.6 | **1033 → 0** | n/a |
| Stress, Potato | 32.65 | **16.67** | 38.14 | **17.09** | 48.7 | 23.8 | 653 → 0 | n/a |
| Stress, Standard | 33.28 | **16.67** | 44.31 | **17.16** | 54.6 | 29.2 | 861 → 0 | n/a |
| Stress, Fancy (forced) | 41.42 | **16.68** | 51.80 | **17.44** | 77.9 | 36.4 | 1454 → 1 | n/a |
| Underground | 16.91 | 17.89 | 18.32 | 17.81 | 382.7 | **1238.4** | 2 → 2 | n/a |
| Tab toggles (surface ↔ underground ×4) | 16.71 | 16.67 | 18.32 | 17.83 | 85.3 | 30.0 | 1 → 0 | n/a |
| Stress at 2× speed | 26.89 | **16.78** | 36.20 | **17.85** | 58.5 | 42.2 | 214 → 2 | n/a |
| Stress at 3× speed | 31.79 | **16.70** | 45.49 | **17.73** | 61.6 | 36.8 | 607 → 1 | n/a |
| Idle at 10× speed (surface) | 16.69 | 16.68 | 18.67 | 17.98 | 29.1 | 29.2 | 0 → 0 | n/a |
| Stress at 10× speed (surface) | 22.72 | **16.68** | 34.68 | **17.90** | 55.6 | 31.1 | 115 → 0 | n/a |
| Underground at 3× speed | 16.70 | 16.68 | 18.29 | 18.31 | 67.2 | 36.9 | 5 → 1 | n/a |

The underground "after" max is two frames, **1238 ms and 631 ms at sim 6.03 s and
6.08 s**: the first switch to the underground view in that run. The baseline froze at the
same moment for 383 ms. No later run on the branch repeated it (Tab toggles max 30 ms;
fullscreen underground max 33 ms), so it is most likely first-use shader compilation with
a cold cache. Shader cache state was not controlled between the two trees, so the before
and after sizes of this freeze are not comparable.

### Built-in display, fullscreen (3420×2146), before → after

Uncapped, so this is the before/after for frame cost. "After" combines Set B (7 runs) with
the 5 remaining matrix runs, also fullscreen. "Before" is the full matrix fullscreen on
`7fdef0a`. The 3D scale column is the value the summary line printed. The "after" side
includes the branch's auto-quality and pixel-budget changes, which is what a Mac player
gets.

| Run | Before avg | After avg | Before p95 | After p95 | Before max | After max | >33 ms before → after | 3D scale before → after |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Idle match (surface) | 21.15 | **7.72** | 22.20 | **8.37** | 34.9 | 19.7 | 1 → 0 | 1.00 → 0.56 |
| Stress 200 units (auto: Fancy → Standard) | 51.88 | **11.46** | 66.18 | **14.31** | 80.6 | 20.0 | **1501 → 0** | 1.00 → 0.56 |
| Stress, Potato | 23.03 | **10.33** | 33.50 | **13.38** | 41.9 | 34.7 | 91 → 1 | 0.75 → 0.50 |
| Stress, Standard | 42.02 | **11.59** | 55.19 | **14.38** | 66.4 | 22.6 | 1421 → 0 | 1.00 → 0.56 |
| Stress, Fancy (forced) | 59.43 | **16.18** | 73.91 | **19.32** | 85.7 | 26.1 | 1501 → 0 | 1.00 → 0.71 |
| Underground | 28.07 | **8.03** | 33.77 | **8.46** | 52.4 | 33.0 | 88 → 0 | 1.00 → 0.56 |
| Tab toggles (surface ↔ underground ×4) | 29.97 | **8.14** | 35.45 | **8.76** | 98.8 | 28.9 | 226 → 0 | 1.00 → 0.56 |
| Stress at 2× speed | 41.46 | **11.14** | 61.41 | **16.25** | 87.7 | 24.0 | 1235 → 0 | 1.00 → 0.56 |
| Stress at 3× speed | 45.14 | **12.70** | 64.92 | **18.61** | 85.0 | 30.0 | 1283 → 0 | 1.00 → 0.56 |
| Idle at 10× speed (surface) | 31.08 | **9.45** | 37.21 | **11.55** | 47.8 | 17.9 | 244 → 0 | 1.00 → 0.56 |
| Stress at 10× speed (surface) | 42.08 | **11.99** | 60.96 | **17.22** | 83.2 | 29.1 | 1198 → 0 | 1.00 → 0.56 |
| Underground at 3× speed | 29.57 | **9.73** | 34.92 | **11.21** | 60.0 | 21.8 | 174 → 0 | 1.00 → 0.56 |

In fps terms the fullscreen 200-unit match went from **~19 fps to ~87 fps** on the Air,
with stutter frames from every frame (1501 of 1501) to none. Before the pass, Potato was the
only stress row that did not stutter on most frames (91 of 1501).

### Set B — built-in display, fullscreen (after only)

These are the 7 Set B rows from the table above, with p99 and draw calls added.

| Run | Preset, 3D scale | avg | p95 | p99 | max | >33 ms | Draw calls |
|---|---|---:|---:|---:|---:|---:|---:|
| Idle | standard, 0.56 | 7.72 | 8.37 | 9.36 | 19.7 | 0 | 249 |
| Stress (auto) | standard, 0.56 | 11.46 | 14.31 | 15.99 | 20.0 | 0 | 1144 |
| Stress, Potato | potato, 0.50 | 10.33 | 13.38 | 19.58 | 34.7 | 1 | 1341 |
| Stress, Standard | standard, 0.56 | 11.59 | 14.38 | 16.33 | 22.6 | 0 | 1178 |
| Stress, Fancy | fancy, 0.71 | 16.18 | 19.32 | 21.76 | 26.1 | 0 | 2194 |
| Underground | standard, 0.56 | 8.03 | 8.46 | 9.43 | 33.0 | 0 | 213 |
| Stress at 10× | standard, 0.56 | 11.99 | 17.22 | 21.56 | 29.1 | 0 | 805 |

### Set C — external ultrawide 3440×1440, fullscreen

Not run: the ultrawide was not available during this session.

### Set D — Compatibility renderer (mobile/web approximation), windowed 1920×1080

`--rendering-method gl_compatibility`, branch only. These runs were uncapped. "Render CPU"
is `viewport_get_measured_render_time_cpu`.

| Run | Preset, 3D scale | avg | p95 | p99 | max | >33 ms | Render CPU | Draw calls |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Idle | standard, 1.00 | 7.05 | 11.44 | 15.58 | 23.0 | 0 | 1.08 | 248 |
| Stress (auto) | standard, 1.00 | **37.54** | 56.47 | 64.70 | 71.3 | **1021** | **20.73** | 1296 |
| Stress, Potato | potato, 0.75 | 19.48 | 24.74 | 28.04 | 115.7 | 2 | 4.33 | 1474 |
| Stress, Standard | standard, 1.00 | **41.90** | 64.74 | 68.95 | 117.7 | **1287** | **22.91** | 1306 |

On Compatibility the 200-unit match runs at ~24–27 fps on Standard. Render CPU alone takes
21–23 ms of each frame. It is 0.7–0.8 ms for the same scene on Forward+/Metal, and 4.3 ms
on Compatibility Potato, which issues a similar number of draw calls but about a tenth of
the triangles (72k vs 667k). The Standard stress runs logged a solid run of 50–74 ms frames
from sim 4.9 s to 9.3 s, while the spawned armies first meet.

### Set E — thermal soak, 200-unit stress for 600 s (36 000 frames)

Set E was run windowed as specified; it came out capped (caveat 2). A second soak ran
fullscreen and uncapped, where throttling shows up directly in frame time. A 2-minute
cooldown separated them. Armies thin out over 10 minutes (about 810 draw calls at the end
vs 1144 in the 30 s run), so the late part of the soak is *lighter* than the 30 s run.

| Run | avg | p50 | p95 | p99 | max | >33 ms | Hitches >50 ms (sim time) |
|---|---:|---:|---:|---:|---:|---:|---|
| Stress 30 s, fullscreen (Set B, reference) | 11.46 | 11.20 | 14.31 | 15.99 | 20.0 | 0 of 1501 | none |
| Soak 600 s, windowed (capped, Set E) | 16.67 | 16.67 | 17.20 | 17.90 | 41.8 | 1 of 35 701 | none |
| Soak 600 s, fullscreen (uncapped) | **13.45** | 12.59 | **19.62** | **24.81** | 50.9 | **90** of 35 701 | 50.9 ms at 470.8 s, 50.7 ms at 526.3 s |

Script sections whose work does not scale with unit count, avg ms per call:

| Section | 30 s fullscreen | 600 s windowed (capped) | 600 s fullscreen (uncapped) |
|---|---:|---:|---:|
| terrain_rebuild | 2.74 | 2.49 | **4.15** |
| sim_fog_recompute | 1.57 | 1.22 | **1.92** |
| terrain_scatter | 0.69 | 0.68 | **1.15** |

**The Air throttles under sustained uncapped load.** Over 10 minutes the same code ran
about 1.6× slower than in the capped soak, and the average frame rose 17% (11.46 →
13.45 ms) while the scene got lighter. Both >50 ms frames came in the second half. The
capped (vsync-like) soak stayed cool and smooth for all 10 minutes: p95 17.2 ms, one frame
over 33 ms. `pmset -g therm` showed no warning at any point.

### Vulkan (MoltenVK) GPU-time subset, windowed 1920×1080

For the record only (caveat 1). Wall times are capped at 60 Hz.

| Run | Preset, 3D scale | avg | max | >33 ms | GPU (reported) |
|---|---|---:|---:|---:|---:|
| Idle | standard, 1.00 | 16.67 | 37.4 | 1 | 13.71 |
| Stress (auto) | standard, 1.00 | 16.68 | 40.6 | 1 | 13.63 |
| Stress, Potato | potato, 0.75 | 16.99 | 448.8 | 2 | 7.70 |
| Stress, Standard | standard, 1.00 | 16.67 | 21.8 | 0 | 13.80 |
| Stress, Fancy | fancy, 1.00 | 16.79 | 219.9 | 1 | 13.42 |

The 449 ms (Potato, sim 25.2 s) and 220 ms (Fancy, sim 14.7 s) frames happened only under
Vulkan and were not investigated.

### Answers to the open questions

1. **Retina pixel budget: it engages.** Fullscreen on the built-in display, Godot reports
   the backing size in pixels (3420×2146, 7.3 MP), and the summary prints **3D scale 0.56
   on Standard, 0.71 on Fancy, 0.50 on Potato** (before: 1.00 / 1.00 / 0.75). The
   assumption holds. The 1920×1080 bench window is reported as 1920×1080 pixels, under
   every budget except Potato's, so it stays at 1.00 (0.75 Potato), as designed.
2. **Auto quality on macOS resolves to Standard.** The `stress` run's preset reads
   `standard` on the branch and `fancy` on `7fdef0a`, in every windowed and fullscreen run.
3. **The M4 is not GPU-bound on Standard at the budgeted scale.** Metal gives no GPU time,
   so this comes from the fullscreen preset deltas. Potato (0.50 scale, no bloom, 70k vs
   709k triangles) is only 1.1–1.3 ms faster than Standard (10.33 vs 11.46/11.59 ms).
   That bounds everything Potato removes, bloom and most backdrop cost included, at about
   1.3 ms of an 11.5 ms frame. The rest is CPU (sim + script + render submission).
   **Recommendation: do not turn down bloom or the mountain backdrop on Mac.** The ~25% /
   ~35% GPU shares from Windows translate to well under 1 ms of frame time here. Fancy
   costs +4.6 ms over Standard (16.18 vs 11.59 ms, 0 stutter frames), so it is playable on
   the Air at 60 fps but would not hold 120 Hz.
4. **No stutter at 10× speed or in Tab toggles once shaders are compiled.** Stress at 10×:
   0 frames over 33 ms windowed (max 31.1 ms) and fullscreen (max 29.1 ms); before, 115 and
   1198. Tab toggles: 0 windowed (max 30.0 ms) and 0 fullscreen (max 28.9 ms); before, 1
   and 226. The exception is the **first** switch to the underground view on a cold shader
   cache: 1238 + 631 ms in Set A's underground run.

### Bug found during the Mac run

`ProjectileProxies3D._release` / `_sync_tracer` called `tracer.get_meta("trail", null)`.
In Godot 4 a `null` default means "no default", so every tracer built without a trail
(Potato, or any non-detail preset) logged an error with a script backtrace on every sync:
3 400–9 800 errors per 30 s Potato stress run, on `7fdef0a` too. Fixed on this branch with
a `has_meta` guard. After the fix a 15 s Potato stress run logged 0 errors (windowed,
uncapped at the time: 9.98 ms avg, p95 12.79, max 16.3). Every Potato row above was
measured *before* the fix and includes the cost of the error logging.

### What to fix next on Mac

1. **Compatibility renderer under load (web on Mac, mobile).** Render CPU is 21–23 ms per
   frame at ~1300 draw calls on Standard, 1021–1287 stutter frames per 1500. Cut draw calls
   in Compatibility: instance per-unit pieces (HP bars, shadow blobs, team pools, rings)
   into MultiMeshes. Until then, consider Potato as the low-power/web default on Standard
   class scenes (19.5 ms, 2 stutter frames).
2. **First-visit underground freeze (0.4–1.2 s).** Warm the underground terrain, fog and
   cave materials at match load (or behind the loading step) so the first Tab doesn't
   compile shaders mid-match. Re-measure on a cleared shader cache to confirm the cause,
   and check whether the per-view chunk cache makes the first switch heavier than before.
3. **CPU per frame, which now sets the Mac frame time and grows 1.6× when the Air
   throttles.** The idle surface frame is 7.7 ms here vs 2.9 ms on the Windows PC. The
   biggest per-frame and per-rebuild sections are `terrain_rebuild` (2.7 ms each, 4.2 ms
   throttled), `sim_fog_recompute` (1.6 ms every frame) and `unit_sync` (1.3 ms).
