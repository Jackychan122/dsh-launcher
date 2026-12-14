<#
.SYNOPSIS
    Installs DSH Launcher for the current Windows user.
.DESCRIPTION
    Builds DSHLauncher.exe from the sources next to this script with the C# compiler that ships with
    Windows, puts it in the install directory and adds it to the Start Menu, where Windows search finds
    it. Nothing is downloaded and no administrator rights are needed.

    Run on its own (downloaded, or pasted into a PowerShell window) it first fetches the sources of a
    release from GitHub, then continues as if it sat in the extracted release.
.PARAMETER InstallDirectory
    Where the launcher is installed. Default: %LOCALAPPDATA%\Programs\DSH Launcher
.PARAMETER AppName
    The name in the Start Menu, and what Windows search matches on. Default: 'DSH Launcher'
.PARAMETER IconPath
    An .ico to use instead of the project's own icon, for example one you downloaded yourself.
.PARAMETER Version
    The release (tag) to install when this script runs on its own. Default: the latest release.
.PARAMETER NoShortcut
    Install without adding anything to the Start Menu.
.PARAMETER Force
    Replace an installation that is currently running.
.EXAMPLE
    .\install.ps1
.EXAMPLE
    .\install.ps1 -AppName 'My Harness' -NoShortcut
#>
param(
    [string]$InstallDirectory = (Join-Path $env:LOCALAPPDATA 'Programs\DSH Launcher'),
    [string]$AppName = 'DSH Launcher',
    [string]$IconPath = '',
    [string]$Version = 'latest',
    [switch]$NoShortcut,
    [switch]$Force
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Project = 'Jackychan122/dsh-launcher'
$ExeName = 'DSHLauncher.exe'

function Write-Step([string]$text) { Write-Host "==> $text" -ForegroundColor Cyan }
function Write-Note([string]$text) { Write-Host "    $text" -ForegroundColor DarkGray }

function Get-RunningLauncher([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return }
    Get-CimInstance Win32_Process -Filter "Name='$ExeName'" | Where-Object { $_.ExecutablePath -eq $path }
}

function Stop-Launcher {
    [CmdletBinding(SupportsShouldProcess)]
    param($Instances, [string]$Path)

    # End the launcher before it can start anything else, then ask it, as a fresh instance that takes
    # the same lock, to stop the server it recorded.
    foreach ($instance in $Instances) {
        if ($PSCmdlet.ShouldProcess("DSH Launcher (process $($instance.ProcessId))", 'End the process')) {
            Stop-Process -Id $instance.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
    if (Test-Path -LiteralPath $Path) {
        Start-Process -FilePath $Path -ArgumentList '--quit', '--no-dialogs' -Wait | Out-Null
    }

    # Its window is now a page with nothing behind it. The next start would close it; doing that here
    # spares the user the sight of it. The window is known by the browser profile in the data directory
    # next to the exe, which only the launcher's own browser has on its command line.
    $data = Join-Path (Split-Path -Parent $Path) 'data'
    foreach ($window in @(Get-CimInstance Win32_Process -Filter "Name='chrome.exe' OR Name='msedge.exe'" |
            Where-Object { $_.CommandLine -and $_.CommandLine.IndexOf($data, [StringComparison]::OrdinalIgnoreCase) -ge 0 })) {
        Stop-Process -Id $window.ProcessId -Force -ErrorAction SilentlyContinue
    }
}

if ($AppName -match '[\\/:*?"<>|]' -or $AppName.Trim().Length -eq 0) {
    throw '-AppName cannot be empty or contain any of these characters: \ / : * ? " < > |'
}

# ---------------------------------------------------------------- on its own: fetch the sources first
if (-not $PSScriptRoot -or -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'build.ps1'))) {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 }
    catch { Write-Verbose "Could not enable TLS 1.2 explicitly: $_" }
    if ($Version -eq 'latest') {
        try {
            $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Project/releases/latest" -Headers @{ 'User-Agent' = 'DSH-Launcher-installer' }
            $Version = $release.tag_name
        } catch {
            Write-Note 'could not ask GitHub for the latest release; using the main branch'
            $Version = 'main'
        }
    }
    $reference = if ($Version -eq 'main') { 'heads/main' } else { "tags/$Version" }
    $scratch = Join-Path ([IO.Path]::GetTempPath()) ('dsh-launcher-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $scratch | Out-Null
    try {
        Write-Step "Fetching the sources of $Version"
        $archive = Join-Path $scratch 'source.zip'
        Invoke-WebRequest -Uri "https://github.com/$Project/archive/refs/$reference.zip" -OutFile $archive -UseBasicParsing
        Expand-Archive -LiteralPath $archive -DestinationPath $scratch
        $local = Get-ChildItem -Path $scratch -Filter 'install.ps1' -Recurse -Depth 2 |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.DirectoryName 'build.ps1') } | Select-Object -First 1
        if (-not $local) { throw "The archive of $Version does not contain install.ps1 next to build.ps1." }
        & $local.FullName @PSBoundParameters
    } finally {
        Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
    }
    return
}

