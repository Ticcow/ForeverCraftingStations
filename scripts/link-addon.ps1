# Links this repo into the WoW Forever AddOns folder with a directory junction.
# Usage: powershell -File scripts/link-addon.ps1 -WowPath "C:\Program Files (x86)\World of Warcraft"
param([string]$WowPath = "C:\Program Files (x86)\World of Warcraft")
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$addons = Join-Path $WowPath "_forever_\Interface\AddOns"
if (-not (Test-Path $addons)) { throw "AddOns folder not found: $addons" }
$target = Join-Path $addons "ForeverCraftingStations"
if (Test-Path $target) { throw "Already exists: $target" }
New-Item -ItemType Junction -Path $target -Target $root | Out-Null
Write-Host "Linked $target -> $root"
