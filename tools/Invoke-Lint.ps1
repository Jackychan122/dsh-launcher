<#
.SYNOPSIS
    Runs PSScriptAnalyzer over every PowerShell script in the repository.
.DESCRIPTION
    Uses the rules in PSScriptAnalyzerSettings.psd1 next to the repository root, so the same check
    runs locally and in CI. Exits with code 1 when there is any Error or Warning finding.
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\Invoke-Lint.ps1
#>
param(
    [string]$RepositoryRoot = (Split-Path -Parent $PSScriptRoot)
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Get-Module -ListAvailable PSScriptAnalyzer)) {
    throw 'PSScriptAnalyzer is not installed. Run: Install-Module PSScriptAnalyzer -Scope CurrentUser'
}
Import-Module PSScriptAnalyzer

$settings = Join-Path $RepositoryRoot 'PSScriptAnalyzerSettings.psd1'
# (-Include is not applied when -LiteralPath names a directory without a wildcard, in Windows PowerShell 5.1.)
$scripts = @(Get-ChildItem -LiteralPath $RepositoryRoot -Recurse -File |
    Where-Object { $_.Extension -in '.ps1', '.psm1' -and $_.FullName -notmatch '\\(out|\.git)\\' })

$findings = @($scripts | ForEach-Object { Invoke-ScriptAnalyzer -Path $_.FullName -Settings $settings })
"linted $($scripts.Count) scripts with PSScriptAnalyzer $((Get-Module PSScriptAnalyzer).Version): $($findings.Count) findings"
$findings | Sort-Object ScriptName, Line | Format-Table ScriptName, Line, Severity, RuleName, Message -AutoSize -Wrap | Out-String -Width 200 | Write-Host
exit ([int]($findings.Count -gt 0))
