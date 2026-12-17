# Repair-MissionText.ps1  (Framework 4)
# Undoes damage done by older updater versions. Runs on every update and only
# changes files that need it:
#   - broken special characters (mojibake, e.g. a trademark sign shown as 3-6
#     garbage characters): UTF-8 files were read as ANSI and got worse on every run.
#   - names hit by the old OKS_X -> OKS_fnc_X rename although they were only
#     prefixed with it, e.g. CBA setting 'oks_airstrike_bombcount' became
#     'OKS_fnc_AirStrike_bombcount'.
#   - lone ';' lines and wrong items= counts / ItemN names in mission.sqm left
#     by the old DAPS module remover.
param(
    [string]$LogFile,
    [string]$MissionDir
)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$MissionDir = (Resolve-Path -LiteralPath $MissionDir).Path

. (Join-Path $ScriptDir 'Common.ps1')
. (Join-Path $ScriptDir 'ObsoleteMods\SqmParser.ps1')

# Base names of the OKS_X -> OKS_fnc_X renames in Process-MissionFiles.ps1.
$renamedBases = @('Evacuate_HVT', 'ArtyFire', 'AI_Battle', 'AirSpawn', 'AirStrike', 'AirCargoDrop', 'Helicopter_Attack',
    'Populate_StaticWeapons', 'Lambs_SpawnGroup', 'Mechanized_Spawn', 'Attack_SpawnGroup', 'Radar', 'Destroy_Barricade',
    'Destroy_Houses', 'PowerGenerator', 'IR_AA', 'DeleteDeadAndObjects', 'Destroy_Task', 'Deliver_Supplies', 'Lambs_Spawner',
    'CreateZone', 'Patrol_Spawn', 'ClearImmediateArea', 'AddVehicleCrew', 'Defuse_Explosive', 'Convoy_Spawn', 'SAM',
    'CreateObjectives', 'Rescue_Friendly', 'Convoy_Reinforce', 'Surrender', 'Civilians', 'Retexture')
# Real OKS_GOL_Misc functions that look like a damaged name - never touch these.
$realFunctions = @('oks_fnc_destroy_barricade_action', 'oks_fnc_sam_fired')
$renamePattern = '(?i)(?<!\w)OKS_fnc_(' + (($renamedBases | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')_(\w+)'

function Repair-RenamedNames {
    param([string]$Text)
    $hits = [ref]0
    $Text = [regex]::Replace($Text, $renamePattern, [System.Text.RegularExpressions.MatchEvaluator]{
            param($m)
            if ($realFunctions -contains $m.Value.ToLowerInvariant()) { return $m.Value }
            $hits.Value++
            return ('OKS_{0}_{1}' -f $m.Groups[1].Value, $m.Groups[2].Value).ToLowerInvariant()
        })
    [pscustomobject]@{ Text = $Text; Count = $hits.Value }
}

# Every class with items=N must have exactly the children Item0..Item(N-1).
# Fixes counts and names that do not match the real children.
function Repair-ItemCounts {
    param([string]$Text)
    $rxItems = [regex]'\bitems\s*=\s*(\d+)\s*;'
    $nodes = [GolSqm.Parser]::Parse($Text)
    $edits = [System.Collections.Generic.List[object]]::new()
    $fixed = 0
    for ($i = 0; $i -lt $nodes.Count; $i++) {
        $m = [GolSqm.Parser]::FindDirect($Text, $nodes, $i, $rxItems)
        if (-not $m) { continue }
        $k = 0; $wrong = $false
        foreach ($c in $nodes[$i].Children) {
            $ch = $nodes[$c]
            if ($ch.Name -notmatch '^Item\d+$') { continue }
            if ($ch.Name -cne "Item$k") { $edits.Add(@{ S = $ch.NameStart; L = $ch.Name.Length; T = "Item$k" }); $wrong = $true }
            $k++
        }
        if ($m.Groups[1].Value -ne [string]$k) { $edits.Add(@{ S = $m.Groups[1].Index; L = $m.Groups[1].Length; T = [string]$k }); $wrong = $true }
        if ($wrong) { $fixed++ }
    }
    if ($fixed -eq 0) { return [pscustomobject]@{ Text = $Text; Count = 0 } }
    $sb = [System.Text.StringBuilder]::new($Text)
    foreach ($e in ($edits | Sort-Object { $_.S } -Descending)) { [void]$sb.Remove($e.S, $e.L).Insert($e.S, $e.T) }
    [pscustomobject]@{ Text = $sb.ToString(); Count = $fixed }
}

$extensions = @('.sqm', '.sqf', '.hpp', '.ext', '.h', '.inc')
$fixedFiles = 0
Get-ChildItem -LiteralPath $MissionDir -Recurse -File |
    Where-Object { $extensions -contains $_.Extension.ToLowerInvariant() -and -not $_.FullName.StartsWith($ScriptDir + '\', [System.StringComparison]::OrdinalIgnoreCase) } |
    ForEach-Object {
        $relative = $_.FullName.Substring($MissionDir.TrimEnd('\').Length + 1)
        try {
            $file = Read-GolText $_.FullName
            if ($null -eq $file.Text -or $file.Text.StartsWith("`0raP")) { return }
            $chars = Repair-GolMojibake $file.Text
            $names = Repair-RenamedNames $chars.Text
            $text = $names.Text
            # Old DAPS module remover left lone ';' lines in mission.sqm, which Arma
            # rejects ("';' encountered instead of '='").
            $strays = 0; $counts = 0
            if ($_.Extension -ieq '.sqm') {
                $strays = [regex]::Matches($text, '(?m)^[ \t]*;[ \t]*\r?\n').Count
                if ($strays) { $text = [regex]::Replace($text, '(?m)^[ \t]*;[ \t]*\r?\n', '') }
                $recount = Repair-ItemCounts $text
                $text = $recount.Text; $counts = $recount.Count
            }
            if ($chars.Count -eq 0 -and $names.Count -eq 0 -and $strays -eq 0 -and $counts -eq 0) { return }
            Write-GolText $_.FullName $text $file.Bom
            $details = @()
            if ($chars.Count) { $details += '{0} broken special character(s)' -f $chars.Count }
            if ($names.Count) { $details += '{0} wrongly renamed name(s), e.g. OKS_fnc_AirStrike_bombcount' -f $names.Count }
            if ($strays) { $details += '{0} stray '';'' line(s)' -f $strays }
            if ($counts) { $details += '{0} wrong item count(s)' -f $counts }
            Write-Action 'UPDATE' $relative (($details -join ', ') + ' repaired')
            $fixedFiles++
        } catch {
            Write-Action 'ERROR' "Could not repair $relative" $_.Exception.Message
        }
    }

if ($fixedFiles -eq 0) { Write-Log '  Nothing to repair.' }
