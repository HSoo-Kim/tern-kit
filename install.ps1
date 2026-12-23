param(
    [switch]$SkipSettings,
    [switch]$ResetLayout
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

if (-not (Get-Command tern -ErrorAction SilentlyContinue)) {
    Write-Error "tern CLI not found in PATH. Install Tern first from https://stencil.so/tern and restart your terminal."
    exit 1
}

$ternConfigDir = Join-Path $env:APPDATA "Tern"
$ternPluginData = Join-Path $env:LOCALAPPDATA "Tern\plugin-data"
New-Item -ItemType Directory -Force -Path $ternConfigDir, $ternPluginData | Out-Null

# 1. Settings (with timestamped backup)
if (-not $SkipSettings) {
    $dstSettings = Join-Path $ternConfigDir "settings.json"
    if (Test-Path $dstSettings) {
        $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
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

# 4. Reload plugins in running Tern daemon
& tern plugin reload
Write-Host ""
Write-Host "Done! Open or restart Tern to see your Orca-style Projects dashboard, Material icons, and Tokyo Night chat emphasis." -ForegroundColor Green
Write-Host "Tips: Ctrl+Alt+P (Open project), Alt+Shift+N (Next waiting/done agent), Ctrl+Shift+P -> 'Chat Emphasis' (switch color preset)."
