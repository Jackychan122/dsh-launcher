<#
.SYNOPSIS
    Runs DSHLauncher.exe against real releases of DeepSeek Harness.
.DESCRIPTION
    For each release it checks what must hold for every version of dsh, whatever `dsh web` prints
    and accepts: the server boots, the address the launcher took from its output logs a browser in,
    the page is served, the app window appears with the page drawn in it, and closing the window
    stops the server.

    Each release gets a scratch directory of its own: a private DSH_HOME (so that the settings and
    sessions under the user's own ~/.dsh are never touched), a private data directory for the
    launcher, and a free port. Real browser windows open and close on the desktop while this runs.
    Build first with .\build.ps1.
.PARAMETER BinaryDirectory
    Where DSHLauncher.exe is. Default: out\ next to the repository.
.PARAMETER Versions
    npm versions or tags of @deepseek-ai/dsh, each installed with npm into a scratch directory of
    its own. The dsh on the machine is left as it is.
.PARAMETER DshBin
    A dsh the launcher is pointed at instead: its folder, its package.json, or its dsh script.
.PARAMETER AllowScripts
    The packages whose install scripts npm 12 may run. npm 12 runs none unless they are named here,
    and accepts this only together with a global install, which is what the script does.
.PARAMETER BootTimeoutSeconds
    How long the launcher may wait for one server to boot. Default: 300.
.PARAMETER ScreenshotDirectory
    When given, a picture of each app window is saved there once its page has been drawn. It is a
    picture of the window alone, whatever else is on the screen.
.PARAMETER Keep
    Leave the scratch directories behind, for looking at the logs.
.EXAMPLE
    .\tests\Invoke-Compatibility.ps1
.EXAMPLE
    .\tests\Invoke-Compatibility.ps1 -Versions latest,next -Keep
.EXAMPLE
    .\tests\Invoke-Compatibility.ps1 -DshBin C:\src\dsh
#>
param(
    [string]$BinaryDirectory = (Join-Path (Split-Path $PSScriptRoot -Parent) 'out'),
    [string[]]$Versions = @(),
    [string]$DshBin = '',
    [string[]]$AllowScripts = @('@deepseek-ai/dsh-subprocess-local', 'koffi', 'node-pty', 'protobufjs'),
    [int]$BootTimeoutSeconds = 300,
    [string]$ScreenshotDirectory = '',
    [switch]$Keep
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($Versions -and $DshBin) { throw 'Pass either -Versions or -DshBin, not both.' }
if ($BootTimeoutSeconds -lt 30) { throw '-BootTimeoutSeconds must be 30 or more.' }
foreach ($name in $AllowScripts) {
    if ($name -notmatch '^(@[A-Za-z0-9._-]+/)?[A-Za-z0-9._-]+$') { throw "Not a package name: $name" }
}
if ($ScreenshotDirectory) { $ScreenshotDirectory = [IO.Path]::GetFullPath($ScreenshotDirectory) }

$exe = Join-Path $BinaryDirectory 'DSHLauncher.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw "Not found: $exe. Build first with .\build.ps1, or pass -BinaryDirectory." }
$exe = (Resolve-Path -LiteralPath $exe).Path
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
Add-Type -AssemblyName System.Net.Http

$scratchRoot = Join-Path ([IO.Path]::GetTempPath()) ('dsh-launcher-compat-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $scratchRoot | Out-Null
$results = New-Object System.Collections.Generic.List[object]

function Say([string]$text) { Write-Host ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $text) }
function Hide-Token([string]$text) { return [regex]::Replace($text, 'token=[^\s&"''<>]+', 'token=[hidden]') }

# A dsh home contains junctions into the installed packages. rmdir takes a junction away without
# following it; Remove-Item -Recurse is not trusted to.
function Remove-Tree([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return }
    $preference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & cmd.exe /d /c rmdir /s /q "$path" *> $null } finally { $ErrorActionPreference = $preference }
}

function Get-FreePort {
    $listener = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback), 0
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $listener.Stop()
    return $port
}

