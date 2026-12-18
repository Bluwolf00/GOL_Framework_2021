# Convert-LegacyObjects.ps1  (Framework 4)
# Converts legacy FW3 objects in mission.sqm to their FW4 versions. What is
# converted lives in LegacyObjects.psd1 (the mapper):
#   - flags, gear / resupply crates, MSS, service helipads -> GOL classes
#   - scoreboards, platoon roster, medical box, headlamp module, old arsenal
#     logics -> deleted (sync / crew links unlinked, entities renumbered)
#   - player vehicle inits: old OKS_Mechanized / Helicopter / Jet calls removed
#   - headless clients named HC, HC2, HC3 ...
#   - old "player in vehicle" trigger condition -> GW player check
#
# mission.sqm is never edited with brace counting or blind regex: the class tree
# comes from GolSqm.Parser, all edits are computed on the original text and
# applied in one pass. The result is parsed again and every items=N / link is
# checked; if anything got worse, nothing is written (ERROR).
# Safe to run more than once - a converted mission has nothing left to change.
param(
    [string]$LogFile,
    [string]$MissionDir,
    [string]$DataFile
)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$MissionDir = (Resolve-Path -LiteralPath $MissionDir).Path
if (-not $DataFile) { $DataFile = Join-Path $ScriptDir 'LegacyObjects.psd1' }

. (Join-Path $ScriptDir 'Common.ps1')
. (Join-Path $ScriptDir 'ObsoleteMods\SqmParser.ps1')

# ---------------------------------------------------------------------------
# mission.sqm properties. 3DEN writes one property per line, so every pattern is
# anchored at the line start - text inside init strings can never match.
# ---------------------------------------------------------------------------
$RxItemName = [regex]'^Item\d+$'
$RxDataType = [regex]'(?m)^[ \t]*dataType[ \t]*=[ \t]*"(\w+)"[ \t]*;'
$RxType = [regex]'(?m)^[ \t]*type[ \t]*=[ \t]*"([^"\r\n]*)"[ \t]*;'
$RxId = [regex]'(?m)^[ \t]*id[ \t]*=[ \t]*(\d+)[ \t]*;'
$RxItems = [regex]'(?m)^[ \t]*items[ \t]*=[ \t]*(\d+)[ \t]*;'
$RxItem0 = [regex]'(?m)^[ \t]*item0[ \t]*=[ \t]*(\d+)[ \t]*;'
$RxItem1 = [regex]'(?m)^[ \t]*item1[ \t]*=[ \t]*(\d+)[ \t]*;'

# String property; group 1 = the raw value incl. quotes, also 3DEN multi-line
# values written as "line 1" \n "line 2".
function New-StringRx {
    param([string]$Property)
    [regex]('(?m)^[ \t]*' + $Property + '[ \t]*=[ \t]*("(?:[^"\r\n]|"")*"(?:[ \t]*\\n[ \t]*"(?:[^"\r\n]|"")*")*)[ \t]*;')
}
$RxName = New-StringRx 'name'
$RxInit = New-StringRx 'init'
$RxCondition = New-StringRx 'condition'

# [this, ["gearbox","west"]] call GW_Gear_Fnc_Init  -> 1 = box kind, 2 = side (also a variable)
$RxGear = [regex]::new('\[\s*["''](\w+)["'']\s*,\s*["'']?(\w+)["'']?\s*\]\s*\]\s*call\s+GW_Gear_Fnc_Init', 'IgnoreCase')

function ConvertFrom-SqmString {
    param([string]$Raw)
    $parts = foreach ($m in [regex]::Matches($Raw, '"((?:[^"]|"")*)"')) { $m.Groups[1].Value.Replace('""', '"') }
    @($parts) -join "`n"
}

function ConvertTo-SqmString {
    param([string]$Value)
    $lines = $Value -split "\r?\n"
    '"' + (($lines | ForEach-Object { $_.Replace('"', '""') }) -join '" \n "') + '"'
}

# ---------------------------------------------------------------------------
# SQF statements (init code). Split on top-level ';' only - strings and
# [] {} () blocks are kept whole.
# ---------------------------------------------------------------------------
function Skip-SqfString {
    param([string]$Code, [int]$Start)
    $q = $Code[$Start]
    $i = $Start + 1
    while ($i -lt $Code.Length) {
        if ($Code[$i] -eq $q) {
            if ($i + 1 -lt $Code.Length -and $Code[$i + 1] -eq $q) { $i += 2; continue }
            return $i
        }
        $i++
    }
    -1
}

