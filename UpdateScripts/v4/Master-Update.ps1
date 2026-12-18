# Master-Update.ps1  (Framework 4)
# Full mission update. Copy v4\ into the mission root and run v4\run_update.bat.
#
#   Framework 3 mission -> MIGRATE: stage selected kits, remove FW3 files, copy the FW4
#                          template, restore kits, rewrite mission files, obsolete mod sweep
#   Framework 4 mission -> REFRESH: replace core template files, obsolete mod sweep
#
# User files (never replaced): CustomGear\, Description.ext*, mission.sqm, spawnList.sqf
#   (* Description.ext is replaced only when migrating from Framework 3)
#
# The template folder is asked once and saved to UpdateSettings.json next to this script,
# and also to the framework's own UpdateScripts\v4\ so new copies of v4 already know it.
# Every run writes v4\Logs\Update_<date>.log (+ .csv). Optionally (asked, default yes) the
# mission is backed up to <mission>.bak next to the mission folder (outside it, so it is never exported).
#
# BATCH: put v4\ next to the missions instead of inside one (e.g. missions\v4\). Every sister
# folder with a mission.sqm is then listed and updated one after another (each in its own
# process, with its own log). The backup question and the template are asked once.
param(
    [string]$MissionDir,                # set by batch mode; otherwise detected from the v4\ location
    [string]$TemplateDir,               # set by batch mode
    [ValidateSet('Ask', 'Yes', 'No')]
    [string]$Backup = 'Ask',
    [string]$LogFile,
    [switch]$NoPrompt                   # no plan confirmation / end menu (batch child run)
)

