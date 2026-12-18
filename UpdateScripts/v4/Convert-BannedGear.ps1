# Convert-BannedGear.ps1  (Framework 4)
# Replaces banned gear (HLC) in the CustomGear kits with supported classnames.
# What is replaced lives in GearReplacements.psd1 (the mapper):
#   - banned weapons -> supported weapon; the magazines of that slot
#     (_rifle_mag / _rifle_mag_tr ...) are ALWAYS set to match the new weapon
#   - banned magazines next to a supported weapon -> that weapon's magazines
#   - banned attachments (_sight, _bipod ..., weapon array slots 2-5) -> ""
#   - banned GL rounds (_glHE, _glsmokeX ...) -> supported rounds or ""
# Anything banned that cannot be resolved is left as it is and logged as WARN
# with file:line. _blackList and comments are never touched.
# Kits are single-line assignments ("_rifle = [...];"), handled line by line.
# Safe to run more than once - a converted kit has nothing left to change.
param(
    [string]$LogFile,
    [string]$MissionDir,
    [string]$DataFile
)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$MissionDir = (Resolve-Path -LiteralPath $MissionDir).Path
if (-not $DataFile) { $DataFile = Join-Path $ScriptDir 'GearReplacements.psd1' }

. (Join-Path $ScriptDir 'Common.ps1')

$RxAssign = [regex]'^(?<ind>\s*)(?<var>_\w+)(?<eq>\s*=\s*)(?<val>.+?)(?<end>;\s*(?://.*)?)$'
$RxLiteral = [regex]'"([^"]*)"'
# Weapon value shapes: [<options>, attachments...] or a bare "classname".
# <options> is "cls", ["a","b"] or selectRandom ["a","b"].
$RxWeaponArray = [regex]'^(?<pre>\[\s*(?:selectRandom\s*)?)(?<opts>"[^"]*"|\[[^\]]*\])(?<rest>.*)$'
$RxWeaponBare = [regex]'^(?<opts>"[^"]*")(?<rest>\s*)$'

function Test-Banned {
    param([string]$Class)
    $Class -match $script:Data.BannedPattern
}

function Get-MagPair {
    param([string]$Weapon, [string]$MagSet)
    if ($MagSet) { return @($script:Data.MagSets[$MagSet]) }
    if ($Weapon -and $script:Data.WeaponMags.ContainsKey($Weapon)) { return @($script:Data.WeaponMags[$Weapon]) }
    return $null
}

# Magazine family of a weapon option: its MagSet family, else the family of its
# catalog magazine, else that magazine itself.
function Get-MagKey {
    param([string]$Weapon, [string]$MagSet)
    if ($MagSet) {
        if ($script:Data.MagFamilies.ContainsKey($MagSet)) { return $script:Data.MagFamilies[$MagSet] }
        return $MagSet
    }
    $pair = Get-MagPair $Weapon $null
    if (-not $pair) { return $null }
    if ($script:MagKeyByMag.ContainsKey($pair[0])) { return $script:MagKeyByMag[$pair[0]] }
    return $pair[0]
}

function Get-RuleMagSet {
    param([string]$Magazine)
    foreach ($rule in $script:Data.MagazineRules) {
        if ($Magazine -match $rule[0]) { return $rule[1] }
    }
    return $null
}

# Replaces banned literals inside a value: exact map first, anything else
# banned -> "" when $EmptyBanned.
function Convert-Literals {
    param([string]$Value, [hashtable]$Map, [bool]$EmptyBanned)
    $RxLiteral.Replace($Value, {
            param($m)
            $cls = $m.Groups[1].Value
            if ($Map -and $Map.ContainsKey($cls)) { return '"' + $Map[$cls] + '"' }
            if ($EmptyBanned -and (Test-Banned $cls)) { return '""' }
            return $m.Value
        })
}

