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
    (e.g. ARM202P.SHP: 43 sysimports, 166 strings, 3 funcs, 8,791 bytecode bytes).
    All 225 .shp assets are LZO type-2; they read through the existing
    `gk3_lzo_extract.exe` bridge.
- [ ] `scripts/sheep_vm.gd` — interpreter core
  - Opcode dispatch for the Sheep bytecode ISA (from gengine SheepVM::Execute).
  - Stack machine: push/pop int/float/string, call/return, branch, arithmetic.
  - Per-instance thread list; `wait` suspends until a notify link fires.
- [ ] `scripts/sheep_api.gd` — SysFunc registry
  - Register functions by name (as the binary does: paired name+signature strings).
  - Start with GameLogic family: GetScore/SetScore/IncreaseScore/ChangeScore,
    GetFlag/SetFlag/ClearFlag, GetGameVariableInt/SetGameVariableInt/IncGameVariableInt,
    timeblock getters/setters. Back them with `game_progress.gd`.
  - Call kinds from FUN_005a0e92: 0 async, 1 blocking-wait, 2 attach-or-start.
    In Godot: async = fire-and-forget Callable; wait = suspend VM thread until the
    callee signals completion; attach = find existing thread by name.
  - `$`-suffixed function name convention when resolving entry points.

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
- Sheep bytecode opcode map (not yet recovered — gengine SheepVM is the reference).
- Verb/Noun tables in the binary ("VerbManager" string search returned 0 hits;
  verbs likely come from .shp data, not the exe).
- Timeblock completion criteria (which flags gate each transition) — data-driven,
  likely in day*.brn Sheep scripts rather than the exe.

## Toolchain note

The persistent REA session runner (D:\tools\rea-mcp-session.mjs) is available for
follow-up batches: write D:\tools\work\batch-NNN.json and collect out-NNN.json.
Ghidra reimport takes ~5 min per cold start; batch aggressively.