# Index of the bracket that closes $Code[$Open]; -1 when unbalanced.
function Find-SqfClose {
    param([string]$Code, [int]$Open)
    $depth = 0
    $i = $Open
    while ($i -lt $Code.Length) {
        $ch = $Code[$i]
        if ($ch -eq [char]'"' -or $ch -eq [char]"'") {
            $i = Skip-SqfString $Code $i
            if ($i -lt 0) { return -1 }
        } elseif ('([{'.IndexOf($ch) -ge 0) { $depth++ }
        elseif (')]}'.IndexOf($ch) -ge 0) {
            $depth--
            if ($depth -eq 0) { return $i }
        }
        $i++
    }
    -1
}

# Top-level statements; $null when the code is not balanced (left alone then).
function Split-SqfStatements {
    param([string]$Code)
    $parts = [System.Collections.Generic.List[object]]::new()
    $depth = 0
    $start = 0
    $i = 0
    while ($i -lt $Code.Length) {
        $ch = $Code[$i]
        if ($ch -eq [char]'"' -or $ch -eq [char]"'") {
            $i = Skip-SqfString $Code $i
            if ($i -lt 0) { return $null }
        } elseif ('([{'.IndexOf($ch) -ge 0) { $depth++ }
        elseif (')]}'.IndexOf($ch) -ge 0) {
            $depth--
            if ($depth -lt 0) { return $null }
        } elseif ($ch -eq [char]';' -and $depth -eq 0) {
            $parts.Add([pscustomobject]@{ Text = $Code.Substring($start, $i - $start); Semi = $true })
            $start = $i + 1
        }
        $i++
    }
    if ($depth -ne 0) { return $null }
    $parts.Add([pscustomobject]@{ Text = $Code.Substring($start); Semi = $false })
    , $parts
}

# Removes the statements matching one of $Patterns. A 3DEN call{...} wrapper is
# looked into. Returns Code (new init) + Removed (statements), or $null when the
# code can't be split safely (comments, unbalanced brackets).
function Remove-SqfStatements {
    param([string]$Code, [regex[]]$Patterns)
    if ($Code -match '//|/\*') { return $null }
    $parts = Split-SqfStatements $Code
    if ($null -eq $parts) { return $null }
    $kept = [System.Collections.Generic.List[string]]::new()
    $removed = [System.Collections.Generic.List[string]]::new()
    foreach ($p in $parts) {
        $t = $p.Text.Trim()
        if (-not $t) { continue }
        $semi = if ($p.Semi) { ';' } else { '' }
        $wrap = [regex]::Match($t, '^(?i)call\s*\{')
        if ($wrap.Success -and (Find-SqfClose $t ($wrap.Length - 1)) -eq $t.Length - 1) {
            $inner = Remove-SqfStatements $t.Substring($wrap.Length, $t.Length - $wrap.Length - 1) $Patterns
            if ($null -eq $inner) { return $null }
            if ($inner.Removed.Count -eq 0) { $kept.Add($t + $semi); continue }
            foreach ($r in $inner.Removed) { $removed.Add($r) }
            if ($inner.Code) { $kept.Add('call{' + $inner.Code + '}' + $semi) }
            continue
        }
        $hit = $false
        foreach ($rx in $Patterns) { if ($rx.IsMatch($t)) { $hit = $true; break } }
        if ($hit) { $removed.Add($t) } else { $kept.Add($t + $semi) }
    }
    [pscustomobject]@{ Code = ($kept -join ' '); Removed = $removed }
}

function Format-Short {
    param([string]$Text)
    $t = ($Text -replace '\s+', ' ').Trim()
    if ($t.Length -gt 70) { $t = $t.Substring(0, 67) + '...' }
    $t
}

# ---------------------------------------------------------------------------
# Tree / edit helpers (same approach as ObsoleteMods\Remove-ObsoleteMods.ps1).
# ---------------------------------------------------------------------------
function Get-Direct {
    param([int]$Idx, [regex]$Rx)
    if ($Idx -lt 0) { return $null }
    [GolSqm.Parser]::FindDirect($script:Text, $script:Nodes, $Idx, $Rx)
}