$ScriptDir = (Split-Path -Parent $MyInvocation.MyCommand.Definition).TrimEnd('\')
$BatchMode = $false
if ($MissionDir) {
    $MissionDir = (Resolve-Path -LiteralPath $MissionDir).ProviderPath
} else {
    $MissionDir = Split-Path -Parent $ScriptDir
    if (-not (Test-Path -LiteralPath (Join-Path $MissionDir 'mission.sqm')) -and (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $MissionDir) 'mission.sqm'))) {
        $MissionDir = Split-Path -Parent $MissionDir
    }
    # No mission around v4\ -> batch over the sister folders.
    if (-not (Test-Path -LiteralPath (Join-Path $MissionDir 'mission.sqm'))) {
        $MissionDir = Split-Path -Parent $ScriptDir
        $BatchMode = $true
    }
}
$MissionDir = $MissionDir.TrimEnd('\')
$MissionName = Split-Path -Leaf $MissionDir
$RunStamp = Get-Date -Format 'yyyyMMdd_HHmmss'
if ($LogFile) {
    $LogDir = Split-Path -Parent $LogFile
} else {
    $LogDir = Join-Path $ScriptDir 'Logs'
    $LogFile = Join-Path $LogDir $(if ($BatchMode) { "Batch_$RunStamp.log" } else { "Update_$RunStamp.log" })
}
$SettingsFile = Join-Path $ScriptDir 'UpdateSettings.json'
$V4InsideMission = ($ScriptDir + '\').StartsWith($MissionDir + '\', [System.StringComparison]::OrdinalIgnoreCase)

. (Join-Path $ScriptDir 'Common.ps1')
$global:GolUpdate.Actions.Clear()
$global:GolUpdate.Mission = $MissionName

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
function Get-FrameworkVersion([string]$Dir) {
    $file = Join-Path $Dir 'version.hpp'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $null }
    $text = Get-Content -LiteralPath $file -Raw
    $parts = foreach ($n in 'MAJOR', 'MINOR', 'PATCHLVL', 'BUILD') {
        if ($text -match "#define\s+FRAMEWORK_$n\s+(\d+)") { $Matches[1] } else { '?' }
    }
    if ($parts[0] -eq '?') { return $null }
    [pscustomobject]@{ Major = [int]$parts[0]; Text = ($parts -join '.') }
}

# Returns $null when $Dir is a usable Framework 4 template, otherwise the reason.
function Test-Template([string]$Dir) {
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return 'folder not found' }
    foreach ($required in 'Gear', 'CustomGear', 'Description.ext', 'init.sqf', 'version.hpp') {
        if (-not (Test-Path -LiteralPath (Join-Path $Dir $required))) { return "missing $required" }
    }
    $version = Get-FrameworkVersion $Dir
    if (-not $version -or $version.Major -lt 4) { return 'version.hpp is not Framework 4' }
    if ((Resolve-Path -LiteralPath $Dir).ProviderPath.TrimEnd('\') -eq $MissionDir) { return 'that is the mission being updated' }
    return $null
}

# Suggests GOL_FRAMEWORK_2021\GOL_Framework_2021.VR when it sits next to the mission or a parent.
function Find-Template {
    $dir = $MissionDir
    for ($i = 0; $i -lt 5 -and $dir; $i++) {
        foreach ($candidate in (Join-Path $dir 'GOL_FRAMEWORK_2021\GOL_Framework_2021.VR'), (Join-Path $dir 'GOL_Framework_2021.VR')) {
            if (-not (Test-Template $candidate)) { return $candidate }
        }
        $dir = Split-Path -Parent $dir
    }
    return $null
}

function Read-TemplatePath([string]$Default) {
    while ($true) {
        Write-Host ''
        Write-Host 'Where is the Framework 4 template mission? (folder with Gear\, CustomGear\, Description.ext, init.sqf, version.hpp)'
        Write-Host 'Example: ...\missions\GOL_FRAMEWORK_2021\GOL_Framework_2021.VR    [Q] Quit' -ForegroundColor DarkGray
        $answer = (Read-Host $(if ($Default) { "Template folder [$Default]" } else { 'Template folder' })).Trim().Trim('"')
        if ($answer -match '^[Qq]$') { Write-Log 'Aborted by user.'; exit 0 }
        if (-not $answer) { $answer = $Default }
        if (-not $answer) { continue }
        $problem = Test-Template $answer
        if (-not $problem) { return (Resolve-Path -LiteralPath $answer).ProviderPath.TrimEnd('\') }
        Write-Host "  Not a Framework 4 template: $problem" -ForegroundColor Red
    }
}

function Save-Settings([string]$Template) {
    $json = [pscustomobject]@{ TemplateDir = $Template; SavedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') } | ConvertTo-Json
    $targets = @($SettingsFile)
    $sourceV4 = Join-Path (Split-Path -Parent $Template) 'UpdateScripts\v4'
    if ((Test-Path -LiteralPath $sourceV4 -PathType Container) -and $sourceV4.TrimEnd('\') -ne $ScriptDir) {
        $targets += Join-Path $sourceV4 'UpdateSettings.json'
    }
    foreach ($target in $targets) {
        try {
            Set-Content -LiteralPath $target -Value $json -Encoding UTF8 -ErrorAction Stop
            Write-Action 'SETTINGS' 'Template folder saved' $target
        } catch {
            Write-Action 'WARN' 'Could not save settings' "$target - $($_.Exception.Message)"
        }
    }
}

function Invoke-Step([string]$Script, [hashtable]$Arguments) {
    & (Join-Path $ScriptDir $Script) @Arguments
}

# Returns $null when $Dir holds a usable (text) mission.sqm, otherwise the reason.
function Test-MissionSqm([string]$Dir) {
    $sqm = Join-Path $Dir 'mission.sqm'
    if (-not (Test-Path -LiteralPath $sqm -PathType Leaf)) { return 'no mission.sqm' }
    $head = [byte[]]::new(4)
    $stream = [System.IO.File]::OpenRead($sqm)
    try { [void]$stream.Read($head, 0, 4) } finally { $stream.Dispose() }
    if ([System.Text.Encoding]::ASCII.GetString($head) -eq "`0raP") { return 'mission.sqm is binarized' }
    return $null
}

function Read-BackupChoice([string]$Where) {
    if ($Backup -eq 'Yes') { return $true }
    if ($Backup -eq 'No') { return $false }
    Write-Host ''
    Write-Host 'Make a backup copy of the mission next to the mission folder?'
    Write-Host "  $Where" -ForegroundColor DarkGray
    return (Read-Host 'Backup [Y/n]').Trim() -notmatch '^[Nn]'
}

# ---------------------------------------------------------------------------
# Checks + settings
# ---------------------------------------------------------------------------
if (-not $BatchMode) {
    $problem = Test-MissionSqm $MissionDir
    if ($problem -eq 'no mission.sqm') {
        Write-Host "No mission.sqm found in $MissionDir" -ForegroundColor Red
        Write-Host 'Copy the v4 folder into the ROOT of the mission you want to update, or next to the missions to update them all.' -ForegroundColor Red
        exit 1
    }
    if ($problem) {
        Write-Host 'mission.sqm is binarized. Open the mission in 3DEN, untick "Binarize the Scenario File" in Attributes > General, save, and run again.' -ForegroundColor Red
        exit 1
    }
}

New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
$global:GolUpdate.LogPath = $LogFile

$templateNote = ''
if ($TemplateDir) {
    $problem = Test-Template $TemplateDir
    if ($problem) { Write-Action 'ERROR' 'Template folder not usable' "$TemplateDir - $problem"; exit 1 }
    $TemplateDir = (Resolve-Path -LiteralPath $TemplateDir).ProviderPath.TrimEnd('\')
    $templateNote = '(from batch)'
} elseif (Test-Path -LiteralPath $SettingsFile) {
    try { $TemplateDir = (Get-Content -LiteralPath $SettingsFile -Raw | ConvertFrom-Json).TemplateDir } catch { $TemplateDir = $null }
    $problem = if ($TemplateDir) { Test-Template $TemplateDir } else { 'empty' }
    if ($problem) {
        Write-Host "Saved template folder can't be used ($problem): $TemplateDir" -ForegroundColor Yellow
        $TemplateDir = $null
    } else {
        $templateNote = '(saved setting)'
    }
}
if (-not $TemplateDir) {
    if ($NoPrompt) { Write-Action 'ERROR' 'No usable template folder' 'run once without -NoPrompt to set it'; exit 1 }
    $TemplateDir = Read-TemplatePath (Find-Template)
    Save-Settings $TemplateDir
    $templateNote = '(just saved)'
}

# ---------------------------------------------------------------------------
# Batch: update every sister mission folder, each in its own process
# ---------------------------------------------------------------------------
if ($BatchMode) {
    $global:GolUpdate.Mission = 'Batch'
    $missions = @(foreach ($dir in (Get-ChildItem -LiteralPath $MissionDir -Directory | Sort-Object Name)) {
            if ($dir.Name -like '*.bak') { continue }
            if (-not (Test-Path -LiteralPath (Join-Path $dir.FullName 'mission.sqm') -PathType Leaf)) { continue }
            if ($dir.FullName.TrimEnd('\') -eq $TemplateDir) { continue }
            $problem = Test-MissionSqm $dir.FullName
            $version = Get-FrameworkVersion $dir.FullName
            [pscustomobject]@{
                Dir      = $dir.FullName
                Name     = $dir.Name
                Mode     = if ($version -and $version.Major -ge 4) { "Refresh (FW $($version.Text))" } else { 'Migrate (FW3)' }
                Problem  = $problem
                Selected = -not $problem
            }
        })
    if (-not $missions.Count) {
        Write-Host "No mission folders (with a mission.sqm) found next to v4\ in $MissionDir" -ForegroundColor Red
        Write-Host 'Put v4\ INSIDE a mission to update one, or NEXT TO the missions to update them all.' -ForegroundColor Red
        exit 1
    }

    $MakeBackup = Read-BackupChoice (Join-Path $MissionDir '<mission>.bak')

    function Show-BatchPlan {
        $templateVersion = Get-FrameworkVersion $TemplateDir
        Write-Log '===================================================================='
        Write-Log ' GOL Framework 4 - Batch mission update' 'Cyan'
        Write-Log '===================================================================='
        Write-Log "Folder       : $MissionDir"
        Write-Log "Template     : $TemplateDir  (Framework $($templateVersion.Text)) $templateNote"
        Write-Log ("Backup       : {0}" -f $(if ($MakeBackup) { '<mission>.bak next to each mission' } else { 'none (skipped by user)' })) $(if ($MakeBackup) { 'Gray' } else { 'Yellow' })
        Write-Log "Log          : $LogFile"
        Write-Log ''
        Write-Log 'Missions ([x] = will be updated):'
        for ($i = 0; $i -lt $missions.Count; $i++) {
            $m = $missions[$i]
            $mark = if ($m.Selected) { 'x' } else { ' ' }
            $info = if ($m.Problem) { "SKIPPED: $($m.Problem)" } else { $m.Mode }
            Write-Log ('  {0,2}. [{1}] {2,-45} {3}' -f ($i + 1), $mark, $m.Name, $info) $(if ($m.Problem) { 'Yellow' } else { 'Gray' })
        }
    }

    Show-BatchPlan
    while ($true) {
        $count = @($missions | Where-Object Selected).Count
        Write-Host ''
        Write-Host "[Enter] Start ($count selected)   [2,5] Toggle missions   [A] All   [N] None   [C] Change template   [Q] Quit"
        $choice = (Read-Host 'Choose').Trim()
        if ($choice -match '^[Qq]$') { Write-Log 'Aborted by user.'; exit 0 }
        if (-not $choice) {
            if ($count) { break }
            Write-Host 'No missions selected.' -ForegroundColor Yellow
            continue
        }
        if ($choice -match '^[Cc]$') {
            $TemplateDir = Read-TemplatePath $TemplateDir
            Save-Settings $TemplateDir
            $templateNote = '(just saved)'
        } elseif ($choice -match '^[Aa]$') {
            foreach ($m in $missions) { $m.Selected = -not $m.Problem }
        } elseif ($choice -match '^[Nn]$') {
            foreach ($m in $missions) { $m.Selected = $false }
        } else {
            foreach ($token in ($choice -split '[,\s]+' | Where-Object { $_ })) {
                $n = 0
                if (-not [int]::TryParse($token, [ref]$n) -or $n -lt 1 -or $n -gt $missions.Count) { Write-Host "  Unknown: $token" -ForegroundColor Red; continue }
                $m = $missions[$n - 1]
                if ($m.Problem) { Write-Host "  $($m.Name) can't be updated: $($m.Problem)" -ForegroundColor Yellow; continue }
                $m.Selected = -not $m.Selected
            }
        }
        Write-Host ''
        Show-BatchPlan
    }

    $selected = @($missions | Where-Object Selected)
    $results = [System.Collections.Generic.List[object]]::new()
    $self = Join-Path $ScriptDir 'Master-Update.ps1'
    for ($i = 0; $i -lt $selected.Count; $i++) {
        $m = $selected[$i]
        Write-Log ''
        Write-Log ('######## Mission {0}/{1}: {2} ########' -f ($i + 1), $selected.Count, $m.Name) 'Cyan'
        $childLog = Join-Path $LogDir ('Update_{0}_{1}.log' -f $RunStamp, ($m.Name -replace '[^\w@.\-]', '_'))
        & "$PSHOME\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $self -MissionDir $m.Dir -TemplateDir $TemplateDir `
            -Backup $(if ($MakeBackup) { 'Yes' } else { 'No' }) -NoPrompt -LogFile $childLog
        $code = $LASTEXITCODE
        $childCsv = [System.IO.Path]::ChangeExtension($childLog, '.csv')
        $rows = if (Test-Path -LiteralPath $childCsv) { @(Import-Csv -LiteralPath $childCsv -UseCulture) } else { @() }
        $errors = @($rows | Where-Object Action -EQ 'ERROR').Count
        $warnings = @($rows | Where-Object { $_.Action -in 'WARN', 'SKIP' }).Count
        if ($code -and -not $errors) { $errors = 1 }
        $results.Add([pscustomobject]@{
                Mission  = $m.Name
                Mode     = $m.Mode
                Errors   = $errors
                Warnings = $warnings
                Status   = if ($errors) { 'ERRORS' } elseif ($warnings) { 'warnings' } else { 'ok' }
                Log      = Split-Path -Leaf $childLog
            })
    }
    foreach ($m in ($missions | Where-Object Problem)) {
        $results.Add([pscustomobject]@{ Mission = $m.Name; Mode = $m.Mode; Errors = 0; Warnings = 0; Status = "skipped: $($m.Problem)"; Log = '' })
    }

    Write-Log ''
    Write-Log '=== Batch summary ===' 'Cyan'
    $table = $results | Format-Table -AutoSize | Out-String -Width 300
    foreach ($line in ($table -split "`r?`n")) { if ($line.Trim()) { Write-Log $line } }
    $failed = @($results | Where-Object Status -EQ 'ERRORS').Count
    Write-Log ("Missions     : {0} updated, {1} with errors, {2} skipped" -f ($selected.Count - $failed), $failed, ($results.Count - $selected.Count)) $(if ($failed) { 'Red' } else { 'Gray' })
    $BatchCsv = [System.IO.Path]::ChangeExtension($LogFile, '.csv')
    $results | Export-Csv -LiteralPath $BatchCsv -NoTypeInformation -Encoding UTF8 -UseCulture
    Write-Log "Log          : $LogFile"
    Write-Log "CSV (Excel)  : $BatchCsv"
    Write-Log ''
    Write-Log 'Next: open each updated mission in 3DEN and save once (after a FW3 migration also run Configure Mission).' 'White'

    Write-Host ''
    Write-Host '[F] Open Logs folder   [C] Open batch CSV   [Enter] Exit'
    switch -Regex (Read-Host 'Choose') {
        '^[Ff]$' { Invoke-Item -LiteralPath $LogDir }
        '^[Cc]$' { Invoke-Item -LiteralPath $BatchCsv }
    }
    exit $(if ($failed) { 1 } else { 0 })
}

# ---------------------------------------------------------------------------
# Single mission
# ---------------------------------------------------------------------------
$missionVersion = Get-FrameworkVersion $MissionDir
$Mode = if ($missionVersion -and $missionVersion.Major -ge 4) { 'Refresh' } else { 'Migrate' }

$parentDir = Split-Path -Parent $MissionDir
$BackupDir = Join-Path $parentDir "$MissionName.bak"
if (Test-Path -LiteralPath $BackupDir) { $BackupDir = Join-Path $parentDir "$MissionName.$RunStamp.bak" }

$MakeBackup = Read-BackupChoice $BackupDir
$BackupText = if ($MakeBackup) { $BackupDir } else { 'none (skipped by user)' }

# ---------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------
$Fw3Files = @('Description.ext', 'missionSettings.sqf', 'initPlayerLocal.sqf', 'script_Component.hpp',
    'PlatoonRoster.jpg', 'onPlayerRespawn.sqf', 'version.hpp', 'CurrentAddonOptionsImportSettings.txt')
$UnusedFiles = @('CurrentAddonOptionsImportSettings.txt')

$backupStep = @{ Title = "Back up mission to $(Split-Path -Leaf $BackupDir)"; Critical = $true; Run = {
        New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null
        foreach ($child in Get-ChildItem -LiteralPath $MissionDir -Force) {
            # Skip the folder that holds this updater (v4\) - it is not part of the mission.
            if (($ScriptDir + '\').StartsWith($child.FullName.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            Copy-Item -LiteralPath $child.FullName -Destination $BackupDir -Recurse -Force -ErrorAction Stop
        }
        $count = @(Get-ChildItem -LiteralPath $BackupDir -Recurse -File -Force).Count
        Write-Action 'BACKUP' $BackupDir "$count file(s) copied (updater folder excluded)"
    }
}
$encodingStep = @{ Title = 'Repair text damaged by older updaters (special characters, renamed settings)'; Run = { Invoke-Step 'Repair-MissionText.ps1' @{ MissionDir = $MissionDir; LogFile = $LogFile } } }
$legacyStep = @{ Title = 'Convert legacy objects (flags, crates, helipads, HCs, triggers)'; Run = { Invoke-Step 'Convert-LegacyObjects.ps1' @{ MissionDir = $MissionDir; LogFile = $LogFile } } }
$gearStep = @{ Title = 'Replace banned gear in CustomGear kits (HLC)'; Run = { Invoke-Step 'Convert-BannedGear.ps1' @{ MissionDir = $MissionDir; LogFile = $LogFile } } }
$sweepStep = @{ Title = 'Obsolete mod sweep (v4\ObsoleteMods)'; Run = {
        $sweep = Join-Path $ScriptDir 'ObsoleteMods\Remove-ObsoleteMods.ps1'
        if (-not (Test-Path -LiteralPath $sweep)) { Write-Action 'WARN' 'ObsoleteMods\ not found - sweep skipped'; return }
        $sweepName = Split-Path -Leaf $LogFile
        $sweepName = if ($sweepName -match '^Update_') { $sweepName -replace '^Update_', 'ObsoleteMods_' } else { 'ObsoleteMods_' + $sweepName }
        $sweepLog = Join-Path $LogDir $sweepName
        & $sweep -TargetDir $MissionDir -NoPrompt -LogFile $sweepLog
        $sweepExit = $LASTEXITCODE
        # Fold the sweep's own CSV into this run's summary (one line per changed file).
        $sweepCsv = [System.IO.Path]::ChangeExtension($sweepLog, '.csv')
        if (Test-Path -LiteralPath $sweepCsv) {
            $rows = @(Import-Csv -LiteralPath $sweepCsv -UseCulture)
            foreach ($group in ($rows | Where-Object { $_.Action -notin 'SAVED', 'MANUAL', 'SKIP', 'ERROR' } | Group-Object File)) {
                Write-Action 'UPDATE' $group.Name ('{0} obsolete mod change(s)' -f $group.Count)
            }
            $manual = @($rows | Where-Object Action -EQ 'MANUAL').Count
            if ($manual) { Write-Action 'WARN' "$manual obsolete reference(s) need a manual check" $sweepLog }
        }
        if ($sweepExit) { Write-Action 'ERROR' 'Obsolete mod sweep finished with errors' $sweepLog }
        else { Write-Log "  Sweep log: $sweepLog" }
    }
}
$initStep = @{ Title = 'Check init.sqf (keep mission code / replace old framework init)'; Run = {
        Invoke-Step 'Update-InitSqf.ps1' @{ MissionDir = $MissionDir; TemplateDir = $TemplateDir; BackupDir = $(if ($MakeBackup) { $BackupDir } else { '' }); LogFile = $LogFile }
    }
}

$Steps = if ($Mode -eq 'Migrate') {
    if ($MakeBackup) { $backupStep }
    @{ Title = 'Stage selected FW3 gear kits'; Run = { Invoke-Step 'Backup-SelectedGear.ps1' @{ MissionDir = $MissionDir; LogFile = $LogFile } } }
    @{ Title = 'Remove FW3 folders'; Run = { Invoke-Step 'Clean-Folders.ps1' @{ MissionDir = $MissionDir; FoldersToDelete = @('Core', 'Modules', 'Gear', 'Scripts'); LogFile = $LogFile } } }
    @{ Title = 'Remove FW3 files'; Run = { Invoke-Step 'Clean-Files.ps1' @{ MissionDir = $MissionDir; FilesToDelete = $Fw3Files; LogFile = $LogFile } } }
    @{ Title = 'Copy FW4 template files'; Run = { Invoke-Step 'Copy-TemplateFiles.ps1' @{ MissionDir = $MissionDir; TemplateDir = $TemplateDir; Mode = 'Migrate'; LogFile = $LogFile } } }
    $initStep
    @{ Title = 'Restore selected kits into CustomGear'; Run = { Invoke-Step 'Restore-SelectedGear.ps1' @{ MissionDir = $MissionDir; LogFile = $LogFile } } }
    # Before Process-MissionFiles: it strips the PlatoonRoster texture that identifies roster billboards.
    $legacyStep
    @{ Title = 'Update mission.sqm, spawnList.sqf, init.sqf, Description.ext'; Run = { Invoke-Step 'Process-MissionFiles.ps1' @{ MissionDir = $MissionDir; LogFile = $LogFile } } }
    $encodingStep
    $gearStep
    $sweepStep
} else {
    if ($MakeBackup) { $backupStep }
    @{ Title = 'Remove unused files'; Run = { Invoke-Step 'Clean-Files.ps1' @{ MissionDir = $MissionDir; FilesToDelete = $UnusedFiles; KeepLoadImages = $true; LogFile = $LogFile } } }
    @{ Title = 'Refresh core template files'; Run = { Invoke-Step 'Copy-TemplateFiles.ps1' @{ MissionDir = $MissionDir; TemplateDir = $TemplateDir; Mode = 'Refresh'; LogFile = $LogFile } } }
    $initStep
    $encodingStep
    $gearStep
    $legacyStep
    $sweepStep
}

# ---------------------------------------------------------------------------
# Plan + confirmation
# ---------------------------------------------------------------------------
function Show-Plan {
    $templateVersion = Get-FrameworkVersion $TemplateDir
    Write-Log '===================================================================='
    Write-Log ' GOL Framework 4 - Mission update' 'Cyan'
    Write-Log '===================================================================='
    Write-Log "Mission      : $MissionName"
    Write-Log "Path         : $MissionDir"
    if ($Mode -eq 'Migrate') {
        Write-Log 'Detected     : Framework 3 (no FW4 version.hpp)  ->  FULL MIGRATION' 'White'
    } else {
        Write-Log "Detected     : Framework $($missionVersion.Text)  ->  REFRESH (core files + obsolete mods)" 'White'
    }
    Write-Log "Template     : $TemplateDir  (Framework $($templateVersion.Text)) $templateNote"
    Write-Log "Backup       : $BackupText" $(if ($MakeBackup) { 'Gray' } else { 'Yellow' })
    Write-Log "Log          : $LogFile"
    Write-Log ''
    Write-Log 'Steps:'
    for ($i = 0; $i -lt $Steps.Count; $i++) { Write-Log ('  {0}. {1}' -f ($i + 1), $Steps[$i].Title) }
    Write-Log ''
    if ($Mode -eq 'Migrate') {
        Write-Log 'Deleted      : Core\ Modules\ Gear\ Scripts\, FW3 root files, loadimage.jpg, CurrentAddonOptionsImportSettings.txt'
        Write-Log 'Replaced     : Gear\, version.hpp, Description.ext (from template)'
        Write-Log 'Kept         : CustomGear\ (selected FW3 kits go into CUSTOM-W/E/I), spawnList.sqf, mission.sqm (updated in place)'
    } else {
        Write-Log 'Replaced     : core template files (Gear\, version.hpp, ...)'
        Write-Log 'Kept         : CustomGear\ (missing template files are added), Description.ext, spawnList.sqf, mission.sqm'
    }
    Write-Log ('init.sqf     : kept if it has the "Initialization script for FW." header, otherwise replaced (original in {0})' -f $(if ($MakeBackup) { 'backup' } else { 'v4\Logs' }))
}

Show-Plan
while (-not $NoPrompt) {
    Write-Host ''
    Write-Host '[Enter] Start   [C] Change template folder   [Q] Quit'
    $choice = Read-Host 'Choose'
    if ($choice -match '^[Qq]$') { Write-Log 'Aborted by user.'; exit 0 }
    if ($choice -match '^[Cc]$') {
        $TemplateDir = Read-TemplatePath $TemplateDir
        Save-Settings $TemplateDir
        $templateNote = '(just saved)'
        Write-Host ''
        Show-Plan
        continue
    }
    if (-not $choice.Trim()) { break }
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------
$StepResults = [System.Collections.Generic.List[object]]::new()
$aborted = $false
for ($i = 0; $i -lt $Steps.Count; $i++) {
    $step = $Steps[$i]
    if ($aborted) {
        $StepResults.Add([pscustomobject]@{ Step = $i + 1; Title = $step.Title; Changes = 0; Status = 'not run' })
        continue
    }
    Write-Step ($i + 1) $Steps.Count $step.Title
    $before = $global:GolUpdate.Actions.Count
    try {
        & $step.Run
    } catch {
        Write-Action 'ERROR' "$($step.Title) failed" $_.Exception.Message
    }
    $mine = @($global:GolUpdate.Actions | Select-Object -Skip $before)
    $errors = @($mine | Where-Object Action -EQ 'ERROR').Count
    $warnings = @($mine | Where-Object { $_.Action -in 'WARN', 'SKIP' }).Count
    $changes = @($mine | Where-Object { $_.Action -notin 'ERROR', 'WARN', 'SKIP', 'KEEP' }).Count
    $status = if ($errors) { "ERRORS ($errors)" } elseif ($warnings) { "warnings ($warnings)" } else { 'ok' }
    $StepResults.Add([pscustomobject]@{ Step = $i + 1; Title = $step.Title; Changes = $changes; Status = $status })
    if ($errors -and $step.Critical) {
        Write-Log 'Backup failed - stopping before anything is deleted.' 'Red'
        $aborted = $true
    }
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
$all = $global:GolUpdate.Actions
$errorCount = @($all | Where-Object Action -EQ 'ERROR').Count
$warnCount = @($all | Where-Object { $_.Action -in 'WARN', 'SKIP' }).Count
Write-Log ''
Write-Log '=== Summary ===' 'Cyan'
$table = $StepResults | Format-Table -AutoSize | Out-String -Width 300
foreach ($line in ($table -split "`r?`n")) { if ($line.Trim()) { Write-Log $line } }
$counts = ($all | Group-Object Action | Sort-Object Name | ForEach-Object { '{0} {1}' -f $_.Name, $_.Count }) -join ', '
Write-Log "Actions      : $counts"
Write-Log ("Warnings     : {0}" -f $warnCount) $(if ($warnCount) { 'Yellow' } else { 'Gray' })
Write-Log ("Errors       : {0}" -f $errorCount) $(if ($errorCount) { 'Red' } else { 'Gray' })
Write-Log "Backup       : $BackupText"
Write-Log "Log          : $LogFile"
$CsvFile = [System.IO.Path]::ChangeExtension($LogFile, '.csv')
if ($all.Count) {
    $all | Export-Csv -LiteralPath $CsvFile -NoTypeInformation -Encoding UTF8 -UseCulture
    Write-Log "CSV (Excel)  : $CsvFile"
}
Write-Log ''
if ($aborted) {
    Write-Log 'Nothing was changed. Fix the backup problem above and run again.' 'Red'
} else {
    if ($Mode -eq 'Migrate') {
        Write-Log 'Next: open the mission in 3DEN, save once and run Configure Mission (GW validation).' 'White'
    } else {
        Write-Log 'Next: open the mission in 3DEN and save once.' 'White'
    }
    if ($V4InsideMission) {
        Write-Log 'Delete the v4\ folder from the mission before exporting (copy v4\Logs out first to keep them).' 'White'
    }
}

if (-not $NoPrompt) {
    Write-Host ''
    Write-Host '[L] Open log   [C] Open CSV   [F] Open Logs folder   [Enter] Exit'
    switch -Regex (Read-Host 'Choose') {
        '^[Ll]$' { Invoke-Item -LiteralPath $LogFile }
        '^[Cc]$' { if (Test-Path -LiteralPath $CsvFile) { Invoke-Item -LiteralPath $CsvFile } else { Write-Host 'No CSV (nothing was logged).' } }
        '^[Ff]$' { Invoke-Item -LiteralPath $LogDir }
    }
}
exit $(if ($errorCount) { 1 } else { 0 })
