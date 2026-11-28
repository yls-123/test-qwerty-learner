param(
    [ValidateRange(1, 65535)]
    [int]$Port = 5173,
    [ValidateNotNullOrEmpty()]
    [string]$HostAddress = '127.0.0.1',
    [switch]$NoOpen
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$viteCli = Join-Path $projectRoot 'node_modules\vite\bin\vite.js'
$stateDirectory = Join-Path $projectRoot 'node_modules\.cache'
$statePath = Join-Path $stateDirectory "qwerty-learner-dev-$Port.json"
$lockPath = Join-Path $stateDirectory "qwerty-learner-dev-$Port.lock"

function Test-CommandInstalled([string]$CommandName) {
    return $null -ne (Get-Command $CommandName -ErrorAction SilentlyContinue)
}

function Invoke-DependencyInstall([string]$PackageManager, [string[]]$Arguments) {
    & $PackageManager @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Dependency installation failed (exit code $LASTEXITCODE)."
    }
}

function Enter-StartLock([string]$LockPath) {
    for ($attempt = 0; $attempt -lt 2; $attempt++) {
        try {
            $stream = [System.IO.File]::Open(
                $LockPath,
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
            $lockOwner = 0
            try {
                $lockOwner = [int]((Get-Content -LiteralPath $LockPath -Raw).Trim())
            }
            catch {
                $lockOwner = 0
            }

            if ($lockOwner -gt 0 -and (Get-Process -Id $lockOwner -ErrorAction SilentlyContinue)) {
                return $false
            }
            Remove-Item -LiteralPath $LockPath -Force -ErrorAction SilentlyContinue
        }
    }

    return $false
}

if ($HostAddress -notmatch '^[A-Za-z0-9.:-]+$') {
    throw 'HostAddress contains unsupported characters.'
}

if (-not (Test-CommandInstalled -CommandName 'node')) {
    throw 'Node.js was not found. Install a current Node.js LTS release and try again.'
}

Set-Location -LiteralPath $projectRoot

if (-not (Test-Path -LiteralPath $viteCli)) {
    Write-Host 'Project dependencies are missing. Installing dependencies...'
    if (Test-CommandInstalled -CommandName 'corepack') {
        Invoke-DependencyInstall -PackageManager 'corepack' -Arguments @('yarn', 'install')
    }
    elseif (Test-CommandInstalled -CommandName 'yarn') {
        Invoke-DependencyInstall -PackageManager 'yarn' -Arguments @('install')
    }
    elseif (Test-CommandInstalled -CommandName 'npm') {
        Invoke-DependencyInstall -PackageManager 'npm' -Arguments @('install')
    }
    else {
        throw 'No supported package manager was found. Install Yarn or npm and try again.'
    }
}

if (-not (Test-Path -LiteralPath $viteCli)) {
    throw "Vite was not installed at $viteCli. Dependency installation did not complete correctly."
}

if (-not (Test-Path -LiteralPath $stateDirectory)) {
    New-Item -ItemType Directory -Path $stateDirectory -Force | Out-Null
}

if (-not (Enter-StartLock -LockPath $lockPath)) {
    Write-Warning "Another startup for port $Port is already in progress."
    exit 1
}

try {
    if (Test-Path -LiteralPath $statePath) {
        try {
            $previousState = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
            $previousProcess = Get-Process -Id $previousState.ProcessId -ErrorAction SilentlyContinue
            if ($previousProcess) {
                Write-Warning "A development server for port $Port is already running (PID $($previousProcess.Id)). Run scripts\stop.cmd -Port $Port first."
                exit 1
            }
        }
        catch {
            Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
        }
    }

    $urlHost = $HostAddress
    if ($urlHost.Contains(':') -and -not $urlHost.StartsWith('[')) {
        $urlHost = "[$urlHost]"
    }
    $url = "http://${urlHost}:$Port/"

    $nodePath = (Get-Command 'node' -ErrorAction Stop).Source
    $viteArguments = '"{0}" --host "{1}" --port {2} --strictPort' -f $viteCli, $HostAddress, $Port

    Write-Host "Starting development server: $url"
    $viteProcess = Start-Process -FilePath $nodePath -ArgumentList $viteArguments -NoNewWindow -PassThru

    $processState = @{
        ProcessId        = $viteProcess.Id
        ProcessStartTime = $viteProcess.StartTime.ToUniversalTime().ToString('o')
        Port             = $Port
        HostAddress      = $HostAddress
        ProjectRoot      = $projectRoot
    }
    $processState | ConvertTo-Json | Set-Content -LiteralPath $statePath -Encoding UTF8
}
finally {
    Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
}

if (-not $NoOpen) {
    $ready = $false
    $browserDeadline = [datetime]::UtcNow.AddSeconds(60)
    $probeHost = $HostAddress.Trim('[', ']')
    if ($probeHost -eq '0.0.0.0' -or $probeHost -eq '::') {
        $probeHost = '127.0.0.1'
    }

    while (-not $ready -and -not $viteProcess.HasExited -and [datetime]::UtcNow -lt $browserDeadline) {
        $tcpClient = New-Object System.Net.Sockets.TcpClient
        try {
            $connectTask = $tcpClient.ConnectAsync($probeHost, $Port)
            if ($connectTask.Wait(500) -and $tcpClient.Connected) {
                $ready = $true
            }
        }
        catch {
            Start-Sleep -Milliseconds 300
        }
        finally {
            $tcpClient.Close()
        }
    }

    if ($ready) {
        Write-Host 'Development server is ready. Opening the browser...'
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
    elseif (-not $viteProcess.HasExited) {
        Write-Warning 'Development server did not become ready within 60 seconds. The browser was not opened.'
    }
}

$exitCode = 1
try {
    $viteProcess.WaitForExit()
    $exitCode = $viteProcess.ExitCode
    Start-Sleep -Milliseconds 200
    if (-not (Test-Path -LiteralPath $statePath) -or $exitCode -eq -1) {
        $exitCode = 0
    }
    elseif ($null -eq $exitCode) {
        $exitCode = 1
    }
}
finally {
    if (-not $viteProcess.HasExited) {
        Stop-Process -Id $viteProcess.Id -Force -ErrorAction SilentlyContinue
    }

    if (Test-Path -LiteralPath $statePath) {
        try {
            $savedState = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
            if ($savedState.ProcessId -eq $viteProcess.Id) {
                Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
            }
        }
        catch {
            Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
        }
    }
}

if ($exitCode -eq 0) {
    Write-Host 'Development server stopped.'
}
else {
    Write-Warning "Development server exited with code $exitCode."
    exit $exitCode
}
