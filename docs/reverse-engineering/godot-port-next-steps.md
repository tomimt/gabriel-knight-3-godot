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

- [ ] Run a location's init Sheep on scene load: R25 day-1 uses `r25.shp` etc.
  The port already loads `R25` / `110A`; locate the matching .shp via the BRN index
  (`asset_loader.find_asset`).
- [ ] Noun/verb interaction: click on an entity proxy -> look up its noun -> run the
  noun's Sheep `verb$` handlers; fall back to default responses on miss.
- [ ] Timeblock transitions: when scripts complete the required actions, advance
  `game_progress.current_timeblock` and reload the scene with the new timeblock SIF.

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
