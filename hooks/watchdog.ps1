param(
    [string]$StateDir = (Join-Path (Split-Path $PSScriptRoot -Parent) '.state'),
    [int]$SilentThresholdSec = 90,
    [int]$DeadlockThresholdSec = 15,
    [int]$IdleExitSec = 300
)

$ErrorActionPreference = 'SilentlyContinue'

if ($env:AGY_NOHANG_SILENT_SEC -match '^\d+$') { $SilentThresholdSec = [int]$env:AGY_NOHANG_SILENT_SEC }
if ($env:AGY_NOHANG_DEADLOCK_SEC -match '^\d+$') { $DeadlockThresholdSec = [int]$env:AGY_NOHANG_DEADLOCK_SEC }
if ($env:AGY_NOHANG_IDLE_EXIT_SEC -match '^\d+$') { $IdleExitSec = [int]$env:AGY_NOHANG_IDLE_EXIT_SEC }

if (-not (Test-Path $StateDir)) {
    New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
}

$pidFile   = Join-Path $StateDir 'watchdog.pid'
$stateFile = Join-Path $StateDir 'state.json'
$logFile   = Join-Path $StateDir 'watchdog.log'

$PID | Set-Content -Path $pidFile -Encoding ASCII

function Write-Log($msg) {
    try {
        if ((Test-Path $logFile) -and ((Get-Item $logFile).Length -gt 524288)) {
            $tail = Get-Content -Path $logFile -Tail 200 -Encoding UTF8
            $tail | Set-Content -Path $logFile -Encoding UTF8
        }
        $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        "[$ts] $msg" | Add-Content -Path $logFile -Encoding UTF8
    } catch {}
}

function Format-ErrorDetail([string]$err) {
    if (-not $err) { return 'Stream connection error' }
    $clean = $err -replace 'request failed:\s*Post\s+"[^"]+":\s*', ''
    $clean = $clean -replace '\s+', ' '
    $clean = $clean.Trim()
    if ($clean.Length -gt 140) { return $clean.Substring(0, 140) + '...' }
    return $clean
}

