param(
    [string[]]$FoldersToDelete,
    [string]$LogFile,
    [string]$MissionDir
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

foreach ($folder in $FoldersToDelete) {
    $fullPath = Join-Path $MissionDir $folder
    if (Test-Path -LiteralPath $fullPath) {
        try {
            $count = @(Get-ChildItem -LiteralPath $fullPath -Recurse -File -Force).Count
            Remove-Item -LiteralPath $fullPath -Recurse -Force -ErrorAction Stop
            Write-Action 'DELETE' "$folder\" "$count file(s)"
        } catch {
            Write-Action 'ERROR' "Could not delete $folder\" $_.Exception.Message
        }
    }
}
