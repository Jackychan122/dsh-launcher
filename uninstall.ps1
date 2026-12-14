<#
.SYNOPSIS
    Removes a DSH Launcher installation.
.DESCRIPTION
    Removes the Start Menu shortcut and the install directory in which this script sits. DeepSeek
    Harness itself (the npm package) and its data in %USERPROFILE%\.dsh are not touched.
.PARAMETER Force
    Stop a running DSH Launcher, the server it started and its window, instead of refusing.
.EXAMPLE
    .\uninstall.ps1
#>
param(
    [switch]$Force
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$folder = $PSScriptRoot
$manifestPath = Join-Path $folder 'install.json'
if (-not (Test-Path -LiteralPath $manifestPath)) {
    throw "$folder is not a DSH Launcher installation (it has no install.json)."
}
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json

# The server (a cmd.exe with the server's output pointed into the data directory) and the window the
# launcher opened (a browser with its profile in it) both name that data directory on their command
# line. Nothing else does.
function Get-InstallationProcess {
    $data = Join-Path $folder 'data'
    Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='chrome.exe' OR Name='msedge.exe'" |
        Where-Object { $_.CommandLine -and $_.CommandLine.IndexOf($data, [StringComparison]::OrdinalIgnoreCase) -ge 0 }
}
function Stop-ProcessTree([int]$ProcessId) {
    # taskkill ends the server's node.exe with its cmd.exe. It writes to stderr when there is
    # nothing left to end, which must not stop this script.
    $preference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & taskkill.exe /PID $ProcessId /T /F *> $null } finally { $ErrorActionPreference = $preference }
}

$running = @(Get-CimInstance Win32_Process -Filter "Name='DSHLauncher.exe'" | Where-Object { $_.ExecutablePath -eq $manifest.exe })
if ($running.Count -gt 0) {
    if (-not $Force) {
        throw 'DSH Launcher is running. Close its window, give it a few seconds to stop, then run this again (or run it with -Force).'
    }
    # End the launcher before it can start anything else, then ask it (as a fresh instance, which
    # takes the same lock) to stop the server it recorded.
    foreach ($instance in $running) { Stop-Process -Id $instance.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Process -FilePath $manifest.exe -ArgumentList '--quit', '--no-dialogs' -Wait | Out-Null
}

# A launcher that was ended by force leaves its window behind, showing an error page, and one that
# was killed may leave its server running as well. The folder cannot go while they hold it open.
$left = @(Get-InstallationProcess)
if ($left.Count -gt 0) {
    Write-Host "Stopping what is left of this installation ($($left.Count) process(es))"
    foreach ($process in $left) { Stop-ProcessTree $process.ProcessId }
    $deadline = (Get-Date).AddSeconds(15)
    while (@(Get-InstallationProcess).Count -gt 0 -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 250 }
    Start-Sleep -Milliseconds 500      # the last one may still hold a file open
}

if ($manifest.shortcut -and (Test-Path -LiteralPath $manifest.shortcut)) {
    Remove-Item -LiteralPath $manifest.shortcut -Force
    Write-Host "Removed $($manifest.shortcut)"
}

# rmdir does not follow junctions, so a browser profile that contains links cannot reach outside this folder.
& cmd.exe /c "rmdir /s /q `"$folder`""
if (Test-Path -LiteralPath $folder) { Write-Warning "Some files in $folder could not be removed; delete the folder yourself." }
else { Write-Host "Removed $folder" }
