# GK3 Game Logic Analysis (REA / Ghidra)

Reverse-engineering notes from analyzing the original `GK3.exe` (GOG build, PE32 x86,
3,231,795 bytes, built 1999-10-26) with REA 6.7.0 + Ghidra 12.1.4.

Purpose: guide the Godot port's game-logic layer (Sheep VM, score/flags, timeblocks,
dialogue, verbs) with evidence from the original binary, complementing the
clean-room gengine sources.

## Binary overview

- Image base: `0x400000`, entry `0x1c4b8b`
- Sections: `.text` (2.2 MB code), `.rdata` (549 KB), `.data` (223 KB), `.rsrc`,
  plus custom `t!sid`/`t!rast`/`r!sid`/`d!sid`/`d!rast`/`r!rast` sections and a `tdb`
  mapping (thread-local data block).
- Ghidra auto-analysis: 26,895 procedures, 10,834 strings.

## Analysis log

| Step | Tool | Query | Findings |
|------|------|-------|----------|
| 1 | open_binary | GK3.exe | Admitted: PE x86, sha256 e9605cc8...; Ghidra import OK |
| 2 | search_strings | Sheep | 70 hits: full Sheep API registration strings (`CallSheep(string,string)`, `SetTopSheep`, `NukeSheep`, ...), `SheepImports`/`SheepExports` section markers, `GK3Sheep` magic, `CSheepLEX`/`CSheepYACC` compiler tables, `.shp` copyright banner at 0x699c60 |
| 3 | search_strings | GetScore | 2 hits: `int GetScore()` sig @0x68af3c, name @0x68af4c (in .rdata) |
| 4 | search_strings | timeblock | 12 hits: `TimeBlock`, `mTimeblockChangeCheckBeforeMap/InMap`, `TimeBlockLayer`, `MidTimeBlockChange` @0x7237dc (.data), `clocktimeblock.wav` |
| 5 | search_strings | .shp | 0 hits — scripts referenced without extension |
| 6 | search_strings | .brn | 1 hit: `/data/common.brn` |
| 7 | search_procedures | main | 0 — binary is stripped (no symbols) |
| 8 | search_procedures | sheep | 0 — stripped |

## Game logic model (cross-checked against gengine)

### Score system
- Max score 965; score events keyed by label (e.g. `e_110a_r25_tape`).
- Label -> points table is hard-coded in the exe (385 events); see
  "Score event table" below.

### Timeblocks
- Day/hour AM-PM based progression ("110A" = day 1, 10 AM).

### Sheep scripting
- VM binds API functions by name (GetScore, SetFlag, ...).
- Binary evidence: the Sheep compiler (LEX/YACC tables `CSheepLEXTBL`/`CSheepYACCTBL`),
  VM (`OXSheepMachine`), engine (`XSheepEngine`) and `SheepImports`/`SheepExports`
  section strings are all present in GK3.exe — the compiler ships inside the game.
- API functions are registered with paired strings: full signature `int GetScore()`
  and bare name `GetScore`, confirming gengine's `RegFuncN` macro layout.
- Anchor for finding implementations: xref the bare-name string -> registration code
  stores a function pointer next to it -> that target is the C++ implementation.

## Recovered structures (from decompilation)

### SysFunc registration records (.data)

Records live in `.data` around `0x6f3600`-`0x6f4600`, stride 36 bytes:

| Offset | Field | Example (GetScore record @ 0x6f426c) |
|--------|-------|--------------------------------------|
| +0  | char* name      | 0x68af4c `"GetScore"` |
| +4  | char* signature | 0x68af3c `"int GetScore()"` |
| +8  | impl func ptr   | 0x50bd30 |
| +12 | flags (4 = ?)   | 4 |
| +16 | 0               | 0 |
| +20 | arg count?      | 1 |
| +24 | 0/2             | 0 |
| +28 | ordinal/index   | 13 |
| +32 | (next record)   | — |

