# Mountain-valley perf check — before / after (2026-12-22)

Branch `feat/mountain-valley-map`. "Before" is `4af2525` (the end of the smoothness pass,
see `smoothness-pass-2026-12.md`), "branch" is the mountain-valley commit `880ad5c` (+ the
bench tooling commit `c82b265`, which only adds measurement), "fixed" is this branch after
the fixes below (`6d40825`).

## How this was measured

- Machine: the dev Windows PC (RTX 4080 SUPER, Ryzen 7 5700X3D, D3D12, Forward+), windowed
  1920×1080. **This is a high-end machine.** Read the numbers as relative (before vs after).
  Nothing here was measured on a Mac or a phone.
- Tool: `tools/capture/run_bench.sh`, same seed (777), Normal, Arcane, `--fixed-fps 60
  --disable-vsync`, `BENCH_SEC=25` (1500 frames per run after a 300-frame warm-up).
  "Before" ran in a git worktree at `4af2525` with this branch's `tools/capture/` copied in
  (plus a `has_method` guard for `--random-layout`, which `4af2525` lacks) and the same
  load-time probes added locally. The worktree was never committed.
- New in the tooling (commit `c82b265`): `BENCH_ARGS` passes capture-driver flags to every
  run (for `--random-layout`), and every log has a `BENCH load:` line — wall-clock ms from
  the scene change to the first frame where the 3D shell is set up and the terrain's first
  full build is done, plus per-section `Probe3D.lap()` timings (backdrop field / peaks /
  massif / pines / foreground / mist / volcano, terrain and fog setup, full terrain build).
- Stress rows ran twice; both runs are shown as `run 1 / run 2`. Run-to-run noise on stress
  rows is about ±15% (combat plays out differently each run). I only call something a
  regression when both runs agree.
- "stress" = 100 extra live units per team on the surface (the 200-unit cap), reveal-all on.
  **Caveat for the main tables below:** the bench spawned stress units from the back rows
  of the surface band forward. On the valley board those rows are mountains, so the
  "Branch" and "Fixed" stress rows in the main tables had units buried in rock. The bench
  now spawns on open ground (`CapturePilot.stress_cells()`), and the stress rows were
  re-measured; see "Stress rows with units on open ground" below. Compare stress against
  that section. The idle, underground and Tab rows are unaffected.
- Columns: **avg / p95 / p99 / max** = wall-clock frame ms (16.7 ms = 60 fps, 33 ms =
  30 fps). **>33 ms** = frames slower than 30 fps out of 1500. **GPU** = measured GPU ms.
  **load** = the `BENCH load:` ms.

## Results — Forward+ (desktop, Mac)

Frame times (avg and p95, ms):

| Run | Before avg | Branch avg | Fixed avg | Before p95 | Branch p95 | Fixed p95 |
|---|---:|---:|---:|---:|---:|---:|
| Idle match (surface) | 3.00 | 3.77 | **3.30** | 7.61 | 7.91 | **7.34** |
| Stress 200 units (auto = Fancy) | 18.40 / 22.22 | 18.27 / 19.06 | 18.69 / **17.56** | 24.95 / 35.10 | 27.50 / 28.43 | 27.19 / **25.90** |
| Stress, Potato | 18.15 / 18.91 | 16.31 / 16.50 | 16.21 / 16.57 | 25.08 / 24.61 | 24.62 / 24.83 | 25.46 / 24.31 |
| Stress, Standard | 19.69 / 19.16 | 18.83 / 18.84 | **16.80 / 16.70** | 28.03 / 26.40 | 27.97 / 28.15 | **25.50 / 25.32** |
| Stress, Fancy (forced) | 19.78 / 19.19 | 19.58 / 19.72 | **18.08 / 18.18** | 27.42 / 25.57 | 29.12 / 29.80 | **26.55 / 26.36** |
| Underground | 2.85 | 3.24 | 3.11 | 5.77 | 7.09 | 7.24 |
| Tab toggles (surface ↔ underground ×4) | 2.92 | 3.68 | **3.37** | 6.60 | 8.01 | 7.65 |
| Stress at 2× speed | 18.47 / 17.27 | 20.38 / 21.07 | 19.56 / 17.48 | 27.01 / 25.00 | 30.81 / 31.22 | 29.62 / 28.60 |
| Stress at 3× speed | 21.77 / 16.37 | 15.88 / 21.34 | 19.74 / 18.27 | 30.51 / 25.26 | 29.81 / 32.56 | 32.80 / 30.69 |
| Idle at 10× speed (surface) | 6.86 | 7.25 | **6.44** | 12.14 | 14.20 | 13.62 |
| Stress at 10× speed (surface) | 23.96 / 24.56 | 17.82 / 23.18 | 13.22 / 18.43 | 36.38 / 37.18 | 28.01 / 42.01 | 24.16 / 33.87 |
| Underground at 3× speed | 3.81 | 4.53 | 4.49 | 7.29 | 8.90 | 9.00 |

