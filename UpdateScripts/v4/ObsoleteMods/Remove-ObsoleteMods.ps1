# Remove-ObsoleteMods.ps1
# Replaces / removes classnames from mods that GOL no longer uses and strips their
# addon dependencies from mission.sqm, so the mission loads with the current modset.
#
# Usage:
#   run_update.bat                                    (interactive)
#   .\Remove-ObsoleteMods.ps1 -TargetDir <folder> [-ReportOnly] [-NoPrompt]
#
# TargetDir may be a single mission folder or a folder containing many missions.
# Data set: ObsoleteClassnames.psd1 (edit that file to add more classnames).
# Every run writes Logs\ObsoleteMods_<date>_<Apply|Report>.log (readable, one line per change)
# and a matching .csv (one row per change, opens in Excel).
[CmdletBinding()]
param(
    [string]$TargetDir,
    [string]$DataFile,
    [string]$LogFile,
    [switch]$ReportOnly,
    [switch]$NoPrompt
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
if (-not $DataFile) { $DataFile = Join-Path $ScriptDir 'ObsoleteClassnames.psd1' }
$LogDir = Join-Path $ScriptDir 'Logs'
$RunStamp = Get-Date -Format 'yyyyMMdd_HHmmss'

$ScriptExtensions = @('.sqf', '.hpp', '.ext', '.h', '.inc', '.cpp', '.fsm')
$MaxReportLinesPerFile = 40

# Fast string-aware class tree parser for mission.sqm (compiled once per session).
. (Join-Path $ScriptDir 'SqmParser.ps1')

# ---------------------------------------------------------------------------
# Logging
#   Write-Log    : plain line    -> console + .log
#   Write-Action : one change    -> console + .log + .csv row
# ---------------------------------------------------------------------------
$script:LogPath = if ($LogFile) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LogFile) } else { $null }
$script:CsvPath = $null
$script:LogWriter = $null
$script:PendingLog = [System.Collections.Generic.List[string]]::new()
$script:Actions = [System.Collections.Generic.List[object]]::new()
$script:MissionResults = [System.Collections.Generic.List[object]]::new()
$script:MissionCounts = @{}
$script:MissionChanged = 0
$script:CurrentMission = ''
$script:ModeName = ''
$script:ActionColors = @{
    'REPLACE' = 'Green'; 'DELETE' = 'Magenta'; 'UNLINK' = 'DarkYellow'; 'ADDON' = 'Cyan'
    'TEXT-REPLACE' = 'DarkGreen'; 'LIST-DELETE' = 'Magenta'; 'SAVED' = 'White'; 'WOULD-SAVE' = 'White'
    'MANUAL' = 'Yellow'; 'SKIP' = 'Red'; 'ERROR' = 'Red'
}

function Write-Log {
    param([string]$Message, [string]$Color = 'Gray', [switch]$NoConsole)
    $line = '[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date), $Message
    if ($script:LogWriter) { $script:LogWriter.WriteLine($line) } else { $script:PendingLog.Add($line) }
    if (-not $NoConsole) { Write-Host $Message -ForegroundColor $Color }
}

# Creates the .log file (lines logged before this are flushed into it).
function Open-Log {
    param([string]$Mode)
    $script:ModeName = $Mode
    if (-not $script:LogPath) { $script:LogPath = Join-Path $LogDir ('ObsoleteMods_{0}_{1}.log' -f $RunStamp, $Mode) }
    New-Item -ItemType Directory -Path (Split-Path -Parent $script:LogPath) -Force | Out-Null
    $script:CsvPath = [System.IO.Path]::ChangeExtension($script:LogPath, '.csv')
    $script:LogWriter = [System.IO.StreamWriter]::new($script:LogPath, $false, [System.Text.UTF8Encoding]::new($true))
    $script:LogWriter.AutoFlush = $true
    foreach ($l in $script:PendingLog) { $script:LogWriter.WriteLine($l) }
    $script:PendingLog.Clear()
}

function Format-Snippet {
    param([string]$Value, [int]$Max = 120)
    $v = ($Value -replace '\s+', ' ').Trim()
    if ($v.Length -gt $Max) { $v.Substring(0, $Max) + ' ...' } else { $v }
}

function Format-ObjectName {
    param($Info)
    if (-not $Info) { return '' }
    $n = if ($Info.Name) { "'$($Info.Name)'" } else { '<unnamed>' }
    if ($Info.Id) { "$n (id $($Info.Id))" } else { $n }
}

function Write-Action {
    param(
        [Parameter(Mandatory)][string]$Action,
        [string]$File = '',
        [int]$Line = 0,
        [string]$Subject = '',
        [string]$OldClass = '',
        [string]$NewClass = '',
        $Object = $null,
        [string]$Details = '',
        [switch]$Quiet
    )
    $where = if ($Line -gt 0) { "${File}:$Line" } else { $File }
    $extra = [System.Collections.Generic.List[string]]::new()
    if ($Object) {
        if ($Object.Description) { $extra.Add("role '$($Object.Description)'") }
        if ($Object.Location) { $extra.Add("in $($Object.Location)") }
        if ($Object.Position) { $extra.Add("pos $($Object.Position)") }
    }
    if ($Details) { $extra.Add($Details) }
    $msg = '  {0,-12} {1,-20} {2}' -f $Action, $where, $Subject
    if ($extra.Count) { $msg += '  | ' + ($extra -join ' | ') }
    $color = if ($script:ActionColors.ContainsKey($Action)) { $script:ActionColors[$Action] } else { 'Gray' }
    Write-Log $msg $color -NoConsole:$Quiet

    $script:MissionCounts[$Action] = 1 + [int]$script:MissionCounts[$Action]
    $script:Actions.Add([pscustomobject]@{
            Time       = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            Mode       = $script:ModeName
            Mission    = $script:CurrentMission
            File       = $File
            Line       = $(if ($Line -gt 0) { $Line } else { '' })
            Action     = $Action
            Summary    = $Subject
            ObjectName = $(if ($Object) { $Object.Name } else { '' })
            ObjectId   = $(if ($Object) { $Object.Id } else { '' })
            OldClass   = $OldClass
            NewClass   = $NewClass
            Location   = $(if ($Object) { $Object.Location } else { '' })
            Position   = $(if ($Object) { $Object.Position } else { '' })
            Details    = $Details
        })
}

function Get-LineNumber {
    param([int[]]$Starts, [int]$Offset)
    $ln = [Array]::BinarySearch($Starts, $Offset)
    if ($ln -lt 0) { $ln = (-bnot $ln) - 1 }
    $ln + 1
}

