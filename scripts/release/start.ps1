param(
    [ValidateRange(1, 65535)]
    [int]$Port = 5173,
    [ValidateNotNullOrEmpty()]
    [string]$HostAddress = '127.0.0.1',
    [switch]$NoOpen
)

$ErrorActionPreference = 'Stop'
$releaseRoot = $PSScriptRoot
$nodePath = Join-Path $releaseRoot 'node\node.exe'
$serverPath = Join-Path $releaseRoot 'server.js'
$indexPath = Join-Path $releaseRoot 'app\index.html'
$dataDirectory = Join-Path $releaseRoot 'data'
$statePath = Join-Path $dataDirectory "server-$Port.json"
$lockPath = Join-Path $dataDirectory "server-$Port.lock"

function Enter-StartLock([string]$Path) {
    for ($attempt = 0; $attempt -lt 2; $attempt++) {
        try {
            $stream = [System.IO.File]::Open(
                $Path,
                [System.IO.FileMode]::CreateNew,
                [System.IO.FileAccess]::Write,
                [System.IO.FileShare]::None
            )
            $writer = New-Object System.IO.StreamWriter($stream)
            $writer.Write($PID)
            $writer.Dispose()
            return $true
        }
        catch [System.IO.IOException] {
            $ownerId = 0
            try {
                $ownerId = [int]((Get-Content -LiteralPath $Path -Raw).Trim())
            }
            catch {
                $ownerId = 0
            }
            if ($ownerId -gt 0 -and (Get-Process -Id $ownerId -ErrorAction SilentlyContinue)) {
                return $false
            }
            Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        }
    }
    return $false
}

function Test-PortOpen([string]$HostName, [int]$PortNumber) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync($HostName, $PortNumber)
        return $task.Wait(400) -and $client.Connected
    }
    catch {
        return $false
    }
    finally {
        $client.Close()
    }
}

if ($HostAddress -notmatch '^[A-Za-z0-9.:-]+$') {
    throw 'HostAddress contains unsupported characters.'
}

foreach ($requiredPath in @($nodePath, $serverPath, $indexPath)) {
    if (-not (Test-Path -LiteralPath $requiredPath)) {
        throw "Release file is missing: $requiredPath"
    }
}

if (-not (Test-Path -LiteralPath $dataDirectory)) {
    New-Item -ItemType Directory -Path $dataDirectory -Force | Out-Null
}

if (-not (Enter-StartLock -Path $lockPath)) {
    Write-Warning "Another startup for port $Port is already in progress."
    exit 1
}

try {
    if (Test-Path -LiteralPath $statePath) {
        try {
            $previousState = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
            if (Get-Process -Id $previousState.ProcessId -ErrorAction SilentlyContinue) {
                Write-Warning "The application is already running on port $Port (PID $($previousState.ProcessId))."
                exit 1
            }
        }
        catch {
            Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
        }
    }

    $probeHost = $HostAddress.Trim('[', ']')
    if ($probeHost -eq '0.0.0.0' -or $probeHost -eq '::') {
        $probeHost = '127.0.0.1'
    }
    if (Test-PortOpen -HostName $probeHost -PortNumber $Port) {
        throw "Port $Port is already in use. Run stop.cmd -Port $Port or select another port."
    }

    $urlHost = $HostAddress
    if ($urlHost.Contains(':') -and -not $urlHost.StartsWith('[')) {
        $urlHost = "[$urlHost]"
    }
    $url = "http://${urlHost}:$Port/"
    $serverArguments = '"{0}" --host "{1}" --port {2}' -f $serverPath, $HostAddress, $Port

    Write-Host "Starting Qwerty Learner: $url"
    $serverProcess = Start-Process -FilePath $nodePath -ArgumentList $serverArguments -NoNewWindow -PassThru

    @{
        ProcessId        = $serverProcess.Id
        ProcessStartTime = $serverProcess.StartTime.ToUniversalTime().ToString('o')
        Port             = $Port
        HostAddress      = $HostAddress
    } | ConvertTo-Json | Set-Content -LiteralPath $statePath -Encoding UTF8
}
finally {
    Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
}

if (-not $NoOpen) {
    $ready = $false
    $deadline = [datetime]::UtcNow.AddSeconds(30)
    while (-not $ready -and -not $serverProcess.HasExited -and [datetime]::UtcNow -lt $deadline) {
        $ready = Test-PortOpen -HostName $probeHost -PortNumber $Port
        if (-not $ready) {
            Start-Sleep -Milliseconds 250
        }
    }

    if ($ready) {
        Start-Sleep -Milliseconds 250
        $separator = if ($url.Contains('?')) { '&' } else { '?' }
        $openUrl = "$url${separator}start=$([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())"
        $browserCandidates = @(
            (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe'),
            (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
            (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
            (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'),
            (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe')
        )
        $browserPath = $browserCandidates |
            Where-Object { $_ -and (Test-Path -LiteralPath $_) } |
            Select-Object -First 1

        if ($browserPath) {
            Start-Process -FilePath $browserPath -ArgumentList @('--new-window', $openUrl)
        }
        else {
            Start-Process $openUrl
        }
    }
    elseif (-not $serverProcess.HasExited) {
        Write-Warning 'The local server did not become ready within 30 seconds.'
    }
}

$exitCode = 1
try {
    $serverProcess.WaitForExit()
    $exitCode = $serverProcess.ExitCode
    Start-Sleep -Milliseconds 150
    if (-not (Test-Path -LiteralPath $statePath) -or $exitCode -eq -1) {
        $exitCode = 0
    }
    elseif ($null -eq $exitCode) {
        $exitCode = 1
    }
}
finally {
    if (-not $serverProcess.HasExited) {
        Stop-Process -Id $serverProcess.Id -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
}

if ($exitCode -eq 0) {
    Write-Host 'Qwerty Learner stopped.'
}
else {
    Write-Warning "Qwerty Learner exited with code $exitCode."
    exit $exitCode
}
