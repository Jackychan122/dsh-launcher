<#
.SYNOPSIS
    Behaviour tests for DSHLauncher.exe.
.DESCRIPTION
    Drives a hermetic instance of the launcher: a test double of `dsh web` (tests\mock-dsh), a free
    port and a private data directory. So the tests can run next to a real installation, or on a CI
    runner without DeepSeek Harness, and never touch either. Real browser windows are opened and
    closed on the desktop while they run; give them about five minutes.

    The double can act as several generations of the real server, and as one that dies while
    booting (see mock-dsh\lib\bin.js), so that the launcher is tried against what `dsh web` has
    printed and accepted over its versions, not only against the version of today. Build first
    with .\build.ps1.
.PARAMETER BinaryDirectory
    Where DSHLauncher.exe is. Default: out\ next to the repository.
.PARAMETER Scenarios
    The scenarios to run. Default: all.
.PARAMETER ReopenDelays
    For the reopen scenario: the seconds between closing the window and starting the launcher again.
.PARAMETER ScreenshotDirectory
    When given, a picture of the splash window is saved there, for the documentation.
.PARAMETER Browser
    Force the browser the window is opened in ('chrome' or 'edge'), instead of the default choice.
    Edge and Chrome do not close the same way, so a scenario that passes with one can fail with the other.
.EXAMPLE
    .\tests\Invoke-LauncherTests.ps1
.EXAMPLE
    .\tests\Invoke-LauncherTests.ps1 -Scenarios reopen,double-launch -ReopenDelays 0,2
#>
param(
    [string]$BinaryDirectory = (Join-Path (Split-Path $PSScriptRoot -Parent) 'out'),
    [ValidateSet('reopen', 'double-launch', 'cancel-splash', 'launch-during-boot', 'adopt-booting-server', 'dead-window',
        'dsh-legacy', 'dsh-entries', 'dsh-relocated', 'dsh-announces-early', 'dsh-dies-after-url', 'browser-args',
        'minimized-window', 'old-server', 'closed-at-once')]
    [string[]]$Scenarios = @('reopen', 'double-launch', 'cancel-splash', 'launch-during-boot', 'adopt-booting-server', 'dead-window',
        'dsh-legacy', 'dsh-entries', 'dsh-relocated', 'dsh-announces-early', 'dsh-dies-after-url', 'browser-args',
        'minimized-window', 'old-server', 'closed-at-once'),
    [double[]]$ReopenDelays = @(0, 0.7, 1.5, 3, 5),
    [string]$ScreenshotDirectory = '',
    [ValidateSet('', 'chrome', 'edge')][string]$Browser = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$exe = Join-Path $BinaryDirectory 'DSHLauncher.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw "Not found: $exe. Build first with .\build.ps1, or pass -BinaryDirectory." }
$exe = (Resolve-Path -LiteralPath $exe).Path
$mockBin = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'mock-dsh\lib\bin.js')).Path

# -ReferencedAssemblies replaces the defaults, so the whole set is named. PowerShell 7 splits the
# drawing types over several assemblies, and the interop one has a different name on every runtime
# (System.Private.Windows.Core on one, System.Private.Windows.GdiPlus on another): take the paths
# of all of them from the runtime that is here, after loading the drawing assembly.
$drawing = if ($PSVersionTable.PSEdition -eq 'Core') {
    Add-Type -AssemblyName System.Drawing.Common
    $framework = Split-Path -Parent ([System.Drawing.Bitmap].Assembly.Location)
    @('System.Runtime', 'System.Runtime.Extensions', 'System.Collections', 'System.Linq', 'System.Runtime.InteropServices') +
        @(Get-ChildItem -LiteralPath $framework -Filter 'System.Drawing*.dll' | ForEach-Object FullName) +
        @(Get-ChildItem -LiteralPath $framework -Filter 'System.Private.Windows*.dll' | ForEach-Object FullName)
} else {
    @('System', 'System.Core', 'System.Drawing')
}
Add-Type -Path (Join-Path $PSScriptRoot 'WindowProbe.cs') -ReferencedAssemblies $drawing

# ------------------------------------------------------------------ the isolated instance
$listener = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback), 0
$listener.Start()
$port = $listener.LocalEndpoint.Port
$listener.Stop()
$dataDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ('dsh-launcher-tests-' + [Guid]::NewGuid().ToString('N'))
$launcherLog = Join-Path $dataDirectory 'launcher.log'
$serverLog = Join-Path $dataDirectory 'server.log'
$browserProfileMarker = Join-Path $dataDirectory 'browser-'

