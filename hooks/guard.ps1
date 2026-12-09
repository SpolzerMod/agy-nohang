$ErrorActionPreference = 'SilentlyContinue'

try {
    $raw = [Console]::In.ReadToEnd()
    if (-not $raw) {
        Write-Output '{}'
        exit 0
    }
    $payload = $raw | ConvertFrom-Json
    $event = $payload.hookEventName
    $convId = $payload.conversationId
    $transcript = $payload.transcriptPath

    $stateDir = if ($env:PLUGIN_DATA) { $env:PLUGIN_DATA } else { Join-Path (Split-Path $PSScriptRoot -Parent) '.state' }
    if (-not (Test-Path $stateDir)) {
        New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
    }

    $stateFile = Join-Path $stateDir 'state.json'
    $pidFile = Join-Path $stateDir 'watchdog.pid'

    if ($event -eq 'PreInvocation') {
        $lineCount = 0
        if ($transcript -and (Test-Path $transcript)) {
            $lineCount = (Get-Content -Path $transcript -ErrorAction SilentlyContinue | Measure-Object -Line).Lines
        }

        $state = [PSCustomObject]@{
            active           = $true
            startedAtUtc     = [DateTime]::UtcNow.ToString('o')
            conversationId   = $convId
            transcriptPath   = $transcript
            startLineCount   = $lineCount
            lastLineCount    = $lineCount
            notifiedSilent   = $false
            notifiedDeadlock = $false
            doneSeenAtUtc    = $null
        }
        $state | ConvertTo-Json -Depth 4 | Set-Content -Path $stateFile -Encoding UTF8

        # Ensure a single background watchdog is running
        $running = $false
        if (Test-Path $pidFile) {
            $oldPid = (Get-Content -Path $pidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($oldPid -and ($oldPid -match '^\d+$')) {
                $proc = Get-Process -Id ([int]$oldPid) -ErrorAction SilentlyContinue
                if ($proc -and $proc.ProcessName -match 'powershell|pwsh') {
                    $running = $true
                }
            }
        }

        if (-not $running) {
            $watchdog = Join-Path $PSScriptRoot 'watchdog.ps1'
            Start-Process -FilePath 'powershell.exe' `
                -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$watchdog`"", '-StateDir', "`"$stateDir`"") `
                -WindowStyle Hidden | Out-Null
        }
    }
    elseif ($event -eq 'PostInvocation' -or $event -eq 'Stop') {
        $state = [PSCustomObject]@{
            active         = $false
            endedAtUtc     = [DateTime]::UtcNow.ToString('o')
            conversationId = $convId
            transcriptPath = $transcript
        }
        $state | ConvertTo-Json -Depth 4 | Set-Content -Path $stateFile -Encoding UTF8
    }
} catch {
    # Always fail open so hooks never block Antigravity
}

Write-Output '{}'
exit 0
