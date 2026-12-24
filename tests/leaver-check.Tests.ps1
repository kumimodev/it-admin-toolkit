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
    It 'never says all clear' {
        $screen = (& $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'clear.html')) -join "`n"
        $screen | Should -Match "Couldn't be checked: \d"
        $screen | Should -Match 'Never looked at by this script: \d+ things'
        $screen | Should -Not -Match 'all clear'
    }
    It 'does not overwrite a page unless told to' {
        $out = Join-Path $TestDrive 'there.html'
        Set-Content -LiteralPath $out -Value 'mine'
        { & $script:ScriptPath -Demo -OutFile $out } | Should -Throw '*already there*'
        Get-Content -LiteralPath $out | Should -Be 'mine'
    }
    It 'replaces a page when told to' {
        $out = Join-Path $TestDrive 'replace.html'
        Set-Content -LiteralPath $out -Value 'mine'
        & $script:ScriptPath -Demo -OutFile $out -Force | Out-Null
        Get-Content -LiteralPath $out -Raw | Should -Match 'Sam Okafor'
    }
    It 'saves a page that loads nothing from the internet' {
        $out = Join-Path $TestDrive 'offline.html'
        & $script:ScriptPath -Demo -OutFile $out | Out-Null
        Get-Content -LiteralPath $out -Raw | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
    }
    It 'asks for read permissions only' {
        $block = [regex]::Match($script:Code, '(?s)\$script:GraphScopes = @\((.*?)\)').Groups[1].Value
        $scopes = @([regex]::Matches($block, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
        $scopes.Count | Should -BeGreaterThan 0
        $scopes | ForEach-Object { $_ | Should -Match '\.Read\.All$' }
    }
    It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
    It 'would catch <Bad>' -ForEach @(
        @{ Bad = 'Invoke-MgGraphRequest -Method PATCH -Uri /v1.0/users/x' }
        @{ Bad = 'Invoke-MgGraphRequest -Method DELETE -Uri /v1.0/users/x' }
        @{ Bad = 'Update-MgUser -UserId x -AccountEnabled:$false' }
        @{ Bad = 'Remove-MgGroupOwnerByRef -GroupId x -DirectoryObjectId y' }
        @{ Bad = 'Invoke-RestMethod https://example.com' }
    ) {
        Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty
    }
    It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
}