function Get-Child {
    param([int]$Idx, [string]$Name)
    foreach ($c in $script:Nodes[$Idx].Children) { if ($script:Nodes[$c].Name -eq $Name) { return $c } }
    -1
}

function Get-LineNumber {
    param([int]$Offset)
    $k = [Array]::BinarySearch($script:Starts, $Offset)
    if ($k -lt 0) { $k = (-bnot $k) - 1 }
    $k + 1
}

# Whole-line span [start, end) covering $Start..$End incl. the trailing newline.
function Get-LineSpan {
    param([int]$Start, [int]$End)
    $t = $script:Text
    $ls = if ($Start -gt 0) { $t.LastIndexOf([char]10, $Start - 1) + 1 } else { 0 }
    if ($t.Substring($ls, $Start - $ls).Trim().Length -gt 0) { $ls = $Start }
    $nl = $t.IndexOf([char]10, $End)
    $le = if ($nl -lt 0) { $t.Length } else { $nl + 1 }
    if ($nl -ge 0 -and $t.Substring($End, $nl - $End).Trim().Length -gt 0) { $le = $End }
    , @($ls, $le)
}

function Get-BlockSpan {
    param([int]$Idx)
    $n = $script:Nodes[$Idx]
    $end = $n.Close + 1
    if ($end -lt $script:Text.Length -and $script:Text[$end] -eq [char]';') { $end++ }
    Get-LineSpan $n.Start $end
}

function Add-Edit {
    param([int]$Start, [int]$End, [string]$NewText)
    $script:Edits.Add([pscustomobject]@{ S = $Start; E = $End; T = $NewText })
}

function Invoke-Edits {
    param([string]$Text, $Edits)
    $sb = [System.Text.StringBuilder]::new($Text)
    $limit = [int]::MaxValue
    foreach ($e in ($Edits | Sort-Object S -Descending)) {
        if ($e.E -gt $limit) { throw "Overlapping mission.sqm edits at offset $($e.S)" }
        [void]$sb.Remove($e.S, $e.E - $e.S).Insert($e.S, $e.T)
        $limit = $e.S
    }
    $sb.ToString()
}

# Renumber the remaining ItemN children of a container and update items=N.
function Add-RenumberEdits {
    param([int]$ContainerIdx, [hashtable]$RemovedNodes)
    $k = 0
    foreach ($c in $script:Nodes[$ContainerIdx].Children) {
        $ch = $script:Nodes[$c]
        if (-not $RxItemName.IsMatch($ch.Name)) { continue }
        if ($RemovedNodes.ContainsKey($c)) { continue }
        $newName = "Item$k"
        if ($ch.Name -cne $newName) { Add-Edit $ch.NameStart ($ch.NameStart + $ch.Name.Length) $newName }
        $k++
    }
    $m = Get-Direct $ContainerIdx $RxItems
    if ($m) { Add-Edit $m.Groups[1].Index ($m.Groups[1].Index + $m.Groups[1].Length) ([string]$k) }
}

# Replace an init value, or remove the whole init line when nothing is left.
function Set-Init {
    param($Entity, [string]$Code)
    $m = $Entity.InitM
    if ($Code.Trim()) {
        Add-Edit $m.Groups[1].Index ($m.Groups[1].Index + $m.Groups[1].Length) (ConvertTo-SqmString $Code)
    } else {
        $span = Get-LineSpan $m.Index ($m.Index + $m.Length)
        Add-Edit $span[0] $span[1] ''
    }
}

function Test-InsideRemoved {
    param([int]$Idx)
    $p = $script:Nodes[$Idx].Parent
    while ($p -ge 0) {
        if ($script:Removed.ContainsKey($p)) { return $true }
        $p = $script:Nodes[$p].Parent
    }
    $false
}

