param(
    [ValidateRange(1, 65535)]
    [int]$Port = 5173
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$projectRootPattern = [regex]::Escape($projectRoot)
$statePath = Join-Path $projectRoot "node_modules\.cache\qwerty-learner-dev-$Port.json"

function Stop-DevelopmentProcess([int]$ProcessId, [string]$Source) {
    $process = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    if (-not $process) {
        return $false
    }

    try {
        Stop-Process -Id $ProcessId -Force -ErrorAction Stop
    }
    catch {
        if (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue) {
            throw
        }
        return $false
    }
    [void]$process.WaitForExit(5000)

    Write-Host "Stopped Qwerty Learner development server (PID $ProcessId, port $Port, source: $Source)."
    return $true
}

function Get-ListenerProcessIds([int]$Port) {
    $netstatPath = Join-Path $env:SystemRoot 'System32\netstat.exe'
    $lines = & $netstatPath -ano -p TCP 2>$null
    foreach ($line in $lines) {
        $fields = @($line.Trim() -split '\s+')
        if ($fields.Count -lt 5) {
            continue
        }

        $localAddressMatches = $fields[1] -match ":$Port$"
        $isWildcardRemote = $fields[2] -eq '0.0.0.0:0' -or $fields[2] -eq '[::]:0'
        if ($localAddressMatches -and $isWildcardRemote -and $fields[4] -match '^\d+$' -and [int]$fields[4] -ne 0) {
            $fields[4]
        }
    }
}

if (Test-Path -LiteralPath $statePath) {
    $trackedState = $null
    try {
        $trackedState = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
    }
    catch {
        Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
    }

    if ($trackedState) {
        $trackedProcess = Get-Process -Id $trackedState.ProcessId -ErrorAction SilentlyContinue
        $startTimeMatches = $trackedProcess -and -not $trackedState.ProcessStartTime

        if ($trackedProcess -and $trackedState.ProcessStartTime) {
            try {
                $expectedStartTime = [datetime]::Parse($trackedState.ProcessStartTime).ToUniversalTime()
                $actualStartTime = $trackedProcess.StartTime.ToUniversalTime()
                $startTimeMatches = [math]::Abs(($actualStartTime - $expectedStartTime).TotalSeconds) -lt 2
            }
            catch {
                $startTimeMatches = $false
            }
        }

        if ($trackedProcess -and $startTimeMatches) {
            if (Stop-DevelopmentProcess -ProcessId $trackedState.ProcessId -Source 'state file') {
                Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
                exit 0
            }
        }

        Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
    }
}

$listenerIds = @(Get-ListenerProcessIds -Port $Port | Sort-Object -Unique)
if ($listenerIds.Count -eq 0) {
    Write-Host "No development server is listening on port $Port."
    exit 0
}

$viteProcesses = @()
$unverifiableIds = @()
foreach ($listenerId in $listenerIds) {
    try {
        $processInfo = Get-CimInstance Win32_Process -Filter "ProcessId = $listenerId" -ErrorAction Stop
        if ($processInfo.CommandLine -match $projectRootPattern -and $processInfo.CommandLine -match 'vite') {
            $viteProcesses += $processInfo
        }
    }
    catch {
        $unverifiableIds += $listenerId
    }
}

if ($viteProcesses.Count -eq 0) {
    if ($unverifiableIds.Count -gt 0) {
        Write-Warning "Port $Port is in use (PID: $($unverifiableIds -join ', ')), but the process command line cannot be verified. No process was stopped."
    }
    else {
        Write-Warning "Port $Port is used by a process that is not this project's Vite server. No process was stopped."
    }
    exit 1
}

$stoppedIds = @()
foreach ($viteProcess in $viteProcesses) {
    if (Stop-DevelopmentProcess -ProcessId $viteProcess.ProcessId -Source 'port check') {
        $stoppedIds += $viteProcess.ProcessId
    }
}

if ($stoppedIds.Count -eq 0) {
    Write-Warning "No running development server was found for port $Port."
    exit 1
}
