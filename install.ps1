<#
.SYNOPSIS
    Installs (or uninstalls) the agy-nohang plugin for Google Antigravity on Windows.
.EXAMPLE
    irm https://raw.githubusercontent.com/SpolzerMod/agy-nohang/main/install.ps1 | iex
.EXAMPLE
    .\install.ps1
.EXAMPLE
    .\install.ps1 -Uninstall
#>
param(
    [switch]$Uninstall,
    [string]$Repo = 'SpolzerMod/agy-nohang',
    [string]$Branch = 'main'
)

$ErrorActionPreference = 'Stop'
$pluginName = 'agy-nohang'
$targetDir = Join-Path $HOME ".gemini\config\plugins\$pluginName"

if ($Uninstall) {
    if (Test-Path $targetDir) {
        Remove-Item -Path $targetDir -Recurse -Force
        Write-Host "[OK] Uninstalled $pluginName from $targetDir" -ForegroundColor Green
    } else {
        Write-Host "[INFO] $pluginName is not installed at $targetDir" -ForegroundColor Yellow
    }
    return
}

$sourceDir = $null
$tempDir = $null

# Use local directory when running from a cloned repository
if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot 'plugin.json'))) {
    $sourceDir = $PSScriptRoot
    Write-Host "[INFO] Installing $pluginName from local repository: $sourceDir" -ForegroundColor Cyan
} else {
    $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("agy-nohang-" + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
    $zipPath = Join-Path $tempDir 'repo.zip'
    $zipUrl = "https://github.com/$Repo/archive/refs/heads/$Branch.zip"

    Write-Host "[INFO] Downloading $zipUrl ..." -ForegroundColor Cyan
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing
    Expand-Archive -Path $zipPath -DestinationPath $tempDir -Force

    $extracted = Get-ChildItem -Path $tempDir -Directory | Select-Object -First 1
    if (-not $extracted -or -not (Test-Path (Join-Path $extracted.FullName 'plugin.json'))) {
        throw "Downloaded archive does not contain plugin.json"
    }
    $sourceDir = $extracted.FullName
}

try {
    $pluginsRoot = Split-Path $targetDir -Parent
    if (-not (Test-Path $pluginsRoot)) {
        New-Item -ItemType Directory -Path $pluginsRoot -Force | Out-Null
    }

    if (-not (Test-Path $targetDir)) {
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    }

    # Copy/update in-place so reinstalling works even while Antigravity is running
    $items = @('plugin.json', 'hooks.json', 'README.md', 'LICENSE', 'rules', 'hooks')
    foreach ($item in $items) {
        $src = Join-Path $sourceDir $item
        if (Test-Path $src) {
            if (Test-Path $src -PathType Container) {
                $destSub = Join-Path $targetDir $item
                if (-not (Test-Path $destSub)) {
                    New-Item -ItemType Directory -Path $destSub -Force | Out-Null
                }
                Copy-Item -Path (Join-Path $src '*') -Destination $destSub -Recurse -Force
            } else {
                Copy-Item -Path $src -Destination (Join-Path $targetDir $item) -Force
            }
        }
    }

    Write-Host ""
    Write-Host "[OK] Installed $pluginName -> $targetDir" -ForegroundColor Green
    Write-Host "Antigravity discovers plugins automatically (no binary patches needed)." -ForegroundColor Gray
    Write-Host "Start a new turn or reload Antigravity to activate the rules and watchdog." -ForegroundColor Gray
} finally {
    if ($tempDir -and (Test-Path $tempDir)) {
        Remove-Item -Path $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
