param(
    [ValidateRange(1, 65535)]
    [int]$Port = 5173
)

$ErrorActionPreference = 'Stop'
$releaseRoot = $PSScriptRoot
$statePath = Join-Path $releaseRoot "data\server-$Port.json"

if (-not (Test-Path -LiteralPath $statePath)) {
    Write-Host "No Qwerty Learner server is recorded for port $Port."
    exit 0
}

try {
    $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
}
catch {
    Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
    Write-Host "Removed an invalid server state file for port $Port."
    exit 0
}

$process = Get-Process -Id $state.ProcessId -ErrorAction SilentlyContinue
if (-not $process) {
    Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
    Write-Host "No Qwerty Learner server is running on port $Port."
    exit 0
}

$startTimeMatches = $true
if ($state.ProcessStartTime) {
    try {
        $expected = [datetime]::Parse($state.ProcessStartTime).ToUniversalTime()
        $actual = $process.StartTime.ToUniversalTime()
        $startTimeMatches = [math]::Abs(($actual - $expected).TotalSeconds) -lt 2
    }
    catch {
        $startTimeMatches = $false
    }
}

if (-not $startTimeMatches) {
    Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
    Write-Warning "The saved process is no longer the same Qwerty Learner server. Nothing was stopped."
    exit 1
}

Stop-Process -Id $state.ProcessId -Force
[void]$process.WaitForExit(5000)
Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
Write-Host "Stopped Qwerty Learner on port $Port (PID $($state.ProcessId))."