function Get-LineText {
    param([string]$Text, [int[]]$Starts, [int]$Line)
    $s = $Starts[$Line - 1]
    $e = if ($Line -lt $Starts.Length) { $Starts[$Line] } else { $Text.Length }
    Format-Snippet ($Text.Substring($s, $e - $s))
}

# ---------------------------------------------------------------------------
# Data set
# ---------------------------------------------------------------------------
function Initialize-DataSet {
    $data = Import-PowerShellDataFile -LiteralPath $DataFile
    $ci = [System.StringComparer]::OrdinalIgnoreCase
    $boundaryL = '(?<![A-Za-z0-9_])'
    $boundaryR = '(?![A-Za-z0-9_])'

    $script:ReplaceMap = @{}
    foreach ($k in $data.Replace.Keys) { $script:ReplaceMap[$k] = [string]$data.Replace[$k] }

    $script:AddonSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@($data.Addons), $ci)
    $script:AddonRenames = @{}
    if ($data.AddonRenames) { foreach ($k in $data.AddonRenames.Keys) { $script:AddonRenames[$k] = [string]$data.AddonRenames[$k] } }
    $script:RemoveSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@($data.RemoveClasses), $ci)
    $script:RemovePrefixes = [string[]]@($data.RemovePrefixes)
    $script:RemoveSuffixes = [string[]]@($data.RemoveSuffixes)
    $script:AddonPrefixes = [string[]]@($data.AddonPrefixes)
    $script:AddonSuffixes = [string[]]@($data.AddonSuffixes)

    $alt = { param($names) (@($names) | Sort-Object Length -Descending | ForEach-Object { [regex]::Escape($_) }) -join '|' }
    $opts = [System.Text.RegularExpressions.RegexOptions]'IgnoreCase, Compiled'

    $script:ReplaceRx = [regex]::new($boundaryL + '(?:' + (& $alt $script:ReplaceMap.Keys) + ')' + $boundaryR, $opts)

    $affixCore = @()
    if ($script:RemovePrefixes.Count) { $affixCore += '(?:' + (& $alt $script:RemovePrefixes) + ')[A-Za-z0-9_]*' }
    if ($script:RemoveSuffixes.Count) { $affixCore += '[A-Za-z0-9_]*(?:' + (& $alt $script:RemoveSuffixes) + ')' }

    $removeCore = '(?:' + (& $alt $data.RemoveClasses) + ')'
    if ($affixCore.Count) {
        $removeCore = '(?:' + $removeCore + '|' + ($affixCore -join '|') + ')'
    }
    $script:RemoveQuotedRx = [regex]::new('"(' + $removeCore + ')"', $opts)

    $reportNames = @($script:ReplaceMap.Keys) + @($data.RemoveClasses) + @($data.ReportClasses) + @($data.Addons)
    $reportCore = '(?:' + (& $alt ($reportNames | Select-Object -Unique)) + ')'
    if ($affixCore.Count) {
        $reportCore = '(?:' + $reportCore + '|' + ($affixCore -join '|') + ')'
    }
    $script:ReportRx = [regex]::new($boundaryL + $reportCore + $boundaryR, $opts)
}

