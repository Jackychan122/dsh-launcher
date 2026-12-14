<#
.SYNOPSIS
    Unit tests of the launcher's pure logic.
.DESCRIPTION
    Runs tests\UnitTests.cs: the Node.js range check, the reading of the address that `dsh web`
    prints, and where a connection tells that the server serves. They need neither a build of the
    launcher nor a browser, and take a second.
.PARAMETER Compiler
    The C# compiler to build them with. Default: the one that ships with Windows.
.EXAMPLE
    .\tests\Invoke-UnitTests.ps1
#>
param(
    [string]$Compiler = (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe')
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repository = Split-Path $PSScriptRoot -Parent
if (-not (Test-Path -LiteralPath $Compiler)) { throw "The C# compiler that ships with Windows was not found: $Compiler" }

$scratch = Join-Path ([IO.Path]::GetTempPath()) ('dsh-launcher-unit-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $scratch | Out-Null
try {
    $exe = Join-Path $scratch 'UnitTests.exe'
    $sources = @('src\SemVer.cs', 'src\ServerOutput.cs', 'tests\UnitTests.cs') | ForEach-Object { Join-Path $repository $_ }
    & $Compiler /nologo /target:exe /optimize+ /warn:4 /warnaserror+ /codepage:65001 "/out:$exe" /main:DshLauncher.Tests.UnitTests $sources
    if ($LASTEXITCODE -ne 0) { throw "The unit tests did not compile (exit code $LASTEXITCODE)." }
    & $exe
    exit $LASTEXITCODE
}
finally {
    if (Test-Path -LiteralPath $scratch) { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue }
}
