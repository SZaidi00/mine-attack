# Agent Guide: MineAttack

MineAttack is a single-player 2D RTS built in Godot 4.7. The player controls the blue **PLAYER** team on the left; a scripted AI controls the red **ENEMY** team on the right. Win condition: destroy the enemy building before it destroys yours.

## Technology stack

- **Engine:** Godot 4.7 (standard build, not .NET)
- **Renderer:** `forward_plus` on desktop (Phase 1 2.5D port, branch `feat/3d-conversion`); `gl_compatibility` kept for mobile/web export overrides (`rendering_method.mobile`/`.web`)
- **Physics:** Jolt Physics
- **Language:** GDScript (static typing preferred on function signatures)
- **Targets:** Web, macOS, Windows, Linux, Android, iOS (touch controls on phones/tablets)
- **Key configs:** `project.godot`, `export_presets.cfg`
- **Testing:** GUT (bundled in `addons/gut/`)
- **No external package manager** — no `package.json`, `Cargo.toml`, `pyproject.toml`, etc.

## Project structure

```
mine-attack/
├── project.godot / export_presets.cfg / icon.svg / README.md / AGENTS.md
├── scenes/                    # Godot scenes (.tscn)
│   ├── main.tscn              # Root gameplay scene
│   ├── building.tscn / mine_entry.tscn / projectile.tscn / unit.tscn
│   ├── ladder.tscn
│   ├── lantern.tscn / tower.tscn / wall_segment.tscn / trap.tscn
│   ├── ui/                    # main_menu, hud, debug_overlay
│   ├── effects/               # coin_popup, damage_popup, coin_pickup,
│   │                          # reject_popup, burning_ground, meteor, volcano_background
│   ├── world_3d.tscn          # Phase 1 World3D: lights, Terrain3D, EntityProxies,
│   │                          # Units3D/Structures3D/Effects3D containers
│   └── main_3d.tscn           # Phase 1 main scene (branch feat/3d-conversion): 3D shell
│                              # that mounts main.tscn at /root/Main (sim untouched, 2D
│                              # layers hidden) and renders the World3D presentation
├── scripts/
│   ├── autoload/      # constants, game_manager, economy_manager, faction_manager,
│                      # research_manager, debug_log, audio_manager, settings_manager,
│                      # weather_manager, ai_belief_system, match_stats
│   ├── controllers/   # ai_controller, player_controller + helper modules
│   ├── resources/     # unit_data.gd, faction_data.gd, map_definition.gd,
│   │                  # units/*.tres, factions/*.tres, maps/default.tres,
│   │                  # maps/legacy.tres (the plan-14 2D world profile)
│   ├── ui/            # hud + helper modules, debug_overlay, layer_indicator,
│                      # training_queue_panel, research_panel, unit_button, main_menu,
│                      # match_graph, minimap, tutorial_hints, tutorial_panel,
│                      # coaching_hints
│   ├── effects/       # coin_popup, damage_popup, coin_pickup, reject_popup,
│                      # order_marker, burning_ground, meteor, meteor_scatter,
│                      # volcano_background
│   ├── units/         # unit.gd + helper modules, projectile.gd, unit_pigeon.gd
│   ├── three_d/       # Phase 1 2.5D port + Phase 2 art pass presentation layer
│   │                  # (sim -> render only): main_3d.gd (shell + 45deg-FOV camera
│   │                  # rig, 55deg surface / 68deg underground pitches, 0.25s
│   │                  # Tab tween, dolly 12 within 3-16 (3-10 underground),
│   │                  # zoom-to-cursor, pose_camera(), minimal shake,
│   │                  # wall-clock endgame cinematic (swoop + push-in to the
│   │                  # collapsing base on game_over, reduced-motion aware,
│   │                  # cancelled by pose_camera), AudioListener3D, quality preset), terrain_3d.gd
│   │                  # (chunked cell->mesh projection, R3 height-field dune
│   │                  # displacement via height_field_3d.gd — deterministic
│   │                  # map-seeded value noise + ridged dune bands, structure
│   │                  # clearances, storm flattening — plus a read-only
│   │                  # world_height_at() ground query, emissive
│   │                  # lava pass, storm snow cover, lit vertex-color albedo with
│   │                  # smoothed surface normals and a Standard+ world-triplanar
│   │                  # detail texture that preserves cell/fog colors; Plan 13
│   │                  # gives mined-out underground cells presentation-only
│   │                  # floors — cold depth-strata colors, deterministic seams, rock-top rim
│   │                  # colors blended across the four cells at each corner (fog-known
│   │                  # rock only) so adjacent strata never read as a checkerboard,
│   │                  # same fog tint semantics; the grid is read-only and the
│   │                  # underground stays a flat X-Y plane, never vertical 3D),
│   │                  # terrain_detail_3d.gd (MultiMesh ore crystals / lava embers /
│   │                  # snow drifts plus plan-07/09 seeded surface scatter —
│   │                  # generated + curated Quaternius GLBs, map-seeded cluster
│   │                  # noise and zone-aware kinds, fog + structure-clearance gated,
│   │                  # dune-grounded; scatter_log mirrors the instances for tests;
│   │                  # Plan 13 adds the separate quality-gated underground pass —
│   │                  # timber supports on DIRT cells bordering excavated floors
│   │                  # plus sparse pebble rubble (pack_pebble_*) on cave-in/magma
│   │                  # rock and depleted ore, Standard/Fancy + fog-visible cells
│   │                  # only, decorative only, logged to underground_log for tests),
│   │                  # backdrop_3d.gd (the mountain ring around the valley: a
│   │                  # chamfer distance field from the ValleyMask outline drives a
│   │                  # steep foot that clears the fog layer within ~1 cell, seeded
│   │                  # peaks, a low ridge in front of row 0, ring-forest pines and
│   │                  # snow/rock bands, all outside playable cells and hidden
│   │                  # underground; the stratovolcano sits in its own basin behind
│   │                  # the board; a few seeded mist streams spill off the ridges
│   │                  # and swell as the snowstorm warning — see Snowstorms),
│   │                  # volcano_3d.gd (the backdrop volcano's crater glow, steam/ash
│   │                  # plume and lava fountain; eruption lava fronts run down
│   │                  # carved channels into lava fields on the foothills, then cool
│   │                  # to crust — event meteors launch from its crater),
│   │                  # entity_proxies_3d.gd
│   │                  # (group reconcile), unit_proxy_3d.gd (1.4x proxy-root
│   │                  # scale-up, counter-scaled HP bars, R3 dune ground-snap)
│   │                  # + unit_model_3d.gd
│   │                  # (R7 + plan 10: Standard/Fancy import textured GLBs via
│   │                  # unit_model_loader.gd + the shared model manifest. Five
│   │                  # humanoids use curated matching-rig KayKit Skeleton3D /
│   │                  # AnimationPlayer assets: native idle/walk/attack/death,
│   │                  # real mining and engineer repair clips, in-place movement,
│   │                  # cooldown-scaled actions, bone-mounted tools and badges.
│   │                  # Facing lives on the rig only (models face -Z; the KayKit
│   │                  # +Z rigs carry manifest yaw = PI), so units face their heading.
│   │                  # unit_skeletal_3d.gd validates clips/rigs and attachments;
│   │                  # unit_palette_3d.gdshader recolors garment regions only,
│   │                  # plus a ground-contact AO gradient (UnitModelLoader binds the
│   │                  # mesh->instance transform and feet/height), accent-trim sheen
│   │                  # and a subtle team fresnel; proxies add a soft team ground pool.
│   │                  # plan-08 unit_animation_clips.gd and procedural recipes
│   │                  # remain the generated/Potato/incomplete-rig fallbacks;
│   │                  # non-humanoids keep procedural motion. Visible proxy syncs
│   │                  # advance clips manually; team/accent/glow, faction reveal,
│   │                  # undead tint, hit flash, and death sink are preserved.
│   │                  # tools/curate_skeletal_units.py documents the native-rig
│   │                  # import and budget validation; sources live in packs/SOURCES.md),
│   │                  # structure_proxy_3d.gd (1.08x
│   │                  # wall-footprint-capped proxy-root scale — ladders stay 1x;
│   │                  # keep/tower/wall damage states, lantern OmniLight tiers,
│   │                  # counter-scaled range disc, faction-reveal
│   │                  # accents, construction grow — unbuilt towers/walls/lanterns
│   │                  # rise out of the ground on a per-frame y-scale instead of
│   │                  # standing full height at construction alpha — R3 surface
│   │                  # ground-snap; R4 (visual revamp): Standard/Fancy build the
│   │                  # imported textured GLBs from
│   │                  # frost_mines_assets/models/model_manifest.json via
│   │                  # model_manifest.gd + structure_model_loader.gd
│   │                  # (footprint/ground normalization, per-proxy material
│   │                  # duplication, accent/glow slot rebind; starter GLBs bake
│   │                  # window glow into the albedo, so the enemy base's
│   │                  # pre-reveal read is a body-color dim), Potato keeps the
│   │                  # procedural recipes; tools/check_model_budgets.sh gates
│   │                  # tris/texture budgets from the same JSON manifest),
│   │                  # lighting_3d.gd
│   │                  # (R2 cold overcast/storm/underground/volcano moods with
│   │                  # weather-specific background/fog density + ACES, warm-source
│   │                  # bloom on Standard+, per-mood color grading — saturation/
│   │                  # contrast/brightness Environment adjustments on Standard+,
│   │                  # SSAO/shadows on Fancy), effects_3d.gd
│   │                  # (camera-local full-depth storm snow — soft round flakes driven sideways
│   │                  # plus faint StormGusts whiteout sheets — and eruption cinders/ash,
│   │                  # underground dust motes, world-space cave-in bursts + R6
│   │                  # first-breach dust pool and fading ground-crack decal;
│   │                  # Plan 13 adds a throttled mining-dust burst on GridWorld's
│   │                  # cell_mined — underground view, fog-visible cells, detail
│   │                  # presets only), art_style_3d.gd
│   │                  # (3d-visual-revamp R2 palette/material/bloom tokens, warm-emission
│   │                  # policy, Potato/Standard/Fancy quality switch — presets also
│   │                  # carry a viewport render scale (Potato 0.75, web Standard 0.85,
│   │                  # FSR where the renderer supports it), MSAA 2x on desktop Fancy,
│   │                  # and quality_from_string() for the persisted Settings override;
│   │                  # team_color() keeps
│   │                  # the live colorblind swap and entity rim materials),
│   │                  # plus the perf-pass layer (3D performance pass, 2026-10):
│   │                  # change-detected unit proxy sync (fog-hidden/off-layer proxies
│   │                  # early-out; dune ground-snap re-samples on movement or a
│   │                  # HeightField3D.revision change — storm flatten / structure
│   │                  # clearances), Presentation3D static node-resolution caching,
│   │                  # event-driven fog/terrain rebuilds (GridFogOfWar diffs the
│   │                  # player's per-cell fog state every frame and bumps
│   │                  # GridWorld.player_fog_revision; Fog3D/Terrain3D poll the
│   │                  # revision at their refresh cadence — full rebuilds no longer
│   │                  # run on unconditional 0.5s timers — with a 5s terrain
│   │                  # backstop for signal-less mutations, underground view only
│   │                  # since every such mutation is below the surface band), throttled selection
│   │                  # hover scans, and probe_3d.gd (opt-in script-time probes the
│   │                  # F3 debug overlay and capture BENCH mode read); the 2026-12
│   │                  # underground pass adds GridWorld.fog_states_rect() (bulk fog read —
│   │                  # never loop fog_state_at over the board), a fog layer drawn as one
│   │                  # quad + one texel per cell, terrain chunk rebuilds spread over
│   │                  # frames under Terrain3D.REBUILD_BUDGET_USEC, and a minimap terrain
│   │                  # texture,
│   │                  # foliage_3d.gd (shared procedural snow pines / shrubs / logs /
│   │                  # drifts: TerrainDetail3D scatters them on visible surface cells with
│   │                  # small companions, Backdrop3D uses them for the mountain-foot forest
│   │                  # and the snowfield in front of the board, where tall trees keep
│   │                  # FOREST_GAP from the front lane; tall/broad/slim pine variants,
│   │                  # seeded per-tree MultiMesh tint variation),
│   │                  # tree_fire_3d.gd (presentation-only: ProjectileProxies3D's
│   │                  # flame_landed sets scattered trees in the blast alight — flames,
│   │                  # smoke, flicker light, ember crowns, limited spread to adjacent
│   │                  # groves — then the husk chars and, after 60s, greens back to life
│   │                  # by 80s; state keyed by cell via TerrainDetail3D.tree_slots and
│   │                  # re-applied on chunk rebuilds),
│   │                  # code-health splits: terrain_palette_3d.gd (TerrainPalette3D — the
│   │                  # per-cell color recipes Terrain3D delegates to), mine_portal_model_3d.gd
│   │                  # (MinePortalModel3D — the procedural mine-entry portal),
│   │                  # event_telegraphs_3d.gd (EventTelegraphs3D — lava-rise shimmer +
│   │                  # cave-in zone, ticked by EventProxies3D, whose old field names stay
│   │                  # as read-through properties),
│   │                  # rock_mesher_3d.gd (RockMesher3D: Terrain3D's carved-rock
│   │                  # builder — domed block tops, two-band bulging walls with a
│   │                  # splayed foot, smoothed normals, corner_occlusion() for the
│   │                  # excavated-floor AO fans), wall_model_3d.gd (masonry wall
│   │                  # posts — plinth, staggered courses, crenellated cap, team
│   │                  # banner, snow — and crenellated chain rails; one rail mesh per
│   │                  # side stays the WallLinks child the chain tests measure),
│   │                  # lantern_model_3d.gd (procedural caged lamp: iron cage around
│   │                  # a small warm glass "Head" + an additive halo parented to the
│   │                  # light, so the glow hides with it; underground lamps sit on a
│   │                  # short stake below the rock tops; also the portal lamp),
│   │                  # map_theme_3d.gd (MapTheme3D: five purely cosmetic map
│   │                  # themes — Frostpine Pass default, Glacier Shelf, Ashfall
│   │                  # Barrens, Thawed Tundra, Aurora Night — overriding the themed
│   │                  # palette keys snow/snow_shadow/compacted_snow/night/pine, dune
│   │                  # troughs and the overcast mood; readers call
│   │                  # MapTheme3D.color(key); the shell resolves
│   │                  # GameManager.map_theme_request in _enter_tree, "random"
│   │                  # following a pinned map seed; the menu pick persists as
│   │                  # SettingsManager [video] map_theme; MapTheme3D.cover() themes the
│   │                  # snow on the mine portal and wall rails, swatch_texture() feeds the
│   │                  # menu dropdown icons, theme_snow_overlay_3d.gd (ThemeSnowOverlay3D) adds a next_pass on imported textured structure bodies that repaints their baked-in white snow texels — the keep roof — in the theme cover tone, and theme_ambience_3d.gd (ThemeAmbience3D)
│   │                  # supplies calm-weather ambient air per theme — flurries, ice glints,
│   │                  # ash, seed fluff, aurora motes — plus themed storm tints, rain on the
│   │                  # tundra; the minimap's surface strip follows the theme and draws
│   │                  # unexplored cells as a flat unknown tone),
│   │                  # batch-2 dunes/fog: height_field.gd shapes wind-sculpted transverse
│   │                  # dunes (windward ramp + slip face, warped crests), terrain_3d.gd adds
│   │                  # a ridged wind-ripple normal map and crest/trough tints, fog_3d.gd
│   │                  # draws lit billows and turns remembered surface into thin mist,
│   │                  # lighting_3d.gd adds aerial perspective/sun scatter/height fog, and
│   │                  # backdrop_3d.gd drifts ValleyMist strips (the generated crate prop is
│   │                  # no longer scattered — its merged surfaces shade black),
│   │                  # plus the 3D-rework Phase 1 feedback layer:
│   │                  # presentation_3d.gd (3D-shell detection + 2D->3D conversion
│   │                  # for sim-side spawn points), flat_geo_3d.gd (shared unshaded
│   │                  # ring/disc meshes + materials), selection_rings_3d.gd
│   │                  # (MultiMesh selection + hover ground rings),
│   │                  # projectile_proxies_3d.gd (per-frame projectile reconcile
│   │                  # into pooled glowing tracers), order_marker_3d.gd +
│   │                  # damage_popup_3d.gd (3D equivalents the sim spawns when the
│   │                  # shell is current_scene), range_disc_3d.gd (selected-tower
│   │                  # range disc + build-ghost range/vision disc),
│   │                  # build_ghost_3d.gd (translucent 3D placement preview at
│   │                  # the snapped cell, centered in the disc, with the green/red
│   │                  # validity tint — the 2D GhostVisual sprite is skipped while
│   │                  # the shell runs because it would draw in the sim's stale
│   │                  # 2D camera space, offset from the cursor's ground point),
│   │                  # plus the 3D-rework Phase 5 effects & telegraphs layer:
│   │                  # event_proxies_3d.gd (per-frame reconcile of the sim's
│   │                  # meteors into falling streaks + impact rings, burning-ground
│   │                  # patches into scorch decals with pulsing danger rings —
│   │                  # decal lifetime/extinguish read from sim burn state, never
│   │                  # tracked separately — plus the lava-rise warning shimmer
│   │                  # MultiMesh over the cells the wave profile will flood and
│   │                  # the cave-in warning's 3x3 shadow zone + dust trickle),
│   │                  # telegraph_3d.gd (pooled red dashed arcs from the attacker
│   │                  # group's centroid to the target on explicit attack orders;
│   │                  # player_commands.gd spawns them via the same
│   │                  # Presentation3D branch as the order markers), the eruption
│   │                  # warning presence (lighting_3d.gd pulses the sun toward the
│   │                  # eruption cast on a beat, effects_3d.gd ramps ember density
│   │                  # over the warning, main_3d.gd rumbles the rig on the
│   │                  # WeatherManager warning/start signals), and the emission
│   │                  # hierarchy retune (telegraphs 3.2 > tracers 2.2-2.6 >
│   │                  # ambient lava/lanterns 0.7-1.8 > decorative embers 0.9),
│   │                  # plus the underground overhaul (2026-12): terrain_3d.gd extrudes
│   │                  # undug cells to Presentation3D.ROCK_HEIGHT with sloped walls toward
│   │                  # open cells (cells the player's fog has never seen always count as
│   │                  # solid, so relief cannot reveal a tunnel; floors stay at 0 where
│   │                  # units stand; world_height_at() answers both levels while the
│   │                  # underground view is up), per-layer rock colors in
│   │                  # ArtStyle3D.STRATA, mine_lights_3d.gd (shaft lamp + pooled crew
│   │                  # headlamps, 0/5/12 by preset), depth_ruler.gd (L1-L7 ruler with
│   │                  # lock reasons and the mining-limit line). The mine entry is a
│   │                  # procedural timber portal (surface-only; mine_headframe.glb is no
│   │                  # longer used) and ladders are underground-only; climbers change
│   │                  # layer at the crust,
│   │                  # plus fog_3d.gd (R6 opaque #10141C unexplored void,
│   │                  # surface pass: big, soft, low-contrast billows of drifting low
│   │                  # cloud (broad domain-warped fbm, gently sun-lit; sin-free hash —
│   │                  # the old sin hash drew blocks on the GPU), a blurred-opacity gloom
│   │                  # that creeps a cell or two into vision (max() — never thins
│   │                  # hidden cells), dimmer overcast mood + gloom grade;
│   │                  # lantern_flicker_3d.gd wobbles lamp energy (off under reduced
│   │                  # flash), surface lamps get a warm ground pool, and remembered
│   │                  # enemy lamps go dark;
│   │                  # deep-rock remembered shadow, corner-averaged RGBA quads;
│   │                  # edge-only shader drift never reduces hidden opacity; during a snowstorm
│   │                  # the surface bank eases (storm_blend) into a grey-white wind-streaked
│   │                  # whiteout tinted by the theme hue — colors only, opacity unchanged;
│   │                  # underground lanterns add warm OmniLights + static radial
│   │                  # ground pools at the sim vision radius, hidden by fog and
│   │                  # construction state; first central-wall breach triggers
│   │                  # one-shot dust/crack feedback + minimal camera nudge),
│   │                  # cave_detail_3d.gd (CaveDetail3D: called from TerrainDetail3D's
│   │                  # underground pass — glowing fungus at tunnel wall feet, sparse
│   │                  # shallow / commoner deep / thick in opened caves, stalactites off
│   │                  # rock lips, stalagmites on opened cave floors, and opened-cave
│   │                  # treasure drawn as amber cache / violet gem clusters; logged as
│   │                  # fungus/dripstone/cache/gem in underground_log),
│   │                  # cave_ambience_3d.gd (CaveAmbience3D: fog-honest colored glow
│   │                  # lights over opened caves, falling water drips around the focus,
│   │                  # tremor dust fall, and AudioManager.set_cave_depth() for the
│   │                  # depth hum — all underground view only),
│   │                  # ghost_layer_3d.gd (ghost-surface x-ray: while underground,
│   │                  # a frozen translucent hologram of the surface band — fog-known
│   │                  # cells + team-colored structure marks as they stood at the
│   │                  # Tab switch; hidden cells stay empty so it never leaks
│   │                  # unexplored information)
│   └── world/         # grid_world.gd + helper modules (incl. grid_caves.gd), building.gd, mine_entry.gd,
│                      # ladder.gd, lantern.gd, tower.gd, wall_segment.gd, trap.gd
├── tests/             # GUT test suite (one script per topic; wave_helpers.gd and match_fixture.gd are shared helpers)
├── tools/             # export_all.sh, serve_web.py, gen_engineer_sprites.gd,
│                      # gen_crawler_sprites.gd, gen_unit_glbs.py (R7 deterministic
│                      # sculpted/textured unit GLBs), gen_prop_glbs.py
│                      # (plan 06 deterministic prop GLBs — boulder/pine/stump/crate,
│                      # the surface-scatter dressing for plan 07),
│                      # import_kit_props.py (plan 09 curated glTF/GLB -> embedded,
│                      # ground-normalized kit props; --validate-only checks static
│                      # kit props, skeletal rigs stay with curate_skeletal_units.py),
│                      # curate_skeletal_units.py
│                      # (plan 10 native KayKit rigs, clips, hand tools, in-place /
│                      # triangle validation; models/packs/SOURCES.md holds exact
│                      # licenses, source/final hashes, and clip provenance),
│                      # check_model_budgets.sh
│                      # (R4/R7 GLB tri/texture budget gate vs
│                      # models/model_manifest.json), resize_glb_textures.py
│                      # (downscales embedded GLB textures to the 2048² cap)
├── .githooks/         # pre-push release hook
└── improvements/      # revamp.md + new sprites
```

