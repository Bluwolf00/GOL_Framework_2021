# AGENTS.md - GOL Mission Updater (UpdateScripts)

Agent handover. Short words. Read all before edit.

## Intent

- Tool update Arma 3 GOL missions to Framework 4 (FW4).
- FW3 mission -> full **Migrate**. FW4 mission -> **Refresh**.
- Also strip removed mods (obsolete mod sweep), so mission load with current modset.
- User = mission makers. Not coders. Double-click bat, read plan, press Enter.
- Goal: zero manual fix after update. Mission open in 3DEN, save once, done.
- Must never break mission.sqm. Broken sqm = mission dead. Correctness over cleverness.

## Hard rules

1. **Never edit user mission folders directly.** Only change scripts/data here. Test on copies in `%TEMP%`.
2. **.ps1 files ASCII only.** Windows PowerShell 5.1 read BOM-less script as ANSI -> non-ASCII break.
3. **Never Get-Content / Set-Content on mission files.** PS 5.1 read BOM-less UTF-8 as ANSI -> mojibake (garbage chars, grow each run). Use `Read-GolText` / `Write-GolText` from `v4\Common.ps1` (keep BOM state).
4. **Never regex/brace-count edit mission.sqm structure.** Strings hold `{ } ;`. Use parser `GolSqm.Parser` (`v4\ObsoleteMods\SqmParser.ps1`).
5. **Renames = whole identifier.** Use `(?<!\w)` / `(?!\w)`. Prefix match broke `oks_airstrike_bombcount` before.
6. `[regex]::Replace(input, pattern, repl, 1)` -> `1` is **RegexOptions.IgnoreCase**, NOT count. Use instance `$rx.Replace(input, repl, 1)` for count.
7. Mod data change -> edit `ObsoleteClassnames.psd1` only. No code change needed.
8. Target = Windows PowerShell 5.1 (`powershell.exe`), not pwsh 7.
9. Keep user files: `mission.sqm`, `spawnList.sqf`, `CustomGear\` (only add missing), `Description.ext` (only replaced on Migrate), `init.sqf` with FW header.

## Layout

```
UpdateScripts\
  AGENTS.md                 this file
  HowToUse.txt              user doc (plain words). Update when behavior change.
  run_update.bat            runs .\v4\Master-Update.ps1
  Master-Update.ps1         compat launcher -> v4\Master-Update.ps1. Keep thin.
  Show-ManualCopyInstructions.ps1, v3\   LEGACY. Do not use / extend.
  v4\                       THE updater. User copy whole folder.
    run_update.bat          entry
    Master-Update.ps1       orchestrator: detect mode, batch, plan, steps, logs, summary
    Common.ps1              logging + text IO helpers (dot-sourced by all)
    Backup-SelectedGear.ps1 Migrate: stage selected FW3 kits
    Clean-Folders.ps1       delete folders
    Clean-Files.ps1         delete files (+ loadimage.jpg unless -KeepLoadImages)
    Copy-TemplateFiles.ps1  copy FW4 template files
    Update-InitSqf.ps1      keep or replace init.sqf
    Restore-SelectedGear.ps1 Migrate: staged kits -> CustomGear\CUSTOM-W/E/I.sqf
    Convert-LegacyObjects.ps1 both modes: legacy FW3 objects in mission.sqm -> FW4 (parser based)
    LegacyObjects.psd1      DATA: mapper for Convert-LegacyObjects (rules, sides, triggers, HC names)
    Convert-BannedGear.ps1  both modes: banned gear (HLC) in CustomGear\*.sqf -> supported weapon + matching mags
    GearReplacements.psd1   DATA: mapper for Convert-BannedGear (weapons, mag sets, rules, GL rounds, catalog)
    Process-MissionFiles.ps1 Migrate: rewrite legacy calls/classnames in mission files
    Repair-MissionText.ps1  both modes: undo damage from older updater versions
    UpdateSettings.json     saved template path (personal, gitignored)
    Logs\                   run logs (gitignored)
    ObsoleteMods\
      run_update.bat        standalone sweep
      Remove-ObsoleteMods.ps1  sweep engine
      ObsoleteClassnames.psd1  DATA: what to replace/delete/strip
      SqmParser.ps1         shared C# sqm parser (Add-Type GolSqm.Parser)
      Backups\, Logs\       sweep output
