# Godot Port — Next Steps Roadmap

Ordered by dependency and impact. Cross-referenced against
[gk3-game-logic-analysis.md](gk3-game-logic-analysis.md) evidence.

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
  - Not yet: save/restore of blocked threads (gengine `OnPersist` restarts them from
    `wait_block_code_offset`; the field is tracked already).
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
  - Shipped scripts import 139 distinct sysfuncs; 47 of those are implemented. The
    other 92 (animation, camera, dialogue, walking, models, sound) need the scene
    runtime; the VM warns once per name and counts calls in `vm.unimplemented_calls`.
    Most called: StartAnimation, CutToCameraAngle, SetMood, ContinueDialogue,
    ClearMood, StartMoveAnimation, StartDialogue(NoFidgets), TurnHead, WalkTo.
  - Not yet: call kind 2 (attach-or-start) from FUN_005a0e92 isn't used by any
    sysfunc gengine implements; location/actor name validation (gengine uses
    hand-made Locations.txt/Actors.txt — the real tables are likely in GK3.exe too).
  - Note: scripts use explicit "Gabriel"/"Grace" inventories; the HUD still shows the
    default ("" actor) inventory and should switch to the ego's when scenes run Sheep.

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
    (conversation state only — enter/exit anims and conversation cameras not yet).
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
  - Not yet: other walkers as obstacles (gengine avoids them), WalkTo for NPCs.
- [x] Scene objects (`scripts/scene_objects.gd`, `class_name GK3SceneObjects`)
  - BSP object names and each surface's object index are parsed; the object id is
    baked into vertex COLOR (mesh cache `meshes_v3`), and the lightmapped shader
    discards hidden objects via a mask texture — no mesh split needed.
  - SIF models: `type=scene` = visible/clickable BSP object, `hidden` = neither;
    `type=HitTest` = never drawn, clickable unless hidden (gengine
    Scene::CreateSceneModel). Walk collision is rebuilt from visible non-hit-test
    geometry. Fixes the light-blue box above R25's wardrobe; R25 at 110A shows
    the made bed and hides the sheet-only/unmade variants.
  - Clicking: a CPU ray pick over clickable objects (BSP triangles and prop/actor
    triangles) opens the verb menu; floor clicks still walk.
  - Tested: `tests/test_scene_objects.gd` — 17 checks, 0 failures.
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
  - Not yet: NPC walking (WALKTO for non-ego actors continues immediately), DLG lines,
    conversation talk/listen fidget switching (DialogueManager).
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
  - Lip sync (gengine FaceController): LIPSYNCH blends <face>_MOUTHnn onto the
    actor's <face>_FACE texture at FACES.TXT "Mouth Offset" (eyes/blinks not yet).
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
    — stubs in gengine). DOR facing helpers aren't needed: walk cycles play anchored.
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
  - Not yet: eye/blink face animation, moods/expressions/glances, LookAt, soundtracks
    (STK/PlaySoundTrack), other walkers as path obstacles.
- [x] Timeblock screen and end-of-timeblock flow (gengine GameProgress
  EndCurrentTimeblock / StartTimeblock, TimeblockScreen)
  - SetTime: stop the scene's scripts and sounds, play "<old>end" movie, change the
    timeblock (chat counts reset), show the timeblock screen, play "<new>begin", reload
    the location, release the caller.
  - `scripts/timeblock_screen.gd` (`GK3TimeblockScreen`): TBT<tb> background, D<tb>.SEQ
    text animation at the per-timeblock offset, CLOCKTIMEBLOCK.WAV, Continue (C/Esc)
    and Save (disabled until a save screen exists); 640x480 layout scaled to fit.
  - Movies: Bink in DataDir via the launch sequence's bridge/FFmpeg conversion
    (cached .ogv; the first conversion blocks ~20 s), click/Esc skips.
  - Verified: SetTime("102P") from R25 110A shows "Day 1, 2pm - 4", Continue reloads R25
    in 102P; 202aend.bik converts and plays.
  - Tested: `tests/test_timeblock_screen.gd` — 9 checks, 0 failures.
  - Not yet: the timeblock screen at new-game start, save from the screen.
- [ ] The remaining unimplemented sysfuncs (camera, dialogue, walking, sound) —
  scripts already reach them, e.g. CutToCameraAngle, WalkTo.

## Phase 4 — Dialogue + cinematics hooks

- [ ] `scripts/dialogue_manager.gd` — YAK/topic playback; topic counts in game_progress.
- [ ] `scripts/cinematic_player.gd` — start/stop videos from Sheep (existing
  launch-sequence player code is reusable).

## Phase 5 — Debug/parity tooling

- [ ] Debug console overlay (binary evidence: commands 5000-5999; a subset like
  "Analyze Screen" / timeblock display helps parity testing).
- [ ] Regression harness: load a .shp, run a scripted verb sequence, diff
  score/flag state against expected values.

## Open evidence gaps (may need another REA batch)

- Exact 36-byte SysFunc record layout fields +12/+16/+20/+24 (flags/arg counts).
- Sheep bytecode opcode map (not yet recovered from GK3.exe — gengine SheepVM is the
  reference). Shipped scripts use 28 of the 52 opcodes; none use 0x0C, MulI/DivI,
  any float arithmetic/comparison, or Yield.
- Verb/Noun tables in the binary ("VerbManager" string search returned 0 hits;
  verbs likely come from .shp data, not the exe).
- Timeblock completion criteria (which flags gate each transition) — data-driven,
  likely in day*.brn Sheep scripts rather than the exe.

## Findings from the .shp parser work (2026-11-06)

- **All 225 .shp assets in the BRN archives are LZO type-2 compressed.** Raw BRN
  reads start with an LZO frame (`\x1aGK3Shee…` at offset 9); decompressed bytes
  begin with the `GK3Sheep` magic. They read through the existing
  `gk3_lzo_extract.exe` bridge (verified by `tests/test_sheep_real.gd`).
- **asset_loader.find_asset gaps**: `.shp` is not in its extension fallback list,
  and only exact lowercase names resolve. When Sheep is wired into the interpreter,
  add `.shp` to the fallback list (see asset_loader.gd `find_asset`).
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
