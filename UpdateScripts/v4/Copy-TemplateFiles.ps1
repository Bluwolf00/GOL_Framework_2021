# Copy-TemplateFiles.ps1  (Framework 4)
# Copies the Framework 4 template into the mission (replaces the old manual copy step).
#
# User files  : CustomGear\, Description.ext, mission.sqm, spawnList.sqf
#               - mission.sqm / spawnList.sqf are never touched
#               - CustomGear\ only receives template files that are missing
#               - Description.ext is copied only when missing (Migrate deletes the FW3 one first)
# Core files  : everything else in the template (Gear\, version.hpp, ...)
#               - always replaced so the mission matches the template exactly
# init.sqf    : handled by Update-InitSqf.ps1 (keeps framework inits with mission code)
param(
    [string]$MissionDir,
    [string]$TemplateDir,
    [ValidateSet('Migrate', 'Refresh')][string]$Mode = 'Migrate',
    [string]$LogFile
)

. (Join-Path $PSScriptRoot 'Common.ps1')

if (-not (Test-Path -LiteralPath $TemplateDir -PathType Container)) {
    Write-Action 'ERROR' "Template folder not found: $TemplateDir"
    return
}
$MissionDir = (Resolve-Path -LiteralPath $MissionDir).ProviderPath.TrimEnd('\')
$TemplateDir = (Resolve-Path -LiteralPath $TemplateDir).ProviderPath.TrimEnd('\')
if ($MissionDir -eq $TemplateDir) {
    Write-Action 'ERROR' 'Template folder is the mission itself - nothing copied'
    return
}

$NeverTouch = @('mission.sqm', 'spawnList.sqf')
$HandledElsewhere = @('init.sqf')

function Get-FileCount([string]$Path) {
    @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force).Count
}

foreach ($item in Get-ChildItem -LiteralPath $TemplateDir -Force | Where-Object { $_.Name -notlike '.*' -and $HandledElsewhere -notcontains $_.Name }) {
    $dest = Join-Path $MissionDir $item.Name
    $exists = Test-Path -LiteralPath $dest
    try {
        if ($NeverTouch -contains $item.Name) {
            Write-Action 'KEEP' $item.Name 'mission file - not touched'
        } elseif ($item.Name -eq 'Description.ext') {
            if ($exists) {
                Write-Action 'KEEP' $item.Name 'user file - not touched'
            } else {
                Copy-Item -LiteralPath $item.FullName -Destination $dest -Force -ErrorAction Stop
                Write-Action 'COPY' $item.Name 'fresh FW4 copy (briefing name + author are filled in later)'
            }
        } elseif ($item.Name -eq 'CustomGear') {
            if (-not $exists) {
                Copy-Item -LiteralPath $item.FullName -Destination $dest -Recurse -Force -ErrorAction Stop
                Write-Action 'COPY' 'CustomGear\' ('{0} file(s) from template' -f (Get-FileCount $dest))
            } else {
                $kept = 0
                foreach ($file in Get-ChildItem -LiteralPath $item.FullName -Recurse -File -Force) {
                    $rel = $file.FullName.Substring($item.FullName.Length).TrimStart('\')
                    $target = Join-Path $dest $rel
                    if (Test-Path -LiteralPath $target) { $kept++; continue }
                    New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
                    Copy-Item -LiteralPath $file.FullName -Destination $target -Force -ErrorAction Stop
                    Write-Action 'COPY' "CustomGear\$rel" 'missing in mission - added from template'
                }
                Write-Action 'KEEP' 'CustomGear\' ('{0} existing file(s) kept - user files' -f $kept)
            }
        } elseif ($item.PSIsContainer) {
            if ($exists) { Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction Stop }
            Copy-Item -LiteralPath $item.FullName -Destination $dest -Recurse -Force -ErrorAction Stop
            Write-Action $(if ($exists) { 'REPLACE' } else { 'COPY' }) "$($item.Name)\" ('{0} file(s) from template' -f (Get-FileCount $dest))
        } else {
            if ($exists -and (Get-FileHash -LiteralPath $dest).Hash -eq (Get-FileHash -LiteralPath $item.FullName).Hash) {
                Write-Action 'KEEP' $item.Name 'already matches template'
            } else {
                Copy-Item -LiteralPath $item.FullName -Destination $dest -Force -ErrorAction Stop
                Write-Action $(if ($exists) { 'REPLACE' } else { 'COPY' }) $item.Name 'from template'
            }
        }
    } catch {
        Write-Action 'ERROR' "Copy failed for $($item.Name)" $_.Exception.Message
    }
}