function Test-PortOpen([int]$port) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $pending = $client.BeginConnect([System.Net.IPAddress]::Loopback, $port, $null, $null)
        if (-not $pending.AsyncWaitHandle.WaitOne(500)) { return $false }
        $client.EndConnect($pending)
        return $true
    } catch { return $false } finally { $client.Dispose() }
}

function Get-Http([string]$url, [System.Net.CookieContainer]$cookies) {
    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.AllowAutoRedirect = $false
    $handler.UseProxy = $false
    $handler.CookieContainer = $cookies
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(30)
    try {
        $response = $client.GetAsync($url).GetAwaiter().GetResult()
        try { return [pscustomobject]@{ Status = [int]$response.StatusCode; Body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult() } }
        finally { $response.Dispose() }
    } finally { $client.Dispose(); $handler.Dispose() }
}

function Find-InstalledDsh {
    $roots = @((Join-Path $env:APPDATA 'npm\node_modules'), (Join-Path $env:ProgramFiles 'nodejs\node_modules'))
    if ($env:NVM_SYMLINK) { $roots += Join-Path $env:NVM_SYMLINK 'node_modules' }
    $npm = Get-Command npm -ErrorAction SilentlyContinue
    if ($npm) {
        $preference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try { $root = @(& $npm.Source root -g 2>$null)[0] } finally { $ErrorActionPreference = $preference }
        if ($root) { $roots += "$root".Trim() }
    }
    foreach ($root in $roots) {
        if (-not $root) { continue }
        $package = Join-Path $root '@deepseek-ai\dsh\package.json'
        if (Test-Path -LiteralPath $package) { return (Resolve-Path -LiteralPath $package).Path }
    }
    return $null
}

# Installs one release into a scratch prefix, the way `npm install -g` does but with --prefix
# pointing at the scratch directory, and returns its package.json.
function Install-Dsh([string]$version) {
    if ($version -notmatch '^[A-Za-z0-9._-]+$') { throw "Not a version or a tag: $version" }
    $npm = Get-Command npm -ErrorAction SilentlyContinue
    if (-not $npm) { throw 'npm was not found on the PATH; it is needed to install DeepSeek Harness.' }
    $prefix = Join-Path $scratchRoot ('npm-' + $version)
    New-Item -ItemType Directory -Force -Path $prefix | Out-Null
    $major = [int]((& $npm.Source --version) -split '\.')[0]
    $arguments = @('install', '--global', '--prefix', $prefix, '--no-audit', '--no-fund', '--loglevel=warn')
    # npm 12 runs no dependency's install script unless it is named (and takes that only on a global install)
    if ($major -ge 12 -and $AllowScripts.Count -gt 0) { $arguments += '--allow-scripts=' + ($AllowScripts -join ',') }
    $arguments += '@deepseek-ai/dsh@' + $version
    Say "installing @deepseek-ai/dsh@$version into $prefix ..."
    $preference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $npm.Source @arguments | ForEach-Object { Write-Host "  npm: $_" }; $code = $LASTEXITCODE } finally { $ErrorActionPreference = $preference }
    if ($code -ne 0) { throw "npm could not install @deepseek-ai/dsh@$version (exit code $code)." }
    $package = Join-Path $prefix 'node_modules\@deepseek-ai\dsh\package.json'
    if (-not (Test-Path -LiteralPath $package)) { throw "npm installed @deepseek-ai/dsh@$version, but $package is not there." }
    return $package
}

