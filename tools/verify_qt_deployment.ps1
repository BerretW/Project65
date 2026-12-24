param(
    [Parameter(Mandatory = $true)]
    [string] $Executable
)

$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $Executable -PathType Leaf)) {
    throw "Executable not found: $Executable"
}

$start = New-Object System.Diagnostics.ProcessStartInfo
$start.FileName = (Resolve-Path -LiteralPath $Executable).Path
$start.Arguments = '--smoke'
$start.UseShellExecute = $false
$start.CreateNoWindow = $true
$start.RedirectStandardError = $true
$start.EnvironmentVariables['PATH'] = Join-Path $env:SystemRoot 'System32'
$start.EnvironmentVariables['QT_QPA_PLATFORM'] = 'windows'
foreach ($name in @('QT_PLUGIN_PATH', 'QT_QPA_PLATFORM_PLUGIN_PATH', 'QT_QPA_PLATFORMTHEME', 'QT_QPA_FONTDIR')) {
    $start.EnvironmentVariables.Remove($name)
}

$process = [System.Diagnostics.Process]::Start($start)
$errorTask = $process.StandardError.ReadToEndAsync()
if (-not $process.WaitForExit(20000)) {
    $process.Kill()
    $process.WaitForExit()
    throw "Standalone startup timed out: $Executable"
}
$details = $errorTask.GetAwaiter().GetResult()
if ($process.ExitCode -ne 0) {
    throw "Standalone startup failed ($($process.ExitCode)): $Executable`n$details"
}
Write-Host "Standalone Qt startup verified: $Executable"
