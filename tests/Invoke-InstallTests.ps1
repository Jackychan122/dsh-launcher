<#
.SYNOPSIS
    Tries install.ps1 and uninstall.ps1 end to end.
.DESCRIPTION
    Installs into a scratch directory, under Start Menu names of its own, so that nothing of a real
    installation is touched. It checks what the two scripts promise: the files, the manifest and the
    shortcut; that a folder which is not theirs is left alone; what -Force does while the app is
    open; and that uninstalling takes the server and the window of the installation with it,
    browser profile and all. A real app window is opened while this runs. Node.js is needed for the
    test double of `dsh web`; no build of the launcher is, because the installer builds its own.
.PARAMETER Repository
    The repository the scripts are taken from. Default: the folder above this one.
.EXAMPLE
    .\tests\Invoke-InstallTests.ps1
#>
param(
    [string]$Repository = (Split-Path $PSScriptRoot -Parent)
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

$Repository = (Resolve-Path -LiteralPath $Repository).Path
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('dsh-launcher-install-test-' + [Guid]::NewGuid().ToString('N'))
$install = Join-Path $scratch 'install'
$exe = Join-Path $install 'DSHLauncher.exe'
$programs = [Environment]::GetFolderPath('Programs')
$name = 'DSH Launcher install test'; $name2 = 'DSH Launcher install test 2'; $name3 = 'DSH Launcher install test 3'
$failures = New-Object System.Collections.Generic.List[string]

function Check([bool]$condition, [string]$what) { if ($condition) { Write-Host "ok    $what" } else { $failures.Add($what); Write-Host "FAIL  $what" } }
function Invoke-Script([string]$path) {
    $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $path @args 2>&1
    $code = $LASTEXITCODE
    $output | ForEach-Object { Write-Host ('      ' + $_) }
    return $code
}
# The launcher of this installation, its server and its window: all name the installation folder
# on their command line (the launcher as its own path, the others through the data directory).
function Get-InstallationProcess {
    Get-CimInstance Win32_Process -Filter "Name='DSHLauncher.exe' OR Name='cmd.exe' OR Name='chrome.exe' OR Name='msedge.exe'" |
        Where-Object { $_.CommandLine -and $_.CommandLine.IndexOf($install, [StringComparison]::OrdinalIgnoreCase) -ge 0 }
}
function Get-AppWindowCount {
    @(Get-CimInstance Win32_Process -Filter "Name='chrome.exe' OR Name='msedge.exe'" | Where-Object {
        $_.CommandLine -and $_.CommandLine.IndexOf((Join-Path $install 'data'), [StringComparison]::OrdinalIgnoreCase) -ge 0 }).Count
}
function Start-InstalledLauncher([int]$bootMs) {
    $listener = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback), 0
    $listener.Start(); $env:DSH_LAUNCHER_PORT = "$($listener.LocalEndpoint.Port)"; $listener.Stop()
    $env:DSH_LAUNCHER_DSH_BIN = Join-Path $Repository 'tests\mock-dsh\lib\bin.js'
    $env:MOCK_DSH_STYLE = 'modern'; $env:MOCK_DSH_BOOT_MS = "$bootMs"
    return (Start-Process -FilePath $exe -ArgumentList '--no-dialogs' -PassThru)
}
function Wait-ForWindow {
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-AppWindowCount) -eq 0 -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
    return ((Get-AppWindowCount) -gt 0)
}
function Stop-Tree([int]$processId) { & taskkill.exe /PID $processId /T /F *> $null }

