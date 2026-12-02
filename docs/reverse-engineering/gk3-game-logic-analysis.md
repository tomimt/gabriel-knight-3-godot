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