function Test-ObsoleteAddon {
    param([string]$Name)
    if ($script:AddonSet.Contains($Name)) { return $true }
    foreach ($p in $script:AddonPrefixes) {
        if ($Name.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    foreach ($s in $script:AddonSuffixes) {
        if ($Name.EndsWith($s, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Test-RemoveClass {
    param([string]$ClassName)
    if ($script:RemoveSet.Contains($ClassName)) { return $true }
    foreach ($p in $script:RemovePrefixes) {
        if ($ClassName.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    foreach ($s in $script:RemoveSuffixes) {
        if ($ClassName.EndsWith($s, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

# ---------------------------------------------------------------------------
# mission.sqm parsing (string-aware, single pass)
# ---------------------------------------------------------------------------
$script:RxType = [regex]'\btype\s*=\s*"((?:[^"]|"")*)"\s*;'
$script:RxDataType = [regex]'\bdataType\s*=\s*"(\w+)"\s*;'
$script:RxId = [regex]'\bid\s*=\s*(\d+)\s*;'
$script:RxItems = [regex]'\bitems\s*=\s*(\d+)\s*;'
$script:RxItem0 = [regex]'\bitem0\s*=\s*(-?\d+)\s*;'
$script:RxItem1 = [regex]'\bitem1\s*=\s*(-?\d+)\s*;'
$script:RxClassName = [regex]'\bclassName\s*=\s*"((?:[^"]|"")*)"\s*;'
$script:RxPylons = [regex]'\bpylons\s*=\s*"(?:[^"]|"")*"\s*;'
$script:RxItemName = [regex]'^Item\d+$'
$script:RxName = [regex]'(?<![A-Za-z0-9_])name\s*=\s*"((?:[^"]|"")*)"\s*;'
$script:RxDescription = [regex]'(?<![A-Za-z0-9_])description\s*=\s*"((?:[^"]|"")*)"\s*;'
$script:RxAuthor = [regex]'(?<![A-Za-z0-9_])author\s*=\s*"((?:[^"]|"")*)"\s*;'
$script:RxSide = [regex]'(?<![A-Za-z0-9_])side\s*=\s*"(\w+)"\s*;'
$script:RxPosition = [regex]'(?<![A-Za-z0-9_])position\[\]\s*=\s*\{([^}]*)\}'
$script:RxAddonsArray = [regex]'(?m)^addons\[\]\s*=\s*\{([^}]*)\};'

function Read-SqmTree {
    param([string]$Text)
    [pscustomobject]@{ Text = $Text; Nodes = [GolSqm.Parser]::Parse($Text) }
}

# First match of $Rx in the node body, ignoring nested classes.
function Find-Direct {
    param($Tree, [int]$Idx, [regex]$Rx)
    [GolSqm.Parser]::FindDirect($Tree.Text, $Tree.Nodes, $Idx, $Rx)
}

function Find-Child {
    param($Tree, [int]$Idx, [string]$Name)
    if ($Idx -ge 0) {
        foreach ($c in $Tree.Nodes[$Idx].Children) { if ($Tree.Nodes[$c].Name -eq $Name) { return $c } }
        return -1
    }
    for ($i = 0; $i -lt $Tree.Nodes.Count; $i++) {
        if ($Tree.Nodes[$i].Parent -eq -1 -and $Tree.Nodes[$i].Name -eq $Name) { return $i }
    }
    return -1
}

# Value of the first direct property match (group 1), '' when missing.
function Get-DirectValue {
    param($Tree, [int]$Idx, [regex]$Rx)
    if ($Idx -lt 0) { return '' }
    $m = [GolSqm.Parser]::FindDirect($Tree.Text, $Tree.Nodes, $Idx, $Rx)
    if ($m) { $m.Groups[1].Value.Replace('""', '"') } else { '' }
}

# Human-readable info about an entity Item: variable name, role, type, id, layer path, map position.
function Get-ObjectInfo {
    param($Tree, [int]$Idx)
    $attr = Find-Child $Tree $Idx 'Attributes'
    $name = Get-DirectValue $Tree $attr $script:RxName
    if (-not $name) { $name = Get-DirectValue $Tree $Idx $script:RxName }
    $desc = Get-DirectValue $Tree $attr $script:RxDescription
    if (-not $desc) { $desc = Get-DirectValue $Tree $Idx $script:RxDescription }

    $pos = ''
    $raw = Get-DirectValue $Tree (Find-Child $Tree $Idx 'PositionInfo') $script:RxPosition
    $xyz = @($raw.Split(',') | ForEach-Object { $_.Trim() })
    $x = 0.0
    $y = 0.0
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $style = [System.Globalization.NumberStyles]::Float
    if ($xyz.Count -ge 3 -and [double]::TryParse($xyz[0], $style, $inv, [ref]$x) -and [double]::TryParse($xyz[2], $style, $inv, [ref]$y)) {
        $pos = '[{0}, {1}]' -f [Math]::Round($x), [Math]::Round($y)
    }

    $path = [System.Collections.Generic.List[string]]::new()
    $p = $Tree.Nodes[$Idx].Parent
    while ($p -ge 0) {
        if ($script:RxItemName.IsMatch($Tree.Nodes[$p].Name)) {
            $dt = Get-DirectValue $Tree $p $script:RxDataType
            if ($dt -eq 'Layer') { $path.Insert(0, (Get-DirectValue $Tree $p $script:RxName)) }
            elseif ($dt -eq 'Group') { $path.Insert(0, ('group ({0})' -f (Get-DirectValue $Tree $p $script:RxSide))) }
        }
        $p = $Tree.Nodes[$p].Parent
    }

    [pscustomobject]@{
        Name        = $name
        Description = $desc
        Type        = (Get-DirectValue $Tree $Idx $script:RxType)
        Id          = (Get-DirectValue $Tree $Idx $script:RxId)
        Location    = ($path -join ' > ')
        Position    = $pos
    }
}

# Nearest entity Item (object, logic, trigger, marker ...) that contains $Offset; -1 if none.
function Get-OwnerItem {
    param($Tree, [int]$Offset)
    $i = [GolSqm.Parser]::Owner($Tree.Nodes, $Offset)
    while ($i -ge 0) {
        if ($script:RxItemName.IsMatch($Tree.Nodes[$i].Name)) {
            $dt = Get-DirectValue $Tree $i $script:RxDataType
            if ($dt -and $dt -ne 'Layer' -and $dt -ne 'Group') { return $i }
        }
        $i = $Tree.Nodes[$i].Parent
    }
    -1
}

function Get-IdMap {
    param($Tree)
    $map = @{}
    for ($i = 0; $i -lt $Tree.Nodes.Count; $i++) {
        if (-not $script:RxItemName.IsMatch($Tree.Nodes[$i].Name)) { continue }
        $id = Get-DirectValue $Tree $i $script:RxId
        if ($id -and -not $map.ContainsKey($id)) { $map[$id] = $i }
    }
    $map
}

function Format-IdRef {
    param($Tree, [hashtable]$IdMap, [string]$Id)
    if (-not $IdMap.ContainsKey($Id)) { return "id $Id" }
    $info = Get-ObjectInfo $Tree $IdMap[$Id]
    '{0} {1}' -f (Format-ObjectName $info), $info.Type
}

function Test-Overlap {
    param($Spans, $Edits, [int]$Start, [int]$End)
    foreach ($p in $Spans) { if ($Start -lt $p[1] -and $p[0] -lt $End) { return $true } }
    foreach ($x in $Edits) { if ($Start -lt $x.E -and $x.S -lt $End) { return $true } }
    $false
}

# Whole-line span [start, end) covering $Start..$End (end exclusive) incl. the trailing newline.
function Get-LineSpan {
    param([string]$Text, [int]$Start, [int]$End)
    $ls = if ($Start -gt 0) { $Text.LastIndexOf([char]10, $Start - 1) + 1 } else { 0 }
    if ($Text.Substring($ls, $Start - $ls).Trim().Length -gt 0) { $ls = $Start }
    $nl = $Text.IndexOf([char]10, $End)
    $le = if ($nl -lt 0) { $Text.Length } else { $nl + 1 }
    if ($nl -ge 0 -and $Text.Substring($End, $nl - $End).Trim().Length -gt 0) { $le = $End }
    , @($ls, $le)
}

function Get-BlockSpan {
    param($Tree, [int]$Idx)
    $n = $Tree.Nodes[$Idx]
    $end = $n.Close + 1
    if ($end -lt $Tree.Text.Length -and $Tree.Text[$end] -eq [char]';') { $end++ }
    Get-LineSpan $Tree.Text $n.Start $end
}

function Add-Edit {
    param($Edits, [int]$Start, [int]$End, [string]$NewText)
    $Edits.Add([pscustomobject]@{ S = $Start; E = $End; T = $NewText })
}

function Invoke-Edits {
    param([string]$Text, $Edits)
    if ($Edits.Count -eq 0) { return $Text }
    $sb = [System.Text.StringBuilder]::new($Text)
    $limit = [int]::MaxValue
    foreach ($e in ($Edits | Sort-Object S -Descending)) {
        if ($e.E -gt $limit) { throw "Overlapping mission.sqm edits at offset $($e.S)" }
        [void]$sb.Remove($e.S, $e.E - $e.S).Insert($e.S, $e.T)
        $limit = $e.S
    }
    $sb.ToString()
}

# Renumber remaining ItemN children of a container and update items=N.
function Add-RenumberEdits {
    param($Tree, [int]$ContainerIdx, [hashtable]$RemovedNodes, $Edits)
    $k = 0
    foreach ($c in $Tree.Nodes[$ContainerIdx].Children) {
        $ch = $Tree.Nodes[$c]
        if (-not $script:RxItemName.IsMatch($ch.Name)) { continue }
        if ($RemovedNodes.ContainsKey($c)) { continue }
        $newName = "Item$k"
        if ($ch.Name -cne $newName) { Add-Edit $Edits $ch.NameStart ($ch.NameStart + $ch.Name.Length) $newName }
        $k++
    }
    $m = Find-Direct $Tree $ContainerIdx $script:RxItems
    if ($m) { Add-Edit $Edits $m.Groups[1].Index ($m.Groups[1].Index + $m.Groups[1].Length) ([string]$k) }
}

# All mission.sqm edits are computed on the ORIGINAL text (so logged line numbers match the
# file as it was before the update) and applied in one pass.
#   1. placed objects  -> REPLACE (vanilla class, custom pylons cleared) or DELETE
#   2. sync/crew links -> UNLINK when one end was deleted
#   3. addons[] + AddonsMetaData -> ADDON
#   4. any other text reference to a replaced class (inventory, init, attributes) -> TEXT-REPLACE
function Update-SqmText {
    param([string]$Text)
    $file = 'mission.sqm'
    $tree = Read-SqmTree $Text
    $starts = [GolSqm.Parser]::LineStarts($Text)
    $edits = [System.Collections.Generic.List[object]]::new()
    $removedNodes = @{}
    $containers = @{}
    $removedIds = @{}
    $handled = [System.Collections.Generic.HashSet[int]]::new()

    # 1. Placed objects.
    foreach ($hit in $script:RxType.Matches($Text)) {
        $type = $hit.Groups[1].Value
        $isReplace = $script:ReplaceMap.ContainsKey($type)
        if (-not $isReplace -and -not (Test-RemoveClass $type)) { continue }
        $i = [GolSqm.Parser]::Owner($tree.Nodes, $hit.Index)
        if ($i -lt 0) { continue }
        $n = $tree.Nodes[$i]
        if (-not $script:RxItemName.IsMatch($n.Name)) { continue }
        $typeM = Find-Direct $tree $i $script:RxType
        if (-not $typeM -or $typeM.Index -ne $hit.Index) { continue }
        $dtM = Find-Direct $tree $i $script:RxDataType
        if (-not $dtM -or @('Object', 'Logic') -notcontains $dtM.Groups[1].Value) { continue }

        $info = Get-ObjectInfo $tree $i
        $line = Get-LineNumber $starts $n.Start
        if ($isReplace) {
            $new = $script:ReplaceMap[$type]
            $g = $typeM.Groups[1]
            Add-Edit $edits $g.Index ($g.Index + $g.Length) $new
            [void]$handled.Add($g.Index)
            $detail = ''
            $attr = Find-Child $tree $i 'Attributes'
            if ($attr -ge 0) {
                $pm = Find-Direct $tree $attr $script:RxPylons
                if ($pm) {
                    $span = Get-LineSpan $Text $pm.Index ($pm.Index + $pm.Length)
                    Add-Edit $edits $span[0] $span[1] ''
                    $detail = 'custom pylon loadout cleared (vanilla default loadout)'
                }
            }
            Write-Action -Action 'REPLACE' -File $file -Line $line -Subject ('{0}  {1} -> {2}' -f (Format-ObjectName $info), $type, $new) `
                -OldClass $type -NewClass $new -Object $info -Details $detail
        } else {
            $span = Get-BlockSpan $tree $i
            Add-Edit $edits $span[0] $span[1] ''
            $removedNodes[$i] = $true
            $containers[$n.Parent] = $true
            if ($info.Id) { $removedIds[$info.Id] = $true }
            Write-Action -Action 'DELETE' -File $file -Line $line -Subject ('{0}  {1} (no vanilla equivalent)' -f (Format-ObjectName $info), $type) `
                -OldClass $type -Object $info
        }
    }

    # 2. Sync / crew links pointing at deleted objects.
    if ($removedIds.Count) {
        $idMap = $null
        for ($i = 0; $i -lt $tree.Nodes.Count; $i++) {
            $n = $tree.Nodes[$i]
            if ($n.Name -ne 'Links' -or $n.Parent -lt 0) { continue }
            $kind = $tree.Nodes[$n.Parent].Name
            if (@('Connections', 'CrewLinks') -notcontains $kind) { continue }
            $removed = @{}
            foreach ($c in $n.Children) {
                if (-not $script:RxItemName.IsMatch($tree.Nodes[$c].Name)) { continue }
                $a = Get-DirectValue $tree $c $script:RxItem0
                $b = Get-DirectValue $tree $c $script:RxItem1
                if (-not ($removedIds.ContainsKey($a) -or $removedIds.ContainsKey($b))) { continue }
                $span = Get-BlockSpan $tree $c
                Add-Edit $edits $span[0] $span[1] ''
                $removed[$c] = $true
                if ($null -eq $idMap) { $idMap = Get-IdMap $tree }
                $label = 'crew link'
                if ($kind -eq 'Connections') {
                    $lt = Get-DirectValue $tree (Find-Child $tree $c 'CustomData') $script:RxType
                    $label = if ($lt) { "$lt link" } else { 'link' }
                }
                Write-Action -Action 'UNLINK' -File $file -Line (Get-LineNumber $starts $tree.Nodes[$c].Start) `
                    -Subject ('{0}: {1} <-> {2}' -f $label, (Format-IdRef $tree $idMap $a), (Format-IdRef $tree $idMap $b)) `
                    -Details 'removed because the linked object was deleted'
            }
            if ($removed.Count) { Add-RenumberEdits $tree $i $removed $edits }
        }
    }
    foreach ($c in @($containers.Keys)) { Add-RenumberEdits $tree $c $removedNodes $edits }

    # 3. Addon dependencies.
    $addonLog = [ordered]@{}
    $protected = [System.Collections.Generic.List[object]]::new()
    $am = $script:RxAddonsArray.Match($Text)
    if ($am.Success) {
        $protected.Add(@($am.Index, ($am.Index + $am.Length)))
        $body = $am.Groups[1]
        $entries = [regex]::Matches($body.Value, '"((?:[^"]|"")*)"')
        $present = @($entries | ForEach-Object { $_.Groups[1].Value })
        $keep = [System.Collections.Generic.List[string]]::new()
        $renamedAny = $false
        foreach ($e in $entries) {
            $addon = $e.Groups[1].Value
            if (Test-ObsoleteAddon $addon) {
                $addonLog[$addon] = [pscustomobject]@{ Line = (Get-LineNumber $starts ($body.Index + $e.Index)); Where = 'addons[]'; Mod = '' }
            } elseif ($script:AddonRenames.ContainsKey($addon)) {
                $new = $script:AddonRenames[$addon]
                $renamedAny = $true
                if ($present -notcontains $new -and $keep -notcontains $new) { $keep.Add($new) }
                Write-Action -Action 'ADDON' -File $file -Line (Get-LineNumber $starts ($body.Index + $e.Index)) `
                    -Subject "dependency '$addon' renamed to '$new' in addons[]" -OldClass $addon -NewClass $new
            } else { $keep.Add($addon) }
        }
        if ($renamedAny -or $keep.Count -ne $entries.Count) {
            $nlStr = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
            $arrBody = ($keep | ForEach-Object { "`t`"$_`"" }) -join ",$nlStr"
            $newArr = if ($keep.Count) { "addons[]=$nlStr{$nlStr$arrBody$nlStr};" } else { 'addons[]={};' }
            Add-Edit $edits $am.Index ($am.Index + $am.Length) $newArr
        }
    }
    $meta = Find-Child $tree -1 'AddonsMetaData'
    if ($meta -ge 0) {
        $protected.Add(@($tree.Nodes[$meta].Start, ($tree.Nodes[$meta].Close + 1)))
        $list = Find-Child $tree $meta 'List'
        if ($list -ge 0) {
            $removed = @{}
            $metaNames = @($tree.Nodes[$list].Children | ForEach-Object { Get-DirectValue $tree $_ $script:RxClassName })
            foreach ($c in $tree.Nodes[$list].Children) {
                $cls = Get-DirectValue $tree $c $script:RxClassName
                if ($cls -and $script:AddonRenames.ContainsKey($cls)) {
                    $new = $script:AddonRenames[$cls]
                    $line = Get-LineNumber $starts $tree.Nodes[$c].Start
                    if ($metaNames -contains $new) {
                        $span = Get-BlockSpan $tree $c
                        Add-Edit $edits $span[0] $span[1] ''
                        $removed[$c] = $true
                    } else {
                        $g = (Find-Direct $tree $c $script:RxClassName).Groups[1]
                        Add-Edit $edits $g.Index ($g.Index + $g.Length) $new
                    }
                    Write-Action -Action 'ADDON' -File $file -Line $line -Subject "dependency '$cls' renamed to '$new' in AddonsMetaData" -OldClass $cls -NewClass $new
                    continue
                }
                if (-not $cls -or -not (Test-ObsoleteAddon $cls)) { continue }
                $span = Get-BlockSpan $tree $c
                Add-Edit $edits $span[0] $span[1] ''
                $removed[$c] = $true
                $mod = Get-DirectValue $tree $c $script:RxName
                $author = Get-DirectValue $tree $c $script:RxAuthor
                if ($author) { $mod = "$mod by $author" }
                if ($addonLog.Contains($cls)) {
                    $addonLog[$cls].Where = 'addons[] + AddonsMetaData'
                    $addonLog[$cls].Mod = $mod
                } else {
                    $addonLog[$cls] = [pscustomobject]@{ Line = (Get-LineNumber $starts $tree.Nodes[$c].Start); Where = 'AddonsMetaData'; Mod = $mod }
                }
            }
            if ($removed.Count) { Add-RenumberEdits $tree $list $removed $edits }
        }
    }
    foreach ($k in @($addonLog.Keys)) {
        $a = $addonLog[$k]
        Write-Action -Action 'ADDON' -File $file -Line $a.Line -Subject "dependency '$k' removed from $($a.Where)" -OldClass $k `
            -Details $(if ($a.Mod) { "mod: $($a.Mod)" } else { '' })
    }

    # 4. Remaining references to replaced classes (inventory backpacks, init code, attributes ...).
    foreach ($m in $script:ReplaceRx.Matches($Text)) {
        if ($handled.Contains($m.Index)) { continue }
        if (Test-Overlap $protected $edits $m.Index ($m.Index + $m.Length)) { continue }
        $new = $script:ReplaceMap[$m.Value]
        $owner = Get-OwnerItem $tree $m.Index
        $info = if ($owner -ge 0) { Get-ObjectInfo $tree $owner } else { $null }
        $line = Get-LineNumber $starts $m.Index
        $subject = '{0} -> {1}' -f $m.Value, $new
        if ($info) { $subject += ' on {0} {1}' -f (Format-ObjectName $info), $info.Type }
        Write-Action -Action 'TEXT-REPLACE' -File $file -Line $line -Subject $subject -OldClass $m.Value -NewClass $new -Object $info `
            -Details ('text: ' + (Get-LineText $Text $starts $line))
        Add-Edit $edits $m.Index ($m.Index + $m.Length) $new
    }

    Invoke-Edits $Text $edits
}

# ---------------------------------------------------------------------------
# Script / config files
# ---------------------------------------------------------------------------
function Update-ScriptText {
    param([string]$Text, [string]$File)
    $found = $script:ReplaceRx.Matches($Text)
    if ($found.Count) {
        $starts = [GolSqm.Parser]::LineStarts($Text)
        foreach ($m in $found) {
            $line = Get-LineNumber $starts $m.Index
            $new = $script:ReplaceMap[$m.Value]
            Write-Action -Action 'TEXT-REPLACE' -File $File -Line $line -Subject ('{0} -> {1}' -f $m.Value, $new) -OldClass $m.Value -NewClass $new `
                -Details ('text: ' + (Get-LineText $Text $starts $line))
        }
        # Classnames contain no newlines, so line numbers stay valid for the next step.
        $Text = $script:ReplaceRx.Replace($Text, [System.Text.RegularExpressions.MatchEvaluator] { param($x) $script:ReplaceMap[$x.Value] })
    }
    Remove-ObsoleteTuples $Text $File
}

# Index of the bracket closing the '[' at $Open (SQF strings "..." and '...' are skipped).
function Find-ClosingBracket {
    param([string]$Text, [int]$Open)
    $depth = 0
    $i = $Open
    while ($i -lt $Text.Length) {
        $ch = $Text[$i]
        if ($ch -eq [char]'"' -or $ch -eq [char]"'") {
            $q = $ch
            $i++
            while ($i -lt $Text.Length) {
                if ($Text[$i] -eq $q) {
                    if ($i + 1 -lt $Text.Length -and $Text[$i + 1] -eq $q) { $i += 2; continue }
                    break
                }
                $i++
            }
        } elseif ($ch -eq [char]'[') {
            $depth++
        } elseif ($ch -eq [char]']') {
            $depth--
            if ($depth -eq 0) { return $i }
        }
        $i++
    }
    return -1
}

function Skip-WhitespaceBack {
    param([string]$Text, [int]$Pos)
    while ($Pos -ge 0 -and [char]::IsWhiteSpace($Text[$Pos])) { $Pos-- }
    $Pos
}

function Skip-WhitespaceForward {
    param([string]$Text, [int]$Pos)
    while ($Pos -lt $Text.Length -and [char]::IsWhiteSpace($Text[$Pos])) { $Pos++ }
    $Pos
}

# Deletes array elements like ["Land_Bro_X",[pos],[dir],[],false] (spawnList.sqf / object lists).
function Remove-ObsoleteTuples {
    param([string]$Text, [string]$File)
    $found = @($script:RemoveQuotedRx.Matches($Text))
    if ($found.Count -eq 0) { return $Text }
    $starts = [GolSqm.Parser]::LineStarts($Text)
    $removed = [System.Collections.Generic.List[object]]::new()
    for ($k = $found.Count - 1; $k -ge 0; $k--) {
        $m = $found[$k]
        $ls = $Text.LastIndexOf([char]10, [Math]::Max($m.Index - 1, 0)) + 1
        if ($Text.Substring($ls, $m.Index - $ls) -match '//') { continue }

        $open = Skip-WhitespaceBack $Text ($m.Index - 1)
        if ($open -lt 0 -or $Text[$open] -ne [char]'[') { continue }
        $before = Skip-WhitespaceBack $Text ($open - 1)
        if ($before -lt 0 -or @([char]'[', [char]',') -notcontains $Text[$before]) { continue }
        $close = Find-ClosingBracket $Text $open
        if ($close -lt 0) { continue }

        $after = Skip-WhitespaceForward $Text ($close + 1)
        if ($after -lt $Text.Length -and $Text[$after] -eq [char]',') {
            $s = $open
            $e = $after + 1
            $tupleLineStart = $Text.LastIndexOf([char]10, [Math]::Max($open - 1, 0)) + 1
            $nl = $Text.IndexOf([char]10, $e)
            if ($Text.Substring($tupleLineStart, $open - $tupleLineStart).Trim().Length -eq 0 -and
                $nl -ge 0 -and $Text.Substring($e, $nl - $e).Trim().Length -eq 0) {
                $s = $tupleLineStart
                $e = $nl + 1
            }
        } elseif ($Text[$before] -eq [char]',') {
            $s = $before
            $e = $close + 1
        } else {
            $s = $open
            $e = $close + 1
        }
        # Processed back to front, so offsets/lines before $open are still those of the input text.
        $removed.Add([pscustomobject]@{
                Line  = (Get-LineNumber $starts $open)
                Class = $m.Groups[1].Value
                Entry = (Format-Snippet ($Text.Substring($open, $close - $open + 1)) 100)
            })
        $Text = $Text.Remove($s, $e - $s)
    }
    for ($k = $removed.Count - 1; $k -ge 0; $k--) {
        $r = $removed[$k]
        Write-Action -Action 'LIST-DELETE' -File $File -Line $r.Line -Subject "$($r.Class) entry removed from array (no vanilla equivalent)" `
            -OldClass $r.Class -Details "entry: $($r.Entry)"
    }
    $Text
}

function Get-RemainingHits {
    param([string]$Text)
    $hits = [System.Collections.Generic.List[object]]::new()
    $found = $script:ReportRx.Matches($Text)
    if ($found.Count -eq 0) { return , $hits }
    $starts = [GolSqm.Parser]::LineStarts($Text)
    # AddonsMetaData only holds mod display names (e.g. name="ACV") once obsolete addons are handled.
    $meta = [regex]::Match($Text, '(?ms)^class AddonsMetaData\b.*?^\};')
    $byLine = [System.Collections.Generic.SortedDictionary[int, System.Collections.Generic.List[string]]]::new()
    foreach ($m in $found) {
        if ($meta.Success -and $m.Index -ge $meta.Index -and $m.Index -lt ($meta.Index + $meta.Length)) { continue }
        $ln = [Array]::BinarySearch($starts, $m.Index)
        if ($ln -lt 0) { $ln = (-bnot $ln) - 1 }
        if (-not $byLine.ContainsKey($ln)) { $byLine[$ln] = [System.Collections.Generic.List[string]]::new() }
        if (-not $byLine[$ln].Contains($m.Value)) { $byLine[$ln].Add($m.Value) }
    }
    foreach ($ln in $byLine.Keys) {
        $end = if ($ln + 1 -lt $starts.Length) { $starts[$ln + 1] } else { $Text.Length }
        $snippet = $Text.Substring($starts[$ln], $end - $starts[$ln]).Trim()
        if ($snippet.Length -gt 140) { $snippet = $snippet.Substring(0, 140) + ' ...' }
        $hits.Add([pscustomobject]@{ Line = $ln + 1; Offset = $starts[$ln]; Names = ($byLine[$ln] -join ', '); Snippet = $snippet })
    }
    , $hits
}

# ---------------------------------------------------------------------------
# File handling
# ---------------------------------------------------------------------------
function Read-TextFile {
    param([string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $binarized = $bytes.Length -ge 4 -and $bytes[0] -eq 0 -and $bytes[1] -eq 0x72 -and $bytes[2] -eq 0x61 -and $bytes[3] -eq 0x50
    $text = if ($binarized) { $null } else { [System.Text.Encoding]::UTF8.GetString($bytes, $(if ($bom) { 3 } else { 0 }), $bytes.Length - $(if ($bom) { 3 } else { 0 })) }
    [pscustomobject]@{ Text = $text; Bom = $bom; Binarized = $binarized }
}

function Save-TextFile {
    param([string]$Path, [string]$Text, [bool]$Bom, [string]$MissionDir)
    $rel = $Path.Substring($MissionDir.Length).TrimStart('\', '/')
    $dest = Join-Path (Join-Path $script:BackupRoot (Split-Path -Leaf $MissionDir)) $rel
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Copy-Item -LiteralPath $Path -Destination $dest -Force
    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UTF8Encoding]::new($Bom))
    $dest.Substring($ScriptDir.Length).TrimStart('\')
}

# Saves (or reports) the file, then logs every remaining obsolete reference as MANUAL.
function Complete-File {
    param([string]$Path, [string]$RelPath, [string]$MissionDir, $Original, [string]$Text, $Tree = $null)
    if ($Text -cne $Original.Text) {
        $script:ChangedFiles++
        $script:MissionChanged++
        if ($ReportOnly) {
            Write-Action -Action 'WOULD-SAVE' -File $RelPath -Subject 'file would be updated (dry run - nothing written)'
        } else {
            $backup = Save-TextFile $Path $Text $Original.Bom $MissionDir
            Write-Action -Action 'SAVED' -File $RelPath -Subject 'file updated' -Details "original backed up to $backup"
        }
    }
    $hits = Get-RemainingHits $Text
    $k = 0
    foreach ($h in $hits) {
        $info = $null
        if ($Tree) {
            $o = Get-OwnerItem $Tree $h.Offset
            if ($o -ge 0) { $info = Get-ObjectInfo $Tree $o }
        }
        $subject = "still references $($h.Names)"
        if ($info) { $subject += ' on {0} {1}' -f (Format-ObjectName $info), $info.Type }
        Write-Action -Action 'MANUAL' -File $RelPath -Line $h.Line -Subject $subject -Object $info -Details "text: $($h.Snippet)" `
            -Quiet:($k -ge $MaxReportLinesPerFile)
        $k++
    }
    if ($k -gt $MaxReportLinesPerFile) {
        Write-Host ('  ... {0} more MANUAL line(s) in {1} - see the log file' -f ($k - $MaxReportLinesPerFile), $RelPath) -ForegroundColor Yellow
    }
    $script:ManualHits += $k
}

function Invoke-MissionSqm {
    param([string]$MissionDir)
    $path = Join-Path $MissionDir 'mission.sqm'
    $file = Read-TextFile $path
    if ($file.Binarized) {
        Write-Action -Action 'SKIP' -File 'mission.sqm' -Subject 'mission.sqm is BINARIZED and cannot be edited' `
            -Details 'open it in 3DEN, untick "Binarize the Scenario File", save, then re-run'
        $script:SkippedFiles++
        return
    }
    if (-not $script:ReportRx.IsMatch($file.Text)) { return }
    $text = Update-SqmText $file.Text
    $tree = Read-SqmTree $text   # sanity check: braces still balanced (throws otherwise)
    Complete-File -Path $path -RelPath 'mission.sqm' -MissionDir $MissionDir -Original $file -Text $text -Tree $tree
}

function Invoke-ScriptFile {
    param([string]$Path, [string]$MissionDir)
    $rel = $Path.Substring($MissionDir.Length).TrimStart('\', '/')
    $file = Read-TextFile $Path
    if ($file.Binarized -or -not $script:ReportRx.IsMatch($file.Text)) { return }
    $text = Update-ScriptText $file.Text $rel
    Complete-File -Path $Path -RelPath $rel -MissionDir $MissionDir -Original $file -Text $text
}

function Invoke-Mission {
    param([string]$MissionDir, [int]$Index, [int]$Total)
    $script:CurrentMission = Split-Path -Leaf $MissionDir
    $script:MissionCounts = @{}
    $script:MissionChanged = 0
    Write-Log ''
    Write-Log ('=== [{0}/{1}] {2} ===' -f $Index, $Total, $script:CurrentMission) 'Cyan'
    Write-Log "    $MissionDir" 'DarkGray'
    $failed = $false
    try {
        Invoke-MissionSqm $MissionDir
        $files = Get-ChildItem -LiteralPath $MissionDir -Recurse -File |
            Where-Object { $ScriptExtensions -contains $_.Extension.ToLowerInvariant() -and -not $_.FullName.StartsWith($ScriptDir, [System.StringComparison]::OrdinalIgnoreCase) }
        foreach ($f in $files) { Invoke-ScriptFile $f.FullName $MissionDir }
    } catch {
        Write-Action -Action 'ERROR' -Subject $_.Exception.Message -Details 'processing stopped for this mission; files saved before the error keep their backups'
        $script:Errors++
        $failed = $true
    }

    $c = $script:MissionCounts
    $status = [System.Collections.Generic.List[string]]::new()
    if ($failed) { $status.Add('ERROR') }
    if ($c['SKIP']) { $status.Add('SKIPPED (binarized)') }
    if ($script:MissionChanged) { $status.Add($(if ($ReportOnly) { 'would update' } else { 'updated' })) }
    if ($c['MANUAL']) { $status.Add('manual check') }
    if ($status.Count -eq 0) { $status.Add('clean') }
    $row = [pscustomobject]@{
        Mission   = $script:CurrentMission
        Replaced  = [int]$c['REPLACE']
        Deleted   = [int]$c['DELETE']
        Links     = [int]$c['UNLINK']
        Addons    = [int]$c['ADDON']
        TextEdits = [int]$c['TEXT-REPLACE'] + [int]$c['LIST-DELETE']
        Manual    = [int]$c['MANUAL']
        Status    = $status -join ', '
    }
    $script:MissionResults.Add($row)
    if ($c.Count -eq 0) {
        Write-Log '  No obsolete content found - nothing to do.' 'DarkGray'
    } else {
        Write-Log ('  Result: {0} replaced, {1} deleted, {2} link(s) removed, {3} addon(s) removed/renamed, {4} text edit(s), {5} manual check(s) -> {6}' -f `
                $row.Replaced, $row.Deleted, $row.Links, $row.Addons, $row.TextEdits, $row.Manual, $row.Status) 'White'
    }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
Initialize-DataSet

Write-Host ''
Write-Log '=====================================================================' 'Cyan'
Write-Log ' GOL Framework - Obsolete mod cleanup' 'Cyan'
Write-Log '=====================================================================' 'Cyan'
Write-Log 'Removed mods : LHA, Milsim Structures, RHICC, USAF Mod - Fighters, FPV Drone Crocus Enhanced,'
Write-Log '               AI Paths, Chemlight Weight Reduction, Munitions Armoury (AltMun_ / _AltMun), Drongo''s APS,'
Write-Log '               JSRS 2025, Blastcore VEP'
Write-Log ('Data set     : {0} ({1} replacements, {2} delete classes + {3} prefixes + {4} suffixes, {5} addons + {6} prefixes + {7} suffixes)' -f `
        (Split-Path -Leaf $DataFile), $script:ReplaceMap.Count, $script:RemoveSet.Count, $script:RemovePrefixes.Count, $script:RemoveSuffixes.Count, $script:AddonSet.Count, $script:AddonPrefixes.Count, $script:AddonSuffixes.Count)
Write-Log ('Started      : {0:yyyy-MM-dd HH:mm:ss}' -f (Get-Date))
Write-Host ''

if (-not $TargetDir) {
    $default = Split-Path -Parent $ScriptDir
    if (-not (Test-Path -LiteralPath (Join-Path $default 'mission.sqm')) -and (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $default) 'mission.sqm'))) {
        $default = Split-Path -Parent $default
    }
    $TargetDir = $default
    if (-not $NoPrompt) {
        $answer = Read-Host "Target folder (mission or folder with missions) [$default]"
        if ($answer.Trim()) { $TargetDir = $answer.Trim().Trim('"') }
    }
}
if (-not (Test-Path -LiteralPath $TargetDir -PathType Container)) {
    Write-Host "Target folder not found: $TargetDir" -ForegroundColor Red
    exit 1
}
$TargetDir = (Resolve-Path -LiteralPath $TargetDir).ProviderPath.TrimEnd('\')

$missions = if (Test-Path -LiteralPath (Join-Path $TargetDir 'mission.sqm')) {
    @($TargetDir)
} else {
    @(Get-ChildItem -LiteralPath $TargetDir -Recurse -File -Filter 'mission.sqm' |
        Where-Object { -not $_.FullName.StartsWith($ScriptDir, [System.StringComparison]::OrdinalIgnoreCase) } |
        ForEach-Object { $_.DirectoryName })
}
if ($missions.Count -eq 0) {
    Write-Host "No mission.sqm found under $TargetDir" -ForegroundColor Red
    exit 1
}

Write-Log ''
Write-Log "Target       : $TargetDir"
Write-Log "Missions     : $($missions.Count) found"
foreach ($m in $missions) {
    $rel = $m.Substring($TargetDir.Length).TrimStart('\')
    if (-not $rel) { $rel = Split-Path -Leaf $m }
    Write-Log "  - $rel" 'DarkGray'
}
if (-not $ReportOnly -and -not $NoPrompt) {
    Write-Host ''
    Write-Host '[A] Apply changes  (each changed file is backed up to ObsoleteMods\Backups\ first)'
    Write-Host '[R] Report only    (dry run - nothing is written, the log shows what WOULD change)'
    Write-Host '[Q] Quit'
    $mode = Read-Host 'Choose'
    switch -Regex ($mode) {
        '^[Aa]$' { }
        '^[Rr]$' { $ReportOnly = $true }
        default { Write-Host 'Aborted.'; exit 0 }
    }
}

Open-Log $(if ($ReportOnly) { 'Report' } else { 'Apply' })
$script:BackupRoot = Join-Path $ScriptDir ('Backups\' + $RunStamp)
$script:ChangedFiles = 0
$script:ManualHits = 0
$script:SkippedFiles = 0
$script:Errors = 0

Write-Log ''
Write-Log ('Mode         : ' + $(if ($ReportOnly) { 'REPORT ONLY (dry run - no files are written)' } else { 'APPLY (changed files are backed up first)' })) 'White'
Write-Log "Log file     : $script:LogPath"
Write-Log ''
Write-Log 'Legend: REPLACE      placed object swapped to its vanilla equivalent'
Write-Log '        DELETE       placed object removed (no vanilla equivalent)'
Write-Log '        UNLINK       sync / crew link to a deleted object removed'
Write-Log '        ADDON        mod dependency removed from (or renamed in) mission.sqm'
Write-Log '        TEXT-REPLACE classname replaced inside text (inventory, init, scripts)'
Write-Log '        LIST-DELETE  entry removed from a script array (e.g. spawnList.sqf)'
Write-Log '        MANUAL       obsolete reference left in place - check it by hand'
Write-Log '        SAVED        file written (original kept in Backups)'

$index = 0
foreach ($m in $missions) { $index++; Invoke-Mission $m $index $missions.Count }

$sum = { param($p) [int](($script:MissionResults | Measure-Object -Property $p -Sum).Sum) }
Write-Log ''
Write-Log '=== Summary per mission ===' 'Cyan'
$table = $script:MissionResults | Format-Table -AutoSize | Out-String -Width 300
foreach ($l in ($table -split "`r?`n")) { if ($l.Trim()) { Write-Log $l } }

Write-Log '=== Totals ===' 'Cyan'
Write-Log ('Missions scanned       : {0}' -f $missions.Count)
Write-Log ('Objects replaced       : {0}' -f (& $sum 'Replaced'))
Write-Log ('Objects deleted        : {0}' -f (& $sum 'Deleted'))
Write-Log ('Links removed          : {0}' -f (& $sum 'Links'))
Write-Log ('Addon deps removed     : {0}' -f (& $sum 'Addons'))
Write-Log ('Text / script edits    : {0}' -f (& $sum 'TextEdits'))
Write-Log ('Files {0}: {1}' -f $(if ($ReportOnly) { 'that would change' } else { 'changed          ' }), $script:ChangedFiles)
Write-Log ('Manual checks          : {0} line(s)' -f $script:ManualHits) $(if ($script:ManualHits) { 'Yellow' } else { 'Gray' })
if ($script:SkippedFiles) { Write-Log ('Skipped (binarized)    : {0}' -f $script:SkippedFiles) 'Red' }
if ($script:Errors) { Write-Log ('Errors                 : {0}' -f $script:Errors) 'Red' }
if (-not $ReportOnly -and $script:ChangedFiles) { Write-Log "Backups                : $script:BackupRoot" }
Write-Log "Log                    : $script:LogPath"
if ($script:Actions.Count) {
    $script:Actions | Export-Csv -LiteralPath $script:CsvPath -NoTypeInformation -Encoding UTF8 -UseCulture
    Write-Log "CSV (Excel)            : $script:CsvPath"
}
Write-Log ''
if ($ReportOnly) {
    Write-Log 'Dry run finished - nothing was written. Run again and choose [A] to apply.' 'White'
} elseif ($script:ChangedFiles) {
    Write-Log 'Next step: open each updated mission in 3DEN and save once to refresh its addon list.' 'White'
}
$script:LogWriter.Dispose()

if (-not $NoPrompt) {
    Write-Host ''
    Write-Host '[L] Open log   [C] Open CSV   [F] Open Logs folder   [Enter] Exit'
    switch -Regex (Read-Host 'Choose') {
        '^[Ll]$' { Invoke-Item -LiteralPath $script:LogPath }
        '^[Cc]$' { if (Test-Path -LiteralPath $script:CsvPath) { Invoke-Item -LiteralPath $script:CsvPath } else { Write-Host 'No CSV (nothing was found).' } }
        '^[Ff]$' { Invoke-Item -LiteralPath (Split-Path -Parent $script:LogPath) }
    }
}
exit $(if ($script:Errors) { 1 } else { 0 })
