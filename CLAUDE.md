# Gabriel Knight 3 — Godot interpreter

Godot 4.8 (GL Compatibility renderer) project that loads and runs the **original GK3 data**
from a GOG install. It interprets the shipped content (BRN archives, BSP scenes, SIF/SCN,
Sheep scripts); it does not recreate or bundle game assets.

## Key docs (read before non-trivial work)
- [README.md](README.md) — setup, feature status, native bridge build.
- [docs/reverse-engineering/godot-port-next-steps.md](docs/reverse-engineering/godot-port-next-steps.md)
  — the roadmap. Tick boxes and add findings here as work lands.
- [docs/reverse-engineering/gk3-game-logic-analysis.md](docs/reverse-engineering/gk3-game-logic-analysis.md)
  — evidence recovered from `GK3.exe` (addresses, struct layouts, dispatch semantics).

## Layout
- `scripts/` — all GDScript. Core: `asset_loader.gd` (BRN index + extraction),
  `interpreter.gd` (scene loading/rendering), `sheep_script.gd` (.shp parser).
- Autoloads: `GameProgress` (`game_progress.gd`: score/flags/timeblock/counters),
  `InventoryManager` (`inventory_manager.gd`).
- `scenes/` — `main.tscn` is the entry scene (launch sequence → menu → interpreter).
- `config/*.cfg` — data paths (`DataDir`, `LzoHelper`, `BinkBridge`, `FFmpeg`),
  start state (default `R25` / `110A` = day 1, 10 AM), cinematics manifest.
- `native/` — optional C++ helper exes (CMake, needs `GENGINE_ROOT=D:/stuff/gengine-master`):
  `gk3_lzo_extract.exe` (reference only; LZO is decoded by `lzo.gd`) and `gk3_bink_to_ogv.exe`.
  Built binaries go in `native/bin/`.
- Paths: `game_paths.gd` (`GK3Paths`). Exported builds find `<exe dir>/Data` and
  `<exe dir>/ffmpeg.exe`; only editor builds read `config/gabriel_knight_3_paths.cfg`.
- `tests/` — headless test scripts (`extends SceneTree`).

## Conventions
- **Evidence first.** Game-logic behavior must be backed by either gengine source
  (`D:/stuff/gengine-master`) or the GK3.exe analysis. Cite the source (gengine class/method
  or `FUN_xxxxxxxx` address) in a comment or doc when porting behavior.
- GDScript: **tabs** for indentation, static typing (`var x := ...`, typed returns),
  `class_name` for reusable non-autoload classes.
- The project treats "type inferred from Variant" as an **error**: write `var x: Variant = ...`
  (or a concrete type) instead of `:=` when the right side is untyped.
- Don't name constants `TYPE_INT`/`TYPE_STRING`/... (they shadow Godot's `Variant.Type`
  globals and silently break `typeof()` checks) or members `script` (clashes with `Object.script`).
- Name lookups against GK3 data are **case-insensitive** (original engine behavior).
  Unknown flags/names must not crash: return a safe default (e.g. flag → `false`).
- Text files must be UTF-8 without NUL bytes or UTF-16 BOMs — encoding corruption has
  bitten this repo before (see the `scan-*`/`check-file-encodings` tasks in `.vscode/tasks.json`).
  In PowerShell, don't use `>` to capture output for files you commit; use
  `Out-File -Encoding utf8` (existing `tests/*.txt` captures are UTF-16).

## Testing
Each test prints `"<name> tests: N checks, M failures"` and exits with the failure count:

```text
D:/godot/Godot_v4.8-stable_win64_console.exe --headless --path d:/godot/projects/gabriel-knight-3 --script res://tests/test_ego_swap_real.gd
```

- After adding a new `class_name`, run `<godot> --headless --path . --import` once so the
  global class cache picks it up; otherwise scripts using it fail with "not declared".
- Use the 4.8 `_console.exe` build (it prints to stdout). `D:\godot` also holds 3.4.4,
  4.2.1, 4.5.1 and 4.7.2 builds — don't use those for this project.

- Unit tests use synthetic data. `test_*_real.gd` / `test_brn_survey.gd` need the real
  GOG data at `DataDir` and the LZO bridge (the real suites take ~15–30 s each).
- If you stop a background test run, check for leftover `Godot_v4.8*` processes: the
  child process survives and keeps writing to the old log.
- Add a test alongside every new core script and record the check count in the roadmap.
- Gameplay regressions: `tests/test_regression_real.gd` runs the `tests/regression/*.txt`
  scenarios through `GK3RegressionHarness` (real data, no rendering). Add a scenario when
  fixing game logic.