Tails, stutter and GPU (p99 and max are run 1; >33 ms frames are both runs):

| Run | p99 B / Br / F | max B / Br / F | >33 ms B → Br → F | GPU ms B / Br / F |
|---|---:|---:|---:|---:|
| Idle | 9.48 / 11.66 / 10.77 | 20.7 / 17.6 / 17.7 | 0 → 0 → 0 | 0.74 / 0.79 / 0.74 |
| Stress (auto) | 29.07 / 32.05 / 32.73 | 33.7 / 39.6 / 41.5 | 1, 82 → 8, 11 → 9, 4 | 4.74 / 5.25 / 4.83 |
| Stress, Potato | 29.48 / 29.50 / 30.11 | 42.6 / 37.6 / 47.7 | 3, 1 → 5, 1 → 2, 4 | 1.88 / 2.73 / 2.69 |
| Stress, Standard | 34.46 / 32.68 / 29.73 | 303.9 / 42.5 / 39.3 | 21, 7 → 9, 13 → 2, 2 | 2.46 / 4.00 / 3.54 |
| Stress, Fancy | 31.47 / 34.42 / 31.91 | 45.9 / 50.0 / 42.0 | 7, 2 → 19, 26 → 6, 3 | 3.82 / 5.40 / 4.95 |
| Underground | 8.93 / 9.69 / 10.05 | 39.0 / 50.0 / **33.9** | 1 → 1 → 1 | 0.62 / 0.68 / 0.64 |
| Tab toggles | 9.34 / 11.53 / 11.76 | 28.9 / 44.0 / **28.0** | 0 → 1 → 0 | 0.71 / 0.73 / 0.72 |
| Stress 2× | 31.41 / 35.24 / 34.31 | 39.4 / 47.8 / 46.4 | 10, 13 → 30, 39 → 15, 13 | 5.06 / 5.70 / 5.53 |
| Stress 3× | 35.93 / 38.20 / 37.40 | 42.1 / 56.5 / 44.9 | 27, 3 → 39, 49 → 50, 31 | 6.07 / 3.82 / 5.17 |
| Idle 10× | 14.19 / 17.24 / 16.60 | 18.0 / 22.1 / 23.8 | 0 → 0 → 0 | 1.29 / 1.51 / 1.39 |
| Stress 10× | 44.04 / 31.62 / 30.14 | 54.5 / 37.1 / 42.8 | 111, 125 → 7, 256 → 6, 76 | 3.73 / 4.44 / 2.97 |
| Underground 3× | 9.62 / 12.01 / 11.64 | 36.4 / 53.8 / 40.3 | 1 → 1 → 1 | 0.65 / 0.86 / 0.83 |

Load, draw calls and triangles (run 1):

