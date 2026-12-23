param(
    [switch]$SkipSettings,
    [switch]$SkipHcRule,
    [switch]$ResetLayout,
    [string]$TargetProfile = $env:USERPROFILE
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function Update-HcRuleFile {
    param(
        [string]$Path,
        [string]$Block,
        [string]$Stamp
    )
    $startMarker = "<!-- HC_REMOTE_HANDOFF_START -->"
    $endMarker = "<!-- HC_REMOTE_HANDOFF_END -->"
    $pattern = "(?s)" + [regex]::Escape($startMarker) + ".*?" + [regex]::Escape($endMarker)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    if (Test-Path $Path) {
        $existing = [System.IO.File]::ReadAllText($Path, $utf8NoBom)
        if ($existing -match $pattern) {
            $updated = [regex]::Replace($existing, $pattern, $Block)
            if ($updated -eq $existing) {
                Write-Host "hc rule already up to date: $Path" -ForegroundColor DarkGray
                return
            }
            Copy-Item $Path "$Path.bak-$Stamp" -Force
            [System.IO.File]::WriteAllText($Path, $updated, $utf8NoBom)
            Write-Host "Updated hc rule: $Path (backup: .bak-$Stamp)" -ForegroundColor Green
        } else {
            Copy-Item $Path "$Path.bak-$Stamp" -Force
            $sep = if ($existing.Length -eq 0) { "" } elseif ($existing.EndsWith("`n`n") -or $existing.EndsWith("`r`n`r`n")) { "" } elseif ($existing.EndsWith("`n")) { "`n" } else { "`n`n" }
            [System.IO.File]::WriteAllText($Path, $existing + $sep + $Block + "`n", $utf8NoBom)
            Write-Host "Appended hc rule: $Path (backup: .bak-$Stamp)" -ForegroundColor Green
        }
    } else {
        [System.IO.File]::WriteAllText($Path, $Block + "`n", $utf8NoBom)
        Write-Host "Created hc rule: $Path" -ForegroundColor Green
    }
}

if (-not (Get-Command tern -ErrorAction SilentlyContinue)) {
    Write-Error "tern CLI not found in PATH. Install Tern first from https://stencil.so/tern and restart your terminal."
    exit 1
}

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$ternConfigDir = Join-Path $env:APPDATA "Tern"
$ternPluginData = Join-Path $env:LOCALAPPDATA "Tern\plugin-data"
New-Item -ItemType Directory -Force -Path $ternConfigDir, $ternPluginData | Out-Null

# 1. Settings (with timestamped backup)
if (-not $SkipSettings) {
    $dstSettings = Join-Path $ternConfigDir "settings.json"
    if (Test-Path $dstSettings) {
        $bak = "$dstSettings.bak-$stamp"
        Copy-Item $dstSettings $bak -Force
        Write-Host "Backed up existing settings.json -> $bak" -ForegroundColor DarkGray
    }
    Copy-Item (Join-Path $scriptDir "settings.json") $dstSettings -Force
    Write-Host "Installed settings.json" -ForegroundColor Green
}

# 2. Install bundled plugins
foreach ($pluginId in @("projects-dashboard", "chat-emphasis", "material-icons")) {
    $src = Join-Path $scriptDir "plugins\$pluginId"
    if (Test-Path $src) {
        Write-Host "Installing plugin: $pluginId" -ForegroundColor Cyan
        & tern plugin install $src --force
    }
}

# 3. Seed default plugin preferences only when missing (unless -ResetLayout is passed)
$seeds = @(
    @{ Id = "chat-emphasis"; File = "chat-emphasis.kv.json" },
    @{ Id = "projects-dashboard"; File = "projects-dashboard.kv.json" }
)
foreach ($s in $seeds) {
    $targetDir = Join-Path $ternPluginData $s.Id
    $targetFile = Join-Path $targetDir "kv.json"
    if ($ResetLayout -or -not (Test-Path $targetFile)) {
        New-Item -ItemType Directory -Force -Path $targetDir | Out-Null
        Copy-Item (Join-Path $scriptDir "defaults\$($s.File)") $targetFile -Force
        Write-Host "Seeded defaults: $($s.Id)/kv.json" -ForegroundColor Green
    } else {
        Write-Host "Kept existing $($s.Id)/kv.json (use -ResetLayout to overwrite)" -ForegroundColor DarkGray
    }
}

# 4. Install/update hc remote-handoff global rule by default (idempotent, backed up)
if (-not $SkipHcRule) {
    $rulePath = Join-Path $scriptDir "hc-remote-rule.md"
    if (Test-Path $rulePath) {
        $ruleBlock = ([System.IO.File]::ReadAllText($rulePath, $utf8NoBom)).Trim()
        $ruleTargets = @(
            (Join-Path $TargetProfile ".omp\agent\AGENTS.md"),
            (Join-Path $TargetProfile ".claude\CLAUDE.md"),
            (Join-Path $TargetProfile ".codex\AGENTS.md"),
            (Join-Path $TargetProfile ".gemini\GEMINI.md"),
            (Join-Path $TargetProfile ".config\opencode\AGENTS.md")
        )
        $touched = 0
        foreach ($rt in $ruleTargets) {
            $parentDir = Split-Path -Parent $rt
            $isDefaultOmp = ($rt -eq (Join-Path $TargetProfile ".omp\agent\AGENTS.md"))
            if ($isDefaultOmp -or (Test-Path $rt) -or (Test-Path $parentDir)) {
                Update-HcRuleFile -Path $rt -Block $ruleBlock -Stamp $stamp
                $touched++
            }
        }
        if ($touched -gt 0 -and -not (Get-Command hc -ErrorAction SilentlyContinue)) {
            Write-Host "Note: 'hc' CLI is not installed yet. Install herdr-core (hc) and enroll your server to use event-driven remote handoff." -ForegroundColor Yellow
        }
    }
}

# 5. Reload plugins in running Tern daemon
& tern plugin reload
Write-Host ""
Write-Host "Done! Open or restart Tern to see your Projects dashboard, Material icons, and Tokyo Night chat emphasis." -ForegroundColor Green
Write-Host "Tips: Ctrl+Alt+P (Open project), Alt+Shift+N (Next waiting/done agent), Ctrl+Shift+P -> 'Chat Emphasis' (switch color preset)."