$savedEnvironment = @{}
foreach ($name in @('DSH_LAUNCHER_PORT', 'DSH_LAUNCHER_DATA', 'DSH_LAUNCHER_DSH_BIN', 'DSH_LAUNCHER_BROWSER_ARGS', 'DSH_LAUNCHER_BROWSER', 'MOCK_DSH_BOOT_MS', 'MOCK_DSH_STYLE', 'MOCK_DSH_LISTEN_DELAY_MS', 'DSH_LAUNCHER_BOOT_TIMEOUT')) {
    $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
[Environment]::SetEnvironmentVariable('DSH_LAUNCHER_PORT', "$port", 'Process')
[Environment]::SetEnvironmentVariable('DSH_LAUNCHER_DATA', $dataDirectory, 'Process')
if ($Browser) { [Environment]::SetEnvironmentVariable('DSH_LAUNCHER_BROWSER', $Browser, 'Process') }

$script:serversSeen = 0            # the most servers that existed at any one moment
$script:windowsBeforeServer = 0    # how often a window was there while the server had not announced its URL

function Use-Dsh([string]$pointTo, [string]$style, [int]$listenDelayMs = 0) {
    # what the launcher is pointed at (the double's script, or a package directory), which
    # generation of the server the double acts as, and how long that one prints its URL before it
    # listens
    [Environment]::SetEnvironmentVariable('DSH_LAUNCHER_DSH_BIN', $pointTo, 'Process')
    [Environment]::SetEnvironmentVariable('MOCK_DSH_STYLE', $style, 'Process')
    [Environment]::SetEnvironmentVariable('MOCK_DSH_LISTEN_DELAY_MS', "$listenDelayMs", 'Process')
}
function New-MockPackage([string]$name) {
    # a copy of the double with its entry point somewhere else, as its package.json says
    $package = Join-Path $dataDirectory "packages\$name"
    New-Item -ItemType Directory -Force -Path (Split-Path $package -Parent) | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'mock-dsh') -Destination $package -Recurse
    New-Item -ItemType Directory -Force -Path (Join-Path $package 'cli') | Out-Null
    Move-Item -LiteralPath (Join-Path $package 'lib\bin.js') -Destination (Join-Path $package 'cli\dsh.js')
    Remove-Item -LiteralPath (Join-Path $package 'lib')
    (Get-Content -LiteralPath (Join-Path $package 'package.json') -Raw).Replace('lib/bin.js', 'cli/dsh.js') |
        Set-Content -LiteralPath (Join-Path $package 'package.json') -Encoding Ascii
    return $package
}
function Set-BootTime([int]$milliseconds) { [Environment]::SetEnvironmentVariable('MOCK_DSH_BOOT_MS', "$milliseconds", 'Process') }
function Reset-Tracking { $script:serversSeen = 0; $script:windowsBeforeServer = 0 }
function Say([string]$text) { Write-Host ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $text) }