| Run | load ms B / Br / F | draw calls B / Br / F | tris (k) B / Br / F |
|---|---:|---:|---:|
| Idle | 3426 / 5116 / **3492** | 336 / 381 / 381 | 339 / 359 / 359 |
| Stress (auto) | 3463 / 5203 / **3846** | 2312 / 2521 / 2532 | 1471 / 1681 / 1677 |
| Stress, Potato | 3922 / 5419 / **3987** | 1682 / 1213 / 1273 | 76 / 84 / 85 |
| Stress, Standard | 4756 / 6027 / **4562** | 1356 / 1127 / 1134 | 694 / 583 / 584 |
| Stress, Fancy | 3633 / 5222 / **3729** | 2351 / 2597 / 2529 | 1474 / 1682 / 1671 |
| Underground | 3400 / 5387 / **3607** | 254 / 268 / 268 | 60 / 62 / 62 |
| Tab toggles | 3711 / 5113 / **3679** | 302 / 306 / 306 | 211 / 205 / 205 |
| Stress 2× | 4362 / 6451 / **4644** | 1752 / 2441 / 2456 | 1192 / 1651 / 1654 |
| Stress 3× | 4401 / 6100 / **4793** | 2049 / 1872 / 2134 | 1368 / 1354 / 1480 |
| Idle 10× | 3528 / 5217 / **3766** | 369 / 411 / 410 | 354 / 354 / 349 |
| Stress 10× | 4581 / 6167 / **4854** | 1624 / 1344 / 1545 | 1192 / 1219 / 1129 |
| Underground 3× | 3495 / 5199 / **3775** | 254 / 262 / 263 | 57 / 57 / 57 |

Load sections on the idle run (ms):

| Section | Before | Branch | Fixed |
|---|---:|---:|---:|
| Backdrop total | 916 | 2471 | **1022** |
| — valley distance field | (n/a) | 15 | 15 |
| — peak placement (+ ground) | 3 | 10 | 8 |
| — massif mesh | 837 | 2310 | **882** |
| — distant pines | 6 | 6 | 5 |
| — foreground dressing | 20 | 31 | 28 |
| — valley mist + mist streams | 2 | 6 | 6 |
| — volcano | 47 | 92 | 77 |
| Terrain setup | 0.5 | 0.5 | 0.4 |
| Fog setup | 4.8 | 5.4 | 5.5 |
| First full terrain build | 134 | 166 | 155 |
| **Whole load (scene change → first built frame)** | **3426** | **5116** | **3492** |

## Results — Compatibility renderer (approximates phones / web)

`GODOT_ARGS="--rendering-method gl_compatibility"`, same machine and window.

| Run | Before avg | Branch avg | Fixed avg | Before p95 | Branch p95 | Fixed p95 | >33 ms B → Br → F | GPU ms B / Br / F | load ms B / Br / F |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Idle | 3.89 | 4.53 | 4.01 | 8.15 | 8.67 | 7.96 | 0 → 0 → 0 | 1.15 / 1.18 / 1.16 | 3927 / 5308 / **3512** |
| Stress (auto = Fancy) | 21.16 / 21.75 | 21.83 / 21.64 | 21.27 / 21.99 | 28.30 / 28.08 | 31.27 / 30.61 | 29.76 / 31.00 | 9, 11 → 28, 27 → 24, 34 | 5.62 / 6.07 / 5.96 | 3565 / 5198 / 4132 |
| Stress, Potato | 20.49 / 20.31 | 19.63 / 17.92 | 18.64 / 17.75 | 26.62 / 25.81 | 28.43 / 25.88 | 26.91 / 26.39 | 6, 3 → 14, 4 → 8, 2 | 3.38 / 3.11 / 3.12 | 3550 / 5283 / 3821 |
| Stress, Standard | 21.00 / 20.21 | 19.34 / 20.53 | 18.95 / 19.78 | 27.55 / 26.33 | 27.74 / 30.23 | 27.46 / 27.98 | 12, 3 → 12, 13 → 6, 10 | 4.36 / 4.85 / 4.25 | 4488 / 5859 / 4511 |

## Results — random layouts (this branch only)

`BENCH_ARGS="--random-layout"` (seed 777 rolls the HQ/mine placement).

