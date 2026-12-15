# Build a full rx6700xt-h3 ComfyUI working tree from upstream + this layer.
#
#   scripts/bootstrap.ps1 [-Target DIR] [-Source URL] [-Pin SHA]
#                         [-Eol lf|crlf] [-NoCommit]
#
# Steps: clone upstream -> checkout pinned commit -> git am patches/
# -> prune -> copy overlay/ -> commit the layer step -> write build-info.json.
#
# Windows PowerShell 5.1+ / PowerShell 7 compatible.

[CmdletBinding()]
param(
    [string]$Target = ".\comfyui-build",
    [string]$Source = "",
    [string]$Pin = "",
    [ValidateSet('lf', 'crlf')]
    [string]$Eol = 'lf',
    [switch]$NoCommit
)

$ErrorActionPreference = 'Stop'

$LayerDir = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$ManifestPath = Join-Path $LayerDir 'manifest.json'

if (-not (Test-Path $ManifestPath)) {
    throw "bootstrap.ps1: manifest.json not found in $LayerDir"
}
foreach ($tool in 'git') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "bootstrap.ps1: $tool is required"
    }
}

$manifest = Get-Content $ManifestPath -Raw | ConvertFrom-Json
if (-not $Source) { $Source = $manifest.upstream.repo }
if (-not $Pin)    { $Pin = $manifest.upstream.commit }
if (-not [System.IO.Path]::IsPathRooted($Target)) {
    $Target = Join-Path (Get-Location) $Target
}
$Target = [System.IO.Path]::GetFullPath($Target)
if (Test-Path $Target) {
    throw "bootstrap.ps1: target already exists: $Target"
}

Write-Host "== rx6700xt-h3 layer bootstrap =="
Write-Host "   upstream : $Source"
Write-Host "   pin      : $Pin"
Write-Host "   target   : $Target"
Write-Host "   eol      : $Eol"

function Invoke-Git {
    param([string[]]$GitArgs, [switch]$AllowFailure)
    & git @GitArgs
    if ($LASTEXITCODE -ne 0 -and -not $AllowFailure) {
        throw "git $($GitArgs -join ' ') failed with exit code $LASTEXITCODE"
    }
}

# 1. clone upstream (partial clone preferred, full clone fallback)
#    stderr of native git is not redirected: under $ErrorActionPreference='Stop'
#    a redirected stderr would raise a terminating error instead of falling back.
$cloneOk = $false
& git clone --quiet --filter=blob:none --no-checkout $Source $Target
if ($LASTEXITCODE -eq 0) { $cloneOk = $true }
if (-not $cloneOk) {
    Write-Host "   (partial clone unavailable, falling back to a full clone)"
    Invoke-Git @('clone', '--quiet', $Source, $Target)
}

# 2. checkout the pinned commit on a named branch
$eolValue = if ($Eol -eq 'crlf') { 'true' } else { 'false' }
Invoke-Git @('-C', $Target, '-c', "core.autocrlf=$eolValue", 'checkout', '--quiet', '-B', 'rx6700xt-h3-layer', $Pin)

# 3. apply the patch series (git am keeps authorship and dates)
foreach ($patch in $manifest.series) {
    Write-Host "   am  $patch"
    Invoke-Git @('-C', $Target,
        '-c', 'user.name=rx6700xt-h3-layer', '-c', 'user.email=layer@rx6700xt-h3.invalid',
        'am', (Join-Path $LayerDir $patch))
}

# 4. prune upstream files the profile does not ship
foreach ($path in $manifest.prune) {
    $full = Join-Path $Target $path
    if (Test-Path -LiteralPath $full) {
        Remove-Item -LiteralPath $full -Force
        $dir = Split-Path -Parent $full
        while ($dir -and $dir.StartsWith($Target) -and (Test-Path -LiteralPath $dir) -and -not (Get-ChildItem -LiteralPath $dir -Force)) {
            Remove-Item -LiteralPath $dir -Force
            $dir = Split-Path -Parent $dir
        }
    }
}

# 5. copy the overlay
foreach ($path in $manifest.overlay) {
    $dest = Join-Path $Target $path
    $dir = Split-Path -Parent $dest
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    Copy-Item -Force -LiteralPath (Join-Path $LayerDir (Join-Path $manifest.overlay_dir $path)) -Destination $dest
}

# 6. commit the prune + overlay step so the tree is clean and rebaseable
if (-not $NoCommit) {
    Invoke-Git @('-C', $Target, 'add', '-A')
    Invoke-Git @('-C', $Target,
        '-c', 'user.name=rx6700xt-h3-layer', '-c', 'user.email=layer@rx6700xt-h3.invalid',
        'commit', '--quiet', '-m', @'
layer: apply rx6700xt-h3 overlay and prune

Overlay assets (launchers, rx6700xt-h3 profile kit, workflows, tests)
copied in and pruned upstream placeholder/example files removed,
as declared in the layer manifest.
'@)
}

# 7. build record (untracked; listed in the layer README)
$info = [ordered]@{
    built_by         = 'bootstrap.ps1'
    built_at         = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    upstream_repo    = $Source
    upstream_commit  = $Pin
    layer_series     = @($manifest.series)
    patch_sha256     = [ordered]@{}
    eol              = $Eol
}
foreach ($p in $manifest.series) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = [System.IO.File]::OpenRead((Join-Path $LayerDir $p))
        try { $info.patch_sha256[$p] = ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToLower() }
        finally { $stream.Dispose() }
    } finally { $sha.Dispose() }
}
$info | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $Target 'build-info.json')

$layerCount = (& git -C $Target rev-list --count "$Pin..HEAD").Trim()
Write-Host "   done: $Target"
Write-Host "   branch rx6700xt-h3-layer, $layerCount layer commit(s) on top of upstream $Pin"
