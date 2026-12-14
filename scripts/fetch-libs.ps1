# Fetches the same library versions as .pkgmeta into Libs/ for local play.
# Only the files the TOC loads are downloaded, so no git clone (and no long-path limits) is needed.
# Usage: powershell -File scripts/fetch-libs.ps1
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$libs = Join-Path $root "Libs"

# Keep the HereBeDragons tag in sync with .pkgmeta.
$hbd = "https://raw.githubusercontent.com/Nevcairiel/HereBeDragons/2.18-release"
$files = [ordered]@{
    "LibStub\LibStub.lua"                       = "https://repos.wowace.com/wow/libstub/tags/1.0/LibStub.lua"
    "CallbackHandler-1.0\CallbackHandler-1.0.lua" = "https://repos.wowace.com/wow/callbackhandler/trunk/CallbackHandler-1.0/CallbackHandler-1.0.lua"
    "HereBeDragons\HereBeDragons-2.0.lua"        = "$hbd/HereBeDragons-2.0.lua"
    "HereBeDragons\HereBeDragons-Pins-2.0.lua"   = "$hbd/HereBeDragons-Pins-2.0.lua"
    "LibDataBroker-1.1\LibDataBroker-1.1.lua"   = "https://raw.githubusercontent.com/tekkub/libdatabroker-1-1/master/LibDataBroker-1.1.lua"
    "LibDBIcon-1.0\LibDBIcon-1.0.lua"           = "https://repos.wowace.com/wow/libdbicon-1-0/trunk/LibDBIcon-1.0/LibDBIcon-1.0.lua"
}
foreach ($rel in $files.Keys) {
    $dest = Join-Path $libs $rel
    New-Item -ItemType Directory -Force (Split-Path -Parent $dest) | Out-Null
    Invoke-WebRequest -UseBasicParsing -Uri $files[$rel] -OutFile $dest
    Write-Host "Fetched $rel"
}

