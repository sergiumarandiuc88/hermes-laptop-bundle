<#
.SYNOPSIS
  Merge the Hermes skills/plugins bundle into a local Hermes home. Merge-only: never deletes,
  never downgrades a newer local file.
.DESCRIPTION
  Downloads the published bundle, verifies its sha256, extracts it, and robocopies each bucket
  into the target Hermes home. Also merges the OpenRouter model catalogue by model id (union).
  Idempotent: safe to run more than once.
.PARAMETER Target
  Hermes home to merge into. Defaults to $env:LOCALAPPDATA\hermes.
.PARAMETER DryRun
  Download + extract + report what WOULD change, but touch nothing.
.PARAMETER Restart
  Restart the Hermes gateway once at the end.
.EXAMPLE
  iwr https://raw.githubusercontent.com/sergiumarandiuc88/hermes-laptop-bundle/main/install.ps1 -UseBasicParsing | iex
#>
[CmdletBinding()]
param(
    [string]   $Target  = (Join-Path $env:LOCALAPPDATA "hermes"),
    [switch]   $DryRun,
    [switch]   $Restart,
    [string]   $ZipUrl  = "https://github.com/sergiumarandiuc88/hermes-laptop-bundle/releases/download/v1/hermes-export.zip",
    [string]   $Sha256  = "5baa0e5e1ae6dde09c5abb3247b8e675b579960ec05c7e564e011444a712580e"
)

$ErrorActionPreference = "Stop"
$ProgressPreference    = "SilentlyContinue"

function Say($msg) { Write-Host $msg }
function Fail($msg) { Say "ERROR: $msg"; exit 1 }

# ---- 0. sanity --------------------------------------------------------------------------
if (-not (Test-Path $Target)) { Say "Target home does not exist yet: $Target  (will create it)"; New-Item -ItemType Directory -Path $Target -Force | Out-Null }
Say "Hermes home : $Target"
Say "Dry run     : $DryRun"

# ---- 1. download + verify ---------------------------------------------------------------
$tmp   = Join-Path $env:TEMP ("hermes-bundle-" + (Get-Date -Format "yyyyMMddHHmmss"))
$zip   = Join-Path $tmp "hermes-export.zip"
$stage = Join-Path $tmp "hermes-export"
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

Say "Downloading bundle..."
try { Invoke-WebRequest -Uri $ZipUrl -OutFile $zip -UseBasicParsing } catch { Fail "download failed: $($_.Exception.Message)" }

$hash = (Get-FileHash -Algorithm SHA256 -Path $zip).Hash.ToLower()
if ($hash -ne $Sha256.ToLower()) { Fail "sha256 mismatch.`n  got  $hash`n  want $Sha256" }
Say "sha256 OK ($hash)"

Say "Extracting..."
Expand-Archive -Path $zip -DestinationPath $tmp -Force
if (-not (Test-Path $stage)) { Fail "expected extracted folder not found: $stage" }

# ---- 2. merge buckets (robocopy /E /XO = copy new+newer, skip older, never delete) -------
$buckets = @(
    @{ src = "skills";          dst = "skills" },
    @{ src = "plugins";         dst = "plugins" },
    @{ src = "desktop-plugins"; dst = "desktop-plugins" }
)
$rcSummary = @()
foreach ($b in $buckets) {
    $s = Join-Path $stage $b.src
    $d = Join-Path $Target $b.dst
    if (-not (Test-Path $s)) { Say "  (bundle has no $($b.src), skipped)"; continue }
    Say "Merging $($b.src) -> $d"
    $args = @($s, $d, "/E", "/XO", "/R:1", "/W:1", "/NP", "/NFL", "/NDL")
    if ($DryRun) { $args += "/L" }
    $out = & robocopy @args
    $code = $LASTEXITCODE   # 0-7 = success, >=8 = error
    $rcSummary += "{0}: robocopy exit {1}" -f $b.src, $code
    if ($code -ge 8) { Fail "robocopy failed for $($b.src) (exit $code)" }
}

# ---- 3. per-profile plugins (doc-editor / master-engineer / tapps2-master) ---------------
$profSrc = Join-Path $stage "profiles"
if (Test-Path $profSrc) {
    foreach ($prof in (Get-ChildItem $profSrc -Directory)) {
        $ps = $prof.FullName
        $pd = Join-Path (Join-Path $Target ("profiles\" + $prof.Name)) "plugins"
        if (-not (Test-Path $pd)) { New-Item -ItemType Directory -Path $pd -Force | Out-Null }
        Say "Merging profiles\$($prof.Name)\plugins -> $pd"
        $args = @($ps, $pd, "/E", "/XO", "/R:1", "/W:1", "/NP", "/NFL", "/NDL")
        if ($DryRun) { $args += "/L" }
        & robocopy @args | Out-Null
        if ($LASTEXITCODE -ge 8) { Fail "robocopy failed for profile $($prof.Name)" }
    }
}

# ---- 4. merge the OpenRouter model catalogue by id (union) ------------------------------
$mineMf = Join-Path $stage "config\openrouter-manifest-local.json"
$lapMf  = Join-Path $Target "openrouter-manifest-local.json"
if (Test-Path $mineMf) {
    $mine = Get-Content $mineMf -Raw | ConvertFrom-Json
    if (-not (Test-Path $lapMf)) {
        Say "No catalogue on target - copying ours."
        if (-not $DryRun) { Copy-Item $mineMf $lapMf }
    } else {
        Say "Merging model catalogue (union by id)..."
        $lap = Get-Content $lapMf -Raw | ConvertFrom-Json
        $added = 0
        foreach ($pName in @("openrouter", "nous")) {
            if (-not $mine.providers.$pName) { continue }
            if (-not $lap.providers.$pName) {
                $lap.providers | Add-Member -NotePropertyName $pName -NotePropertyValue $mine.providers.$pName
                $added += $mine.providers.$pName.models.Count
                continue
            }
            $have = @{}
            foreach ($m in $lap.providers.$pName.models) { $have[$m.id] = $true }
            foreach ($m in $mine.providers.$pName.models) {
                if (-not $have.ContainsKey($m.id)) {
                    $lap.providers.$pName.models += $m
                    $have[$m.id] = $true
                    $added++
                }
            }
        }
        if (-not $DryRun -and $added -gt 0) {
            Copy-Item $lapMf "$lapMf.bak-$(Get-Date -Format 'yyyyMMddHHmmss')"
            $lap | ConvertTo-Json -Depth 20 | Set-Content -Path $lapMf -Encoding UTF8
        }
        Say "  catalogue: $added new model(s) added."
    }
}

# ---- 5. report -------------------------------------------------------------------------
Say ""
Say "---- summary ----"
$rcSummary | ForEach-Object { Say $_ }
$skillCount = (Get-ChildItem (Join-Path $Target "skills") -Directory -EA SilentlyContinue).Count
$plugCount  = (Get-ChildItem (Join-Path $Target "plugins")  -Directory -EA SilentlyContinue).Count
Say "skills dirs now : $skillCount"
Say "plugin dirs now : $plugCount"
if ($DryRun) { Say "DRY RUN - nothing written." }

# ---- 6. optional restart ----------------------------------------------------------------
if ($Restart -and -not $DryRun) {
    Say "Restarting gateway..."
    & hermes gateway restart 2>&1 | Out-Null
    Say "Gateway restart issued."
}

Say ""
Say "Done. Next: 'hermes plugins list' to confirm, then one live :free call to verify."
Say "Cleanup temp: $tmp"