# One weapon slot value. Returns the new value and the weapon state used to
# pair the slot's magazines.
function Convert-WeaponValue {
    param([string]$Value, [string]$Where)
    $state = @{ Weapon = $null; MagSet = $null; Replaced = $false; Weapons = 0; Attachments = 0 }
    $m = $RxWeaponArray.Match($Value)
    if (-not $m.Success) { $m = $RxWeaponBare.Match($Value) }
    if (-not $m.Success) {
        if ($RxLiteral.Matches($Value) | Where-Object { Test-Banned $_.Groups[1].Value }) {
            Add-Warn $Where "banned weapon in a value that is not understood - fix by hand: $Value"
        }
        return @{ Value = $Value; State = $state }
    }

    $optsText = $m.Groups['opts'].Value
    $options = New-Object System.Collections.Generic.List[object]
    foreach ($lit in $RxLiteral.Matches($optsText)) {
        $cls = $lit.Groups[1].Value
        if (Test-Banned $cls) {
            if ($script:Data.Weapons.ContainsKey($cls)) {
                $r = $script:Data.Weapons[$cls]
                $options.Add(@{ Class = $r[0]; MagSet = $r[1]; From = $cls })
            } else {
                $options.Add(@{ Class = $cls; MagSet = $null; From = $cls; Unknown = $true })
            }
        } else {
            $options.Add(@{ Class = $cls; MagSet = $null; From = $null })
        }
    }

    $known = @($options | Where-Object { -not $_.Unknown })
    $unknown = @($options | Where-Object { $_.Unknown })
    if ($unknown.Count -gt 0 -and $known.Count -eq 0) {
        Add-Warn $Where "no replacement for banned weapon $(($unknown | ForEach-Object { $_.Class }) -join ', ') - add it to GearReplacements.psd1"
        return @{ Value = $Value; State = $state }
    }
    foreach ($u in $unknown) { Add-Note $Where "dropped banned weapon $($u.Class) (no replacement, other options kept)" }

    # Keep only options that load the same magazines as the first one.
    $first = $known[0]
    $firstKey = Get-MagKey $first.Class.ToLower() $first.MagSet
    $kept = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    $replacedAny = @($known | Where-Object { $_.From }).Count -gt 0
    foreach ($o in $known) {
        if ($seen.ContainsKey($o.Class)) { continue }
        if (-not [object]::ReferenceEquals($o, $first)) {
            $key = Get-MagKey $o.Class.ToLower() $o.MagSet
            if ($o.From) {
                if (-not $firstKey) {
                    Add-Warn $Where "kept $($o.Class) next to $($first.Class) - magazine match unknown, verify"
                } elseif ($key -ne $firstKey) {
                    Add-Note $Where "dropped $($o.From) (would be $($o.Class), different magazine than $($first.Class))"
                    continue
                }
            } elseif ($replacedAny -and $key -and $firstKey -and $key -ne $firstKey) {
                Add-Warn $Where "$($o.Class) uses a different magazine than $($first.Class) - verify"
            }
        }
        $seen[$o.Class] = $true
        $kept.Add($o)
    }

    $changedOpts = $kept.Count -ne $options.Count -or @($kept | Where-Object { $_.From }).Count -gt 0
    if ($changedOpts) {
        if ($optsText.StartsWith('[')) {
            $sep = if ($optsText -match '",\s+"') { '", "' } else { '","' }
            $newOpts = '["' + (($kept | ForEach-Object { $_.Class }) -join $sep) + '"]'
        } else {
            $newOpts = '"' + $kept[0].Class + '"'
        }
        foreach ($o in @($kept | Where-Object { $_.From })) { Add-Note $Where "$($o.From) -> $($o.Class)" }
    } else {
        $newOpts = $optsText
    }

    $rest = $m.Groups['rest'].Value
    $newRest = Convert-Literals $rest $null $true
    if ($newRest -ne $rest) {
        $state.Attachments = @($RxLiteral.Matches($rest) | Where-Object { Test-Banned $_.Groups[1].Value }).Count
        Add-Note $Where "emptied $($state.Attachments) banned attachment(s)"
    }

    $state.Weapon = $kept[0].Class.ToLower()
    $state.MagSet = $kept[0].MagSet
    $state.Replaced = [bool]$kept[0].From
    $state.Weapons = @($kept | Where-Object { $_.From }).Count
    $pre = ''
    if ($m.Groups['pre'].Success) { $pre = $m.Groups['pre'].Value }
    return @{ Value = $pre + $newOpts + $newRest; State = $state }
}

