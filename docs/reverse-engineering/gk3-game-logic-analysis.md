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
- Completion is hard-coded native logic, `FUN_00492266`. See "Timeblock completion"
  below.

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

**Layout (confirmed 2026-12-03 in `FUN_005a25ab`, the CallSys handler).** Records are
variable-length: 32 + 4 * argc bytes, rounded up to 8. The "36 bytes" in older notes
was a misreading. There are 455 records
from VA 0x6f1290 (pointer at 0x6f5770, read by `FUN_005a18cc`).

| Offset | Field |
|--------|-------|
| +0x00 | name length |
| +0x04 | char* name |
| +0x08 | char* signature ("" for stripped functions) |
| +0x0c | thunk (0 for stripped functions) |
| +0x10 | flags. Each set bit adds a leading thunk argument, in bit order: bit 2 (4) = preload-aware, gets "in a preload scan" as a bool (+0x58); bit 0 (1) = waitable, gets the 8-byte wait handle (null outside a wait block or during a scan); bit 1 (2) = gets the thread context (thread +0x18). |
| +0x14 | availability: 0 normal, 1 tool/dev group, 2 stripped (the VM pushes 0 and doesn't call; it checks no other value) |
| +0x18 | return type: 0 void, 1 int, 2 float, 3 string |
| +0x1c | argc |
| +0x20 | argc arg types; the record is padded to 8 bytes |

- Bit 0 (waitable) is set on 60 records, e.g. CallSheep, WalkTo, StartAnimation,
  SetTimerSeconds.
- Bit 1 (thread context) is set on Call/CallGlobal (7), SetTimerMs/Seconds (3),
  SetTopSheep/SetGlobalSheep and GetCurrentSheepName/Function (6).
- Bit 2 (preload-aware) is set on Preload/PreloadNVC/PreloadSheep, AddModel, Blink,
  Expression, PlaySoundTrack, StartYak, Set*GAS, CallIndexedSheep, ExecCommand, and others.
- During a preload scan (+0x58, call kind 2) only bit-2 functions are called. The
  others are skipped and give 0.
- A non-void call also gets a pointer for its return value. A void call pushes the
  dword 0x564f4944 ("VOID"); the compiler pops it.
- The thunk returns 1 (done: release the wait handle if no one took it) or 3
  (an error: `FUN_005a1dce`).
- Four signature strings name another function: GlanceX "Glance(...)", ShowModelGroup
  "ShowModel(...)", QuitGame "QuitApp()", SaveTextureX "SaveTexture(...)".
  `gk3_exe_tables.gd` reads the types from the record fields instead.
- Totals: 455 records.
  - 306 have code and a signature: 253 with +0x14 = 0, and 53 with +0x14 = 1. The
    second group covers save/load/quit, render and shade modes, case-logic tools,
    ExecCommand, SetEgoLocationCount, CutToCameraAngleX and similar.
  - 149 are stripped (+0x14 = 2): mostly Dump* and dev functions, plus
    GetTimeMultiplier/SetTimeMultiplier and the console functions.

- 74 implementation pointers extracted from a 4 KB dump (0x50b7b4-0x50bfxx dense block).
- Ghidra missed them in auto-analysis (only data references) — recovered via
  `REA_GHIDRA_SEED_FILE` function seeding (D:\tools\gk3-seeds.tsv).
- Implementations are thin wrappers that forward to the real logic, e.g.:
  - `GetScore` (0x50bd30) -> `FUN_004acc1f`: reads score through global chain
    `*(int*)(*(int*)(*(int*)(0x6ff838 + 0x444) + 0x54) + 4)` (gGameProgress singleton path).
  - `SetFlag` (0x50be6a) -> `FUN_004acd46`: name -> index via `FUN_004af8da`, then
    `FUN_00492b1f(index)` sets the bit; returns true if the flag name is unknown.
  - `CallSheep` (0x50b867) -> `FUN_004abf91(file, func, arg, wait?, 0)`.
- **Full table (2026-12-01; superseded by the layout above, 455 records):** 302 records between VA 0x6f1294 and 0x6f5754, found by
  scanning for (name ptr, signature ptr) pairs whose signature parses and names the
  same function. Observed fields: +8 impl ptr, +12 flags, +20 return type
  (0 void, 1 int), +24 arg count, +28.. arg types (1 int, 2 float, 3 string).
  - Signature strings omit the return type for void functions
    (`CallSheep(string sheepFileName, string functionName)` vs `int GetScore()`).
  - Quirks: `CallSceneFunction(String parameter)` (capital S),
    `SetBoundaryMap(..., float offsetX, floatOffsetY)` (missing space),
    `IsActiveInvItem(string itemName)` registered void although CHU_ALL.NVC
    [LOGIC] compares its result (gengine treats it as int; the port follows).
  - (Offsets in this paragraph are from the name pointer, i.e. the table above
    minus 4.) Flags bit 0 = waitable is confirmed in `FUN_005a25ab`. gengine
    disagrees on three: PlaySoundTrack (exe flags 4), FollowOnDrivingMap and
    SetPamphletPage (0).
  - Every sysfunc imported by the shipped .shp files is in the table.
  - Read at runtime by `scripts/gk3_exe_tables.gd` for the Sheep compiler.

### Sheep opcode map (`FUN_005a1f5b`, found 2026-12-03)

The interpreter loop switches on opcodes 0x00-0x33. Anything else returns 4, an error.
The numbering is the same as gengine's.

| Opcodes | Meaning |
|---------|---------|
| 00 | SitnSpin (no-op) |
| 01 | Yield (returns 1 = suspend) |
| 02 / 03-05 | CallSysV / CallSysI,F,S (`FUN_005a25ab`, result pushed). If the call ended the thread, returns 5 |
| 06 | Branch |
| 07 | BranchGoto (falls through during a preload scan, +0x58) |
| 08 | BranchIfZero |
| 09 / 0A | BeginWait (+0x5a = 1) / EndWait (+0x5a = 0; suspends if waits are pending, +0x59) |
| 0B | ReturnV (returns 2) |
| 0C | `FUN_005a1f50` "internal fatal error", returns 4 |
| 0D-0F / 10-12 / 13-15 | Store / Load / Push, each I,F,S |
| 16 | Pop |
| 17-1C | Add, Sub, Mul, each I,F |
| 1D / 1E | DivI / DivF (divisor 0 or exactly 0.0: `FUN_005a1f45` "divide by zero error", returns 4) |
| 1F / 20 | NegI / NegF |
| 21-2C | ==, !=, >, <, >=, <=, each I,F (float compares are exact) |
| 2D / 2E | IToF / FToI (operand = distance from the top; FToI truncates, `__ftol`) |
| 2F | Mod (C %, divisor 0 is an error) |
| 30 / 31 / 32 | And / Or / Not (logical, giving 0/1) |
| 33 | GetString (`FUN_005a31f0`) |

The caller `FUN_005a1d5d` maps the result to a thread state:
- 1 keeps the thread running.
- 2 finishes it (state 0, `FUN_005a27cb`).
- 3 sets state 2.
- 4 and other results set state 3, and `FUN_005a1dce` ends the thread.

So an execution error ends the thread instead of continuing (`sheep_vm.gd` follows
this). gengine's breakpoint opcode 0x34 isn't in the release VM, so it's an error too.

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
- callKind 2 is the preload scan (found 2026-12-03):
  - `FUN_005a0bbd` returns a running thread (state +0x5c 1 or 2) of the same instance
    and function. Otherwise a new thread gets +0x58 = 1 and runs, and success needs
    `FUN_005a1d5d` == 2.
  - In the interpreter loop (`FUN_005a1f5b`), +0x58 makes opcode 7 (BranchGoto) fall
    through, so a scan can't loop.
  - Callers of `FUN_005099f7`: PreloadEntireSheepFile `FUN_004a7f85` (every function
    of a script), CallSheep `FUN_004abf91`, and `FUN_00509c1e` (ExecCommand
    `FUN_004ac0d4`, and `0x406821`).
  - CallSheep and ExecCommand take kind 2 only when the first dword of the 8-byte
    wait handle (the leading thunk arguments of waitable sysfuncs, record type 5) is
    set; otherwise kind 1.
  - So kind 2 belongs to the preloading machinery. The port doesn't preload
    (PreloadSheep is a no-op), so it never needs kind 2.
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

### Timeblock completion (found 2026-12-02)

Ported in `scripts/timeblock_rules.gd`. Call path:

1. SetLocation (sysfunc impl `0x50c5f6`, not a Ghidra function; it's a thunk-like
   stub) calls `[[0x6ff838]+0x444]+0x40` → `FUN_004ae274`.
2. `FUN_004ae274` validates the name (`FUN_004afb34` → `FUN_0052362c`, a lookup in
   an 84-entry location table at `0x6f5f24`). It queues a 0x2c-byte request: ctor
   `FUN_004a43d5`, vtable `0x67ada4`, queued by `FUN_004a4238`.
3. The request's execute method, `FUN_004a455e`, calls
   `FUN_005206ad(location, timeblock, forced)`. Missing values default to the
   current ones.
4. `FUN_005206ad`: if the timeblock is unchanged and not forced, it loops
   `while FUN_00492266(&location, current, tb, 1): tb++`. If anything completed,
   it starts one change to the final timeblock (`FUN_004d4c34(old, new)`);
   otherwise it does a plain location change (`FUN_00520b49`).

`FUN_00492266` is a switch on the timeblock index (1 = 110A … 16 = 306P). It returns
true when complete, and with param_4 it stores tb+1 in `+0x1bf0`; timeblocks before
that never complete. Helpers:
- `FUN_00491d11` / `FUN_00491cdd` (noun, verb-or-topic) → `FUN_00491a2e`: the count
  as a byte, keyed per ego (`FUN_00491939`: ego id 0x1fb/0x1fc). The increment is
  `FUN_00491d21`.
- `FUN_00492ae4(i)`: flag bit i.
- `FUN_004929ba(i)`: inventory slot state at `+0x19b0+4i`: 2 = Gabriel has it,
  3 = Grace, 4 = both.
- Game variables are fields of the progress object.

The indices decode through the exe's own name tables:
- locations `0x6f5f24`
- nouns `0x6ef250` (0 = NONE)
- verbs and topics `0x6f61d4` (shared)
- inventory `0x6f61dc` (= verbs + 2)
- flags `0x6ee8f4`
- game variables follow the flags in name order; FiveMinTimer202p is at `+0x18f4`.
  LSRState `+0x1900` and HandshakeSteps `+0x1910` are inferred from that order.

Decoded conditions differ from gengine's `Timeblocks.shp` in:
- 112P: no BUCHELLI / MOSELY T_CASE
- 102P: FOLLOW counts ≥ 2 instead of actor locations, no moped keys, WALLET ≥ 1,
  LARRY ≥ 1
- 104P: WALLET ≥ 1, LARRY ≥ 1
- 106P: plus HandshakeSteps == 6
- 207A: only BUTHANE T_LE_SERPENT_ROUGE == 1 and MOSELY T_TREASURE == 1, no
  previous-location check
- 210A: plus PARCHMENTS/MAP_IN_CLOSET PICKUP ≥ 2, GUN_CASE OPEN, MAGAZINE READ
- 202P: plus ESTELLE FOLLOW
- 205P: LSRState ≥ 6 instead of the Gemini/Cancer flags
- 310A: T_HOLY_GRAIL instead of T_FREEMASONS

Open: 306P reads `+0x87c >= 1`, not decoded yet (gengine: ego visited R27).

Driving map (DrivingLayer):
- `FUN_0047eb61` (show) enables LER when WILKES FOLLOW > 1, and CSD/LHM when
  BUTHANE FOLLOW > 1.
- `FUN_00480a1c` (blip update) plays the chase-end dialogue and calls
  `FUN_004acbd8("Buthane"/"Wilkes", "Follow")`, i.e. IncNounVerbCount, so a
  finished chase brings FOLLOW to 2.
- Its persisted fields include `mTimeblockChangeCheckBeforeMap/InMap`
  (`FUN_0047d573`).

### Sidney E-Mail (found 2026-12-02)

Ported in `scripts/sidney_email.gd`. The Sidney code is in the `t!sid` section
(0x61b000+); its string literals are in .data around 0x722d00-0x724700.

- **Sidney opening, `FUN_00649ad1`.** Mail received flags are kept per mail
  (+0x4a; read = +0x49).
  - EMail4: timeblock index ≥ 14 (312P).
  - EMail5: index > 15 (306P) and `FUN_0064a3d6(26)`, i.e. bit 26 of game
    variable +0x190c = **SidAnalyzed**. That's a bitfield of analyzed files,
    numbered from 1; 26 = the Serres hermetic symbols.
  - EMail6: flag 0x69 = Egg.
  - Any unread received mail plays sound "NewEMail" and blinks the label every
    500 ms.
  - With flag 0xa2 = **GotPMoselyPrint** set, from timeblock index > 9 (205P), if
    file 8 (Mosely's print) is missing, `FUN_0064a08d(8)` adds it and the
    input-complete popup types ScanItem8.
- **List, `FUN_0062c34c`.** 250x150 window, x centered, y = center + 15. Fonts:
  sid_text_14 for read mail, sid_text_14_grn for unread.
- **View, `FUN_0062c546`** (mail index 0x26 + n − 1; "EMail%d"):
  - marks the mail read;
  - NEXT is enabled if a later mail is received; PREVIOUS is disabled only on
    EMail1;
  - EMail4: sets flag 0x92 OpenedTempleDiagram and score 0x137
    e_sidney_email_open_temple_diagram;
  - EMail5, if flag 0x93 OpenedHermeticDiagram isn't set: sets it, score 0x16c
    e_sidney_email_open_symbols_from_serres, and a 3000 ms timer → command 9.
- **Commands, `FUN_0062c72c`:** 1 list, 2/3 next/prev (skipping mail not
  received), 4 reply, 5 compose, 6 print, 7 close the view, 8 main menu,
  9 = StartDialogue 02dg4583L2 (2 lines), 1000+ open mail.
  - Ego 0x211 (Grace): REPLY gives 02O1V0OPF1 / 02O240OPF1 / 02O570OPF1 for
    EMail1-3, 02OXR0OPF1 for EMail4-5, nothing for EMail6. COMPOSE 02OXI2ZZ51,
    PRINT 02OXJ2ZZ51.
  - Otherwise (Gabriel): 02OXL2ZQR1, 02OXI2ZQR1, 02OXJ2ZQR1.
- **Laid-out bodies:**
  - `FUN_0062eba1` (EMail4): 300x408 area, title centered at y 15, boxes 100x90 /
    100x180 / 100x90 at x 100 (y 48, +89, +179), lines wrapped at 98 px.
  - `FUN_0062fa0b` (EMail5): header at (10, 10), +14 x / +2 lines; the four
    sid_symb images at +14 x, spaced h−10, h−10, h−20; meanings centered
    beside them; "aka" lines +21 x, 4 px apart.
- Differences from gengine: the EMail5 condition (its TODO), the 3 s delay
  (gengine 2 s), the REPLY line for EMail4-5, the Gabriel variants, the OPEN menu,
  the Mosely print step, the list size, and the computed layouts.

### Sidney Translate (found 2026-12-02)

Ported in `scripts/sidney_translate.gd`. Strings are around 0x7250f0-0x725270; the
text-prefix table at 0x72a14c is SUMScript, AbbeTape, BuchTape, ArcadiaText,
ArcSUMText. Files use the 1-based numbering: 27 SUM note, 28 Abbe tape,
29 Buchelli tape, 30 Arcadia text.

- **Init, `FUN_0065741e`.** FROM buttons English/Latin/French/Italian are
  commands 2-5, at (32, 271 + 16i). TO buttons are 6-9, at x 147. TRANSLATE NOW
  is 10, at (306, 291). All are 70 px wide. S_FROM_TO is at (105, 271). Defaults:
  FROM 2 (English), TO 7 (Latin).
- **Open from the file list, `FUN_0065672f`.** Files outside 27-30 get
  NotTranslatable. File 30 with ego GABRIEL (noun 0x1fb) gets 02O4Z2ZZ81 and the
  file isn't opened. Otherwise `FUN_00657d5a`: performed = false;
  "** Open File: %s **", a blank line, the source lines. File 30 sets flag 0x77
  ArcadiaTranslated, and uses ArcSUMText once flag 0x76 ArcadiaComplete is set.
  The languages are **not** reset.
- **TRANSLATE NOW, `FUN_00657ebc`:**
  - wrong FROM (27/30 need Latin 3, 28 French 4, 29 Italian 5) → WrongFrom;
  - TO ≠ English (6) → dialogue 02oc02zq91 (GRACE 0x211) or 02OC02ZFH1;
  - file 30 without ArcadiaComplete → reopen, then translate;
  - already performed → NoFurther;
  - otherwise translate.
- **Translate, `FUN_00658005`.** Appends a blank line, "Translating from
  French/Italian/Latin", a blank line, and the `<prefix>T` lines.
  - File 30 without ArcadiaComplete → the add-text popup, `FUN_006569f9`
    (Subject / Question).
  - File 28 without flag 0x94, or file 29 without flag 0x95 → a 2000 ms timer,
    then command 13.
  - Scores: 27 → 0x14c e_sidney_translate_sum, 28 → 0x96
    e_sidney_translate_tape_abbe, 29 → 0xc2 e_sidney_translate_tape_buchelli.
  - Sets performed.
- **Command 13** (decoded by hand at 0x656c5d; Ghidra has no function there). If
  the ego isn't GRACE: file 28 → set 0x94 TranslatedAbbeTape, dialogue
  02od95epf2; file 29 → set 0x95 TranslatedBuchTape, dialogue 02o945epf2.
- **Typed text, `FUN_00656a79`.** Compared with the localized SUMScript1 ("Sum").
  A mismatch shows BadInput1/2 with YES/NO.
- **Correct text, `FUN_00657c7a`.** Appends a blank line and the ArcSUMText
  lines; sets 0x76 ArcadiaComplete; translates (`FUN_00658005`); appends a blank
  line and Updating; dialogue 02OFS2ZPF5; score 0x14d e_sidney_translate_arcadia.
- Differences from gengine:
  - the Arcadia score comes on completion, not on the first translation;
  - ArcadiaTranslated is set on opening;
  - the tape flags are set only through the Gabriel remark, and the Buchelli
    remark exists;
  - Gabriel can't open the Arcadia text;
  - the languages aren't reset on opening;
  - the password is localized.

### Sidney Make ID (found 2026-12-02)

Ported in `scripts/sidney_make_id.gd`.

- **Jobs.** Table at 0x72953c: doc coroner blood nytimes freelance emonthly
  sportsi elec plumb ency shoes auto diaper nopd security. Jobs are 1-based, and
  the menu text keys are in a parallel table at 0x729578.
- **Dispatcher** (hand-decoded, 0x632c2b; no Ghidra function): commands 1-15 pick
  a job (`FUN_0063355d`), 16 PRINT (`FUN_006338d9`), 17/18 Gabriel/Grace (set
  +0xc8 = 1/2, then refresh). `FUN_0063355d` sets the header to
  "Menu<c>Name ; Menu<c>Item<j>" and the image to `gab_`/`gra_` + job.
- **Layout, `FUN_00633144`:**
  - window 426x300, centered, +15;
  - header 426x18;
  - SELECT head 76x18 at (22, 29), body 76x175 at (22, 46);
  - mugshots at (26, 52) and (26, 137) (button tables 0x7295b8 / 0x7295e8);
  - preview box 259x168 at (140, 52), image at (142, 54);
  - S_ID_BRACKET at (96, 128);
  - PRINT at (263, 246).
- **PRINT:**
  - ego GRACE → 02O8G5FZ51;
  - Grace's picture with ego GABRIEL → 02O8G5F961;
  - timeblock index ≠ 9 (202P) → 02o8g5fvu1;
  - jobs 3/12/13 → FAKE_ID_BLOODBANK/CAR/DIAPERS with 02O8G5Fq21;
  - jobs 4/5 → FAKE_ID_NYT_REP/REPORTER with 02O8G5F772;
  - jobs 6-7 → 02o8g5fnv1;
  - anything else → 02o8g5f1k1.
  - A printed ID plays SidPrintID, adds the item and scores 0xc4
    e_sidney_makeid_print (every printable ID; gengine scored only the reporter
    IDs, and also on reprints). An ID already owned → 0xf724xbl1.

### Sidney Suspects (found 2026-12-02)

Ported in `scripts/sidney_suspects.gd`. Files are 1-based; suspects are 0-9.

- **Commands, `FUN_00653165`:** 1 open file, 2-11 suspect 0-9, 12/15 link
  (`FUN_0065270f`: NoSuspect without a suspect), 13 unlink, 14 match analysis,
  16 close, 17-20 the match steps, 1000+ file chosen.
  - Opening a suspect before timeblock index 10 plays the ego's first-visit line
    once: GABRIEL flag 0x84 GabeSawSuspects with 02oc52zpf2, GRACE flag 0x85
    GraceSawSuspects with 02OC52ZPF1.
- **Link, `FUN_00654192`.** A global per-file "linked" flag (only one suspect per
  file). Exceptions: file 35 (the LH license, `FUN_0065491a`) and files 21/22
  (parchments, `FUN_00654972`) may be shared by Lady Howard (4) and Estelle (5).
  - A print (1-11) when the suspect has one → ExistingFP.
  - A license (33-37) when the suspect has vehicle info → ExistingInfo for
    suspects 0/7/8, otherwise ExistingID.
  - Six links → MaxLinks.
  - Slots are 70x57 at (70i, 251).
  - Icons come from table 0x729eec + "3".
  - A print shows its image (table 0x729f84: files 1-11 including the mislabeled
    10/11, blood prints 12-14, LSR 19).
  - A license shows VehicleID<n> (`FUN_00654cc8`: 33→2, 34→3, 35→5, 36→10,
    37→7). On the right suspect it sets flags (`FUN_00654cf8`): 0x8b-0x91
    IDed…Vehicle, with 35 setting both 0x8e and 0x8f.
  - GABRIEL before timeblock index 12, files 20/21/22 → flags 0x97-0x99
    GabeLinkedMap/Parchment1/Parchment2 and 02tx54dpf1, once each.
- **Correct links, `FUN_006549d1`:**
  - prints 1→3, 2→1, 3→0, 4→5, 5→4, 6→8, 7→6, 8→9, 9→7;
  - 12→1 with 0x89 MatchedBuchelli, 13→0 with 0x88 MatchedButhane, 14→9 with
    0x87 MatchedMosely, 18→5 with 0x8a MatchedEstelle;
  - licenses 33→1, 34→2, 35→4/5, 36→9, 37→6.
  - A correct link scores (`FUN_00654b53`): fingerprint, license and manuscript
    events; 19 → lsr_unknown. Correct links can't be unlinked (`FUN_00654734`:
    GABRIEL 2fl8s27as1, otherwise 02o9h7z411; NoLinks without a selection).
- **Match, `FUN_0065279f`.** GABRIEL → 02o7a2zqr1 (file 19: 02ox660qr1). The match
  is the suspect holding the owner's print (`FUN_006528f2`):
  - 12 → file 2, falling back to 10;
  - 13 → 3;
  - 14 → 8;
  - 19 → 4.
  - The Matched flag is set at the start when the match is the owner.
  - WORKING3, then each suspect with a print is shown for 1500 ms.
  - The result (`FUN_00652b54`) scores by suspect: 0 → 0x153 + 027x65q3L1,
    1 → 0x155 + 027x65q3L2, 5 → 0x16b + 02ox660sj1, 9 → 0x154 + 027x65q3L3.
    The red print comes from table 0x729fac.
  - No match on 19 → flag 0x86 PlayedEstelleFPDialog + 02oX660SL1, once.
  - Compare images come from `FUN_006557f6`.
- **List, `FUN_00652437`.** Montreaux from timeblock index > 8 (202P). Mosely
  from > 9 (205P) with flag 0xa2 GotPMoselyPrint: his page opens and file 8 is
  linked through the normal link.
- Windows: suspect window 432x325 at (181, 92); the Suspects file list is 153x305
  at (13, 92).
- Differences from gengine:
  - links are free and score only when correct (gengine restricted them);
  - the one-print / one-license rules and the three extra messages;
  - shared parchments;
  - the license shows its own plate;
  - the match goes to whoever holds the owner's print (mislinks give wrong
    matches);
  - Matched flags are set at the start;
  - 1.5 s steps (gengine 2 s);
  - separate first-visit flags per ego;
  - the Gabriel remarks.
