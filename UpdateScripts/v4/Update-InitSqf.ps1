# Update-InitSqf.ps1  (Framework 4)
# Decides what happens to the mission's init.sqf.
#
#   Has the "Initialization script for FW." header -> framework-style init that only holds
#       mission code (tasks, triggers, ...). KEPT. When migrating, Process-MissionFiles
#       afterwards rewrites legacy script calls in it.
#   No header -> old framework init full of framework scripts. REPLACED with the template
#       init.sqf; the original stays in the mission backup.
#   Missing -> copied from the template.
param(
    [string]$MissionDir,
    [string]$TemplateDir,
    [string]$BackupDir,
    [string]$LogFile
)

. (Join-Path $PSScriptRoot 'Common.ps1')

$Marker = 'Initialization script for FW.'
$missionInit = Join-Path $MissionDir 'init.sqf'
$templateInit = Join-Path $TemplateDir 'init.sqf'

if (-not (Test-Path -LiteralPath $templateInit -PathType Leaf)) {
    Write-Action 'ERROR' 'Template init.sqf not found' $templateInit
    return
}

if (-not (Test-Path -LiteralPath $missionInit -PathType Leaf)) {
    Copy-Item -LiteralPath $templateInit -Destination $missionInit -Force -ErrorAction Stop
    Write-Action 'COPY' 'init.sqf' 'missing - fresh template copy'
    return
}

$content = [System.IO.File]::ReadAllText($missionInit)
if ($content.Contains($Marker)) {
    if ((Get-FileHash -LiteralPath $missionInit).Hash -eq (Get-FileHash -LiteralPath $templateInit).Hash) {
        Write-Action 'KEEP' 'init.sqf' 'already matches template'
    } else {
        $lines = @($content -split "`r?`n").Count
        Write-Action 'KEEP' 'init.sqf' "framework init with mission code ($lines lines) - kept"
    }
    return
}

$where = ''
if ($BackupDir) {
    $where = Join-Path $BackupDir 'init.sqf'
} elseif ($content.Trim()) {
    # No mission backup - keep the original next to the logs so nothing is lost.
    $where = Join-Path (Split-Path -Parent $LogFile) ('init_original_{0}.sqf' -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
    Copy-Item -LiteralPath $missionInit -Destination $where -Force -ErrorAction Stop
}
Copy-Item -LiteralPath $templateInit -Destination $missionInit -Force -ErrorAction Stop
if (-not $content.Trim()) {
    Write-Action 'REPLACE' 'init.sqf' 'was empty - fresh template copy'
    return
}
Write-Action 'REPLACE' 'init.sqf' "old framework init (no '$Marker' header) - fresh template copy"
Write-Action 'WARN' 'Old init.sqf replaced - move mission-specific code (tasks etc.) back by hand' "original: $where"
