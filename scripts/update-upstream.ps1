# Rebase the patch series onto a newer upstream commit and export the
# regenerated series for review:
#
#   scripts/update-upstream.ps1 -Commit <SHA> [-Source URL] [-Out DIR]
#
# Never edits the layer in place: the regenerated patches land in -Out
# (default: patches.new/ inside the layer). Promote them by replacing
# patches/, updating the "series"/"upstream" entries in manifest.json, and
# running scripts/verify.ps1 -Reference <original monorepo checkout>.
#
# Windows PowerShell 5.1+ / PowerShell 7 compatible.

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Commit,
    [string]$Source = "",
    [string]$Out = ""
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$LayerDir = Split-Path -Parent $ScriptDir
$ManifestPath = Join-Path $LayerDir 'manifest.json'
$manifest = Get-Content $ManifestPath -Raw | ConvertFrom-Json

$oldPin = $manifest.upstream.commit
if (-not $Source) { $Source = $manifest.upstream.repo }
if (-not $Out) { $Out = Join-Path $LayerDir 'patches.new' }

Write-Host "== rx6700xt-h3 layer upstream update =="
Write-Host "   old pin : $oldPin"
Write-Host "   new pin : $Commit"

$workRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("rx6700xt-h3-update-" + [System.IO.Path]::GetRandomFileName())
$build = Join-Path $workRoot 'build'

& git clone --quiet --filter=blob:none --no-checkout $Source $build
if ($LASTEXITCODE -ne 0) {
    Write-Host "   (partial clone unavailable, falling back to a full clone)"
    & git clone --quiet $Source $build
    if ($LASTEXITCODE -ne 0) { throw "clone failed" }
}
& git -C $build -c core.autocrlf=false checkout --quiet -B rx6700xt-h3-layer $Commit
if ($LASTEXITCODE -ne 0) { throw "checkout of $Commit failed" }

Write-Host "   applying series with 3-way fallback"
$failed = $false
foreach ($p in $manifest.series) {
    & git -C $build -c user.name=rx6700xt-h3-layer -c user.email=layer@rx6700xt-h3.invalid am -3 (Join-Path $LayerDir $p)
    if ($LASTEXITCODE -ne 0) { $failed = $true; break }
}

if ($failed) {
    Write-Host @"
   CONFLICT while applying the series onto $Commit.
   Resolve the conflicts, then run:
       git -C "$build" am --continue     # or --skip / --abort
   The work tree stays at: $build

   After resolving, export the new series yourself:
       git -C "$build" format-patch "$Commit..HEAD" -o "$Out"
"@ -ForegroundColor Yellow
    exit 1
}

if (Test-Path $Out) { Remove-Item -Force (Join-Path $Out '*.patch') -ErrorAction SilentlyContinue }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
& git -C $build format-patch --quiet "$Commit..HEAD" -o $Out
if ($LASTEXITCODE -ne 0) { throw "format-patch failed" }

Write-Host @"

   Success: the series applies cleanly onto $Commit.
   Regenerated patches: $Out

   To promote the update:
     1. review the patches in $Out
     2. replace patches\*.patch with the new files (keep the series order)
     3. update patches\series, and the "upstream" and "series" fields
        in manifest.json
     4. run scripts\verify.ps1 -Reference <original monorepo checkout>
        (the reference now only matches after content changes are folded in)
"@

Remove-Item -Recurse -Force $workRoot -ErrorAction SilentlyContinue