- Not ported: the scan videos (EstLSRScan etc.); the compare image shows instead.

### Sidney Search (found 2026-12-03)

Ported in `scripts/sidney_search.gd`. Strings are at 0x724940-0x724bc8; the
persisted field names include History, mHistorySet, mScores, mDialog, and the
dialogue record fields subject/mes/lsrstate/lsrstatemax/fnots/flags/onetime.

- **Scoring pages, `FUN_0064f1f5`:** vampire holygrail quaternity stmichael
  pythagoras asmodeus chessboard duality solomon stvincent templeentry
  templefloorplan soul hexagram seal. Each scores once; the score events follow
  score-table order 0x59/0x5a/0xf2-0xf4/0xf8-0xfa/0x113/0x118-0x11a/0x11c-0x11e.
- **Search, `FUN_0064e1f6`:** a term lookup; NotFound popup.
- **Page view, `FUN_0064f7f1`:**
  - score (once);
  - history (more than 10 → drop the oldest);
  - the page name minus its extension is looked up as a flag (`FUN_00490df2`:
    `FUN_00526c47` over the 187-entry name table at 0x6ee8f0, index − 1) and set
    if found;
  - then the SIDNEYDIALOG trigger for the page:
    - skipped when onetime and its flag is set;
    - lsr = game var +0x1900 (LSRState), or −1 unless the ego has the item
      "LSR" (`FUN_004ad43e`, string at 0x6755e4);
    - needs lsrstate == −1 or lsrstate ≤ lsr ≤ lsrstatemax;
    - each flag is checked with its polarity byte;
    - all `mes` lines play in order (`FUN_00649efd`);
    - then the trigger flag is set (`FUN_0064fc37`).
  - Special case for trigger flag 0x34 templefloorplan_dlg: if flag 0x72
    LockedHexagram is set and count(GRACE 0x211, COORDINATE_FIXING_DEVICE 0x29)
    > 0, the last line gets a 9999 callback to subscreen 0 (`FUN_0064994c(0)`).