**Implemented revamp phases:** Phase 1 (Fog of War & lanterns), Phase 2 (factions), Phase 3 (towers & walls), Phase 4 (dynamic terrain: lava rising, cave-ins, ore depletion), Phase 5 (weather: snowstorms), Phase 6 (tech-tree overhaul: mutually-exclusive research branches, respec, traps, burning ground), Phase 7 (UI & menu updates: faction-select glow + themed particles, enemy-faction "???" top-bar indicator + identified popup, radial build menu, red weather warning), Phase 8 (AI refactor: AIBeliefSystem autoload, faction scouting, AI lantern placement, weather/lava responses, faction-specific strategies), Phase 9 (volcano weather event: background volcano, eruption warnings, meteors, burn patches, snowstorm extinguishing, lava-time acceleration).

## Runtime architecture

> **3D conversion branch (`feat/3d-conversion`):** the main menu's Play
> flow loads `scenes/main_3d.tscn` by default (the only menu change;
> `run/main_scene` stays `scenes/ui/main_menu.tscn`). The entry point is a
> persisted user setting — `SettingsManager`'s `[video] play_mode`,
> `"3d"` (default) or `"2d"` (legacy: Play loads `main.tscn` directly, and
> since desktop rendering switched to `forward_plus` for the 3D port, a
> 2D-legacy desktop run renders through `forward_plus`; the web/mobile
> overrides keep `gl_compatibility`). Play also sets a world-profile
> launch intent — `GameManager.world_profile_request` (`"wide"`/`"legacy"`,
> preserved by `GameManager.reset()`) — which `scripts/world/main.gd`'s
> `_enter_tree` resolves into a `MapDefinition` (plan 14): `"3d"` keeps the
> wide 141×32 mountain valley (roads/regions, cell-centered mines at
> `(±50,-16)`, camera `(-1744,-496)` over the player half; real matches roll
> the HQ/mine placement from the seed — see `MapDefinition.randomized`), while `"2d"` swaps in
> `scripts/resources/maps/legacy.tres` — the `main`-branch world: 81
> columns, a single surface row, bases at `x=±30`, corner-origin mines at
> `x=±15` on row 0, camera `(0,-150)`, and no road/region dressing. The
> profile is applied to the `GridWorld` bounds statics before any child
> `_ready`; same-seed ore layouts are deterministic only within one
> profile (a legacy seed replays the legacy board, not the wide one). The
> legacy board has no forest and so no timber: `EconomyManager.has_timber()`
> is false there, the timber calls use the gold wallet, the HUD leaves out
> everything about wood, and the AI saves gold for structures. Ask it before
> adding anything that needs wood. The Node3D
> shell mounts the untouched `scenes/main.tscn` sim at `/root/Main` (so
> every hard-coded path keeps working), hides its CanvasItem layers, and
> renders the 3D presentation in `scenes/world_3d.tscn` (chunked terrain
> projected from `GridWorld._cells`, plus unit/structure proxies mirroring
> the live sim, sim → render only). Phase 2 (art pass, see
> roadmap/3d-conversion/phase-2-art-pass.md + style-guide.md) replaced the
> placeholder stand-ins with procedural flat-shaded low-poly models
> (unit_model_3d.gd; structure models with damage states, faction-reveal
> accents, lantern OmniLight tiers), sculpted terrain with an emissive lava
> pass and storm snow cover, weather-reactive lighting (lighting_3d.gd),
> particle effects (effects_3d.gd), camera shake, and Potato/Standard/Fancy
> quality presets (ArtStyle3D.apply_quality()). 3D-rework Phase 3
> (roadmap/3d-rework/) relit the terrain (lit vertex-color albedo receiving
> mood light, sun shadows, and fog) and added the post stack: ACES
> tonemapping at every preset, emissive bloom on Standard+, depth fog at all
> tiers, and SSAO on Fancy (Lighting3D.apply_quality_settings()).
> The shell stays
> `current_scene` and
> frees the root-mounted sim in `_exit_tree`, so Play Again / Quit to Menu
> work unchanged. The HUD CanvasLayer and all input handling stay on the
> 2D sim, except its clipped 2D WeatherOverlay, which is disabled because the
> 3D shell provides full-depth weather; the 3D camera rig follows
> `PlayerController.view_mode_changed` for Tab. Visual-revamp R5 tweens the
> rig in 0.25s between the 55deg surface perspective and 68deg underground
> view (equal slant distance at every pitch, separate zoom remembered per layer), caps underground dolly at 10 (surface stays 3-16), and exposes
> `pose_camera()` for deterministic harness shots. 3D-rework Phase 1 (roadmap/3d-rework/) added the combat-feedback
> layer: MultiMesh selection/hover ground rings (selection_rings_3d.gd),
> pooled glowing projectile tracers (projectile_proxies_3d.gd), HP bars that
> also show on selection (unit_proxy_3d.gd), terrain-projected order markers
> and billboarded damage popups (order_marker_3d.gd / damage_popup_3d.gd —
> the sim spawn points branch to them via Presentation3D.shell() when the
> shell is `current_scene`, keeping the 2D path for standalone main.tscn and
> tests), and gold range discs for the selected tower and the build-ghost
> preview (range_disc_3d.gd). 3D-rework Phase 2 (roadmap/3d-rework/) reframed
> the camera and scale: a 45deg FOV (same for all quality presets), a retuned
> dolly range (start 12, clamped 3-16) that keeps a scaled humanoid ~30 px
> at 1080p while max zoom-out still covers a player's half, zoom-to-cursor
> wheel zoom (the rig ray-marches the sculpted terrain via
> `Terrain3D.world_height_at()` and glides the focus toward the cursor's
> ground point), and a proxy-root scale-up — units 1.4x, structures 1.08x so a
> wall still fits its cell (ladders unscaled) — with HP bars, selection-ring
> radii, and the tower range disc counter-scaled to world units. 3D-rework
> Phase 4 (roadmap/3d-rework/) retuned the palette onto a luminance ladder
> (terrain darkest, units brightest): value-lifted team colors routed through
> `ArtStyle3D.team_color()` with a live colorblind swap (enemy scarlet ->
> ember orange; the shell rebuilds all entity proxies on the settings
> signal), a sky-side rim on unit/structure materials, Brute's accent moved
> from red to ember `#EE6B1C` (2D `menu_color`/`COLOR_BRUTE` match),
> darkened/cooled underground dirt and rock, and a full-strength snow-cover
> lerp so storms visibly whiten the board. 3D-rework Phase 5
> (roadmap/3d-rework/) added the effects & telegraph layer: meteors and
> burning-ground patches mirrored into 3D (event_proxies_3d.gd — falling
> emissive streaks, expanding impact rings at the sim's damage radius, and
> scorch decals whose pulse/fade/extinguish read the sim's burn state), an
> eruption-warning presence (a sun pulse in lighting_3d.gd, an ember density
> ramp in effects_3d.gd, and a rig rumble on the WeatherManager warning/start
> signals), event-zone telegraphs (lava-rise shimmer over exactly the cells
> the wave profile will flood, cave-in 3x3 shadow zone + dust trickle), red
> attack-order telegraph arcs (telegraph_3d.gd, spawned from
> player_commands.gd via the Presentation3D branch like the order markers),
> and an emission-energy retune so telegraphs are the brightest emissive
> class. On `main`,
> Play loads `scenes/main.tscn` directly.

`scenes/ui/main_menu.tscn` is the main scene on `main` (`project.godot` → `application/run/main_scene`). The faction screen's side picker (2, 3 or 4 sides; 3D play and first person, not endless) asks for the round map with three or more. Its Play flow requests the world profile first (a change in the number of sides resets every manager), sets `GameManager.difficulty` and the opt-in `GameManager.adaptive_difficulty`, stores the player's faction pick, rolls a random enemy faction, and loads `scenes/main.tscn`. The root `scripts/world/main.gd` resolves the world profile from `GameManager.world_profile_request` (`"legacy"` → `scripts/resources/maps/legacy.tres`, `"round"` → a `RoundMap` rolled from the map seed, plus a keep, mine entrance and commander for every side after the second from `_add_side()`, otherwise the exported/default wide resource), applies it via `GridWorld.apply_world_profile()`, applies the resource's `camera_start` to the Camera2D, and applies the base/mine markers from that `MapDefinition` in `_enter_tree`, before child initialization. On the wide board (the mountain valley, 141×32) the authored layout puts bases at `(±60,-13)` and mine entrances at `(±50,-16)`; the main menu's Play flow sets the launch intent `GameManager.random_layout_request`, and `main.gd` then swaps in `MapDefinition.randomized(seed)` — each side's HQ lands 10–24 columns in from its edge on any row clear of the mountains, and its mine entrance 7–16 cells from the HQ in any direction (ahead, behind, above or below), always on its own side; a pinned map seed replays the layout, and tests/captures keep the authored layout unless they opt in (`--random-layout` in the capture driver). The deposit point and unit spawn use the base's middle lane via `building._front_row_world_y()`, and the base keeps an underground-only vision source at row −2 so the crew's starting patch below stays revealed) with cell-centered mine entrances; the legacy profile uses bases at `x=±30` with corner-origin mines at `x=±15` on row 0. The wide resource also carries visual-only front-road/mine-spur rectangles and the western-pinewood/eastern-rockfield prop regions (in the backyard strips behind the bases) (the legacy resource carries none). The scene contains:

- `World/VolcanoBackground` — decorative volcano sprite.
- `World/GridWorld` — procedural map, A*, fog of war, rendering.
- `World/PlayerBuilding` / `World/EnemyBuilding` — bases.
- `World/PlayerMineEntry` / `World/EnemyMineEntry` — mine shafts.
- `World/Ladders` — runtime container for ladder nodes.
- `Camera2D` — player camera (pan/zoom handled by `PlayerController`).
- `Units` / `Projectiles` / `Structures` — runtime containers.
- `PlayerController` / `AIController` — input and AI.
- `UI/HUD` — top/bottom bars, queue panel, pause/build menus, game-over panel.
- `DebugOverlay` — runtime debug overlay.

Autoloads (load order from `project.godot`): `Constants`, `GameManager`, `FactionManager`, `EconomyManager`, `ResearchManager`, `DebugLog`, `AudioManager`, `SettingsManager`, `WeatherManager`, `AIBeliefSystem`, `MatchStats`.

## Code organization

### `scripts/autoload/`

Global singletons. All hold per-match state that survives scene reloads; `hud.gd` resets them on Play Again / Quit to Menu.

- `constants.gd` — balance numbers, costs, train times, upgrade tables, vision/fog constants, dynamic-terrain event tuning (`LAVA_*`/`CAVEIN_*`/`MAGMA_*`/`ORE_*`), weather tuning (`SNOWSTORM_*`), volcano tuning (`VOLCANO_*`), research branch tree (`RESEARCH_TECHS`) and branch-effect tuning, input action `StringName`s. Source of truth for all numeric balance.
- `game_manager.gd` — `Team`/`Difficulty` enums (Easy, Normal, Hard, Nightmare, Godly), team colors, difficulty modifiers, game speed (per match: `reset()` puts it back to 1×), match timer, win/loss, soft pause. Rolls the AI's per-match opener (`AI_OPENERS`: balanced/rush/boom/turtle, faction-weighted) which shifts wave thresholds, the miner quota, and build order. Adaptive difficulty smoothing (opt-in via `adaptive_difficulty`, main-menu checkbox): a mid-match `_difficulty_offset` (±1 tier steps) interpolates the numeric difficulty modifiers between adjacent `DIFFICULTY_MODIFIERS` rows (the integer smarts tier is lerped between the rows and rounded, so smoothing between Easy and Normal passes through tier 1), nudged by the AI's smoothing evaluator. Holds the map seed state (`map_seed`/`map_seed_locked`): a user-pinned seed replays the same map on Play Again; an unlocked one re-rolls per match. Also holds the world-profile launch intent (`world_profile_request`: `"wide"` default / `"legacy"` / `"round"`, which also decides `teams`) set by the main menu's Play flow and the capture driver before the scene changes — it is launch intent rather than match state, so `reset()` preserves it and the GUT suite stays on the wide board by default. `hit_stop(scale, duration_sec)` drops `Engine.time_scale` briefly for signature impacts (Brute dragon Crush), mirroring the win slow-mo's wall-clock pattern with a separate timer: it yields to the win slow-mo entirely, earliest expiry wins among stacked hit-stops, and it skips under the reduced-motion accessibility setting.
- `faction_manager.gd` — faction picks (Arcane, Brute, Industrial, Wild), hidden-faction identification, faction-modified costs and starting bonuses.
- `economy_manager.gd` — coin, population, miner/fighter upgrade levels, units trained, coin mined. Baseline income: both teams trickle `BASELINE_INCOME_COIN` every `BASELINE_INCOME_INTERVAL` from match start, no eligibility gates (AI scaled by the difficulty coin multiplier). Welfare trickle: a team with zero living miners and not enough coin to buy one gains `WELFARE_COIN` every `WELFARE_INTERVAL` (same AI scaling), so a wiped economy can always re-staff.
- `research_manager.gd` — timed branch research tree: mutually-exclusive tiers, one-time 500g respec, active research slot with queue, Ore Sonar scan.
- `audio_manager.gd` — SFX and ambience: recorded CC0 samples from `frost_mines_assets/audio` (Kenney + OpenGameArt, provenance in its SOURCES.md; all ambience beds — wind, drips, storm wind, combat drums, volcano rumble — are recorded loops; a synthesized cave-hum drone swells and drops in pitch with `set_cave_depth()` while the 3D underground view is up, silent on the surface) over synthesized fallbacks, plus dynamic music: a combat percussion loop fades in with `combat_intensity` (pulsed by `UnitCombat.take_damage` whenever the player team is involved; decays over ~4.5s) while the calm wind/drips layers thin under snowstorms and volcano eruptions. Weather state is polled (`WeatherManager.is_snowstorm_active()`/`is_volcano_active()`) because AudioManager's `_ready` runs before the WeatherManager singleton exists. Fast-forward smoothing: fades and the combat decay run on real time (`_tick_music`, never the time-scaled delta); `play()` drops repeats of one sound closer than `_MIN_GAP_MSEC` real ms (× game speed, capped at `_GAP_SPEED_CAP`), ducks one-shots `_SPEED_DUCK_DB_PER_DOUBLING` dB per speed doubling above 1x, and takes an idle pool voice before stealing the longest-playing one.
- `settings_manager.gd` — window resolution persistence (desktop only — not web or mobile), touch scheme (`[controls] touch_controls`: auto/on/off, read via `PlatformInfo`), UI scale defaulting to `PlatformInfo.default_ui_scale()` (1.35 on phones), SFX bus volume (all platforms), graphics-quality override for the 3D presets (`[video] graphics_quality`: auto/potato/standard/fancy; the 3D shell applies it at startup and live via `setting_changed`), play-mode pick (`[video] play_mode`: "3d" default / "2d" legacy, validated on read), accessibility preferences (UI scale, colorblind palette, reduced motion/flash, tutorial-hint state), and remappable key bindings (`[input]` section), all in `user://settings.cfg`. Emits `setting_changed(what: StringName)` so live UI (HUD scale, camera shake, palettes) reacts without polling. `apply_saved_bindings()` rebuilds InputMap key events at startup (mouse buttons are never remapped).
- `weather_manager.gd` — snowstorms + volcano eruptions: independent game-time state machines, scheduling/damage/duration scaled by difficulty. Random scheduling can be disabled via `WeatherManager.set_weather_events_enabled(false)` and `WeatherManager.set_volcano_events_enabled(false)` (tests force events instead).
- `ai_belief_system.gd` — per-team belief maps (cells/unit sightings/enemy-faction guess) built only from that team's vision; confidence decays on stale intel. Reset per match via `AIBeliefSystem.reset()`.
- `match_stats.gd` — per-match stats recording: units lost (hooked from `Unit._die`), damage dealt (hooked from unit `take_damage`, credited to the attacker's team), and a 5s coin/population/base-HP timeline (relative to match start, with a t=0 baseline and a match-end point). `build_summary()` also records each team's max completed research tier (`player_max_tier`/`enemy_max_tier`) for post-game coaching hints. Reset per match from `hud._ready` (metadata: difficulty/factions/opener captured there); on `GameManager.game_over` it finalizes `last_summary` for the game-over panel and writes a JSON log to `user://match_logs/`.

### `scripts/controllers/`

Controllers are split into thin main classes plus `RefCounted` helper modules.

- `player_controller.gd` — exports, input routing, camera/view state, stance/build mode state; delegates to helpers. Also owns control groups (Ctrl+1-9 assign / Alt+1-9 recall via raw key handling ahead of the action chain), the attack-move arm toggle (`Q`), and the formation mode (`F` cycles line → column → spread, `get_formation_mode()`).
  - `player_selection.gd` — single/box selection and unit/building picking; double-click (or double-tap) a unit selects every living player unit of that type on the same layer (`select_same_type`, Shift adds).
  - `player_commands.gd` — right-click command resolution, train/upgrade/kill callbacks, stance/rally application, attack-move orders, and the expanding-ring order markers (blue move / red attack / gold mining) spawned per accepted order. Screen→world mapping (`_screen_to_world`) routes through the 3D rig's camera ray (`Presentation3D.shell()._terrain_point_at`) when the main_3d shell runs — the hidden 2D Camera2D no longer tracks the rig — and falls back to the 2D canvas transform standalone. Shift+right-click queues context orders (move / attack unit / attack building / attack structure / mine / breach) onto each unit's `_order_queue` (one pops per IDLE tick, before any idle handler); plain orders, `stop()`, and `kill()` clear the queue via `_clear_target`. Group formations (`_formation_destinations`): plain move/attack-move orders to 3+ fighters spread destinations by the current mode — line (perpendicular to the group's march direction), column (single file), spread (grid) — snapped to walkable, non-overlapping slots; queued orders always use exact clicked positions. With the base selected (or "Set Spawn" armed) a click goes to `set_rally_at` instead.
  - `player_touch.gd` — `PlayerTouch`, the phone/tablet scheme (on when `PlatformInfo.touch_controls_enabled()`): tap own unit/structure selects, tap elsewhere orders the selection (`_issue_command`), one-finger drag pans, two fingers pinch-zoom/pan, long-press then drag box-selects (long-press release clears). `PlayerController._handle_touch_input` feeds it raw `InputEventScreenTouch/Drag` and drops the emulated mouse copy while idle; armed modes (build/rally/spawn/attack-move) and possession keep the emulated left-click, so a tap places/orders there. The GUI passes raw touches through even over buttons, so `gui_control_at()` hit-tests visible interactive Controls before a finger counts. Camera moves go through `PlayerController.touch_pan/touch_zoom` → `main_3d.gd` `touch_pan/touch_zoom` (ground point stays under the finger) or the 2D camera; edge-pan is off under touch. Android Back maps to `PlayerController.toggle_pause()` (`quit_on_go_back` is off; the main menu steps back, then quits).
  - `player_camera.gd` — zoom, pan, surface/underground view bookmarks, screen shake.
  - `player_possession.gd` — "play as a unit" (`V`, `possess_unit`): takes direct control of one selected player unit (miner/fighter/engineer/crawler/pigeon). Sets `Unit.possessed` so idle AI handlers skip the unit; the camera-pan keys steer it (short lookahead `move_to`; an underground miner walking into rock digs it; pigeons fly via `Unit.possess_dir` → `UnitPigeon.steer`), Space strikes the nearest visible enemy in reach (a miner swings at the rock it faces), left-click issues normal context commands, V/Esc releases, death auto-releases. Both cameras follow the possessed unit; the HUD shows a "Take Control" CommandRow toggle and a "Playing as X" banner with an HP bar.
  - `player_build_placement.gd` — lantern/tower/wall/trap placement ghost and validation; a cursor-side `PlacementHint` (scripts/ui/placement_hint.gd) names the invalid reason while hovering, and wall mode drags lines via `player_wall_drag.gd` (`PlayerWallDrag`: press anchors, a straight run previews with per-cell 3D ghosts and an "N walls · Cg" hint, release places every valid cell; wall mode stays armed after each placement until right-click/Esc/touch Cancel, so lines can be laid click after click); towers and lanterns show a gold range/vision disc while placing (tower range includes research bonuses). Walls/traps/surface lanterns reject base footprints and the mine-entry mouth (`_reserved_cell_error`), the ghost turns red when the structure is unaffordable (`_structure_cost` is shared with the click path), and Shift-click keeps the ghost armed for runs of walls.
- `endless_director.gd` — Endless mode (main-menu "Endless Mode" button → `GameManager.endless_mode`, survives `reset()` like difficulty). `main.gd._ready` adds it as `Main/EndlessDirector`. Grace period (`ENDLESS_GRACE_SEC`, 5 min): `GameManager.endless_grace_active` makes `AIController._process` run only economy/mining/base defense (no waves, raids, scouting, harassment), and random weather/volcano/terrain events are held (restored afterwards and on exit). Then escalating waves (`wave_size`/`wave_interval`/`wave_composition`, `ENDLESS_*` tuning, stat scaling per wave, `ENDLESS_MAX_LIVE` cap) spawn at the enemy base, tagged `endless_raiders`, and march on the player's base alongside the normal AI. The enemy building is `invulnerable`; `GameManager.endless_survived`/`endless_wave` feed the HUD's "ENDLESS · Survived · Wave" pill and the game-over "SURVIVED m:ss" panel; the best run per difficulty persists via `SettingsManager.get/set_endless_best` (`[endless]` section).
- `ai_controller.gd` — tick fields, aggression state, scout memory; delegates to helpers.
  - `ai_economy.gd` — economy decisions, training (faction-flavored army mix, miner/fighter interleave so the army grows in parallel with the crew), upgrades (miner upgrades wait for a crew of `ENEMY_MINER_UPGRADE_MIN_CREW`), research (faction branch preferences), miner culling. Spending follows a save-goal build order (`_current_save_goal`): one purchase at a time — first lantern → L2 miners → first tower (turtle leads with the tower; rush never saves for one) — and fighter spending holds while a goal is active, with two exemptions: miner training (miners fund the save) and a skeleton standing army of `ENEMY_DESPERATE_WAVE_SIZE` fighters (raid/defense minimum, so the AI never techs naked). With no goal active, fighter upgrades/research/2nd+ structures buy organically from surplus. Engineer maintenance (`_try_train_engineer`): a surplus hire — never a save goal, never while one is active — when an own structure sits below `ENEMY_ENGINEER_DAMAGE_FRACTION` of max HP past the repair lockout; gated on the smarts tier (Easy never hires; Hard+ keeps a second engineer once it fields `ENEMY_ENGINEER_SECOND_MIN_STRUCTURES` placeables), and hired engineers need no orders thanks to the idle auto-seek in `unit_repair.gd` (own half of the map only). Crawler guard (`_try_train_crawler`): same surplus rules (never a save goal, never while one is active); smarts-tier gated cap (Easy never, tier 1 keeps one, tier 2+ keeps two — the second doubles as the raider once the wall is breached, Brute fields one extra), and the guard waits for a crew of `ENEMY_CRAWLER_MIN_MINERS` miners.
  - `player_workers.gd` — `PlayerWorkers`, who does what among the player's miners: job counts, +/− moves, "New miners" switch, and tree/camp click resolution. The HUD job panel and right-click orders both go through it.
  - `ai_lumber.gd` — `AILumber`, the commander's timber plan: when and where to build a camp, and how many miners chop (`logger_share` per opener in `GameManager.AI_OPENERS`; none above `ENEMY_TIMBER_PLENTY`). Runs on the mining tick before `ai_mining.gd`, which skips loggers.
  - `ai_mining.gd` — miner task assignment and ore selection (skips miners under shelter orders).
  - `ai_base_defense.gd` — `AIBaseDefense`, the proportional base-defense split: surface enemy fighters (or anything hitting the HQ — never scouts or passing miners) inside `ENEMY_DEFENSE_RADIUS` draw `ceil(count × ENEMY_DEFENSE_RATIO)` defenders (min `ENEMY_DEFENSE_MIN`), taken nearest-to-HQ first from free IDLE/MOVE fighters within `ENEMY_DEFENSE_RECALL_RADIUS` on the own half; the rest of the army keeps its job. Defenders are auto-engaged (midfield leash applies), drop a chase once the target is past `ENEMY_DEFENSE_LEASH` from the HQ, and stand down when the zone clears. Target pick: nearest (tier 0) or wounded-first + distance (tier 1+).
  - `ai_wave_tactics.gd` — `AIWaveTactics` (smarts tier 2+, 1s tactics tick): launched marchers fan out over the surface band to a muster line `ENEMY_WAVE_STAGING_COLS` short of midfield with the base attack queued behind (the tier-4 pincer replaces this); cohesion pacing slows leaders more than `ENEMY_WAVE_REGROUP_GAP` ahead of the wave's rear body (`Unit.march_pace`, reset by any new order); members on the enemy half break off onto known enemy towers within `ENEMY_WAVE_TOWER_RADIUS` (melee also walls within `ENEMY_WAVE_WALL_RADIUS`) and re-queue the base push; idle members on the enemy half re-task instead of walking home; garrisoned/raiding members drop out.
  - `ai_rival.gd` — `AIRival` (three or four sides, 1s tick): whom this commander fights, stored in `GameManager.set_rival()`. Waves, raids, army comparisons and faction guesses all ask `GameManager.rival_of(team)`; anything about home defense must look at all enemies (`enemies_of`). Weights and commitment time are the `RIVAL_*` constants. Starts as a ring so every side has one attacker.
  - `ai_pickets.gd` — `AIPickets`: spreads idle home fighters as stationed sentries, one per lane, on a line `ENEMY_PICKET_DEPTH` of the way to midfield (`ENEMY_PICKET_COUNT` per tier, a `ENEMY_PICKET_HOME_GUARD` stays home) for vision; waves and base defense can take them, the next tick re-posts.
  - `ai_combat.gd` — attack waves, base defense (delegates to `AIBaseDefense`), wall breach. Waves hunt visible enemy field units in range before marching, and peel up to `ENEMY_WAVE_PEEL_FRACTION` of their fighters (ranged first) onto remembered enemy towers, then walls, then lanterns before marching on the base. The combat-predictor veto (smarts tier 2+) lapses when no wave has marched for `ENEMY_WAVE_DESPERATION_DELAY` (difficulty-scaled) or the AI is at the population cap; desperation also drops the launch threshold to `ENEMY_DESPERATE_WAVE_SIZE`, so an out-produced AI always keeps attacking eventually. Surface base-defense targeting skips underground units (crawler raiders are the crawler guard's problem, not the army's).
  - `ai_smart_behaviors.gd` — focus fire, wounded retreat, mine-entry raids (a squad camps the enemy mine entry and ambushes deposit trips), bait, combat predictor (counts remembered enemy towers), wave retreat/recall, post-defense counterattack, aggression.
  - `ai_awareness.gd` — faction scouting (swordsman at 1:00, 30s retry after death) that becomes periodic re-scouting once the faction is identified (tier 2+, skipped while an own pigeon patrols or while defending), defensive lantern placement/upgrades, AI tower placement (mirrors the player-side placement rules; turtle openers build towers first), weather-offense timing (tier 2: strikes on snowstorm start; tier 3+ waits out its own frost march and strikes at snowstorm end; volcano end at tier 2+, via the timing-attack override), snowstorm/volcano miner recall to the mine entry/base and lava evacuation (signal-driven; sheltered miners hold via `unit.shelter_in_place`).
  - `ai_crawlers.gd` — underground crawler guard/defense/raiding on a 1s tick (smarts tier 1+). Defense: visible enemy units underground on the own half, or underground miners taking damage (the 3s incoming-DPS window catches unseen attackers), trigger miner shelter orders (`shelter_in_place` + hold at the ladder bottom, released on all-clear) while the crawler guard converges on the intruder. Both triggers are combat-only: the threat scan ignores units that can't fight (a wandering enemy miner without Brute Fight Back doesn't count), and environmental damage (cave-ins/lava) never enters `Unit._damage_log`, so rockfalls don't panic the crew. Offense (tier 2+, no home threat, wall breached, army not defending): all but one crawler raid the enemy mine — hunt visible enemy miners, else march on the enemy mine entry — pulling home when visibly outnumbered underground or wounded, with an `ENEMY_CRAWLER_RAID_INTERVAL` re-launch cooldown.
  - `ai_elite_tactics.gd` — `AIEliteTactics`: what Hard/Nightmare/Godly (smarts tiers 3/4/5) do beyond rate multipliers. Tier 3 (Hard, tactical): +`ELITE_RAID_SIZE_BONUS` mine-raid squad, harassment every `ELITE_HARASS_INTERVAL_MULT` of the base interval, storm strikes timed for the storm's end. Tier 4 (Nightmare, coordinated): focus fire weighted by `ELITE_FOCUS_PRIORITY` (casters/engineers/archers first) and pincer waves — 6+ marchers split onto flank lanes `ELITE_PINCER_LANE_ROWS` off the target row before the queued base attack. Tier 5 (Godly, relentless): `stream_reinforcements()` feeds idle home fighters (beyond a `ELITE_REINFORCE_HOME_GUARD`) into a live wave, and faction rescouting runs at `ELITE_RESCOUT_INTERVAL_MULT`. Static helpers are read by ai_smart_behaviors/ai_combat/ai_awareness; tiers below 3 keep their old behavior.
  - `ai_difficulty_smoothing.gd` — adaptive difficulty (opt-in `GameManager.adaptive_difficulty`, bidirectional rubber band): on a `SMOOTHING_EVAL_INTERVAL` tick past a `SMOOTHING_GRACE_TIME` grace, scores army (own live fighters vs the fog-honest believed enemy army), economy (the aggression tick's income-rate samples), and own base HP; a ≥ `SMOOTHING_SIGNAL_MIN`-of-3 verdict feeds a hysteresis streak that nudges `GameManager.nudge_difficulty()` one `SMOOTHING_STEP` per eval — clearly ahead eases toward easier tiers, clearly behind toughens toward harder ones. `GameManager` interpolates the numeric modifiers between adjacent tier rows (smarts lerps and rounds, passing through tier 1 between Easy and Normal).

### `scripts/first_person/`

First-person mode (main-menu "First Person" button → `GameManager.first_person_mode`, survives `reset()` like `endless_mode`; always the wide map and the 3D shell). Design notes and measured balance: `roadmap/first-person/README.md`.

- `first_person_director.gd` — `Main/FirstPersonDirector`, added by `main.gd`. Owns the second commander (`AIController` with `team = PLAYER`), the war clock and the player's career: `purse`, `owned` classes, `pick_level`, deposits, armory (`choose_class`, `buy_pick`, `buy_gear`: per-class weapon/armor levels in `gear`, `Constants.FP_GEAR`), death and respawn, radio lines. `next_pick_price()` can be 0 because the commander pays (`commander_pays_pick()`); ask `has_best_pick()` for "nothing left to buy". Runs without the 3D shell, so tests and simulations use it directly.
- `avatar_controller.gd` — `AvatarController`, the player's body in the sim: collision and sliding, `primary()` / `secondary()`, target finding, digging. No camera or keyboard code. The body is a normal `Unit` with `avatar = true`: it is in `"units"` and `"fp_avatar"` but **not** in the `"player"` group, so no commander can order or count it, and it has no state machine.
- `war_clock.gd` — `WarClock`, the five phases (`Constants.FP_WAR_*`) that force an ending. `FP_WAR_KEEP_FLOOR` is the health a keep cannot be beaten below before open war. The level lives in `GameManager.war_level`; level 0 is neutral. AI helpers and `building.gd` read it from there. Code that scales "the AI's" rates must ask `GameManager.is_ai_team(team)`, not `team == ENEMY`.
- `first_person_view.gd`, `view_model_3d.gd`, `ore_faces_3d.gd` — camera, input, hands, and gold on the tunnel walls. Exist only under the 3D shell. `main_3d.gd` asks `drives_camera()` each frame and falls back to the battlefield rig while the player is down.
- `first_person_hud.gd`, `first_person_reticle.gd` — HUD on CanvasLayer 0. The RTS HUD stays alive underneath (it owns pause and results) and its other panels are hidden each frame.
- `Presentation3D.rock_height` replaces the `ROCK_HEIGHT` constant for anything that sits on or beside rock: tunnels are taller in this mode.
- Tools: `tools/war_sim/run.sh "<seeds>" [jobs] [--player] [--difficulty n] [--factions a:b] [--openers a:b] [--timeline] [--round|--four]` plays full matches headless and prints results (`--round`: three commanders, `--four`: four); `godot --headless --path . res://tools/round_map_check.tscn -- [first seed] [count] [sides]` measures the round map's fairness rule; `tools/capture/first_person_capture.tscn` takes screenshots (`--round` for three sides, `--four` for four).

### `scripts/world/`

- `main.gd` — root gameplay-scene setup; resolves the world profile (`GameManager.world_profile_request` → `MapDefinition`, applied through `GridWorld.apply_world_profile()`) and the base/mine/camera layout before child `_ready` methods, so footprints, shafts, ladders, and camera bookmarks all use the same profile.
- `grid_world.gd` — `Cell` inner class, `CellType` enum, signals, grid/A* state, fog maps; delegates to helpers. `X_MIN`/`X_MAX`/`SURFACE_ROWS`/`SURFACE_TOP` are match-scoped statics (wide defaults from `Constants`) that `apply_world_profile(definition)` re-assigns atomically per match — never write them individually. The wide surface is a 141-column multi-row battlefield band (`x ∈ [-70,70]`), not a single row: `SURFACE_ROWS` (32) rows span `y ∈ [SURFACE_TOP, Y_MIN]` = `[-31, 0]`, and a seeded, irregular mountain outline (`valley_mask.gd`, `ValleyMask.build`) turns the back rows, both sides and rounded back corners into unwalkable WALL cells (`GridWorld.mountain_cells` / `is_mountain()`; the front row stays open) — nothing can be built on them (`_placement_error`, AI `_tower_cell_valid`/`_lantern_cell_valid`), Terrain3D skips them, and Backdrop3D raises the mountain ring from the same set; underground stays at `y >= 1`; the legacy profile collapses this to 81 columns × one row (`SURFACE_TOP` = 0). `GridWorld.is_surface_row(y)` is the shared predicate — use it instead of `y == 0` checks. Base building footprints genuinely seal their five rows (`building.gd._mark_footprint_solid`), leaving row 0 in front of each base and the added lanes above it walkable (on the legacy board the `has_cell` guard makes the sub-row seals a no-op, as on `main`).
  - `grid_map_generation.gd` — map generation and A* initialization. Generates the 141-column, 32-row surface band above row 0 (minus the ValleyMask mountain cells) (81×1 under the legacy profile) and the underground layers; the A* region covers both. Initial shafts follow the `MapDefinition` mine columns rather than fixed coordinates. Uses a dedicated `RandomNumberGenerator` seeded from the match's map seed (`GameManager.map_seed`, editable on the main-menu faction-select screen; `-1` = roll fresh), so the same seed always rebuilds the same map while weather/AI rolls stay random — determinism is per world profile, since a legacy seed consumes a different column count than a wide one. Each seed also rolls a map profile: a central-wall HP multiplier (`MAP_WALL_HP_MULTS`) and an ore richness curve (`MAP_ORE_CURVES`), both stored on `GridWorld.map_profile`.
  - `grid_pathfinding.gd` — `find_path`, `find_path_underground` (crawler variant: seals the whole surface band for the query so underground raids can't bypass the central wall over the top), walkability helpers, wall cell sealing.
  - `grid_fog_of_war.gd` — vision maps (sources: units, base, own mine entry — a small `VISION_MINE_ENTRY` surface radius so the shaft mouth is never dark — lanterns, towers), memory, ghost silhouettes, fog rendering.
  - `grid_drawing.gd` — surface/underground terrain drawing, effects, wall HP bar.
  - `grid_mining.gd` — cell damage, mining, ore reveal, ore depletion trickle.
  - `grid_ambience.gd` — snow/dust particles, plus storm snow burst toggled by WeatherManager signals.
  - `grid_caves.gd` — `GridCaves`, treasure caves: 3–4 sealed caverns per side (`CAVE_*` tuning: shallow/deep depth bands plus a mid cave on 3-cave maps), mirrored across midfield and placed by a map-seed-derived RNG (the ore stream is untouched), clear of the central wall and the shaft's starting patch. A sealed cave is plain DIRT (nothing in fog, relief, or the minimap can leak it); its floor holds `Cell.treasure` ORE tiles (caches, or gem veins from layer `CAVE_GEM_MIN_LAYER` down). Mining an interior cell or one beside it opens the cave (`cell_mined` hook): the interior hollows out, treasure is `sonar_revealed` to the team whose unit broke in (owner side as fallback) so its miners/AI treat it as discovered gold, and `GridWorld.cave_opened(cave, team)` fires (HUD toast for the player). Lava floods preserve treasure like any unmined ore.
  - `grid_events.gd` — lava rising (warning → flood → recede into magma rock/fresh ore), cave-ins (3×3 SOLID_ROCK, 50 damage + push; unwarned ones first run a `CAVEIN_TREMOR_SEC` location-free tremor — `GridWorld.cave_in_tremor`, rumble + shake — while the located warning stays the Weather Alert perk), ore vein respawn. Random scheduling can be disabled via `GridWorld.set_dynamic_events_enabled(false)`.
- `grid_forest.gd` — `GridForest` (`GridWorld.forest`), the trees of a match: mirrored generation with equal wood per side, chopping, stumps, fire and regrowth (endless mode, and around Wild camps). A tree is a solid A* cell. Signals drive the 3D layer; `terrain_detail_3d.gd` draws a pine exactly where the sim has a tree, in fog and on every quality level, because trees block.
- `lumber_camp.gd` — `LumberCamp`: costs gold only, so a side without timber can always get back into the wood. `covering(tree, team, cell)` answers "may this team chop here".
- `building.gd` — training queue (supports manual pause/clear from the HUD), deposits, building HP/destruction, faction identification polling. `get_train_cost`/`get_train_time` are the single source of truth for train prices/times (faction pricing + research discounts), shared by `queue_unit` and the HUD train buttons. Spawn point (plan 15): `set_spawn_point`/`clear_spawn_point`/`has_spawn_point` store an optional muster cell; `_spawn_front` orders newly spawned fighters/engineers there before `unit_spawned` emits (so an explicit Attack/Garrison stance from `PlayerController._on_fighter_spawned` still overrides), while miners/crawlers always keep their auto-descend. The building draws a gold pole + pennant in `_draw` and mirrors it as a persistent `SpawnPointMarker3D` (ring + pole + pennant) in the 3D shell's effects container. Rally points: `set_spawn_point` (army) and `set_miner_rally_mine`/`set_miner_rally_point` (miners, `MinerRally`); `_dispatch_new_miner` gives a fresh miner its first order — AI-run teams (`GameManager.is_ai_team`) go straight to work, the player's follow the rally or wait. `selected` shows the ring and dotted trails (`SpawnPointMarker3D`).
- `mine_entry.gd` — ladder teleport positions.
- `ladder.gd` — ladder visuals/positioning.
- `corpse.gd` — raisable corpse marker (Necromancy): spawned where a surface swordsman/archer/dragon dies, self-expires after `NECRO_CORPSE_DURATION`, code-drawn with a necromantic shimmer; group `corpses`.
- `structure.gd` — `Structure`, the base of towers, walls, lanterns and lumber camps: hit points, build timer, repair, demolish and salvage. A subclass names its group in `_group()` and its currency in `pays_in_timber()`. `_mirror_fog()` hides or dims a rival's structure by the player's fog; a subclass with its own `_process` must call it. Loop over `Structure.GROUPS` (or `PLACEABLE_GROUPS`, which adds traps) instead of listing groups. Prices and limits with research applied come from `FactionManager.get_structure_cost(team, kind)` / `get_structure_limit(team, kind)`.
- `placement_rules.gd` — `PlacementRules.error(grid, team, kind, cell)`: the one place that decides where a side may build. The player's ghost and clicks and the AI commanders all use it.
- `lantern.gd` / `tower.gd` / `wall_segment.gd` / `trap.gd` — placeable structures; a selected tower shows its attack range as a gold disc. Walls track chain links to 4-adjacent same-team walls (`_connections`, refreshed group-wide on spawn/destroy) that drive the post-and-rails look (plan 16).

### `scripts/units/`

- `unit.gd` — state enum, exported data, `_ready`/`_process`/`_draw`, public command/combat API; delegates to helpers.
  - `unit_commands.gd` — move (`station_at` = a player move order: fighters hold the destination as a post — they engage enemies near it, leashed to `UNIT_DEFEND_LEASH_RANGE`, then walk back; AI/internal moves use plain `move_to`), attack, mine, deposit, climb, stop, kill, garrison, rally commands, plus the Shift-queued waypoint queue (`queue_order` / `execute_next_queued_order`; dead targets are skipped, at most one order pops per IDLE tick). Siege paths blocked by enemy walls redirect to breaching the nearest wall.
  - `unit_combat.gd` — damage, retaliation, projectiles, DPS window. Sieging units retaliate against towers shooting them. Auto-engaged chases (`_auto_engaged`) break at the midfield line (world x=0): idle units never pursue into the enemy half. `take_damage` also drives the presentation layer: combat involving the player team pulses `AudioManager.combat_pulse` (dynamic music), and a player miner taking attacker damage reports a HUD threat alert (`_notify_player_threat`).
  - `unit_lumber.gd` — `UnitLumber`, the logger half of a miner: chop, carry to the nearest camp or keep, next tree. `Unit.job` (`NONE`/`MINE`/`TIMBER`) says which half runs; `carried_timber` and `carried_coin` are separate loads.
  - `mine_rescue.gd` — `MineRescue`: a full miner with no route to its ladder sets `Unit.trapped`, digs toward the ladder, and up to two free miners (`Unit.rescuing`) dig in from outside. `GridWorld.miner_trapped` / `miner_freed` drive the toast, edge arrow, minimap ring and SOS label.
  - `unit_mining.gd` — idle miner handling, ore seeking, exhausted/blacklist logic; a swing that leaves the target untouched (the cell turned undiggable mid-dig) drops and blacklists it. Surface miners only go back down on their own while `Unit.has_mine_job` is true: any mine order sets it, a surface move or an exit order clears it (never on AI-run teams).
  - `unit_navigation.gd` — path following, repathing, separation, kiting, flee, walkability. Flyers (dragon/pigeon on the surface) string-pull their A* path into straight open-line legs (`_smooth_flyer_path`; enemy walls and base footprints still block).
  - `unit_abilities.gd` — faction abilities (blink, volley, swarm, rune blade, berserk, arcane shot, heavy bolt, crush, mana burn, miner reveal, supply drop, fight back — which also triggers against crawlers). Crush additionally fires `GameManager.hit_stop` for impact.
  - `unit_vision_targeting.gd` — vision radii, auto-attack target selection, splash targeting. Static structures are targetable on remembered intel, not just live vision. Auto-acquire only engages surface targets on the team's own half (midfield rule; Longbow blind-fire is exempt); explicit orders, stance marches, and rally hunts are exempt.
  - `unit_rendering.gd` — sprites, pickaxe animation, HP bar, cargo, selection ring.
  - `unit_idle.gd` — idle fighter/miner behavior, rally hunt, attack-move resume/re-engage, patrol, return-to-post.
  - `unit_repair.gd` — engineer repair channel (structure-only, coin per HP, recent-damage lockout) and idle auto-seek.
  - `unit_necromancy.gd` — Necromancy raise behavior: idle wizards with the raise toggle seek corpses, walk into range, and channel to summon an undead copy (per-wizard caps, claim reservation so two wizards never raise the same corpse; the channel breaks on any interruption). The channel spawns a sickly-green `necro_channel_fx` effect on the corpse, freed with the channel.
- `unit_pigeon.gd` — flying scout behavior (trained from towers, anti-air vulnerable).
- `projectile.gd` — arrows/fireballs.

### `scripts/ui/`

- `ui_theme_tokens.gd` — shared revamp color/size tokens and `StyleBoxFlat` factories for panels, buttons, tabs, progress bars, and warning banners. R8 uses cold-glass panels, brass key-lines, amber alerts, and the bundled OFL Cinzel display font for titles/numerals. Semantic colors that change under colorblind mode (`COLOR_ENEMY`, `COLOR_SUCCESS`, `COLOR_VICTORY`) are static-var mirrors swapped by `apply_colorblind_palette()`.
- `platform_info.gd` — `PlatformInfo` statics: `is_mobile()` (native Android/iOS or a mobile browser), `is_low_power()` (mobile or web: Standard quality by default, no MSAA, smaller menu particle budgets, 0.75 3D render scale on mobile), `touch_controls_enabled()`, `safe_area_insets()` (the HUD root and touch bar stay clear of notches). `touch_override`/`mobile_override` are test hooks.
- `touch_bar.gd` — `TouchBar`, the HUD's right-edge touch column (only with touch on): Army (select fighters), Attack Move, Formation, Strike (while possessing), Cancel/Deselect/Release (`PlayerController.touch_cancel`). View, research, build and pause already have HUD buttons.
- `ui_progress_dial.gd` — R8 brass-ringed production/research loader with an optional centered icon and clamped 0–1 progress; compatibility-safe custom drawing, mouse-transparent.
- `hud.gd` — extends `Control` (the root is scaled for UI scale: `pivot_offset` zero, `scale = (s,s)`, fixed-offset virtual rect `window_size / s`, auto-capped so the bars always fit). Node references (bottom-bar buttons are looked up by `%Name` unique name so layout moves can't break paths), signal wiring, game-over flow (summary table + coaching hints from `CoachingHints.generate()` + `MatchGraph` coin/population charts), lava/weather/volcano warning banners (pulse skipped when reduced-flash is on), faction-identified popup, research-completion + production (unit trained / lantern upgraded) toasts; delegates to helpers. The BottomBar is two rows: `TrainRow` (7 train buttons) on top, `CommandRow` (upgrades + stance/kill/research/build) below. The Necromancy Raise toggle is created at runtime and inserted after the Rally button, visible only with the research done and a wizard selected. The "Set Spawn" toggle (plan 15) is also runtime-created, sitting before Kill: it arms a click-to-place mode (left-click a surface cell sets the building's spawn point, right-click/Esc cancels; surface-only, rejects underground clicks with the standard popup) so newly trained fighters/engineers muster there. Threat alerts: `report_threat(world_pos, kind)` (called from `unit_combat.gd` for damaged player miners and from the player-building `hp_changed` handler for base damage) feeds the `threat_alert_layer` screen-edge arrows and a globally throttled `alert_ping` (the HUD is in the `hud` group for lookup without a hard dependency). A brief formation-mode readout label (`show_formation_mode`) appears when `F` cycles formations.
  - `hud_styling.gd` — HUD-specific styling helpers, now backed by `ui_theme_tokens.gd`.
  - `hud_menus.gd` — pause menu and radial build menu (options fan out above the Build button; icons, costs, grayed out when unaffordable/at max count; pigeon card icon is generated pixel art since no sprite asset exists). Picking a structure hides the tray while the placement ghost is armed — a visible tray would eat the confirming click — and reopening the menu mid-placement cancels the ghost.
  - `hud_updates.gd` — label/button synchronization, faction icons + "Enemy: ???" indicator, selection readout.
- `main_menu.gd` — title/difficulty/faction select (selected card gets a gold glow; faction-colored particles drift behind the select screen); uses the shared token system. A persisted Mode dropdown (`[video] play_mode`, default `"3d"`) beside the Resolution row picks the Play target — the 3D shell or the legacy 2D `main.tscn` — via `_play_scene_path()`, with the matching world profile via `_play_world_profile()` (plan 14).
- `settings_panel.gd` — shared settings popup opened from the main menu and pause menu Settings buttons; scrollable card with three groups — Display (map seed, UI scale slider, colorblind / reduced motion / reduced flash / tutorial checkboxes, tutorial reset), Audio (SFX volume slider on the SFX bus), Controls (capture-key rebinding rows for `Constants.REMAPPABLE_ACTIONS` with conflict rejection). Main menu and pause menu keep their own inline resolution rows (desktop only).
- `tutorial_panel.gd` — paginated first-time-player tutorial (7 screens: goal, economy, units, structures, research, weather/terrain, controls/tips) opened from the main menu's Tutorial button; `create()` returns a hidden full-rect overlay like `SettingsPanel`, with Back/Next/Finish navigation and icon-illustrated entry rows built from `_PAGES` data.
- `minimap.gd` — canvas-drawn minimap Control (terrain by `CellType`, 3-state fog overlay, team-colored unit/building dots — fog-gated by `is_entity_shown()`: enemy units only on currently visible cells, the enemy base once scouted, so the minimap never leaks hidden activity, camera viewport rect, click/drag to move the camera; shape-coded ore/lava when colorblind mode is on). Its map geometry is instance state computed in `_ready` from the live `GridWorld` bounds statics (the applied world profile), not from `Constants.GRID_*` — correct for both the wide and legacy boards.
- `tutorial_hints.gd` — first-match contextual hints (~10 trigger conditions polled on a 1s tick, one card at a time, dismiss persists to `SettingsManager.tutorial_seen`).
- `coaching_hints.gd` — `class_name CoachingHints` pure function generating 2–3 post-game observations from the `MatchStats` summary (fast-loss, base-damage, economy ratio, army trade, max-tier rules).
- `match_graph.gd` — post-game coin/population charts from the MatchStats timeline.
- `research_panel.gd` — Doctrine Deck research overlay: spatial branch map with tech cards (icon, state badge, discipline-colored accent, active progress strip) and elbow/OR-dashed connectors, persistent detail rail (cost/time/prereq/exclusion + action button) and footer queue chips with cancel/respec/scan. The header's active research uses an R8 `UIProgressDial`.
- `training_queue_panel.gd` — Frosted Steel production module: active training with an R8 brass-ringed progress dial, scrollable queued-items list, capacity readout, Pause/Resume and Clear actions.
- `unit_card.gd` — `UnitCard`: role text, tips, icons and live numbers for every unit; builds the hover card of the training buttons. `unit_guide.gd` — `UnitGuide`: the same cards as a pause-menu page. A new unit needs an entry in `UnitCard.ICONS`, `ROLES` and `UnitGuide.UNITS`.
- `unit_button.gd` — training buttons; cost/time labels and the affordability gate read the building's `get_train_cost`/`get_train_time` so research discounts (e.g. Broodmother's dragon discount) show immediately, refreshed via `ResearchManager.research_completed`/`research_changed`.
- `layer_indicator.gd` — underground layer accessibility indicator.
- `threat_alert_layer.gd` — canvas-drawn threat layer on the HUD root: one fading arrow per active threat (clamped to a screen-edge inset rect, pointing at off-screen threats; on-screen threats get a diamond), aged out over 4s; world→HUD conversion divides by the HUD root's UI scale.
- `debug_overlay.gd` — runtime debug display (F3). Beyond the unit/path overlays and stats panel: a perf readout (frame ms, draw calls, triangle count, and per-section Probe3D script averages — probing auto-enables while the overlay is visible).

## Game concepts

### Factions

Before each match the player picks one of four factions; the enemy faction is a hidden random pick. Each faction grants passive stat modifiers and activates a set of unit abilities. Faction data is stored in `scripts/resources/factions/*.tres`:

- **Arcane** — magic-focused; wizards +35% damage, Rune Blade first-strike bonus, Blink reduction, Arcane Shot, Mana Burn, Miner Reveal.
- **Brute** — raw combat power; tankier swordsmen, Berserk rage, Heavy Bolt, Fortify, Miner Fight Back, Dragon Crush.
- **Industrial** — economy and production; cheaper fighters, +200g and +1 miner at start, faster tower building, cheaper walls, Swarm, Volley, Supply Drop.
- **Wild** — lives off the forest; Ambush (swordsmen, `UnitAbilities.update_ambush`), Poison (archers and dragon breath, `UnitCombat.apply_poison`), Mend (wizards), faster chopping, cheap lumber camps that replant (`GridForest`). Numbers in the `AMBUSH_*`, `POISON_*`, `MEND_*` and `CAMP_REPLANT_SEC` constants.

Ask `unit.is_seen_by(team)`, never `is_visible_to(team, unit.global_position)`, whether a side sees a unit: a hidden (`concealed`) swordsman stands in plain view. A faction's `unit_notes` are the special-ability lines on the unit cards.

A side learns another side's faction when it first sees one of its units (`Building._check_faction_identified`), or gets a unit within `FactionManager.IDENTIFY_RANGE_CELLS` of its keep.

**Faction looks.** Miner, swordsman, wizard and dragon have their own model, name and icon per faction (stats and ids stay the same): manifest entry `unit_<faction>_<unit id>`, picked by `UnitModelLoader.key_for`; `FactionData.unit_names` / `unit_icons`, shown through `UnitCard`. Without a faction the common models are used. The GLBs come from `tools/gen_faction_glbs.py`. Each moving part is one surface (`UnitModel.merge_paint`) painted by `unit_palette_3d.gdshader`, and units of one side share those materials (`"shared": true` in the manifest palette), so never change such a material for a single unit: duplicate it.

### Signature units

One fighter per faction that only it can train: `FactionData.signature_unit`, checked in `Building.queue_unit`, listed in `Constants.SIGNATURE_UNITS`. They are ordinary fighters (levels, stances, waves, AI army mix); what is special sits in `scripts/units/unit_signature.gd` (`Unit.signature`, null for everyone else), numbers in the `SIGNATURE UNITS` constants, motion in `scripts/three_d/signature_motion_3d.gd`. Models: `tools/gen_signature_glbs.py`.

- **Oracle** (Arcane) — instant beam, no projectile; damage climbs with every hit in a row on the same target (`heat`), hits flyers.
- **Yeti** (Brute) — charge, then a slam that pushes back and stuns; `structure_damage_mult`. Population 2.
- **Steambot** (Industrial) — `attack_range` beyond a tower's, `min_range`, shells that do not home (`Projectile.is_shell`) and fly over walls.
- **Treant** (Wild) — roots (`apply_slow(0.0, …)`; a weaker slow never replaces a stronger one), heals near trees, weak to fire, `GridForest.sprout_around` where it falls. Population 2.

A new signature unit needs: the constants tables, a unit `.tres`, `UnitCard` texts and icon, a model entry in the manifest, and a share in `ai_economy.gd`. Who can hurt flyers is `Constants.ANTI_AIR_UNITS`.

### Units

Trainable units (costs and times in `Constants.COSTS` / `Constants.TRAIN_TIMES`):

- **Miner** — digs underground, deposits gold, can place traps with Guerrilla research.
- **Swordsman** — melee fighter.
- **Archer** — ranged, kites, anti-air.
- **Wizard** — ranged spell damage, AOE.
- **Dragon** — flying, anti-air and ground, high cost.
- **Pigeon** — flying scout trained from towers; provides vision, vulnerable to anti-air.
- **Engineer** — support unit (75g, 2 pop, no attack); channels repairs on damaged friendly structures (walls/towers/lanterns/building — never units), charging coin per HP restored. A structure damaged within `ENGINEER_REPAIR_LOCKOUT_SEC` cannot be repaired. Idle engineers auto-seek the nearest damaged friendly structure.
- **Crawler** — underground-only raider (120g, 2 pop, melee); descends into the mine at spawn and can never surface or dig. Its auto-acquire is the one exception to the midfield rule: it engages any visible enemy unit underground on either side of the central wall. Underground pathing seals the surface band (`find_path_underground`), so crossing midfield requires a breached central wall plus dug tunnels. Not a fighter: waves, garrison, rally, Ctrl+F, and fighter upgrades all ignore it (`UnitData.is_crawler`).
- **Undead** (Necromancy research only, not trainable) — raised by a wizard channeling on a corpse left by a dead surface swordsman/archer/dragon (corpses last `NECRO_CORPSE_DURATION` s, any team's wizard may raise them). An undead copy runs at ~50% HP/damage with no faction abilities, no fighter upgrades, and no kiting, costs no population, and dies when its raising wizard dies. Per-wizard caps: 5 ground undead or 1 undead dragon (needs a dragon corpse). Player wizards get a Raise toggle button in the CommandRow when selected (off/troops/dragon); enemy wizards default to troops. Sickly green sprite tint instead of new art (`UnitData.is_undead`).

Miner upgrades unlock deeper layers (Level 1: layers 1–2, Level 2: layers 3–4, Level 3: layers 5–7). Fighter upgrades are per-type levels 1–3.

### Structures

Placeable from the radial build menu:

- **Lanterns** — surface and underground variants provide vision and upgrade T1→T2→T3.
- **Towers** — static surface defenses; auto-attack and vision.
- **Walls** — single-cell surface barriers (built walls carry a tiny brazier: `VISION_WALL` = 1-cell surface vision and a faint warm light in 3D) (placeable on any row of the surface band) that block movement and projectiles by sealing their entire column through the band plus dug cells below. Cap 12 (Industrial 15, +1 each from Stone Masonry/Total War research). Adjacent same-team walls link into a **chain** (plan 16): a post at each cell with shorter rails to the neighboring posts, in 2D and 3D; mixed teams never link, and the chain updates as walls are destroyed or demolished.
- **Traps** — hidden area damage triggered by enemy units (miner-placed with Guerrilla research).

### Research

Open with `R`. The tree has multiple discipline roots; tier-2 branches can both be researched, but tier-3 capstones are mutually exclusive (Deep Delve is a three-way choice: Crystal Forge / Earth Shield / Necromancy — a tech's `locks` field may be an Array), and tier-4 cross-path capstones require techs from two disciplines. Completing a tech locks its alternative(s); a one-time 500g respec resets all choices. Effects are applied by the systems that own the stat.

### Weather and dynamic terrain

- **Snowstorms** reduce vision and movement; surface units take frost damage (underground units and buildings are safe). In 3D there is no countdown: a few seeded mist streams roll off the ridges into the valley (Backdrop3D `_build_mist_streams`), calm wisps that swell, lengthen and speed up over the last `STREAM_LEAD_SEC` (30 s) before a storm (`WeatherManager.get_snowstorm_eta()` → `Backdrop3D.storm_surge`); the 2D legacy board keeps the countdown banner. The capture driver's `--mist-surge 0..1` pins the surge for screenshots. The Survival research discipline reduces environmental damage.
- **Volcano eruptions** rain meteors on the surface, leaving burning ground (extinguished by overlapping snowstorms). Each meteor rolls its blast radius (`VOLCANO_METEOR_RADIUS_MULT_MIN`–`MAX` × the base, fire patch scaled alike); `MeteorScatter` picks where they land: at random on open ground, spaced out, every side's ground in turn, never aimed. Structures take `VOLCANO_STRUCTURE_IMPACT_MULT` / `VOLCANO_STRUCTURE_BURN_MULT` damage (HQs and mine entries stay protected).
- **Lava rises** from the bottom of the mine, forcing units upward and eventually turning flooded cells into magma rock/fresh ore.
- **Cave-ins** drop 3×3 rock blocks that deal damage and push units, after a short tremor.
- **Treasure caves** — 3–4 sealed, mirrored caverns per side hold caches (shallow) or gem veins (deep); breaking in reveals the treasure to the digger's team. In 3D, opened caves glow (CaveAmbience3D) and are dressed with gem clusters, glowing fungus and dripstones (CaveDetail3D).

## Script errors: required checks

These rules are mandatory for every change, by people and by agents.

1. **Zero script errors.** A change is not done while Godot prints any
   `SCRIPT ERROR`, `Parse Error` or `Compile Error`. GUT can exit 0 even when
   scripts fail to load, so read the output; a green exit code is not enough.
2. **Refresh the class cache first.** Run `tools/import_project.sh` after every
   pull, merge or branch switch, and after adding, renaming or deleting a
   `class_name` script, before any direct `godot --headless` command. Godot
   registers new global classes only during an editor/import pass. Without it,
   one missing class gives `Identifier "X" not declared`, then a flood of
   `... in base 'Nil'` errors from every autoload that did not compile.
   `run_checks.sh`, `run_smoke.sh` and `export_all.sh` do this themselves.
3. **Fix the first error first.** Later errors are usually fallout. Never hide
   one with a null check, by deleting or skipping a test, or by untyping code.
4. **Run `tools/run_checks.sh` before handing over or merging to `main`.** It
   must end with `All checks passed.` With no Godot binary it skips the tests
   and still exits 0: that does not count as a pass. Say what was not run.
5. **Never push `main` with `SKIP_CHECKS=1` to get past an error.** The push
   publishes a release, so players would get the broken build.
6. **Commit the `.gd.uid` file** next to every new script.

## Development conventions

- **Language:** English for code, comments, docs.
- **Typing:** Prefer static types on function signatures.
- **Naming:** `snake_case` files/functions/variables; `PascalCase` classes/scene nodes; `_` prefix for private members.
- **Autoloads:** Global systems live in `scripts/autoload/` and are registered in `project.godot`.
- **Resources:** Unit/faction stats are `.tres` resources under `scripts/resources/`.
- **Groups:** `units`, `player`, `enemy`, `buildings`, `mine_entries`, `lanterns`, `towers`, `walls`, `traps`.
- **Drawing:** Surface is code-drawn; underground uses tile sprites.
- **Editor config:** `.editorconfig` enforces UTF-8.

## Input map (highlights)

Defined in `project.godot` under `[input]`:

- `lmb` / `rmb` — select / command
- `Ctrl+A` / `Ctrl+M` / `Ctrl+F` / `Ctrl+D` — select all / miners / fighters / dragons
- `1`–`8` — train miner / swordsman / archer / wizard / dragon / pigeon / engineer / crawler; `9` — the faction's signature unit
- `Ctrl+1`–`Ctrl+9` / `Alt+1`–`Alt+9` — assign / recall control groups (raw key handling in `PlayerController._unhandled_input`, not remappable)
- `Q` (`attack_move`) — arm attack-move; next left-click orders selected fighters to attack-move (works underground; right-click/Esc cancels)
- `F` (`cycle_formation`) — cycle group formation for move/attack-move orders: line → column → spread
- **Shift + right-click** — queue a context order behind the current one (waypoints) instead of replacing it
- `V` (`possess_unit`) — take direct control of the selected unit (WASD/arrows steer, Space strikes, V/Esc releases)
- `Tab` (`toggle_view`) — toggle surface/underground camera bookmark
- `R` (`toggle_research`) — toggle research panel
- `K` / `Delete` (`kill_units`) — disband selection
- `Space` / `Esc` (`pause`) — pause
- `F3` (`toggle_debug`) — debug overlay

Touch (phones/tablets, or Settings → Controls → Touch Controls: On): tap select / tap order, drag pan, pinch zoom, long-press + drag box select, plus the right-edge touch bar (Army, Attack Move, Formation, Strike, Cancel).

Most keyboard bindings are remappable at runtime (Settings → Controls;
`Constants.REMAPPABLE_ACTIONS`, persisted in `user://settings.cfg` `[input]`,
applied by `SettingsManager.apply_saved_bindings()` at startup). Fixed:
`lmb`/`rmb`, control-group digits (Ctrl/Alt+1–9), and F3. Remapping an action
with multiple default keys (e.g. `kill_units` = K+Delete) collapses to the
single new binding.

## Build, run, and export

### Run in the editor

Open the project root in Godot 4.7+ and press `F5` (or click Play).

### Run tests headless

```bash
godot --headless --path . -s addons/gut/gut_cmdln.gd -gdir=res://tests -gexit
```

Replace `godot` with the path to your Godot binary if it is not on `PATH` (e.g. `/Applications/Godot.app/Contents/MacOS/Godot`).

### Check imported-model budgets (R4/R7)

```bash
tools/check_model_budgets.sh
```

Verifies every entry in `frost_mines_assets/models/model_manifest.json` (the
shared source of truth for the Godot loader and this script): triangle count
vs `tri_gate`, per-image ≤ 2048², and the ≤ 64 MB total embedded-texture web
budget. Pure-python GLB parser by default (trimesh/pygltflib used when
installed); exits 0 on pass, 1 on budget violation, 2 on tooling error. New
or regenerated GLBs with textures over 2048² go through
`tools/resize_glb_textures.py` first (convention 5 "resize at import"; the
2048² cap stays the gate ceiling — the perf pass resized the five structure
GLBs' actual textures to 1024² via `--max=1024 --only=/structures/`, cutting
embedded textures 17.8 → 6.0 MB). R7
unit GLBs are deterministically regenerated with `python3 tools/gen_unit_glbs.py` (signature units: `python3 tools/gen_signature_glbs.py`, faction looks: `python3 tools/gen_faction_glbs.py`)
(Pillow, same as the texture-resize tool); prop GLBs (plan 06, the surface
props that plan 07 scatters) with `python3 tools/gen_prop_glbs.py [--validate-only]`
(same conventions as the unit workshop: embedded 256² painted atlas, base
min-y 0, metallic 0 / roughness 0.92; self-validates tri/height bands and
rejects corrupted copies). Curated kit props use
`python3 tools/import_kit_props.py --source /path/to/pack/glTF --prop Source.gltf=pack_key=0.30`
(repeat `--prop` per model; `--validate-only` strictly checks the static kit
props and skips GLBs the manifest registers as skeletal — those remain covered
by `tools/curate_skeletal_units.py --validate-only`). Curated
skeletal humanoids use `python3 tools/curate_skeletal_units.py --characters
/path/to/KayKit_Adventurers_2.0_FREE --animations
/path/to/KayKit_Character_Animations_1.1 --tools
/path/to/KayKit_RPGToolsBits_1.0_FREE` (matching Rig_Medium sources only, then
`python3 tools/resize_glb_textures.py --max=512 --only=unit_kaykit_`;
`--validate-only` checks the curated skins, required clips, root motion, and
triangles). Raw packs stay in `.gdignore`d staging; exact licenses/hashes belong
in `frost_mines_assets/models/packs/SOURCES.md`. Re-run the budget gate afterward.

### Fast smoke subset

```bash
tools/run_smoke.sh
```

Runs ~12 core GUT scripts (grid, economy, structures, placement, fog, world
profile, AI strategy, minimap, 3D port/terrain/fog, map themes) in about 30s
for quick iteration; the full suite below stays the pre-push gate.

### Run all repo checks

```bash
tools/run_checks.sh
```

Runs the health checks in order: the budget gate above, the class-cache refresh, then the headless GUT
suite (`godot --headless --path . -s addons/gut/gut_cmdln.gd -gdir=res://tests
-gexit`) using the same Godot lookup as `tools/export_all.sh` (`godot` on
PATH, then `~/Downloads/Godot.app`, then `/Applications/Godot.app`, then the
`GODOT` env var). The wrapper only sequences the checks — the gate and the
test command stay the single source of truth. If no Godot binary is found it
runs only the budget gate, prints a prominent warning that tests were
skipped, and still exits 0. This is what the pre-push hook runs.

### Export all presets

```bash
tools/export_all.sh
```

The script looks for `godot` on `PATH`, then falls back to `$HOME/Downloads/Godot.app/Contents/MacOS/Godot` or `/Applications/Godot.app/Contents/MacOS/Godot`. Override with:

```bash
GODOT=/path/to/Godot tools/export_all.sh
```

Export presets in `export_presets.cfg`:

- `Web` → `build/MineAttack.html`
- `macOS` → `build/MineAttack.app`
- `Windows` → `build/MineAttack.exe`
- `Linux` → `build/MineAttack.x86_64`
- `Android` → `build/MineAttack.apk` (arm64, package `com.shumail.mineattack`, immersive, vibrate permission for the long-press buzz; needs the Godot export templates, an Android SDK with build-tools/platform-tools and a JDK set in Editor Settings, and a release keystore for store builds)
- `iOS` → `build/ios/MineAttack.ipa` (bundle `com.shumail.mineattack`, iPhone+iPad, iOS 14+; export from macOS with Xcode after filling in `application/app_store_team_id`)

Mobile runs landscape (`window/handheld/orientation`) on `gl_compatibility` with ETC2/ASTC texture import. `tools/export_all.sh` does not build the mobile presets; export them from the editor or with `--export-release "Android"` / `"iOS"`.

The script also packages `MineAttack-macOS.zip` (via `ditto`, preserving bundle metadata), `MineAttack-Windows.zip`, and `MineAttack-Linux.zip`. Both `addons/*` and `tests/*` are excluded from exports.

### Capture deterministic screenshots headless

```bash
tools/capture/run_capture.sh /tmp/shots
```

Launches `tools/capture/capture_driver.tscn` instead of the main menu, starts a seeded match (difficulty/faction/speed via env vars), and saves PNGs of named camera poses (`start`, `surface`, `zoomout`, `underground`, `breach`, `caves`, `units`, `units_underground`, `unit_actions`, `unit_actions_underground`, `base`, `dunes`, `fortress`, `storm`, `volcano`, `overview`, `custom:X:Y:Z`) at fixed sim-seconds. Built for CI and AI-agent sandboxes: an agent can render, look, and iterate without a display or a human screenshot provider. Requires `xvfb-run`; downloads a Godot Linux binary on first run (`GODOT_BIN` to override). `RESOLUTION=3840x2160` selects 4K output (default 1920×1080); `tools/capture/run_showcase.sh roadmap/3d-visual-revamp/r8` captures the six R8 marketing poses at both sizes.

Perf BENCH mode (3D perf pass): `STRESS_UNITS=100 BENCH=30 SHOTS="" tools/capture/run_capture.sh /tmp/bench` spawns 100 extra units per team (real, live units — the 200-unit ceiling both teams at cap; up to 150 each, or 300 on the map, which stands in for three full sides) and, after 30 sim-seconds, prints the Probe3D per-section script-time averages (unit sync, terrain/fog rebuilds, sim fog recompute, ring hover scan). GPU frame times under software GL are meaningless (see below), but script milliseconds are comparable across runs — this is the regression-gate number. On macOS dev machines without xvfb, run the driver directly with the same flags, windowed.

Real-GPU bench matrix (smoothness perf pass, 2026-12): `GODOT=/path/to/Godot tools/capture/run_bench.sh /tmp/bench` runs the driver **windowed** on the machine's own GPU (macOS, Windows Git Bash, Linux desktop) with `--fixed-fps 60 --disable-vsync`, so wall-clock frame times, GPU time and hitches are real. The matrix covers idle, 200 and 300 standing units (`stress`, `stress_300`), 200 and 300 units fighting over the middle (`battle`, `battle_300`: `--battle` marches the stress armies on each other and nobody dies), the round map standing and with three armies of 100 fighting around the crater (`round_idle`, `round_300`, `round_battle`), the same with a first-person player running through it (`round_walk`, the full load test: `--walk`; `round_play`, `--play`, leaves the controls to you and runs only when named in `RUNS`), the 200-unit stress match per preset (`--quality potato|standard|fancy`, a per-run override that is never persisted), underground, repeated Tab toggles, and 2×/3×/10× game speed (run length and shot times are scaled by the speed so every run covers the same `BENCH_SEC` × 60 frames; the first 300 frames are a warm-up and not counted). It prints a summary table (script time per frame, which a display that caps the frame rate cannot hide; avg/p95/p99/max frame ms, frames over 33 ms, GPU ms, draw calls); each `<run>.log` also carries the Probe3D section averages and `BENCH hitch:` lines for any frame over 50 ms. In bench mode, shots only pose the camera (no PNG readback, which would read as a 0.4 s hitch). `GODOT_ARGS` passes extra engine flags (`--fullscreen`, `--rendering-method gl_compatibility` to approximate the mobile/web renderer); `BENCH_ARGS` appends capture-driver flags to every run (`--random-layout`, `--quality standard`, `--mist-surge 1 --shots 6:zoomout`). The summary also reports triangles per frame and the match load time: each log carries a `BENCH load:` line — wall ms from the scene change to the first frame the 3D shell is set up and the terrain's first full build is done — followed by the `load_*` Probe3D sections (`Probe3D.lap()`: backdrop field/peaks/massif/pines/foreground/mist/volcano, terrain/fog setup, `terrain_full_rebuild`). Mountain-valley results: `roadmap/perf/mountain-valley-2026-12.md`.

Hard requirements, learned the hard way in headless/CI environments (full notes in `tools/capture/README.md`):

- Use `--rendering-driver opengl3` — software Vulkan (lavapipe) presents **blank frames**. OpenGL also matches the web build's `gl_compatibility` preset.
- Fresh checkouts must run `--import` once first (the script handles this) or resource loads fail.
- Frame times under software GL are meaningless — trust only the pixels.

The driver is presentation-only and inert unless launched as the scene. It disables random weather scheduling so forced storm/volcano poses cannot overlap; parsing is covered by `tests/test_capture_driver.gd`.

### Web export and local serve

```bash
godot --headless --path . --export-release "Web" build/MineAttack.html
python3 tools/serve_web.py 8080
```

Open `http://localhost:8080/MineAttack.html`. Web builds require cross-origin isolation headers, so do not open the `.html` directly over `file://`.

### Automated releases

This repository includes a pre-push hook in `.githooks/pre-push`. When enabled, pushes to `main` automatically:

1. Run the repo health checks (`tools/run_checks.sh`: GLB budget gate + headless GUT suite). If any check fails, the push is aborted; bypass with `SKIP_CHECKS=1 git push origin main`.
2. Run `tools/export_all.sh` to rebuild macOS, Windows, and Linux zips.
3. Create a new GitHub release with an auto-incremented patch version (e.g. `v0.1.0` → `v0.1.1`).
4. Attach `MineAttack-macOS.zip`, `MineAttack-Windows.zip`, and `MineAttack-Linux.zip` to the release.

Enable the hook after cloning:

```bash
git config core.hooksPath .githooks
```

Skip only the release for a single push:

```bash
SKIP_RELEASE=1 git push origin main
```

Set a specific version instead of auto-incrementing:

```bash
VERSION_OVERRIDE=v0.2.0 git push origin main
```

## Testing strategy

- Framework: GUT (`addons/gut/`).
- Tests live in `tests/` and are discovered by `-gdir=res://tests`.
- Many tests instantiate `scenes/main.tscn`, run assertions against the live scene, and free it immediately in `after_all()` (not `queue_free()`) to avoid node-name collisions on the next test script.
- Deterministic tests seed the RNG (`seed(12345)`) and rely on `Constants.DEBUG` being off so `GridWorld` does not re-seed itself. Map generation does NOT follow the global RNG stream (dedicated map RNG, see `grid_map_generation.gd`) — tests that need a fixed map pin `GameManager.set_map_seed(n)` in setup and `GameManager.clear_map_seed()` in teardown.
- World profiles (plan 14): the GUT suite boots the wide board by default — `GameManager.world_profile_request` defaults to `"wide"` and is launch intent, never derived from the persisted play-mode setting. Tests that boot a legacy world must pin `"legacy"`, then restore `"wide"` and re-apply the wide profile afterward (see `tests/test_world_profile.gd`) so the match-scoped `GridWorld` bounds statics cannot leak into later scripts.
- Category coverage: AI awareness/belief/crawler/faction strategy/micro/openers/pressure/retaliation/smarts/strategy, building queue, crawler, defend leash, difficulty smoothing, dragon, dynamic terrain, economy, engineer, factions, fog of war, grid world, kill units, necromancy, pigeon, rally, research, stance modes, structures, tech branches, unit guards, volcano, weather, welfare, control groups, attack-move, minimap, tutorial hints, tutorial panel, coaching hints, production toasts, accessibility settings, key remapping, waypoint orders, formations, threat alerts, dynamic music, juice (hit-stop / necro VFX), surface band (multi-row battlefield), touch controls (tap/pan/pinch/box select, touch bar, HUD hit-test, 3D touch camera).

## Security and deployment considerations

- No secrets, credentials, or API keys are stored in the repository.
- `.gitignore` excludes `.godot/`, `build/`, `MineAttack-*.zip`, and `.DS_Store`.
- The pre-push hook uses `gh release create` and requires the GitHub CLI to be authenticated.
- Web export uses a custom head include in `export_presets.cfg` for full-bleed canvas sizing and cross-origin isolation.
- macOS export bundle identifier: `com.shumail.mineattack`.

## Common gotchas

- **Hard-coded paths:** Several scripts use `get_node("/root/Main/...")`. Do not rename `Main` or its children without updating these.
- **A* offset:** `GridWorld._astar.offset = CELL_SIZE * 0.5`. Path points are cell centers; movement code relies on this.
- **Ladders are vertical:** `MineEntry` uses the shaft column center; climb states rely on the ladder column check.
- **Building footprint writes `_cells` directly:** `building.gd` mutates `GridWorld._cells` and `_astar` directly.
- **Resources duplicated at spawn:** `building.gd` calls `data.duplicate(true)` so each unit gets mutable `UnitData`.
- **Autoloads survive scene reload:** on restart/quit-to-menu `hud.gd` defers the scene switch and then resets `GameManager`, `FactionManager`, `EconomyManager`, `ResearchManager`, `WeatherManager`, `AIBeliefSystem` via `GameManager.reset_after_scene_switch()` — resetting BEFORE the switch emits economy/research signals whose listeners queue deferred calls onto nodes the switch frees mid-flush, which segfaulted macOS release builds. `hud._ready` also resets `WeatherManager` + `AIBeliefSystem` directly (since `GameManager.match_time` accumulates through the main menu).
- **Test harness teardown:** free `main.tscn` immediately with `_main.free()` in `after_all`, not `queue_free()`, to avoid node-name collisions.
- **GUT filtering:** `-gtest` unions with `-gdir` in GUT 9.7 (passing both runs everything). To run a single script, omit `-gdir` and pass `-gtest=res://tests/<file>.gd` alone.
- **Web full-bleed:** web export uses custom head include for canvas sizing.
- **Viewport stretch:** logical UI is 1920×1080; camera base zoom adapts to physical window size.
- **HUD root is a Control, not a CanvasLayer:** it applies UI scale via its own `scale` + a fixed-offset virtual rect (`window_size / ui_scale`), re-fit on window resize. Don't re-anchor the HUD root or assume canvas-layer behavior; parent `UI` in `main.tscn` is the CanvasLayer. The root MUST keep `mouse_filter = IGNORE` — as a full-window Control it would otherwise swallow every click (default STOP) and starve `PlayerController._unhandled_input` (selection, commands, structure placement); interactive children set their own filters.
- **Settings tests write `user://settings.cfg` for real:** tests that flip settings (volume, accessibility, key bindings) restore the prior values in `after_all` — follow `tests/test_settings_volume.gd`.
- **Frame caps (SettingsManager):** phones/tablets run at `MOBILE_MAX_FPS` (60); desktop drops to `BACKGROUND_MAX_FPS` (30) while the window is unfocused and restores on focus. The capture driver clears `SettingsManager.background_frame_cap` so benches never cap. Mobile also uses `ArtStyle3D.MOBILE_PIXEL_BUDGET` instead of `PIXEL_BUDGET`.
- **SettingsManager caches `settings.cfg` in memory (perf pass):** getters no longer re-read the file (touch-mode checks run per frame and per input event). Setters write through to disk; code or tests that edit `SettingsManager.CONFIG_PATH` directly must call `SettingsManager.reload_from_disk()` afterwards (see `tests/test_play_mode_setting.gd`).
- **Crowds (300 units, tests in `tests/test_unit_crowd.gd`):** never loop over `get_nodes_in_group("units")` in per-frame unit code. `Unit.foes(tree, team)` / `Unit.allies(tree, team)` are the roster split by side (read-only, exact); `UnitCrowd.near(tree, pos, radius)` returns who is around a point from squares filled once per frame, so use it for steering and scoring, not for hits. Compare unit types with `data.id` ("swordsman"), not `unit_name.to_lower()`. `_apply_research_bonuses` skips itself while nothing it reads has changed: set `_bonuses_stale = true` when you write a base stat. Off-screen 3D units are not posed, and past `CROWD_SIZE` on screen each is posed every other frame.
- **Damage popups are one MultiMesh:** `DamagePopup3D` is a single node (`Effects3D/DamagePopups`) that draws every damage/heal number in 3D from a text atlas; the shader moves and fades them by age. Do not go back to one `Label3D` per number: hundreds at once were the largest cost of a big battle. `UnitCrowd.exposed()` is a shared list of attackable enemies up to 0.15 s old, so check the one you pick with `UnitCrowd.is_exposed()`.
- **Perf-pass caches (tests in `tests/test_perf_pass.gd`):** `Unit.roster(tree)` is a shared read-only snapshot of the `units` group (dirtied on `_ready`/`_die`/tree exit) — iterate it, never mutate it, and keep the DEAD/team filters. Idle fighters whose auto-attack scan finds nothing wait `UnitIdle.IDLE_SCAN_INTERVAL` (0.1–0.15 s, game time) before rescanning, and wizards re-check Blink threats every 0.1 s. `ResearchManager.get_stat_bonus` is memoized per team on a hash of `_levels`. `HeightField3D` memoizes lattice corners per revision, so any change to the field's output must bump `revision`. Unit/structure model loaders cache per-path mesh scans and skeletal clip validation; unit and structure model geometry must stay immutable once loaded. Terrain3D keeps the last built chunk meshes per view so a Tab swap is instant, then refreshes chunks under the frame budget. Mountain-valley pass (tests in `tests/test_perf_mountain.gd` and `tests/test_3d_backdrop.gd`): the per-frame fog demotion walks only the rows between a column's first and last visible cell, and the player-fog diff (`GridFogOfWar._detect_player_fog_changes`) keeps per-column `_state_lo`/`_state_hi` bounds of non-hidden states — sound because fog memory is written only by the demotion pass, so code that writes `_memory_maps` directly on a never-seen cell is not picked up by the diff (tests do this only for direct reads). Backdrop3D's massif colours are split into per-lattice-point inputs (`_store_point_color`) finished per facet corner (`_point_color`), which must stay float-for-float equal to the reference `_ground_color()`; `height_at()` reads peaks from flat `_peak_*` tables. GhostLayer3D snapshots via one `fog_states_rect()` read. A structure proxy spawn/cull (`notify_structures_changed()`) no longer re-queues every terrain chunk: `HeightField3D.refresh_clearances()` returns the cells whose clearance changed and Terrain3D dirties only their chunks. Incremental terrain batches build a chunk's mesh and its TerrainDetail3D decorations in separate budget steps (`_detail_pending`), so props may trail their ground by a frame; full rebuilds still do both at once.

## Useful files to read first

`project.godot` → `scenes/main.tscn` → `scripts/autoload/game_manager.gd` + `economy_manager.gd` + `faction_manager.gd` → `scripts/world/grid_world.gd` → `scripts/units/unit.gd` → `scripts/controllers/player_controller.gd` + `ai_controller.gd`.

For implementation details, see `improvements/revamp.md`.
