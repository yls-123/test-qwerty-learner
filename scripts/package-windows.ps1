param(
    [string]$OutputDirectory = '',
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$scriptsRoot = $PSScriptRoot
$projectRoot = Split-Path -Parent $scriptsRoot
$buildDirectory = Join-Path $projectRoot 'build'
$releaseRoot = Join-Path $projectRoot 'release'
$templateRoot = Join-Path $scriptsRoot 'release'

if (-not $OutputDirectory) {
    $OutputDirectory = Join-Path $releaseRoot 'QwertyLearner-windows-x64'
}

$outputRoot = [System.IO.Path]::GetFullPath($OutputDirectory)
$releaseRootFull = [System.IO.Path]::GetFullPath($releaseRoot)
if (
    -not $outputRoot.StartsWith(
        $releaseRootFull + [System.IO.Path]::DirectorySeparatorChar,
        [System.StringComparison]::OrdinalIgnoreCase
    )
) {
    throw "OutputDirectory must be inside $releaseRootFull"
}

Push-Location $projectRoot
try {
    if (-not $SkipBuild) {
        Write-Host 'Building production assets...'
        & corepack yarn build
        if ($LASTEXITCODE -ne 0) {
            throw "Production build failed with exit code $LASTEXITCODE."
        }
    }
}
finally {
    Pop-Location
}

if (-not (Test-Path -LiteralPath (Join-Path $buildDirectory 'index.html'))) {
    throw 'Production build is missing. Run without -SkipBuild first.'
}

$nodeCommand = Get-Command node -ErrorAction Stop
$nodeSource = $nodeCommand.Source
if (-not $nodeSource -or -not (Test-Path -LiteralPath $nodeSource)) {
    throw 'Node.js executable could not be located.'
}

if (Test-Path -LiteralPath $outputRoot) {
    Remove-Item -LiteralPath $outputRoot -Recurse -Force
}

$appDirectory = Join-Path $outputRoot 'app'
$nodeDirectory = Join-Path $outputRoot 'node'
$dataDirectory = Join-Path $outputRoot 'data'
New-Item -ItemType Directory -Path $appDirectory, $nodeDirectory, $dataDirectory -Force | Out-Null

Copy-Item -Path (Join-Path $buildDirectory '*') -Destination $appDirectory -Recurse -Force
Copy-Item -LiteralPath $nodeSource -Destination (Join-Path $nodeDirectory 'node.exe') -Force

$nodeLicense = Join-Path (Split-Path -Parent $nodeSource) 'LICENSE'
if (Test-Path -LiteralPath $nodeLicense) {
    Copy-Item -LiteralPath $nodeLicense -Destination (Join-Path $nodeDirectory 'LICENSE') -Force
}

foreach ($templateFile in @('server.js', 'start.ps1', 'stop.ps1', 'start.cmd', 'stop.cmd', 'README.txt')) {
    $source = Join-Path $templateRoot $templateFile
    if (-not (Test-Path -LiteralPath $source)) {
        throw "Release template is missing: $source"
    }
    Copy-Item -LiteralPath $source -Destination (Join-Path $outputRoot $templateFile) -Force
}

$zipPath = "$outputRoot.zip"
if (Test-Path -LiteralPath $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory(
    $outputRoot,
    $zipPath,
    [System.IO.Compression.CompressionLevel]::Optimal,
    $true
)

$outputSize = (Get-ChildItem -LiteralPath $outputRoot -Recurse -File | Measure-Object Length -Sum).Sum
$zipSize = (Get-Item -LiteralPath $zipPath).Length

Write-Host ''
Write-Host 'Windows package created successfully.'
Write-Host "Directory: $outputRoot"
Write-Host "Archive:   $zipPath"
Write-Host ('Directory size: {0:N1} MiB' -f ($outputSize / 1MB))
Write-Host ('Archive size:   {0:N1} MiB' -f ($zipSize / 1MB))