# One run against one release. `pointTo` is what DSH_LAUNCHER_DSH_BIN is set to: empty lets the
# launcher find dsh itself, the way a normal installation does.
function Invoke-Target([string]$label, [string]$pointTo) {
    $scratch = Join-Path $scratchRoot ($label -replace '[^A-Za-z0-9._-]', '_')
    $data = Join-Path $scratch 'launcher data'
    $home2 = Join-Path $scratch 'home'
    foreach ($directory in $data, (Join-Path $home2 '.dsh'), (Join-Path $home2 '.agents')) {
        New-Item -ItemType Directory -Force -Path $directory | Out-Null
    }
    $port = Get-FreePort
    $serverLog = Join-Path $data 'server.log'
    $urlFile = Join-Path $data 'server.url'
    $launcherLog = Join-Path $data 'launcher.log'
    $profileMarker = Join-Path $data 'browser-'
    $baseUrl = "http://127.0.0.1:$port/"
    $problems = New-Object System.Collections.Generic.List[string]
    $login = '-'; $pageStatus = '-'; $ready = '-'; $shown = '-'; $stoppedIn = '-'

    $launcherFilter = "Name='DSHLauncher.exe'"
    function Get-LauncherProcess { Get-CimInstance Win32_Process -Filter $launcherFilter | Where-Object { $_.ExecutablePath -eq $exe } }
    function Get-ServerProcess {
        Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | Where-Object {
            $_.CommandLine -and $_.CommandLine.IndexOf($serverLog, [StringComparison]::OrdinalIgnoreCase) -ge 0 }
    }
    function Get-AppWindows {
        $ids = New-Object 'System.Collections.Generic.HashSet[uint32]'
        foreach ($process in @(Get-CimInstance Win32_Process -Filter "Name='chrome.exe' OR Name='msedge.exe'")) {
            if ($process.CommandLine -and $process.CommandLine.IndexOf($profileMarker, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                [void]$ids.Add([uint32]$process.ProcessId)
            }
        }
        [DshLauncher.Tests.WindowProbe]::VisibleWindows($ids) |
            Where-Object { $_.ClassName -eq 'Chrome_WidgetWin_1' -and $_.Width -ge 300 -and $_.Height -ge 150 }
    }
    function Stop-Everything {
        foreach ($window in @(Get-AppWindows)) { [void][DshLauncher.Tests.WindowProbe]::Close($window.Handle) }
        foreach ($server in @(Get-ServerProcess)) {
            $preference = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try { & taskkill.exe /PID $server.ProcessId /T /F *> $null } finally { $ErrorActionPreference = $preference }
        }
        foreach ($launcher in @(Get-LauncherProcess)) { Stop-Process -Id $launcher.ProcessId -Force -ErrorAction SilentlyContinue }
    }
    # Whether the launcher's log says so already. The file is opened so that the launcher can go on
    # writing to it while it is read.
    function Test-LogHasLine([string]$text) {
        if (-not (Test-Path -LiteralPath $launcherLog)) { return $false }
        $stream = New-Object System.IO.FileStream($launcherLog, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            $reader = New-Object System.IO.StreamReader($stream)
            try { return $reader.ReadToEnd().IndexOf($text, [StringComparison]::Ordinal) -ge 0 } finally { $reader.Dispose() }
        } finally { $stream.Dispose() }
    }

    $names = 'DSH_LAUNCHER_PORT', 'DSH_LAUNCHER_DATA', 'DSH_LAUNCHER_DSH_BIN', 'DSH_LAUNCHER_BROWSER_ARGS', 'DSH_HOME', 'DSH_AGENTS_HOME', 'USERPROFILE'
    $saved = @{}
    foreach ($name in $names) { $saved[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
    try {
        [Environment]::SetEnvironmentVariable('DSH_LAUNCHER_PORT', "$port", 'Process')
        [Environment]::SetEnvironmentVariable('DSH_LAUNCHER_DATA', $data, 'Process')
        [Environment]::SetEnvironmentVariable('DSH_LAUNCHER_DSH_BIN', $pointTo, 'Process')
        # The browser does not draw a window that other windows cover entirely, and whoever is at the
        # machine may well have one open. Told not to look for covered windows, it draws all the same,
        # and whether the page came up can be seen in the window itself.
        [Environment]::SetEnvironmentVariable('DSH_LAUNCHER_BROWSER_ARGS', '--disable-features=Translate,CalculateNativeWinOcclusion', 'Process')
        [Environment]::SetEnvironmentVariable('DSH_HOME', (Join-Path $home2 '.dsh'), 'Process')
        [Environment]::SetEnvironmentVariable('DSH_AGENTS_HOME', (Join-Path $home2 '.agents'), 'Process')
        [Environment]::SetEnvironmentVariable('USERPROFILE', $home2, 'Process')      # for releases from before DSH_HOME existed

        $watch = [Diagnostics.Stopwatch]::StartNew()
        [void](Start-Process -FilePath $exe -ArgumentList '--no-dialogs' -PassThru)

        # 1. The server boots, and the launcher takes a URL from what it prints.
        $url = $null; $gaveUp = $false
        while ($watch.Elapsed.TotalSeconds -lt $BootTimeoutSeconds) {
            if (Test-Path -LiteralPath $urlFile) {
                $text = Get-Content -LiteralPath $urlFile -Raw
                if ($text) { $url = $text.Trim(); $ready = [Math]::Round($watch.Elapsed.TotalSeconds, 1); break }
            }
            if (@(Get-LauncherProcess).Count -eq 0) { $gaveUp = $true; break }    # it gave up
            Start-Sleep -Milliseconds 400
        }
        if (-not $url -and $gaveUp) {
            # what it reported, without the time it was written
            $reported = @(Get-Content -LiteralPath $launcherLog -ErrorAction SilentlyContinue | Where-Object { $_ -match ' ERROR ' } |
                ForEach-Object { Hide-Token ($_ -replace '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} ', '') })
            $problems.Add('the launcher gave up before the server served' + $(if ($reported.Count -gt 0) { ': ' + $reported[0] } else { '' }))
        }
        elseif (-not $url) { $problems.Add('the launcher took no URL from the server within ' + $BootTimeoutSeconds + ' seconds') }

        # 2. That URL logs a browser in, and the page is then served.
        if ($url) {
            $cookies = New-Object System.Net.CookieContainer
            $empty = New-Object System.Net.CookieContainer
            try {
                [void](Get-Http $baseUrl $empty)                             # must answer at all
                $answer = Get-Http $url $cookies
                $login = "$($answer.Status), $($cookies.Count) cookie(s)"
                $page = Get-Http $baseUrl $cookies
                $pageStatus = "$($page.Status)"
                if ($page.Status -ne 200 -or $page.Body -notmatch '(?i)<html') {
                    $problems.Add("the page is not served once the announced URL was followed (HTTP $($page.Status))")
                }
            } catch { $problems.Add('the server did not answer an HTTP request: ' + $_.Exception.Message) }
        }

        # 3. The app window appears, and the page in it gets drawn. Until then the window is a flat
        #    surface, so what the window shows is counted: a page that has been drawn has many colours.
        $window = $null
        $deadline = $watch.Elapsed.TotalSeconds + 90
        while ($watch.Elapsed.TotalSeconds -lt $deadline) {
            $windows = @(Get-AppWindows)
            if ($windows.Count -gt 0) { $window = $windows[0]; break }
            if (@(Get-LauncherProcess).Count -eq 0) { break }
            Start-Sleep -Milliseconds 500
        }
        if (-not $window -and -not $gaveUp) { $problems.Add('no app window appeared') }   # one that gave up opens none, rightly
        if ($window) {
            $colours = 0
            $deadline = $watch.Elapsed.TotalSeconds + 90
            while ($watch.Elapsed.TotalSeconds -lt $deadline) {
                $colours = [DshLauncher.Tests.WindowProbe]::ColourCount($window.Handle)
                if ($colours -ge 20) { $shown = [Math]::Round($watch.Elapsed.TotalSeconds, 1); break }
                if (@(Get-LauncherProcess).Count -eq 0) { break }
                Start-Sleep -Seconds 2
            }
            if ($shown -eq '-') { $problems.Add("the page in the window was never drawn ($colours colours)") }
            if ($ScreenshotDirectory) {
                New-Item -ItemType Directory -Force -Path $ScreenshotDirectory | Out-Null
                Start-Sleep -Seconds 3                                           # let the first dialog of the web UI come up
                [DshLauncher.Tests.WindowProbe]::Capture($window.Handle, (Join-Path $ScreenshotDirectory (($label -replace '[^A-Za-z0-9._-]', '_') + '.png')))
            }
        }

        # 4. Closing the window stops everything. The window is closed once the launcher says it is
        #    watching: it has seen the window by then. One closed sooner can be gone before its first
        #    look while it waited for the window (every half second), which is not what this step is
        #    about.
        if ($window) {
            $watching = [Diagnostics.Stopwatch]::StartNew()
            while ($watching.Elapsed.TotalSeconds -lt 30 -and -not (Test-LogHasLine 'watching the app window')) { Start-Sleep -Milliseconds 100 }
            [void][DshLauncher.Tests.WindowProbe]::Close($window.Handle)
        }
        $closing = [Diagnostics.Stopwatch]::StartNew()
        while ($closing.Elapsed.TotalSeconds -lt 120) {
            if (@(Get-LauncherProcess).Count -eq 0 -and @(Get-ServerProcess).Count -eq 0 -and @(Get-AppWindows).Count -eq 0) {
                $stoppedIn = [Math]::Round($closing.Elapsed.TotalSeconds, 1)
                break
            }
            Start-Sleep -Milliseconds 500
        }
        if ($stoppedIn -eq '-') { $problems.Add('the launcher, the server or the window did not go away after the window was closed') }
        if (Test-PortOpen $port) { $problems.Add("port $port is still in use afterwards") }
    }
    finally {
        Stop-Everything
        foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $saved[$name], 'Process') }
    }

    # What the launcher did, for the record and for the case that something went wrong.
    $notes = @()
    if (Test-Path -LiteralPath $launcherLog) {
        $notes = @(Get-Content -LiteralPath $launcherLog | Where-Object { $_ -match ' dsh |node: |starting the server|does not accept|waiting until it serves' } |
            ForEach-Object { Hide-Token ($_ -replace '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} ', '') })
    }
    if ($problems.Count -gt 0 -and (Test-Path -LiteralPath $serverLog)) {
        $tail = @(Get-Content -LiteralPath $serverLog | Select-Object -Last 8 | ForEach-Object { Hide-Token $_ })
        if ($tail.Count -gt 0) { $notes += 'server said: ' + ($tail -join ' / ') }
    }
    $outcome = if ($problems.Count -eq 0) { 'PASS' } else { 'FAIL' }
    $results.Add([pscustomobject]@{
        Target = $label; Outcome = $outcome; 'Ready (s)' = $ready; 'Drawn (s)' = $shown; Login = $login; Page = $pageStatus; 'Stop (s)' = $stoppedIn
        Detail = ((@($problems) + $notes) -join ' | ')
    })
    Say ('{0,-24} {1}' -f $label, $outcome)
}

try {
    # What to run against: the named dsh, the named releases, or the one on this machine.
    $targets = New-Object System.Collections.Generic.List[object]
    if ($DshBin) {
        $targets.Add(@{ Label = 'given dsh'; PointTo = (Resolve-Path -LiteralPath $DshBin).Path })
    }
    foreach ($version in $Versions) {
        $package = Install-Dsh $version
        $manifest = Get-Content -LiteralPath $package -Raw | ConvertFrom-Json
        $label = if ($manifest.version -eq $version) { $version } else { "$version ($($manifest.version))" }
        $targets.Add(@{ Label = $label; PointTo = (Split-Path $package -Parent) })
    }
    if ($targets.Count -eq 0) {
        $package = Find-InstalledDsh
        if (-not $package) { throw 'DeepSeek Harness is not installed on this machine. Pass -Versions or -DshBin.' }
        $targets.Add(@{ Label = 'installed dsh'; PointTo = '' })
    }

    Say "launcher: $exe"
    foreach ($target in $targets) { Invoke-Target $target.Label $target.PointTo }
}
finally {
    if ($Keep) { Say "scratch kept in $scratchRoot" } else { Remove-Tree $scratchRoot }
}

Write-Host ''
$results | Format-Table -AutoSize -Wrap | Out-String -Width 240 | Write-Host
$failed = @($results | Where-Object { $_.Outcome -eq 'FAIL' }).Count
Say ('{0} passed, {1} failed' -f ($results.Count - $failed), $failed)
if ($failed -gt 0) { exit 1 }
exit 0