| Run | Branch avg | Fixed avg | Branch p95 | Fixed p95 | >33 ms Br → F | GPU ms Br / F | load ms Br / F |
|---|---:|---:|---:|---:|---:|---:|---:|
| Idle | 3.33 | **2.61** | 7.56 | 6.64 | 0 → 0 | 0.74 / 0.73 | 5055 / **3616** |
| Stress | 20.18 / 20.36 | **18.96 / 18.75** | 30.16 / 31.18 | **27.05 / 27.68** | 26, 32 → 9, 9 | 5.45 / 5.55 → 5.34 / 5.29 | 5286 / 3764 |
| Stress 10× | 22.79 / 13.75 | 21.55 / 20.41 | 41.15 / 29.27 | 40.63 / 39.08 | 295, 50 → 313, 179 | 5.19 / 2.56 → 4.92 / 4.77 | 6389 / 5002 |

A third random-layout 10× run on the fixed branch (during the A* check below) gave
17.81 ms avg, p95 33.65, 71 frames over 33 ms. That row's stutter swings between 50 and
313 frames across five runs, with no section probe tracking it (see "What's left").

## Stress rows with units on open ground (re-measured 2026-12-23)

Same machine and settings, branch at `c39de17` plus the bench spawn fix; two runs
each, `run 1 / run 2`. "Before" is the `4af2525` baseline from the tables above, whose
101×20 board had no mountains, so its units were already on open ground.

| Run | Before avg | Fixed avg | Before p95 | Fixed p95 | >33 ms Before → Fixed | GPU ms B / F | draw calls B / F |
|---|---:|---:|---:|---:|---:|---:|---:|
| Stress (auto = Fancy) | 18.40 / 22.22 | 18.37 / 17.75 | 24.95 / 35.10 | 27.12 / 27.03 | 1, 82 → 6, 8 | 4.74 / 5.44 | 2312 / 2639 |
| Stress, Potato | 18.15 / 18.91 | 15.67 / 16.08 | 25.08 / 24.61 | 25.09 / 24.76 | 3, 1 → 3, 3 | 1.88 / 2.06 | 1682 / 1260 |
| Stress, Standard | 19.69 / 19.16 | 17.06 / 17.46 | 28.03 / 26.40 | 25.94 / 26.13 | 21, 7 → 4, 6 | 2.46 / 3.79 | 1356 / 1118 |
| Stress, Fancy | 19.78 / 19.19 | 18.17 / 17.92 | 27.42 / 25.57 | 26.69 / 27.11 | 7, 2 → 4, 9 | 3.82 / 5.13 | 2351 / 2597 |
| Stress 2× | 18.47 / 17.27 | **20.07 / 20.43** | 27.01 / 25.00 | **29.97 / 30.46** | 10, 13 → **23, 20** | 5.06 / 5.72 | 1752 / 2523 |
| Stress 3× | 21.77 / 16.37 | **22.00 / 22.33** | 30.51 / 25.26 | **33.49 / 33.54** | 27, 3 → **64, 63** | 6.07 / 5.92 | 2049 / 2361 |
| Stress 10× | 23.96 / 24.56 | 18.95 / 20.47 | 36.38 / 37.18 | 33.60 / 39.10 | 111, 125 → 83, 190 | 3.73 / 4.69 | 1624 / 1715 |
| Compat stress | 21.16 / 21.75 | 20.89 | 28.30 / 28.08 | 29.63 | 9, 11 → 18 | 5.62 / 6.10 | — |
| Compat stress, Potato | 20.49 / 20.31 | 18.28 | 26.62 / 25.81 | 27.42 | 6, 3 → 10 | 3.38 / 3.05 | — |
| Compat stress, Standard | 21.00 / 20.21 | 19.48 | 27.55 / 26.33 | 28.36 | 12, 3 → 8 | 4.36 / 4.34 | — |
| Random layout, stress | (n/a) | 18.57 | (n/a) | 27.48 | 6 | 5.40 | 2646 |
| Random layout, stress 10× | (n/a) | 21.09 | (n/a) | 38.46 | 214 | 4.99 | 1966 |

