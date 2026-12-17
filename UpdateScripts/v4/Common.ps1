# Common.ps1  (Framework 4 updater)
# Shared console + log formatting, dot-sourced by every v4 script so the output
# looks the same as ObsoleteMods\Remove-ObsoleteMods.ps1.
#
#   Write-Log    : plain line     -> console + .log
#   Write-Action : one change     -> console + .log + .csv row
#   Write-Step   : step header    -> console + .log
#   Log-Message  : legacy helper  -> picks ERROR / WARN / plain line from the text
#
# Master-Update.ps1 sets $global:GolUpdate (log path, mission, collected actions).
# When a step script is run on its own, its -LogFile parameter is used instead.

if (-not $global:GolUpdate) {
    $global:GolUpdate = @{
        LogPath = $null
        Mission = ''
        Step    = ''
        Actions = [System.Collections.Generic.List[object]]::new()
    }
}

$script:GolActionColors = @{
    'BACKUP' = 'Cyan'; 'COPY' = 'Green'; 'REPLACE' = 'Green'; 'UPDATE' = 'Green'; 'RESTORE' = 'Green'
    'DELETE' = 'Magenta'; 'KEEP' = 'DarkGray'; 'SETTINGS' = 'Cyan'
    'WARN' = 'Yellow'; 'SKIP' = 'Yellow'; 'ERROR' = 'Red'
}

function Get-GolLogPath {
    if ($global:GolUpdate.LogPath) { return $global:GolUpdate.LogPath }
    if ($LogFile) { return $LogFile }
    return $null
}

function Write-Log {
    param([string]$Message, [string]$Color = 'Gray', [switch]$NoConsole)
    if (-not $NoConsole) { Write-Host $Message -ForegroundColor $Color }
    $path = Get-GolLogPath
    if ($path) {
        $line = '[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date), $Message
        try {
            [System.IO.File]::AppendAllText($path, $line + "`r`n", [System.Text.UTF8Encoding]::new($true))
        } catch {
            Write-Host "  (could not write log: $($_.Exception.Message))" -ForegroundColor DarkYellow
        }
    }
}

function Write-Action {
    param([string]$Action, [string]$Subject, [string]$Details = '')
    $text = '  {0,-12} {1}' -f $Action, $Subject
    if ($Details) { $text += "  | $Details" }
    $color = if ($script:GolActionColors.ContainsKey($Action)) { $script:GolActionColors[$Action] } else { 'Gray' }
    Write-Log $text $color
    $global:GolUpdate.Actions.Add([pscustomobject]@{
            Time    = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
            Mission = $global:GolUpdate.Mission
            Step    = $global:GolUpdate.Step
            Action  = $Action
            Subject = $Subject
            Details = $Details
        })
}

function Write-Step {
    param([int]$Index, [int]$Total, [string]$Title)
    $global:GolUpdate.Step = $Title
    Write-Log ''
    Write-Log ('=== Step {0}/{1}: {2} ===' -f $Index, $Total, $Title) 'Cyan'
}

# Older step messages are free text. Route obvious failures / warnings to
# ERROR / WARN so they are colored and counted; everything else is a plain line.
function Log-Message {
    param([string]$Message)
    if ($Message -match '(?i)\b(failed|error)\b') { Write-Action 'ERROR' $Message }
    elseif ($Message -match '(?i)\b(warning|skipped)\b') { Write-Action 'WARN' $Message }
    else { Write-Log "  $Message" }
}

# ---------------------------------------------------------------------------
# Text files. Windows PowerShell 5.1 Get-Content reads BOM-less files as ANSI,
# so UTF-8 text (e.g. a trademark sign) turned into mojibake every time a file was saved.
# Read as UTF-8 (ANSI fallback for files that are not valid UTF-8) and write
# UTF-8 back, keeping the original BOM state.
# ---------------------------------------------------------------------------
$script:GolUtf8Strict = [System.Text.UTF8Encoding]::new($false, $true)
$script:GolCp1252Strict = [System.Text.Encoding]::GetEncoding(1252, [System.Text.EncoderFallback]::ExceptionFallback, [System.Text.DecoderFallback]::ExceptionFallback)

function Read-GolText {
    param([string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $start = if ($bom) { 3 } else { 0 }
    try {
        $text = $script:GolUtf8Strict.GetString($bytes, $start, $bytes.Length - $start)
    } catch {
        $text = [System.Text.Encoding]::GetEncoding(1252).GetString($bytes, $start, $bytes.Length - $start)
    }
    [pscustomobject]@{ Text = $text; Bom = $bom }
}

function Write-GolText {
    param([string]$Path, [string]$Text, [bool]$Bom = $false)
    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UTF8Encoding]::new($Bom))
}

# Reverses UTF-8 text that was decoded as Windows-1252 (one or more times),
# e.g. a trademark sign that turned into 3, then 6 garbage characters. Only runs of
# non-ASCII characters that decode to valid UTF-8 are touched, so normal accented
# text (Swedish, Czech, French letters) is left alone.
function Repair-GolMojibake {
    param([string]$Text)
    $count = 0
    $hits = [ref]0
    for ($pass = 0; $pass -lt 4; $pass++) {
        $hits.Value = 0
        $Text = [regex]::Replace($Text, '[^\x00-\x7F]{2,}', [System.Text.RegularExpressions.MatchEvaluator]{
                param($m)
                try {
                    $decoded = $script:GolUtf8Strict.GetString($script:GolCp1252Strict.GetBytes($m.Value))
                } catch {
                    return $m.Value
                }
                if ($decoded -ceq $m.Value) { return $m.Value }
                $hits.Value++
                return $decoded
            })
        if ($hits.Value -eq 0) { break }
        $count += $hits.Value
    }
    [pscustomobject]@{ Text = $Text; Count = $count }
}
