param([string] $Destination, [string] $PreviewDirectory)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (!$Destination) { $Destination = Join-Path $root 'dist' }
$project = Join-Path $root 'Windows'
[xml] $props = Get-Content -Raw -LiteralPath (Join-Path $project 'VideoAudioMerger.csproj')
$version = $props.Project.PropertyGroup.Version
$zip = Join-Path ([System.IO.Path]::GetFullPath($Destination)) "VideoAudioMerger-$version-Windows-x64.zip"
if (Test-Path -LiteralPath $zip) { throw 'Preserve the previous build by choosing a new folder.' }
if (!$env:VIDEO_AUDIO_MERGER_FFMPEG) { throw 'Set VIDEO_AUDIO_MERGER_FFMPEG to a trusted ffmpeg.exe for integration tests.' }

$temp = Join-Path ([IO.Path]::GetTempPath()) ('VideoAudioMergerBuild-' + [Guid]::NewGuid().ToString('N'))
$stage = Join-Path $temp 'package'
if (!$PreviewDirectory) { $PreviewDirectory = Join-Path $temp 'screens' }
$null = [IO.Directory]::CreateDirectory($stage)
try {
    $null = [IO.Directory]::CreateDirectory($PreviewDirectory)
    Push-Location $project
    try {
        dotnet build Tests/Checks.csproj --configuration Release --verbosity minimal --nologo
        if ($LASTEXITCODE) { throw 'Compilation failed.' }
        & '.\Tests\bin\Release\net48\Checks.exe' $PreviewDirectory
        if ($LASTEXITCODE) { throw 'Windows QA failed.' }
    } finally { Pop-Location }

    foreach ($file in @('VideoAudioMerger.exe','VideoAudioMerger.exe.config')) {
        Copy-Item -LiteralPath (Join-Path $project "bin/Release/net48/$file") -Destination $stage
    }
    foreach ($file in @('README.md','LICENSE','EXTERNAL-TOOLS.md')) {
        Copy-Item -LiteralPath (Join-Path $root $file) -Destination $stage
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $candidate = Join-Path $temp 'build.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory($stage,$candidate)
    $fresh = Join-Path $temp 'extracted'
    [IO.Compression.ZipFile]::ExtractToDirectory($candidate,$fresh)
    $exe = Join-Path $fresh 'VideoAudioMerger.exe'
    $app = Start-Process -FilePath $exe -WorkingDirectory $fresh -PassThru
    try {
        if (!$app.WaitForInputIdle(15000)) { throw 'Timed out opening the packaged app.' }
        for ($i=0; $i -lt 50 -and !$app.MainWindowHandle.ToInt64(); $i++) {
            Start-Sleep -Milliseconds 200
            $app.Refresh()
        }
        if ($app.HasExited -or $app.MainWindowTitle -ne 'Video Audio Merger') { throw 'Expected app window not found.' }
        $null = $app.CloseMainWindow()
        if (!$app.WaitForExit(15000) -or $app.ExitCode) { throw 'Closing the window failed.' }
        Write-Output 'PASS extracted release opens and closes'
    } finally {
        if (!$app.HasExited) { $app.Kill() }
        $app.Dispose()
    }
    $null = [IO.Directory]::CreateDirectory((Split-Path $zip -Parent))
    [IO.File]::Copy($candidate, $zip, $false)
    Get-FileHash -Algorithm SHA256 -LiteralPath $zip | Select-Object -ExpandProperty Hash
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force
}
