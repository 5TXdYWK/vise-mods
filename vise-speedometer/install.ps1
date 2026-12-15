param(
    [Parameter(Mandatory = $true)]
    [string]$RunnerBin
)

$ErrorActionPreference = 'Stop'

$RunnerBin = (Resolve-Path -LiteralPath $RunnerBin).Path
$source = Join-Path $PSScriptRoot 'speedometer.luau'
$core = Join-Path $RunnerBin 'vise_core.dll'
$luau = Join-Path $RunnerBin 'plugins\vise-luau.asi'
$scripts = Join-Path $RunnerBin 'scripts'
$target = Join-Path $scripts 'speedometer.luau'
$ini = Join-Path $RunnerBin 'vise.ini'

if (-not (Test-Path -LiteralPath $source)) {
    throw "speedometer.luau was not found beside install.ps1."
}
if (-not (Test-Path -LiteralPath $core)) {
    throw "vise_core.dll was not found in $RunnerBin. Install VISE 0.3.0 first."
}
if (-not (Test-Path -LiteralPath $luau)) {
    throw "plugins\vise-luau.asi was not found in $RunnerBin. Install the VISE Luau plugin first."
}

New-Item -ItemType Directory -Force -Path $scripts | Out-Null

if (Test-Path -LiteralPath $target) {
    Copy-Item -LiteralPath $target -Destination "$target.bak" -Force
    Write-Host "Backup: $target.bak"
}

Copy-Item -LiteralPath $source -Destination $target -Force
Write-Host "Installed: $target"

if (-not (Test-Path -LiteralPath $ini)) {
    Write-Warning "vise.ini was not found. Create it with enable_overlay = true."
}
else {
    $text = Get-Content -LiteralPath $ini -Raw
    if ($text -notmatch '(?im)^\s*enable_overlay\s*=\s*(true|1)\s*$') {
        Write-Warning "enable_overlay is not on. Set enable_overlay = true in $ini, then restart the game."
    }
}

Write-Host "Start the game. Check $RunnerBin\vise.log for 'speedometer: loaded'."