try {
    # 1. a normal install
    Write-Host '--- install'
    $code = Invoke-Script (Join-Path $Repository 'install.ps1') -InstallDirectory $install -AppName $name
    Check ($code -eq 0) 'install exits with 0'
    Check (Test-Path -LiteralPath $exe) 'the exe is there'
    foreach ($file in 'uninstall.ps1', 'README.md', 'LICENSE', 'install.json') { Check (Test-Path -LiteralPath (Join-Path $install $file)) "$file is there" }
    $manifest = Get-Content -LiteralPath (Join-Path $install 'install.json') -Raw | ConvertFrom-Json
    Write-Host "      install.json: $($manifest | ConvertTo-Json -Compress)"
    $expectedVersion = [regex]::Match((Get-Content -LiteralPath (Join-Path $Repository 'src\AssemblyInfo.cs') -Raw), 'AssemblyFileVersion\("([^"]+)"\)').Groups[1].Value
    Check ($manifest.version -eq $expectedVersion -and $manifest.appName -eq $name -and $manifest.exe -eq $exe) 'install.json says what was installed, and where'
    $shortcut = Join-Path $programs ($name + '.lnk')
    Check (Test-Path -LiteralPath $shortcut) 'the shortcut is in the Start Menu'
    $shell = New-Object -ComObject WScript.Shell
    Check ($shell.CreateShortcut($shortcut).TargetPath -eq $exe) 'the shortcut starts the exe'

    # 2. the installed exe runs
    Write-Host '--- the installed exe'
    $p = Start-Process -FilePath $exe -ArgumentList '--help', '--no-dialogs' -PassThru -Wait
    Check ($p.ExitCode -eq 0) '--help exits with 0'
    $p = Start-Process -FilePath $exe -ArgumentList '--quit', '--no-dialogs' -PassThru -Wait
    Check ($p.ExitCode -eq 1) '--quit without a server exits with 1'
    Check (@(Get-InstallationProcess).Count -eq 0) 'nothing of it is left running'

    # 3. a folder that is not ours
    Write-Host '--- a foreign folder'
    $foreign = Join-Path $scratch 'foreign'
    New-Item -ItemType Directory -Path $foreign | Out-Null
    Set-Content -LiteralPath (Join-Path $foreign 'mine.txt') -Value 'keep'
    $code = Invoke-Script (Join-Path $Repository 'install.ps1') -InstallDirectory $foreign
    Check ($code -ne 0) 'install refuses a folder it did not create'
    Check ((Get-Content -LiteralPath (Join-Path $foreign 'mine.txt')) -eq 'keep') 'and leaves it alone'

    # 4. install again under another name
    Write-Host '--- install again, another name'
    $code = Invoke-Script (Join-Path $Repository 'install.ps1') -InstallDirectory $install -AppName $name2
    Check ($code -eq 0) 'install exits with 0'
    Check (-not (Test-Path -LiteralPath $shortcut)) 'the old shortcut is gone'
    $shortcut2 = Join-Path $programs ($name2 + '.lnk')
    Check (Test-Path -LiteralPath $shortcut2) 'the new shortcut is there'

    # 5. the app is open: uninstall refuses without -Force, and a killed launcher's leftovers go
    Write-Host '--- the app is open, the launcher is killed'
    $launcher = Start-InstalledLauncher 1500
    Check (Wait-ForWindow) 'the app window is there'
    $code = Invoke-Script (Join-Path $install 'uninstall.ps1')
    Check ($code -ne 0) 'uninstall refuses while the launcher is running'
    Check (-not $launcher.HasExited -and (Get-AppWindowCount) -gt 0) 'and leaves the app alone'
    Stop-Process -Id $launcher.Id -Force                       # as Task Manager would: window and server stay
    Start-Sleep -Seconds 1
    Check ((Get-AppWindowCount) -gt 0 -and @(Get-InstallationProcess).Count -gt 0) 'the window and the server are left behind'
    $code = Invoke-Script (Join-Path $install 'uninstall.ps1')
    Check ($code -eq 0) 'uninstall exits with 0'
    Check (-not (Test-Path -LiteralPath $install)) 'the folder is gone, browser profile and all'
    Check (@(Get-InstallationProcess).Count -eq 0) 'the window and the server are gone'
    Check (-not (Test-Path -LiteralPath $shortcut2)) 'the shortcut is gone'

    # 6. install -Force over a running app
    Write-Host '--- install -Force over a running app'
    $code = Invoke-Script (Join-Path $Repository 'install.ps1') -InstallDirectory $install -AppName $name2
    Check ($code -eq 0) 'install exits with 0'
    $launcher = Start-InstalledLauncher 60000
    Start-Sleep -Seconds 3
    Check (-not $launcher.HasExited) 'the launcher is running, waiting for a slow server'
    $code = Invoke-Script (Join-Path $Repository 'install.ps1') -InstallDirectory $install -AppName $name2
    Check ($code -ne 0) 'install refuses while the launcher is running'
    Check (-not $launcher.HasExited) 'and leaves it running'
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $code = Invoke-Script (Join-Path $Repository 'install.ps1') -InstallDirectory $install -AppName $name2 -Force
    $watch.Stop()
    Check ($code -eq 0) 'install -Force exits with 0'
    Check ($watch.Elapsed.TotalSeconds -lt 45) "without waiting for the server it was booting ($([Math]::Round($watch.Elapsed.TotalSeconds)) s)"
    Check ($launcher.HasExited) 'the launcher that was running is gone'
    Check (@(Get-InstallationProcess).Count -eq 0) 'and so is the server it had started'

    # 7. uninstall -Force over an open app
    Write-Host '--- uninstall -Force over an open app'
    $launcher = Start-InstalledLauncher 1500
    Check (Wait-ForWindow) 'the app window is there'
    $code = Invoke-Script (Join-Path $install 'uninstall.ps1') -Force
    Check ($code -eq 0) 'uninstall -Force exits with 0'
    Check (-not (Test-Path -LiteralPath $install)) 'the folder is gone'
    Check (@(Get-InstallationProcess).Count -eq 0) 'the launcher, the server and the window are gone'

    # 9. install -Force over an app whose window is open takes the window with it
    Write-Host '--- install -Force over an open window'
    $code = Invoke-Script (Join-Path $Repository 'install.ps1') -InstallDirectory $install -AppName $name2
    $launcher = Start-InstalledLauncher 1500
    Check (Wait-ForWindow) 'the app window is there'
    $code = Invoke-Script (Join-Path $Repository 'install.ps1') -InstallDirectory $install -AppName $name2 -Force
    Check ($code -eq 0) 'install -Force exits with 0'
    Start-Sleep -Seconds 1
    Check (@(Get-InstallationProcess).Count -eq 0) 'the launcher, the server and the window are gone'
    $code = Invoke-Script (Join-Path $install 'uninstall.ps1')
    Check ($code -eq 0 -and -not (Test-Path -LiteralPath $install)) 'uninstall takes it away'

    # 8. without a shortcut
    Write-Host '--- no shortcut'
    $code = Invoke-Script (Join-Path $Repository 'install.ps1') -InstallDirectory $install -AppName $name3 -NoShortcut
    Check ($code -eq 0) 'install -NoShortcut exits with 0'
    Check (-not (Test-Path -LiteralPath (Join-Path $programs ($name3 + '.lnk')))) 'and adds nothing to the Start Menu'
    $code = Invoke-Script (Join-Path $install 'uninstall.ps1')
    Check ($code -eq 0 -and -not (Test-Path -LiteralPath $install)) 'uninstall takes it away again'
}
finally {
    foreach ($process in @(Get-InstallationProcess)) { Stop-Tree $process.ProcessId }
    Start-Sleep -Seconds 2
    foreach ($process in @(Get-InstallationProcess)) { Stop-Tree $process.ProcessId }
    foreach ($file in $install, (Join-Path $scratch 'foreign')) {
        if (Test-Path -LiteralPath $file) { & cmd.exe /c "rmdir /s /q `"$file`"" }
    }
    foreach ($link in $name, $name2, $name3) {
        $path = Join-Path $programs ($link + '.lnk')
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
    }
    if (Test-Path -LiteralPath $scratch) { & cmd.exe /c "rmdir /s /q `"$scratch`"" }
}

Write-Host ''
if ($failures.Count -gt 0) { Write-Host "$($failures.Count) failed:"; $failures | ForEach-Object { Write-Host "  $_" }; exit 1 }
Write-Host 'all passed'
exit 0