- 74 implementation pointers extracted from a 4 KB dump (0x50b7b4-0x50bfxx dense block).
- Ghidra missed them in auto-analysis (only data references) — recovered via
  `REA_GHIDRA_SEED_FILE` function seeding (D:\tools\gk3-seeds.tsv).
- Implementations are thin wrappers that forward to the real logic, e.g.:
  - `GetScore` (0x50bd30) -> `FUN_004acc1f`: reads score through global chain
    `*(int*)(*(int*)(*(int*)(0x6ff838 + 0x444) + 0x54) + 4)` (gGameProgress singleton path).
  - `SetFlag` (0x50be6a) -> `FUN_004acd46`: name -> index via `FUN_004af8da`, then
    `FUN_00492b1f(index)` sets the bit; returns true if the flag name is unknown.
  - `CallSheep` (0x50b867) -> `FUN_004abf91(file, func, arg, wait?, 0)`.
- **Full table (2026-12-01):** 302 records between VA 0x6f1294 and 0x6f5754, found by
  scanning for (name ptr, signature ptr) pairs whose signature parses and names the
  same function. Observed fields: +8 impl ptr, +12 flags, +20 return type
  (0 void, 1 int), +24 arg count, +28.. arg types (1 int, 2 float, 3 string).
  - Signature strings omit the return type for void functions
    (`CallSheep(string sheepFileName, string functionName)` vs `int GetScore()`).
  - Quirks: `CallSceneFunction(String parameter)` (capital S),
    `SetBoundaryMap(..., float offsetX, floatOffsetY)` (missing space),
    `IsActiveInvItem(string itemName)` registered void although CHU_ALL.NVC
    [LOGIC] compares its result (gengine treats it as int; the port follows).
  - Flags +12 bit 0 is set exactly for functions gengine marks WAITABLE on the
    sample checked (CallSheep, Call, WalkTo, StartAnimation, StartVoiceOver,
    SetTimerSeconds set; SetFlag, CutToCameraAngle, GetScore, IsCurrentTime clear):
    59 of 302 are waitable by this reading. Hypothesis — confirm in Ghidra.
  - Every sysfunc imported by the shipped .shp files is in the table.
  - Read at runtime by `scripts/gk3_exe_tables.gd` for the Sheep compiler.

### Original Sheep compiler conventions (from shipped bytecode)

