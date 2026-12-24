# Checks the single-file script people download. Made-up data only.
Describe 'leaver-check' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/leaver-check/scripts/leaver-check.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')
        $script:Rules = @{
            AlsoAllowed = 'Get-MgContext', 'Connect-MgGraph', 'Disconnect-MgGraph'
            Exactly     = 'Invoke-MgGraphRequest -Method GET -Uri $next -OutputType PSObject -ErrorAction Stop'
        }
    }
    It 'runs its demo and keeps names off the screen' {
        $out = Join-Path $TestDrive 'demo.html'
        $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
        $screen | Should -Match '^Demo: Sam and everything here are made up'
        $screen | Should -Match 'To do before you disable the account: \d'
        $screen | Should -Not -Match 'Okafor|Warehouse'
        Get-Content -LiteralPath $out -Raw | Should -Match 'Sam Okafor'
    }
    It 'lists the kinds in the same order in every PowerShell' {
        $screen = & $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'order.html')
        $kinds = @($screen | Where-Object { $_ -match '^  (.+): \d+$' } | ForEach-Object { ($_ -replace ': \d+$').Trim() })
        $kinds -join ', ' | Should -Be 'Admin role, App, Group, Team, People, Company device, Personal device'
    }
    It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
    It 'would catch a write to Microsoft 365' {
        Find-WriteRisk -Code ($script:Code + "`nInvoke-MgGraphRequest -Method PATCH -Uri /v1.0/users/x") @script:Rules | Should -Not -BeNullOrEmpty
    }
}
