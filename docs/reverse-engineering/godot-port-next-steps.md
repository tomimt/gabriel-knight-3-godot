# Godot Port — Next Steps Roadmap

Ordered by dependency and impact. Cross-referenced against
[gk3-game-logic-analysis.md](gk3-game-logic-analysis.md) evidence.

## Engine version

- [x] Godot 4.8 test (2026-12-11): headless import is clean, all 85 scripts compile,
  and the real-data suites give the same results as on 4.7.2. Checked against the
  [4.8 migration guide](https://docs.godotengine.org/en/4.8/tutorials/migrating/upgrading_to_godot_4.8.html):
  the project uses none of the changed APIs. One fix: 4.8 adds a built-in Alt+Enter
  fullscreen toggle (`ui_toggle_fullscreen`) that would clash with `GameSettings`'
  own F11/Alt+Enter handler, so `display/window/size/enable_toggle_fullscreen_shortcut`
  is off in `project.godot`.
- [x] Godot 4.7.2 test (2026-12-06): headless import is clean. All synthetic and
  real-data suites give the same results as on 4.5.1. A 30-minute play session
  (scene changes, save load, timeblock change, Sidney) found no 4.7.2 regressions.
- [ ] Later, low priority: 4.7 should improve shadow handling and the like.
  Check whether it helps the real-time character shadows, shadow acne/bias and
  the shadow-light passes ("Real-time character shadows", "Shadow acne on
  props"). Not a priority at the moment.
  - 4.7.2 is a maintenance release
    ([release notes](https://godotengine.org/article/maintenance-release-godot-4-7-2/)).
    Its only rendering change is "Fix PCSS shadows using shadow range begin in
    the wrong space" (GH-120774). PCSS (soft shadows from the light size) may not
    apply to the GL Compatibility renderer this project uses; check before relying
    on it. The notes list no changes to audio, fonts, Image or GDScript, and no
    known incompatibilities with 4.7.1.
  - Feature releases ([4.7](https://godotengine.org/releases/4.7/),
    [4.6](https://godotengine.org/releases/4.6/), read 2026-12-06): neither page
    lists shadow changes or a change stated for the Compatibility renderer.
    Possible leads:
    - 4.7's new AreaLight3D ("softer shadows and more realistic reflections";
      the renderer isn't stated, so check Compatibility support).
    - Per-pass environment uniform buffers (4.7).
    - Octahedral reflection probes and the SSR overhaul (4.6).
    The 4.6 glow change (blended before tonemapping, Screen the default) doesn't
    affect this project: it uses no Environment glow, tonemap or reflection
    probes. No breaking GDScript, audio or font changes are listed.
    Migration guides:
    [4.6](https://docs.godotengine.org/en/stable/tutorials/migrating/upgrading_to_godot_4.6.html),
    [4.7](https://docs.godotengine.org/en/4.7/tutorials/migrating/upgrading_to_godot_4.7.html).
    When this comes up, read the Compatibility renderer's shadow notes in the
    4.6/4.7 changelogs, not just the release pages.

## Phase 1 — Game state core (prerequisite for everything)

The port has no game-progress state at all: no score, no flags, no timeblock
tracking, no inventory state. Sheep scripts cannot run without these.

- [x] `scripts/game_progress.gd` (autoload singleton `GameProgress` in project.godot)
  - Score: `score` / `max_score = 965`, label-keyed dedup (`score_events: Dictionary`)
    per recovered evidence (label format `e_110a_r25_tape`).
  - Flags: `Dictionary[String, bool]` with case-insensitive keys; unknown flag reads
    return `false`, matching the binary's `"Unknown"` sentinel / index -1 behavior.
  - Timeblock: `current_timeblock: String` (e.g. `"110A"`), `last_timeblock`,
    and a `timeblock_changed` signal. Parsing helper day/hour/AM-PM.
  - Chat/topic/noun-verb counts: `Dictionary` per category (needed by dialogue).
  - `save_state()` / `load_state()` to `user://` for restore support.
  - Tested: `tests/test_game_progress.gd` — 34 checks, 0 failures (Godot 4.5.1 headless).
  - Wired: [main.gd](../scripts/main.gd) sets the timeblock on start;
    [game_hud.gd](../scripts/game_hud.gd) shows a live score label.
- [x] `scripts/inventory_manager.gd` (autoload `InventoryManager`)
  - Per-actor item sets (case-insensitive), one active item per actor (or none),
    items listed alphabetically for UI (matches the original's std::set ordering).
  - Removing the active item clears the selection; signals: item_added / item_removed /
    active_item_changed.
  - Item validity is art-driven (INV_<item> texture probe via asset_loader), permissive
    when no asset data is loaded.
  - `save_state()` / `load_state()`; default (player) inventory persisted under the
    reserved `__player` key (ConfigFile keys can't be empty).
  - Tested: `tests/test_inventory_manager.gd` — 28 checks, 0 failures.
  - Wired: [game_hud.gd](../scripts/game_hud.gd) inventory strip refreshes on
    item_added/item_removed.

## Phase 2 — .shp script loading

Currently zero Sheep support in the port. Binary evidence says the format is:
`GK3Sheep` magic + 8 sections (SysImports, SheepImports, SheepExports, StringConsts,
Variables, Functions, Code, line numbers).

- [x] `scripts/sheep_script.gd` — parser (`class_name SheepScript`)
  - Validates `GK3Sheep` magic (evidence: parser FUN_005a4484 checks it before sections).
  - Section iteration in header-offset order; duplicate section = error (original throws).
  - Exposes: sysimports (name + return/arg types), string constants, variables
    (int/float/string with defaults), function name -> bytecode offset map, raw bytecode.
  - Cross-checked against gengine `SheepScript.cpp` Parse* methods.
  - Tested: `tests/test_sheep_script.gd` — 26 checks, 0 failures (synthetic blobs).
  - Integration: `tests/test_sheep_real.gd` — 8 real .shp parsed from the BRN archives
    (e.g. ARM202P.SHP: 43 sysimports, 166 strings, 32 funcs, 8,791 bytecode bytes).
    All 225 .shp assets are LZO type-2; they read through the existing
    `gk3_lzo_extract.exe` bridge.
  - **Fixed 2026-12-01:** name length prefixes (u16) do *not* include the null
    terminator (gengine `ReadString16` + `Skip(1)`). The old parser dropped the last
    character of every sysimport/variable/function name and shifted every later field
    by one byte (wrong arg types, misread function table: ARM202P showed 3 funcs instead of 32).
- [x] `scripts/sheep_vm.gd` — interpreter core (`class_name SheepVM`)
  - Full opcode table 0x00–0x34 ported from gengine `SheepVM::ContinueExecution`.
  - Shared per-script instances (variables visible across functions while any thread
    uses the script), threads with wait blocks + wait counters, notify links that
    detach on stop, tags inherited by child threads, `evaluate()` for NVC conditions
    ($n/$v in variables 0/1), `$`-suffix + case-insensitive function lookup.
  - Sysfuncs registered by name as Callables (`register_sys_func`); waitable ones
    call `add_wait()` and fire the returned Callable on completion.
  - Deviations from gengine (its bugs): undeclared sysfuncs still pop args; no double
    release when a thread is stopped mid-sysfunc; modulo by zero → 0; `Yield` resumes
    on `tick()`; instruction budget (default 1M per run) stops runaway loops.
  - `SheepVM.disassemble(script)` for debugging/validation; `trace` flag logs execution.
  - Tested: `tests/test_sheep_vm.gd` — 49 checks, 0 failures (hand-assembled bytecode).
  - Integration: `tests/test_sheep_vm_real.gd` — all 224 compiled .shp scripts:
    147,223 instructions statically validated (opcodes, operands, branch targets,
    variable types), all 1,481 functions executed with stubbed sysfuncs, 0 problems.
    17 background-loop functions hit the instruction budget, as expected under
    non-blocking stubs. GK3.SHP is uncompiled Sheep source (barn build script), skipped.
  - Save games: `get_persist_threads()` / `restore_threads()` persist blocked threads
    and restart them from `wait_block_code_offset` (gengine SheepVM::OnPersist), with
    their variables and stack; runtime-compiled NVC/SIF scripts are saved as source.
- [x] `scripts/sheep_api.gd` — SysFunc registry (`class_name SheepAPI`, a Node that
  owns a `SheepVM` and drives its timers/`tick()` from `_process`)
  - 70 sysfuncs with real semantics, ported from gengine SheepAPI*.cpp:
    Sheep core (Call/CallSheep/CallDefaultSheep/CallGlobal/CallGlobalSheep, layer tags,
    current sheep name/function), GameLogic (score, flags, game variables,
    noun-verb/topic/chat counts, wait timers, game timers, verb modality, time
    multiplier, inclusive random ints), LocTime (time/location queries and changes,
    actor locations, ego location counts), ego (SetEgo/IsCurrentEgo/GetEgoName),
    inventory (ego/Gabe/Grace queries, take/combine/status/active item).
  - Engine-facing requests are signals with a `done` Callable
    (`location_change_requested`, `timeblock_change_requested`,
    `scene_function_requested`, ...). With no handler connected they complete
    immediately and update `GameProgress`, so scripts run headless.
  - `$` suffix added when missing (gengine CallSheep; GK3.exe FUN_004abf91).
  - `GameProgress` gained: score table lookup for `change_score(label)`, an ego with
    per-ego noun-verb/topic counts, count setters, and LocationManager-style location
    state (current/last, actor locations, visit counts per timeblock and overall).
  - Score table: read at runtime from the user's GK3.exe by `scripts/gk3_exe_tables.gd`
    (see analysis doc, "Score event table"); nothing copied into the repo.
  - Tested: `tests/test_sheep_api.gd` — 65 checks, 0 failures (every sysfunc driven
    through bytecode).
  - Integration: `tests/test_sheep_api_real.gd` — score table validates (385 events,
    978 points); all 275 literal ChangeScore labels in shipped scripts are in it;
    1,470 of 1,481 functions finish through the real API with simulated timer time,
    11 are endless background loops (maids, drive-bys, followers) as expected.
  - Shipped scripts import 139 distinct sysfuncs; all are registered now (Phase 3,
    "The remaining sysfuncs"). The VM still warns once per unknown name and counts
    calls in `vm.unimplemented_calls`.
  - Call kind 2 (attach-or-start, FUN_005a0e92) is the exe's preload scan: it runs a
    function with explicit gotos skipped, attaching to a function already being
    scanned. Only PreloadEntireSheepFile and CallSheep/ExecCommand called during
    preloading use it. The port doesn't preload, so it isn't needed (analysis doc,
    "Sheep call dispatch"). Location/actor name validation: done, see
    "Location/actor name validation" below.
  - The HUD inventory strip shows the current ego's inventory (scripts use explicit
    "Gabriel"/"Grace" inventories).

## Phase 3 — Scene logic integration

Finding: scene logic is not "run r25.shp on load". NVC action scripts, NVC
[LOGIC] cases and SIF section conditions are Sheep *source* that GK3 compiles at
runtime, so a Sheep compiler was the prerequisite.

- [x] `scripts/sheep_compiler.gd` — Sheep source -> SheepScript (`class_name SheepCompiler`)
  - Grammar/codegen from gengine sheep.l/sheep.yy/SheepScriptBuilder; argument
    conversion matches the original compiler's shipped output (IToF after all args
    are pushed, deepest first); `yield;` statement (used by DIN106P.NVC, missing
    from gengine's lexer); eval husk for conditions (n$/v$).
  - Signatures: all 302 SysFunc records read from GK3.exe at runtime
    (`GK3ExeTables.load_sysfunc_signatures`), see analysis doc.
  - Tested: `tests/test_sheep_compiler.gd` — 36 checks, 0 failures.
  - Integration: `tests/test_sheep_compiler_real.gd` — every runtime fragment in
    the game compiles: 6,042 NVC scripts, 1,286 [LOGIC] cases, 981 SIF conditions.
- [x] `scripts/action_manager.gd` — NVC action sets (`class_name GK3ActionManager`)
  - NVC parsing (commas inside scripts, missing '}' repair), timeblock ranges from
    names (HAL_ALL / HAL_12ALL / HAL110A04P / HAL106P), built-in cases (ALL,
    GABE_ALL, 1ST_TIME, OTR_TIME, TIME_BLOCK(_OVERRIDE), DIALOGUE_TOPICS_LEFT...),
    custom [LOGIC] cases, gengine's priority order and custom-case tie-breaks,
    one action at a time, topic/chat counts on finish.
  - Tested: `tests/test_action_manager.gd` — 34 checks, 0 failures.
- [x] SIF conditions: `asset_loader.decode_gk3_sif` parses `[SECTION={cond}]`
  headers and skips blocks whose condition is false (it used to mangle them and
  drop every conditional block); collects [ACTIONS].
  - The scene variant now comes from the SIF: R25 at 110A loads `R25_M.SCN`
    (morning lightmaps) instead of the guessed `R25_A`. R25 shows 58 models at
    110A instead of 37.
- [x] Scene enter (`scripts/scene_logic.gd`, `class_name GK3SceneLogic`): sets time and
  location before SIFs are read, loads action sets in gengine order (inventory ->
  general SIF if for timeblock -> timeblock SIF -> global), bumps the ego's
  location count, runs SCENE:ENTER. R25 110A plays `TIME_BLOCK_START`
  (`wait CallSheep("r25_all", "DoYawnScene$")`) on the first visit.
- [x] Noun/verb interaction (minimal): clicking an entity proxy opens a verb menu with
  the verbs that have a valid action now; choosing one runs it (e.g. DRESSER:OPEN
  -> case DRESSER_CLOSED -> `R25_ALL:OpenCloset$`).
- [x] Location/timeblock changes from Sheep: `SetLocation`/`SetTime` stop the scene's
  threads, reload the scene and release the caller (R25 -> HAL via HALL_DOOR:OPEN;
  `SetTime("102P")` reloads HAL with the 102P action sets).
- [x] Action bar (`scripts/action_bar.gd`, `class_name GK3ActionBar`; icons from
  `scripts/verb_manager.gd`, `class_name GK3VerbManager`)
  - VERBS.TXT parsed at runtime (88 verbs, 104 inventory items, 89 topics); entries
    without textures (CLICK) are not bar verbs (gengine VerbManager).
  - `GK3ActionManager.get_actions`: ANY_OBJECT actions overridden by the noun's own
    and by GK3's hard-coded group nouns (EMILIO -> BRIDGE_PLAYERS, LSR_* -> LSR...),
    Z_CHAT dropped when TALK is offered (gengine GetActions).
  - Bar order [verbs A-Z][active inventory item][CANCEL], centered on the pointer;
    PICKUP hidden while the inventory shows; custom NVC CANCEL actions; click outside,
    right-click or any key cancels; hidden when a background action starts. A SIF
    model's predefined `verb=` runs its action without the bar (gengine Scene::Interact).
    Scene clicks are ignored while an action plays.
  - Tested: `tests/test_action_bar.gd` — 40 checks (incl. INSPECT, modal/cancel), 0 failures.
- [x] Approaches (`scripts/approach_planner.gd`, `class_name GK3ApproachPlanner`;
  carried out by `interpreter._execute_scene_action` and the walker in
  `player_character.gd`), gengine Scene::ExecuteAction:
  - WalkTo (exact, ends on the position's heading), NearModel (walk toward the
    model; within 60 units just turn), TurnToModel, WalkToSee (turn if already in
    view: within 200 units and a ray from the head reaches one of the AABB's face
    centers; else walk until it comes into view). Near/Region/TurnTo run immediately.
  - Walks take a finish callback; a new click drops the pending action. No walker
    boundary yet: a blocked walk ends where it is and still runs the action.
  - Anim approaches (every R25 open/close) walk to the anim's first-frame pose: hip
    point + facing from the ego's ACT frame 0 (gengine WalkToAnimationStart); without
    animation data they approach the clicked object like NearModel.
  - Verified in R25: DRESSER:OPEN walks across the room to the armoire; BATHROOM_DOOR:
    OPEN walks to TO_B25 (heading 47.2) and the script then enters B25; COUCH:SIT and
    the nightstand turn in place; PLANT/BED:LOOK are already in view and turn.
  - Tested: `tests/test_approach_planner.gd` — 19 checks, 0 failures.
  - Fixed along the way: actor .MOD bounds included the undrawn hip/shoe "axes"
    vertices (origin + 60-unit axis tips), so Gabriel measured 131 units instead of
    ~75 and his collision capsule stuck in R25's 99-unit ceiling — he jittered while
    idle and couldn't walk. Bounds now come from drawn triangles; the capsule is
    sized from the body (radius = height / 8) and keeps its bottom 30% off the floor.
- [x] INSPECT / INSPECT_UNDO (gengine Scene::Interact, Scene::InspectObject,
  GameCamera::Inspect/Glide)
  - Every bar gets INSPECT in front (INSPECT_UNDO while that noun is inspected; an
    NVC-defined INSPECT is kept; never both). They run as custom actions
    `wait InspectObject()` / `wait UnInspect()` (`GK3ActionManager.execute_custom_action`).
  - Sysfuncs: InspectObject (active object), DefaultInspect(noun),
    InspectModelUsingAngle(noun, camera), Uninspect — waitable until the glide ends.
  - Camera: the SIF `[INSPECT_CAMERAS]` entry for the noun, then for the model names
    carrying it (now parsed into their own list, labelled by `noun=`/`model=`; first
    match wins, general SIF first); else a computed view (actors: 50 units in front of
    the head; objects: along the current view line, distance = largest AABB side /
    sin(fov)). 0.25 s glide there and back to the saved view.
  - Verified in R25: DRESSER glides to its SIF camera (armoire framed), INSPECT_UNDO
    glides back to the exact start view, BED (no camera) gets a computed view.
  - Tested in `tests/test_action_bar.gd` (now 37 checks, 0 failures).
- [x] Topic bar and `talkTo` chaining (gengine ActionManager::OnActionExecuteFinished,
  ShowTopicBar, OnActionBarCanceled)
  - After a user-initiated action: TALK -> topic bar for the noun; `talkto=X` -> X's
    TALK if X has topics left, else X's topic bar; a topic (T_*) -> topic bar again;
    Z_CHAT -> end conversation; any action during a conversation -> topic bar.
    Game timers run background actions (no chaining); TriggerNounVerb runs a normal one.
  - Topic bar: the noun's remaining topics (topic icons from VERBS.TXT) + an NVC
    custom CANCEL, shown where the last bar was; topics run without approach. No
    topics left -> end conversation. Every dismissed bar runs GLB_ALL's
    `CodeCallEndConv$` (gengine OnActionBarCanceled).
  - SetVerbModal (modal bars can't be dismissed), StartVerbCancel/StopVerbCancel
    (CANCEL button; on by default, as in gengine), SetConversation/EndConversation
    (participant fidgets, initial/final dialogue cameras, enter/exit anims — the
    caller waits for them).
  - Verified in LBY 110A: JEAN:TALK walks to To_Desk, SetConversation(GABEJEAN0), topic
    bar [RLC, two men/trunk, CANCEL]; T_RENNES_L_C plays and the bar returns with the
    remaining topic; CANCEL ends the conversation.
  - Tested: `tests/test_action_manager.gd` — 45 checks, 0 failures.
- [x] Walker boundary (`scripts/walker_boundary.gd`, `class_name GK3WalkerBoundary`;
  gengine WalkerBoundary)
  - SIF `[GENERAL] boundary=<tex>, size={w,h}, offset={x,z}` (now parsed); the 8-bit
    BMP's palette indices are regions: 0..7 walkable (higher = nearer a wall), 255
    outside, 8/9 blocked by default. Custom BMP reader keeps the indices (Godot's
    loader converts to RGB).
  - Paths: BFS over the pixel grid (8 neighbours, every 4th pixel, halving to 1 when
    no path is found), nodes pushed away from walls, straight-line-walkable nodes
    dropped; unreachable goals end at the closest reachable node. Nearest walkable
    point: outward ring search clipped to the map (gengine scans every pixel; 2.6 s
    -> 26 ms on RC1's 392x507 map). Unlike gengine, every search starts at step 4
    again (a GDScript BFS at step 1 is slow on big outdoor maps; ~0.2 s for an
    unreachable cross-map goal on RC1).
  - Floor clicks walk only when the nearest BSP hit is the SIF floor model
    (2026-12-06; `interpreter._floor_click_target`). gengine `Scene::Interact`
    uses `BSP::RaycastNearest(forWalk)` and compares the hit name with
    `GetFloorModelName()`. The floor model's surfaces count even when it is
    hidden (`BSP::SetFloorObjectName` sets walkHitTest). Any other surface
    swallows the click. Before, any solid surface walked to the nearest
    walkable spot under it.
    - TE3 bug: the floor model `te3_floor02` is only the altar top (5
      triangles at y -214). The boundary joins the entry ledge (y 27), the pit
      (te3_floor, y -559) and the exit corridor into one region, and no floor
      triangle lies under any of it. Clicking the pit floor or a wall walked
      Gabriel off the ledge at ledge height (walking in the air). Clicking the
      noun-less stone door prop (te3_stonedoor) walked him through it.
    - Checked with a 32x18 click grid per scene. TE3: walk clicks 79 → 0. R25,
      LBY, DIN, CSE, TE1 and PLO keep their floor areas; walls, ceilings and
      furniture no longer start a walk.
  - Clicks and hover hit BSP polygons only on their front side (2026-12-06;
    `GK3SceneObjects.faces_ray`, used by `pick`, `pick_any`, `solid_hit_t` and
    the floor-model test; `interpreter._click_solid_hit` is the occluder for
    clicks and hover). gengine `BSP::RaycastPolygon` skips back-side hits.
    GK3.exe's click path (`FUN_00500642`) uses the same BSP ray through
    `FUN_0052a0e2` → `FUN_00548320`. The physics shape stays double-sided for
    walking, so the click occluder no longer comes from it for BSP surfaces.
    - TE6 bug: the fight cameras sit outside te6_walls. Every click hit the
      wall's back face, which isn't rendered, so after the talisman Gabriel only
      said "I don't have time for that now!" (`GK3HolyScene.on_click`: any name but
      te6_floor/dem/tomb) and couldn't retreat. Click grid at the fight camera:
      te6_walls 547/576 → floor 250, demon, Gabriel and Montreaux as drawn.
    - Our BSP triangles wind opposite to gengine's: a floor seen from above
      has (b − a) × (c − a) pointing down. R25, LBY, GRI, TE1 and TE3 click
      maps (48x27, by noun) are unchanged.
    - The ego stays clickable: GK3.exe's raycast gathers every object with a
      model and the +0x54 flag whose screen rect holds the mouse
      (`FUN_0052bbfb` over the three actor lists), with no ego exclusion.
  - Used by floor clicks (nearest walkable spot), every ego walk (`_walk_ego` ->
    `player_character.walk_path` waypoints), NearModel (nearest walkable point to the
    model); exact walks (WalkTo, Anim start poses) end on the exact spot even off the
    map (gengine mustReachDestination).
  - Sysfuncs: WalkerBoundaryBlockModel/UnblockModel (model AABB rectangle),
    WalkerBoundaryBlockRegion/UnblockRegion.
  - Fixed along the way: an actor placed by Sheep while a move anim still played was
    synced back to the old model spot when the anim ended; now the model follows the
    actor (gengine SetPosition -> SetModelPositionToActorPosition).
  - Verified: every tested scene loads its boundary (R25, HAL, LBY, B25, RC1, DIN, R33,
    CHU, PLO, MCF, LHE, BEC, TR1); in R25 the path to TO_HALL routes around the
    furniture, a click inside the bed walks to the nearest walkable spot, and the
    dresser/nightstand/bathroom approaches end on their exact spots.
  - Tested: `tests/test_walker_boundary.gd` — 17 checks, 0 failures;
    `tests/test_approach_planner.gd` — 19 checks.
  - Other walkers are path obstacles (20-unit radius, gengine WalkerBoundary
    mWalkers); NPCs walk too (see "Dialogue, sounds, ...").
  - Floor height from the SIF floor model only (2026-12-05; gengine
    `BSP::GetFloorInfo` with `mFloorObjectIndex`, used by `Walker`, `GKActor`,
    `GameCamera`). `decode_gk3_sif` reads `floor=`. `interpreter._floor_model_faces`
    restricts `scene_floor_faces` to that object (all solid faces if it is missing).
    SetScene/binocular overrides use BINOCS.TXT `FLOOR=` (else the scene's floor)
    and restore it afterwards. Before this, floor height used every BSP triangle:
    in DIN 106P (Vit_Wil_Overhear$), Buchelli rose to 18–38 units leaving his seat
    and reaching Wilkes's chair. Now he stays at floor height (max 2.1).
    Tested: `tests/test_scene_asset.gd` 12 checks.
  - Ego follows walker-boundary paths without physics collisions (2026-12-05;
    gengine `Walker` has no collision, the path is the only constraint;
    `player_character.collide`, off whenever the scene has a walker boundary).
    Before this, the CharacterBody3D slid along BSP collision and gave up after
    0.35 s without progress. In R25 106P (MoseGrace1st$: WalkTo GABRIEL TALK_GRACE),
    Gabriel caught on the plant and stopped at (203, 179), 94 units short, so the
    conversation cameras showed an empty spot. He now ends on TALK_GRACE. The path
    still brushes the plant's leaves, because the 64x64 walk map lets the leg
    graze the blocked edge (gengine's line check is the same). Scenes without a
    walker boundary still collide.
    Tested: `tests/test_player_walk.gd` — 6 checks, 0 failures.
  - SCN without `BSP=` uses its own name as the BSP (2026-12-05; gengine
    `SceneAsset`: "default to the asset name with no extension").
    `decode_gk3_scene_asset(data, asset_name)`. Before this, the interpreter fell back
    to the location's plain BSP, e.g. DIN.BSP instead of `DIN_106P(C)_207A-202P_205P(B)`.
    DIN's variants have different chairs (106P(c) has dinchair03/06, DIN.BSP has 02/04),
    so Buchelli's absolute VitDinSitDownB/VitDinSitFig1b pose at Wilkes's table sat on a
    chair that isn't there in the original. The lightmaps (`<scene>.MUL`) didn't match
    the geometry either. Now his seated pose sits in dinchair06.
  - Texture names with a dot (2026-12-05; gengine GEngine.cpp asset name resolver: a
    name has an extension only if it ends in "." plus three characters).
    `asset_loader.has_asset_extension` is used by `find_asset` and the texture
    resolvers (`_resolve_texture_asset_name`, `_texture_by_name`). B31_BUTTCREAM's
    "PREP.HTOP"/"PREP.HTUBE" were read as having the extensions HTOP/HTUBE, never got
    ".BMP", and the tube on B31's sink drew untextured. It's now labelled
    "Suppuration-H".
  - Shipped-data bug fixes (deliberate deviations from the original data):
    `scripts/data_fixups.gd` (`GK3DataFixups`). Each entry matches the shipped text
    exactly. SIF section conditions are fixed in `asset_loader.decode_gk3_sif`, NVC
    [LOGIC] cases in `action_manager.parse_nvc`, font line heights in
    `GK3BitmapFont.line_height`; text
    typos with `fix_text`.
    - ESIDNEY.TXT [Translate Screen] AbbeTapeT1, the Arnaud tape translation
      (2026-12-05): "spreak" -> "speak". Applied in `interpreter._sidney_string`.
    - DIN207A.SIF [MODELS] (2026-12-05). The breakfast diners' table props use the
      diners' [ACTORS] condition without its final `|| !GetFlag("vampire")`.
      Once the tour is set up (KnockMosTour, Grace's buthane/t_tour_group and
      abbe/t_introduce topics, HBHG book) but before "vampire" is set, the diners
      sat and ate with every plate, fork, glass and cup missing (5 actors / 0
      models). The fix adds the term, so the props follow the diners. Topic counts
      are per ego (gengine `GameProgress::GetTopicCount`), as here.
      Verified with the reporter's save: 5 actors / 45 models.
      Tested: `tests/test_data_fixups.gd` — 11 checks (both fixes).
    - MS3_ALL.NVC [LOGIC] LOOKED_UP_ASMODEUS_ON_SIDNEY (2026-12-06). It repeats
      NOT_LOOKED_UP_ASMODEUS (`!GetFlag("Asmodeus") && IsCurrentEgo("GRACE")`).
      Before the Sidney search, both matched and the alphabetical tie-break
      played the "after" line ("That's Asmodeus, demon guardian of lost
      treasure"). After it, neither matched, so Gabriel's ego-less
      NOT_SEEN_DEVIL_IN_CHURCH line ("an angel holdin' a devil in chains")
      played for Grace. The original has the same bug. Fixed with
      `GK3DataFixups.fix_nvc_logic`, applied in `action_manager.parse_nvc`, which
      drops the `!`. Tested: `tests/test_data_fixups.gd` now 20 checks;
      regression `tests/regression/ms3_307a_asmodeus.txt` (3 checks), using the
      harness's new `expect case <noun> <verb> <case>`.
    - F_TIMES_R_I_12.BMP font line height (2026-12-06). Sidney's italic Times
      (F_TIMES_I.FON, used on Search pages) is 491x51 with Line Count=3. Its lines,
      though, are 16 rows apart (markers on rows 0/16/32, 3 padding rows). The
      loader steps by height / Line Count (GK3.exe `FUN_00495908`, gengine
      `Font::Load`), so 51/3 = 17 missed line 2. Only 74 of 181 glyphs loaded,
      and punctuation and accented letters were taken from the wrong line.
      `GK3DataFixups.font_line_height` gives 16 when the name and size match;
      `GK3BitmapFont.line_height` uses it for the scan, the marker clearing and the
      glyph height. Now 181/181 glyphs, glyph height 15 like F_TIMES.
      Tested: `tests/test_data_fixups.gd` now 15 checks; `tests/test_fonts.gd` now
      84 checks.
    40 of 229 shipped SCNs have no `BSP=`; all have a same-named BSP. The DIN_* and
    MOP_102P_WITH(OUT)VES01 variants actually change.
    Tested: `tests/test_scene_asset.gd` 15 checks.
  - Sound names (2026-12-06): `asset_loader.sound_asset_name` turns a bare name
    into `<name>.WAV` (gengine `GEngine.cpp` types Audio by ".WAV").
    `interpreter._sound_stream` used to try the bare name first. `find_asset`
    guesses extensions (.bmp/.act/.anm/.gas/...), so CS8Fire.STK's "TE4Fire"
    found TE4FIRE.GAS, a 26-byte text file. FFmpeg rejected it and CS8's fire
    was silent. Found during the Godot 4.7.2 test session.
    Tested: `tests/test_scene_asset.gd` now 18 checks.
- [x] Scene objects (`scripts/scene_objects.gd`, `class_name GK3SceneObjects`)
  - BSP object names and each surface's object index are parsed; the object id is
    baked into vertex COLOR (mesh cache `meshes_v3`), and the lightmapped shader
    discards hidden objects via a mask texture — no mesh split needed.
  - The ego is clickable (2026-12-06): `interpreter._pick_ego` tests the ray
    against the ego's current mesh (`Body`), and the ego wins when nearer than the
    picked object. It feeds both clicks and the hover cursor. gengine's
    GameCamera raycast (`Scene::Raycast`, no ignore list) includes every actor.
    Before this, an inventory item couldn't be used on Gabriel/Grace: on day 3
    7 AM the coordinate fixing device (GPS) couldn't be used on Grace at LER,
    which blocks UseCoordLER and the timeblock. Verified with a windowed run:
    the pick returns GRACE and the action shows the GPS readout. Regression:
    `tests/regression/ler_307a_gps.txt` (2 checks; it guards the ShowCoord/
    HideCoord toggle, not the click).
  - Scene models stay clickable under a SetScene/binoculars override BSP
    (2026-12-06): `GK3SceneObjects.adopt_states` carries the scene's states over
    by object name. Previously only hit tests carried over. gengine
    `Scene::Raycast` casts against the override BSP (`GetBSP`) and maps the hit
    name to the scene's BSPActors. `Scene::OverrideSceneAsset` re-enables the
    hit tests, and a fresh BSP draws every surface, so scene models are drawn
    even if hidden in the scene but keep their BSPActor's interactivity.
    (Changed 2026-12-10: hidden scene models now stay hidden, see the TE4 entry
    under "Still open from Phases 1-3".) Bug:
    at GRI303P the light switch (`gri_all` `light`) runs
    `SetSceneNoPreloadTextures("gri_b")`. After that the car, doors, crates,
    toolbox and switch had no noun, so CAR LOOK (GRI303P.NVC) couldn't be
    reached. Verified with a windowed run from the LIGHT_CAR camera: before,
    0 of 105 rays over the car picked it; after, 105 of 105, and the click
    opens the verb bar.
  - SIF models: `type=scene` = visible/clickable BSP object, `hidden` = neither;
    `type=HitTest` = never drawn, clickable unless hidden (gengine
    Scene::CreateSceneModel). Walk collision is rebuilt from visible non-hit-test
    geometry. Fixes the light-blue box above R25's wardrobe; R25 at 110A shows
    the made bed and hides the sheet-only/unmade variants.
  - Clicking: a CPU ray pick over clickable objects (BSP triangles and prop/actor
    triangles) opens the verb menu; floor clicks still walk.
  - Tested: `tests/test_scene_objects.gd` — 40 checks, 0 failures.
- [x] Actors and props at their GK3 locations
  - Props/gas props render their own .MOD, which is authored in world space
    (gengine GKProp sets no position). Actors stand at their SIF `pos=` position
    with its heading; actors without a position keep their authored world-space
    pose (LBY Emilio seated in his chair). World-space nodes are children of
    BSPPreview, so GK3 coordinates/headings apply directly.
  - Conventions verified in R25/LBY renders: heading 0 = +Z (LBY FR_RC1 = 0 enters
    the lobby, TO_RC1 = 180 faces the door); models face -Z in model space (gengine:
    "actors face +Z, but their models face -Z"), so placed actor meshes turn 180°.
  - Sysfuncs: InitEgoPosition (also cuts to the position's camera), SetActorPosition,
    ShowModel/HideModel, ShowSceneModel/HideSceneModel, Enable/DisableHitTestModel,
    DoesSceneModelExist, IsSceneModelVisible. R25 110A: PlaceEgo$ puts Gabriel at
    START framed by the START camera; LBY from R25: Gabriel at FR_RC1, Jean behind
    the front desk, Emilio seated.
  - Fixed along the way: floor snapping cast from far above and put Gabriel on the
    ceiling/roof (now casts from just above the position, also per frame); the
    player capsule was half sunk into the floor; SIF camera yaw was off by 180°
    (GK3 yaw 0 looks along +Z; Godot yaw = PI - yaw after the X mirror).
- [x] Animation core (gengine Animation/VertexAnimation/Animator/VertexAnimator)
  - `scripts/vertex_animation.gd` (`GK3VertexAnimation`): .ACT parser — per frame and
    mesh: submesh vertex poses (raw, or 1/2/4-byte deltas), mesh-to-local transforms,
    bounds; closest-previous-pose sampling. ACTs are Barn zlib (type 1) assets:
    `asset_loader._read_zlib_asset` (u32 size, 4 unused bytes, zlib stream).
  - `scripts/gk3_animation.gd` (`GK3Animation`): .ANM parser — HEADER, ACTIONS
    (absolute placement: worldToModel + rotY(heading) * modelToActor), S/MVISIBILITY,
    S/MTEXTURES, SOUNDS, OPTIONS FRAMERATE, GK3 keywords (CAMERA used).
  - `scripts/model_rig.gd` (`GK3ModelRig`): live .MOD pose (mesh transforms + mesh-space
    vertices, from `decode_gk3_model`'s new `local_vertices`/`transform`); poses persist
    after an anim ends. Floor point and facing from CHARACTERS.TXT hip/shoe axes.
  - `scripts/animated_model.gd` (`GK3AnimatedModel`): one vertex anim at a time per
    model; absolute anims place the model, relative ones start at the actor;
    move/absolute anims sync the actor to the model's floor point and facing at the
    end; "anchored" playback pins walk cycles to the moving body.
  - `scripts/animator.gd` (`GK3Animator`): ANM playback (frame 0 at start, 1/fps per
    frame, loops wrap one frame early, finish callbacks), Sample for init anims,
    stop; visibility/camera nodes as signals. `scripts/character_config.gd` parses
    CHARACTERS.TXT.
  - Interpreter: models become animated on first use (prop, actor, or ego — the
    player's mesh follows the model transform via its global transform); SIF
    `initanim=` sampled at scene start; sysfuncs StartAnimation, StartMoveAnimation,
    LoopAnimation, StopAnimation, StopAllAnimations; ANM CAMERA nodes cut/glide.
  - Ego walk cycle: CHARACTERS.TXT ContAnim (Gabwalk) loops anchored while moving,
    StopAnim on arrival; walk speed comes from the cycle's hip travel (49.9 units in
    1.33 s ≈ 37 units/s — the old fixed speed was ~10x too fast).
  - Verified in R25: init anims put the chair, dresser doors, drawer, window etc. in
    place; SCENE:ENTER plays GabYawn; DRESSER:OPEN walks Gabriel to GabR25Arm1's start
    pose facing the armoire, the doors swing open with his arms, and stay open.
  - Tested: `tests/test_animation.gd` — 39 checks, 0 failures (synthetic ACT/ANM).
    `tests/test_animation_real.gd`: 4063/4066 ANMs (3 shipped empty), 5796/5798 ACTs
    (2 not ACT data) parse; 15 of 1618 ACTs checked against their MOD were authored
    for another model revision (Grace "GRA_GRA R33GPS*"), which the rig skips per
    submesh; VI2's CHARACTERS.TXT axes indices miss its model.
- [x] GAS autoscripts / fidgets (gengine GAS, GasNodes, GasPlayer, GKActor fidgets)
  - `scripts/gas_script.gd` (`GK3GasScript`): all commands — ANIM/ONEOF (chance %),
    WAIT, LABEL/GOTO/LOOP, SET/INC/DEC/IF, WALKTO/CHOOSEWALK, USE[S]/USETALK
    IPOS/CLEANUP/NEWIDLE/CLEARFLAG, NEWIDLE, WHENNEAR/WHENNOLONGERNEAR, DLG, LOCATION.
  - `scripts/gas_player.gd` (`GK3GasPlayer`): node loop (0 = continue, > 0 = wait,
    -1 = until callback; execution counter drops stale callbacks), distance
    conditions, cleanups on stop/interrupt, interrupt (cleanup, clear flag, walk to
    IPOS, interrupt anim, new idle). GAS anims are "autoscript" anims: they never
    override scripted anims on a model.
  - `scripts/fidget_controller.gd` (`GK3FidgetController`): idle/talk/listen slots
    (SIF actor `idle=/talk=/listen=`, gas prop `gas=`); actors without an init anim
    start idling at scene start (JAM never), gas props start their fidget.
  - Sysfuncs: SetIdleGAS/SetTalkGAS/SetListenGAS, StartIdle/Talk/ListenFidget,
    StopFidget (waits for cleanups), StartPropFidget/StopPropFidget.
  - A scripted (non-GAS) anim on an actor stops its fidget (gengine
    GKActor::StartAnimation). Deviation: idle fidgets restart once the action and the
    actor's anim are over (gengine only restarts them from scripts/dialogue, which
    leaves actors frozen after every walk).
  - Verified in LBY 110A: Gabriel breathes/fidgets (gabIdle), Emilio opens and reads
    his newspaper (EmlLbyPaperIdleFirst set by the scene script), both ceiling fans
    spin (gas props). In R25 Gabriel's idle stops for walks and DRESSER:OPEN and
    resumes after.
  - Tested: `tests/test_gas.gd` — 28 checks, 0 failures; `test_animation_real.gd`
    parses every GAS file.
  - Later done: NPC walking, DLG lines (localized YAKs), conversation talk/listen
    fidget switching.
- [x] Dialogue, sounds, textures, parenting, interpolation, walking (rest of the animation step)
  - Dialogue (`scripts/dialogue_manager.gd`, `GK3DialogueManager`; gengine
    DialogueManager): license plates -> localized YAKs (E + plate + 0-9/A-Z line),
    DIALOGUECUE chaining, Start/ContinueDialogue[NoFidgets], StartVoiceOver,
    StartYak, StartMom (E-prefixed .MOM, else plain), DIALOGUE nodes; SPEAKER
    switches talk/listen fidgets; captions (CAPTION/SPEAKERCAPTION, AddCaption*,
    ClearCaptionText) in a caption overlay.
  - Conversations: SIF [LISTENERS] participants get the conversation's talk/listen
    GAS and listen on SetConversation, restored on EndConversation; dialogue cameras
    ([DIALOGUE_CAMERAS], now parsed with [CINEMATIC_CAMERAS]) cut to the
    conversation's initial/final camera. CutToCameraAngle / ForceCutToCameraAngle /
    GlideToCameraAngle (gengine Scene::SetCameraPosition).
  - Conversation fidget order (2026-12-05; gengine `DialogueManager::SetConversation` /
    `EndConversation`). Entering: participants with a talk/listen GAS first interrupt
    their fidget (`GasPlayer::Interrupt` for talk: a playing anim with a USE CLEANUP
    finishes, then its cleanup plays), then the enter anim, then listen (else talk).
    Ending: slots restore at once; each participant idles after its exit anim
    (`interpreter._on_conversation_changed`). Before this, the idle/listen GAS started
    in parallel with the enter/exit anim. Its first anim was refused on the busy actor
    (`GKActor::StartAnimation` fromAutoScript) but its props still played: in DIN 106P
    (Vit_Wil_Overhear$, BUCHWILK) Wilkes's idle starts with wi2DinScotchA, so the
    bottle (scotchwi2) poured on its own.
    - Deviation (timing): an ANM finishes one frame before its vertex anims end, so
      the idle waits until the actor's scripted vertex anim has stopped
      (`_start_idle_when_free`).
    - Verified in DIN 106P, starting the overhear mid-pour: the pour finishes,
      ScotchB plays, then wi2dinsittalka. After wi2dinsittalkc, every pour plays
      on both Wilkes and the bottle (25/25 samples).
  - Idle restarts only where gengine restarts them (2026-12-05): when a walk ends
    (`Walker`, non-GAS walks only), at conversation end, at actor init, or from Sheep.
    A scripted anim only stops the fidget (`GKActor::StartAnimation`). It no longer
    restarts the idle when it finishes. `interpreter._restart_idle_after_walk`
    waits for the walk-stop anim and skips the restart if a scripted anim has taken
    over. Before this, every scripted anim's end and every finished action restarted
    the idle. In R25 106P (T_PrinceJamesMen), Mosely went back to his sitting
    MosR25Idle after each handshake choice (GabR25Shake*). Verified: after the
    choice-1 handshake he stays standing.
  - [x] Grace climbs the CS2 desk chair (212P; DESK_CHAIR CLIMB -> cs2212p Chair$:
    WalkToAnimation, StartAnimation GraCs2StndOnChr, idle GraCs2ChairIdle).
    The fix had four parts:
    - The ego's walk-stop anim started a frame after the walk ended, so it
      replaced the climb that the walk's callback had just started. The stop anim
      is now skipped if a scripted anim already owns the model (gengine's Walker
      never plays walk-end anims).
    - When a non-move anim ends, the actor now moves to the model's floor point and
      facing (`GK3AnimatedModel.stop`). This matches gengine, where OnLateUpdate
      runs SyncActorToModelPositionAndRotation every frame, and GK3.exe, which
      re-derives the actor from the feet while idle (FUN_00417e56(0)). Before,
      the next fidget started back on the floor.
    - The ego is only floor-snapped while walking or when placed, not where an anim
      left her feet (GK3.exe FUN_0041838e; `_ego_height_from_anim`, saved with
      the game).
    - Walks now interrupt the fidget first (gengine GKActor::WalkTo*/TurnTo ->
      InterruptFidget(false); `interpreter._interrupt_fidget_then`). The GAS
      cleanup GraCs2GetsOffchr plays, CLEARFLAG GraceOnChair and NEWIDLE
      GraCs2StandIdle apply, and then she walks. GAS walks don't interrupt.
    - Verified in CS2 212P: she stands on the seat (feet at y 18.2), fidgets
      there, and climbs down before walking off. DIN/LBY 110A and R33 112P NPCs
      are unchanged. `tests/test_animation.gd`: 67 checks.
    - Follow-up (LHI 202P, HandshakeB): after GabLhiChairStand, Gabriel sank
      ~18 units into the floor. The anim ends with him next to the desk, and
      `move_and_slide()` pushed the idle capsule down out of the furniture every
      physics frame. That push used to be undone by the floor snap. The player
      body now only runs `move_and_slide()` while it has velocity
      (`player_character.gd`). A restored "height from anim" position is no
      longer floor-snapped either.
  - [x] Larry walked out of LHE 202P about 53° off his path. His walk anims have no
    DOR_LAR act, so the anchored walk took its facing from the hip/shoe triangle
    of a mid-stride frame. gengine uses the facing helper whenever the actor
    walks (GetModelFacingDirection scenario A: `IsPlaying() ||
    IsWalkingExceptTurn()`), and the helper keeps the model's rotation. So a
    helper that never animated gives its bind-pose arrow
    (`GK3AnimatedModel.has_played`). Measured over a 457-unit LHE walk: -52.8°
    before, 0.6° after. `tests/test_animation.gd`: 71 checks (with the next item).
  - [x] ARM 202P froze after Gabriel's "Not at all." (ChatMosely$ waits on
    E0NK1239293.YAK). That YAK ships with `14\6,DIALOGUECUE`. `String.to_int()`
    skipped the backslash and read frame 146 of 17, so the cue never fired.
    - ANM/YAK numbers are now read like C `atoi`, as gengine does
      (`StringUtil::ToInt`): `GK3Animation.atoi`.
    - Nodes past the last frame are clamped to it (gengine
      Animation::ParseFromData). 28 shipped YAKs put their DIALOGUECUE past the
      end, e.g. E0V7CT44QS1 at frame 450 of 51.
    - `tests/test_animation_real.gd` now checks every YAK cue: 7400 YAKs,
      7377 cues, none past the end.
  - Lip sync (gengine FaceController): LIPSYNCH blends <face>_MOUTHnn onto the
    actor's <face>_FACE texture at FACES.TXT "Mouth Offset" (blinks were added later).
  - Sounds: ANM [SOUNDS] (2D, or 3D at a model or x/y/z with min/max distance; YAK
    VO lines), PlaySound (waits) / StopSound / StopAllSounds; WAVs decode with the
    FFmpeg fallback, cached.
  - Textures: MTEXTURES swap a model submesh's texture; STEXTURES redraw a BSP object
    as an overlay with the new texture and its lightmap (the BSP mesh groups by
    texture), the original masked out (`GK3SceneObjects.set_object_drawn`).
  - Parenting: relative anims named after another model (3-letter prefix) follow that
    model's transform (carried props). Frame interpolation: ACT poses blend between
    consecutive frames every rendered frame (`GK3AnimatedModel.interpolate`).
  - Walking: start / start-turn-left/right anims (turn when the goal is behind and
    > 30 units away, gengine Walker) then the loop, stop anim on arrival; SetWalkAnim
    overrides. NPCs walk along walker-boundary paths at their walk cycle's stride
    speed (WalkTo, WalkToAnimation; WalkNear/WalkNearModel/WalkToSeeModel best effort
    — stubs in gengine). Walk cycles play anchored; DOR facing helpers were added
    later (see "Walking facing").
  - Verified in LBY 110A: JEAN:TALK cuts to DESK_TWO_1, Jean's two lines play with VO,
    captions and lip sync, then the topic bar; Jean walks 280 units across the lobby
    with her walk cycle.
  - Tested: `tests/test_dialogue.gd` — 11 checks; `tests/test_animation.gd` — 44 checks
    (interpolation, parenting).
  - Fixed: Gabriel popped from waypoint to waypoint — a running idle fidget counted as
    "busy" so the walk cycle never started, and each fidget anim pinned the model where
    it began. Fidget (GAS) anims no longer block walk anims (the walk stops the fidget,
    gengine GKActor::StartAnimation); walking is detected by the walk target, not
    velocity, so waypoint switches don't restart the start/stop anims.
  - Later done: blinks (FACES.TXT Blink Anims/Frequency), moods (FACETEX layers),
    soundtracks, walker obstacles, eyes (see "Eyes" below), TurnHead/Lookit head
    turning (see "Head turning" below). Not yet: expressions.
- [x] Timeblock screen and end-of-timeblock flow (gengine GameProgress
  EndCurrentTimeblock / StartTimeblock, TimeblockScreen)
  - SetTime: stop the scene's scripts and sounds, play "<old>end" movie, change the
    timeblock (chat counts reset), show the timeblock screen, play "<new>begin", reload
    the location, release the caller.
  - `scripts/timeblock_screen.gd` (`GK3TimeblockScreen`): TBT<tb> background, D<tb>.SEQ
    text animation at the per-timeblock offset, CLOCKTIMEBLOCK.WAV, Continue (C/Esc)
    and Save (S; opens the save screen); 640x480 layout scaled to fit.
  - Movies: Bink in DataDir via the launch sequence's bridge/FFmpeg conversion
    (cached .ogv; the first conversion blocks ~20 s), click/Esc skips.
  - Verified: SetTime("102P") from R25 110A shows "Day 1, 2pm - 4", Continue reloads R25
    in 102P; 202aend.bik converts and plays.
  - Tested: `tests/test_timeblock_screen.gd` — 9 checks, 0 failures.
  - New game (main menu Play) shows the 110A card first, continuing by itself after 5 s
    (gengine GEngine::StartGame). On that timed card the buttons are hidden, as in
    gengine TimeblockScreen::Show (they used to be shown disabled, so they looked
    clickable but did nothing).
  - Verified with real clicks (window coordinates, 2x UI): Save on the 102P card opens
    the save screen, Continue proceeds. `tests/test_timeblock_screen.gd` now 14 checks.
- [x] The remaining sysfuncs: every sysfunc the shipped .shp scripts import is
  registered (139/139; `test_sheep_api_real.gd`), plus the ones only NVC/SIF
  fragments use (GetNounVerbCountInt/GetTopicCountInt via the action manager's
  noun/verb enums, LookitSceneModel, DoesSidneyFileExist, TurnLSRPage*).
  - Real: DoesActorExist, DoesModelExist, IsActorNear, IsWalkingActorNear (walk
    destination), SetMood/ClearMood (<face><mood>on/off anims; FACETEX/UNFACETEX now
    layer forehead/eyelid/mouth bitmaps onto the face, lip sync is the mouth layer),
    SetModelLighting (fixed unshaded color), Enable/DisableModelShadow, SetCameraFOV,
    CutToCameraAngleX / GlideToCameraAngleX (not in gengine), PlaySoundTrack /
    StopSoundTrack / StopAllSoundTracks (`GK3SoundtrackPlayer`, see "Soundtracks"
    below), ActionWaitClearRegion / ClearRegion
    (walk out of a boundary region), PlayFullScreenMovie(X), ShowDeathLayer
    (DEATHSCREEN with Retry -> <location>:PostDeath$, Restore (load screen), Quit),
    FinishedScreen, SetBoundaryMap.
  - Stubs, as in gengine: StartMorphAnimation,
    SetCameraAngleType, UploadSceneLightmaps, ClearDefaultDialogueCamera, Add*,
    IsCameraGlideEnabled (= 1). Camera boundaries were implemented later (see
    "Camera bounds"); forced cuts lock the camera (see "Camera lock").
  - ShowSidney, SetScene, the binoculars, the fingerprint kit, the LSR book and the
    driving map (ShowDrivingInterface / FollowOnDrivingMap) were added later (GK3 UI
    subsystems).
  - Tested: `tests/test_sheep_api.gd` — 74 checks, 0 failures.

## Save / load

- [x] `scripts/save_manager.gd` (`GK3SaveManager`, gengine SaveManager) and
  `scripts/save_load_screen.gd` (`GK3SaveLoadScreen`). Our own format: the original
  saves are an RTTI dump and aren't readable.
  - Files: `user://saves/saveNNNN.gk3sav` and `quicksave.gk3sav`, laid out as "GK3S"
    + header variant (description, location, timeblock, score, date, 160x120 PNG
    thumbnail) + state variant.
  - State, following gengine's split: GameProgress + inventory + played topics +
    Sheep state (game timers, blocked threads, verb bar flags, conversation) + the
    scene. The scene part covers ego/actor positions, object states/undrawn/boxes,
    boundary regions, fidget slots, walk anims, moods, conversation cameras, model
    poses (mesh transforms + vertices, like GKObject::OnPersist), camera, soundtracks.
  - Loading (SaveManager::LoadInternal) runs these steps:
    1. Stop all threads, sounds and walks.
    2. Restore progress.
    3. If saved on the timeblock card, show the card again, then play the begin
       movie. Otherwise reload the location without SCENE:ENTER / location count,
       apply the scene state and restart the blocked threads.
  - UI and hooks:
    - F5 quick save, F6 quick load (HandleQuickSaveQuickLoad).
    - Save/Restore buttons in the in-game menu.
    - Save on the timeblock card.
    - Restore on the death screen.
    - Main menu Restore opens the load screen when saves exist.
  - Saving is refused while an action plays or the action bar is up. A load
    cancels an in-flight timeblock flow.
  - Verified on real data (R25):
    - Flags, score, position and heading restore exactly.
    - Quick save/load works.
    - A runtime-compiled thread blocked in `wait` resumes after load and finishes
      with its saved variables.
    - Save on the 102P card → load → card → Continue → R25 in 102P.
  - Tested: `tests/test_save_manager.gd` — 32 checks, 0 failures.
- [x] Original-style save/restore screen (2026-12-11). `save_load_screen.gd` follows gengine
  SaveLoadScreen; its positions match the dividers drawn in the shipped LOADSAVE.BMP.
  - Art: LOADSAVE.BMP, SAVE*/RESTORE*/EXIT* buttons (RESTOREDIS when there are no
    saves), SAVELOAD_SCROLL* scrollbar, F_SSERIF_T8 list text (modern font in the
    modern text style).
  - List: NAME / DAY/TIME (the ESTRINGS `Day<timeblock>` text) / SCORE (`%03i / %03i`),
    oldest first, with an `[Empty]` slot in save mode. The 160x120 thumbnail shows
    at (466, 120).
  - Saving: the name is typed in place in the row. Overwriting asks `OverwriteSave`
    first, in the new `confirm_popup.gd` (`GK3ConfirmPopup`, MSGBOX.TXT).
  - Keys: Up/Down select, Enter saves or restores, Esc exits.
  - Removed the old screen's Delete button, which the original screen doesn't have.
  - Differs from gengine: the scrollbar handle's height is the visible share of the
    list. gengine uses 1/(rows off screen), which fills the track when one row is off.
  - `GameProgress.get_timeblock_display_name_for` (the fallback when there's no
    ESTRINGS text) printed "Day 2, 14:PM"; it now prints "Day 2, 2:00 PM".
  - Tested: `tests/test_save_load_screen.gd` — 40 checks, 0 failures. Real data in
    both text styles was checked with screenshots.

## GK3 UI subsystems

- [x] Inventory screen and close-up: `scripts/inventory_screen.gd`
  (`GK3InventoryScreen`, gengine InventoryScreen) and
  `scripts/inventory_inspect_screen.gd` (`GK3InventoryInspectScreen`,
  InventoryInspectScreen).
  - INVENTORYSPRITES.TXT is the item table: an item is valid if listed, and the value
    is its texture prefix. Textures by kind:
    - list: `<p>9` / `<p>_9`, with alpha from the red channel of `<p>9_OP`
    - icon: `<p>3` / `<p>_3`
    - close-up: `<p>6` / `<p>6_ALPHA` / `<p>_6_ALPHA`
  - Starting items are hard-coded in the engine (gengine InventoryManager::Init),
    given when all inventories are empty.
  - Grid layout, scrolling and exit match the original:
    - Rows from (60, 90), 10 px gaps, up to 90% width / 75% height, scrolled by whole
      rows. INV_HIGHLIGHT marks the active item; EXITN or Esc exits.
    - The layout uses a 640x480 canvas scaled to the window.
    - The scene shows behind a 50% black tint.
  - An item click shows its action bar: NVC verbs + active item + CANCEL, plus
    PICKUP after LOOK and INSPECT at the front (`GK3ActionBar.with_inventory_verbs`).
    Inventory actions run without an approach.
  - The close-up is black with the centered `<p>6` texture. Its bar has INSPECT_UNDO,
    plus PICKUP if the item is owned; SCANNER is dropped outside the inventory. The
    close-up closes if the action consumed the item.
  - The LSR book: LSR_PG<n>_BASE with stanza buttons. Each stanza is
    hidden/lit/finished by the zodiac flags and its noun is LSR_<SIGN>.
    TurnLSRPageLeft/Right flip the pages, and the book opens at the current part.
  - Opening and closing:
    - The I key toggles the inventory when no action plays (GameCamera).
    - The right-click option bar (below) opens/closes the inventory and the active
      item close-up. The old footer HUD buttons (Inventory (I), active item icon)
      did too. That footer is now disabled (see the option bar entry).
  - Sheep: ShowInventory, HideInventory (closes a close-up above it first),
    InventoryInspect, InventoryUninspect, IsTopLayerInventory.
  - Verified in R25: the 8 starting items with art; the WALLET bar is INSPECT, LOOK,
    PICKUP, CANCEL; PICKUP makes it active (HUD icon) and it then shows on other
    items' bars; the dagger close-up; LOOK plays "My Schattenjäger dagger."
  - Tested: `tests/test_inventory_ui.gd` — 53 checks, 0 failures.
- [x] Scene BSP override (gengine Scene::OverrideSceneAsset; Sheep SetScene /
  SetSceneNoPreloadTextures):
  - Swaps only the BSP mesh, materials (incl. the scene's .MUL lightmap),
    collision and BSP objects. The BSPPreview transform stays, so actors and
    positions keep lining up.
  - Props/actors stay pickable, and the scene's hit tests stay enabled in the new
    BSP. SetScene(<own scene>) restores the original.
  - The override is saved with the game; a new scene clears it.
- [x] Binoculars: `scripts/binocs_overlay.gd` (`GK3BinocsOverlay`, gengine
  BinocsOverlay); Sheep ShowBinocs.
  - Overlay: BINOCMASK frame with black outside, four held arrow buttons (or the
    arrow keys) turning the view at 1 rad/s, Exit, and Zoom 50x/5x.
  - The camera rises 10000 units so only the sky shows, starting at the camera's
    current angle. Zoomed out, the pitch is clamped to [-0.163, 0.240] rad.
  - BINOCS.TXT gives the use cases per location+timeblock: LOC sections (scene,
    CAMPOS, CAMANGLE, FLOOR, ENTER/EXITSHEEP) and ANIM. gengine couldn't decode
    ZOOMRECT; zoom is offered by its recorded angle ranges (CD1 -> PL3/LHM/CSD/MA3,
    MA3 -> CD1).
  - Zoom in:
    1. Override the BSP with the target scene and move to its camera at 30° FOV,
       with ±(0.5, 0.2) rad of turning.
    2. Run BINOCS.SHP `<loc>all<code>ent$` if it exists, then ENTERSHEEP.
  - Zoom out restores the BSP, camera and FOV, then runs EXITSHEEP. Exit is disabled
    while zoomed. Leaving plays the ANIM (put the binoculars away) as an action.
  - Verified at CD1 102P: aiming at 182°/4° enables zoom; zooming shows MA3_a with
    the BINOCS.SHP actor on the tower; zoom out and exit restore the scene and play
    GabPutBinoc.
  - Tested: `tests/test_binocs.gd` — 24 checks, 0 failures.
  - Actor ambient follows the override BSP (2026-12-05; gengine `Scene::GetBSP` returns
    `mOverrideBSP`, used by `ApplyAmbientLightColorToActors`). `_override_scene_asset` swaps
    `_ambient_lights` to the override's BSP lights (colors from `<asset>.MUL`) and
    `_clear_scene_override` restores them. Before this, Mosely/Buthane seen at LHM from
    CD1 104P were outside every CD1 light, so their ambient was black. Now they get
    (1,1,1), the same as when LHM is loaded directly.
- [x] Fingerprint kit: `scripts/fingerprint_screen.gd` (`GK3FingerprintScreen`,
  gengine FingerprintScreen); Sheep ShowFingerprintInterface(noun).
  - Layout: FP_BASE with the brush, dust, tape and card areas on the left and the
    object panel on the right.
  - States: brush → dust → scrub (alpha += movement × dt × 0.2; fully uncovered
    plays its VO) → tape → print → card.
  - The card grants the print's item, flag (Grace's own where there is one) and
    score, and plays the object's collected VO in order; with every print in, the
    screen closes. An already-collected print gets 2FL8S27SG1.
  - Objects without prints say their line after 800 px of scrubbing.
  - The dirty glasses (DirtyGlassPrint) go through the Crow/Dagger topic bar
    choice, via a topic-bar callback in the interpreter.
  - Cursors come from .CUR files (Hotspot, Sprite Name, Frame Count) as custom mouse
    cursors.
  - The object table is gengine's reconstruction: GK3.exe builds it in code, so
    it can't be read from the exe (see CLAUDE.md).
  - Verified in-game: HAND_MIRROR → print uncovered on the handle, 2O8A805PF1 plays,
    HOWARDS_FINGERPRINT + GotMirrorHowardPrint + 2 points, screen closes.
  - Tested: `tests/test_fingerprint.gd` — 27 checks, 0 failures.
- [x] GPS: `scripts/gps_overlay.gd` (`GK3GPSOverlay`, gengine GPSOverlay), shown by
  the LER/MCF/BEC `on`/`off` scene functions.
  - GPS.TXT locations + small/medium/large layouts (picked by window width). The map
    shows with a 1 s power-on/off delay, a reticle on the ego, lat/long text, and a
    power button.
  - gengine's world→map and lat/long math is ported as is. The on state is saved.
  - The text uses F_GPS_<S/M/L> (or the modern font), per the text settings.
  - Verified: the MCF map, reticle, coordinates and power button render.
  - Tested: `tests/test_gps.gd` — 20 checks, 0 failures.

- [x] Text: GK3 bitmap fonts plus a font/text-size option.
  - `scripts/gk3_bitmap_font.gd` (`GK3BitmapFont`, gengine Font) turns .FON + glyph-strip
    BMPs into Godot FontFiles:
    - Glyph scan ported from Font::Load (marker colors, multi-line strips, missing
      last marker). Text is decoded as Windows-1252.
    - Colors are baked: background transparent; Color Replacement pixel (0,1) → Color;
      Alpha Blend multiplies; an Alpha Channel BMP gives alpha.
    - The fonts scale by whole multiples only, with nearest filtering. Raw pixels come
      from `asset_loader.get_raw_texture_image`, because the normal texture path
      color-keys and rewrites transparent pixels.
  - `scripts/ui_fonts.gd` (`GK3UIFonts`) resolves each role:
    - captions use F_<color> by speaker (FONTCOLOR.TXT; NOTLISTED is the default)
    - tooltips use DEFAULT.TIP (font, background, border and margins styled)
    - the GPS uses F_GPS_<S/M/L>
    - other UI uses F_STATUS_FADE
    The modern style uses Godot's default font with the same colors (outlined
    captions). Missing bitmap fonts fall back to it.
  - `scripts/game_settings.gd` (autoload `GameSettings`, user://settings.cfg) stores
    font_style original/modern and text_scale: auto (window height / 480) or
    1/1.5/2/3/4x. Original fonts round the scale down to whole steps.
  - `scripts/options_panel.gd` (`GK3OptionsPanel`): in-game menu → Options, with a
    caption preview. Changes apply at once (and on window resize).
  - The theme is given to every UI root (themes don't pass through Node3D/CanvasLayer).
  - Verified: an original Goudy caption at 1x and 2x (crisp, speaker color), the modern
    caption, and the HUD/menu in the original font.
  - Tested: `tests/test_fonts.gd` — 41 checks, 0 failures (incl. the speed settings).

- [x] Mouse look: `M` or the middle mouse button switches between normal mouse
  interaction and mouse look, where the captured mouse turns the camera at 0.0035
  rad/px with pitch clamped and clicks don't interact (not in gengine; a port
  convenience).
  - Escape or the same toggle goes back, and anything that needs the pointer (menus,
    screens, the action bar, the timeblock flow) switches it off.
  - Scripted camera glides aren't disturbed.
  - Verified in R25 (M, motion turns the camera, left click ignored, Esc, middle
    click, auto-off on the menu and inventory).
  - Options sliders (0.1x-5x, saved in GameSettings `[controls]`, own
    `controls_changed` signal): mouse look speed and camera move speed (WASD/Space/
    Ctrl; Shift still sprints). Verified: 2x look turns twice as far, 3x move ≈ 3.1x
    distance/s. `tests/test_fonts.gd` now 41 checks.
  - Camera move speed is now in world units: 500 units/s, x2 with Shift (gengine
    GameCamera.h `kSpeed`, `kFastSpeedMultiplier`), times the scene's preview scale
    (`interpreter.camera_move_speed`). It used to be a fixed 2 preview units/s, and
    each BSP is normalized to 6 preview units, so the real speed varied with the
    room's bounding box: B25 (bathroom) 66 units/s, LBY 299, R25 467, MOP 1204,
    PLO 1943. `tests/test_camera_speed.gd`: 7 checks.

- [x] Camera bounds (gengine GameCamera::ResolveCollisions; SIF `cameraBounds=<model>`).
  - Near clip plane (2026-12-05): 12 world units (`CAMERA_NEAR_WORLD` x the preview
    scale; gengine Camera.h: "GK3 seems to use 12.0f/24000.0f"), was a fixed 0.01
    preview units (~0.5 world units). The depth precision lost near the lens made
    almost coplanar surfaces z-fight: R27's two stationery sheets on the desk showed
    stripes. With experimental character shadows on, a faint streak can remain
    there. The extra shadow-light passes add both sheets' light where they are
    coplanar within depth-test noise.
  - Near clip plane 12 -> 8 world units (2026-12-06), gengine's own value
    (Camera.h `mNearClipPlane = 8.0f`; its comment says GK3 "seems to use 12" but
    12 "doesn't look great"). The data needs less than 12: LER307A's inspect
    camera for the cave note (`lernote`) is 8.6-9 units from it. At 12, the note
    and the cave wall behind it were clipped, so inspecting the note looked out
    through the wall. Verified with a windowed render: the note fills the view.
    Recheck R27's stationery sheets for z-fighting.
  - The player-moved camera (WASD/Space/Ctrl) is a 16-unit sphere (a CharacterBody3D
    on its own physics layer) swept against the scene's bounds models, with two
    slide passes. It keeps its height above the floor while moving (mHeight).
  - Now a direct port (2026-12-05): `scripts/camera_collision.gd` (`GK3CameraCollision`,
    gengine `ResolveCollisions` + `Collide::SphereTriangle`). It runs in GK3 world space
    over the bounds models plus the CameraBoundaryBlockModel models
    (`interpreter._rebuild_camera_collision`).
    - The collision is one-sided: a triangle only stops motion toward its front face
      (cross(p1 - p0, p2 - p0)), even while the sphere already overlaps it.
    - Before this, a double-sided ConcavePolygonShape3D with `move_and_collide`
      trapped a camera that started against the bounds. R29's FR_B29 and R31's
      FR_B31 (leaving the bathroom) are next to the standing lamp's bounds, and the
      camera moved 0.15 of 20 units in any direction. Now it leaves the lamp, slides
      around it into the room, and is still stopped by the walls.
    - The only addition is exact AABB culling of the triangles.
    - `tests/test_camera_collision.gd`: 18 checks.
  - Scenes without a bounds model fall back to the room's BSP collision. The camera
    passes through characters.
  - Scripted cameras (SIF cameras, cuts, glides, inspect, binoculars) aren't
    constrained.
  - Sheep: Enable/DisableCameraBoundaries (until the next scene) and
    CameraBoundaryBlock/UnblockModel (a BSP object or prop mesh becomes an obstacle).
    Both are saved with the game.
  - Verified: R25 (R25CameraBounds, 208 tris) and CD1 (cd1cambnds, 789 tris). Holding
    W/S at 3x speed stops at the bounds; Space stops at the bounds' ceiling.
  - Debug option (Options → "Debug: free camera", GameSettings `[debug] free_camera`):
    camera movement ignores bounds and floor following. Verified: on → W leaves R25;
    off → it stays inside. `tests/test_fonts.gd` now 44 checks.

- [x] Resolution and UI scaling (GameSettings `[display]`; Options rows "Display",
  "UI size").
  - Display: the window runs at native pixels, either maximized ("windowed") or
    borderless fullscreen at the desktop resolution. F11 or Alt+Enter toggles.
  - Rendering: the root window uses `canvas_items` stretch with base size = window
    size. The 3D view renders at the native resolution, and all 2D (verb bar, topic
    bar, HUD, screens, menus) is scaled by the UI scale. Custom .CUR cursors scale
    too.
  - UI scale: Auto follows gengine UI::GetScaleFactor, floor(height / 480) in whole
    steps so the 640x480 art stays pixel-exact, without gengine's 1280 px minimum
    height (so 1080p gets 2x). 1x/1.5x/2x/3x/4x are manual.
  - Text auto-scaling uses the scaled visible size, so text keeps the same on-screen
    size relative to the window.
  - Set up by the GameSettings autoload (`sync_content_scale`), so it applies to
    every scene.
  - Verified on a 1920x1080 screen:
    - windowed is 1920x991 (maximized), fullscreen 1920x1080
    - the UI factor is 2, and verb icons draw at 64 px
    - mouse picking stays exact (the click ray lands within 0.03 units of the
      target)
  - `tests/test_fonts.gd` now 49 checks.
  - Aspect ratio (2026-12-04; Options row "Aspect ratio", GameSettings `[display]
    aspect_ratio`): Display (default, the window's own), 4:3 (the original
    640x480), 16:10, 16:9 or 21:9.
    - A fixed ratio sets the content size to the largest rect of that shape in the
      window (`GameSettings.view_size_for`) with `content_scale_aspect = KEEP`.
      Godot draws the game there 1:1 (3D still at native pixels) with black bars,
      and nothing stretches. The UI scale follows the fitted height.
    - Verified on 1920x1080: 4:3 gives 1440x1080 (side bars), 21:9 gives 1920x824
      (top/bottom bars), and the HUD and 3D view fit inside the rect.
    - `tests/test_fonts.gd` now 70 checks.

- [x] BSP shadow/decal surfaces (2026-12-04): Larry's car in LHE stood on a pale
  opaque quad.
  - BSP surfaces with flag 64 (gengine `BSPSurface::kShadowTextureFlag` /
    `IsTranslucent`: some RC1, ARM, CDB, LHE, PLO, TE5 objects) skipped the lightmap
    but were drawn opaque. gengine draws them after the opaque world with a
    multiply blend, no depth write and no culling (`Renderer::Render`, "Render
    Translucent World Geometry").
  - `asset_loader._build_mesh_from_geometry` now gives them their own mesh surface
    (`surface_translucent`, mesh cache bumped to `meshes_v5`). Their material uses
    `interpreter.lightmapped_translucent_shader()`: gk3_lightmapped with
    `blend_mul, depth_draw_never, cull_disabled`, left alone by the modern-shadows
    shader swap.
  - LHE has three: `rc1genvanshadow` (the car shadow), `HecarTireTracksShadow` and
    `lhewindowglass`. Verified: the car shadow darkens the ground, with no quad.
  - `tests/test_bsp_translucent.gd`: 5 checks.

- [x] Generated normal maps as an option (2026-12-04; "Experimental: generated normal
  maps", GameSettings `[graphics] generated_normal_maps`, off by default).
  - Model materials (props, actors) used to always get a normal map from
    `asset_loader.generate_normal_map_image`, behind a hard-coded
    `ENABLE_GENERATED_NORMAL_MAPS = true`. It's now a setting, which isn't in the
    original. Only lit materials show it: props, and actors under modern lighting.
    BSP surfaces are lightmapped and never had one.
  - Live toggle (`interpreter._apply_normal_maps` over `_scene_materials()`, the
    gatherer shared with modern water). Turning it on generates maps for materials
    created while it was off, using the same disk cache key, and takes 84-266 ms.
    MTEXTURES texture swaps drop the old normal map and regenerate it.
  - Verified: R25 87/87 and MOP 92/92 textured materials switch both ways.
  - `tests/test_fonts.gd` now 72 checks.

- [x] Walking facing (gengine GKActor mModelFacingHelper / GetModelFacingDirection
  scenario A, Scene: DOR_<model> per actor).
  - Each actor gets its invisible DOR_<model>.MOD facing helper, which the walk anims
    already animate (DOR_ acts run first).
  - While the helper plays, the anchored walk faces the actor's heading using the
    helper's arrow every frame. The tip is vertex 0, or vertex 2 for MOS/DEM.
  - Before, the facing came from the hip/shoe triangle at the anim's first frame,
    which is skewed mid-stride. Gabriel walked about 20° off his path on average
    (measured over a straight R25 walk); with the helper it's about −5°, which is
    hip sway in that metric.
  - Tested: `tests/test_animation.gd` now 48 checks.

- [x] ANM per-submesh visibility (2026-12-03):
  - `MVISIBILITY` rows `frame,model,mesh,submesh,ON|OFF` lost their mesh and submesh.
    `Dictionary.merge` doesn't overwrite by default, so the -1 defaults stayed.
  - The animator then hid the whole model. Lady Howard vanished in MS3 110A because
    her clothes anim LH2CLOTHES110A only hides her glasses (mesh 12).
  - Now: gengine `ModelVisibilityAnimNode` → `MeshRenderer::SetVisibility(mesh,
    submesh)`. `GK3ModelRig.hidden_surfaces` draws a hidden submesh with a discard
    material in its own surface slot, so materials stay aligned and MTEXTURES still
    apply.
  - 28 of 4066 shipped ANMs use it. Besides Lady Howard's clothes anims (110A, 207A,
    307A) and glasses anims, these include Larry's hat and pipe on/off, the Hesses'
    glasses, EM2PACKOFF, GAGTE4GET*GLOVE1, GABJMP* (the gabmic prop), the CS8 pour
    (VM3CS8POURC) and the CSE pails.
  - Verified: MS3 110A shows Lady Howard with Estelle.

- [x] BSP back-face culling, original winding (2026-12-03):
  - RC1's signpost (RC2_SIGNPOST01) showed mirrored text. The BSP shaders drew both
    sides (`cull_disabled`), so a sign's front texture showed through its back.
    The back is a separate polygon with its own texture (RC2CHRCHSIGN /
    RC2CHRCHSIGNBK, ...).
  - Culling was off because `decode_gk3_bsp` re-oriented every triangle to face away
    from the scene centre, which left the winding inconsistent.
  - Now GK3's polygon winding is kept, and the lightmapped shaders cull back faces,
    as gengine's opaque pass does (`Renderer`, `CullMode::Back`). The mesh cache
    moved to `meshes_v4`.
  - Verified: R25 and RC2 are closed with no missing walls; the RC1 signpost reads
    correctly from all four sides.
  - Still two-sided: model materials (`_create_surface_material`). gengine culls
    those too.

- [x] Options: shadow resolution and experimental ambient occlusion (2026-12-04):
  - "Shadow resolution" (`GameSettings.shadow_resolution`, default High) sets the
    directional shadow atlas: Low 2048, Medium 4096, High 8192.
  - "Experimental: ambient occlusion" (`GameSettings.ambient_occlusion`, off by
    default) is not in the original.
    - Godot's SSAO is Forward+ only, so `shaders/gk3_ssao.gdshader` is a
      full-screen quad on the camera. It rebuilds view positions and normals
      from `hint_depth_texture` and tests 16 hemisphere samples, rotated by a
      4x4 pattern. It multiplies the frame (blend_mul) at render priority -100,
      so water passes and 3D labels are drawn after it.
    - The radius is half the ego's capsule height, and the bias is 5% of the
      radius (`interpreter.ssao_radius`).
    - Compatibility-renderer catch: the depth buffer is declared after user
      helper functions, so depth reads must stay in `fragment()`.
    - Verified in R25 (corners, under furniture) and MOP (wall/ground contact).
    - Characters get no AO of their own. Normals rebuilt from depth made each
      low-poly actor triangle occlude its neighbours (facets on faces and shirts).
      With AO on, actor materials write stencil 1 (`ACTOR_STENCIL_REF`,
      `interpreter._mark_actor_stencil` / `_set_actor_stencil`), and the AO pass
      uses `stencil_mode read, compare_not_equal, 1`. Actors still occlude the
      room around them. Mesh smoothing wouldn't help, since the depth buffer still
      holds the flat triangles. R25: Gabriel's AO darkening 0.9/255 (animation
      only), the room 6.9/255.
  - Tested: `tests/test_fonts.gd` now 62 checks.

- [x] Shadow acne on props, higher shadow resolution (2026-12-04):
  - Flat props (doors) showed diagonal stripes under real-time shadows. Every
    scene with a skybox (R25 and HAL included) lights actors and props with
    `SceneSun`. Its shadow distance was 120 units over a scene a few preview
    units across, and its normal bias was 0.05; Godot measures that in shadow
    texels and defaults to 2.0. So the texels were huge and surfaces shadowed
    themselves.
  - Now `interpreter._fit_sun_shadows` fits the sun's shadow distance to the
    scene: 1.25 x the scene's preview size, clamped to 2-120.
  - The sun and `CharacterShadowLight` use `SHADOW_BIAS` 0.1 and
    `SHADOW_NORMAL_BIAS` 1.5.
  - The directional shadow atlas is 8192 (Godot's default is 4096).
  - Verified: the MOP fountain is clean; R25 character shadows still render.

- [x] Experimental modern water (Options; `GameSettings.modern_water`, off by default) (2026-12-04):
  - Not in the original, which draws water as plain textures. The water
    textures come from a scan of every BSP/MOD texture name:
    - FOUNTAIN.MOD, the village fountain (GASPROP in MOP, CSE, CS2, CS3, MA3):
      WATER is the basin; WATERFTN and WATERRUNOFF are the falling water.
    - CDB.BSP: PLOCRKWTR.
    - PLO_STREAM* models in PLO: PLOCRKWTR, swapped to PLOWATERMOVE1-5 by
      PLOWATERMOVE*.ANM.
  - `shaders/gk3_water.gdshader` is the `next_pass` of the surface's own
    material. It re-samples the original texture with two drifting, rippled UV
    layers (falling water scrolls down instead) and keeps the original lighting:
    the lightmap on BSP surfaces, scene lights on models. It adds a fresnel sky
    reflection and sun glints from a procedural ripple normal.
  - BSP surfaces use a `cull_back` copy of the shader, as `gk3_lightmapped` does.
  - MTEXTURES swaps and STEXTURES overlays rebuild the pass
    (`interpreter._refresh_water_pass`).
  - Toggling the setting rebuilds every pass in the scene
    (`_apply_modern_water`, from `_apply_graphics_settings`).
  - Verified in MOP (fountain) and PLO (stream).
  - Tested: `tests/test_modern_water.gd` 13 checks; `tests/test_fonts.gd` now
    56 checks.

- [x] No magenta fringes on alpha-tested textures (2026-12-04):
  - The key-colour fix filled only the one-pixel ring of transparent pixels next
    to opaque ones. Pixels further in kept magenta (alpha 0), which reached the
    visible edges through smaller mip levels and repeat wrapping across the
    texture border, giving thin purple lines on foliage.
  - Now `asset_loader._fix_transparent_edge_rgb` fills every transparent pixel,
    ring by ring outward from the opaque ones, with the average of its filled
    neighbours. It wraps at the borders and gives black if nothing is opaque.
  - The RGB565 decode writes bytes directly; 400 real textures now decode in 4.9 s
    against 9.0 s. The texture cache moved to `textures_v2`.
  - Tested: `tests/test_texture_decode.gd` 9 checks.

- [x] Standalone Windows build (2026-12-04):
  - The exported exe goes in the GK3 folder, next to `GK3.exe` and `Data`.
    `GK3Paths` (`scripts/game_paths.gd`) finds the data in this order:
    `<exe>/gk3-godot.cfg`, then `user://paths.cfg`, then the dev config (editor
    builds only), then `<exe>/Data`.
  - FFmpeg is optional: the configured path, else `<exe>/ffmpeg.exe`, else the
    first `ffmpeg.exe` on PATH. If a movie
    needs converting and there's no FFmpeg, it's skipped and "FFmpeg needed for
    video conversion" shows for 3 s (launch clips, `_play_movie`, Sidney AVIs).
    Machine-specific FFmpeg probe paths are editor-only.
  - LZO is now in GDScript (`GK3Lzo`, `scripts/lzo.gd`, a port of minilzo
    `lzo1x_decompress`), so `gk3_lzo_extract.exe` isn't needed. Byte-identical on
    2340 real assets; 25 s against 96 s for 115 MB.
  - MP3 WAVs (format 0x55, 976 of 1170) use `AudioStreamMP3`; all WAVs now decode
    without FFmpeg.
  - Export preset "Windows Desktop" (`export_presets.cfg`, embedded pck, excludes
    tests/docs/native/tools and the dev path config). LICENSE is GPL-3.0. Needs the
    4.5.1 export templates; no export has been run yet.
  - Tested: `tests/test_game_paths.gd` 24 checks, `tests/test_lzo.gd` 9 checks.
  - Open: a first-run folder picker (`GK3Paths.data_dir_for_pick` /
    `save_user_data_dir` exist, no UI yet).

- [x] Video name no longer drawn over launch clips; save-screen thumbnails are
  captured before the save UI opens, F5 quick saves without the HUD
  (`interpreter._capture_game_view`) (2026-12-04).

- [x] Faces use CHARACTERS.TXT MouthName (2026-12-03):
  - Lady Howard (model LH2) had no lip sync or eyes. The face id was the model code,
    but LH2's face is LHO (`MouthName=lho`; FACES.TXT [LHO], LHO_FACE,
    LHO_MOUTHnn).
  - Now `GK3CharacterConfig` keeps `mouth_name`, and `_face_for` uses it (gengine
    CharacterManager faceIdentifier). Also fixes EM2, JA2, MA2, MOV, MO2, MO3,
    VI2, VM1, VR3 and WI2.
  - Tested: `tests/test_animation.gd` 66 checks.

- [x] Camera FOV on cuts (2026-12-03):
  - A cut to a SIF camera only set the FOV when the entry had `fov=`. Dialogue
    cameras use 20-40 degrees, so after a conversation every later camera (and the
    inspect glides, which keep the FOV) stayed zoomed in. The LBY register inspect
    after talking to Jean or Emilio came out far too close.
  - The base FOV was Godot's 75 degrees, not GK3's 60.
  - Now every cut sets the entry's fov or 60 (gengine `Scene::SetCameraPosition` /
    `SetCameraPositionForConversation`; `SceneCamera` default 60). The FOV is
    vertical (`RenderTransforms::MakePerspective`; Camera3D `KEEP_HEIGHT`), so
    widescreen adds width without cutting height. Glides keep the FOV, as in
    gengine. The dev-only CutToCameraAngleX leaves it alone.
  - Not checked against GK3.exe: whether the original's FOV is vertical. If it were
    horizontal (at 4:3), the views would be 1.3x tighter than now.

- [x] Skybox fixed in the world (2026-12-03):
  - The six skybox quads were children of the camera, so the sky turned with the
    view and stayed in place on screen.
  - Now the SCN [SKYBOX] is the environment's sky (`shaders/gk3_skybox.gdshader`),
    after gengine `Skybox`: a cubemap lookup by view direction. Faces follow
    `GAPI_OpenGL::CreateCubemap` order and `SceneAsset::FixGK3SkyboxTextures`
    (front/back swapped, up/down rotated counter-clockwise). The Godot direction
    maps to GK3 axes by flipping X (`FLIP_SCENE_GEOMETRY_X`).
  - SCN `azimuth` was ignored; now it rotates the sky (gengine `Skybox::SetAzimuth`,
    `Matrix4::MakeRotateY`). Many exteriors use it (ARM 50, BEC -735, CEM/CHU -73,
    CD1/CDB -70, ...). The sign follows gengine; not yet checked against GK3.exe.
  - Verified in RC1: the panorama is continuous through a full turn and at steep
    pitch (no seams). Tested: `tests/test_scene_asset.gd` 10 checks.

- [x] Skybox hit tests (2026-12-05) — the binoculars at the CD1 lookout couldn't be
  used: ORANGE_ROCK, MT_CARDOU, RLC_IN_PAN and VIEW_OF_LHOMME_MORE (CD1_ALL.NVC
  `<noun>, BINOCULARS -> cd1_all UseBinocs$`) are SIF models `skybox_254/255/253/252`,
  `type=hittest`, with no BSP object, so they were never clickable.
  - gengine `Scene::CreateSceneModel`: a `skybox_<n>` hit test maps palette index n to
    its noun. `Scene::Raycast`: a ray that hits nothing else reads the skybox
    (`Skybox::Raycast`): the face's optional `<face texture>_MASK` bitmap (8-bit,
    palettized) gives the palette index at the hit pixel.
  - `scripts/skybox_mask.gd` (`GK3SkyboxMask`) decodes the masks and uses the same face/UV
    mapping as `gk3_skybox.gdshader` (azimuth, X flip, up/down turned). `GK3SceneObjects`
    keeps the sky hit tests (`pick_sky`; Show/HideModel toggle them; SetScene keeps
    them); `interpreter._pick_scene_object` falls back to them, so clicks and hover both see them.
  - Masks ship for CD1, RLC, CSE, MCF and MCB.
  - Verified at CD1 102P/104P/106P: the picked yaw ranges match the SIF look positions
    (MT_CARDOU 28–60° / LOOK_CARDOU 31°, ORANGE_ROCK 77–83° / LOOK_PL3 85°,
    LHM 113–124° / LOOK_CSDLHM 112°, RLC 175–189° / LOOK_RLC 180°); BINOCULARS on
    ORANGE_ROCK opens the binocular view. Not yet checked against GK3.exe.
  - Tested: `tests/test_skybox_mask.gd` — 25 checks, 0 failures.

- [x] Stale STEXTURES overlays when a texture is swapped twice in one frame (2026-12-06):
  - `interpreter._on_scene_texture` replaced `STex_<model>` with `queue_free()`
    and added the new overlay under the same name in the same frame. Godot renamed
    the new node to `@MeshInstance3D@N`, so later swaps and
    `custom_scene.set_model_visible` never found it, and it stayed drawn on top.
  - TE1 chessboard: at entry, `clearTiles` runs from both `Restart$` and
    `SceneEnterDialogue$` (TE1.SHP). That left 16 unlit sword overlays covering
    the glow textures that `LightTiles$` ("reset") draws when Gabriel steps into
    the FLOOR_TILES trigger or makes his first jump. The cells were lit but
    looked unlit, so spent and unspent swords were hard to tell apart.
  - Fix: the old overlay is removed from the tree at once (`remove_child`, then
    `queue_free`).
  - Verified with windowed runs. After the first jump: 15 lit cells, 16 named
    overlays, 0 strays (before: 16 strays). Walking into FLOOR_TILES draws all 16
    glow textures, and `Restart$` unlights them, as TE1.SHP intends. Not covered
    by a headless test (it needs the scene's node tree).
  - Overlays were also drawn too dark with modern shadows on. They duplicated
    the surface's `gk3_lightmapped_shadowed` material, which draws only
    (1 - shadow_strength) of the texel itself. The CharacterShadowLight pass,
    culled to LAYER_BSP, adds the rest, but overlays sat on the default layer
    and stayed at 40%. Putting them on LAYER_BSP brought the colour back, but
    an overlay coplanar with its masked BSP object then got shadow acne
    (stripes) or a dark patch. Overlays now always use the unlit
    `gk3_lightmapped` shader (the original look), on LAYER_BSP, with no shadow
    casting. Trade-off: character shadows don't fall on texture-swapped
    objects.
  - Per TE1.SHP / TE1309P.NVC, the swords are unlit while Gabriel stands at
    GABE_INIT (FLOOR strip). They light once he walks into the FLOOR_TILES strip
    or makes his first jump, and unlight again if he walks back into FLOOR.

- [x] STEXTURES overlays follow Show/HideSceneModel (2026-12-03):
  - R25 WINDOW OPEN (`R25_ALL.SHP` Window_Open$) hides R25BACKGROUND, the painted
    outside wall seen through the window. Then it cuts to `Look_out_window`, a
    camera on the roof looking back in at Gabriel.
  - An ANM animates R25BACKGROUND's texture, so it was drawn as an STEXTURES overlay
    with the object mask off. HideSceneModel masked only the original triangles, and
    the overlay stayed in front of the camera, showing a blurred brick wall.
  - Now `interpreter._sync_scene_texture_overlays` shows an overlay only while its
    object is visible (driven by `GK3SceneObjects.visibility_changed`). Overlays are
    also hidden during a SetScene override.
  - The camera lock while outside is not a port bug. SetForcedCameraCuts(1) locks the
    camera (gengine `GameCamera` forced cinematic mode); WINDOW EXIT FROM_OUTSIDE
    (GoInSide$) clears it. Verified live: outside view shows Gabriel in the window;
    WINDOW EXIT returns inside with the camera free.
  - Tested: `tests/test_animation.gd` now 65 checks.

- [x] Model name resolution: a bare SIF model name now resolves to `<name>.MOD` first.
  - find_asset's extension fallback tries .BMP/.ACT/.ANM/.GAS/... before .MOD, so a
    model whose name matches another asset was never spawned. For example, Mosely
    (`mos` → MOS.BMP) was missing from the dining room on day 1, 10 AM, leaving
    only his newspaper.
  - Survey of all 572 SIFs: 49 models were affected, including Madeline `mad` (27
    SIFs), Mosely `mos` (35), Larry `lar` (19), Montreaux `mon`, Wilkes `wil`, the
    cat and dog, candy, talisman, spray bottle and clipboard. Failed actor spawns
    are now logged.
  - Verified: DIN 110A shows Mosely seated at his table with the paper
    (MOS_MOSDINPAPERFIG).

- [x] Camera lock during cutscenes (gengine GameCamera::SceneUpdateMovement).
  - No player camera control (WASD/Space/Ctrl, arrow keys, mouse look motion) while an
    action plays, in forced cinematic mode (Sheep SetForcedCameraCuts) or during the
    timeblock flow. This holds even with the debug free camera on.
  - Script cuts set the camera as authored, whatever the player did before: Sheep
    Cut/GlideToCameraAngle, ANM CAMERA nodes, InitEgoPosition cameras and
    conversation cameras. Mouse look stays on but ignores motion until the action ends.
  - Verified (R25): free-moved camera, then a CutToCameraAngle action with W held and
    the mouse moving. The camera stays exactly on the cut for the whole action and
    moves again afterwards.
  - Forced cuts last for one scene: gengine gives each Scene its own GameCamera
    (Scene.cpp, `mCamera = new GameCamera()`). `_load_camera_bounds` resets the flag, and
    saves keep it (GameCamera::OnPersist). DU1_ALL PlaceEgo turns forced cuts on and never
    off, so leaving the dumbwaiter for R27 used to keep the camera locked.
    `tests/test_forced_camera_real.gd` (7 checks) plays DU1 -> R27.

- [x] NPC idle GAS and GAS walks (Jean in LBY).
  - Actors with an init anim now start their idle GAS too, deferred one frame
    (gengine GKActor::OnLateUpdate). Jean (initAnim=JeaLbyDeskFig1) used to stand
    frozen.
  - GAS WALKTO/CHOOSEWALK walk NPCs to the position and turn them to its heading
    (gengine WalkToGas); before, only ego could. Walk anims of a GAS walk are
    autoscript anims, so they don't stop that GAS.
  - Verified in LBY 110A:
    - Desk mode: talk/listen GAS anims and lip sync play during GABEJEAN0.
    - After the FRONT_DESK trigger: jeaResWalkIdle walks Jean to the landscape,
      window and desk with start/walk/stop anims.
    - The window/flower topics use StartDialogueNoFidgets, as in the original.
- [x] Submesh colors and clothes.
  - MOD submesh colors (0xAABBGGRR) are applied: texture × color, and the full color
    of untextured submeshes (gengine MeshRenderer). They used to get a light-blue
    placeholder.
  - CHARACTERS.TXT Clothes<tb>/ClothesDefault anims (MTEXTURES) are applied per actor
    at scene start: the latest entry at or before the current timeblock (gengine
    GKActor::Init). For example, Mosely's MOS_SHRT is a 2x2 white placeholder;
    MOSCLOTHES110A gives him MOS_RED and MOS_PANT.
- [x] Off-screen walk skip (gengine Walker::SkipPathNodesOutsideFrustum).
  - When ego starts off-screen, he warps to the path node right before the first
    visible one (facing along the path), or to the destination if none is visible.
    The walk-start anim is skipped.
  - Visibility is a floor-to-head line (walker height + shoe thickness) against the
    camera frustum. Not for ego's own GAS walks.
  - Verified in R25: from z=58 (off-screen) to z=295, then walked the visible part
    in 3.2 s.
- `tests/test_animation.gd` now 56 checks (clothes selection, timeblock order).

- [x] Face animation on split faces.
  - Every surface using `<face>_FACE` (or FACES.TXT "Face Name") now shares the
    composited face texture, as in gengine, where the face is one Texture.
  - Jean's face spans 2 surfaces and Buthane's 3. Only the first got the mouth,
    eyelid and forehead layers, so lip sync and blinks didn't show where they're
    drawn.
- [x] Actor lighting without flicker (gengine Scene::ApplyAmbientLightColorToActors,
  BSP::CalculateAmbientLightColor, Uber.glsl).
  - The problem: GL Compatibility picks at most 8 lights per object. Walking past
    clusters of BSP Omni lights changed the chosen set, so the models flickered.
  - Actors now use unshaded materials with GK3ModelRig baking each vertex's color:
    ambient + 0.6 × max(0, N·L) toward the SIF `globalLight`.
  - Ambient is the sum over all BSP surface lights (not just the 64 turned into
    Godot lights) whose sphere contains the floor point, each fading linearly to
    black at its radius, saturating at 1.
  - Updated per frame; the mesh is rebuilt only when the lighting changes.
    SetModelLighting on actors = fixed ambient, no direct light.
  - Verified: R25/DIN/LBY look evenly lit. Walking through DIN, ambient ranges
    0.52–1.0 with at most 0.01 change per frame.
  - `tests/test_animation.gd` now 59 checks.

- [x] Experimental options (Options panel, GameSettings `[graphics]`; both off by default).
  - **Modern character lighting:** actors switch to per-pixel StandardMaterial lighting
    from the scene's Godot lights plus a 0.6 grey key light from the SIF globalLight.
    This is not the original look, and the 8-lights-per-object limit can flicker again.
  - **Real-time character shadows:**
    - `CharacterShadowLight` is placed once per scene (gengine's uLightPos is a
      fixed point). It used to aim at ego, so all shadows swung as he walked.
      - Under a ceiling (at least 4 of 5 upward rays around ego hit the BSP;
        not the skybox test, since rooms with windows have a skybox): an
        `OmniLight3D` inside the room. From ego's spot at the time it sits 80% of
        the way to the ceiling, then moves toward the globalLight, at most halfway
        to the nearest wall. Range is 4× the scene and there's no falloff.
      - In the open: a directional light from the globalLight toward the scene
        centre (at least 35° down), with an orthogonal shadow map.
      - Why the point light: a directional light acts like a sun outside the BSP.
        The roof, the storey above, etc. shadowed the whole LBY/R25 floor, so the
        mask cancelled every character shadow there.
    - The BSP swaps to `shaders/gk3_lightmapped_shadowed.gdshader`: lit, but the
      light's own contribution is ignored, and only its shadow attenuation darkens the
      lightmapped texel (strength 0.6). Unshadowed surfaces look unchanged.
    - Brightness fix: the colour used to go through `ALBEDO * DIFFUSE_LIGHT`, which
      in the Compatibility renderer comes out about doubled (the R25 average went
      from 0.27 to 0.47 with shadows on). The shadowed light is also an extra
      additive pass, so it can't subtract. The shader now emits `colour * (1 - 0.6)`,
      and `light()` adds the remaining 0.6 back where the light reaches, through
      `lit_pass_input`: a measured inverse of the lit pass, about 0.5x with a
      dark-end toe. R25/LBY with shadows on: 0.264/0.175, against 0.270/0.181
      without. Actors under modern lighting already render darker than the
      original (Gabriel 0.41 vs 0.54), so their lights stay as they are.
    - Casters fix (2026-12-04): props were casting too. Godot 4.3+ picks shadow
      casters by `shadow_caster_mask`, which defaults to all layers, not by the
      cull mask. Since the BSP doesn't cast, prop shadows went through tabletops
      onto the cloth below (cups and a carafe on a tablecloth's front) and the LBY
      ceiling fans threw shadows into the room. Now `shadow_caster_mask =
      LAYER_ACTORS | LAYER_BSP` (BSP added by the occlusion fix below).
    - The shader also ignores the shadow on faces turned away from the light
      (`smoothstep(0, 0.15, dot(NORMAL, LIGHT))`), so a character's shadow can't
      reach the far side of a wall or a ceiling. Verified in LBY: Gabriel's and
      the clerk's shadows remain, and the prop/fan patches are gone.
    - Occlusion fix (2026-12-04): a character's shadow still went through walls
      and furniture (the HAL wall, the LBY desk), because the BSP didn't cast, so
      nothing stopped it. Now the BSP always casts, with a second light,
      `CharacterShadowMask`. It has the same direction and shadow setup, it is
      blue, and only the BSP casts into it or receives it. `light()` adds
      `lit` for the grey light and `1 - lit` for the mask. The sum is 1 except where
      only a character blocks the light. So the BSP's own shadows, already in the
      lightmap, cancel, and the BSP occludes character shadows. `NORMAL` is
      now the visible face's normal from `dFdx/dFdy(VERTEX)`: the BSP's stored
      normals point away from the visible side, which inverted the facing test.
    - Brightness recalibration: the old `0.5x` inverse was measured with two lit
      passes, because the exterior `SceneSun` reaches the BSP pass despite its cull
      mask. Interiors only had one. One additive pass shows
      `linear_to_srgb(srgb_to_linear(ALBEDO) * DIFFUSE)` (ALBEDO 0.5 with DIFFUSE
      2/3/4 measured 175/210/239, predicted 175/210/238). Now `light()` ignores
      any other directional light, and `lit_pass_input` is the one-pass inverse:
      the identity with a dark-end toe. LBY/R25/HAL with shadows on:
      0.179/0.267/0.155, against 0.182/0.272/0.156 without.
    - Prop shadows option (2026-12-04): Options → "Experimental: real-time prop
      shadows" (`GameSettings.prop_shadows`; it can only be ticked with character
      shadows on). Scene models from `_spawn_world_model` (furniture, trees,
      signs, ...; not the BSP) go on their own layer, `LAYER_PROPS` = 8. With
      the option on, it is added to `CharacterShadowLight.shadow_caster_mask`.
      The BSP now casts and the mask cancels its own shadows, so the old problem
      of prop shadows going through tabletops can't come back. Model materials
      are alpha-scissored with culling off, so tree and foliage cards cast cutout
      shadows. Props and characters don't receive shadows (baked or unshaded
      materials). Verified in RC1: with the option on, prop shadows darken the
      steps and the ground. `tests/test_fonts.gd` now 77 checks.
  - Banding / exterior brightness fix (2026-12-04): bright bands on shallow
    ground (in front of the hotel, LHE; the DIN buffet table), and LHE about
    4% too bright with character shadows on. Causes and fixes:
    - Each pass shows `linear_to_srgb(srgb_to_linear(ALBEDO) * DIFFUSE)`, so
      the light's `lit` and the mask's `1 - lit` added up to more than the colour
      wherever the shadow was partial. `light()` now uses `pass_diffuse`, which
      makes each pass's output linear in its shadow term.
    - The BSP self-shadow acne differed between the two shadow maps. Now
      `CHARACTER_SHADOW_NORMAL_BIAS` = 4.5 (3× `SHADOW_NORMAL_BIAS`).
    - The `lit_pass_input` toe is now 0.035.
    - LHE/LBY/R25/DIN/HAL/RC1 with shadows on: 0.487/0.181/0.270/0.142/0.157/
      0.382, against 0.486/0.182/0.272/0.143/0.156/0.384 without.
  - Shadow-edge lines fix (2026-12-05): with character shadows on, bright jagged
    lines ran along the room's own shadows (R31's plant, lampshade and walls;
    other rooms too). The prop shadows option had no effect on them.
    `pass_diffuse` did not do what it was meant to:
    - Compatibility scene.glsl converts the albedo to linear
      (`albedo = srgb_to_linear(albedo)`) before the lights, so `light()`'s
      ALBEDO is already linear. Treating it as sRGB linearised it twice. For
      dark texels that is the near-linear part of the curve, so the
      correction did almost nothing: `pass(t) + pass(1 - t)` still overshot.
    - It overshot at every partial shadow value, i.e. along every BSP shadow
      edge: the hardware-filtered compare of the shadow maps. Godot puts both
      lights in the atlas's smallest slots (128 px cube faces at the default
      4096 / [2, 2, 3, 4]), so those edges are wide sawtooth bands.
    - Measured: both lights' ATTENUATION is identical per pixel (same maps).
      One additive pass shows `srgb(lin(a) * D)`, and passes add in screen
      space. Now `pass_diffuse` converts light()'s ALBEDO back to sRGB first.
      R31 DEFAULT, across a former line: within 1-3/255 of shadows off (it
      was up to +27). Character shadows are unchanged.
  - Billboard models (2026-12-04): models whose MOD header flags have bit 2 set
    (`decode_gk3_model` read the flag, but nothing used it) now turn to face
    the camera every frame, about the vertical axis. Examples: tree and pine
    leaves, lantern chains, the CHU saint statues ("...FF" models).
    - This follows gengine `Billboard::OnLateUpdate`: the model's +Z follows
      the camera's forward vector projected onto the floor plane, so all
      billboards stay parallel to the view.
    - The prop is moved back so its pivot stays put
      (`Billboard::GetRotatePosition`). One mesh: the bottom centre of its
      vertices. Several meshes: the mesh origin nearest the bounds centre.
    - Code: `asset_loader.billboard_pivot`, `interpreter.billboard_transform`,
      `_update_billboards` (on `RenderingServer.frame_pre_draw`, after the
      camera moved). Picking geometry is refreshed lazily.
    - Not yet checked against GK3.exe.
    - Seen: RC1 (31 billboards), CHU (5 saints), CSE (6 trees), PL4 (3 trees).
    - Lighting (2026-12-05): billboards are lit like gengine props (`GKProp`
      LitTexture, ambient 126 grey + 0.6 x max(0, N.L) toward the SIF
      globalLight; Uber.glsl), unshaded and recomputed as they turn. Under the
      Godot sun the camera-facing quad got sun 1.6 + ambient when the sun was
      behind the viewer and washed out white (PL4 104P). SetModelLighting
      overrides it. Code: `interpreter.billboard_normal`,
      `billboard_light_factor`, `_light_billboard`.
      `tests/test_billboard.gd`: 22 checks.
    - Animated props (2026-12-05): a prop or gasprop that an ANM/GAS drives is lit
      the same gengine way (`GKProp::Init`: ambient 126 grey, `uLightPos` = SIF
      globalLight; no BSP ambient, as in `Scene::ApplyAmbientLightColorToActors`).
      It's baked per vertex by `GK3ModelRig`, as for actors
      (`interpreter.PROP_AMBIENT`, `_wants_prop_lighting`).
      Report: R25 207A, sleeping Gabriel (`glb`, GabR25Sleep.gas) blinked. 39 of
      R25's BSP ambient OmniLights reach the sofa, GL Compatibility draws at most
      8 per object, and each vertex-anim frame gives the mesh a new AABB.
      His face also had a purple cast from those lights.
      - Not covered: static props keep Godot lights, and the modern lighting
        option and SetModelLighting/fullcolor still take precedence.
      - Visible elsewhere: R25's window frame and monitor props are dimmer.
      - The automated runs did not show the blink, before or after the change.
  - Options tabs (2026-12-04): `options_panel.gd` is now a `TabContainer` with two
    tabs. "General" has font, text size and preview, display, aspect ratio, UI
    size, the camera speeds and the debug free camera. "Advanced graphics" has
    shadow resolution and the experimental options. The panel keeps one size
    across tabs (`use_hidden_tabs_for_min_size`). `tests/test_fonts.gd` now 80
    checks.
  - GK3-styled options panel (2026-12-11), replacing the tabs. `options_panel.gd` keeps the
    same settings but uses no Godot widgets. It is built from GK3's own UI parts on a
    640x480 canvas scaled like the other screens:
    - Box: the help screen's (HELPSCREEN.TXT help_box_* nine-slice on black,
      f_arial_t12 titles, f_arial_t8 text), with its EXIT_U/H/D button.
    - Check boxes: RC_LAYOUT's rc_but_r / rc_but_chk / rc_but_dis.
    - Sliders: the RC_SO_SLIDER handle on an RC_BOX_TOP line.
    - Dropdowns: the new `gk3_dropdown.gd` (`GK3Dropdown`, gengine UIDropdown):
      RC_ARW_R/DWN/HI arrow, F_ARIAL_T8, a gray (127) list with RC_BOX_TOP/SIDE
      edges, and a (200,200,200) hover.
    - Layout: two columns, General and Graphics. Text follows the Original/Modern
      font style (`interpreter._fixed_layout_font`). The caption preview sits outside
      the scaled canvas, so it shows captions at their in-game size.
    - Esc closes an open dropdown first, then the panel.
    - The original Graphics subsection (3D driver, resolution, gamma, incremental
      rendering, advanced: mipmaps/filtering/LOD) has its labels baked into its art.
      None of those options apply to this port, so the button still opens this panel.
    - Tested: `tests/test_options_panel.gd` — 30 checks, 0 failures. Real data in
      both text styles was checked with screenshots.
  - Layers: BSP = 4, characters = 2, props = 8, the rest = 1. Scene Omni lights and the sun are
    culled off the BSP layer.
  - Switching is live: the shaders, materials and light are swapped in place.
  - Verified: a test box and Gabriel cast shadows onto the BSP (difference images);
    switching back restores the original shader and baked lighting.
  - FPS in the automated run: 52 with shadows, 38 with modern lighting as well.
  - `tests/test_fonts.gd` now 53 checks (settings + panel).

- [x] Right-click option bar (2026-12-04): `scripts/option_bar.gd` (`GK3OptionBar`)
  replaces the placeholder in-game menu. It's built from the shipped RC_LAYOUT.TXT
  and RC_* sprites (gengine `OptionBar`; GK3.exe's constructor `FUN_004ea018` reads
  "rc_layout").
  - Main panel:
    - Score `%03i/%03i`.
    - Day and time: the localized `Day<timeblock>` string split at ','.
    - The active item icon. Clicking it opens the close-up, or closes it if open.
    - Inventory open / close / "close this interface". The last exits the
      close-up, fingerprint kit or driving map (gengine `IsOnExitableScreen`).
    - Hint, or the radio in 309P. Radio runs `CallSheep(location,
      "RadioButton$")` (`FUN_004ed2c6`).
    - Room cameras, cinematics off/on, help, options, close.
  - Room cameras: a dropdown of up to six 80x60 live views of the scene's
    [ROOM_CAMERAS] (camFirstPos / camOffset / camSize; gengine leaves it empty).
    Picking one cuts to it (`interpreter.select_room_camera`).
  - The placeholder footer HUD (`game_hud.gd`: location, prompt, Inventory (I)
    button, active item, score) is disabled (2026-12-05): its bar is hidden by
    `bar_enabled = false`. The node and its API stay, so `bar_enabled = true`
    brings it back.
  - Options dropdown: volume, save, restore, advanced and quit. Advanced opens:
    - Sound: overall / SFX / speech / music sliders with mutes.
    - Game: camera glide, captions, and "Keyboard Controls", which opens help.
    - Graphics: opens the Options panel. The original's 3D driver, resolution
      and incremental rendering have no counterpart here.
  - Behavior (gengine `Show` / `OnUpdate` / `CanShow`):
    - Opens centred on the mouse, kept on screen, draggable.
    - Any key, a click outside, or a right click closes it.
    - Inventory, cameras, help and options are disabled during actions and on the
      driving map. Hint needs an available hint. Cinematics is only disabled on
      the map.
    - Not shown over help, save/load, binoculars, death, Sidney, the options
      panel, movies or the timeblock change.
    - Right click is caught in `interpreter._input`, so it also opens over the
      inventory and the driving map. The map's own right-click drive-back is now
      unreachable; Esc and "close this interface" still drive back.
  - Cinematics (`GameSettings.cinematics`, gengine `GameCamera::AreCinematicsEnabled`).
    When off:
    - `CutToCameraAngle` only cuts in forced cinematic mode;
      `ForceCutToCameraAngle` always cuts (now its own "force_cut" kind).
    - Conversations skip their initial/final dialogue cameras.
    - The player may move the camera during actions.
    - Toggling shows the ESTRINGS CinematicEnable / CinematicDisable text.
  - Camera glide off: glides end at once (gengine `GameCamera::SceneUpdate`), and
    Sheep `IsCameraGlideEnabled` returns the setting.
  - Captions off: no captions (`_show_caption`, `_show_timed_caption`). On by
    default here; gengine defaults it off.
  - Audio: `GameSettings` creates SFX / Dialogue / Music buses (sending to Master)
    and applies volumes and mutes. Sounds use them:
    - YAK sounds play on Dialogue.
    - STK SoundType Music plays on Music; other soundtracks on SFX.
    - Everything else plays on SFX.
  - Hints: `scripts/hint_rules.gd` (`GK3HintRules`), flashed on the driving map.
    - GK3.exe hard-codes the rules (its strings include TwoMenState,
      FiveMinTimer202p, UseCoordLER; the map saves a hintUnBlink timer,
      `FUN_0047d573`).
    - The rules are gengine's `HintManager::ShowHint` reconstruction. The exe
      function itself isn't located yet.
  - [x] Hints everywhere (port addition, off by default): Options → General →
    "Hints everywhere" (`GameSettings.extended_hints`). With it on, the option
    bar's hint button also works outside the driving map. It opens
    `scripts/hint_panel.gd` (`GK3HintPanel`, modal; Esc closes it). The driving map
    still flashes locations as before.
    - GK3 look (2026-12-11):
      - The window is drawn like the help screen: help_box_* nine-slice, f_arial_t12
        title, f_arial_t8 text (the modern font in the modern style). It sits on a
        640x480 canvas and grows with the text.
      - Buttons: the help screen's own PREV / NEXT / EXIT art. Prev is new: it goes
        to the previous step, and Prev and Next both wrap around.
      - "Show more" / "Show solution" has no art in the game. It is a
        `gk3_art_button.gd` (`GK3ArtButton`): the EXIT art with its label cleared
        to the face color inside the 5 px bevel/frame edges, used as a nine-patch.
        The caption is a child Label, because Button text shaping fails on the
        bitmap fonts ("fd is null").
      - Tested: `tests/test_hint_panel.gd` — 20 checks, 0 failures. Real data in both
        text styles was checked with screenshots.
    - Steps come from `config/hints.cfg` (our own wording, no game text; the format
      is described in `scripts/hint_book.gd`, `GK3HintBook`). Each step has three
      tiers: a vague nudge, then "Show more" for a clearer pointer, then
      "Show solution". "Next hint" cycles through the other open steps.
    - Relevance: a step shows in its timeblock(s) for the current ego, until its
      GK3.exe score event(s) are awarded (the section name by default; `score=` can
      list several, all needed) or its `done=`
      Sheep condition holds. An optional `when=` condition can hide it.
      Steps at the current location come first. Conditions are wrapped in `{}`
      for `compile_condition`.
    - Reveal state per step is saved with the game (`GameProgress.hint_tiers`).
    - Content: every timeblock, 110A to 309P (332 steps). Written from a step-by-step
      walkthrough, in our own words, with hint tiers ordered vague, clearer, solution. Every
      GK3.exe score event has a step, except four alternate outcomes (the Serres
      cellar doors and three DIN303P denouement results). Buchelli's collar is a
      `done=` step (`GetNounVerbCount PRIEST_COLLAR_IN_SUITCASE LOOK`, read by
      DIN303P.SHP). Day 3 2 AM is timeblock `202A` (score labels say `302a`).
    - `export_presets.cfg` includes `config/hints.cfg`.
    - Tests: `tests/test_hint_book.gd` (25 checks, synthetic) and
      `tests/test_hints_real.gd` (8 checks). The real suite checks that every
      score label exists in GK3.exe's table, that every score event has a step,
      that conditions compile, and that there are no duplicates.
  - Help: `scripts/help_screen.gd` (`GK3HelpScreen`) from HELPSCREEN.TXT (three pages,
    nine-slice box, f_arial fonts).
    - Opened by the help button, F1 or Keyboard Controls.
    - Key labels show this port's bindings. Actions without a key here (pause,
      level/pitch modifiers) show none.
    - The page 2/3 camera texts are the original's, so they describe the
      original controls.
  - Tests:
    - `tests/test_option_bar.gd`: 60 checks.
    - `tests/test_help_screen.gd`: 25 checks.
    - `tests/test_hint_rules.gd`: 31 checks.
  - Seen in R25:
    - The panel, the six camera views, the sound and game sections and the
      cinematics notice.
    - All three help pages.
- [x] SIF/INI section headers without a closing `]` (gengine IniReader: "GK3
  sometimes forgets to put a ']'").
  - 61 headers in 18 SIFs (mostly outdoor locations: CD1, CDB, CSD, LER, LHE, LHI,
    LHM, MAG, OFF, PL5, POU, RC2, RL1, RL2, TR1, TR2, WDB, WOD) were not seen as
    sections. Their conditional blocks (scene variant, camera bounds, actors, models)
    applied regardless of the time. For example, CD1 at 102P loaded CD1_N.SCN (night
    sky) instead of CD1_A.
  - asset_loader, binocs, GPS and font parsers now accept a missing `]`.
  - Verified: CD1 102P → CD1_A.SCN, daytime sky.
- [x] Performance: the automated runs that used to render at ~6 fps now hold 60 fps
  (R25, CD1). The likely cause was per-actor multipass lighting from the 64 Omni
  lights, which actors no longer use.

- [x] Timeblock completion: `scripts/timeblock_rules.gd` (`GK3TimeblockRules`),
  run on every location change.
  - **Recovered from GK3.exe:** SetLocation → location request → `FUN_005206ad`,
    which loops `FUN_00492266` (one switch case per timeblock). Details and decoded
    indices are in the analysis doc, "Timeblock completion". Before this, our port
    only advanced time through scripted SetTime calls, so most timeblocks never ended.
  - The rules are a declarative table of the decoded conditions:
    - location gate
    - noun/verb and topic counts (≥ or ==)
    - flags, ego's inventory, game variables
    - 210A also moves to CSE
  - Like the exe, it chains through consecutive complete timeblocks and changes once.
    It never completes a timeblock before the last completed one.
  - The exe differs from gengine's reconstruction (`Timeblocks.shp`) in 9 timeblocks;
    the exe wins. One gap: 306P reads an undecoded field (+0x87c); gengine's "visited
    R27" stands in for it.
  - No gengine code or Sheep source is in the repo (an earlier version ran gengine's
    .shp verbatim; removed).
  - Sheep SetLocation → `interpreter._change_location`: set the location, run the
    check, then load the scene, unless a timeblock change started (the timeblock flow
    then loads the location after the card) or the location didn't change. Following
    on the driving map skips the check (gengine's 102P hack). The timeblock flow and
    save loading load directly.
  - Driving map, checked against the exe: CSD/LHM/LER appear at FOLLOW > 1, and
    finishing the Buthane/Wilkes chase increments FOLLOW.
  - Verified in game: at 110A with the requirements met, entering RC1 starts the
    110A → 112P card. Without them, or from R25, the scene just loads.
  - `tests/test_timeblock_rules.gd` — 53 checks, 0 failures.
- [x] Driving map: `scripts/driving_screen.gd` (`GK3DrivingScreen`, gengine
  DrivingScreen / DrivingScreenBlip; Sheep ShowDrivingInterface, FollowOnDrivingMap).
  - "MAP" is a UI location. Showing the map changes the location to MAP, so the
    timeblock check runs; if a timeblock change starts, the map opens after the card.
    The 3D scene behind it stays loaded but covered, and its soundtracks stop.
  - DM_BASE fit to the window on black. 16 location buttons (DM_<id>_UL / DM_<id>
    hover, MAPSWOOSH hover sound, STRINGS "dm_<id>" tooltips).
  - Button rules ported from gengine (exe code tables, per the project policy):
    - when each button is enabled (timeblock, MarkedTheSite, FOLLOW / BINOCULARS counts)
    - TRE → PLO
    - PL6 → CSE inside the gate at 202P/212P
    - the BikeLocation game variable
    - TR1 refused on day 3, LHE refused at 106P/202A
  - Blips move along PATHDATA.TXT, one point per 0.2 s:
    - Ego is green and blinks.
    - Idle NPC loops at 102P, 104P, 106P and 202P.
    - In follow mode (1 Buthane, 2 Wilkes, 4 Lady Howard, 5 Prince James' men,
      6 Estelle), ego trails the NPC and the buttons are inactive. Each route ends
      with gengine's dialogue, button and actor-location updates; Lady Howard drives
      back automatically.
  - Music: MAP302A at 202A, otherwise MAPGABEGENDAY1; MAPFOLLOWGEN when following;
    MAPHARLEYAWAY on open, MAPHARLEYARRIVE on close. The 202A sedan line plays once.
  - Additions not in gengine: Esc or right-click drives back to where you came from
    (gengine has Cancel but never calls it). A save made on the map reopens it.
  - Not done: FlashLocation is implemented, but the hint system that calls it isn't.
  - Verified in game: R25 → map → PLO loads PLO with BikeLocation 12. Following
    Wilkes at 102P ends at PL4, and LER appears with Wilkes at LER.
  - `tests/test_driving_screen.gd` — 76 checks, 0 failures.

- [x] Sidney, stage 1 (shell): `scripts/sidney_screen.gd` (`GK3SidneyScreen`) and
  `scripts/sidney_files.gd` (`GK3SidneyFiles`); gengine Sidney, SidneyFiles,
  SidneyAddData, SidneyButton, SidneyFakeInputPopup. Sheep ShowSidney and
  DoesSidneyFileExist.
  - The 640x480 desktop (S_MAIN_SCN) is scaled to fit (whole-number scale from
    1x up), with the room decoration around it; the lama photo shows only above
    480 lines.
  - Eight-button bar (B_<id>_U/H/D/X) and Exit. Gabriel refuses Search, E-Mail and
    Analyze (gengine's dialogue ids).
  - Exit returns to R25 and runs R25_ALL ExitSidney$.
  - Text comes from ESIDNEY.TXT, fonts from the SID_*.FON bitmap fonts (or the
    modern font in their colors).
  - File system: 41 files in 6 directories, with score events and save state. The
    table is exe-embedded and was rebuilt from data where possible:
    - ids and inventory items from the inventory NVCs' SCANNER actions
      (`SidScanner` = id + 1)
    - display names from ESIDNEY.TXT `ScanItem<n>`
    - internal names from the exe strings and the `sidneyMgr.h` comment in
      INV_ALL.NVC, otherwise gengine's
    - The NVCs correct gengine's swapped inventory items for files 9 and 10.
  - Files: the file list window, with Grace's one-time empty-list hint. Picking a
    file asks for the matching subscreen (image → Analyze, text/audio → Translate,
    print/license → Suspects).
  - Add Data runs on the shipped NVCs: UsingScanner + SidScanner, then the
    IN_SIDNEY_ADD_DATA case (INV_ALL.NVC). It covers abort, already scanned, the
    blinking "scanning", and the typed "input complete" popup. The 207A refusal is
    included.
  - Verified in game (R25, 110A): ShowSidney → Files → Add Data → the inventory
    MAP/SCANNER action (case IN_SIDNEY_ADD_DATA) → file 19 added (+score) →
    popup → Exit back to R25 with the HUD restored.
  - `tests/test_sidney.gd` — 87 checks, 0 failures.
  - Note for Analyze: INV_ALL.NVC's quoted original notes say `LSRState` is the
    highest *contiguous* completed LSR step, while gengine counts the set flags.

- [x] Sidney, stage 2: E-Mail (`scripts/sidney_email.gd`, `GK3SidneyEmail`), ported from
  GK3.exe (analysis doc, "Sidney E-Mail"); gengine gave the structure.
  - Shared pieces in `sidney_screen.gd`: the subscreen menu bar (`SidMenuBar`, from
    gengine SidneyMenuBar), the subscreen background, MAIN MENU / close buttons,
    windows, and wrapped labels.
    - Fix (2026-12-05): dropdown choices stacked upward from the bar (y = 13 - n*14),
      so in Suspects and the other subscreens every choice after the first sat above
      the bar and couldn't be reached with the mouse. gengine's y-up
      `-13 + nextChoiceYPos` (0, -14, ...) means downward: now y = 13 + n*14.
      `tests/test_sidney_make_id.gd` now 18 checks.
    - Fix (2026-12-05): layering. The bar was an early child of its subscreen, so the
      suspect window and the shared file list (a desktop child above all subscreens)
      covered its dropdowns. gengine's canvas order is subscreen content < SidneyFiles
      (2) < SidneyMenuBar (3) < SidneyPopup (4). Godot picks GUI input by tree order,
      not `z_index`, so `add_menu_bar` / `make_popup` lift bars and popups onto
      desktop layers above the file list. The holder follows the subscreen's
      visibility. `tests/test_sidney_suspects.gd` now 42 checks.
  - Mail from ESIDNEYEMAIL.TXT. EMail1-3 always; EMail4 from 312P; EMail5 from 306P
    once the Serres symbols file is analyzed (SidAnalyzed bit 26); EMail6 with Egg.
  - NEW E-MAIL sound and label blinking on every subscreen.
  - List: unread in green. View: header fields, scrolling body, the
    NEXT/PREVIOUS/REPLY/COMPOSE/PRINT/CLOSE buttons and the OPEN > E-MAIL FILE menu.
  - Flags, score events and the delayed hermetic line match the exe.
  - EMail4/5 layouts follow the exe's arithmetic.
  - Also from the same exe function: Mosely's print is added on opening
    (GotPMoselyPrint, from 205P).
  - For Analyze: `SidAnalyzed` (bitfield, file numbers from 1) is what the exe
    reads for analyzed files.
  - Verified in game as Grace (306P, symbols analyzed): five mails listed in
    green; EMail1/4/5 render; flags and scores set; Grace's line plays after 3 s.
  - `tests/test_sidney_email.gd` — 38 checks, 0 failures.

- [x] Sidney, stage 3: Translate (`scripts/sidney_translate.gd`, `GK3SidneyTranslate`),
  ported from GK3.exe (analysis doc, "Sidney Translate").
  - Shared: the Sidney popup (`SidPopup`, from gengine SidneyPopup): OK, YES/NO,
    three choices, and text input.
  - Files: SUM note, both tapes and the Arcadia text, with their languages and
    score events. FROM/TO buttons; WrongFrom / "in English" / NoFurther.
  - The Arcadia missing-word flow: the string must match SUMScript1. Completing
    it sets ArcadiaComplete and scores. Gabriel's tape remarks set the
    TranslatedXTape flags after 2 s.
  - The view scrolls to the newly added text. Main FILES → a tape or text file
    opens Translate with it.
  - Verified in game as Grace: Abbe tape French → English; Arcadia → add text
    "sum" → ArcadiaComplete, Grace's line, score.
  - `tests/test_sidney_translate.gd` — 32 checks, 0 failures.

- [x] Sidney, stage 4: Make ID (`scripts/sidney_make_id.gd`) and Suspects
  (`scripts/sidney_suspects.gd`), ported from GK3.exe (analysis doc, "Sidney Make
  ID" / "Sidney Suspects").
  - Make ID:
    - 15 jobs in five menus, the header and preview, Gabriel/Grace mugshots;
    - PRINT with the exe's outcome table. Every printable ID scores; reprints
      don't.
  - Suspects:
    - the suspect list grows (Montreaux at 202P; Mosely with his print at 205P);
    - links with the exe's rules (one print / one license per suspect, shared
      LH/Estelle license and parchments, six slots);
    - correct links score and can't be unlinked;
    - licenses fill in their plate and set the IDed…Vehicle flags;
    - match analysis matches through the linked prints and sets Matched…,
      scores, and plays the lines;
    - notes; first-visit lines per ego; Gabriel's parchment remark.
  - Not ported: the match-analysis scan videos (EstLSRScan etc.).
  - Verified in game: Gabriel prints the N.Y. Times ID at 202P (item + score).
    Grace links Buchelli's print and license, then matches blood print 1 to
    Buchelli (MatchedBuchelli, IDedBuchelliVehicle, line, score).
  - `tests/test_sidney_make_id.gd` — 17 checks; `tests/test_sidney_suspects.gd` —
    37 checks; 0 failures.

- [x] Sidney, stage 5: Search (`scripts/sidney_search.gd`), ported from GK3.exe
  (analysis doc, "Sidney Search").
  - Terms come from SIDSEARCH.TXT. The shipped HTML pages are rendered with the
    F_TIMES bitmap fonts, bullets, rules and images; links work, and the bottom
    bar shows the link target.
  - Back/forward and the History menu (10 pages).
  - The exe's 15 scoring pages (once each); flags named after pages, from the
    exe's flag table, read at runtime (`GK3ExeTables.load_flag_names`).
  - SIDNEYDIALOG.TXT triggers with Onetime, LSR/LSRMax (only with the LSR item),
    !flags, and several lines each.
  - The templefloorplan trigger's message 9999 (LockedHexagram + the coordinate
    device used on Grace) closes Sidney (`GK3SidneyScreen.exit_by_message`).
  - Verified in game: 908 terms and 9 triggers load; vampire.html and
    solomon.html render; the Vampire flag and score are set.
  - `tests/test_sidney_search.gd` — 35 checks, 0 failures.

- [x] Sidney, stage 6: Analyze files/images/text (`scripts/sidney_analyze.gd`), ported
  from GK3.exe (analysis doc, "Sidney Analyze: files, images, text").
  - The menus, START ANALYSIS, the file preview, two popups.
  - The analyze button's per-file outcomes (fingerprint, license, tape, SUM,
    Teniers first-time line, Serres symbols score) and SidAnalyzed bits.
  - View geometry with the original clips: the Data AVIs are converted once to
    OGV and green-keyed by a shader, then the final images. Shapes are added with
    the typing popup; scores and AnalyzedGeom* flags.
  - The four-clip Teniers sequence; rotate (Parchment 2); zoom (Poussin → Arcadia
    text file; Teniers → verse).
  - Extract anomalies / analyze text with the language choice (BLUE_APPLES_RIDDLE).
  - The Arcadia text window, translate hand-off, and the anagram gate.
  - Verified in game: Parch1Geo.avi plays keyed over the parchment, then the
    triangle shape, flag and score.
  - `tests/test_sidney_analyze.gd` — 32 checks, 0 failures.

- [x] Sidney, stage 7: the Analyze map (`scripts/sidney_map.gd`, `GK3SidneyMap`) and
  the anagram parser (`scripts/sidney_anagram.gd`, `GK3SidneyAnagram`), ported
  from GK3.exe (analysis doc, "Sidney Analyze map", "Sidney anagram parser").
  - Big and little map views; ENTER POINTS on the big map, shapes moved / resized /
    rotated on the little map (which also pans the big view), hover coordinates.
  - START ANALYSIS: the sunrise line (Aquarius), meridian and tomb lines (Leo),
    temple walls (Virgo), grid point lines, temple divisions and the site
    (Scorpio, MarkedTheSite, the site label), the serpent (Sagittarius).
  - Shape snaps: circle (Pisces), square size (Aries) and angle (Taurus),
    hexagram (Libra); DRAW GRID 8x8 on the square (Gemini, Cancer).
  - LSRState follows the exe (`FUN_0064a616`): the count of leading set signs.
  - Grace's coordinate papers, the 0x33 soundtrack / 0x34 site label callbacks,
    message 9999 (to R25 with LockedHexagram, else to the hall).
  - Map state is saved; older saves rebuild the locked features from the flags.
  - Anagram parser from 312P (timeblock index 14): the scramble, words found over
    time, spelling-limited word list, phrase slots, ERASE / EXIT, the IESU reveal
    (Ophiuchus, e_sidney_analysis_complete_anagram) and the no-match path.
  - Not verified in game yet (needs a late day 3 save).
  - `tests/test_sidney_map.gd` — 70 checks; `tests/test_sidney_anagram.gd` —
    31 checks; 0 failures.

- [x] Scene custom classes, stage 1: SIF `custom=` picks a `GK3CustomScene`
  (`scripts/custom_scene.gd`); CallSceneFunction goes to it (analysis doc, "Scene
  custom classes").
  - CHU Four Angels (`scripts/angels_scene.gd`, `GK3AngelsScene`): dots, lines, the
    square solution (5 s, TRACE), all-six-lines line, Erase, first-dot line.
  - CS2 laser heads (`scripts/laser_scene.gd`, `GK3LaserScene`): head positions from
    GK3.exe (`GK3ExeTables.load_laser_heads`), head placement, Grace's turn animations,
    the timed rotation, Cs2Head1-5 / InitHeads, beams raycast against the BSP and heads,
    toggleLasers, StaircaseOpen on the pentagram.
  - TE1 chessboard (`scripts/chess_scene.gd`, `GK3ChessScene`): board from GK3.exe
    (`GK3ExeTables.load_chess_board`), the scene functions, sword lighting as BSP texture
    swaps, dropping tiles, and the click hook (`on_click`: tile clicks set the Te1Tile* /
    Te1Move* variables, floor clicks on the board run SCENE:JUMP).
  - TE5 bridge (`scripts/bridge_scene.gd`, `GK3BridgeScene`): squares placed from GK3.exe
    (`GK3ExeTables.load_bridge_squares`), the start glint and PreFirstJump, the random
    glint cycle, the jump table and turn / jump / stand / turn-back chain, glows that
    drop Gabriel, BishopFallDie, crossing (CrossedBridge, GabeCrossedBridge$). The death
    screen sends "restart" to Bridge/Chess/Circle (FUN_004d5b85). Click picking
    (`GK3SceneObjects.pick_any`) now sees every hit-testable BSP object (hit tests too)
    and, for TE5 and TE3, noun-less props. Hover cursors: see "Hover cursors" below.
  - TE3 ring and pendulum (`scripts/circle_scene.gd`, `GK3CircleScene`): tuning from the
    shipped PENDULUM.TXT, the 24 ring blocks turning, Gabriel carried by the ring, side
    jumps with the exe's 800 ms slide, blade strikes by phase zone and block, grabbing
    the pendulum (riding model, score), the drop onto the altar inside the safe window
    or the fall (landDist), the kill / after-kill / die$ chain. Ring transforms skip the
    picking geometry until a click needs it (`_refresh_dirty_model_geometry`).
  - TE6 demon fight (`scripts/holy_scene.gd`, `GK3HolyScene`): floor clicks set
    Te6ClickedOnFloor instead of walking (the Sheep fight polls it), other clicks per the
    exe, and Asmodeus keeps his height while walking (exe floor mode 5;
    `_actors_without_floor_snap`). The fight itself is the shipped Sheep.
  - SIF [TRIGGERS] (gengine Scene::Update): the ego inside a rect runs <noun>:WALK
    (TE1's FLOOR / FLOOR_TILES light and unlight the board).
    - Fixed 2026-12-03: the walk is stopped before the trigger action starts.
      Stopping afterwards dropped the callback of a walk or turn the action had
      already begun. In LBY 110A, walking out past the desk ran FRONT_DESK:WALK, which
      then hung forever, and every later click was ignored. Verified: entering from
      HAL and heading for FRONT_DOOR now plays Jean's lines and opens her topic bar.
  - Loaded on real data (CS2 212P, CHU 205P, TE1 309P, TE5 309P, TE3 309P, TE6 309P: classes, head
    placement, beam lengths, board, overlays, square placement and picks, ring turning,
    pendulum swing and strike blocks lining up with the blade); not played through yet.
  - `tests/test_custom_scenes.gd` — 129 checks, 0 failures.
- [x] Soundtracks (`scripts/soundtrack_player.gd`, `GK3SoundtrackPlayer`): .STK parsing per
  GK3.exe (FUN_0051bf91 / FUN_0051b52b / FUN_0051ba55 / FUN_0051c063: key defaults,
  MaxDist rules, the Loop → immediate-stop rule, PRS groups) and stop methods
  (FUN_0051b2ef: fade out / immediate / play to end; forced on scene unload). Node
  playback follows gengine's SoundtrackPlayer, because the exe's update slots don't
  decompile: wait and sound timing, Repeat limits, Random rolls, looping nodes holding
  the list, PRS picks, non-looping (ANM PLAYSOUNDTRACKTBS), and ending once every node is
  at its limit. Volume, fade-in, 3D distances and Follow models are applied.
  - Scene [AMBIENT] soundtracks now start with the scene. The SIF decoder had dropped
    them, because their lines have no "=". The previous scene's soundtracks stop at a
    scene change, timeblock change or the map. Saves keep each soundtrack's node,
    counts and sound position (as the exe's [Restore] section does) and resume there.
  - ANM PLAYSOUNDTRACK / PLAYSOUNDTRACKTBS / STOPSOUNDTRACK / STOPALLSOUNDTRACKS.
  - Real data: all 269 shipped .STK files parse (760 nodes, 77 PRS groups); LBY, DIN,
    CHU and R25 play their soundtracks. Not ported: the per-type volume channels
    (SoundType Music/Ambient/SFX) and pausing soundtracks under other layers.
  - `tests/test_soundtrack_player.gd` — 43 checks, 0 failures.
- [x] Eyes (`scripts/face_eyes.gd`, `GK3FaceEyes`; wired in `interpreter._setup_face_eyes`
  / `_compose_face` / `_update_eyes`), from GK3.exe: the [Eyes] table (FUN_0040d5dd), the
  4x4 subpixel grid of each eye bitmap (FUN_004b1e85: 24x25 cells, cell (sx, sy)
  sampled from (3-sx, 3-sy)), eye position = bias + clamped look (FUN_0040d251),
  pixel + subpixel cell with the jitter carried in (FUN_0040dbe6 / FUN_0040dd11),
  jitter rolls and timing (FUN_0040c94b / FUN_0040d955), and [DEFAULT] inheritance
  (FUN_00454196 / FUN_004546a2: eye names, offsets and biases are not inherited).
  - The face is now composited as base, mouth, eyes, eyelids, forehead. The base
    eyelids (<face>_EYELIDS with the Eyelids Alpha Channel; white = lid) are always
    drawn, so the eyes show through them. FACETEX eyelids (blinks) cover them. The
    order follows gengine; the exe's layer order wasn't traced.
  - Sysfuncs: Glance / GlanceX (both eyes look -percent * Max Look Distance / 100 for
    the duration, then back; the exe queues this as a face action, here a newer
    glance replaces the running one, and GlanceX's two eyes share one offset),
    EnableEyeJitter / DisableEyeJitter / EyeJitter.
  - Real data: Gabriel's composited eyes match the painted face; the jitter and a
    glance move them by subpixels / pixels.
  - Look-at eyes (Lookit 'e' / 'a', GAS LOOKAT): eye centers from Eye Separation and
    Head Radius, per-eye angles to the target with |dz| >= 1.5 x Head Radius
    (FUN_0040c4ff), look = -angle / (FOV / 2) x Max Look Distance (FUN_0040c642, left
    and right swapped). The eyes look first when the target is within +-FOV / 2
    (FUN_0040c3bb); a non-quick look with the head uses Eye Short Field Of View
    (default 0.75 x FOV). Otherwise the head turns (see "Head turning") and the eyes
    cover the rest; a target nothing reaches leaves the eyes centered.
  - Real data: a target 30 degrees right gives a -1.0 look; one above looks up; one
    behind gives none; an "he" look at 50 degrees turns the head about 46 degrees and
    the eyes cover the rest.
  - Eye mask fix (2026-12-03):
    - The eye bitmaps carry a dark maroon socket border. Their 24x25 cells are larger
      than the eyelid ring and stick out of the eyelids rect, so the opaque blit
      painted a maroon frame around every character's eyes.
    - The cells are now drawn only through the eye opening: the inverted Eyelids Alpha
      Channel (`GK3FaceEyes.eye_opening` / `masked_cell`). The ring then goes on top.
      All 32 faces with eyes have an alpha channel.
    - This is inferred from the data, not traced: the exe's layer compositor masking
      is open (see the analysis doc).
  - `tests/test_face_eyes.gd` — 62 checks, 0 failures.
- [x] Movie captions: a movie's captions are `<movie>.YAK` (SpeakerCaption lines). The
  exe loads it when the movie starts, if captions are on (GK3.exe FUN_004d8021,
  ".yak" at 0x6eee3c), starts it as an animation with the movie (FUN_004d8378) and stops
  it at the end. `interpreter._play_movie` does the same for PlayFullScreenMovie and the
  timeblock begin/end movies. A SpeakerCaption line stays for end - frame + 1 frames
  (FUN_004a2072) at the YAK's frame rate (the movie YAKs set FRAMERATE 30, like the
  30 fps Binks). Overlapping lines stack, newest at the bottom (gengine's
  CaptionsOverlay stacking), above the movie (`_show_timed_caption`).
  - Data: 15 movies have a YAK (205PEnd, 207AEnd, 212PBegin, 212PEnd, 310ABegin,
    Day3-1..9); the intro, 202AEnd, Day1/Day2 and the AVIs have none. The launch
    sequence's placeholder intro.srt is no longer used; the original intro has no captions.
  - Captions are always on (there is no captions option yet; the exe has one,
    gameOptCaptions).
  - [x] Dialogue captions were hidden behind the inventory close-up: `CaptionLayer` was
    CanvasLayer 15, the same as the inventory and under the close-up (16). It's now
    `CAPTION_LAYER` 21: above the inventory, close-up, fingerprint kit (17) and action bar
    (20), and below the timeblock screen (30). This matches gengine, where
    CaptionsOverlay is canvas 16, over InventoryScreen 5, InventoryInspectScreen 6,
    FingerprintScreen 7 and ActionBar 11.
    `tests/test_ui_layers.gd`: 6 checks.
  - Real data: 205PEND.YAK's lines show and expire on time and stack where they overlap.
  - `tests/test_dialogue.gd` — 14 checks (SpeakerCaption durations), 0 failures.
- [x] Head turning: TurnHead and the Lookit* head component (`scripts/head_turn.gd`,
  `GK3HeadTurn`; gengine has stubs only, so everything here is from GK3.exe). A head turn
  poses the head from four per-model anims, `<model>TurnHeadL/R/Up/Down`: the mesh
  transforms at frame k relative to frame 0 (FUN_004a3ddb) are layered onto the meshes
  on top of the body anim (`GK3ModelRig.mesh_deltas`). Limits = CHARACTERS.TXT HeadFOV
  cut to the anims' own angles; HeadComfortableFOV defaults to 0.75 x HeadFOV
  (FUN_004b4554 / FUN_00454bc8). The head steps one anim frame per frame time toward the
  target frame (FUN_004a3b9b); switching sides returns to frame 0 first (FUN_004b555c).
  - TurnHead(actor, x%, y%, ms) (FUN_004a9b94 / FUN_004b4c97): x% of the right/left
    limit, y > 0 up; holds for ms, then back to center; the wait ends with the hold.
  - Lookit{Actor,Model,SceneModel,Noun,Point}[Quick] (FUN_004a94b5): components spec
    e/h/b/a (FUN_004a8df3), seconds x 1000 ms. Each frame the head turns toward the
    target from the head mesh center (yaw = atan2(x, z), pitch = atan2(-y, z) in the
    body frame, FUN_0041607b / FUN_00409601), clamped to the comfortable limits (Quick:
    full limits); a target past the yaw limit sends the head back to center when the
    body can't turn. LookitCancel ends the look. Targets: an actor's head mesh, a
    model's box center, a point.
  - Real data: Gabriel (R25) builds with limits 60/40/60/34 (the HeadFOV; his anims
    reach 80/40/80/34 degrees), TurnHead turns the head on the neck and returns after
    the hold.
  - The eyes part of a look is done (see "Eyes"). GAS LOOKAT `<target> [components]
    [seconds]` (node 0x0c) and STOPLOOKAT (0x12) start and cancel a look on the
    actor (`gas_script.gd` / `gas_player.gd`); a LOOKAT node doesn't wait.
  - Body turn ('b'; FUN_0041607b -> FUN_004163a9 -> FUN_0041d29c): when neither the
    eyes nor the head reach the target, an actor standing idle turns in place to face
    it if it is more than 6 degrees off (`GK3HeadTurn.body_turn_heading`,
    `interpreter._look_body_turn`). While the body may turn, the head's yaw is
    clamped. The ego turns through its walker (`turn_to`); NPCs turn at the same rate.
    Turn animations aren't played, and the exe's extra owner flag (look owner +0x38)
    isn't identified.
  - The only shipped body look is LBY202P: LookitActor("estelle", "emilio", "b", 1000).
    Lookit doesn't wait (FUN_004a94b5 takes no waiter).
  - Real data: Gabriel (R25) turns 90 degrees for 'b' and 'hb' and doesn't move for
    4 degrees; Jean (LBY 202P) turns to face Wilkes.
  - Not registered because no shipped script uses them (commented in `sheep_api.gd`):
    LookitModelX/QuickX, LookitLock/Unlock, LookitMouse/Player.
  - `tests/test_head_turn.gd` — 51 checks, 0 failures; `tests/test_gas.gd` — 31 checks
    (LOOKAT / STOPLOOKAT).
- [x] Location/actor name validation, from the tables in GK3.exe; gengine uses its own
  hand-made Locations.txt / Actors.txt instead. `GK3ExeTables.load_name_tables` reads
  them at runtime:
  - 83 location codes. FUN_004afb34 is a case-insensitive linear search; entry 0, "non",
    is invalid.
  - 33 actors. FUN_004af976 maps the noun table to the actor noun ids, plus a
    "LADY HOWARD" alias.
  - The LocTime sysfuncs (IsCurrentLocation, WasLastLocation, SetLocation,
    SetLocationTime, Get/SetEgoLocationCount, WasEgoEverInLocation, IsActorAtLocation,
    IsActorOffstage, SetActorLocation, SetActorOffstage) treat a bad name as an error:
    a warning is logged and the call returns 0 or does nothing. Without the exe, any
    non-empty name is accepted.
  - Fixed: IsActorOffstage and IsActorAtLocation(actor, "") mean "not in the current
    location" (FUN_004a8b65), not "has no location".
  - SetActorOnMap / IsActorOnMap aren't used by any shipped script and stay
    unregistered (commented).
  - Real data: all 1,028 literal location/actor arguments in the shipped scripts are
    valid; the full script run logs no invalid names.
  - `tests/test_sheep_api.gd` — 87 checks, 0 failures; `test_sheep_api_real.gd` — 0
    problems.

- [x] Hover cursors (2026-12-03): `scripts/cursor_hover.gd` (`GK3CursorHover`), wired in
  `interpreter._update_hover_cursor`. From GK3.exe:
  - Scene hover `FUN_00500b06` / `FUN_00500e7d`:
    - c_point when nothing is under the mouse or the object has no usable noun.
    - An object's custom verb shows its VERBS.TXT cursor, e.g. C_EXIT_FORWARD.
      INSPECT turns into INSPECT_UNDO on the object being inspected (`FUN_004da433`).
    - Otherwise an interactive noun shows c_zoom. Moving straight onto another noun
      switches between c_zoom and c_zoom_2, so neighbouring objects can be told apart.
  - Custom scene hovers (vtable +0x114), via `GK3CustomScene.hover_cursor`:
    - TE5 `FUN_00446260`: c_zoom over a square when not busy.
    - TE3 `FUN_0045850e`: c_zoom over reachable ring blocks, c_grab over the pendulum
      or the altar when grabbable.
  - c_point is now the default cursor everywhere (`FUN_00476200(NULL)`); before, the
    OS arrow showed.
  - The scene hover is paused while an action plays, as in gengine; the cursor stays.
  - Verified in R25 110A with a mouse sweep: the highlights alternate over
    WINDOW/DUMB_WAITER/BED/DRESSER/..., and the exit shows C_EXIT_FORWARD.
  - Driving map `FUN_0047dedc` (`GK3DrivingScreen.hover_step`): c_zoom over an
    enabled location button, c_point elsewhere. "MapSwoosh" plays only when the hovered
    button changes, which replaces the old play-on-mouse_entered. The cursor is left
    alone while the map is busy (follow mode). Verified live: LHE → C_ZOOM and one
    swoosh; off the button → C_POINT.
  - c_wait (`GK3CursorHover.WaitStack`): a counted guard (`FUN_00476d9f` /
    `FUN_00476dea`) wraps `interpreter._show_selected_scene`, which covers scene
    changes (`FUN_00520b49`) and save restores (`FUN_0049a145`). The cursor set during
    a wait is restored afterwards. Not ported: the 750 ms "Auto Wait Delay" stall
    watchdog, a timer thread in the exe. C_WAIT.CUR has frames, but only the first
    is shown, as with every .CUR.
  - Fixed on the way: since 908ac55, `_get_driving_screen` set the Sidney anagram's
    `loop_sound`/`stop_sound` callbacks. GK3DrivingScreen has no such members, so
    the map failed to open with a script error, and the anagram's looped scramble
    sound never played. Both callbacks now go to `_get_sidney_screen`.
  - `tests/test_cursor_hover.gd`: 29 checks; `test_driving_screen.gd`: 76.

## Still open from Phases 1-3

Milestone (2026-12-06): the game has been played through to the end once.

Bug list from the first full playthrough (2026-12-06; not investigated yet):
- [ ] TE6 demon fight: contacting Grace about the demon while Gabriel stands on
      the sarcophagus makes the game unresponsive.
- [ ] TE6 demon fight: walking away from the demon, Gabriel walks in an arc that
      takes him to the vampire in the middle of the pentagram.
- [x] Solomon's temple (TE4) gloves: picking up a glove left the gloved Gabriel
      (`gag`, GABRIEL_DISGUISED) standing at the pedestal while the plain model
      stayed playable (fixed 2026-12-10).
  - TE4.SHP GetGold$/GetLeather$: HideModel("gab"), SetEgo("Gabriel_Disguised"),
    gagte4get*Glove1, ShowModel("gag"). PutGold$/PutLeather$ (and the
    TakeStoneFrom* deaths) swap back.
  - HideModel on the ego did nothing (the player body is not a scene-object box),
    and SetEgo only renamed the ego in GameProgress.
  - Now SetEgo emits `ego_actor_requested`, and `interpreter._switch_ego_actor`
    swaps the two actors: the new ego's mesh moves into the player body at its
    actor's spot, the old ego gets a world actor node where the player stood. The
    animated models are kept and only their actor callbacks are rebound
    (`_bind_actor_callbacks`). Show/HideModel on the ego model toggle the player
    body. Saves store the controlled actor (gengine Scene::OnPersist egoNoun).
  - SetEgo no longer changes the Sheep ego name (gengine Scene::SetEgo sets only
    mEgo; Scene::mEgoName stays). TE4 needs it: the glove goes to Gabriel's
    inventory before SetEgo, and GLOVE_TABLE + GILT_GLOVE is under GABE_ALL
    (IsCurrentEgo("Gabriel")) while the gloved actor is controlled.
    Not yet confirmed in GK3.exe: the thunks (SetEgo 0x50ac48, GetEgoName
    0x50a7b6, IsCurrentEgo 0x50a887) aren't Ghidra functions; add them to
    `gk3-seeds.tsv` to decompile.
  - The swap also ends a running walk cycle on the old ego's anims and resets
    `ego_walk_speed`, so ga3/gag walk at their own stride.
  - MOP102P RentBike$ is the only other SetEgo user (GABRIEL_DISGUISED = ga3).
    ga3 now walks as the ego (SetActorPosition / WalkToAnimation on the player body).
  - `tests/test_ego_swap_real.gd`: 30 checks (TE4 GetGold/PutGold, save/restore
    while gloved, the MOP102P SetEgo sequence).
  - Seen on the way (not fixed): freeing the interpreter while
    `_restart_idle_after_walk` waits (up to 30 frames after a walk-stop anim)
    leaks the model it holds, and Godot then segfaults at exit.
- [x] TE4 mirror platforms: the upright mirror showed no reflection of Gabriel.
  GabTe4ToMirrorL/R's [MTEXTURES] swaps "MirrorL,0,0" to MirrorMoveLeft and then
  MirrorGabeBad. Submesh 0 is one side of the frame, though. All five submeshes
  use MIRRORLEFT1 and the glass is submesh 4, so the glass kept the old
  tilted-mirror image. `interpreter._on_model_texture` now swaps every submesh of
  that mesh that shows the same texture (gengine applies the same workaround).
  Checked by screenshots of the step-on/step-off flow. In GK3.exe the
  MTEXTURES node methods (vtable 0x69495c: FUN_00549d30/d70/db0) only hand off to
  the model and texture managers (FUN_005477f0, FUN_005510d0). How the exe resolves
  the submesh isn't traced yet.
- [x] TE4 after the room is lit: the tilted mirrors stayed drawn behind the upright
  ones, and the centred pointer stayed drawn while the pointer turned. TE4.SIF
  hides the static BSP copies `te4lmirror_scene`, `te4rrmirror_scene` and
  `te4pointer_scene`; the `mirrorl`/`mirrorr`/`te4pointer` props animate
  instead. DemonStone$ calls `SetScene("te4b")`, and
  `GK3SceneObjects.adopt_states` drew every BSP object of the override (as in
  gengine's fresh BSP), so the copies came back. Now hidden scene models stay
  hidden under an override. Objects the scene has no state for are still drawn.
  Not confirmed in GK3.exe; the evidence is TE4's data. Saves made in TE4 after
  lighting the room hold the bad state; leaving the room and coming back clears it.
  Checked with screenshots of the lit room (mirror step, pointer turn).
  - `tests/test_te4_mirrors_real.gd`: 14 checks (hidden copies under te4b,
    mirror glass texture on step-on/step-off).
- [x] TE6 demon fight: asking Grace for advice (the radio) left the scene dead.
  During RadioButton$'s voice-over, Fight_Background$ timed out and set the
  SCENE:DAGGER game timer. It fired into the running radio action and
  `execute` dropped it ("another action is in progress"), so no Sheep thread was
  left. `GK3SheepAPI.advance_time` now holds an expired game timer while an
  action plays, re-checked per timer (gengine GameTimers::Update:
  `secondsRemaining <= 0 && !IsActionPlaying()`). In GK3.exe, SetGameTimer is
  thunk 0x50be82 -> FUN_004acd68 -> FUN_005211fa (StageMgr timer list at +0x2c;
  timer objects with vtable 0x691738, built by FUN_0051ff18, mNoun/mVerb at
  +0x38/+0x3c). StageMgr's vtable method 0x5212c5, which likely fires them, isn't
  a Ghidra function yet, so the hold rule is gengine's. Seed it to confirm.
- [x] SetActorPosition cancels an NPC walk (`interpreter._stop_npc_walk`; gengine
  SetActorPosition -> Walker::StopWalk, "matches the behavior observed in the
  original game"). TE6 Sarc_BackGround$ puts Asmodeus at Demon_4 while
  DemWalk_Background$'s WalkTo is still under way.
  - `tests/test_te6_demon_real.gd`: 15 checks (radio + SCENE:DAGGER,
    SetActorPosition during a walk, ANM takeover).
- [x] TE6 coffin: "the animations don't match" (2026-12-10). The cause was climbing
  during the floor talisman stun. Fight_Background$ starts Talisman_Background$
  without waiting; Sarc_BackGround$ is entered while it still runs (the loop
  accepts a sarcophagus click while Te6Talisman is set). Its relative
  DemTe6Stun / DemTe6GrabsThrt kept playing their full length over the coffin
  anims (DemTe6AprGabe, DemTe6React_2/Stun_2), and its final ClearFlag
  Te6Talisman could land after the coffin talisman.
  - Fix: the GK3.exe ANM takeover in `animator.gd` (`_stop_superseded`). Before
    an ANM starts, FUN_0041fddc -> FUN_00420229 stops every playing ANM (resource
    flag bit 2: FUN_00548e70 / FUN_00549520) that is the same animation or names
    one of its models, via FUN_00420cd6(anim, 0xffff, 1). A walk start does the
    same for the actor (FUN_0041d94a -> FUN_00420b6f(actor, 0xfffe, 1)). The 1 makes
    FUN_0041fe43 -> FUN_00420132 queue the stopped ANM's wait handle on the Sheep
    release list (FUN_00406d0c -> FUN_0053b3d0), so its script continues at once.
    Only the GAS owners (FUN_0042dbc3, FUN_0042dcf7) and scene teardown
    (FUN_00420974) stop without releasing. The SetActorPosition sysfunc
    (FUN_004a986b -> FUN_0041d603) stops only the walk, as in gengine.
  - GAS anims take part too: the GAS player (FUN_0042f471, anim id at +0xa8)
    starts them through the same FUN_004209ea, with no priority gate
    (FUN_0042e2c4 is a name lookup). Sarc_BackGround$ calls StartIdleFidget every
    loop, so the demon's fidget cuts the leftover floor anims within frames of
    the climb. With scripted ANMs alone, the floor thread's final ClearFlag
    Te6Talisman landed right when the player could first use the coffin talisman,
    and the dagger then killed Gabriel (user report, same day).
  - Port scope: the ANMs that get stopped are scripted ones (GAS anims and walk
    cycles have owners that stop them); YAKs never take part; walk starts only
    stop others. Gengine has no takeover, and its GKActor::StartAnimation keeps a
    GAS anim from overriding a scripted one; GK3.exe does not.
  - Harness result: talisman on the floor, climb mid-stun, talisman on the coffin
    at once, dagger -> GabTe6AtcksThrt_2 + DemTe6Stun_2 -> GabTe6KillsDemon. The
    wait / dagger-first / late-dagger paths are unchanged.
- [ ] TE3 pendulum room: the door closes in front of Gabriel. Possibly the door's
      initial position is wrong and its animation plays in the wrong direction.
- [ ] End sequence: the ending cinematics aren't hooked up. They don't play and
      aren't converted.

Watch list (revisit only if they cause trouble):
- 23 shipped YAKs have no DIALOGUECUE (found 2026-12-05 by the YAK cue check in
  `tests/test_animation_real.gd`). A dialogue line without a cue never finishes,
  and neither does a Sheep wait on it. That is the same symptom as the ARM 202P
  freeze, which was fixed with atoi parsing and late-cue clamping.
  - 19 are movie or timeblock caption tracks, which play as captions and don't
    need a cue: 205PEND, 207AEND, 212PBEGIN, 212PEND, 310ABEGIN, CIRCUSANNOUNCE,
    CIRCUSEMILIO, CIRCUSGABRIEL, CIRCUSGRACE, CIRCUSJEAN, DAY3-1 .. DAY3-9.
  - 4 are dialogue lines: E0XLOT44QR2, E1AF9J23MP1, E1AFBW23MP1, EABEPHONEFLAPPER.
    If a StartDialogue reaches one of these, the scene hangs.
  - If one does hang, check what GK3.exe does when a YAK ends without a cue. The
    fix may be to finish the line when the YAK animation ends.

Gameplay-blocking:
- Scene custom classes: all six shipped kinds are ported (CHU, CS2, TE1, TE3, TE5, TE6);
  CHU and CS2 are played through so far. The data-workaround inits (MS3, CSE, LBY, CD1) are done.
  - CHU 205P played through (2026-12-03): the first dot plays 18P1F0M021; a path with
    diagonals doesn't solve it; the square solves it (18P9M0MCE1), after which LOOK
    gives the DONE_TRACING line. Three fixes came out of it:
    - The scene ego now comes from the SIFs (timeblock SIF first, then general) and is
      set in GameProgress before the rest of the scene loads. Before this, IsCurrentEgo
      stayed "Gabriel" in Grace timeblocks (gengine SceneData::DetermineWhoEgoWillBe;
      `interpreter._sif_ego`).
    - SIF section headers are cut at the first ']' after the condition. CHU.SIF's
      pamphlet section ends "}]]", and its condition failed to compile, so the pamphlet
      never appeared.
    - Hit tests are transparent where their texture is magenta (gengine
      BSP::RaycastPolygon; `GK3SceneObjects._hit_test_passes`). CHU's four angel
      hit tests are the same quad stacked four times; before this, every click picked
      the front one (FOUR_ANGELS4), so the puzzle couldn't be solved.
    - Data quirks, left as they are: the NVC cases G_DONE_PISCES_NOT_ARIES and
      DONE_CANCER_NOT_LEO are never defined. G_DONE_TAURUS_NOT_GEMINI is defined only
      in CHU_ALL but also used in INV_ALL / GLB205P. All three count as not met
      outside their scope, the same as gengine.
  - CS2 212P played through (2026-12-03): all heads at index 1 opens the staircase
    (cs2stropn19/20, 08B6L4RL51/52), and PATTERN_UNDER_STAIRS:GO_DOWN leads to CS5. The
    button, the lasers, head turns
    (Grace's GraCs2TrnHead anims) and the script's 0..4 turn limits (08B061DK91 /
    08B0654DO1) work. Checked in a probe: with every head at index 1 (or 3), each beam
    stops on the head two along, so the pentagram geometry is right.

Fidelity / polish:
- (none open; Sheep call kind 2 turned out to be the preload scan, not needed)

## Phase 4 — Dialogue + cinematics hooks

- [x] `scripts/dialogue_manager.gd` — YAK/topic playback; topic counts in
  game_progress (done in Phase 3: dialogue, captions, lip sync, conversations).
- [x] Videos from Sheep — PlayFullScreenMovie(X) and timeblock begin/end movies via
  `interpreter._play_movie` (launch-sequence conversion helpers). A separate
  `cinematic_player.gd` turned out unnecessary. Movie captions: `<movie>.YAK` starts
  with the movie (see "Movie captions").
- [x] Movie hook audit (2026-12-07). The shipped data plays movies from 13 compiled
  Sheep calls only; no NVC/SIF Sheep plays one. The calls: ARM202P DAY2-1/2-2, CSE303P DAY3-1,
  GRI_ALL DAY3-2, R27306P DAY3-3, R25309P DAY3-4, TE4 DAY3-5, TE6 DAY3-6..B. The other
  movies are the timeblock begin/end movies, the launch clips (Sierra/intro) and Sidney's AVIs. Fixed:
  - Names with an extension ("DAY2-1.bik", 11 of the 13 calls) never matched a Data
    file, so those movies were skipped silently. `interpreter.movie_base_name` strips
    .bik/.avi (gengine VideoHelper).
  - PlayFullScreenMovieX autoclose was ignored. With 0, the last frame stays up (gengine
    VideoPlayer mAutoclose); every such call is followed by SetLocation or another
    movie. The frame is released when the next movie starts, the next scene loads
    (`_enter_scene_logic`), on a same-location SetLocation, or by the timeblock flow
    (GameProgress::StartTimeblock Hide).
  - Movies were stretched to the window. They now keep their aspect ratio, centred and
    capped at 2x the movie size (`interpreter.movie_rect`, gengine VideoPlayer::RefreshUI).
  - Sheep movies couldn't be skipped and clicks reached the 3D scene. The movie now takes all
    input; Esc or a click skips it.
  - The movie layer pauses scene sounds and soundtracks and resumes them on close
    (gengine Layer::Pushed / AudioManager::SaveAudioState).
  - PlayMovie registered (gengine SheepAPI_Rendering: native size, translucent backdrop).
  - Unreferenced by any script or by the exe: day1-1, day1-2, day2-3, day2-4, day3-c and day3-d
    (left unplayed). The Sidney suspect-scan AVIs are still not ported.
  - Tested: `tests/test_movie_playback.gd` — 13 checks, 0 failures; `test_sheep_api.gd`
    90 checks; `test_sheep_api_real.gd` checks all 13 movie names resolve in Data.
- [x] Esc skip (2026-12-07). Original behavior (gengine GameCamera ESC): the action bar, then
  the option bar, then a playing movie, else Scene::SkipCurrentAction. With an action
  playing, ActionManager::PerformPendingActionSkip stops the sounds that started with
  the action, runs the game world in 0.1 s steps until the action ends (no new sounds,
  captions or movies; walks jump to their ends, Walker::SkipToEnd), stops the sounds
  again and hides the captions. With no action, every walking actor skips to the end of
  its walk.
  - `interpreter._skip_current_action` / `_advance_game_world`: 100 steps (10 s of game
    time) per frame until the action ends (most end within the first frame), cap 900 s.
    Sheep timers/VM, animator, fidgets, head turns, custom scenes, glides and walks
    advance. Stopped sounds call their `done`, so PlaySound waits go on. A timeblock change ends the skip, and its movies still play.
  - Port addition, GameSettings `esc_skip` ("action" default / "line"; options panel
    "Esc skips"): "line" ends only the YAK being spoken (`GK3Animator.skip_yak`: the rest
    of its frames run without sounds/captions, so its DIALOGUECUE starts the next line or
    finishes the dialogue, and its last LIPSYNCH rests the mouth). With no action, both
    modes skip walks.
  - Not done: gengine's SkipToEnd special cases (walk-to-see targets); soundtracks don't
    advance during the skip (gengine SoundtrackPlayer also ignores it).
  - Tested: `tests/test_esc_skip.gd` — 21 checks, 0 failures; `tests/test_action_skip_real.gd`
    (R25 110A: a 60 s timer+walk action and a 3-line VO action end on Esc; line mode
    advances one line) — 12 checks, 0 failures.

## Phase 5 — Debug/parity tooling

- [x] Debug console: `scripts/debug_console.gd` (2026-12-03) is GK3.exe's MiniConsole.
  The old evidence line was wrong: "Analyze Screen" and the 5000-5999 handler belong
  to Sidney's Analyze window.
  - Ctrl+Shift+` toggles it (FUN_004269db). It's laid out from GAME.CFG [MiniConsole]
    with the MINISNAKY background and the F_MCONSOLE_* fonts.
  - Enter runs the line, Esc closes, and Up/Down browse up to 20 history lines.
  - A line is either a location/time jump ("R25 110A", "110a", "lby"; FUN_004ae3c5,
    using the timeblock table now read from GK3.exe) or Sheep compiled as
    `` `Console`:N ``.
  - Retail has no full scrollback console, and its console sysfuncs (OpenConsole,
    PrintString, ...) have no code, so the port leaves them unregistered.
  - Checked live in R25 110A: Sheep set a game variable, a compile error showed in the
    display line, and "lby 110a" loaded LBY.
  - Tests: `test_debug_console.gd`, 36 checks. Analysis doc: "MiniConsole".
- [x] Regression harness (2026-12-03): `scripts/regression_harness.gd`
  (`GK3RegressionHarness`) runs the game logic headless against the real data.
  - Scene loading follows the interpreter: SIF ego, SIF conditions, NVC action sets,
    then SCENE:ENTER. Actions run through the real action manager and Sheep VM.
    Requests that need the renderer (walks, anims, dialogue, ...) complete at once.
    Sheep location/time changes reload the scene.
  - Not simulated: SceneFunctions Init, SIF custom scene classes, the timeblock
    completion check, and UI screens.
  - Scenarios are `tests/regression/*.txt`. Commands: `scene`, `action`, `sheep`,
    `wait`, and `expect score/scored/flag/var/nvcount/chats/item/location/timeblock/ego/action`.
    `tests/test_regression_real.gd` runs them all (`-- <name>` runs one, `-- -v`
    prints the action log).
  - First scenario: `r25_110a_opening.txt`, 17 checks. It picks up the tape and the
    hanger (e_110a_r25_tape / e_110a_r25_hanger, 2 points each per the exe's score
    table), checks a repeated score event doesn't count twice, opens the dresser,
    unlocks the dumb waiter and leaves for HAL.
  - Unit test: `test_regression_harness.gd`, 7 checks (synthetic state).
  - `GK3SceneLogic.sif_ego` now holds the SIF ego rule, shared with the interpreter.
  - `mop_102p_rent_bike.txt` (2026-12-04), 8 checks: the moped rental in the Mosely
    disguise (MOP102P `RentBike$`). It covers the ego swap to GABRIEL_DISGUISED and
    back, the keys, binoculars and shovel, `e_102p_mop_disguise_gabe`, and the move to
    RC1. Interpreter fix that came with it: `SetActorPosition` on an actor with its
    own scene node now moves that node, as gengine `Scene::GetActorByNoun` does.
    Before, because SetEgo had made GABRIEL_DISGUISED the progress ego, it moved the
    hidden player body. The actor stayed at the origin and its WalkToAnimation took
    ~90 s, so the game looked frozen. (The harness can't see that bug, since walks
    complete at once.)
    - Still open: Sheep SetEgo only changes the progress ego. The interpreter's
      scene ego (player body, `ego_noun`) doesn't switch to another actor as in
      gengine `Scene::SetEgo`. Shipped scripts only swap inside cutscenes that end
      in a location change, as RentBike$ does.

## Open evidence gaps (may need another REA batch)

All four gaps listed here earlier are closed (2026-12-03):
- SysFunc record layout: confirmed in `FUN_005a25ab` (analysis doc, "SysFunc
  registration records").
  - Records are variable-length: name length, name, signature, thunk, flags,
    availability, return type, argc, arg types.
  - Flags: bit 0 waitable, bit 1 thread context, bit 2 preload-aware.
  - Availability 2 = stripped from retail: the VM returns 0 without calling.
  - 455 records, 149 of them stripped.
- Sheep opcode map: recovered from `FUN_005a1f5b` (analysis doc, "Sheep opcode map").
  The numbering matches gengine. Behaviour changes in `sheep_vm.gd`:
  - Divide/modulo by zero, 0x0C and unknown opcodes (incl. the breakpoint, 0x34) end
    the thread. Before, the port pushed 0 and went on.
  - Float ==/!= are exact (before, gengine's epsilon).
  - None of the shipped scripts hit these.
  - test_sheep_vm: 60 checks. sheep_vm_real: 1481 functions, 0 problems.
- Verb/noun tables: they are in the exe. Nouns are at 0x6ef254 (0x552 sorted names,
  id = index + 1; `GK3ExeTables.load_name_tables`) and verbs at 0x6f61d4 (ChessScene
  notes). The verb bar itself comes from VERBS.TXT.
- Timeblock completion: native code, not data. It's `FUN_00492266`, ported in
  `timeblock_rules.gd` (analysis doc, "Timeblock completion").

No open evidence gaps are listed now.

## Findings from the .shp parser work (2026-11-06)

- **All 225 .shp assets in the BRN archives are LZO type-2 compressed.** Raw BRN
  reads start with an LZO frame (`\x1aGK3Shee…` at offset 9); decompressed bytes
  begin with the `GK3Sheep` magic. They read through the existing
  `gk3_lzo_extract.exe` bridge (verified by `tests/test_sheep_real.gd`).
- **asset_loader.find_asset gaps** (fixed): `.shp` is in the extension fallback list.
  Extensionless BSP names must be looked up as `.BSP` explicitly (HAL.MUL would match
  first).
- **Real script shape**: e.g. `ARM202P.SHP` = 43 sysimports, 166 string constants,
  32 functions, 8,791 bytes of bytecode. Small `*_all.shp` files = 1 sysimport,
  1 function, ~22 bytes of bytecode (likely stub/init scripts).
- `.shp` section names confirmed in real files: SysImports, StringConsts, Variables,
  Functions, Code. The `SheepImports`/`SheepExports` sections from the binary's
  table were not present in the sampled scripts.

## Toolchain note

The persistent REA session runner (D:\tools\rea-mcp-session.mjs) is available for
follow-up batches: write D:\tools\work\batch-NNN.json and collect out-NNN.json.
Ghidra reimport takes ~5 min per cold start; batch aggressively.