# ------------------------------------------------------------------ looking at the instance
# Every Get-* function below is used as @(Get-...), so that "nothing" is an empty array.
function Get-LauncherProcess {
    Get-CimInstance Win32_Process -Filter "Name='DSHLauncher.exe'" | Where-Object { $_.ExecutablePath -eq $exe }
}
function Get-ServerProcess {
    # the cmd.exe a launcher starts for the server: exactly one per server. It is known by the
    # server.log it was pointed at, the same way the launcher itself knows its own server.
    Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | Where-Object {
        $_.CommandLine -and $_.CommandLine.IndexOf($serverLog, [StringComparison]::OrdinalIgnoreCase) -ge 0 }
}
function Get-BrowserProcessId {
    $ids = New-Object 'System.Collections.Generic.HashSet[uint32]'
    foreach ($process in @(Get-CimInstance Win32_Process -Filter "Name='chrome.exe' OR Name='msedge.exe'")) {
        if ($process.CommandLine -and $process.CommandLine.IndexOf($browserProfileMarker, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            [void]$ids.Add([uint32]$process.ProcessId)
        }
    }
    return ,$ids
}
function Get-LauncherWindows {
    $ids = New-Object 'System.Collections.Generic.HashSet[uint32]'
    foreach ($process in @(Get-LauncherProcess)) { [void]$ids.Add([uint32]$process.ProcessId) }
    [DshLauncher.Tests.WindowProbe]::VisibleWindows($ids)
}
function Get-AppWindows {
    [DshLauncher.Tests.WindowProbe]::VisibleWindows((Get-BrowserProcessId)) |
        Where-Object { $_.ClassName -eq 'Chrome_WidgetWin_1' -and $_.Width -ge 300 -and $_.Height -ge 150 }
}
function Get-RecordedUrl {
    if (-not (Test-Path -LiteralPath (Join-Path $dataDirectory 'server.url'))) { return $null }
    $text = Get-Content -LiteralPath (Join-Path $dataDirectory 'server.url') -Raw     # $null for a file that is still empty
    if (-not $text) { return $null }
    return $text.Trim()
}
function Test-IsAnnounced([string]$url) {
    # the URL was the one on the double's "dsh web" line (not another entry point's, not an old server's)
    if (-not $url -or -not (Test-Path -LiteralPath $serverLog)) { return $false }
    $text = Get-Content -LiteralPath $serverLog -Raw
    if (-not $text) { return $false }
    return [regex]::IsMatch($text, '(?m)^\s*dsh web:\s*' + [regex]::Escape($url) + '(?=\s|$)')
}
function Get-LogLength {
    if (Test-Path -LiteralPath $launcherLog) { return @(Get-Content -LiteralPath $launcherLog).Count }
    return 0
}
function Get-NewLogLine([int]$mark) {
    Get-Content -LiteralPath $launcherLog -ErrorAction SilentlyContinue | Select-Object -Skip $mark |
        ForEach-Object { $_ -replace '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} ', '' }     # without the time it was written
}
# Whether a line written after the mark says so. For a look every few milliseconds: the file is
# opened so that the launcher can go on writing to it while it is read.
function Test-LogHasLine([int]$mark, [string]$text) {
    if (-not (Test-Path -LiteralPath $launcherLog)) { return $false }
    $stream = New-Object System.IO.FileStream($launcherLog, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    $reader = New-Object System.IO.StreamReader($stream)
    try { $lines = @($reader.ReadToEnd() -split "`n" | Select-Object -Skip $mark) } finally { $reader.Dispose() }
    return @($lines | Where-Object { $_ -match $text }).Count -gt 0
}
function Test-PortServing {
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $pending = $client.BeginConnect([System.Net.IPAddress]::Loopback, $port, $null, $null)
        if (-not $pending.AsyncWaitHandle.WaitOne(300)) { return $false }
        $client.EndConnect($pending)
        return $true
    } catch { return $false } finally { $client.Dispose() }
}

function Start-Launcher { Start-Process -FilePath $exe -ArgumentList '--no-dialogs' -PassThru }
function Close-App {
    foreach ($window in @(Get-AppWindows)) { [void][DshLauncher.Tests.WindowProbe]::Close($window.Handle) }
}
function Stop-ProcessTree([int]$processId) {
    # taskkill writes to stderr when there is nothing to kill; that must not stop the script
    $preference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & taskkill.exe /PID $processId /T /F *> $null } finally { $ErrorActionPreference = $preference }
}
function Remove-TestProcess {
    Close-App
    foreach ($server in @(Get-ServerProcess)) { Stop-ProcessTree $server.ProcessId }
    foreach ($launcher in @(Get-LauncherProcess)) { Stop-Process -Id $launcher.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 2
    foreach ($server in @(Get-ServerProcess)) { Stop-ProcessTree $server.ProcessId }
    foreach ($launcher in @(Get-LauncherProcess)) { Stop-Process -Id $launcher.ProcessId -Force -ErrorAction SilentlyContinue }
}

# Ready = one server, its launch URL recorded and the one it announced, one window that shows the UI.
function Test-Ready {
    $windows = @(Get-AppWindows)
    return ($windows.Count -eq 1 -and $windows[0].Title -match 'DeepSeek Harness$' -and @(Get-ServerProcess).Count -eq 1 -and
        (Test-IsAnnounced (Get-RecordedUrl)))
}
function Wait-Ready([int]$timeoutSeconds) {
    $started = Get-Date
    while (((New-TimeSpan $started (Get-Date)).TotalSeconds) -lt $timeoutSeconds) {
        $servers = @(Get-ServerProcess).Count
        if ($servers -gt $script:serversSeen) { $script:serversSeen = $servers }
        if (@(Get-AppWindows).Count -gt 0 -and -not (Test-IsAnnounced (Get-RecordedUrl))) { $script:windowsBeforeServer++ }
        if (Test-Ready) { return [Math]::Round(((New-TimeSpan $started (Get-Date)).TotalSeconds), 1) }
        Start-Sleep -Milliseconds 350
    }
    return -1
}
function Wait-Stopped([int]$timeoutSeconds) {
    $started = Get-Date
    while (((New-TimeSpan $started (Get-Date)).TotalSeconds) -lt $timeoutSeconds) {
        if (@(Get-LauncherProcess).Count -eq 0 -and @(Get-ServerProcess).Count -eq 0 -and @(Get-AppWindows).Count -eq 0) {
            return [Math]::Round(((New-TimeSpan $started (Get-Date)).TotalSeconds), 1)
        }
        Start-Sleep -Milliseconds 500
    }
    return -1
}
function Wait-Until([scriptblock]$condition, [int]$timeoutSeconds) {
    $started = Get-Date
    while (((New-TimeSpan $started (Get-Date)).TotalSeconds) -lt $timeoutSeconds) {
        if (& $condition) { return $true }
        Start-Sleep -Milliseconds 200
    }
    return $false
}
function Get-SplashWindows {
    Get-LauncherWindows | Where-Object { $_.Title -eq 'DSH Launcher' }
}

# Everything that must hold once a scenario has settled.
function Get-Problem([int]$logMark, [string]$expect, [string]$absent = '') {
    $problems = @()
    $servers = @(Get-ServerProcess)
    $windows = @(Get-AppWindows)
    $launchers = @(Get-LauncherProcess)
    $dialogs = @(Get-LauncherWindows | Where-Object { $_.ClassName -eq '#32770' })
    $recorded = Get-RecordedUrl
    if ($servers.Count -ne 1) { $problems += "$($servers.Count) servers are running" }
    if ($windows.Count -ne 1 -or $windows[0].Title -notmatch 'DeepSeek Harness$') { $problems += 'the app window is missing or does not show the UI' }
    if ($launchers.Count -ne 1) { $problems += "$($launchers.Count) launcher processes are running" }
    if ($dialogs.Count -gt 0) { $problems += 'an error dialog is open' }
    if (-not (Test-IsAnnounced $recorded)) { $problems += 'the recorded URL is not the one the running server announced' }
    if ($script:serversSeen -gt 1) { $problems += "$($script:serversSeen) servers were running at the same time" }
    if ($script:windowsBeforeServer -gt 0) { $problems += 'the window opened before the server was ready' }
    $lines = @(Get-NewLogLine $logMark)
    $errors = @($lines | Where-Object { $_ -match 'ERROR|never became ready|did not appear|could not' })
    if ($errors.Count -gt 0) { $problems += ($errors -join ' | ') }
    if ($expect -and @($lines | Where-Object { $_ -match $expect }).Count -eq 0) { $problems += "the log does not say '$expect'" }
    $unwanted = @($lines | Where-Object { $absent -and $_ -match $absent })
    if ($unwanted.Count -gt 0) { $problems += 'the log says what it should not: ' + ($unwanted -join ' | ') }
    return $problems
}
function Get-ServerStart([int]$logMark) {
    # the command lines the launcher started the server with, in order
    Get-NewLogLine $logMark | Where-Object { $_ -match '^starting the server: ' } | ForEach-Object { $_.Substring('starting the server: '.Length) }
}
function Get-DeadLaunchProblem([int]$logMark) {
    # what must hold after a launch against a server that died while booting: the launcher has given
    # up with an error that quotes the server, and has not opened a window for it
    Wait-Settled
    $problems = @()
    if (@(Get-LauncherProcess).Count -gt 0) { $problems += 'the launcher is still waiting for a server that died' }
    if (@(Get-AppWindows).Count -gt 0) { $problems += 'a window was opened for a server that never served' }
    if (@(Get-ServerProcess).Count -gt 0) { $problems += 'a server process was left behind' }
    $lines = @(Get-NewLogLine $logMark)
    if (@($lines | Where-Object { $_ -match '^ERROR The DeepSeek Harness server stopped during startup' }).Count -eq 0) {
        $problems += 'the log does not report that the server stopped during startup'
    }
    if (@($lines | Where-Object { $_ -match 'plugin tree failed to load' }).Count -eq 0) { $problems += 'the log does not quote what the server said last' }
    if (@($lines | Where-Object { $_ -match 'opening the app window' }).Count -gt 0) { $problems += 'the log says a window was opened' }
    return $problems
}

function Save-Screenshot([object]$window, [string]$path) {
    [DshLauncher.Tests.WindowProbe]::Capture($window.Handle, $path)
}

# Waits until the instance has settled: one launcher, one server, one window, steady for two
# seconds. A handover between two launcher instances is allowed to take a moment, so a fixed sleep
# would sometimes look at the wrong moment.
function Wait-Settled {
    $deadline = (Get-Date).AddSeconds(25)
    $stableSince = $null
    while ((Get-Date) -lt $deadline) {
        if (@(Get-LauncherProcess).Count -eq 1 -and @(Get-ServerProcess).Count -eq 1 -and @(Get-AppWindows).Count -eq 1) {
            if (-not $stableSince) { $stableSince = Get-Date }
            elseif ((New-TimeSpan $stableSince (Get-Date)).TotalSeconds -ge 2) { return }
        } else { $stableSince = $null }
        Start-Sleep -Milliseconds 400
    }
}

# ------------------------------------------------------------------ bookkeeping
$results = New-Object System.Collections.Generic.List[object]

function Add-Result([string]$scenario, [string[]]$problems, [double]$ready, [double]$stopped) {
    $outcome = 'PASS'
    $detail = @($problems)
    if ($detail.Count -gt 0 -or $stopped -lt 0) { $outcome = 'FAIL' }
    if ($stopped -lt 0) { $detail += 'did not stop after the window was closed' }
    $results.Add([pscustomobject]@{
        Scenario = $scenario; Outcome = $outcome; 'Ready (s)' = $ready; 'Stop (s)' = $stopped; Detail = ($detail -join ' | ')
    })
    Say ('{0,-56} {1}' -f $scenario, $outcome)
    if ($outcome -eq 'FAIL') {
        # what the launcher did, and what was still there, for the next time this happens on a
        # machine that is not this one
        Say ('      still here: {0} launcher(s), {1} server(s), {2} app window(s), {3} browser process(es)' -f
            @(Get-LauncherProcess).Count, @(Get-ServerProcess).Count, @(Get-AppWindows).Count, (Get-BrowserProcessId).Count)
        Get-Content -LiteralPath $launcherLog -ErrorAction SilentlyContinue | Select-Object -Last 35 |
            ForEach-Object { Say ('      ' + ($_ -replace 'token=\S+', 'token=[hidden]')) }
    }
}
# Launches, checks the settled state, closes the window and checks that everything stops.
function Invoke-Once([string]$name, [string]$expect = '', [string]$absent = '') {
    Reset-Tracking
    $logMark = Get-LogLength
    [void](Start-Launcher)
    $ready = Wait-Ready 90
    if ($ready -lt 0) { Add-Result $name @('never became ready') $ready -1; Remove-TestProcess; return }
    Wait-Settled
    $problems = @(Get-Problem $logMark $expect $absent)
    Close-App
    $stopped = Wait-Stopped 45
    Add-Result $name $problems $ready $stopped
    if ($problems.Count -gt 0 -or $stopped -lt 0) { Remove-TestProcess }
}
# Checks the settled state, closes the window and checks that everything stops. Problems found on
# the way (-Problems) are reported with the rest.
function Complete-Scenario([string]$scenario, [int]$logMark, [double]$ready, [string]$expect = '', [string]$absent = '', [string[]]$problemsSoFar = @()) {
    Wait-Settled
    $problems = @($problemsSoFar) + @(Get-Problem $logMark $expect $absent)
    Close-App
    $stopped = Wait-Stopped 45
    Add-Result $scenario $problems $ready $stopped
    if ($problems.Count -gt 0 -or $stopped -lt 0) { Remove-TestProcess }
}

# ------------------------------------------------------------------ the scenarios
try {
    Remove-TestProcess
    Say ("test instance: port $port, data $dataDirectory")

    if ($ScreenshotDirectory) {
        # One picture of the splash for the documentation, taken while the server is made to boot slowly.
        New-Item -ItemType Directory -Force -Path $ScreenshotDirectory | Out-Null
        Use-Dsh $mockBin 'modern'
        Set-BootTime 8000
        Reset-Tracking
        [void](Start-Launcher)
        $found = Wait-Until { @(Get-SplashWindows).Count -gt 0 } 15
        if ($found) {
            Start-Sleep -Milliseconds 1500
            $path = Join-Path $ScreenshotDirectory 'splash.png'
            $splash = @(Get-SplashWindows)
            Save-Screenshot $splash[0] $path
            Say "saved $path"
        }
        [void](Wait-Ready 60)
        Close-App
        [void](Wait-Stopped 45)
    }

    foreach ($scenario in $Scenarios) {
        Use-Dsh $mockBin 'modern'
        Set-BootTime 1500
        [Environment]::SetEnvironmentVariable('DSH_LAUNCHER_BROWSER_ARGS', $null, 'Process')
        [Environment]::SetEnvironmentVariable('DSH_LAUNCHER_BOOT_TIMEOUT', $null, 'Process')

        if ($scenario -eq 'reopen') {
            # Closing the window does not stop the server at once (the monitor looks every two seconds),
            # so a quick reopen meets a server that is still running. It must be reused, never duplicated.
            foreach ($delay in $ReopenDelays) {
                $name = "close, reopen after $delay s"
                Reset-Tracking
                $logMark = Get-LogLength
                [void](Start-Launcher)
                $ready = Wait-Ready 60
                if ($ready -lt 0) { Add-Result $name @('the first launch never became ready') $ready -1; Remove-TestProcess; continue }
                $problems = @(Get-Problem $logMark '')
                if ($problems.Count -gt 0) { Add-Result "first launch, before: $name" $problems $ready -1; Remove-TestProcess; continue }

                Reset-Tracking
                $logMark = Get-LogLength
                Close-App
                Start-Sleep -Milliseconds ([int]($delay * 1000))
                [void](Start-Launcher)
                $ready = Wait-Ready 90
                if ($ready -lt 0) { Add-Result $name @('the reopen never became ready') $ready -1; Remove-TestProcess; continue }
                Complete-Scenario $name $logMark $ready
            }
        }
        elseif ($scenario -eq 'double-launch') {
            $name = 'two launches at once'
            Reset-Tracking
            $logMark = Get-LogLength
            [void](Start-Launcher)
            Start-Sleep -Milliseconds 300
            [void](Start-Launcher)
            $ready = Wait-Ready 90
            if ($ready -lt 0) { Add-Result $name @('never became ready') $ready -1; Remove-TestProcess; continue }
            Complete-Scenario $name $logMark $ready
        }
        elseif ($scenario -eq 'cancel-splash') {
            $name = 'splash closed while the server boots, then relaunch'
            Set-BootTime 8000
            Reset-Tracking
            $logMark = Get-LogLength
            [void](Start-Launcher)
            $found = Wait-Until { @(Get-SplashWindows).Count -gt 0 } 15
            if (-not $found) { Add-Result $name @('the splash never appeared') -1 -1; Remove-TestProcess; continue }
            foreach ($window in @(Get-SplashWindows)) { [void][DshLauncher.Tests.WindowProbe]::Close($window.Handle) }
            Start-Sleep -Milliseconds 500
            Set-BootTime 1500
            [void](Start-Launcher)
            $ready = Wait-Ready 90
            if ($ready -lt 0) { Add-Result $name @('never became ready after the splash was closed') $ready -1; Remove-TestProcess; continue }
            Complete-Scenario $name $logMark $ready
        }
        elseif ($scenario -eq 'launch-during-boot') {
            # The second launch waits for the first one; it must not start a second server.
            $name = 'second launch while the server is still booting'
            Set-BootTime 8000
            Reset-Tracking
            $logMark = Get-LogLength
            [void](Start-Launcher)
            Start-Sleep -Milliseconds 1000
            [void](Start-Launcher)
            $ready = Wait-Ready 90
            if ($ready -lt 0) { Add-Result $name @('never became ready') $ready -1; Remove-TestProcess; continue }
            Complete-Scenario $name $logMark $ready
        }
        elseif ($scenario -eq 'adopt-booting-server') {
            # The launcher that started the server dies. The next launch must adopt that server instead
            # of starting a second one next to it.
            $name = 'launcher dies while the server boots, then relaunch'
            Set-BootTime 8000
            Reset-Tracking
            $logMark = Get-LogLength
            $first = Start-Launcher
            $started = Wait-Until { @(Get-ServerProcess).Count -eq 1 } 15       # the launcher has started its server ...
            if (-not $started) { Add-Result $name @('the first launcher never started a server') -1 -1; Remove-TestProcess; continue }
            Stop-Process -Id $first.Id -Force                                     # ... and dies while it is still booting
            Start-Sleep -Milliseconds 300
            [void](Start-Launcher)
            $ready = Wait-Ready 90
            if ($ready -lt 0) { Add-Result $name @('never became ready') $ready -1; Remove-TestProcess; continue }
            Complete-Scenario $name $logMark $ready 'still booting'
        }
        elseif ($scenario -eq 'dead-window') {
            # The server is killed under the open window. The next launch replaces the dead window.
            $name = 'server dies while the window is open, then relaunch'
            Reset-Tracking
            [void](Start-Launcher)
            $ready = Wait-Ready 60
            if ($ready -lt 0) { Add-Result $name @('the first launch never became ready') $ready -1; Remove-TestProcess; continue }
            foreach ($server in @(Get-ServerProcess)) { Stop-ProcessTree $server.ProcessId }
            Wait-Settled
            if (@(Get-AppWindows).Count -ne 1) { Add-Result $name @('the window did not stay open when the server died') $ready -1; Remove-TestProcess; continue }

            Reset-Tracking
            $logMark = Get-LogLength
            [void](Start-Launcher)
            $ready = Wait-Ready 90
            if ($ready -lt 0) { Add-Result $name @('the relaunch never became ready') $ready -1; Remove-TestProcess; continue }
            Complete-Scenario $name $logMark $ready 'no server behind it any more'
        }
        elseif ($scenario -eq 'dsh-legacy') {
            # A dsh from before --no-open existed: the first server dies on the flag, the launcher
            # must start it again without, and remember that for the next launch. The URL has no
            # token and carries the LAN address; it must still be the one opened.
            $package = New-MockPackage 'legacy'
            Use-Dsh (Join-Path $package 'cli\dsh.js') 'legacy'
            $name = 'dsh without --no-open (as before 0.1.1)'
            Reset-Tracking
            $logMark = Get-LogLength
            [void](Start-Launcher)
            $ready = Wait-Ready 90
            if ($ready -lt 0) { Add-Result $name @('never became ready') $ready -1; Remove-TestProcess; continue }
            Wait-Settled
            $problems = @(Get-Problem $logMark 'does not accept --no-open')
            $starts = @(Get-ServerStart $logMark)
            if ($starts.Count -ne 2) { $problems += "the server was started $($starts.Count) times, not twice" }
            elseif ($starts[0] -notmatch ' --no-open$' -or $starts[1] -match '--no-open') { $problems += 'the second start is not the one without the flag: ' + ($starts -join ' / ') }
            if (-not (Test-Path -LiteralPath (Join-Path $dataDirectory 'dsh.txt'))) { $problems += 'the refusal was not written down' }
            Close-App
            $stopped = Wait-Stopped 45
            Add-Result $name $problems $ready $stopped
            if ($problems.Count -gt 0 -or $stopped -lt 0) { Remove-TestProcess; continue }

            Reset-Tracking
            $logMark = Get-LogLength
            [void](Start-Launcher)
            $ready = Wait-Ready 90
            if ($ready -lt 0) { Add-Result 'dsh without --no-open, launched again' @('never became ready') $ready -1; Remove-TestProcess; continue }
            Wait-Settled
            $problems = @(Get-Problem $logMark '' '--no-open')
            $starts = @(Get-ServerStart $logMark)
            if ($starts.Count -ne 1) { $problems += "the server was started $($starts.Count) times, not once" }
            Close-App
            $stopped = Wait-Stopped 45
            Add-Result 'dsh without --no-open, launched again' $problems $ready $stopped
            if ($problems.Count -gt 0 -or $stopped -lt 0) { Remove-TestProcess }
        }
        elseif ($scenario -eq 'dsh-entries') {
            # A dsh that prints one line per entry point after its own: the window must get the first.
            Use-Dsh $mockBin 'entries'
            $name = 'dsh that prints other entry points (as from 0.2.3)'
            Reset-Tracking
            $logMark = Get-LogLength
            [void](Start-Launcher)
            $ready = Wait-Ready 90
            if ($ready -lt 0) { Add-Result $name @('never became ready') $ready -1; Remove-TestProcess; continue }
            Wait-Settled
            $problems = @(Get-Problem $logMark '')
            if ((Get-RecordedUrl) -match '/other/') { $problems += 'another entry point was opened instead of the web UI' }
            Close-App
            $stopped = Wait-Stopped 45
            Add-Result $name $problems $ready $stopped
            if ($problems.Count -gt 0 -or $stopped -lt 0) { Remove-TestProcess }
        }
        elseif ($scenario -eq 'dsh-relocated') {
            # A package whose entry point is not lib\bin.js, pointed at by its directory: the launcher
            # has to take both from its package.json.
            $package = New-MockPackage 'relocated'
            Use-Dsh $package 'modern'
            Invoke-Once 'dsh whose entry point is elsewhere, given by its folder' ('cli\\dsh\.js')
        }
        elseif ($scenario -eq 'dsh-announces-early') {
            # A dsh that prints its URL before it listens, as the 0.1.0 generation did. The launcher
            # has to wait until the port serves: a window opened earlier shows an error page.
            Use-Dsh $mockBin 'modern' 4000
            $name = 'dsh that announces its URL before it serves'
            Reset-Tracking
            $logMark = Get-LogLength
            [void](Start-Launcher)
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $servedAfter = -1.0; $windowAfter = -1.0
            while (($servedAfter -lt 0 -or $windowAfter -lt 0) -and $watch.Elapsed.TotalSeconds -lt 60) {
                if ($servedAfter -lt 0 -and (Test-PortServing)) { $servedAfter = [Math]::Round($watch.Elapsed.TotalSeconds, 2) }
                if ($windowAfter -lt 0 -and @(Get-AppWindows).Count -gt 0) { $windowAfter = [Math]::Round($watch.Elapsed.TotalSeconds, 2) }
                if (@(Get-LauncherProcess).Count -eq 0) { break }
                Start-Sleep -Milliseconds 100
            }
            $ready = Wait-Ready 60
            $problems = @()
            if ($ready -lt 0) { $problems += 'never became ready' }
            if ($servedAfter -lt 0) { $problems += 'the port was never seen serving' }
            if ($windowAfter -ge 0 -and $servedAfter -ge 0 -and $windowAfter -lt $servedAfter) {
                $problems += "the window came at $windowAfter s, before the port served at $servedAfter s"
            }
            if ($problems.Count -gt 0) { Add-Result $name $problems $ready -1; Remove-TestProcess; continue }
            Complete-Scenario $name $logMark $ready 'waiting until it serves'
        }
        elseif ($scenario -eq 'dsh-dies-after-url') {
            # A dsh that prints its URL and dies while booting, as a release with a broken plugin tree
            # does. No window may be opened for it. The next launch tries again the same way: nothing
            # of the failed attempt gets in the way.
            Use-Dsh $mockBin 'dying'
            foreach ($attempt in 'first launch', 'launch again') {
                $name = "dsh that dies after announcing its URL: $attempt"
                Reset-Tracking
                $logMark = Get-LogLength
                $launcher = Start-Launcher
                [void](Wait-Until { $launcher.HasExited } 60)
                $problems = @(Get-DeadLaunchProblem $logMark)
                if (-not $launcher.HasExited -or $launcher.ExitCode -ne 1) { $problems += "the launcher exited with code $($launcher.ExitCode), not 1" }
                $stopped = Wait-Stopped 30
                Add-Result $name $problems -1 $stopped
                if ($problems.Count -gt 0 -or $stopped -lt 0) { Remove-TestProcess; break }
            }
        }
        elseif ($scenario -eq 'browser-args') {
            # Extra arguments from DSH_LAUNCHER_BROWSER_ARGS reach the browser, after the launcher's own.
            [Environment]::SetEnvironmentVariable('DSH_LAUNCHER_BROWSER_ARGS', '--window-size=777,555', 'Process')
            $name = 'extra browser arguments reach the browser'
            Reset-Tracking
            $logMark = Get-LogLength
            [void](Start-Launcher)
            $ready = Wait-Ready 90
            if ($ready -lt 0) { Add-Result $name @('never became ready') $ready -1; Remove-TestProcess; continue }
            Wait-Settled
            # the user's arguments come last, whatever the launcher's own are
            $problems = @(Get-Problem $logMark ('opening the app window: .*--window-size=777,555$'))
            if (@(Get-NewLogLine $logMark | Where-Object { $_ -match 'opening the app window: .*--disable-background-mode' }).Count -eq 0) {
                $problems += 'the browser is not told to close with its window'
            }
            $browsers = @(Get-CimInstance Win32_Process -Filter "Name='chrome.exe' OR Name='msedge.exe'" | Where-Object {
                $_.CommandLine -and $_.CommandLine.IndexOf($browserProfileMarker, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
            if (@($browsers | Where-Object { $_.CommandLine -match '--window-size=777,555' }).Count -eq 0) {
                $problems += 'the browser was not started with the extra arguments after the launcher''s own'
            }
            Close-App
            $stopped = Wait-Stopped 45
            Add-Result $name $problems $ready $stopped
            if ($problems.Count -gt 0 -or $stopped -lt 0) { Remove-TestProcess }
        }
        elseif ($scenario -eq 'minimized-window') {
            # The window is minimized while something else is done, and later the launcher is started
            # again to get it back. A minimized window reports the size of its taskbar button, which
            # must not be taken for a window that is gone: the server, and whatever the app is running
            # in it, has to stay.
            $name = 'window minimized, then the launcher started again'
            Reset-Tracking
            $logMark = Get-LogLength
            [void](Start-Launcher)
            $ready = Wait-Ready 60
            if ($ready -lt 0) { Add-Result $name @('never became ready') $ready -1; Remove-TestProcess; continue }
            Wait-Settled
            $windows = @(Get-AppWindows)
            $servers = @(Get-ServerProcess)
            if ($windows.Count -ne 1 -or $servers.Count -ne 1) { Add-Result $name @('not one window over one server to begin with') $ready -1; Remove-TestProcess; continue }
            $window = $windows[0].Handle
            $serverBefore = $servers[0].ProcessId
            [void][DshLauncher.Tests.WindowProbe]::Minimize($window)
            Start-Sleep -Seconds 9                         # longer than the polls after which a closed window stops the server
            $problems = @()
            if (-not [DshLauncher.Tests.WindowProbe]::IsMinimized($window)) { $problems += 'the window did not stay minimized' }
            $servers = @(Get-ServerProcess)
            if ($servers.Count -ne 1 -or $servers[0].ProcessId -ne $serverBefore) { $problems += 'the server was stopped while the window was minimized' }
            if (@(Get-LauncherProcess).Count -ne 1) { $problems += 'the launcher is not watching the minimized window any more' }
            $said = @(Get-NewLogLine $logMark | Where-Object { $_ -match 'app window closed|stopping the server' })
            if ($said.Count -gt 0) { $problems += 'while the window was minimized, the log says: ' + ($said -join ' | ') }
            [void](Start-Launcher)                        # as the user does to get the window back
            $restored = Wait-Until { -not [DshLauncher.Tests.WindowProbe]::IsMinimized($window) } 30
            if (-not $restored) {
                $problems += 'starting the launcher again did not bring the minimized window back'
                [void][DshLauncher.Tests.WindowProbe]::Close($window)     # not to leave it for the next scenario
            }
            Complete-Scenario $name $logMark $ready 'app window already open; bringing it to the front' 'never became ready' $problems
        }
        elseif ($scenario -eq 'old-server') {
            # The launcher that watched the window is ended, and the window is closed after that:
            # nothing stops the server now. Started again later, the launcher meets a server that has
            # been up for longer than a boot takes. One that is serving must be reused, with whatever
            # the app is still running in it, not stopped as one that never became ready.
            [Environment]::SetEnvironmentVariable('DSH_LAUNCHER_BOOT_TIMEOUT', '10', 'Process')
            $name = 'watcher ended, window closed later, launched again'
            Reset-Tracking
            $logMark = Get-LogLength
            $first = Start-Launcher
            $ready = Wait-Ready 60
            if ($ready -lt 0) { Add-Result $name @('never became ready') $ready -1; Remove-TestProcess; continue }
            Wait-Settled
            $servers = @(Get-ServerProcess)
            if ($servers.Count -ne 1) { Add-Result $name @('not one server to begin with') $ready -1; Remove-TestProcess; continue }
            $serverBefore = $servers[0].ProcessId
            Stop-Process -Id $first.Id -Force                         # the watcher is gone ...
            Close-App                                                   # ... so this leaves the server running
            Start-Sleep -Seconds 14                                      # by now the server is older than the boot timeout
            $problems = @()
            $servers = @(Get-ServerProcess)
            if ($servers.Count -ne 1 -or $servers[0].ProcessId -ne $serverBefore) { $problems += 'closing the window stopped the server although nothing was watching it' }
            [void](Start-Launcher)
            $ready = Wait-Ready 90
            if ($ready -lt 0) { Add-Result $name ($problems + @('the relaunch never became ready')) $ready -1; Remove-TestProcess; continue }
            $servers = @(Get-ServerProcess)
            if ($servers.Count -ne 1 -or $servers[0].ProcessId -ne $serverBefore) { $problems += 'the server that was serving was replaced instead of reused' }
            $starts = @(Get-ServerStart $logMark)
            if ($starts.Count -ne 1) { $problems += "the server was started $($starts.Count) times, not once" }
            Complete-Scenario $name $logMark $ready 'reusing the server that started earlier' 'never became ready' $problems
        }
        elseif ($scenario -eq 'closed-at-once') {
            # The window is closed the moment the launcher says it is watching, before its first look
            # (a scan of the process list) can have found it. The launcher saw the window before it began
            # watching, so this is a window that was closed, not one that never appeared: the server
            # has to stop, not stay behind as a hidden one.
            $name = 'window closed the moment the launcher watches it'
            Reset-Tracking
            $logMark = Get-LogLength
            $watch = [Diagnostics.Stopwatch]::StartNew()
            [void](Start-Launcher)
            if (-not (Wait-Until { @(Get-AppWindows).Count -gt 0 } 90)) {
                Add-Result $name @('no app window appeared') -1 -1; Remove-TestProcess; continue
            }
            $window = @(Get-AppWindows)[0]
            $ready = [Math]::Round($watch.Elapsed.TotalSeconds, 1)
            $deadline = (Get-Date).AddSeconds(30)
            while ((Get-Date) -lt $deadline -and -not (Test-LogHasLine $logMark 'watching the app window')) { Start-Sleep -Milliseconds 10 }
            [void][DshLauncher.Tests.WindowProbe]::Close($window.Handle)
            $stopped = Wait-Stopped 45
            $problems = @()
            $mistaken = @(Get-NewLogLine $logMark | Where-Object { $_ -match 'no app window appeared|did not appear' })
            if ($mistaken.Count -gt 0) { $problems += 'the launcher took the window for one that never appeared: ' + ($mistaken -join ' | ') }
            Add-Result $name $problems $ready $stopped
            if ($problems.Count -gt 0 -or $stopped -lt 0) { Remove-TestProcess }
        }
    }
}
finally {
    Remove-TestProcess
    foreach ($name in $savedEnvironment.Keys) { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process') }
    if (Test-Path -LiteralPath $dataDirectory) { Remove-Item -LiteralPath $dataDirectory -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Host ''
$results | Format-Table -AutoSize -Wrap | Out-String -Width 200 | Write-Host
$failed = @($results | Where-Object { $_.Outcome -eq 'FAIL' }).Count
Say ('{0} passed, {1} failed' -f ($results.Count - $failed), $failed)
if ($failed -gt 0) { exit 1 }
exit 0