## Reverse-engineering toolchain
REA + Ghidra live under `D:\tools` (persistent batch runner `rea-mcp-session.mjs`, batches
in `D:\tools\work\batch-NNN.json` → `out-NNN.json`). Ghidra cold start is ~5 min, so batch
queries aggressively. Raw evidence files are listed in the analysis doc.

## Current focus
Phases 2 and 3 core are done: Sheep parse/VM/API, plus `sheep_compiler.gd` (runtime Sheep
source in NVC/SIF), `action_manager.gd` (NVC actions) and `scene_logic.gd` (SIF conditions,
action sets, SCENE:ENTER, Sheep-driven location/time changes), wired into `interpreter.gd`.
Also done: scene objects (`scene_objects.gd`), the VERBS.TXT action bar (`verb_manager.gd`,
`action_bar.gd`), approaches (`approach_planner.gd`) and the animation core
(`vertex_animation.gd` ACT, `gk3_animation.gd` ANM, `model_rig.gd`, `animated_model.gd`,
`animator.gd`, `character_config.gd`), topic bars / talkTo chaining, and the walker
boundary (`walker_boundary.gd`, pathfinding), GAS fidgets (`gas_script.gd`,
`gas_player.gd`, `fidget_controller.gd`), dialogue/lip sync/sounds
(`dialogue_manager.gd`), NPC walking, and the timeblock flow (`timeblock_screen.gd`).
All sysfuncs the shipped scripts use are registered (a few are stubs, as in gengine).
Save/load is done too (`save_manager.gd`, `save_load_screen.gd` with the original LOADSAVE art,
`confirm_popup.gd` = the MSGBOX.TXT yes/no box; F5/F6 quick save/load).
GK3 UI subsystems done: inventory + close-up/LSR book (`inventory_screen.gd`,
`inventory_inspect_screen.gd`; I key), binoculars (`binocs_overlay.gd`) with the
SetScene BSP override, fingerprint kit (`fingerprint_screen.gd`), GPS (`gps_overlay.gd`)
the driving map (`driving_screen.gd`; "MAP" is a UI location) and the Sidney shell
(`sidney_screen.gd`, `sidney_files.gd`, `sidney_email.gd`, `sidney_translate.gd`,
`sidney_make_id.gd`, `sidney_suspects.gd`, `sidney_search.gd`, `sidney_analyze.gd`,
`sidney_map.gd` (the LSR map chain), `sidney_anagram.gd`). Puzzle/game logic follows GK3.exe (REA), with
gengine as a guide only. Location changes check
whether the timeblock is complete (`timeblock_rules.gd`, decoded from GK3.exe
`FUN_00492266`; `interpreter._change_location`).
Text uses GK3's .FON bitmap fonts or a modern font, with a scalable text size
(`gk3_bitmap_font.gd`, `ui_fonts.gd`, `game_settings.gd` autoload `GameSettings`,
`options_panel.gd`, drawn with GK3 UI art; dropdowns are `gk3_dropdown.gd`). Open items are in the roadmap ("Still open from Phases 1-3").
Movie captions: `<movie>.YAK` started with the movie (`interpreter._play_movie`). Soundtracks: `soundtrack_player.gd` (.STK node player). Eyes:
`face_eyes.gd` (FACES.TXT eye subpixel grid, jitter, Glance, look-at eyes). Head turning: `head_turn.gd`
(TurnHead / Lookit head and body turn; <model>TurnHead* pose anims layered on the head mesh; GAS LOOKAT). Location/actor
names in the LocTime sysfuncs are validated against GK3.exe tables (`GK3ExeTables.load_name_tables`). Scene custom classes (SIF `custom=`) are all ported on `custom_scene.gd`: CS2 `laser_scene.gd`, CHU `angels_scene.gd`, TE1 `chess_scene.gd`, TE3 `circle_scene.gd`, TE5 `bridge_scene.gd`, TE6 `holy_scene.gd`. The right-click option bar is `option_bar.gd` (RC_LAYOUT.TXT; room cameras, cinematics toggle, sound/game options) with `help_screen.gd` (HELPSCREEN.TXT, F1) and `hint_rules.gd` (driving-map hints); audio buses and the cinematics/glide/captions settings live in `GameSettings`. Debug overlays are hidden; P toggles them. Ctrl+Shift+` opens GK3.exe's MiniConsole (`debug_console.gd`: a Sheep line or a location/time jump).
`tests/test_sheep_api_real.gd` reports sysfunc coverage against the shipped scripts.

Some game-logic tables are hard-coded in GK3.exe, not shipped as data. Read them at runtime
from the user's exe (`gk3_exe_tables.gd`); don't commit extracted game data. Exception: values
the exe only embeds as code immediates (fingerprint kit objects, starting inventory) are ported
from gengine's reconstruction, with a citation.