function Add-Warn {
    param([string]$Where, [string]$Message)
    $script:Warns.Add(@($Where, $Message))
}

function Add-Note {
    param([string]$Where, [string]$Message)
    $script:Notes.Add("    $Where  $Message")
}

# ---------------------------------------------------------------------------
$gearDir = Join-Path $MissionDir 'CustomGear'
if (-not (Test-Path -LiteralPath $gearDir -PathType Container)) { Write-Action 'SKIP' 'CustomGear' 'folder not found'; return }
try {
    $script:Data = Import-PowerShellDataFile -LiteralPath $DataFile
} catch {
    Write-Action 'ERROR' 'GearReplacements.psd1 could not be read' $_.Exception.Message
    return
}

$slotSet = @{}
$script:MagKeyByMag = @{}
foreach ($set in $script:Data.MagSets.Keys) {
    $fam = if ($script:Data.MagFamilies.ContainsKey($set)) { $script:Data.MagFamilies[$set] } else { $set }
    foreach ($mag in $script:Data.MagSets[$set]) { if (-not $script:MagKeyByMag.ContainsKey($mag)) { $script:MagKeyByMag[$mag] = $fam } }
}
foreach ($s in $script:Data.WeaponSlots) { $slotSet[$s] = $true }
$attachSet = @{}
foreach ($a in $script:Data.AttachmentVars) { $attachSet[$a] = $true }
$MagFallback = @{ '_rifleC' = '_rifle'; '_rifleGL' = '_rifle'; '_rifleL' = '_rifle'; '_rifleMarksman' = '_rifle'; '_pdw' = '_rifleC' }
$RxMagVar = [regex]('^(?<slot>' + (($script:Data.WeaponSlots | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')_mag(?<tr>_tr)?$')

$anything = $false
foreach ($file in Get-ChildItem -LiteralPath $gearDir -Filter '*.sqf' -File) {
    $rel = "CustomGear\$($file.Name)"
    $src = Read-GolText $file.FullName
    if ($src.Text -notmatch ('"' + $script:Data.BannedPattern.TrimStart('^'))) { continue }

    $script:Warns = New-Object System.Collections.Generic.List[object]
    $script:Notes = New-Object System.Collections.Generic.List[string]
    $parts = [regex]::Split($src.Text, '(\r?\n)')
    $count = @{ Weapons = 0; Mags = 0; Attachments = 0; Other = 0 }

    # Pass 1: classify lines, convert weapons (and aliases like _rifleL = _rifle).
    $lines = New-Object System.Collections.Generic.List[object]
    $inBlock = $false
    for ($i = 0; $i -lt $parts.Count; $i += 2) {
        $text = $parts[$i]
        $info = @{ Index = $i; LineNo = $i / 2 + 1; Kind = 'other'; Match = $null }
        $trim = $text.Trim()
        if ($inBlock) {
            $info.Kind = 'comment'
            if ($trim.Contains('*/')) { $inBlock = $false }
        } elseif ($trim.StartsWith('//')) {
            $info.Kind = 'comment'
        } elseif ($trim.StartsWith('/*')) {
            $info.Kind = 'comment'
            if (-not $trim.Contains('*/')) { $inBlock = $true }
        } else {
            $am = $RxAssign.Match($text)
            if ($am.Success) { $info.Match = $am; $info.Kind = 'assign' }
        }
        $lines.Add($info)
    }

    $states = @{}      # slot -> list of @{ Line; State }
    foreach ($info in $lines) {
        if ($info.Kind -ne 'assign') { continue }
        $var = $info.Match.Groups['var'].Value
        $val = $info.Match.Groups['val'].Value
        if (-not $slotSet.ContainsKey($var)) { continue }
        $where = "${rel}:$($info.LineNo)"
        if (-not $states.ContainsKey($var)) { $states[$var] = New-Object System.Collections.Generic.List[object] }
        if ($val -match '^\s*(_\w+)\s*$' -and $slotSet.ContainsKey($Matches[1])) {
            $srcSlot = $Matches[1]
            $prev = @($states[$srcSlot] | Where-Object { $_.Line -lt $info.LineNo }) | Select-Object -Last 1
            if ($prev) { $states[$var].Add(@{ Line = $info.LineNo; Index = $info.Index; Ind = $info.Match.Groups['ind'].Value; State = $prev.State }) }
            continue
        }
        $res = Convert-WeaponValue $val $where
        $states[$var].Add(@{ Line = $info.LineNo; Index = $info.Index; Ind = $info.Match.Groups['ind'].Value; State = $res.State })
        if ($res.Value -ne $val) {
            $g = $info.Match.Groups
            $parts[$info.Index] = $g['ind'].Value + $var + $g['eq'].Value + $res.Value + $g['end'].Value
            $count.Weapons += $res.State.Weapons
            $count.Attachments += $res.State.Attachments
        }
    }

    # Pass 2: magazines, attachments, GL rounds, leftovers.
    $magLines = @{}
    foreach ($info in $lines) {
        $where = "${rel}:$($info.LineNo)"
        if ($info.Kind -eq 'other') {
            if ($RxLiteral.Matches($parts[$info.Index]) | Where-Object { Test-Banned $_.Groups[1].Value }) {
                Add-Warn $where 'banned classname outside a one-line assignment - fix by hand'
            }
            continue
        }
        if ($info.Kind -ne 'assign') { continue }
        $g = $info.Match.Groups
        $var = $g['var'].Value
        $val = $g['val'].Value
        if ($slotSet.ContainsKey($var) -or $var -eq '_blackList') { continue }
        $banned = @($RxLiteral.Matches($val) | ForEach-Object { $_.Groups[1].Value } | Where-Object { Test-Banned $_ })
        $newVal = $val

        $mm = $RxMagVar.Match($var)
        if ($mm.Success) {
            $slot = $mm.Groups['slot'].Value
            $tr = [int]$mm.Groups['tr'].Success
            if (-not $magLines.ContainsKey($slot)) { $magLines[$slot] = 0 }
            $magLines[$slot]++
            $state = $null
            if ($states.ContainsKey($slot)) {
                $prev = @($states[$slot] | Where-Object { $_.Line -lt $info.LineNo }) | Select-Object -Last 1
                if (-not $prev) { $prev = @($states[$slot]) | Select-Object -First 1 }
                if ($prev) { $state = $prev.State }
            }
            $pair = $null
            if ($state -and $state.Replaced) {
                $pair = Get-MagPair $null $state.MagSet
            } elseif ($banned.Count -gt 0) {
                if ($state) { $pair = Get-MagPair $state.Weapon $null }
                if (-not $pair) {
                    $set = Get-RuleMagSet $banned[0]
                    if ($set) {
                        $pair = Get-MagPair $null $set
                        $w = if ($state -and $state.Weapon) { $state.Weapon } else { 'no weapon' }
                        Add-Warn $where "$($banned[0]) -> $($pair[$tr]) by magazine rule ($w) - verify it fits"
                    } else {
                        Add-Warn $where "no replacement for banned magazine $($banned[0]) - add a rule to GearReplacements.psd1"
                    }
                }
            }
            if ($pair) { $newVal = '"' + $pair[$tr] + '"' }
            if ($newVal -ne $val) {
                $count.Mags++
                Add-Note $where "$var $val -> $newVal"
            }
        } elseif ($banned.Count -gt 0) {
            $newVal = Convert-Literals $val $script:Data.Grenades $attachSet.ContainsKey($var)
            if ($newVal -ne $val) {
                if ($attachSet.ContainsKey($var)) { $count.Attachments++ } else { $count.Other++ }
                Add-Note $where "$var $val -> $newVal"
            }
            $left = @($RxLiteral.Matches($newVal) | ForEach-Object { $_.Groups[1].Value } | Where-Object { Test-Banned $_ })
            if ($left.Count -gt 0) {
                $set = if ($var -match '_mag') { Get-RuleMagSet $left[0] } else { $null }
                if ($set) {
                    $pair = Get-MagPair $null $set
                    $newVal = '"' + $pair[0] + '"'
                    $count.Mags++
                    Add-Warn $where "$var $($left[0]) -> $($pair[0]) by magazine rule - verify it fits"
                } else {
                    Add-Warn $where "no replacement for banned $($left -join ', ') in $var - fix by hand"
                }
            }
        }
        if ($newVal -ne $val) {
            $parts[$info.Index] = $g['ind'].Value + $var + $g['eq'].Value + $newVal + $g['end'].Value
        }
    }

    # A slot without its own _X_mag uses another slot's magazines (GW Gear
    # isNilCheck.hpp: _rifleC_mag -> _rifle_mag ...). If that is a different
    # magazine than the replaced weapon needs, write the slot's own magazines.
    $inserted = New-Object System.Collections.Generic.List[int]
    foreach ($slot in @($states.Keys)) {
        $list = $states[$slot].ToArray()
        $replaced = @($list | Where-Object { $_.State.Replaced })
        if ($replaced.Count -eq 0) { continue }
        $n = if ($magLines.ContainsKey($slot)) { $magLines[$slot] } else { 0 }
        if ($n -eq 0) {
            $fb = $MagFallback[$slot]
            while ($fb -and -not $magLines.ContainsKey($fb)) { $fb = $MagFallback[$fb] }
            $fbKey = $null
            if ($fb -and $states.ContainsKey($fb)) {
                $fbState = ($states[$fb].ToArray() | Select-Object -Last 1).State
                $fbKey = Get-MagKey $fbState.Weapon $fbState.MagSet
            }
            foreach ($r in $replaced) {
                $pair = Get-MagPair $null $r.State.MagSet
                if ($fbKey -and $fbKey -eq (Get-MagKey $null $r.State.MagSet)) { continue }
                $nl = if ($r.Index + 1 -lt $parts.Count -and $parts[$r.Index + 1]) { $parts[$r.Index + 1] } else { "`r`n" }
                $parts[$r.Index] += $nl + $r.Ind + "${slot}_mag = `"$($pair[0])`";" + $nl + $r.Ind + "${slot}_mag_tr = `"$($pair[1])`";"
                $inserted.Add($r.Line)
                $count.Mags += 2
                Add-Note "${rel}:$($r.Line)" "added ${slot}_mag / ${slot}_mag_tr ($($pair[0]))"
            }
            continue
        }
        $balls = @($list | ForEach-Object { Get-MagKey $_.State.Weapon $_.State.MagSet } | Where-Object { $_ } | Select-Object -Unique)
        if ($balls.Count -gt 1 -and $n -lt $list.Count) {
            Add-Warn "${rel}:$($list[0].Line)" "$slot has weapons with different magazines ($($balls -join ', ')) but fewer ${slot}_mag lines - verify every branch"
        }
    }

    # Line numbers in the log are those of the saved file (2 lines per insert).
    $fixLine = {
        param($m)
        $line = [int]$m.Groups[1].Value
        ':' + ($line + 2 * @($inserted | Where-Object { $_ -lt $line }).Count)
    }
    $rxLine = [regex]('(?<=^\s*' + [regex]::Escape($rel) + '):(\d+)')

    $newText = $parts -join ''
    if ($newText -ne $src.Text -or $script:Warns.Count -gt 0) { $anything = $true }
    if ($newText -ne $src.Text) {
        try {
            Write-GolText $file.FullName $newText $src.Bom
            $summary = '{0} weapon(s), {1} magazine(s), {2} attachment(s)' -f $count.Weapons, $count.Mags, $count.Attachments
            if ($count.Other) { $summary += ", $($count.Other) other" }
            Write-Action 'UPDATE' $rel ($summary + ' replaced (banned gear)')
            foreach ($n in $script:Notes) { Write-Log $rxLine.Replace($n, $fixLine) -NoConsole }
        } catch {
            Write-Action 'ERROR' "$rel could not be saved" $_.Exception.Message
        }
    }
    foreach ($w in $script:Warns) { Write-Action 'WARN' $rxLine.Replace($w[0], $fixLine) $w[1] }
}

if (-not $anything) { Write-Log '  No banned gear found.' }