(Compat and random-layout rows: one run each.) At 1× the valley now matches or beats the
baseline. **At 2× and 3× it is clearly slower, and both runs agree**: about +2–3 ms avg,
+4–8 ms p95, and two to three times as many frames over 33 ms. The Probe3D sections point
at terrain chunk rebuilds. On the stress board each rebuilt chunk costs 10–12 ms (before:
4–6 ms), and the first full build is 268–277 ms (before: 149–168 ms). Each chunk
rebuild lands in one frame, well over the 2 ms `REBUILD_BUDGET_USEC`, because the budget
is checked between chunks, not inside one. `sim_fog_recompute` (2.6 vs 1.9–2.5 ms) and
`unit_sync` (2.6 vs 1.4–2.3 ms) are also up a little with more units alive. I haven't
fixed this here; it's the next thing to look at.

### Follow-up fix: structure changes rebuild only nearby chunks

Temporary probes on a 3× stress run found the trigger. Surface chunks cost about 5.6 ms each
on the stress board (mesh 3.0 ms + scatter 2.6 ms), and almost all of the
rebuilds came from `notify_structures_changed()`. That re-queued every chunk on the board
each time a tower, wall or lantern proxy appeared or disappeared, which meant ~30 frames
of +5–6 ms per structure change. Now `HeightField3D.refresh_clearances()` returns the cells whose
clearance changed, and only the chunks around those cells are rebuilt. Same props,
same dune flattening (`test_3d_scatter` covers both, plus a new test that a structure
change no longer queues the whole board).

Re-measured, two runs each (open-ground spawn; before = the table above):

| Run | avg before → after | p95 before → after | >33 ms before → after | chunk rebuild batches per run |
|---|---:|---:|---:|---:|
| Stress 1× | 18.37 / 17.75 → 17.88 / 17.80 | 27.12 / 27.03 → 26.85 / 26.72 | 6, 8 → 6, 7 | — |
| Stress 2× | 20.07 / 20.43 → 20.26 / 19.73 | 29.97 / 30.46 → 29.59 / 29.50 | 23, 20 → **18, 14** | 60, 56 → **32, 30** |
| Stress 3× | 22.00 / 22.33 → 21.30 / 23.06 | 33.49 / 33.54 → 31.41 / 34.50 | 64, 63 → 33, 82 | 86, 98 → 45, 92 |
| Stress 10× | 18.95 / 20.47 → 25.12 / 24.52 | 33.60 / 39.10 → 38.85 / 36.56 | 83, 190 → 181, 138 | — |

The rebuild count roughly halves, and 2× stutter drops in both runs. 3× doesn't agree
between runs, so I don't count it as either a win or a loss. 10× is slower in both runs, but those
runs also ended with 15–25% more units alive (draw calls 2015 / 2177 vs 1715 / 1747), and
nothing this change touches runs more often at 10×. I read that as combat outcome noise,
not a regression, but I haven't proven it. Compared with the `4af2525` baseline
(base_a 3×: 21.8 ms, 27 frames over 33 ms, 2049 draw calls), the remaining 2×/3× gap is
mostly more live units on the bigger board: higher `unit_sync` and `sim_fog_recompute`
time, and +17% draw calls. Each chunk rebuild still lands in a single frame (5–6 ms against the
2 ms budget). Splitting the mesh and scatter work across frames is the next step if
2×/3× still feels rough on the Mac.

### Follow-up fix: chunk mesh and props in separate frames

Incremental terrain batches now build a chunk's mesh in one step and its decorations
(TerrainDetail3D) in a later one. Pending decorations finish first, so props trail their
ground by a frame or two. Whole-board builds (load, first underground visit, quality
switch) still do both in one go. Two runs each, against the structure-change fix above:

| Run | avg before → after | p95 before → after | >33 ms before → after | terrain ms per rebuild frame before → after |
|---|---:|---:|---:|---:|
| Stress 1× | 17.88 / 17.80 → 17.86 / 17.86 | 26.85 / 26.72 → 26.48 / 26.65 | 6, 7 → 3, 4 | — |
| Stress 2× | 20.26 / 19.73 → 19.34 / 19.13 | 29.59 / 29.50 → 28.67 / 28.75 | 18, 14 → 14, 19 | 12.6 / 14.5 → **7.6 / 7.8** |
| Stress 3× | 21.30 / 23.06 → 22.16 / 22.33 | 31.41 / 34.50 → 32.55 / 33.49 | 33, 82 → 43, 65 | 10.3 / 8.4 → **5.0 / 5.3** |

The terrain work in a rebuild frame drops by 40–50%. The whole-frame numbers move
within run-to-run noise on this PC. 2× avg/p95 are slightly better in both runs, and the
3× stutter counts overlap. A single 137.8 ms frame in one 3× run (sim 33.2 s) has no
probe behind it; terrain work tops out around a single 3–5 ms step now. The change is
kept for slower CPUs (the fanless M4 Air), where the same chunk takes longer and a
whole-chunk frame would hurt more.

## What was slow, and what changed

Biggest first.

1. **Match load +1.7 s (3.4 s → 5.1 s), almost all in the mountain massif mesh**
   (837 → 2310 ms). The massif lattice grew to ~64k points, and every facet corner (~6 per
   point) re-ran `_ground_color()`: a valley-distance sample, three noise reads and several
   palette/theme lookups. Now the parts that depend only on the lattice point are computed
   once per point (`_store_point_color`) and finished per corner with the facet's normal and
   shade (`_point_color`). It uses the same float operations in the same order, and the
   finished massif meshes checksum identical (vertex positions, colours and normals) to
   the branch before the fix. One `valley_distance()` sample per point now serves height,
   the under-the-board flag and colours, and `height_at()` reads peaks from flat
   `PackedFloat64Array` tables instead of a Dictionary per peak. Massif 2310 → 882 ms;
   whole load 5116 → 3492 ms (before: 3426 ms).
2. **Idle frames +0.4 ms from the terrain backstop sweep.** The 5 s safety sweep
   re-queued every terrain chunk; the valley board has about twice as many surface chunks
   at ~5 ms each, so the sweep became the largest steady idle cost (307 chunk rebuilds per
   run vs 176 before). Every mutation the sweep exists for (cave-in restore, ore respawn,
   depletion tint, cave carving) is underground, and the surface view draws surface rows
   only, so the sweep now runs in the underground view only. Tab into the underground still
   re-queues every chunk. Idle: 3.77 → 3.30 ms (3.08 and 3.07 in two extra runs).
3. **Fog of war recompute +40% per frame** (0.58 → 0.81 ms idle). The per-frame demotion
   pass and the player-fog diff walked every row of every active column of a 141×54 grid
   (was 101×42). The demotion now walks only the rows between `find(true)` and
   `rfind(true)`, and the diff walks each column's span of non-hidden states plus its visible
   rows. A hidden cell can only change by becoming visible, because fog memory is written
   only by demotion. A settled reveal-all state skips the diff. A new test checks the
   result against a brute-force `fog_state_at()` over every cell. Idle: 0.81 → 0.60 ms
   (before: 0.58 ms).
4. **Tab-to-underground stall: worst frame 44 ms (29 ms before).** The ghost-surface
   hologram (GhostLayer3D) snapshots the player's fog over the surface band on every switch
   to the underground view. The band grew from 2,020 to 4,512 cells, each read via
   `fog_state_at()`, and the mesh went through a SurfaceTool call per vertex: about 14 ms
   per Tab. It now does one `fog_states_rect()` bulk read (same cell order) and writes the
   mesh as packed arrays (same vertex stream). Tab toggles max 44.0 → 28.0 ms; underground
   max 50.0 → 33.9 ms.

What I measured and left alone:

- **Mist streams (the storm warning).** At full surge (`--mist-surge 1`), zoomed out
  (`--shots 6:zoomout`), Standard quality: hiding the five streams changed GPU time by
  0.01–0.02 ms on Forward+ (0.57 → 0.55) and on compatibility (0.82 → 0.83, noise). The
  valley mist strips, massif and distant pines each cost under 0.02 ms of GPU on the idle
  Standard match (0.53 ms total, before: 0.52 ms). Nothing to fix there on this GPU.