- No link-misspelling redirects were found in the exe (gengine's own fix);
  missing pages are ignored here.

### Sidney Analyze: files, images, text (found 2026-12-03)

Ported in `scripts/sidney_analyze.gd`. Strings are around 0x7223d0-0x722900. The
map and the anagram parser have their own sections below.

- **Analyze button, `FUN_0061edd2`.** Sets bit <file number> of game var +0x190c
  (SidAnalyzed); the previous bit decides "first time". Then by file:
  - 1-11 AnalyzeKPrint, 12-19 AnalyzeUPrint, 33-37 AnalyzeLicense;
  - 20 the map (`FUN_006384c0` / `FUN_00637091`);
  - 21/22/23 Parchment1_Base / Parchment2_Base / Poussin with
    AnalyzeParch1/2 / AnalyzePous;
  - 24 AnalyzeTemp;
  - 25 Teniers with AnalyzePous; first time 02o3h2zq32 + flag 0x7d
    AnalyzedBasePainting3;
  - 26 AnalyzeHermNote + score 0xea;
  - 27 AnalyzeSUM, 28/29 AnalyzeTape;
  - 30 ArcadiaAnalysis + a 300x70 text window (ArcadiaText / ArcadiaText2 by
    flag 0x76).
  - Per file, menu items are enabled/disabled with `FUN_0064162e` /
    `FUN_006411a0` / `FUN_006411d4`.
- **View geometry, `FUN_00621900` + finish `FUN_0062201b`.** Final images
  GeomParch1Final / GeomParch2Final / GeomPoussinFinal / GeomTenniersFinal;
  scores 0xef / 0xee / 0x116; flags 0x79-0x7c AnalyzedGeom*.
  - Shapes come from `FUN_0061f79d`: parch1 → file 48 (ShapeTriangle), parch2 →
    45 (ShapeCircle) and the square, poussin → flag 0x80 + 47 (ShapeHexagram).
  - Each new shape shows the input-complete popup with its name (`FUN_0064b0dc`).
    The exe numbers shapes 45-48; the port keeps ids 37-40.
- **Extract anomalies / analyze text, `FUN_0061febd`.** The French choice gives
  the message. The first time it also sets 0x7f PlayedParch1FrenchMsg, score
  0xec and 02ocr2zmx3 (parch1), or 0x7e GotThemApples, score 0xed, 02ocr2z4l3
  and BLUE_APPLES_RIDDLE (parch2). English → ParchEnglish, Latin → ParchLatin.
- **Rotate, `FUN_0062282a`:** score 0xf0, 02oev2z4L1, RotateParch2 with Zion_Rot.
- **Zoom, `FUN_006225ab`:** SaveArcadia with Poussin_Zoom (score 0x114), or
  GetVerse with Teniers_Zoom (0x115). Verse: `FUN_0061fae9` (02ocb2zq35).
- **Anagram gate, `FUN_0061f640`:** timeblock index (game+0x60 → +0x14) < 14
  (before 312P) → 02o3h2z951; otherwise the parser opens.
- **LSR state, `FUN_0064a616(flag)`:** sets the flag, then sets LSRState (game var
  +0x1900) to the number of leading set flags in the table at 0x7243e4 =
  0x5c..0x68: Aquarius, Pisces, Aries, Taurus, Gemini, Cancer, Leo, Virgo, Libra,
  Scorpio, Ophiuchus, Sagittarius, Capricorn.

### MiniConsole (found 2026-12-03)

Ported in `scripts/debug_console.gd`.

- **Only the MiniConsole is in retail.** None of GAME.CFG's [Console] keys
  ("Scrollback Lines", "Console Initial Lines", ...) or "Console Key" are in the exe.
  The full scrollback console (gengine `ConsoleUI`) was a dev-build feature.
- **Console sysfuncs have no code.** OpenConsole, CloseConsole, ToggleConsole,
  ClearConsole, InsertConsole, HelpConsole, BindDebugKey and PrintString/Int/Float are
  in the sysfunc table with an empty signature and a null thunk (e.g. the OpenConsole
  record at 0x6f33d4). The Get/Set/Clear/ToggleDebugFlag sysfuncs do have code.
- **Toggle, `FUN_004269db`.** This is a layer key handler that Ghidra didn't mark as a
  function; the console object is its +0x4c, `mMiniConsole`.
  - The key must equal the key table entry +0xf4 (UIKeyType_Console, index 11;
    REGISTRY SPEC.TXT "Console Key" '`').
  - The modifiers (`FUN_004999bf`: 0x08 Shift, 0x10 Ctrl, 0x20 Alt) must satisfy
    `& 0x38 == 0x18`, i.e. Ctrl+Shift without Alt.
  - The first press creates the console (0xdc bytes, `FUN_00463661`); later presses
    show or hide it.
- **Layout.** All keys are read from GAME.CFG [MiniConsole], with the exe defaults in
  brackets:
  - `FUN_0046383b`: "Console X Offset" (5) is a percent of the screen width, "Console Y
    Offset" (5) a percent of the screen height, and "Console Width" (45) a percent of
    the width. "Console Background" (minisnaky) is tiled unless "Console Transparent"
    (no).
  - Display line, `FUN_00462683`: "Display Font", "Display Border" (5), one text line.
  - Command line, `FUN_00462c32`: "Command Font", "Command Caret Color" (0xffc8c8 BGR,
    i.e. 200/200/255), "Command Border" (5), "Command Max History" (20). The history
    index starts at -1.
- **Keys, `FUN_00462f4e`.**
  - Any modifier: the key goes to the edit box (`FUN_004871f9`).
  - Enter runs the line (`FUN_00463044`) and Esc hides the console (vtable +0xd0).
    PgUp/PgDn go to the edit box.
  - Up/Down call `FUN_00462dc6(index ± 1)`, which clamps to the history and shows that
    entry. The index resets to -1 when the console becomes visible.
- **Execute, `FUN_00463044`.** An empty line does nothing. Otherwise:
  1. `FUN_004ae3c5` tries the line as a location/time jump (below).
  2. If it isn't one, the line runs through `FUN_00509bba("Console", text)`. That
     compiles it as `` `Console`:N `` (`FUN_00509b23`, a global counter) and runs it as a
     kind-1 call (`FUN_00509a88`). A failed compile only releases waiters.
  3. History, newest first: when not browsing (index -1), the line is added unless it
     equals the newest entry (`FUN_004367ad`), then the oldest entries past the max
     are dropped. When browsing an older entry (index > 0), that entry moves to the
     front; the edited text isn't stored. Browsing the newest entry (0) changes nothing.
  4. The console hides.
- **Jump, `FUN_004ae3c5`.**
  - After leading spaces, a letter first parses a location then a timeblock; a digit
    first parses a timeblock then a location.
  - `FUN_004afb60` (location) copies 3 chars and looks them up in the location table
    at 0x6f5f24 (`FUN_0052362c`). `FUN_004afbcf` (timeblock) copies 4 chars and looks
    them up in the timeblock table at 0x6f5e94 (0x12 entries, entry 0 ""; `FUN_0052358e`).
  - Each parser skips spaces, and at the end of the text returns id 0 without failing.
    A failed lookup ends the parse, and the line goes to Sheep instead.
  - Text after the second code is ignored.
  - The jump queues a 0x2c action (`FUN_004a43d5`): location and time (`FUN_004af814`),
    location only (`FUN_004af7c5`) or time only (`FUN_004af865`). The port runs
    SetLocationTime / SetLocation / SetTime instead.
- Not recovered: what the display line shows. The port shows the last command's result.

### Hover cursors (found 2026-12-03)

Ported in `scripts/cursor_hover.gd`.
- **Cursor table** at 0x6ee5ec: c_playaction x3, c_point, c_zoom, c_zoom_2, c_wait.
  `FUN_00476200(name)` finds or loads a cursor; an empty name gives the default
  (c_point). `FUN_00466aed(name)` / `FUN_00466ac6` set it.
- **`FUN_00500b06`** (scene layer, per frame) raycasts at the mouse (vtable +0xc4):
  - No hit: the default cursor.
  - A hit goes to the custom class hover first (vtable +0x114), then to
    `FUN_00500e7d`. If neither handles it, the default cursor.
  - Every path except "handled by `FUN_00500e7d`" clears +0x88 (last noun) and
    +0x8c (toggle).
- **Scene click** (`FUN_00500642`, the only caller of `FUN_00500bf8`):
  - A child layer at +0x48 gets it first (vtable +0x70).
  - Then the same raycast as hover (+0x50 → vtable +0xc4) returns the hit name
    and a second name.
  - Then the custom class click hook (vtable +0x110). If that doesn't handle it,
    `FUN_00500bf8` (noun lookup `FUN_004d90bd`, verb / verb bar).
- **Scene raycast `FUN_0052a0e2`**:
  - BSP: `FUN_00548320` → `FUN_00564380`, from the screen point through
    `FUN_005431a0`, then `FUN_00564440`, the same BSP ray as `FUN_00548350`.
  - Models: `FUN_0052ba02/26/4a` walk the three object lists (+0xc0, +0xf0, +0x120)
    with `FUN_0052bbfb`. That adds every object whose model is set (+0x50) and
    whose +0x54 byte is set, if its screen rect (`FUN_004d6dc0`) contains the
    mouse. The ego isn't excluded.
  - `FUN_00547bc0` then ray-tests those models (model vtable +0x38).
  - The nearer of the BSP and model hits wins (`FUN_004b5bb8` distances).
  - Port: front-face BSP hits only (gengine `BSP::RaycastPolygon`),
    `interpreter._click_solid_hit` / `GK3SceneObjects.faces_ray`.
- **`FUN_00500e7d`**:
  - The name must map to a noun (`FUN_004d90bd`).
  - The object's verb (`FUN_004da433`: +0x18; INSPECT 0x6c becomes INSPECT_UNDO 0x6d
    when the object's name matches the camera's inspected object, game+0x444 → +0x28 →
    +0x1cc) shows that verb's cursor (`FUN_00527855`).
  - Otherwise, if the object is interactive (`FUN_004da33a`) and its noun id differs
    from +0x88, the cursor is c_zoom when +0x8c is 0 and c_zoom_2 when it's 1, and
    +0x8c flips. The same noun changes nothing.
