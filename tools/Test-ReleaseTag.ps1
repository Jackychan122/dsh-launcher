<#
.SYNOPSIS
    Checks that a release tag names the version the sources carry.
.DESCRIPTION
    The tag v1.0.0 asks for a file version 1.0.0.0 in src\AssemblyInfo.cs, and for a dated section
    1.0.0 in CHANGELOG.md. The release workflow runs this before it builds anything.
.PARAMETER Tag
    The tag, for example v1.0.0.
.EXAMPLE
    .\tools\Test-ReleaseTag.ps1 -Tag v1.0.0
#>
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^v\d+\.\d+\.\d+$')]
    [string]$Tag
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repository = Split-Path -Parent $PSScriptRoot
$version = $Tag.Substring(1)

$assembly = Get-Content -LiteralPath (Join-Path $repository 'src\AssemblyInfo.cs') -Raw
foreach ($attribute in 'AssemblyVersion', 'AssemblyFileVersion') {
    $expected = $attribute + '("' + $version + '.0")'
    if (-not $assembly.Contains($expected)) { throw "src\AssemblyInfo.cs does not say $expected, which is what the tag $Tag is for." }
}

$changelog = Get-Content -LiteralPath (Join-Path $repository 'CHANGELOG.md') -Raw
if (-not [regex]::IsMatch($changelog, '(?m)^## \[' + [regex]::Escape($version) + '\] - \d{4}-\d{2}-\d{2}')) {
    throw "CHANGELOG.md has no dated section for $version, which is what the tag $Tag is for."
}
Write-Host "the tag $Tag matches src\AssemblyInfo.cs and CHANGELOG.md"
