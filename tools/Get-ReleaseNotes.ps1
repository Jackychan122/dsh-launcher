<#
.SYNOPSIS
    Prints the section of CHANGELOG.md that belongs to a release, for the notes of a GitHub release.
.PARAMETER Tag
    The tag of the release, for example v1.0.0.
.EXAMPLE
    .\tools\Get-ReleaseNotes.ps1 -Tag v1.0.0
#>
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^v\d+\.\d+\.\d+$')]
    [string]$Tag
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$changelog = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'CHANGELOG.md') -Raw
# the section of the version, up to the next section or to the link references at the end
$section = [regex]::Match($changelog, '(?ms)^## \[' + [regex]::Escape($Tag.Substring(1)) + '\][^\r\n]*\r?\n(.*?)(?=^## \[|^\[Unreleased\]:|\z)')
if (-not $section.Success) { throw "CHANGELOG.md has no section for $Tag." }
$section.Groups[1].Value.Trim()