- **Custom hovers:**
  - TE5 `FUN_00446260`: "TE5SQ*" and not busy (+0x11c) → c_zoom, handled. Any other
    object except te5_hittest_floor → c_point, not handled.
  - TE3 `FUN_0045850e` switches on the state (+0xdc):
    - State 0, `FUN_0045989d`: te3_r + 2 chars → c_zoom.
    - State 1, `FUN_004598f4`: te3_pend* while +0x17c == +0x188 or +0x188 + 1 → c_grab;
      te3_rNN where NN − 1 == +0x188 ± 1 (mod 24) → c_zoom.
    - State 2, `FUN_004599d8`: te3_hpaltar with +0x188 == −3, and +0x1ac·57.3 + +0x1b0
      inside ±(startSafe +0x1f8, endSafe +0x1fc) on the down swing → c_grab.
    - State 3: nothing.
- **Driving map** `FUN_0047dedc` (per frame):
  - The child handler `FUN_004dd1dc` goes first. Nothing more happens while busy (+0x1c0).
  - Of the 16 buttons at +0x270, only the visible ones (btn[2]) count, hit-tested via
    vtable +0x94. A button that isn't hovered and isn't flashing (btn+0x10) gets its
    highlight off (`FUN_00481cd0(0)`).
  - No button hovered: c_point. A hovered button: c_zoom. If it differs from +0x1cc,
    it also gets its highlight on and `FUN_005ae090(1, "MapSwoosh", 100.0, 0, 10, 0)`
    plays. Then +0x1cc = the hovered index (−1 for none).
- **c_wait.** Static initializers at 0x475fd6 / 0x475fe6 copy table entries 3 and 6
  into the globals 0x6feee8 (c_point) and 0x6feee4 (c_wait).
  - Cursor manager constructor `FUN_00474d0c`:
    - Reads `[Cursor]` "Auto Wait Delay" (750), "Fade Cursor Delay" (30000),
      "Show Cursor Time" (250), "Hide Cursor Time" (1000) and "Max Cursor Size"
      (40x40).
    - The wait cursor goes into slot +0x9c and the default one into +0x7c
      (`FUN_00475685`).
  - Wait guard: constructor `FUN_00476d9f` → `FUN_00475738` (++count +0x100; on 1,
    show +0x9c); destructor `FUN_00476dea` → `FUN_0047579c` (--count; on 0, show +0x7c).
    Setting the normal cursor during a wait only stores it.
  - The guard has 15 callers. Among them are the scene change `FUN_00520b49` /
    `FUN_00520e75` / `FUN_005210b2`, the save restore `FUN_0049a145` and the layer
    stack unwinds `FUN_004c474c` / `FUN_004c47de`.
  - Timer callback 0x47592c (owner interface +0x4c):
    - Timer 0 is the auto wait. It begins a wait once (flag +0xc0) when the per-frame
      cursor update `FUN_004759d8`, which re-arms it, hasn't run for "Auto Wait Delay"
      ms.
    - Timer 1 is the cursor fade: `FUN_0046a5ba(0)` on +0x150, unless a mouse button is
      down.
  - `FUN_00499894(?, show)` renders a frame twice with the c_wait bitmap centred on
    screen:
    - shown after the restore loads the temp save, and when quitting (`FUN_0042692c`);
    - not on location changes (`FUN_00520b49` passes 0).

### Sidney Analyze map (found 2026-12-03)

Ported in `scripts/sidney_map.gd`. `FUN_00635b1e` (earlier misread as a dev
console) is the Analyze screen's command / message handler.

- **Coordinates.** Big map 1368x1368 (y down), little map exactly 1/4.
  gengine uses y up: y = 1368 − y_gengine. Views: SidneyBigMap 271x324 at window +
  (9, 84), SidneyLittleMap at + (289, 84) (`FUN_006384c0`).
- **Primitives** (types 0 grid, 1 rectangle, 2 circle, 3 hexagram, 4 line,
  5 serpent, 6 site text, 7 point), each with a locked flag (+0x18).
  `FUN_00639000(type, locked, pos)` finds the first of a type and lock state with
  integer distance < 30; `FUN_0063908c` ignores the lock state. Circle radius and
  square size are in big-map pixels; a hexagram's radius is in little-map pixels.
- **Mode:** 0 none, 2 shape used, 4 entering points; START ANALYSIS turns 4 into 3.
- **START ANALYSIS, `FUN_00637091`:** mode 0 → MapNoPrimitiveNote. Otherwise, in
  order (points are unlocked ones unless noted):
  1. Points near RLC (267, 415) and CDB (652, 307): MapLine1Note; both lock at the
     exact spots; line (1336, 120)–(267, 415); 02O3H2Z7F3 unless
     PlacedSunriseLine; Aquarius; PlacedSunriseLine; score 0xeb.
  2. RLC (either lock state) and points near (403, 273), (300, 982),
     (990, 1042) → MapSeveralPossNote.
  3. Point near Serres (808, 200) and (896, 238): with PlacedSunriseLine and
     LockedCircle → MapLine2Note, the line, both locked, 02O3H2ZQB2 unless
     PlacedMeridianLine, PlacedMeridianLine, score 0xf6; else MapLineDisallow.
     Serres without the second point goes on.
  4. Points near L'Ermitage (676, 672) and Poussin's tomb (936, 160): same
     condition → MapLine3Note, line, lock, 02O3H2ZBY2 unless PlacedTombLine (with
     callback 0x33 when UseCoordMCF is set), Leo, PlacedTombLine, score 0x117;
     else MapLineDisallow.
  5. With PlacedGrid and not PlacedTempleDivisions:
     - no PlacedWalls: points near (745, 174), (970, 266), (381, 1077),
       (606, 1168) → MapRectNote, lock, 4 lines, 02O3H2ZKI2, Virgo, PlacedWalls,
       score 0x11b;
     - PlacedWalls and OpenedTempleDiagram: at the first of the 81 grid points with
       a point near it: without LockedHexagram → 0213H2ZR81, mode 0, loose points
       removed. Otherwise, with points near (654, 401), (880, 491), (470, 852),
       (696, 944): lock them, lines 1–2 and 3–4, score 0x138, PlacedTempleDivisions
       + 02O3H2ZR82 (first time), then with a point near the site (812, 332):
       02O3H2ZR84 (callback 0x34), the point locks, Grace_Coordinate_Paper_1/2
       NotPlaced and _3 GraceHas, MarkedTheSite, score 0x139, Scorpio.
     - Otherwise (LAB_006377e8): unlocked lines go; each free point near a grid
       point snaps to it and is joined to the next such grid point down its column
       and along its row (unlocked lines) → MapGridPointsNote if any.
     - Grid points: static table at 0x706648, [i][j] =
       (407 + (int)(j·112.625 − i·45.5), 39 + (int)(j·45.5 + i·112.625)).
  6. Points near the serpent's head (734, 2) and tail (875, 206) plus at least
     one of (766, 66), (801, 101), (838, 130), (876, 162), (898, 187): LSRState <
     11 → 02O0I27NG1, mode 0, loose points removed; else MapLine4Note, serpent at
     (723, 0), those points lock, the rest go, 0273H2ZRS2 unless PlacedSerpent,
     Sagittarius, PlacedSerpent, score 0x14f.
  7. A loose circle → CirclePointsNote, else MapIndeterminateNote.
- **Drag handler, `FUN_006393d7`** (little map, positions × 4). No shape → the
  big view centers on the spot (`FUN_0063b169`). Move: center follows the mouse.
  Resize: × |cur − c| / max(|prev − c|, 1), truncated; circle 1..684, hexagram
  1..171, square 1..1368. Rotate: + the angle change (degrees). After each update:
  - square with |size − 972| ≤ 39 and center within 29 of (676, 672):
    PlacedMeridianLine and the angle (mod 90, in (0, 90]) within 5 of 22 → locks
    at 972 / 22°, 02O7E2ZQB1 (callback 0x33), Taurus, LockedSquare, score 0xf7.
    Else without SizedSquare → 02O7E2ZIS1, center and size snap and lock (it can
    still rotate), Aries, SizedSquare, score 0xf5, other loose squares go.
  - circle with RLC, the three Pisces points, center within 29 and
    |r − 485| ≤ 39: MapCircleConfirmNote with the center's coordinates, locks at
    r 485, the three points snap and lock, loose points go, 02OAG2ZJU2 (2 lines,
    callback 0x33), Pisces, LockedCircle, score 0xf1, Paper_1 GraceHas,
    Paper_2/3 NotPlaced, other loose circles go.
  - hexagram with center within 29, |angle mod 60 − 27| ≤ 4, |r − 121| ≤ 4:
    locks at 121 / 27°; with flag TempleFloorplan and count(GRACE,
    COORDINATE_FIXING_DEVICE) > 0 → 02O1K2ZC73 (2 lines, callback 9999), else
    MapShapeLockNote + 02O1K2ZC73; Libra, LockedHexagram, score 0x11f, Paper_1
    NotPlaced, Paper_2 GraceHas; other loose hexagrams go.