```

Template = `GOL_FRAMEWORK_2021\GOL_Framework_2021.VR` (the FW4 mission template).

## Run modes

### Single
- `v4\` pasted inside mission, next to `mission.sqm`.
- Ask template path first time (save to `v4\UpdateSettings.json` + mirror to framework `UpdateScripts\v4\`).
- Ask `Backup [Y/n]` -> sibling `<mission>.bak` (or `<mission>.<stamp>.bak`). Exclude `v4\`. Backup step Critical: fail = abort before any delete.
- No backup + init replaced -> old init saved `v4\Logs\init_original_<stamp>.sqf`.
- Show plan -> Enter run / Q quit.

### Batch
- `v4\` pasted NEXT TO missions (no mission.sqm in parent/grandparent).
- List sister folders with `mission.sqm` (skip `*.bak`, template, binarized = SKIPPED).
- Backup asked once. Tick menu: Enter / numbers / A / N / C / Q.
- Each mission = child process: `powershell -File Master-Update.ps1 -MissionDir -TemplateDir -Backup Yes|No -NoPrompt -LogFile Logs\Update_<stamp>_<mission>.log`.
- End: `Batch_<stamp>.log/.csv` summary.

### Mode detect
- Mission `version.hpp` has `FRAMEWORK_MAJOR 4` -> **Refresh**. Else -> **Migrate**.
- Binarized sqm (starts `\0raP`) -> refuse. User must save non-binarized in 3DEN.

## Steps

### Migrate (FW3 -> FW4)
1. Backup (optional)
2. Stage selected FW3 kits (`Backup-SelectedGear`)
3. Delete folders `Core\ Modules\ Gear\ Scripts\`
4. Delete files `$Fw3Files`: Description.ext, missionSettings.sqf, initPlayerLocal.sqf, script_Component.hpp, onPlayerRespawn.sqf, version.hpp, PlatoonRoster.jpg, CurrentAddonOptionsImportSettings.txt, every loadimage.jpg
5. Copy FW4 template (`Copy-TemplateFiles -Mode Migrate`)
6. Check init.sqf (`Update-InitSqf`)
7. Restore kits (`Restore-SelectedGear`)
8. Convert legacy objects (`Convert-LegacyObjects`) - MUST run before Process-MissionFiles (that one strips the `PlatoonRoster.jpg` texture that identifies roster billboards)
9. Rewrite mission files (`Process-MissionFiles`)
10. Repair text (`Repair-MissionText`)
11. Replace banned gear (`Convert-BannedGear`)
12. Obsolete mod sweep (`ObsoleteMods\Remove-ObsoleteMods.ps1`)

### Refresh (FW4 -> latest FW4)
1. Backup (optional)
2. Delete `CurrentAddonOptionsImportSettings.txt` (keep load images)
3. Copy template (`Copy-TemplateFiles -Mode Refresh`)
4. Check init.sqf
5. Repair text
6. Replace banned gear
7. Convert legacy objects
8. Obsolete mod sweep

Steps are hashtables `@{ Title; Run; Critical }` in `Master-Update.ps1`, run via `Invoke-Step <script> @{args}`.

## What each step change

### Copy-TemplateFiles
- Never touch `mission.sqm`, `spawnList.sqf` (log KEEP). `init.sqf` -> Update-InitSqf.
- `Description.ext` copy only if missing (Migrate deleted FW3 one first).
- `CustomGear\` add only missing files.
- `Gear\`, `version.hpp`, rest -> replace to match template. Same hash -> KEEP.

### Update-InitSqf
- Header line `Initialization script for FW.` present -> mission code -> KEEP (FW3.x + FW4 both have it).
- No header -> old framework init -> REPLACE with template + WARN (orig in .bak or Logs).
- Missing -> copy template.

### Backup/Restore-SelectedGear (Migrate only)
- Read CBA settings `gw_gear_blufor / gw_gear_opfor / gw_gear_independent` from mission.sqm -> selected kit name.
- Stage `Modules\Gear\Scripts\Classes\<Kit>.sqf` -> `v4\SelectedGearBackups\CUSTOM-W/E/I.sqf` (cleared first; batch safe).
- Restore -> overwrite `CustomGear\CUSTOM-W/E/I.sqf`; set those CBA settings to `CUSTOM-W/E/I`.
- Cleanups on restored kit: strip `if (GVARMAIN(mod_TFAR))` guards. Banned gear is NOT handled here (see Convert-BannedGear).
- REMOVED (do not re-add): `Convert-LegacyCustomGearClassnames` (substring `.Replace` map; corrupted longer classnames and changed mags without their weapon).

### Convert-BannedGear (both modes)
`CustomGear\*.sqf` only, line by line (kits are one-line assignments `_var = value;`). Data in `GearReplacements.psd1`. Banned = quoted literal matching `BannedPattern` (`^hlc_`). Exact, whole-literal, case-insensitive. `_blackList` and comments never touched.
- **Weapon slots** (`WeaponSlots`: `_rifle _rifleC _rifleGL _rifleL _LMG _MMG _rifleMarksman _pistol _pdw`): value `["cls", att...]`, `[["a","b"], att...]`, `[selectRandom [...], att...]` or `"cls"`. Banned option -> `Weapons[cls]` = @(replacement, MagSet); deduped. Multi-option: keep only options whose magazine family (`MagFamilies`, e.g. all STANAG sets) equals the FIRST option's; others dropped (logged). Banned literals in attachment positions -> `""`. Alias `_rifleL = _rifle;` inherits the weapon state. Unknown banned weapon -> WARN, line unchanged.
- **Slot mags** `<slot>_mag` / `<slot>_mag_tr`: paired with the nearest PRECEDING weapon assignment of that slot (else the first after). Weapon replaced -> ALWAYS set ball / tracer from its MagSet. Weapon not replaced but mag banned -> `WeaponMags[weapon]` (catalog from GW kits), else `MagazineRules` regex + WARN "verify", else WARN.
- **Missing slot mags**: GW `isNilCheck.hpp` falls back `_rifleC/_rifleGL/_rifleL/_rifleMarksman_mag -> _rifle_mag`, `_pdw_mag -> _rifleC_mag`. Replaced slot with no own mag var and a fallback of another family -> insert `<slot>_mag` + `<slot>_mag_tr` right after the weapon line (same indent). Logged line numbers are those of the saved file.
- **Other vars**: `Grenades` exact map anywhere (`_glHE`, `_glsmokeX`); `AttachmentVars` (`_silencer _pointer _sight _bipod`) banned -> `""`; other banned `*_mag*` -> rule + WARN; anything else banned (also non-assignment lines) -> WARN with file:line.
- One `UPDATE` per file (counts), details in the .log only. Writes only changed files (BOM kept). Idempotent (2nd run: "No banned gear found.").
- Data rules: every replacement weapon + mag must exist in `P:\x\GW\addons\gear\scripts\Factions\*.sqf` (or OKS_GOL_Misc configs) and should be used together there. `WeaponMags` was generated from those kits (most common ball / tracer per weapon, lowercase keys) + a few by hand at its end. Keep the psd1 ASCII.

### Convert-LegacyObjects (both modes)
mission.sqm only. Rules in `LegacyObjects.psd1` (first matching rule wins; match on DataType + Types + NameMatch + InitMatch + GearBox kind).
- Entities = ItemN with `dataType` Object / Logic / Trigger. `name` / `init` read from `class Attributes` first, then direct (logics). Property regexes anchored at line start (`(?m)^[ \t]*prop=`) so text inside init strings never matches; string values incl. 3DEN multi-line `"a" \n "b"`.
- Actions: **Delete** (whole Item, renumber, UNLINK Connections/CrewLinks, group with no units left deleted too), **Replace** (`type=` -> `To`, `{SIDE}` from `[this, ["kind","side"]] call GW_Gear_Fnc_Init`; `KeepTypes` keeps class but still strips), **Strip** (init statements only).
- Init stripping: SQF split on top-level `;` (strings / brackets kept whole), recurses into `call{...}`; init line removed when empty. Comments or unbalanced code -> WARN, not touched.
- Current rules: scoreboard / PlatoonRoster billboards DELETE; flag_<side>_1 -> `GOL_Flag_Hellfish`, flag_<side>_2 -> `GOL_Flagpole_AAC` (strip teleport addActions to flag_X_1/2 + setFlagTexture, ONLY on those flags); Box_NATO_Equip_F+gearbox -> `GOL_GearBox_<SIDE>`; Box_Syndicate_Ammo_F+tiny_box -> `GOL_TeamResupplybox_<SIDE>`; Box_Syndicate_Wps_F+tiny_box_special -> `GOL_SpecialistResupplybox_<SIDE>`; B_supplyCrate_F+small_box -> `GOL_SquadResupplybox_<SIDE>`; ACE_medicalSupplyCrate+med_box DELETE; CargoNet_01_box_F+MobileSS -> `GOL_MobileServiceStation`; Land_HelipadCivil_F -> `GOL_Helipad` (inits cleared on all crates/MSS/helipads); SAN_HeadlampSettings + `GOL_Arsenal_GL/LMG` logics DELETE; named `vehicle_/helicopter_/jet_/mhq_N` -> strip only OKS Mechanized/Helicopter/Jet statements.
- Type AND init must match for crates. Gear init on another class or unknown side -> WARN (manual).
- HeadlessClient_F -> names HC, HC2, HC3...: correct names kept, others get the lowest free name (name inserted before `type=` if missing).
- Triggers: condition `!({(isNull (objectParent _x))} count thislist isEqualTo 0) && isServer` (whitespace/case/`call{}` ignored) -> 3-line `isServer && ([thisList] call GW_Common_Fnc_hasGroundPlayer || ... hasAircraftPlayer)`. Combined with other code -> WARN.
- Safety: edits on original text, overlap throws; re-parse + compare broken `items=` lists and dangling links before/after; worse -> ERROR, file NOT written. Idempotent (2nd run: "No legacy objects found.").

### Process-MissionFiles (Migrate only)
Files: `mission.sqm` (required), `spawnList.sqf`, `init.sqf` (extraFiles), `Description.ext`. Case-insensitive, single + double (and doubled `""`) quotes.
Order: structured rewrites -> addon deps -> string replacements -> structured rewrites (2nd pass) -> image paths -> legacy line removal.

Value types replaced:
- **Function renames** `OKS_X` -> `OKS_fnc_X` (whole identifier). Bases: Lambs_SpawnGroup, Lambs_Spawner, Lambs_Wavespawn, AirSpawn, AirStrike, AirCargoDrop, Helicopter_Attack, Mechanized_Spawn, Attack_SpawnGroup, Radar, Destroy_Barricade, Destroy_Houses, PowerGenerator, IR_AA, DeleteDeadAndObjects, Destroy_Task, Deliver_Supplies, Patrol_Spawn, ClearImmediateArea, AddVehicleCrew, Defuse_Explosive, Convoy_Spawn, Convoy_Reinforce, SAM, CreateObjectives, Rescue_Friendly, Surrender, Civilians, Retexture, CreateZone, ArtySuppression, ArtyFire, MobileSS, ServiceStation, Mortars, Evacuate_HVT, Ambient_AAA, AlarmSound, AirDrop, Huntbase, Populate_StaticWeapons, ... (see `$replacements`).
- **Special renames**: `OKS_Scout` -> `OKS_fnc_AirScout`, `GW_Ambient_AAA` -> `OKS_fnc_Ambient_AAA`, `NEKY_Hunt_HuntBase` -> `OKS_fnc_Huntbase`, `GW_Common_isPlayer` -> `GW_isPlayer`.
- **execVM paths -> spawn fn**: `execVM "Scripts\OKS_Spawn\OKS_X.sqf"` -> `spawn OKS_fnc_X` (also OKS_Vehicles, NEKY_ServiceStation, NEKY_Mortars, OKS_Task, OKS_Ambience, NEKY_AirDrop, NEKY_AddActions).
- **Structured arg rewrites** (`Apply-StructuredLegacyRewrites`): Rush_* / PlayerWaypoint_* -> `OKS_fnc_Lambs_*` with mode arg `"rush"` / `"attack"` inserted; `OKS_Surrender` keep only first arg; Lambs_SpawnGroup vehicle arg normalized to `[["class",...],0]`.
- **Classnames**: `RHS_MELB_AH6M` -> `GOL_MELB_AH6M`.
- **Includes**: `#include "script_Component.hpp"` -> `#include "\OKS_GOL_MISC\script_Component.hpp"`.
- **Images**: `images\` -> `\OKS_GOL_Misc\data\images\` in init fields; remove `PlatoonRoster.jpg` setObjectTexture lines.
- **Legacy lines removed**: `spawn OKS_Inactive_VehicleSpawn;`.
- **Addon deps removed** (`Remove-ObsoleteAddonDependencies`): Markers, tsp_faction, Chemlight_WeightReduction, GatlingSoundOverhaul_Helo.
- **mission.sqm settings**: `GW_isConfigured` -> 0 (force Configure Mission).
- **Description.ext**: `BRIEFING_NAME` from folder name (`CO@38_My_Mission.Map` -> "My Mission", URL-decoded); `author` from sqm `ScenarioData.author`.
- REMOVED (do not re-add): old `Remove-ObsoleteEdenModules` (DAPS). Left lone `;` lines + clobbered nested `items=`. DAPS now via sweep.
- REMOVED (do not re-add): `Convert-LegacyServiceHelipads` (brace counting). Helipads now via Convert-LegacyObjects.

### Repair-MissionText (both modes)
Undo damage from older updater versions. Scan `.sqm .sqf .hpp .ext .h .inc` (skip v4\, skip binarized). Write only changed files. Log UPDATE with counts.
- **Mojibake**: `Repair-GolMojibake` (runs of 2+ non-ASCII -> cp1252 bytes -> strict UTF-8, up to 4 passes).
- **Bad renames**: `OKS_fnc_<base>_<suffix>` -> lowercase `oks_<base>_<suffix>` (e.g. `OKS_fnc_AirStrike_bombcount` -> `oks_airstrike_bombcount`). Exceptions = real fns: `oks_fnc_destroy_barricade_action`, `oks_fnc_sam_fired`.
- **sqm only**: strip lone `;` lines; `Repair-ItemCounts` via parser -> every class with `items=N` gets children exactly `Item0..Item(N-1)`, count fixed.
- Healthy files -> "Nothing to repair". Must stay idempotent.

### Obsolete mod sweep (Remove-ObsoleteMods.ps1)
Params: `-TargetDir` (one mission or folder of missions), `-DataFile`, `-LogFile`, `-ReportOnly`, `-NoPrompt`.
mission.sqm edits computed on ORIGINAL text, applied in one pass (log line numbers match old file):
1. Placed objects: REPLACE (`type=` swap, pylons cleared) or DELETE (whole Item, renumber siblings, `items=` fixed).
2. Sync/crew links to deleted objects -> UNLINK.
3. `addons[]` + `AddonsMetaData` entries -> ADDON removed.
4. Other text refs to replaced classes (inventory, init, attributes) -> TEXT-REPLACE.
Script files (`.sqf .hpp .ext .h .inc .cpp .fsm`): TEXT-REPLACE classnames; LIST-DELETE `["Class",[pos],...]` tuples of removed classes; else MANUAL (report only).
Backup each changed file -> `ObsoleteMods\Backups\<stamp>\`. Logs `.log` + `.csv` (`-UseCulture`; read with `Import-Csv -UseCulture`).
Actions: REPLACE, DELETE, UNLINK, ADDON, TEXT-REPLACE, LIST-DELETE, SAVED, MANUAL, SKIP, ERROR.

## Data set: ObsoleteClassnames.psd1

| Key | Match | Effect |
|---|---|---|
| `Addons` | exact CfgPatches | strip from addons[] / AddonsMetaData |
| `AddonPrefixes` | CfgPatches prefix | same (`AltMun_`) |
| `AddonSuffixes` | CfgPatches suffix | same (`_AltMun`) |
| `AddonRenames` | exact CfgPatches `Old = New` | rename in addons[] / AddonsMetaData (dropped if New already listed). E.g. `ACV = Peral_ACV` |
| `Replace` | exact class `Old = New` | swap everywhere (objects, inventory, init, scripts). New = vanilla or kept mod |
| `RemoveClasses` | exact class | delete objects / list tuples, report rest |
| `RemovePrefixes` | class prefix | same (`Land_Bro_`, `Land_RPG101_`, `AltMun_`, `DAPS_`, ...) |
| `RemoveSuffixes` | class suffix | same (`_AltMun`) |
| `ReportClasses` | exact class | MANUAL report only (weapons/mags w/o safe swap) |

Current mods covered: LHA (lordPeral), Milsim Structures (Bro_), RHICC, USAF Fighters, FPV Crocus, AI Paths (RPG101), Chemlight Weight Reduction, Munitions Armoury (AltMun_ / _AltMun), Drongo's APS (drongosaps, DAPS_), JSRS 2025 (jsrs2025_config_c), Blastcore VEP, WNZ_Spear_Static_B. Replace also fixes wrong names: `JCA_15Rnd_9x21_P226_*_Mag` -> `JCA_15Rnd_9x19_P226_*_Mag`.

Caveat: Munitions Armoury has non-AltMun CfgPatches too (WNZ_*, Napalm_*, ...) and two with vanilla names: `A3_Air_F_Exp_UAV_03`, `A3_Static_F_Destroyer_Ship_MRLS_01`. NEVER ban those two.

New mod removed? -> add to psd1 -> update "Removed mods covered" in HowToUse.txt -> test.

## Common.ps1 API

- `Write-Log`, `Write-Action <ACTION> <target> <detail>`, `Write-Step`, `Log-Message`. Actions collected in `$global:GolUpdate` -> `Logs\Update_<stamp>.log/.csv`.
- `Read-GolText path` -> `{Text, Bom}` (BOM detect, strict UTF-8, fallback Windows-1252).
- `Write-GolText path text bom` (UTF8Encoding($bom)).
- `Repair-GolMojibake text` -> `{Text, Count}`.

## SqmParser (GolSqm.Parser)

- `Parse(text)` -> `List<Node>`; Node = `Name, Start, NameStart, Open, Close, Parent, Children`. String-aware (`"..."` with `""` escape). Throw on unbalanced braces.
- `FindDirect(text, nodes, idx, regex)` -> first match in node body, skip nested classes (use for `items=`, `type=`, `id=`).
- `Owner(nodes, offset)`, `LineStarts(text)`.
- Edit pattern: collect edits `{Start, Length, Text}` -> apply descending offset with StringBuilder.

## Test recipes

Run from pwsh 7 terminal. Child must be clean Windows PowerShell (else PSModulePath leak -> "Get-FileHash not recognized"):

```
cmd /c "set PSModulePath=&& powershell -NoProfile -ExecutionPolicy Bypass -File <script.ps1> <args> > %TEMP%\out.txt 2>&1 < NUL"
```

- Prompts: feed input file (`< in.txt` with newlines) or use `-NoPrompt`.
- Never pipe live run through `Select-Object -First` (kill run).
- Sandbox: copy mission to `%TEMP%\gol_sbxN\M`, run step with `-MissionDir`, inspect.
- Sweep dry run: `Remove-ObsoleteMods.ps1 -TargetDir <sandbox> -ReportOnly -NoPrompt -LogFile <log>`.
- Validate sqm after any change: load `SqmParser.ps1`, for every node with `items=N` check children == `Item0..Item(N-1)`; check `Connections\Links` item0/item1 ids exist. Expect `badContainers=0 danglingSyncLinks=0`.
- Repair idempotent check: run Repair-MissionText twice -> 2nd = "Nothing to repair".
- Real missions for read-only reference: `...\Arma 3\Users\Oksman\missions\Framework-Version-3.0\` (BatchUpdates, Framework 4.0, ...). Copy, never edit.

## Known history (why code look like this)

- Mojibake: old Get-Content/Set-Content -> fixed with Read/Write-GolText + repair step.
- `oks_airstrike_bombcount` became `OKS_fnc_AirStrike_bombcount`: prefix rename -> fixed with word boundaries + repair step.
- DAPS remover broke `CO@38_Penetrate_Bypass_Secure` sqm (lone `;`, 126 wrong `items=`): remover deleted, repair step added.
- AltMun: banned as prefix AND suffix (e.g. `A3_Static_F_Destroyer_Ship_Gun_01_AltMun`).

## Done checklist for any change

1. ASCII-only .ps1. PS 5.1 compatible syntax.
2. Test on %TEMP% copy (both modes if relevant). Validate sqm.
3. Untouched healthy missions -> no change.
4. Update `HowToUse.txt` if user-visible behavior change.
5. Update this file if structure/rule change.
6. Commit message format (repo `.github/copilot-instructions.md`):

```
Title
+ [Updater] Added ...
~ [Updater] Changed ...
- [Updater] Removed ...
```