function Show-Notification($title, $body) {
    try { [System.Media.SystemSounds]::Exclamation.Play() } catch {}

    try {
        [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
        [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null

        $escTitle = [System.Security.SecurityElement]::Escape($title)
        $escBody  = [System.Security.SecurityElement]::Escape($body)

        $xmlStr = @"
<toast duration="long">
  <visual>
    <binding template="ToastGeneric">
      <text>$escTitle</text>
      <text>$escBody</text>
    </binding>
  </visual>
  <audio src="ms-winsoundevent:Notification.Reminder" />
</toast>
"@
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml($xmlStr)
        $toast = [Windows.UI.Notifications.ToastNotification]::new($xml)
        $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show($toast)
        Write-Log "TOAST: $title | $body"
    } catch {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            $ni = New-Object System.Windows.Forms.NotifyIcon
            $ni.Icon = [System.Drawing.SystemIcons]::Warning
            $ni.BalloonTipTitle = $title
            $ni.BalloonTipText = $body
            $ni.Visible = $true
            $ni.ShowBalloonTip(8000)
            Start-Sleep -Seconds 3
            $ni.Dispose()
            Write-Log "BALLOON: $title | $body"
        } catch {
            Write-Log "NOTIFY_ERR: $($_.Exception.Message)"
        }
    }
}

function Save-ActiveState($stateObj) {
    try {
        if (-not (Test-Path $stateFile)) { return }
        $fresh = Get-Content -Path $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($fresh -and $fresh.active -and $fresh.startedAtUtc -eq $stateObj.startedAtUtc) {
            $stateObj | ConvertTo-Json -Depth 4 | Set-Content -Path $stateFile -Encoding UTF8
        }
    } catch {}
}

$errPattern = 'stream idle timeout|unexpected EOF|wsarecv|wsasend|bad record MAC|TLS handshake timeout|API error \(attempt|\b503\b|No capacity|RESOURCE_EXHAUSTED|overloaded|UNAVAILABLE|connection reset|broken pipe'

Write-Log "Watchdog started (PID=$PID, silent=${SilentThresholdSec}s, deadlock=${DeadlockThresholdSec}s)"
$lastActiveAt = [DateTime]::UtcNow

while ($true) {
    Start-Sleep -Seconds 5

    $currentPid = (Get-Content -Path $pidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($currentPid -and $currentPid -ne "$PID") {
        Write-Log "Replaced by PID=$currentPid, exiting."
        break
    }

    if (-not (Test-Path $stateFile)) {
        if (([DateTime]::UtcNow - $lastActiveAt).TotalSeconds -gt $IdleExitSec) { break }
        continue
    }

    $state = Get-Content -Path $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $state -or -not $state.active) {
        if (([DateTime]::UtcNow - $lastActiveAt).TotalSeconds -gt $IdleExitSec) {
            Write-Log "Idle for ${IdleExitSec}s, exiting cleanly."
            break
        }
        continue
    }

    $lastActiveAt = [DateTime]::UtcNow
    $transcript = $state.transcriptPath
    $lastCount = if ($null -ne $state.lastLineCount) { [int]$state.lastLineCount } else { 0 }

    # 1. Inspect new transcript entries for errors/retries and DONE responses
    if ($transcript -and (Test-Path $transcript)) {
        $lines = @(Get-Content -Path $transcript -Encoding UTF8 -ErrorAction SilentlyContinue)
        $total = $lines.Count

        if ($total -gt $lastCount) {
            $newLines = $lines[$lastCount..($total - 1)]
            $foundErr = $null
            $lastObj = $null

            foreach ($l in $newLines) {
                if (-not $l) { continue }
                try {
                    $obj = $l | ConvertFrom-Json
                    $lastObj = $obj
                    $errText = $null
                    if ($obj.error) { $errText = [string]$obj.error }
                    elseif (($obj.status -eq 'ERROR' -or $obj.type -match 'ERROR') -and $obj.content) { $errText = [string]$obj.content }

                    if ($errText -and ($errText -match $errPattern)) {
                        $foundErr = $errText
                    }
                } catch {}
            }

            $state.lastLineCount = $total

            if ($foundErr) {
                $detail = Format-ErrorDetail $foundErr
                Show-Notification 'AGY NoHang: Stream Error / Retry' "$detail`nClick Stop and retry."
                $state.notifiedSilent = $true
                $state.doneSeenAtUtc = $null
            }
            elseif ($lastObj -and $lastObj.type -eq 'PLANNER_RESPONSE' -and $lastObj.status -eq 'DONE' -and (-not $lastObj.tool_calls -or $lastObj.tool_calls.Count -eq 0)) {
                if (-not $state.doneSeenAtUtc) {
                    $state.doneSeenAtUtc = [DateTime]::UtcNow.ToString('o')
                }
            }
            else {
                $state.doneSeenAtUtc = $null
                $state.notifiedDeadlock = $false
                $state.notifiedSilent = $false
            }

            Save-ActiveState $state
            continue
        }
    }

    # 2. Check UI bridge deadlock (response already DONE, UI still stuck on Working)
    if ($state.doneSeenAtUtc -and (-not $state.notifiedDeadlock)) {
        $stuckSec = [Math]::Round(([DateTime]::UtcNow - [DateTime]::Parse($state.doneSeenAtUtc).ToUniversalTime()).TotalSeconds)
        if ($stuckSec -ge $DeadlockThresholdSec) {
            Show-Notification 'AGY NoHang: UI Stuck on Working' "Response is already DONE (${stuckSec}s ago). Click Stop or Reload Window."
            $state.notifiedDeadlock = $true
            Save-ActiveState $state
            continue
        }
    }

    # 3. Check silence timeout (no transcript updates for >= SilentThresholdSec)
    if ((-not $state.notifiedSilent) -and (-not $state.doneSeenAtUtc)) {
        $refTime = [DateTime]::Parse($state.startedAtUtc).ToUniversalTime()
        if ($transcript -and (Test-Path $transcript)) {
            $modUtc = (Get-Item -Path $transcript).LastWriteTimeUtc
            if ($modUtc -gt $refTime) { $refTime = $modUtc }
        }
        $silentSec = [Math]::Round(([DateTime]::UtcNow - $refTime).TotalSeconds)
        if ($silentSec -ge $SilentThresholdSec) {
            Show-Notification "AGY NoHang: Silent for ${silentSec}s" 'Stream or retry may be stalled (503 / idle timeout). Check window or click Stop.'
            $state.notifiedSilent = $true
            Save-ActiveState $state
        }
    }
}