- Int arguments for float parameters are converted after all arguments are pushed
  and before the argument count, deepest first: `SetTimerSeconds(2)` ->
  `PushI 2; IToF 0; PushI 1; CallSysV`; `LookitPoint(s,f,f,f,s,f)` with int literals
  -> `IToF 4; IToF 3; IToF 2; IToF 0`. (464 IToF in shipped code, all of this form;
  gengine's builder emits none for arguments.)
- No shipped script does int/float arithmetic, so the original's conversion slot
  for binary operators is unknown (gengine's looks reversed).
- Functions end with an implicit ReturnV plus four SitnSpin.
- NVC/SIF Sheep fragments use `yield;` (DIN106P.NVC), a statement gengine's lexer lacks.

### Flag system (FlagSet)

- `FUN_00490df2(name,&out)` -> `FUN_00526c47(&"Unknown", 0xbb, name, 0)`: hash lookup
  seeded with `"Unknown"`, bucket capacity 187 (0xbb). Result index = found-1, else -1.
- So gengine's `FlagSet` name hashing matches a fixed-size hash map; unknown flag
  names resolve to index -1 and callers branch on it.

### Sheep call dispatch (SheepVM)

- Central dispatcher `FUN_005a0e92(instanceId, funcName, outRet, userArg, callKind)`:
  - instance resolved by `FUN_00420106(instanceId & 0xffff)`
  - function name -> index via `FUN_005a3d02(name, -1)`
  - callKind 0: spawn thread (`FUN_005a0d4f`) + execute (`FUN_005a1e56`) — async
  - callKind 1: execute + `FUN_005a1d5d` wait — blocking (`wait CallSheep(...)`)
  - callKind 2: attach to existing thread (`FUN_005a0bbd`) or start new; return checked
- Wrappers: `FUN_00509a88` = kind-1 path, `FUN_005099f7` = kind-2 path.
- Function-name `$` suffix convention handled in `FUN_004abf91` (truncates/normalizes
  names ending in `$`, matching gengine's Sheep function naming).

### .shp compiled-script format

- Magic: `"GK3Sheep"` @0x699d0c (section-table index 0); copyright banner @0x699c60.
- Section names (string table @0x699c34-0x699d0c): `line numbers`, `string`, `float`,
  `int`, `Bare`, `Code`, `Functions`, `Variables`, `StringConsts`, `SheepExports`,
  `SheepImports`, `SysImports`, `GK3Sheep`.
- Section-name pointer table @0x6f8798-0x6f87e0; accessor `FUN_005a5e55(i)` returns
  `(&PTR_s_GK3Sheep_006f8798)[i]`. Table order: 0=`GK3Sheep`, 1=`SysImports`,
  2=`SheepImports`, 3=`SheepExports`, 4=`StringConsts`, ...
- **Parser entry `FUN_005a4484`** (774 bytes; gengine's `SheepScript::ParseFromData`):
  - Reader state object at +0x138 (buffer ptr), +0x13c/+0x140 (pos/len), +0x144/+0x14c.
  - If `len < 0x21`: legacy path via `FUN_005a64bd`/`FUN_005a6695` (container-framed read).
  - Else checks magic string index 0 (`GK3Sheep`) via comparator `FUN_005a500d`.
  - Then iterates section records and tries 8 section parsers in order:
    `FUN_005a4b7a` (SysImports), `FUN_005a4bd7`, `FUN_005a4c34`, `FUN_005a4c91`,
    `FUN_005a4cee`, `FUN_005a4d4b`, `FUN_005a4da8`, `FUN_005a4e05` — one per section type.
  - Each parser (e.g. `FUN_005a4b7a`, 93 bytes): compares the section's name via
    `FUN_005a5e55(n)`, throws a C++ exception on a duplicate section, then delegates
    to the real reader (`FUN_005a32ec` for SysImports).
- Compiler/write side: `FUN_005a96e4` (431 bytes) and driver `FUN_005ab5c8`
  (3071 bytes; matches gengine's `SheepScript::Decompile`).
- 30 call sites of the accessor map the whole parse/compile subsystem
  (0x5a44d5 loader, 0x5a4b84-0x5a4e2e readers, 0x5a96fc-0x5abb0e writers).
- Name fields in SysImports/Variables/Functions are a u16 length that does **not**
  count the terminator, then the bytes, then a NUL (gengine `ReadString16` + `Skip(1)`);
  verified by parsing all 224 compiled scripts with consistent field alignment.
- `GK3.SHP` in core.brn is uncompiled Sheep source (Sierra's barn-layout build
  script), not bytecode; the game doesn't run it.

### Scene data conventions (verified in the port, 2026-12-01)

- BSP: after the header, `nameCount` x 32-byte object names (e.g. `r25bed01`,
  `gabeswindow_hittest`); each surface record starts with a u32 object index into
  that list. SIF `type=scene`/`HitTest` models refer to these names.
- Lightmaps are per scene asset, not per BSP: `R25_A.SCN` -> `R25_A.MUL`
  (_A/_E/_M/_N = times of day); the SIF picks the scene asset with conditional
  `[GENERAL={...}] scene=...` blocks.
- Headings: 0 faces +Z (LBY `FR_RC1` heading 0 walks into the lobby, `TO_RC1`
  heading 180 faces the RC1 door). Actor models face -Z in model space.
- Camera `angle={yaw, pitch}`: yaw 0 looks along +Z; positive pitch looks down
  (left-handed). R25 `START` (-46.97, 0.90) frames Gabriel at position START.
- Props' .MOD geometry is in world space; unpositioned actors' .MOD poses are
  too (LBY Emilio's model at the origin sits in his lobby chair).

### Score event table (static data, found 2026-12-01)

Found by byte search, not decompilation: the 385 score labels appear once each as
strings, and are referenced from a single pointer array.

- Labels: 385 `char*` at VA `0x6f0c14`–`0x6f1214` (.data), stride 4, ordered by
  timeblock (first `e_110a_r25_tape`).
- Points: 385 `int32` at VA `0x685f40` (.rdata), parallel to the labels. Checked by
  sliding the window ±6 dwords: only offset 0 matches all 385 entries of gengine's
  hand-written `Assets/Scores.txt` (the next best matches 245).
- Sum of points = 978 (> max score 965: some events are mutually exclusive).
- 273 of the labels have the `e_<timeblock>_...` shape; the rest are e.g.
  `e_talk_wilkes_grail`, `e_notebook_wilkes_license`.
- All 275 distinct literal labels passed to `ChangeScore` in the shipped scripts
  are in the table.
- The port reads it at runtime from the user's exe: `scripts/gk3_exe_tables.gd`.
- Not yet located: the code that reads the table (xref the two VAs in Ghidra to
  find the ChangeScore implementation behind the `ChangeScore` SysFunc record).
  gengine's other hand-made tables (`Locations.txt`, `Actors.txt`) are probably
  hard-coded the same way.

### Console command interpreter

- `FUN_00635b1e` (5339 bytes) = in-game dev console command dispatcher; command codes
  5000-5999 dispatch (5000 = "Analyze Screen" path...), references `MidTimeBlockChange`.
  Full pseudocode: D:\tools\work\fn-0x635b1e.txt (45 KB).

## Raw evidence files

- `D:\tools\gk3-inspect-utf8.json` — REA inspect Evidence (layout, counts)
- `D:\tools\gk3-analysis1.json` — batch 1: string/procedure searches
- `D:\tools\gk3-analysis2.json` — batch 2: xrefs from Sheep API strings to registration code
- `D:\tools\work\out-00N.json` — session batches 1-10 (bytes, xrefs, decompilations)
- `D:\tools\work\fn-0x*.txt` — per-function pseudocode extracts:
  - `fn-0x50bd30.txt` / `fn-0x50be6a.txt` / `fn-0x50b867.txt` — GetScore / SetFlag / CallSheep wrappers
  - `fn-0x4acc1f.txt` / `fn-0x4acd46.txt` / `fn-0x4af8da.txt` / `fn-0x490df2.txt` — real score/flag logic
  - `fn-0x4abf91.txt` / `fn-0x5a0e92.txt` / `fn-0x509a88.txt` / `fn-0x5099f7.txt` — Sheep call dispatch chain
  - `fn-0x5a4484.txt` / `fn-0x5a4b7a.txt` / `fn-0x5a5e55.txt` — .shp parser + section accessor
  - `fn-0x635b1e.txt` — dev console command dispatcher (45 KB)
- `D:\tools\work\sysfunc-funcptrs.txt` — 74 seeded SysFunc implementation addresses
- `D:\tools\gk3-seeds.tsv` — Ghidra seed file used for the seeded analysis pass

## Implications for the Godot port

1. **Sheep VM**: implement `CallSheep` semantics with three call kinds (async / wait /
   attach-or-start) and the `name$` function convention, mirroring `FUN_005a0e92`.
   Your `scripts/interpreter.gd` currently loads scenes directly; Sheep function calls
   will need a per-instance thread model with wait/notify links.
2. **Flags**: a fixed 187-bucket hash set with an `"Unknown"` sentinel; unknown names
   must not crash — return the sentinel index and let callers branch.
3. **.shp loading**: parse `GK3Sheep` magic, then iterate section records through the
   8 section parsers (SysImports -> ... -> Code). The section order in the file follows
   the pointer table, and duplicate sections are fatal in the original.
4. **Score**: score lives behind the GameProgress singleton; score events are
   label-keyed and deduplicated (gengine `mScoreEvents`/`mScoreEventFlags`), max 965.
5. **Console**: the dev console uses numeric command codes 5000-5999; not needed for
   gameplay parity but useful for a debug overlay in Godot.

## Toolchain

See repo memory note "rea-toolchain" for install paths and environment.