# Counts of broken items=N containers and dangling links - compared before and
# after the edit, so damage that was already there does not block the update.
function Get-SqmHealth {
    param([string]$T)
    $ns = [GolSqm.Parser]::Parse($T)
    $bad = 0
    $ids = @{}
    for ($i = 0; $i -lt $ns.Count; $i++) {
        $m = [GolSqm.Parser]::FindDirect($T, $ns, $i, $RxItems)
        if ($m) {
            $k = 0
            $ok = $true
            foreach ($c in $ns[$i].Children) {
                if (-not $RxItemName.IsMatch($ns[$c].Name)) { continue }
                if ($ns[$c].Name -cne "Item$k") { $ok = $false }
                $k++
            }
            if ([int]$m.Groups[1].Value -ne $k) { $ok = $false }
            if (-not $ok) { $bad++ }
        }
        if ($RxItemName.IsMatch($ns[$i].Name)) {
            $id = [GolSqm.Parser]::FindDirect($T, $ns, $i, $RxId)
            if ($id) { $ids[$id.Groups[1].Value] = $true }
        }
    }
    $dangling = 0
    for ($i = 0; $i -lt $ns.Count; $i++) {
        if ($ns[$i].Name -ne 'Links' -or $ns[$i].Parent -lt 0) { continue }
        if (@('Connections', 'CrewLinks') -notcontains $ns[$ns[$i].Parent].Name) { continue }
        foreach ($c in $ns[$i].Children) {
            if (-not $RxItemName.IsMatch($ns[$c].Name)) { continue }
            foreach ($rx in @($RxItem0, $RxItem1)) {
                $v = [GolSqm.Parser]::FindDirect($T, $ns, $c, $rx)
                if ($v -and -not $ids.ContainsKey($v.Groups[1].Value)) { $dangling++ }
            }
        }
    }
    [pscustomobject]@{ Bad = $bad; Dangling = $dangling }
}

function Add-Log {
    param([string]$Action, [string]$Subject, [string]$Details = '')
    $script:Logs.Add([pscustomobject]@{ Action = $Action; Subject = $Subject; Details = $Details })
}

function Format-Entity {
    param($E)
    $label = if ($E.Name) { "'{0}' {1}" -f $E.Name, $E.Type } else { $E.Type }
    'mission.sqm:{0}  {1}' -f $E.Line, $label
}

