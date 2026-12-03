#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

Describe 'Hardware AppX removal' -Tag IntegrationTests -Skip:(-not $Hardware -or $Role -eq 'win116424h2hwbake') {
    BeforeAll {
        # Read the deployed policy without executing the removal script on a live worker.
        $path = 'C:\ronin\modules\win_disable_services\files\appxpackages\win_uninstall_appx_packages.ps1'
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $path -ErrorAction Stop).ProviderPath, [ref]$null, [ref]$errors)
        if ($errors.Count) { throw "Cannot parse AppX removal policy: $errors" }
        $policy = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $node.Left.Extent.Text -eq '$Script:AppxRemovalKeys'
        }, $true)
        $keys = @($policy.Right.Expression.SafeGetValue().Keys)
        if (-not $keys.Count) { throw 'Empty AppX removal policy' }
    }

    It 'has no targeted packages provisioned for new users' {
        $names = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Select-Object -ExpandProperty PackageName)
        $remaining = foreach ($key in $keys) { $names -like "*$key*" }
        ($remaining -join ', ') | Should-BeEmptyString
    }

    It 'has no targeted packages installed for any user' {
        $names = @(Get-AppxPackage -AllUsers -ErrorAction Stop | Select-Object -ExpandProperty PackageFullName)
        $remaining = foreach ($key in $keys) { $names -like "*$key*" }
        ($remaining -join ', ') | Should-BeEmptyString
    }
}