# ---------------------------------------------------------------- in a source tree: build and install
$repository = $PSScriptRoot
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $compiler)) {
    throw "The C# compiler that ships with Windows was not found ($compiler). DSH Launcher needs Windows 10 or 11."
}
if ($IconPath -and -not (Test-Path -LiteralPath $IconPath)) { throw "Icon not found: $IconPath" }

$InstallDirectory = [IO.Path]::GetFullPath($InstallDirectory)
$exe = Join-Path $InstallDirectory $ExeName
$manifestPath = Join-Path $InstallDirectory 'install.json'
$shortcut = ''
if (-not $NoShortcut) { $shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) ($AppName + '.lnk') }

# Never write into a folder that is not ours.
if ((Test-Path -LiteralPath $InstallDirectory) -and -not (Test-Path -LiteralPath $manifestPath) -and
    @(Get-ChildItem -LiteralPath $InstallDirectory -Force).Count -gt 0) {
    throw "$InstallDirectory already exists and was not created by this installer. Choose another -InstallDirectory."
}

$running = @(Get-RunningLauncher $exe)
if ($running.Count -gt 0) {
    if (-not $Force) {
        throw "DSH Launcher is running from $InstallDirectory. Close its window (and give it a few seconds to stop), or rerun with -Force."
    }
    Write-Step 'Stopping the running DSH Launcher'
    Stop-Launcher -Instances $running -Path $exe -Confirm:$false
}

Write-Step 'Building DSHLauncher.exe'
$staging = Join-Path ([IO.Path]::GetTempPath()) ('dsh-launcher-build-' + [Guid]::NewGuid().ToString('N'))
try {
    $build = @{ OutputDirectory = $staging }
    if ($IconPath) { $build.IconPath = (Resolve-Path -LiteralPath $IconPath).Path }
    & (Join-Path $repository 'build.ps1') @build | ForEach-Object { Write-Note $_ }

    New-Item -ItemType Directory -Force -Path $InstallDirectory | Out-Null
    Copy-Item -LiteralPath (Join-Path $staging $ExeName) -Destination $exe -Force
} finally {
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
}

# A shortcut left by an earlier install under another name.
$previous = $null
if (Test-Path -LiteralPath $manifestPath) { $previous = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json }
if ($previous -and $previous.shortcut -and $previous.shortcut -ne $shortcut -and (Test-Path -LiteralPath $previous.shortcut)) {
    Remove-Item -LiteralPath $previous.shortcut -Force
    Write-Note "removed the old shortcut $($previous.shortcut)"
}

foreach ($file in @('uninstall.ps1', 'README.md', 'LICENSE')) {
    $source = Join-Path $repository $file
    if (Test-Path -LiteralPath $source) { Copy-Item -LiteralPath $source -Destination (Join-Path $InstallDirectory $file) -Force }
}
$version = (Get-Item -LiteralPath $exe).VersionInfo.FileVersion
[ordered]@{
    product = 'DSH Launcher'
    version = $version
    installedAt = (Get-Date).ToString('o')
    exe = $exe
    shortcut = $shortcut
    appName = $AppName
} | ConvertTo-Json | Set-Content -LiteralPath $manifestPath -Encoding UTF8

if ($shortcut) {
    Write-Step "Adding '$AppName' to the Start Menu"
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut($shortcut)
    $link.TargetPath = $exe
    $link.WorkingDirectory = $InstallDirectory
    $link.IconLocation = "$exe, 0"
    $link.Description = 'DSH Launcher'
    $link.WindowStyle = 1
    $link.Save()
    # Tell Explorer now, so that Windows search lists it without waiting for its indexer.
    if (-not ('DSHLauncher.Shell' -as [type])) {
        Add-Type -Namespace DSHLauncher -Name Shell -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern void SHChangeNotify(int eventId, int flags, string item1, string item2);'
    }
    [DSHLauncher.Shell]::SHChangeNotify(0x2, 0x5, $shortcut, $null)      # SHCNE_CREATE, SHCNF_PATHW
}

Write-Step "Installed DSH Launcher $version"
Write-Host ''
if ($shortcut) { Write-Host "Press the Windows key, type '$AppName' and press Enter to start it." }
else { Write-Host "Start it with: $exe" }
Write-Host "Uninstall with:  powershell -ExecutionPolicy Bypass -File `"$InstallDirectory\uninstall.ps1`""
