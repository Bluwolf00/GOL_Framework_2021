# Restore-SelectedGear.ps1  (Framework 3.1 -> Framework 4)
# Restores the staged legacy faction kits over the FW4 CUSTOM faction files.
param(
    [string]$MissionDir,
    [string]$LogFile
)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
if ($MissionDir) {
    $MissionDir = (Resolve-Path -LiteralPath $MissionDir).Path
} else {
    $MissionDir = Split-Path -Parent $ScriptDir
    if (-not (Test-Path -LiteralPath (Join-Path $MissionDir "mission.sqm")) -and (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $MissionDir) "mission.sqm"))) {
        $MissionDir = Split-Path -Parent $MissionDir
    }
}
$stagingDirectory = Join-Path $ScriptDir "SelectedGearBackups"
$customGearDirectory = Join-Path $MissionDir "CustomGear"

. (Join-Path $ScriptDir 'Common.ps1')

function Set-GearFactionSetting {
    param(
        [string]$MissionContent,
        [string]$SettingName,
        [string]$FactionName
    )

    # CBA stores setting names and values in parallel ItemN arrays. Locate the
    # ItemN for the setting name, then update Item0 in its corresponding value.
    $settingPattern = '(?is)class\s+Item(?<Index>\d+)\s*\{\s*class\s+data\s*\{\s*singleType\s*=\s*"STRING"\s*;\s*value\s*=\s*"' + [regex]::Escape($SettingName) + '"\s*;\s*\}\s*;\s*\}'
    $settingMatch = [regex]::Match($MissionContent, $settingPattern)
    if (-not $settingMatch.Success) {
        return @{ Content = $MissionContent; Updated = $false }
    }

    $itemIndex = $settingMatch.Groups['Index'].Value
    $valuePattern = '(?is)(class\s+Item' + $itemIndex + '\s*\{\s*class\s+data\s*\{\s*singleType\s*=\s*"ARRAY"\s*;\s*class\s+value\s*\{\s*items\s*=\s*2\s*;\s*class\s+Item0\s*\{\s*class\s+data\s*\{\s*singleType\s*=\s*"STRING"\s*;\s*value\s*=\s*")[^"]+(")'
    $valueMatch = [regex]::Match($MissionContent, $valuePattern)
    if (-not $valueMatch.Success) {
        return @{ Content = $MissionContent; Updated = $false }
    }

    return @{
        Content = [regex]::Replace($MissionContent, $valuePattern, ('${1}' + $FactionName + '${2}'), 1)
        Updated = $true
    }
}

function Convert-LegacyTfarRadioGuards {
    param([string]$Content)

    # FW3 kits use GVARMAIN(mod_TFAR), which is not defined by FW4's Gear
    # runtime. The selected kit is only restored when it is intentionally used,
    # so retain its configured radio assignment without the obsolete guard.
    return [regex]::Replace(
        $Content,
        '(?ms)^\s*if\s*\(\s*GVARMAIN\(mod_TFAR\)\s*\)\s*then\s*\{\s*\r?\n(?<assignment>\s*_backpackRadio\s*=\s*.+?;\s*)\r?\n\s*\};',
        '${assignment}'
    )
}

if (-not (Test-Path -LiteralPath $stagingDirectory -PathType Container)) {
    Log-Message "Selected-kit restore skipped: no staged legacy kits were found."
    return
}

if (-not (Test-Path -LiteralPath $customGearDirectory -PathType Container)) {
    Log-Message "Selected-kit restore failed: CustomGear directory was not copied from the FW4 template."
    return
}

$missionSqmPath = Join-Path $MissionDir "mission.sqm"
$missionFile = if (Test-Path -LiteralPath $missionSqmPath -PathType Leaf) { Read-GolText $missionSqmPath } else { $null }
$missionContent = if ($missionFile) { $missionFile.Text } else { $null }
$missionSqmChanged = $false
$restores = @(
    @{ File = "CUSTOM-W.sqf"; Setting = "gw_gear_blufor"; Faction = "CUSTOM-W" },
    @{ File = "CUSTOM-E.sqf"; Setting = "gw_gear_opfor"; Faction = "CUSTOM-E" },
    @{ File = "CUSTOM-I.sqf"; Setting = "gw_gear_independent"; Faction = "CUSTOM-I" }
)

foreach ($restore in $restores) {
    $fileName = $restore.File
    $sourcePath = Join-Path $stagingDirectory $fileName
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        continue
    }

    try {
        $destinationPath = Join-Path $customGearDirectory $fileName
        Copy-Item -LiteralPath $sourcePath -Destination $destinationPath -Force -ErrorAction Stop
        $gearFile = Read-GolText $destinationPath
        $gearContent = $gearFile.Text
        $normalizedGearContent = Convert-LegacyTfarRadioGuards $gearContent
        if ($normalizedGearContent -ne $gearContent) {
            Write-GolText $destinationPath $normalizedGearContent $gearFile.Bom
            Log-Message "Applied custom-kit compatibility cleanup to CustomGear\$fileName."
        }
        Write-Action 'RESTORE' "CustomGear\$fileName" 'selected FW3 kit'

        if ($null -eq $missionContent) {
            Log-Message "Gear addon option was not updated: mission.sqm was not found."
            continue
        }

        $result = Set-GearFactionSetting -MissionContent $missionContent -SettingName $restore.Setting -FactionName $restore.Faction
        $missionContent = $result.Content
        if ($result.Updated) {
            $missionSqmChanged = $true
            Write-Action 'UPDATE' "$($restore.Setting) = $($restore.Faction)" 'mission.sqm'
        } else {
            Log-Message "Gear addon option warning: could not update $($restore.Setting) in mission.sqm."
        }
    } catch {
        Log-Message "Selected-kit restore failed for CustomGear\${fileName}: $($_.Exception.Message)"
    }
}

# Banned gear (HLC) in the restored kits is replaced later by Convert-BannedGear.ps1
# (weapon + matching magazines, see GearReplacements.psd1).

if ($missionSqmChanged) {
    try {
        Write-GolText $missionSqmPath $missionContent $missionFile.Bom
        Log-Message "Saved updated GW Gear addon options to mission.sqm."
    } catch {
        Log-Message "Failed to save updated GW Gear addon options: $($_.Exception.Message)"
    }
}

Remove-Item -LiteralPath $stagingDirectory -Recurse -Force
Log-Message "Removed temporary selected-kit backup directory."