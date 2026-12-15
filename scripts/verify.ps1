# Verify the layer end to end:
#
#   scripts/verify.ps1 [-Reference DIR] [-Keep] [-Target DIR]
#
# 1. runs bootstrap.ps1 into a temporary directory,
# 2. checks the patch series, prune list, and overlay inventory,
# 3. optionally compares the built tree against -Reference (a checkout
#    of the original monorepo) with CRLF normalized to LF.
#
# Windows PowerShell 5.1+ / PowerShell 7 compatible.

[CmdletBinding()]
param(
    [string]$Target = "",
    [string]$Reference = "",
    [switch]$Keep
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$LayerDir = Split-Path -Parent $ScriptDir
$ManifestPath = Join-Path $LayerDir 'manifest.json'
$manifest = Get-Content $ManifestPath -Raw | ConvertFrom-Json
$pin = $manifest.upstream.commit
$fail = $false

$ownTemp = $false
if (-not $Target) {
    $Target = Join-Path ([System.IO.Path]::GetTempPath()) ("rx6700xt-h3-verify-" + [System.IO.Path]::GetRandomFileName())
    $ownTemp = $true
}
$Target = [System.IO.Path]::GetFullPath($Target)

Write-Host "== verify: bootstrap =="
& (Join-Path $ScriptDir 'bootstrap.ps1') -Target $Target

# -- patch series ----------------------------------------------------------
Write-Host "== verify: patch series =="
$expected = @()
foreach ($p in $manifest.series) {
    $head = Get-Content (Join-Path $LayerDir $p) -TotalCount 30
    $subject = ''
    foreach ($line in $head) {
        if (-not $subject) {
            if ($line.StartsWith('Subject: ')) { $subject = $line.Substring(9).TrimEnd() }
        }
        elseif ($line.StartsWith(' ') -or $line.StartsWith("`t")) {
            if ($line.Trim()) { $subject += ' ' + $line.Trim() }   # folded continuation
        }
        else { break }
    }
    if (-not $subject) { throw "no Subject header in patch $p" }
    $subject = $subject.Trim()
    if ($subject.StartsWith('[') -and $subject.Contains('] ')) {
        $subject = ($subject -split '\]\s*', 2)[1]
    }
    $expected += $subject
}
$log = & git -C $Target log '--format=%s' "$pin..HEAD"
$applied = @($log | Where-Object { $expected -contains $_ })   # git log is newest-first
$orderOk = ($applied.Count -eq $expected.Count)
if ($orderOk) {
    for ($i = 0; $i -lt $applied.Count; $i++) {
        if ($applied[$i] -ne $expected[$expected.Count - 1 - $i]) { $orderOk = $false; break }
    }
}
if ($orderOk) {
    Write-Host "   ok: all $($expected.Count) patch commits present in order"
} else {
    Write-Host "   FAIL: patch commits do not match the series"
    $fail = $true
}

# -- prune -----------------------------------------------------------------
Write-Host "== verify: prune =="
$leftovers = @()
foreach ($p in $manifest.prune) {
    if (Test-Path -LiteralPath (Join-Path $Target $p)) { $leftovers += $p }
}
if ($leftovers.Count) {
    foreach ($p in $leftovers) { Write-Host "   FAIL: pruned file still present: $p" }
    $fail = $true
} else {
    Write-Host "   ok: all $($manifest.prune.Count) pruned upstream files are absent"
}

# -- overlay ---------------------------------------------------------------
Write-Host "== verify: overlay =="
$absent = @()
foreach ($p in $manifest.overlay) {
    if (-not (Test-Path -LiteralPath (Join-Path $Target $p))) { $absent += $p }
}
if ($absent.Count) {
    foreach ($p in $absent) { Write-Host "   FAIL: overlay file missing: $p" }
    $fail = $true
} else {
    Write-Host "   ok: all $($manifest.overlay.Count) overlay files are present"
}

# -- tree comparison -------------------------------------------------------
if ($Reference) {
    Write-Host "== verify: tree comparison against reference ($Reference) =="
    function Get-Tree([string]$Root) {
        $map = @{}
        Get-ChildItem -LiteralPath $Root -Recurse -File -Force |
            Where-Object { $_.FullName -notmatch '\\\.git(\\|$)' -and $_.Name -ne 'build-info.json' } |
            ForEach-Object {
                $rel = $_.FullName.Substring($Root.Length).TrimStart('\', '/') -replace '\\', '/'
                $map[$rel] = $_.FullName
            }
        return $map
    }
    $buildTree = Get-Tree ([System.IO.Path]::GetFullPath($Target))
    $refTree = Get-Tree ([System.IO.Path]::GetFullPath($Reference))
    $problems = @()
    foreach ($p in @($refTree.Keys | Where-Object { -not $buildTree.ContainsKey($_) } | Sort-Object)) {
        $problems += "missing in build: $p"
    }
    foreach ($p in @($buildTree.Keys | Where-Object { -not $refTree.ContainsKey($_) } | Sort-Object)) {
        $problems += "extra in build: $p"
    }
    $eolOnly = @()
    foreach ($rel in @($buildTree.Keys | Where-Object { $refTree.ContainsKey($_) } | Sort-Object)) {
        $cb = [System.IO.File]::ReadAllBytes($buildTree[$rel])
        $cr = [System.IO.File]::ReadAllBytes($refTree[$rel])
        $identical = ($cb.Length -eq $cr.Length) -and [System.Linq.Enumerable]::SequenceEqual([byte[]]$cb, [byte[]]$cr)
        if ($identical) { continue }
        $nb = [System.Text.Encoding]::UTF8.GetString($cb).Replace("`r`n", "`n")
        $nr = [System.Text.Encoding]::UTF8.GetString($cr).Replace("`r`n", "`n")
        if ($nb -eq $nr) { $eolOnly += $rel } else { $problems += "content differs: $rel" }
    }
    foreach ($msg in $problems) { Write-Host "   FAIL: $msg" }
    Write-Host "   eol-only differences: $($eolOnly.Count) (expected: the 13 .ci files dropped by the EOL policy)"
    foreach ($p in $eolOnly) { Write-Host "     $p" }
    if ($problems.Count) { $fail = $true } else { Write-Host "   tree comparison: OK" }
}

if ($ownTemp -and -not $Keep) {
    Remove-Item -Recurse -Force $Target -ErrorAction SilentlyContinue
} else {
    Write-Host "== build kept at: $Target"
}

if ($fail) {
    Write-Host "== verify: FAIL"
    exit 1
} else {
    Write-Host "== verify: PASS"
    exit 0
}