function Get-NormalCondition {
    param([string]$Code)
    $n = ($Code -replace '\s', '').ToLowerInvariant().TrimEnd(';')
    while ($n -match '^call\{(.*)\}$') { $n = $Matches[1].TrimEnd(';') }
    $n
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
$sqmPath = Join-Path $MissionDir 'mission.sqm'
if (-not (Test-Path -LiteralPath $sqmPath)) { Write-Action 'SKIP' 'mission.sqm' 'not found'; return }
try {
    $data = Import-PowerShellDataFile -LiteralPath $DataFile
} catch {
    Write-Action 'ERROR' 'LegacyObjects.psd1 could not be read' $_.Exception.Message
    return
}

$file = Read-GolText $sqmPath
$script:Text = $file.Text
if ($script:Text.StartsWith("`0raP")) { Write-Action 'SKIP' 'mission.sqm' 'binarized - save it un-binarized in 3DEN and run again'; return }
try {
    $script:Nodes = [GolSqm.Parser]::Parse($script:Text)
} catch {
    Write-Action 'ERROR' 'mission.sqm could not be parsed - legacy objects not converted' $_.Exception.Message
    return
}
$script:Starts = [GolSqm.Parser]::LineStarts($script:Text)
$script:Edits = [System.Collections.Generic.List[object]]::new()
$script:Logs = [System.Collections.Generic.List[object]]::new()
$script:Removed = @{}
$nodes = $script:Nodes

$rules = foreach ($r in $data.Rules) {
    [pscustomobject]@{
        Name      = $r.Name
        DataType  = $(if ($r.DataType) { $r.DataType } else { 'Object' })
        Types     = $(if ($r.Types) { @($r.Types) } else { @() })
        KeepTypes = $r.KeepTypes
        NameMatch = $r.NameMatch
        InitMatch = $r.InitMatch
        GearBox   = $r.GearBox
        Action    = $r.Action
        To        = $r.To
        ClearInit = [bool]$r.ClearInit
        Strip     = @(foreach ($p in @($r.Strip)) { if ($p) { [regex]::new($p, 'IgnoreCase') } })
    }
}
$sides = $data.Sides
$gearKinds = @($data.GearBoxKinds)

# Entities: placed objects, logics (modules, headless clients) and triggers.
$entities = [System.Collections.Generic.List[object]]::new()
for ($i = 0; $i -lt $nodes.Count; $i++) {
    if (-not $RxItemName.IsMatch($nodes[$i].Name)) { continue }
    $dt = Get-Direct $i $RxDataType
    if (-not $dt -or @('Object', 'Logic', 'Trigger') -notcontains $dt.Groups[1].Value) { continue }
    $attr = Get-Child $i 'Attributes'
    $nameM = Get-Direct $attr $RxName
    if (-not $nameM) { $nameM = Get-Direct $i $RxName }
    $initM = Get-Direct $attr $RxInit
    if (-not $initM) { $initM = Get-Direct $i $RxInit }
    $typeM = Get-Direct $i $RxType
    $entities.Add([pscustomobject]@{
            Idx      = $i
            DataType = $dt.Groups[1].Value
            Attr     = $attr
            NameM    = $nameM
            InitM    = $initM
            TypeM    = $typeM
            Name     = $(if ($nameM) { ConvertFrom-SqmString $nameM.Groups[1].Value } else { '' })
            Init     = $(if ($initM) { ConvertFrom-SqmString $initM.Groups[1].Value } else { '' })
            Type     = $(if ($typeM) { $typeM.Groups[1].Value } else { '' })
            Line     = (Get-LineNumber $nodes[$i].Start)
        })
}

# 1. Objects and logics -> first matching rule.
$deleteLogs = @{}
foreach ($e in $entities) {
    if ($e.DataType -eq 'Trigger') { continue }
    $rule = $null
    $side = ''
    foreach ($r in $rules) {
        if ($e.DataType -ne $r.DataType) { continue }
        if ($r.Types.Count -and $r.Types -notcontains $e.Type) { continue }
        if ($r.NameMatch -and $e.Name -notmatch $r.NameMatch) { continue }
        if ($r.InitMatch -and $e.Init -notmatch $r.InitMatch) { continue }
        if ($r.GearBox) {
            $g = $RxGear.Match($e.Init)
            if (-not $g.Success -or $g.Groups[1].Value -ne $r.GearBox) { continue }
            $side = $g.Groups[2].Value
        }
        $rule = $r
        break
    }
    $subject = Format-Entity $e

    if (-not $rule) {
        $g = $RxGear.Match($e.Init)
        if ($g.Success -and $gearKinds -contains $g.Groups[1].Value) {
            Add-Log 'WARN' $subject ("gear init '{0}' on a classname the mapper does not convert - check by hand" -f $g.Groups[1].Value)
        }
        continue
    }

    if ($rule.Action -eq 'Delete') {
        $script:Removed[$e.Idx] = $true
        $deleteLogs[$e.Idx] = @($subject, "$($rule.Name) - not used in FW4")
        continue
    }

    $notes = [System.Collections.Generic.List[string]]::new()
    $newType = $e.Type
    if ($rule.Action -eq 'Replace' -and -not ($rule.KeepTypes -and $e.Type -match $rule.KeepTypes)) {
        $newType = $rule.To
        if ($newType.Contains('{SIDE}')) {
            $suffix = if ($side) { $sides[$side] } else { $null }
            if (-not $suffix) {
                Add-Log 'WARN' $subject ("{0}: unknown side '{1}' in the gear init - left unchanged" -f $rule.Name, $side)
                continue
            }
            $newType = $newType.Replace('{SIDE}', $suffix)
        }
    }

    if ($e.InitM -and $rule.ClearInit) {
        Set-Init $e ''
        $notes.Add('init cleared (set by the class)')
    } elseif ($e.InitM -and $rule.Strip.Count) {
        $res = Remove-SqfStatements $e.Init $rule.Strip
        if ($null -eq $res) {
            if (@($rule.Strip | Where-Object { $_.IsMatch($e.Init) }).Count) {
                Add-Log 'WARN' $subject "$($rule.Name): init could not be split safely (comments / brackets) - remove the old calls by hand"
            }
        } elseif ($res.Removed.Count) {
            Set-Init $e $res.Code
            $notes.Add('init: removed ' + (($res.Removed | ForEach-Object { Format-Short $_ }) -join ' | '))
        }
    }

    if ($newType -cne $e.Type) {
        $g = $e.TypeM.Groups[1]
        Add-Edit $g.Index ($g.Index + $g.Length) $newType
        Add-Log 'REPLACE' ('{0} -> {1}' -f $subject, $newType) (@("$($rule.Name)") + $notes -join '; ')
    } elseif ($notes.Count) {
        Add-Log 'UPDATE' $subject (@("$($rule.Name)") + $notes -join '; ')
    }
}

# 2. Deletions. A group whose units are all deleted goes too (3DEN does not keep empty groups).
if ($script:Removed.Count) {
    do {
        $grew = $false
        foreach ($r in @($script:Removed.Keys)) {
            $c = $nodes[$r].Parent
            if ($c -lt 0) { continue }
            $gi = $nodes[$c].Parent
            if ($gi -lt 0 -or $script:Removed.ContainsKey($gi) -or -not $RxItemName.IsMatch($nodes[$gi].Name)) { continue }
            $gdt = Get-Direct $gi $RxDataType
            if (-not $gdt -or $gdt.Groups[1].Value -ne 'Group') { continue }
            $all = $true
            foreach ($ch in $nodes[$c].Children) {
                if ($RxItemName.IsMatch($nodes[$ch].Name) -and -not $script:Removed.ContainsKey($ch)) { $all = $false; break }
            }
            if ($all) {
                $script:Removed[$gi] = $true
                $deleteLogs[$gi] = @(('mission.sqm:{0}  group' -f (Get-LineNumber $nodes[$gi].Start)), 'no units left')
                $grew = $true
            }
        }
    } while ($grew)

    $removedIds = @{}
    $containers = @{}
    foreach ($r in @($script:Removed.Keys | Sort-Object)) {
        if (Test-InsideRemoved $r) { continue }
        $span = Get-BlockSpan $r
        Add-Edit $span[0] $span[1] ''
        $containers[$nodes[$r].Parent] = $true
        for ($j = $r; $j -lt $nodes.Count -and $nodes[$j].Start -lt $nodes[$r].Close; $j++) {
            if (-not $RxItemName.IsMatch($nodes[$j].Name)) { continue }
            $id = Get-Direct $j $RxId
            if ($id) { $removedIds[$id.Groups[1].Value] = $true }
        }
    }
    foreach ($r in ($deleteLogs.Keys | Sort-Object)) { Add-Log 'DELETE' $deleteLogs[$r][0] $deleteLogs[$r][1] }
    foreach ($c in @($containers.Keys)) { if ($c -ge 0) { Add-RenumberEdits $c $script:Removed } }

    # Sync / crew links that point at a deleted entity.
    for ($i = 0; $i -lt $nodes.Count; $i++) {
        $n = $nodes[$i]
        if ($n.Name -ne 'Links' -or $n.Parent -lt 0) { continue }
        if (@('Connections', 'CrewLinks') -notcontains $nodes[$n.Parent].Name) { continue }
        if ($script:Removed.ContainsKey($n.Parent) -or (Test-InsideRemoved $n.Parent)) { continue }
        $gone = @{}
        foreach ($c in $n.Children) {
            if (-not $RxItemName.IsMatch($nodes[$c].Name)) { continue }
            $a = Get-Direct $c $RxItem0
            $b = Get-Direct $c $RxItem1
            $a = if ($a) { $a.Groups[1].Value } else { '' }
            $b = if ($b) { $b.Groups[1].Value } else { '' }
            if (-not ($removedIds.ContainsKey($a) -or $removedIds.ContainsKey($b))) { continue }
            $span = Get-BlockSpan $c
            Add-Edit $span[0] $span[1] ''
            $gone[$c] = $true
            Add-Log 'UNLINK' ('mission.sqm:{0}  {1} link id {2} <-> id {3}' -f (Get-LineNumber $nodes[$c].Start), $nodes[$n.Parent].Name, $a, $b) 'linked entity was deleted'
        }
        if ($gone.Count) { Add-RenumberEdits $i $gone }
    }
}

# 3. Headless clients -> HC, HC2, HC3 ...
$hc = $data.HeadlessClient
if ($hc) {
    $hcNames = @($hc.Names)
    $hcs = @($entities | Where-Object { $_.Type -eq $hc.Type -and -not $script:Removed.ContainsKey($_.Idx) })
    $otherNames = @{}
    foreach ($e in $entities) { if ($e.Name -and $e.Type -ne $hc.Type) { $otherNames[$e.Name.ToLowerInvariant()] = $true } }
    $taken = @{}
    $rename = [System.Collections.Generic.List[object]]::new()
    foreach ($e in $hcs) {
        if ($hcNames -ccontains $e.Name -and -not $taken.ContainsKey($e.Name.ToLowerInvariant())) { $taken[$e.Name.ToLowerInvariant()] = $true }
        else { $rename.Add($e) }
    }
    foreach ($e in $rename) {
        $free = $hcNames | Where-Object { -not $taken.ContainsKey($_.ToLowerInvariant()) -and -not $otherNames.ContainsKey($_.ToLowerInvariant()) } | Select-Object -First 1
        if (-not $free) { Add-Log 'WARN' (Format-Entity $e) 'no free headless client name (HC, HC2, ...) - rename by hand'; continue }
        $taken[$free.ToLowerInvariant()] = $true
        if ($e.NameM) {
            $g = $e.NameM.Groups[1]
            Add-Edit $g.Index ($g.Index + $g.Length) ('"' + $free + '"')
        } elseif ($e.TypeM) {
            $indent = [regex]::Match($script:Text.Substring($e.TypeM.Index, $e.TypeM.Length), '^[ \t]*').Value
            $nl = if ($script:Text.Contains("`r`n")) { "`r`n" } else { "`n" }
            Add-Edit $e.TypeM.Index $e.TypeM.Index ($indent + 'name="' + $free + '";' + $nl)
        } else { continue }
        $old = if ($e.Name) { "'$($e.Name)'" } else { 'no name' }
        Add-Log 'UPDATE' (Format-Entity $e) ("headless client renamed {0} -> '{1}'" -f $old, $free)
    }
}

# 4. Trigger conditions.
if ($data.Triggers) {
    $legacy = @($data.Triggers.Legacy | ForEach-Object { Get-NormalCondition $_ })
    $newCondition = ConvertTo-SqmString (@($data.Triggers.Condition) -join "`n")
    foreach ($e in $entities) {
        if ($e.DataType -ne 'Trigger') { continue }
        $m = Get-Direct $e.Attr $RxCondition
        if (-not $m) { $m = Get-Direct $e.Idx $RxCondition }
        if (-not $m) { continue }
        $norm = Get-NormalCondition (ConvertFrom-SqmString $m.Groups[1].Value)
        $subject = if ($e.Name) { "mission.sqm:{0}  trigger '{1}'" -f $e.Line, $e.Name } else { 'mission.sqm:{0}  trigger' -f $e.Line }
        if ($legacy -contains $norm) {
            Add-Edit $m.Groups[1].Index ($m.Groups[1].Index + $m.Groups[1].Length) $newCondition
            Add-Log 'UPDATE' $subject 'condition -> isServer && GW ground / aircraft player check'
        } elseif ($norm.Contains('{(isnull(objectparent_x))}countthislist')) {
            Add-Log 'WARN' $subject 'old player-in-vehicle condition combined with other code - update by hand'
        }
    }
}

# ---------------------------------------------------------------------------
# Apply, verify, save.
# ---------------------------------------------------------------------------
if ($script:Edits.Count -eq 0) {
    foreach ($l in $script:Logs) { Write-Action $l.Action $l.Subject $l.Details }
    Write-Log '  No legacy objects found.'
    return
}
try {
    $newText = Invoke-Edits $script:Text $script:Edits
    $before = Get-SqmHealth $script:Text
    $after = Get-SqmHealth $newText
} catch {
    Write-Action 'ERROR' 'mission.sqm: legacy object conversion failed - file NOT changed' $_.Exception.Message
    return
}
if ($after.Bad -gt $before.Bad -or $after.Dangling -gt $before.Dangling) {
    Write-Action 'ERROR' 'mission.sqm: legacy object conversion failed verification - file NOT changed' `
        ('broken item lists {0} -> {1}, dangling links {2} -> {3}' -f $before.Bad, $after.Bad, $before.Dangling, $after.Dangling)
    return
}
try {
    Write-GolText $sqmPath $newText $file.Bom
} catch {
    Write-Action 'ERROR' 'mission.sqm could not be saved' $_.Exception.Message
    return
}
foreach ($l in $script:Logs) { Write-Action $l.Action $l.Subject $l.Details }
