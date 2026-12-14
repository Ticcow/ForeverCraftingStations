# Fetches the same library versions as .pkgmeta into Libs/ for local play.
# Usage: powershell -File scripts/fetch-libs.ps1
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$libs = Join-Path $root "Libs"

$files = @{
    "LibStub\LibStub.lua"                       = "https://repos.wowace.com/wow/libstub/tags/1.0/LibStub.lua"
    "CallbackHandler-1.0\CallbackHandler-1.0.lua" = "https://repos.wowace.com/wow/callbackhandler/trunk/CallbackHandler-1.0/CallbackHandler-1.0.lua"
}
foreach ($rel in $files.Keys) {
    $dest = Join-Path $libs $rel
    New-Item -ItemType Directory -Force (Split-Path -Parent $dest) | Out-Null
    Invoke-WebRequest -UseBasicParsing -Uri $files[$rel] -OutFile $dest
    Write-Host "Fetched $rel"
}

# Keep this tag in sync with .pkgmeta.
$hbd = Join-Path $libs "HereBeDragons"
if (Test-Path $hbd) { Remove-Item -Recurse -Force $hbd }
git clone -q --depth 1 --branch 2.18-release https://github.com/Nevcairiel/HereBeDragons.git $hbd
Write-Host "Fetched HereBeDragons 2.18-release"