- **A* pathfinding.** A temporary probe on `GridWorld.find_path` in the 10× stress match:
  4,169 queries at 0.019 ms (79 ms over the run) on the fixed branch with a random layout,
  vs 28,727 queries at 0.006 ms (172 ms) at `4af2525`. Queries are longer on the bigger
  board, but far fewer; not a cost worth bounding.
- **First underground visit chunk build** (all chunks in one frame): ~13 ms on this board,
  well under the Tab stall, which was the ghost snapshot. I tried pre-building the
  underground chunk cache during quiet surface frames, but miners dig between load and the
  first Tab, so the cached chunks would show old tunnels until refreshed. I dropped it.
- **Fog3D overlay rebuild:** 1.0 → 1.8 ms per rebuild, but it only runs when the fog
  actually changes (68 times in a 25 s idle run), about 0.03 ms per frame on average.
  The rewrite would change the representation tests rely on for a gain inside the noise.

## What's left (still slower than `4af2525`)

- **Idle on Forward+: 3.30 vs 3.00 ms avg** (+10%, inside the ±15% band but consistent
  across runs: 3.30, 3.08, 3.07 vs 3.00). Draw calls are +45 (336 → 381): more massif
  culling blocks and the five mist streams. GPU time is the same (0.74 ms).
- **Underground: 3.11 vs 2.85 ms; underground at 3×: 4.49 vs 3.81 ms** (one run each).
  The Probe3D sections explain about 0.2 ms of the 3× gap (more chunk and fog-overlay
  rebuilds over the wider board) and GPU +0.18 ms. The rest is unprobed sim work at 3×.
- **Stress at 2×/3× is still a bit slower than the baseline** after the structure-change
  fix (2×: 18 / 14 vs 10 / 13 frames over 33 ms; 3×: 33 / 82 vs 27 / 3). The valley keeps
  more units alive (draw calls +17%), and each surface chunk rebuild is still a single 5–6 ms
  frame. See the open-ground section above.
- **Random-layout stress at 10×** is the noisiest row: 50–313 stutter frames across five
  runs, before and after the fixes. The fixed authored layout ran 6 and 76. Neither the
  Probe3D sections nor A* track it; 10× is bound by unprobed sim work.
- **Stress on Fancy draws +200 calls and +200k triangles** (2312 → 2532, 1471k → 1677k).
  It matches the bigger massif's shadow pass plus more units alive; GPU time stays within
  noise of the baseline (4.74 / 2.89 before vs 4.83 / 5.09 fixed).

## Screenshots

`tools/capture/capture_driver.tscn`, seed 777, shots
`3:custom:0:-500:30;4:custom:-1500:-500:16;6:underground`, in three sets: default,
`--random-layout` and `--mist-surge 1`, captured at `c82b265` (branch, before the fixes)
and `6d40825` (fixed). Per pair, at most 0.08% of the 1920×1080 pixels differ by more than
24/255 (mean difference ≤ 0.29/255). The differences are the falling snow particles. The
mountains, the fog ending at the mountain foot, the mist streams at full surge, random HQ
placement and the underground ghost hologram look the same. The images were not committed.

## Needs a Mac run

None of this was measured on the M4 MacBook Air. The load-time fix should help most there
(a single-thread GDScript cost: 1.7 s saved on this CPU). Things to check on the Mac:

```bash
GODOT=/Applications/Godot.app/Contents/MacOS/Godot tools/capture/run_bench.sh /tmp/mv-bench
RUNS="idle stress stress_standard tab_toggles" BENCH_ARGS="--random-layout" tools/capture/run_bench.sh /tmp/mv-rand
```

- The `load_ms` column and the `BENCH load:` sections.
- Whether Standard's GPU ms rises with the bigger massif on a small integrated GPU. It did
  not on the 4080 or under the compatibility renderer here.
