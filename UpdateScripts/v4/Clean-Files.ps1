param(
    [string[]]$FilesToDelete,
    [string]$LogFile,
    [string]$MissionDir,
    [switch]$KeepLoadImages
)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
if (-not $MissionDir) {
    $MissionDir = Split-Path -Parent $ScriptDir
    if (-not (Test-Path -LiteralPath (Join-Path $MissionDir "mission.sqm")) -and (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $MissionDir) "mission.sqm"))) {
        $MissionDir = Split-Path -Parent $MissionDir
    }
}
Set-Location $MissionDir

. (Join-Path $ScriptDir 'Common.ps1')

$deleted = 0
foreach ($file in $FilesToDelete) {
    $fullPath = Join-Path $MissionDir $file
    if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
        try {
            Remove-Item -LiteralPath $fullPath -Force -ErrorAction Stop
            Write-Action 'DELETE' $file
            $deleted++
        } catch {
            Write-Action 'ERROR' "Could not delete $file" $_.Exception.Message
        }
    }
}

# FW3 load images (case-insensitive). FW4 missions keep theirs.
if (-not $KeepLoadImages) {
    Get-ChildItem -LiteralPath $MissionDir -Recurse -File | Where-Object { $_.Name -imatch '^loadimage\.jpg$' } | ForEach-Object {
        $relative = $_.FullName.Substring($MissionDir.TrimEnd('\').Length + 1)
        try {
            Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop
            Write-Action 'DELETE' $relative
            $deleted++
        } catch {
            Write-Action 'ERROR' "Could not delete $relative" $_.Exception.Message
        }
    }
}

if (-not $deleted) { Write-Log '  Nothing to delete.' }
