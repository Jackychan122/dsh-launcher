<#
.SYNOPSIS
    Builds DSHLauncher.exe from src\.
.DESCRIPTION
    Uses the C# compiler that ships with Windows (.NET Framework 4.x). No SDK, NuGet package or
    download is involved, which is why the installer can build on any Windows 10/11 machine.
.PARAMETER OutputDirectory
    Where DSHLauncher.exe goes. Default: out\ next to this script.
.PARAMETER IconPath
    The .ico file the executable is built with. Default: the project's own icon in src\Assets.
.EXAMPLE
    .\build.ps1
.EXAMPLE
    .\build.ps1 -OutputDirectory x -IconPath y.ico
#>
param(
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'out'),
    [string]$IconPath = (Join-Path $PSScriptRoot 'src\Assets\icon.ico')
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $compiler)) { throw "The C# compiler that ships with Windows was not found: $compiler" }
if (-not (Test-Path -LiteralPath $IconPath)) { throw "Icon not found: $IconPath" }
$IconPath = (Resolve-Path -LiteralPath $IconPath).Path
$sources = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'src') -Filter '*.cs' | Sort-Object Name | ForEach-Object { $_.FullName })
if ($sources.Count -eq 0) { throw "No C# sources found next to this script (src\)." }

# The splash shows the same artwork as the icon: the project's 512 px picture, or with a custom icon
# the largest frame of it that System.Drawing can decode.
$logo = Join-Path $PSScriptRoot 'src\Assets\icon.png'
$tempLogo = $null
if ($IconPath -ne [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'src\Assets\icon.ico'))) {
    try {
        # PowerShell 7 has the drawing types in System.Drawing.Common, Windows PowerShell in System.Drawing.
        $drawing = if ($PSVersionTable.PSEdition -eq 'Core') { 'System.Drawing.Common' } else { 'System.Drawing' }
        Add-Type -AssemblyName $drawing
        $frame = New-Object System.Drawing.Icon($IconPath, 64, 64)
        $bitmap = $frame.ToBitmap()
        $tempLogo = Join-Path ([IO.Path]::GetTempPath()) ('dsh-launcher-logo-' + [Guid]::NewGuid().ToString('N') + '.png')
        $bitmap.Save($tempLogo, [System.Drawing.Imaging.ImageFormat]::Png)
        $bitmap.Dispose(); $frame.Dispose()
        $logo = $tempLogo
        Write-Host "icon: $IconPath (custom)"
    } catch {
        Write-Warning "could not read a large frame from $IconPath; the splash will show the default artwork"
    }
}

New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path
$exe = Join-Path $OutputDirectory 'DSHLauncher.exe'
if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe -Force }

try {
    & $compiler /nologo /target:winexe /optimize+ /warn:4 /warnaserror+ /codepage:65001 `
        "/out:$exe" `
        "/win32icon:$IconPath" `
        "/win32manifest:$PSScriptRoot\src\app.manifest" `
        "/resource:$logo,SplashLogo.png" `
        "/resource:$IconPath,AppIcon.ico" `
        /r:System.dll /r:System.Core.dll /r:System.Drawing.dll /r:System.Windows.Forms.dll /r:System.Management.dll /r:System.Web.Extensions.dll `
        $sources
    if ($LASTEXITCODE -ne 0) { throw "The build failed (exit code $LASTEXITCODE)." }
} finally {
    if ($tempLogo -and (Test-Path -LiteralPath $tempLogo)) { Remove-Item -LiteralPath $tempLogo -Force -ErrorAction SilentlyContinue }
}

$file = Get-Item -LiteralPath $exe
Write-Host "built $($file.FullName)"
Write-Host ("  {0:N0} bytes, file version {1}" -f $file.Length, $file.VersionInfo.FileVersion)
