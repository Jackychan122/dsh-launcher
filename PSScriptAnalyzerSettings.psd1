# PSScriptAnalyzer rules for this repository, used both locally and in CI.
@{
    IncludeDefaultRules = $true
    Severity            = @('Error', 'Warning')
    ExcludeRules        = @(
        # Console scripts (installer, build, test runners) print progress directly to the terminal.
        'PSAvoidUsingWriteHost'
        # Private helper functions inside standalone scripts are not exported cmdlets.
        'PSUseShouldProcessForStateChangingFunctions'
    )
}