- **Hover, `FUN_00639154`:** a point → MapHoverPointNote; cursors c_dragmove /
  c_dragresized1 / c_turnright (the sized square can't move or resize; circles
  don't rotate).
- **Point entry, `FUN_0063b24f`** (big map, mode 4): timeblock index 12 (307A)
  with LockedHexagram → 2G1SV621N1; index 14 (312P) with LSRState > 11 →
  1072W0LAX1 (both: mode 0, loose points go). Else a point + MapEnterPointNote;
  with PlacedTempleDivisions, no MarkedTheSite and the point near the site:
  02O8O2ZRA1 (2 lines, callback 0x34), lock, the papers, Scorpio, MarkedTheSite,
  score 0x139.
- **Commands, `FUN_00635b1e`:**
  - USE SHAPE (ShapeList): circle needs PlacedSunriseLine (else 02O0I27NG1;
    02O0I27731 when locked), new at (600, 600) r 200, CirclePointsNote without
    loose points; square needs LockedCircle (731 with SizedSquare), (600, 600)
    size 400; hexagram needs LSRState > 7 (NG1) and PlacedWalls (02O1K2ZIM1),
    731 when locked, r 100; triangle → NG1. Mode 2.
  - ERASE SHAPE: NoShapeNote / 02O0I27LN1 for the sized square / ShapeErasedNote.
  - ENTER POINTS: needs inventory items 0x48 and 0x12 (Church_Pamphlet and LSR
    per gengine) → mode 4 + EnterPointsNote for 5 s; else 02O8O2ZPI1.
  - CLEAR POINTS: mode 0, loose points and lines go.
  - DRAW GRID: PlacedGrid → 731; a grid → GridDispNote; else GridList:
    fill screen (684, 684) 1368 / fill shape (needs LockedSquare, else
    02OD32ZNF1: locked at (676, 672) 972 22°) / cancel; then 2/4/8/12/16/cancel.
    8 on the shape → 02OCL2ZJL1 (callback 9999), Gemini, Cancer, PlacedGrid,
    score 0xfb; screen grid → 02O0I27GT1; other sizes on the shape → unlocked,
    02OD32ZGW1.
  - ERASE GRID: PlacedGrid → 02OD32Z931; else delete or NoGridEraseNote.
  - Callbacks: 0x33 → PlaySoundtrack("MidTimeBlockChange"); 0x34 → the site
    label popup (SiteTextTitle / SiteTextPrompt typing SiteText; OK = 0x35 adds
    the label at (812, 332)).
- **Message 9999 to the shell (0x631935):** Sidney closes; with flag 0x72
  LockedHexagram the normal R25 exit, else SetLocation("hal").
- **Coordinates text, `FUN_00633d08`:** long = (float)(x·0.00010599415 +
  2.241667), lat = (float)(y·−5.72617e-05 + 42.954166); degrees, minutes,
  seconds by truncation; MapLatLongText.
- **Images:** site label maplg_the at site + (−8, −39), maplg_site at + (−35, 15)
  (mapsm_* on the little map at site/4 + (−5, −14) / (−12, 4)); serpent "serpent"
  at (723, 0), "serplitmap" on the little map. Colors after gengine.

### Sidney anagram parser (found 2026-12-03)

Ported in `scripts/sidney_anagram.gd`. Open `FUN_006238f2`, timer messages
`FUN_00626342`.

- ArcadiaComplete → ArcadiaText and 161 words Word#; else ArcadiaText2 and 36
  WordB#. StartArcadiaAnagram is set.
- +2 s (msg 6): LatinMsg, Latin2Msg (rows 0-1); the letters scramble (random
  0-100 ms per letter, `FUN_00624890`); SIDANAGRAMSCRAMBLE.WAV loops
  (`FUN_005ae090`). +4 s: a word every 125 ms (161) / 250 ms (36)
  (`FUN_006243dc`). All found → `FUN_0062452f`: letters settle, sound stops,
  SelectMsg (row 2), input on.
- Picking a word (`FUN_00624c1c`): its Latin part (before "(") goes to slot n at
  x = n·50 + 28 + (40 − w)/2; letters are used up and words that can't be spelled
  from the rest hide (`FUN_00625a6e`). Then, unless a result was reached this
  opening (+0xd10):
  - full text and word indexes 12, 40, 146 all picked (`FUN_006251ae`) →
    CheckingMsg (row 3); `FUN_006255dc`: the 4 letters left scramble, Ophiuchus
    (`FUN_0064a616(0x66)`); +5 s, then every 1.5 s one becomes I, E, S, U
    (`FUN_006257ca`); MatchMsg (row 4); +2 s FinalWord in the next slot; +2 s
    CorrectMsg (row 5, the three slots); +2 s RebusMsg; +2 s TransMsg; +2 s score
    0x14e and 02OFT2ZRNA.
  - all letters used → 02oft2zbc1.
  - fewer than 3 letters or no word left (`FUN_0062558c`) → CheckingMsg; +3 s
    NoMatchMsg (row 4); +2 s input on and 02OFT2ZRO4. TryAgain needs byte +0xc4d,
    which nothing sets.
- ERASE (`FUN_0062507b`): rows 3-5 clear, the last word goes back, words reappear
  (`FUN_00625e57`). EXIT closes the parser and shows the text window again.

### Scene custom classes: CS2 lasers, CHU angels (found 2026-12-03)

- SIF `[GENERAL] custom=<kind>` picks the scene class (`FUN_0050fad5`, stored at scene
  +0x134): CoordinateDevice 4, Circle 3 (TE3), Chess 2 (TE1), Laser 7 (CS2), Bridge 1
  (TE5), Angels 8 (CHU), Holy 9 (TE6), Langolier 10. Each kind is a Scene subclass;
  vtables: Angels 0x6663f4, Bridge 0x668afc, Chess 0x673d74, Circle 0x673fcc, Holy
  0x67b4d4, Laser 0x67c218 (the scene-function handler is at +0xe8 in each). Many of
  their methods are only reached through the vtable; Ghidra needs them seeded
  (`D:	ools\gk3-seeds.tsv`).
- Sheep `CallSceneFunction(name)` calls the class's handler with the name and the Sheep
  callback; the base handler (`FUN_00500fcd`) just runs the callback. There is no
  "init" scene function in the exe (that is gengine's). TE3, TE5 and TE6 Sheep never
  call CallSceneFunction: those classes run on their own.
- Game variables are a fixed name table at 0x6eebc0 (index n at +4n, values in the game
  state from +0x18c0): e.g. 16 LSRState, 32-39 Te1*, 40-44 Cs2Head1-5, 45 InitHeads.

CHU, Angels (`FUN_0041ea31` handler):
- Load (`FUN_0041e97a`): no dot (+0xec = 0), no lines (+0xe8 = 0), first-dot line
  armed (+0xf1), solved line not spoken (+0xf2), a timer.
- Handled only while the callback is null or (lines != 0x158 and
  NounVerbCount(FOUR_ANGELS, TRACE) == 0); otherwise the callback runs.
- `Angel<n>` (strnicmp 5; n = name[5] - '0'): with no dot, ERASE count = 1,
  chu_laserdot0<n> shown, current = n; the first dot of the visit plays 18P1F0M021 if
  the ego is Grace (actor id 0x211; Gabriel is 0x1fb), then the callback. Otherwise the
  old dot hides and dot n shows; a new pair draws chu_laser0<k> with k from the sum
  (2-3 counts as 2): 2→3, 3→2, 4→5, 5→1, 6→6, 7→4, and sets bit 2 << sum.
- `FUN_0041eda3`: lines == 0x158 (the square): 5000 ms timer, the first time 18L9M0MZ81
  (Gabriel) / 18P9M0MCE1 (Grace) with no wait, IncNounVerbCount(FOUR_ANGELS, TRACE); the
  timer erases and runs the callback. lines == 0x1f8 (all six): 18L9M0MZ82 / 18P9M0MTB1,
  then erase + callback (the +0xf0 guard is never set). Else current = n, callback.
- `Erase` (`FUN_0041ef93`): dots 1-4 and lines 1-6 hidden, ERASE count 0, lines and
  current 0. Notify (`FUN_0041e9fe`): param < 2 erases, then the callback.

CS2, LaserScene:
- Load (`FUN_004c2912`): heads cs2head01-05 at the table 0x6eef6c (3 floats each, read
  at runtime); beam start = head with y = 57.0; lasers cs2laser_01-05 hidden. First time
  (InitHeads == 0) every head turn is 2; else Cs2Head1-5. Headings
  atan2(dx, dz) from each beam start to: head i+1, i+2, the centre (beam start mean),
  i+3, i+4 (turn index 0..4). Head model matrix = rotY(heading) + head position (the
  .MODs are modelled around the origin). StartAnimation("cs2lasersOff") (texture swap,
  StopSoundTrack CS2LasersOnDrone).
- Handler (`FUN_004c3023`): `turn<L|R><n>` → `FUN_004c3197`, and flag 18
  (StaircaseOpen) is cleared; `toggleLasers` (stricmp) flips lasersOn, updates and
  shows/hides the beams, StartAnimation cs2lasersOn / cs2lasersOff, callback.
- Turn (`FUN_004c3197`): Grace's `GraCs2TrnHead<L|R><new index>` with the callback
  (notify 0x54d) and a 450 ms timer (notify 0x4d2). Left adds 1 (mod 5), right 4.
- Timer (`FUN_004c32b3`): the turn index and Cs2Head<n> update; the head rotates from
  the old to the new heading (left positive, right negative, wrapping the long way if
  needed) at diff / 1333.33 per ms (DAT_00700274 = 20 * 66.67, set at 0x4c23d2).
- Update (vtable +0x20, `FUN_004c2d6a`): beams follow while on; the turning head is
  placed each frame; on arrival, if head 1's index is 1 or 3 and all five match, flag
  StaircaseOpen is set (the pentagram); the callback runs if the animation is done.
- Notify 0x54d (`FUN_004c2f55`): animation done; a still-turning head snaps to its new
  heading (no staircase check), then the callback.
- Beam (`FUN_004c349c`): ray from the beam start 1000 units along the heading against
  the BSP and the five heads + "gra" (minus its own head); laser matrix = scale(0.2,
  0.2, (dist - 3) / 100), rotY(heading), at beam start + 3 * dir.

TE1, ChessScene (vtable 0x673d74):
- Board: 64 ints at 0x6ee23c (read at runtime), index row * 8 + column: 0 plain, 2 sword
  (16), 3 skull. Tile models te1floor<'a' + column><row + 1>. Cells +0x17c: 1 lit sword,
  2 sword, 3 skull, 4 gone.
- Noun table at 0x6ef250 (0x1dc FLOOR, 0x1dd FLOOR_TILES, 0x40d SCENE); verb table at
  0x6f61d4 (0x6f JUMP, 0x14d WALK).
- Load (`FUN_00456ac7`): cells from the table, a timer, `FUN_00457613` builds per sword tile
  Te1Light<c><r> / Te1UnLight<c><r> (`FUN_004574b9`: texture te1sword<b|w>_glow /
  te1sword<b|w> on the tile, b when (r + c) is even), then `FUN_00456e54`: Te1GabeRow and
  Te1GabeColumn -1, FLOOR:WALK and FLOOR_TILES:WALK 0, Te1SwordCount 0, flag 0xb8
  (AllSwords) cleared, Te1godoor started and stopped.
- Handler (`FUN_00456f39`, stricmp; row/column = Te1GabeRow/Column; Te1SwordCount is
  written back after every name but "restart"):
  - restart: `FUN_00456e54`, no callback.
  - centerMe: Te1MoveCode = 1 if swords == 16, column 4, row 7, else 0.
  - landed: cell 1 → Te1UnLight (callback after it), sound te1swordoff, swords + 1, cell 2,
    16 swords sets AllSwords; cell 2/3 → tile hidden, te1trapdooropen, cell 4.
  - badland: tile hidden, te1trapdooropen, cell 4.
  - takeoff: cell 0 → 750 ms timer (notify 1000, `FUN_00456dfa`: tile hidden,
    te1trapdooropen), cell 4.
  - reset: cells from the table with 2 → 1, every tile shown, the 16 Te1Light; swords 0,
    AllSwords cleared. clearTiles: the same with cells as in the table and Te1UnLight.
  - hidecurrenttile: tile hidden. fell and the rest: callback.
- Click hook (vtable +0x110, `FUN_00456b81`; other classes return 0 there):
  - te1floor<c><r> (object type 10): Te1TileRow/Column, Te1TileState = cell. Off the board:
    Te1MoveType 1 on row 0, else 0. On it: if |dc| < 3, |dr| < 3, |dc| + |dr| < 4:
    Te1MoveCode = dr * 5 + 12 + dc, Te1MoveType 1 for a knight's move (sum 3), else 2;
    otherwise 0. Not handled (the verb bar follows: JUMP actions read these).
  - te1tilefloor while on the board: Sheep StartDialogue("1SERM44V51",1); handled.
  - anything else while on the board: Te1MoveType 1 on row 0, else 2, then action
    SCENE:JUMP (`FUN_0040694a`); handled. Off the board: the normal walk.

TE5, BridgeScene (vtable 0x668afc; notify object at +0xd0, vtable [0x446ca2, 0x44594d]):
- Squares: te5sq01..09 (SIF props, hidden). Load (`FUN_00445633` → `FUN_004463d0`) gives
  each one an identity matrix translated to a table of 9 × 3 floats at 0x6ec920 (read at
  runtime; all y = 0, square 1 at (-80, 0, -180), 45 units in front of STARTPOINT), and
  hides them. Fields: +0x11c busy, +0x11e on the bridge (glimmer), +0x11f reshuffle due,
  +0x120 PreFirstJump played, +0x124 cycle start, +0x128 / +0x12c start-glint / check
  times, +0x134 last glint step (10), +0x138 pending hide (-1), +0x13c square (-1, 9 =
  across), +0x140 random order.
- Handler (`FUN_00445e13`): "restart" → `FUN_0044635f` (GabTe5Stand, notify 1 when it
  ends; glimmer and reshuffle cleared); "BridgeStart" stores the callback at +0x104 and
  never runs it; other names run the callback. The Sheep never calls it; the death
  layer (`FUN_004d5b85`) calls every scene's handler with "restart" (no callback) after
  CallSheep(<scene>, "Restart$").
- Update (`FUN_00445688`, time in ms): off the bridge with square -1, once a second if
  |dx| + |dz| (whole units) from the ego to STARTPOINT is < 30, then at most every 4 s:
  te5sq01 shown and te5glint01 played (notify 10); the first time also CallSheep("te5",
  "PreFirstJump"). On the bridge: a fresh random order of the 9 squares (rand-based pick
  and remove) every cycle; step = (t - start) / 425 ms; each new step glints that square
  (shown, te5glint%02d, notify 10 + i) unless Gabriel stands on it; step 9 → reshuffle.
- Click hook (`FUN_00445e86`): busy → handled. "TE5SQ<n>" (strncmp, case-sensitive in the
  exe): from -1 only square 1 counts (camera TILES, ego warped to STARTPOINT, code 0x44d,
  glimmer on); from a square, legal jumps give these codes, anything else 0x1f:
  0→1 0x462, 0→2 0x4bd; 1→0 0x4ee, 1→2 0x4d1; 2→1 0x481, 2→3 0x450; 3→2 0x4a0,
  3→4 0x462; 4→3 0x4ee, 4→5 0x459; 5→4 0x4f9, 5→6 0x4d1; 6→5 0x481, 6→7 0x44d,
  6→8 0x459; 7→6 0x49d, 7→8 0x462; 8→6 0x4f9, 8→7 0x4ee (squares 0-based). Then
  busy, square = target, notify(code). Other names only count on squares 0-8:
  te5_hittest_floor → 0x1f; te5hittestend / CS5_FAR_FLOOR_BAD_ from square 7 → 0x459,
  from 8 → 0x44d (square 9, glimmer off), else 0x1f; te5_floor from 0 → 0x49d, from 1 →
  0x4f9 (square -1, glimmer off); anything else is swallowed.
- Notify (`FUN_0044594d`): 1 → busy clear, pending hide done. 10+i → glint over: square
  hidden unless Gabriel is on it. 20+i → glow over: hidden (or pending if busy); if not
  busy and Gabriel is still on it → square -1, CallSheep("te5", "FallDie"), busy.
  0x1f → square -1, CallSheep("te5", "BishopFallDie"). Code 1TJ: T = turn
  ((code - 1000) / 10), J = jump. 1TJ → turn animation (`FUN_00445d46`(T, 0): none for
  T = 10, else "GabTe1TurnC" + "C" if (T > 19) xor reverse + 26/45/63/90/116/135/153/180
  for T % 10 = 1-8), then 2TJ (immediately if no turn). 2TJ → "GabTe5Jump" + 01sq / 45 /
  26Knight / 02sq, then 3TJ. 3TJ → GabTe5Stand (then 4TJ); square > 8 → flag 0xb9
  (CrossedBridge) and CallSheep("te5", "GabeCrossedBridge$"); else the square is shown
  and te5glow%02d played (notify 20 + i). 4TJ → the turn back (`FUN_00445d46`(T, 1)),
  then notify 1.
- Hover (`FUN_00446260`): c_zoom over TE5SQ* when not busy, c_point over
  te5_hittest_floor (not ported).

TE3, CircleScene (vtable 0x673fcc; notify object at +0xd0, vtable [0x45a5aa, 0x458c48]):
- Tuning from the shipped core.brn text asset PENDULUM.TXT (`FUN_00459d83` loads
  "pendulum"): circlePeriod (s per ring turn), pendulumCycle (blocks per swing),
  pendulumAngle (deg), updateTime (ms), startSafe / endSafe (deg), landDist (deg).
  Ring speed +0x1bc = 2π / (period · 1000) rad/ms; pendulum +0x1c0 = 2π / (cycle ·
  period · 1000 / 24); amplitude +0x1c4 / +0x1c8.
- Models: te3_r01..24 (+0xfc, reset to identity: the meshes are authored in place,
  ring centre at the origin), te3_pendulum_center_code (+0x168, shown),
  te3__pendulum_gabe (+0x164, hidden; the pendulum with Gabriel on it),
  te3_pendulum_center (hidden; used by the death animations), "gab" (+0x160),
  sound_bit (rides the blade end). Pivot height +0x1b4 = 2009.5; the pendulum turns
  about (0, 2009.5, 0) on Z (`FUN_00541120`), the ring about Y (`FUN_005410b0`).
- Load (`FUN_00457e4a`): state +0xdc = 0, init, flag 0xe Te3GabeAtAltar cleared, a
  2000 ms timer object at +0xec. Init (`FUN_00459d83`, also the "restart" handler
  `FUN_0045846c`, skipped in state 3): the fields above, phase zones (below), +0x188 /
  +0x180 Gabriel's block / target = -2, sides +0xe4 = 2, +0xe8 = 0, te3_doorclose run
  to its end. The handler never runs a callback (the Sheep never calls it).
- Update (`FUN_00457eed`): fixed updateTime steps. Each step turns the ring (+0x1b8,
  and +0x1d0 = the ring 1000 ms ahead) and the 24 models by dt · speed; in states
  1/6/8/9 Gabriel (gab, gabmic, groundblood) turns with it. During a side jump
  (+0x19c ms left of 800) he also slides by ±π/12 over 800 ms with weights 0.32
  (first 66 ms), 0.8 (to 198 ms), 1.12 (rest). At 0: block = target, then +0x195 → hit,
  +0x196 → grab. Then `FUN_00459abc`.
- Pendulum (`FUN_00459abc`): phase = (t - start) · +0x1c0 in [0, 2π]; angle +0x1ac =
  cos(phase) · amplitude, +0x1b0 = change. In state 1: `FUN_00458f70` maps a phase to
  (side, zone): (325°, 355°) → (1, 1), (355°, 25°) → (2, 1), (145°, 175°) → (1, 2),
  (175°, 205°) → (2, 2), else (0, 0) (from 0x40c644f8 = 355° and 0x40437a15 = 175°,
  ±30°); k = trunc(ring angle · 24 / 2π); zone 1 → block (29 - k) % 24 (the +x end
  of the swing, te3_r06 at rest), zone 2 → (41 - k) % 24 (−x, te3_r18). Side 2 uses
  the block before ((b + 23) % 24). On entering side 1 or 2 the blade hits Gabriel if
  he is on that block and not jumping (`FUN_00458f26` / `FUN_00458f4b` →
  `FUN_0045858e`). +0x17c / +0xe8 = the same for the phase and ring 1000 ms ahead.
- Clicks (`FUN_0045848e` by state):
  - 0 (`FUN_0045906d`): "te3_r<nn>" → state 7, GabTE3JumpFS (notify 6).
  - 1 (`FUN_004593d6`): "te3_pend*" when the blade end will be at Gabriel's block
    (+0xe8 2/0 and +0x17c = block, or +0xe8 1 and +0x17c = block + 1) → GabJmpPndulm
    and grab. Else if +0x17c = block - 1: swallowed. "te3_r<nn>" one block away and
    not mid-jump: if the blade is not due at the target → left (n = block + 1, wrap)
    GabTE3JumpLS (notify 9, +π/12) or right GabTE3JumpRS (notify 8, −π/12), state 9,
    target n; otherwise only the KILL_LOW/HIGH camera and the kill / grab flags.
    te3_pendulum_center_code → grab under the same block test. The four wall models →
    not handled; anything else → StartDialogue("1SERM44V51",1).
  - 2 (`FUN_00459736`): te3_hpaltar with the angle (deg) in (−startSafe, −endSafe)
    rising or (endSafe, startSafe) falling → LONG_ALTAR, state 10, GabJmpOffPen
    (notify 13).
- Notify (`FUN_00458c48`): 6 → `FUN_00459117`: block = 23 - k, GabTE3JumpFE (notify 7),
  te3_doorclose, state 8, Gabriel placed 775 units out toward the block model's
  bounds centre (height kept), heading atan2(x, z) + π, camera JUMP_OUT. 7 → state 1.
  8 / 9 → `FUN_004592d7`: GabTE3JumpRM / LM (notify 10 / 11), the 800 ms slide. 10 / 11
  → GabTE3JumpRE / LE (notify 7). 0 → state 6, pendulum model back, AFTERKILL_LOW/HIGH,
  timer → 1 → CallSheep("te3", "die$"). 2 → LONG_ALTAR. 13 → `FUN_0045898f`.
- Hit (`FUN_0045858e`): KILL_LOW/HIGH (by the angle's sign), state 5, +0x197, the
  pendulum model hidden and te3_pendulum_center shown, Sheep StartDialogue("1regj67q81",1)
  + wait StartAnimation("GabTE3Pn<Ft if side 1 else Bk><L if angle ≤ 0 else H>")
  (notify 0).
- Grab (`FUN_0045871d`): KILL camera, state 2, block -3, amplitude − 2°, the riding
  model replaces the plain one (turned half round about the pivot when on the other
  side, +0x198), gab / gabmic hidden, score e_temple_grab_pendulum once (flag 0xf
  Te3FirstPendGrab), timer → notify 2.
- Landing (`FUN_0045898f`): the plain pendulum back, Gabriel shown at the blade's x
  with gabe_fall_reference's height, heading ±1.3 rad. |angle| > landDist → FALL_DOWN,
  GabeFallDeath (notify 1), state 4. Else ALTAR_STAND, ALTAR_UP, the pendulum stops
  (+0x194 = 0, amplitude 0), state 3, score e_temple_drop_platform once (flag 0x10
  Te3FirstPendDrop), flag Te3GabeAtAltar, CallSheep("te3", "GabeOnPillar$").
- Hover cursors (`FUN_0045850e`): ported, see "Hover cursors". Not ported: `FUN_0044c0f5` (a game+0x28 toggle around
  the cut-scenes), the ring sound (`FUN_00549740`).

TE6, HolyScene (vtable 0x67b4d4): the demon fight is Sheep (TE6.SHP Fight_Background,
Sarc_BackGround, ... driven by game timers and noun-verb counts); the class adds little.
- Load (+0x104, `FUN_004b625d`): the base load, then the actor with noun 0x4f (ASMODEUS)
  gets +0x64 → +0x2e4 = 5. That field is the actor's floor mode: the per-frame grounding
  (`FUN_00417e56`) sets the height from the feet (min / max / average for modes 1 / 2 /
  other) except in mode 5, so Asmodeus keeps his positions' height (demon_1..5, y ≈ 21).
  CircleScene sets the ego's mode to 0 in its init.
- Click hook (+0x110, `FUN_004b62b4`): "te6_floor" → flag 0x26 Te6ClickedOnFloor (no
  Sheep sets it; Fight_Background polls it to start GabeWalk_Background), handled, so
  the ego never walks; "dem", "te6_tomblid", "te6_sarc_walls" → not handled (verb bar);
  anything else → StartDialogue("1SERM44V51",1), handled.
- Handler (`FUN_004b6360`): the base handler (callback). Hover (`FUN_004b6358`): 0.
  Unload (`FUN_004b63e4`): empty. The other own slots (0x4b65a6..0x4b669a) forward
  layer calls to a child at +0x48.

### Actor floor height (found 2026-12-05)
- `FUN_00417e56(snap)`, the actor grounding:
  - It first derives the actor from its model (`FUN_0041c0e8`). Height
    (+0x114) = the lower of the two shoe points minus the character's shoe
    thickness (+0x7c of the config). Floor mode 5 with the +200 flag set keeps
    the height.
  - With snap == 1 and floor mode != 0, it raycasts down from each foot with
    `FUN_0041dbbf`. The ray starts at the foot plus config +0x78 and goes to
    y − 2^31. It uses `FUN_00548350` on the scene BSP and hits BSP surfaces
    only. It tries the SIF `floor=` model's surfaces first, then any surface;
    a hit adds the shoe thickness. The two feet combine as min (mode 1),
    max (mode 2) or average (other modes).
  - The ASMODEUS case (noun 0x4f, mode 5) samples its own path instead.
  - A change of 1e-6 or more is stored and broadcast to the actor's models
    (`FUN_00419556`).
- Callers:
  - `FUN_0041838e` is the per-frame actor update. When the walker is idle
    (+0x140 == 5) it calls `FUN_00417e56(0)` (no raycast). While walking it
    advances the walk (`FUN_0041834b`) and snaps with `FUN_00417e56(1)`.
  - Model load (`FUN_00417551`) snaps with 1.
  - Set-position (`FUN_0041d603`) snaps if `FUN_0041bd4f` allows it.
  - The end-of-anim revert `FUN_0041d589` and `FUN_0041d539` use 0.
- So a prop the actor stands on (the CS2 desk chair `cs2dskchr` is a SIF model,
  not BSP) holds her only because idle actors aren't raycast.
- Anim start/stop per actor:
  - `FUN_004201b9` start: `FUN_004202ef` saves the start position
    (`FUN_0041d539`, flag from the anim's per-actor entry), then the anim
    starts, then `FUN_00420346` runs.
  - `FUN_004204c4` stop: for relative entries, unless the anim's +0x80 flag is
    set, it reverts with `FUN_0041d589`. That moves the actor's models by the
    saved-minus-current delta (`FUN_0041826b` -> `FUN_00418294` per model).
  - Which StartAnimation/StartMoveAnimation flags select the revert isn't
    pinned down yet.
- The port follows gengine's net behaviour: the actor follows the model's feet
  after every non-walk anim.

### ANM start, takeover and wait release (found 2026-12-10)
- Sysfunc thunks (record table): StartAnimation 0x50b0aa and StartMoveAnimation
  0x50b163 both call `FUN_004aa2e5(wait, name, -1, 0, move)`; SetActorPosition
  0x50ac2c -> `FUN_004a986b` -> `FUN_0041d603` (stops the walk, restarts the
  stand anim slot via `FUN_0041d50a` -> `FUN_0041dec9(1,0,0)`; no ANM stop);
  StopAnimation 0x50b1f3 -> `FUN_004aa607` -> `FUN_00420b28(id, 0xffff, 1)`.
- `FUN_004209ea` builds the ANM object (`FUN_0041f995`: +0x74/+0x78 wait handle,
  +0x80/+0x81/+0x82 flags) and calls `FUN_0041fddc`. It stops walking actors
  first (`FUN_0042013a`, counter +0xc; the ANM stays pending, state 1, until
  they stop). Then `FUN_00420229` runs and the ANM starts (state 2, `FUN_004201b9`).
- `FUN_00420229` works on the global animation manager `[[0x6ff838]+0x444]+0x20`.
  It stops every instance of the same resource (`FUN_00421059`), then every ANM
  that names one of the new ANM's models (`FUN_00421033`, stricmp
  `FUN_005c3710`) while it is playing (`FUN_00420dcf`: resource flag bit 2 at
  +0x30, the player's "playing" bit; `FUN_00548e70` IsPlaying, `FUN_00549520`
  Stop clears it). Each stop is `FUN_00420cd6(anim, 0xffff, 1)`.
- Stop: `FUN_00420cd6` -> `FUN_00420b28` / `FUN_00420c8a` -> `FUN_00421132` ->
  `FUN_0041fe43(release)`. With release=1, `FUN_00420132` (`add ecx,0x74; jmp
  FUN_00406d0c`) queues the wait handle on the Sheep release list
  (`FUN_0053b3d0`, manager +0x1d4) and the waiting thread resumes. With 0 the
  handle is just cleared. Then `FUN_0041fe66` (revert, `FUN_004204c4`; state 3).
- Release=0 callers: GAS-type owners `FUN_0042dbc3` / `FUN_0042dcf7` (anim id at
  +0xa8) and scene teardown `FUN_00420974` (`FUN_00420ba8(0xffff, 0)`).
- Walk start `FUN_0041d94a` (if param+0x20 == 0): walker state 1 and
  `FUN_00420b6f(actor+0xb4, 0xfffe, 1)`, i.e. the actor's ANM is stopped with release.
- The GAS player `FUN_0042f471` (GAS node switch, anim id at +0xa8) starts its
  anims with the same `FUN_004209ea`, so GAS anims take over scripted ANMs too;
  `FUN_0042e2c4` is a name lookup, not a priority gate. Gengine's "a GAS anim
  never overrides a scripted one" is not in the exe; scripts StopFidget instead.
- Released handles are flushed by `FUN_0053b300` (up to 200 rounds per call), so
  a stopped ANM's script resumes in the same update.
- Ported in `animator.gd` `_stop_superseded` (TE6 floor stun vs. coffin).

### Soundtracks (.STK) (found 2026-12-03)
- Section loop `FUN_0051bf91`: "SOUND" → `FUN_0051c033`, "PRS" → `FUN_0051c063`,
  "WAIT" → `FUN_0051c0e0`, then `FUN_0051c110` reads [SoundTrack] SoundType (an unknown
  type → 4) and an optional [Restore] section.
- Sound node reader `FUN_0051b52b`: Name (empty → no node; `FUN_0051c033` then adds
  nothing), Volume (float), Repeat, Random (byte), Loop, StopMethod, FadeInMS, FadeOutMS,
  3D; only with 3D: MinDist, MaxDist (default MinDist + 1; if MaxDist < MinDist then
  MinDist × 3), X, Y, Z, Follow (model lookup `FUN_0050326d`); DeleteWhenDone.
  Defaults (ctor `FUN_0051b0eb`): volume 100.0, random 100, MinDist 60, MaxDist 840.
  StopMethod: 1 → fade out, 2 → immediate, anything else → play to end, except that Loop
  turns play-to-end into immediate.
- Wait node `FUN_0051ba55` (ctor `FUN_0051ba0e`): MinWaitMS, MaxWaitMS, Repeat, Random
  (defaults 0 / 0 / 0 / 100). Node types: 1 sound, 3 PRS group.
- PRS `FUN_0051c063`: the sound's Repeat is set to 0. It joins the last node if that is a
  PRS group, else a new group (ctor `FUN_0051bb59`) is appended.
- Sound start `FUN_0051b12a`: with FadeInMS < 1 it starts at full volume, else at 0 and
  fades up (`FUN_005ae15b`). 3D sounds use the Follow model's position or X/Y/Z
  (`FUN_005ae0c5`). Stop `FUN_0051b2ef`: method 1 with FadeOutMS > 0 fades
  (`FUN_005ae15b`), method 1 without a fade or method 2 stops (`FUN_005ae0fa`), method 0
  lets it play.
- Save `FUN_0051c235` / load `FUN_0051c110`: [Restore] Version 1, MS, State, Stopping,
  CurrentNode, CurrentSound (the PRS index, `FUN_0051bc7c` / `FUN_0051bc9b`),
  CurrentSoundHandle. A loaded game resumes a soundtrack where it was.
- The node update itself (vtables 0x69151c / 0x69154c; slots 0x51c432, 0x51c541,
  0x51c572) has no Ghidra procedure, so playback timing follows gengine
  `SoundtrackPlayer`.
- Data: 269 .STK files, 760 nodes, 77 PRS groups. Typos the reader ignores: MisWaitMS,
  MinDistWaitMS / MaxDistWaitMS. One node combines Loop=1 with Random=32
  (LBYSNDTRKL2.STK; its sound Cafenoise isn't shipped).

### Face eyes (found 2026-12-03)
- [Eyes] table `FUN_0040d5dd`: `<bitmap> = AxB [, DownSampleOnly]`. The entry is
  { A, B, upsample = !DownSampleOnly }; the lookup is `FUN_0040d400`. Every shipped eye is
  `4x4, DownSampleOnly` (100x104 bitmaps).
- Subpixel grid `FUN_004b1e85(bitmap, &AxB, upsample, 1)`: the cell size is W/A - 1 by
  H/B - 1 (24x25). Cell (sx, sy) is the source region of (W - A) x (H - B) pixels
  starting at (A-1-sx, B-1-sy), box-filtered down by A x B (two 2:1 passes for 4x4,
  `FUN_00531dc0`), stored in a "SubSprite" grid.
- Face keys `FUN_00454196` (eyes) and `FUN_004546a2` (eyelids/blinks), called from
  `FUN_00453fdf`. Inherited from [DEFAULT]: Max Look Distance, Max Jitter Distance,
  Eye Field Of View, Eye Short Field Of View (default 0.75 x FOV), Eye Separation (2.5),
  Head Radius (4.0), Head Center Offset, Jitter Frequency (built-in 1000,4000), Blink
  Frequency (built-in 5000,12000). Not inherited: Left/Right Eye Name/Offset/Bias,
  Eyelids Name (default `<face>_EYELIDS`), Eyelids Offset, Eyelids Alpha Channel, Blink
  Anims.
- Eye position `FUN_0040d251(lookL, lookR, force)`: the bias plus the look offset,
  clamped to +-Max Look Distance.
- Placement `FUN_0040dbe6`: pixel = ftol(v), with 0.999 subtracted first when v < 0
  (constant at 0x6659e4); subpixel = ftol((v - pixel) * A). `FUN_0040dd11` adds the
  jitter (+0xfc / +0x100, whole subpixels) with carry and selects cell
  (sub_x * w, sub_y * h). The cell is drawn at Eye Offset + pixel.
- Jitter: `FUN_0040c94b(0)` rolls x = ftol(rand * (2 * max + 1)) - max (y alike) and
  redraws if it changed; `FUN_0040c94b(1)` zeroes it. `FUN_0040c926(flag)` stores
  "disabled" and zeroes the jitter when disabling. Update `FUN_0040d955`: when the
  next-jitter time has passed, roll (unless disabled; not on the first pass) and set the
  next time to now + `FUN_00410f89` (min + rand * (max - min) ms).
- Sysfuncs (records at 0x6f141c / 0x6f1494 / 0x6f14e4 / 0x6f15bc):
  DisableEyeJitter `FUN_0050a71a` → `FUN_004a88e0` → `FUN_0040c926(1)`;
  EnableEyeJitter → `FUN_0040c926(0)`; EyeJitter → `FUN_0040c94b(0)`; Glance
  `FUN_0050a7ce` → `FUN_004a8a2b` (actor must exist, -100 <= percent <= 100, ms > 0) →
  `FUN_0040ca3d`: a face action (vtable 0x665980, type 4) with look
  = -percent * Max Look Distance * 0.01 per eye, for ms. If the running action is already
  a glance, its look is replaced and applied at once.
- Eye textures are set by `FUN_0040d02f` (the eye sprite rects at Eye Offset with the
  cell size).
- **Face compositing.** The face (ctor `FUN_0040c15f`, base `FUN_004124a0`) is itself
  a layer (`FUN_004b1918`, vtable 0x665c28) with a compositor at +0xa0 (vtable
  0x665bf4).
  - The two eye layers +0x10c / +0x170 are registered in the ctor (`FUN_004b1982`).
    `FUN_0040dd11` sets each one's source rect (the subpixel cell) through vtable +8
    and its position (Eye Offset + pixel) through +0xc. `FUN_004b199d` swaps the
    bitmap and marks it dirty.
  - The eyelids blend spec comes from `FUN_004618eb(+0x18, "Eyelids ")`. Its keys are
    "<prefix>Function", "Source Opacity" (1.0), "Destination Opacity" (1.0) and
    "Alpha Channel"; an alpha channel without a Function sets function = 1.
  - Data: `<FACE>_EYELIDS` is the socket ring (skin and lid rim) with a black eye
    hole, on magenta. The alpha channel is white except the eye opening. The
    100x104 eye bitmaps have a maroon socket border, e.g. Eye_GreenX (90,52,57).
  - Not traced: how the compositor masks the eye layers. The port shows the eye
    only through the opening, which matches the original look.

### Movie captions (found 2026-12-03)
- Movie layer play `FUN_004d8021(name, ...)` (called from PlayFullScreenMovie paths
  `FUN_004ad14b` and timeblock movies `FUN_004d510e` "Begin"/"End"): if captions are on
  (`DAT_00706374`), it strips the extension, appends ".yak" (`PTR_DAT_006eee3c`), and if
  the asset exists loads it as an animation (`FUN_0054d730(name, 2, 1)`) into +0x158.
- When the movie starts (`FUN_004d8378`), the YAK is started (`FUN_0054d970(anim, 0, 0)`);
  when it ends, it is stopped (the +0x158 compare at 0x4d850e).
- Anim keyword table at 0x6eeef4 ([name, flags, creator] entries): SpeakerCaption →
  `FUN_004a2072`: reads the end frame and the noun (`FUN_004d8a48`), duration =
  end - frame + 1, node `FUN_004a1ef4` (vtable 0x67a89c). Its play slot sets the speaker's
  caption font through the caption manager (`FUN_004450d6` / `FUN_00451b22` →
  `FUN_004516cc`).
- Bink headers: 205PEND.BIK 5483 frames at 30 fps, 207aend.bik 30 fps, day3-1.bik
  28.9 fps. The movie YAKs are shorter than their movies at 30 fps (205PEND: 5186 frames).

### Head turning and look-at (found 2026-12-03)
- Sysfunc thunks: TurnHead 0x50adc8 -> `FUN_004a9b94(waiter, actor, x, y, ms)`: actor
  exists, -101 < x, y < 101, ms > 0, then the actor's HeadTurn (actor+0x68)
  `FUN_004b4c97`. Lookit thunks (0x50a8d0..0x50ab6e) push a quick flag (0 / 1 for
  *Quick) and call LookitActor `FUN_004a8ce9`, LookitModel `FUN_004a8ef5`, LookitModelX
  `FUN_004a8f97`, LookitNoun `FUN_004a91d3`, LookitPoint `FUN_004a9337` (target vtable
  0x67afd0), LookitSceneModel `FUN_004a93ea`; all end in `FUN_004a94b5`: parse the spec
  (`FUN_004a8df3`: e/E eyes, h/H head, b/B body, a/A eyes + head; stops at another
  character), duration = ftol(seconds * 1000.0f) (0x666194), then
  `FUN_00409b0d(eyes, head, body)` -> look controller (actor+0x70) `FUN_00415a76`
  (mode per component: 1 look, 2 lock, 4 unlock; action type 8, vtable 0x665de8).
  LookitCancel -> `FUN_00409b6b` -> `FUN_00415d9b` (stops a type-8 action).
- CHARACTERS.TXT (`FUN_00454bc8`): HeadMeshIndex (default -1), HeadFOV (l, t, r, b),
  HeadComfortableFOV (default CRect(0.75 * HeadFOV)).
- HeadTurn (`FUN_004b438e`, "HeadTurn", vtable 0x67b430). Init `FUN_004b4554`: loads
  "<model>TurnHeadL" / "TurnHeadR" / "TurnHeadUp" / "TurnHeadDown" (strings 0x67b464..),
  measures each anim's head rotation frame 0 -> last (`FUN_004a39d7` yaw / `FUN_004a3a4f`
  pitch, |angle| <= pi/2), limits = min(HeadFOV, anim angle), comfortable = min(
  comfortable, limits), left/top stored negated; frames per radian = (frames - 1) /
  angle.
- Pose anims (`FUN_004a3631` / `FUN_004a3787` / `FUN_004a3ddb`): per mesh with transform
  data, per frame delta = frame_k * inverse(frame_0) (row-vector 4x3, `FUN_00541270` is
  this = this * arg; `FUN_00543a50` inverts). `FUN_004a3ac7` sets the target frame
  (+0xb4, clamped), `FUN_004a3b9b` steps the current frame (+0xb8) toward it one frame
  per frame time.
- TurnHead `FUN_004b4c97`: yaw = x > 0 ? x * right * 0.01 : x * (-left) * -0.01 (consts
  0x66597c / 0x67b4a4); pitch = y > 0 ? y * (-top) * 0.01 : y * bottom * -0.01; action
  type 5 (vtable 0x67b498) holding ms; start `FUN_004b53a0` -> `FUN_004b5684` (fixed
  angles, mode 2); end `FUN_004b52f6` -> `FUN_004b4e93` (mode 0, center).
- Angles -> frames `FUN_004b56f6`: mode 1 (tracking) only takes a new angle that moved
  >= 0.15 rad; yaw < 0 within -left -> TurnHeadL frame yaw * fpr (ftol), yaw > 0 within
  right -> TurnHeadR; outside -> 0 for both axes; pitch likewise with Up (< 0) / Down.
  `FUN_004b555c` / `FUN_004b55f0`: a slot on the other anim returns to 0 first.
  `FUN_004b596f`: current angles = frame / fpr. Update `FUN_004b5415` per frame.
- Look update (type-8 action, `FUN_0041607b`): eyes first (`FUN_0041641a` / non-quick
  head looks `FUN_0041646c`: Eye Field Of View / Eye Short Field Of View via
  `FUN_0040c3bb`, eye angles `FUN_0040c4ff`); if they can't reach, the head: target in
  the body frame from the head (`FUN_00409601`: head mesh, else floor + WalkerHeight - 5;
  rotate by -heading), yaw = atan2(x, z) (`FUN_0040aa92`), pitch = atan2(-y, z)
  (`FUN_004162f2`); fits = `FUN_004b4b17` (yaw only); set = `FUN_004b50e9` (clamp
  pitch, clamp yaw only when the body may turn; rect = HeadComfortableFOV unless quick).
  Body turn (`FUN_004163a9`) when the body component is on, the actor idle (state 5)
  and |yaw| > 0.1047 rad (6 degrees, 0x3dd67750 stored to 0x6fd110 at 0x416070).
- Body turn, from the look update `FUN_0041607b`:
  - The body may turn when the body component is in mode 1, the look owner's byte
    +0x38 is 0, and the walker (actor+0x64) is in state 5 (+0x140 == 5, idle). That
    flag is also passed to `FUN_004b50e9` as "body may turn", which clamps the head yaw.
  - Order: the eyes (`FUN_0041641a` / `FUN_0041646c`) return early if they reach the
    target. Then the head: `FUN_004b4b17` fits returns early. Only then the body.
  - heading = `FUN_0040aa92` (atan2(dx, dz) from the walker position +0x110 to the
    target), diff = heading - walker heading (+0x11c), wrapped to +-pi. If |diff| >
    0.1047 (0x6fd110), `FUN_004163a9(position, heading)` -> `FUN_0041d29c`.
  - `FUN_0041d29c` (only caller: the body turn) builds a walker request at the actor's
    own position with the new heading (also 2.0f and 0.2618 = 15 degrees, purpose
    unknown) and sends it to the walker, `FUN_0041d7c3`. So it's a turn in place.
  - Lookit sysfuncs (`FUN_004a8ce9` -> `FUN_004a94b5`) take no waiter: a look never
    blocks a wait block.
- Eyes for a look (`FUN_0040c274` setup, `FUN_0040c3bb` reach test, `FUN_0040c4ff`
  angles, `FUN_0040c642` look, `FUN_0040dec3` apply):
  - Eye centers are (-+sep / 2, 0, sqrt(R^2 - (sep / 2)^2)) in head space, where sep is
    FACES.TXT Eye Separation and R is Head Radius.
  - Per eye: yaw = atan2(dx, dz), pitch = atan2(dy, dz), with |dz| raised to at least
    1.5 R, and yaw clamped to +-pi/2 for targets behind.
  - The eyes reach a target when both angles are within +-FOV / 2 (Eye Field Of View;
    Eye Short Field Of View, default 0.75 x FOV, for non-quick looks with a head
    component).
  - look = -angle / (FOV / 2) x Max Look Distance, clamped. The left eye's value drives
    the right eye texture and vice versa.
- GAS: LOOKAT (node type 0x0c) `<target> [components="E"] [seconds=2]`, STOPLOOKAT
  (0x12).

### Location and actor name validation (found 2026-12-03)
- Location lookup `FUN_004afb34` -> `FUN_0052362c` -> `FUN_00526c47` (case-insensitive
  linear search, `FUN_005c3710`) over 84 char* codes at 0x6f5f24 ("non", "off", "bal",
  ...). The found index is the location id; 0 ("non") and "not found" both count as
  invalid.
- Actor lookup `FUN_004af976` -> `FUN_00490eb4`:
  - `FUN_004d8a48` turns the name into a noun id. "#n" gives n + 0x553. "NONE" (0x6ef250)
    gives 0. Otherwise it does a case-insensitive binary search (`FUN_00526c90`) of
    0x552 sorted nouns at 0x6ef254, and the noun id is index + 1. "LADY HOWARD" is an
    alias for noun 0x293.
  - `FUN_00490ee9` then finds the noun id among the 34 ints at 0x6eec9c (entry 0 = 0).
    That index is the actor id: 33 actors, ABBE .. VAMPIRE_2, including
    GABRIEL_DISGUISED, CAT, CHICKEN, DOG and GOAT.
- Sysfuncs. Each returns 1 (error) on a bad name; int results are cleared to 0 first.
  The game state is at `DAT_006ff838+0x444`:
  - +0x38+0x40 is the actor location array; +0x60+0x10 is the current location and
    +0x60+0x18 the last location.
  - SetActorLocation `FUN_004a9774`: valid actor, and location "" or valid; "" stores 0
    (offstage). SetActorOffstage `FUN_004a97be` = SetActorLocation(actor, "").
  - IsActorAtLocation `FUN_004a8b65`: same checks. With location "", the result is
    actor location != current location. IsActorOffstage `FUN_004a97d1` passes "", so
    an actor placed in another location counts as offstage.
  - IsCurrentLocation `FUN_004acc3b` / WasLastLocation `FUN_004acf29` compare the
    location id.
  - Get/SetEgoLocationCount `FUN_004a89b6` / `FUN_004a98d9` use +0x38+0xec, indexed
    (timeblock + loc * 0x12). WasEgoEverInLocation `FUN_004a9edc` reads a byte per
    location at +0x38+0x188c.
  - SetLocation `FUN_004ae274` and SetLocationTime `FUN_004ae2a2` validate the location
    (the latter also validates the time, `FUN_004afb4a`).
  - SetActorOnMap `FUN_004a97e6` sets a per-actor byte at +0x38+200; setting it also
    puts the actor offstage. IsActorOnMap `FUN_004a9834` reads that byte. No shipped
    script uses either.

### Option bar, hints, cinematics (2026-12-04)

Batches 247-251 (`D:	ools\work\out-248..251.json`, `fn-0x4ea018.txt`,
`fn-0x4ed2c6.txt`, `fn-0x47d573.txt`).
- Option bar constructor `FUN_004ea018`: reads every "rc_layout" key
  (`backSprite` ... `advGraphOptLODTextPos`, the same set gengine's OptionBar
  uses), then the ESTRINGS `CinematicEnable` / `CinematicDisable` texts.
  Member names in the string table: mHintBtn, mCinematicBtn.
- Radio button `FUN_004ed2c6`: `CallSheep(<current location>, "RadioButton$")`.
- Hints:
  - The exe's strings include the game variables gengine's
    `HintManager::ShowHint` reads (TwoMenState `0x6777c4`, FiveMinTimer202p
    `0x678fc4`, UseCoordLER `0x679864`). They're referenced from the
    game-variable name table (`0x6eebe4..`), not by a direct string use, so the
    hint function wasn't found this way.
  - The driving map's saved state (`FUN_0047d573`) has a `hintUnBlink` timer
    next to the follow state.
- Engine prefs strings: "Cinematics" `0x7381b0`, "Captions" `0x73819e`, "Camera
  Glide" `0x738184`. No direct code xrefs.
- Sheep: "EnableCinematics()" / "DisableCinematics()", and
  SetCameraGlide / IsCameraGlideEnabled. No shipped script calls the first three.
- Ported in `option_bar.gd`, `hint_rules.gd`, `help_screen.gd` and
  `interpreter.gd` ("Option bar").

### Bitmap font loader (found 2026-12-06)

Batches 259-263 (`D:\tools\work\out-260..263.json`, `fn-0x495908.txt`). The
"Line Count" string (`0x679e50`) is used only by `FUN_00495908`, the .FON loader.
- Keys: "Bitmap Name", "Char Extra" (+0x44), "Line Extra" (+0x48), "Line Count"
  (+0x4c, default 1), "Default Char" (+0x30, then forced to a space).
- Background pixel: `GetPixel(bitmap, 0, 2)`. Line height:
  bitmap height / Line Count. Line y advances by that each line.
- Glyph scan: for each line, x = 1 .. width-1 on the line's top row. Every pixel
  that differs from the background starts a glyph (up to 256). With more than one
  line, the last start of each line is dropped (it's the line's end marker).
- Afterwards: width -= 1; glyph height = height / Line Count - 1. Max glyph width
  is the widest gap between starts. This matches gengine `Font::Load`.
- Consequence: a bitmap whose lines aren't height / Line Count apart loses glyphs
  in the original too. F_TIMES_R_I_12 (Sidney's italic Times, 491x51, Line
  Count=3) has its marker rows at 0, 16 and 32. Row 17 is empty, so its second
  line gets no glyphs. The port fixes this as a shipped-data bug
  (`GK3DataFixups.font_line_height`).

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
  - `fn-0x635b1e.txt` — Analyze screen command / message handler (45 KB)
  - `fn-0x637091.txt` / `fn-0x6393d7.txt` / `fn-0x63b24f.txt` — map analysis, shape drag, point entry
  - `fn-0x6238f2.txt` / `fn-0x626342.txt` / `fn-0x624c1c.txt` — anagram parser
- `D:\tools\work\sysfunc-funcptrs.txt` — 74 seeded SysFunc implementation addresses
- `D:\tools\gk3-seeds.tsv` — Ghidra seed file used for the seeded analysis pass

## Implications for the Godot port

1. **Sheep VM**: implement `CallSheep` semantics with the async and wait call kinds and
   the `name$` function convention, mirroring `FUN_005a0e92`. (Kind 2, attach-or-start,
   is the preload scan and isn't needed.)
   Your `scripts/interpreter.gd` currently loads scenes directly; Sheep function calls
   will need a per-instance thread model with wait/notify links.
2. **Flags**: a fixed 187-bucket hash set with an `"Unknown"` sentinel; unknown names
   must not crash — return the sentinel index and let callers branch.
3. **.shp loading**: parse `GK3Sheep` magic, then iterate section records through the
   8 section parsers (SysImports -> ... -> Code). The section order in the file follows
   the pointer table, and duplicate sections are fatal in the original.
4. **Score**: score lives behind the GameProgress singleton; score events are
   label-keyed and deduplicated (gengine `mScoreEvents`/`mScoreEventFlags`), max 965.
5. **Console**: the earlier "commands 5000-5999" reading was wrong (that handler is
   Sidney's Analyze screen). The retail console is the MiniConsole, see "MiniConsole".

## Toolchain

See repo memory note "rea-toolchain" for install paths and environment.
