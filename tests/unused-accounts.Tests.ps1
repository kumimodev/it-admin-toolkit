# Made-up accounts only. Run with: Invoke-Pester ./tests
Describe 'unused-accounts' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/unused-accounts/scripts/unused-accounts.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:DemoAnswers = $null'))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0, [DateTimeKind]::Utc)
        function New-Person {
            # One account. SeenDaysAgo -1 means no sign-in recorded.
            param([string] $Name = 'Pat', [int] $SeenDaysAgo = 1, [int] $MadeDaysAgo = 500, [bool] $Enabled = $true, [string] $Type = 'Member', [string[]] $Licences = @())
            $seen = if ($SeenDaysAgo -ge 0) { $script:Now.AddDays(-$SeenDaysAgo).ToString('o') } else { $null }
            [pscustomobject]@{
                id = "u-$Name"; displayName = $Name; userPrincipalName = "$Name@contoso.com"; accountEnabled = $Enabled; userType = $Type
                createdDateTime = $script:Now.AddDays(-$MadeDaysAgo).ToString('o')
                assignedLicenses = @($Licences | ForEach-Object { [pscustomobject]@{ skuId = $_ } })
                signInActivity = [pscustomobject]@{ lastSuccessfulSignInDateTime = $seen }
            }
        }
        function Get-Answer {
            param([object[]] $People)
            $script:DemoAnswers = @{
                '/v1.0/users'          = [pscustomobject]@{ value = $People }
                '/v1.0/subscribedSkus' = [pscustomobject]@{ value = @([pscustomobject]@{ skuId = 'e3'; skuPartNumber = 'SPE_E3' }) }
            }
            try { Get-Result -Now $script:Now } finally { $script:DemoAnswers = $null }
        }
    }

    Context 'who counts as unused' {
        It 'leaves out someone seen <Days> days ago: <Out>' -ForEach @(@{ Days = 89; Out = $true }, @{ Days = 91; Out = $false }) {
            $result = Get-Answer (New-Person -SeenDaysAgo $Days)
            if ($Out) { $result.Findings | Should -BeNullOrEmpty } else { $result.Findings.Text | Should -BeLike '*nobody has used*' }
        }
        It 'counts someone who never signed in' {
            (Get-Answer (New-Person -SeenDaysAgo -1)).Findings[0].Items[0].Note | Should -Match 'No successful sign-in'
        }
        It 'leaves out new starters' {
            $result = Get-Answer (New-Person -SeenDaysAgo -1 -MadeDaysAgo 10)
            $result.Findings | Should -BeNullOrEmpty
            $result.Fine -join ' ' | Should -Match 'new starters'
        }
        It 'puts accounts with licences first, and counts the licences' {
            $result = Get-Answer @((New-Person -Name 'Free' -SeenDaysAgo 200), (New-Person -Name 'Paid' -SeenDaysAgo 200 -Licences 'e3', 'other'))
            $result.Findings[0].Text | Should -Be '1 account nobody has used in 90 days still holds 2 licences'
            $result.Findings[0].Items[0].Note | Should -Match 'SPE_E3, a licence'
            $result.Findings[1].Text | Should -Be '1 account nobody has used in 90 days is still switched on'
        }
        It 'keeps guests on their own line' {
            (Get-Answer (New-Person -Type 'Guest' -SeenDaysAgo 200)).Findings.Text | Should -Be "1 guest hasn't signed in for 90 days"
        }
        It 'finds switched-off accounts that still hold licences' {
            (Get-Answer (New-Person -Enabled $false -Licences 'e3')).Findings.Text | Should -Be '1 switched-off account still holds licences'
        }
        It 'leaves switched-off accounts with no licence alone' {
            (Get-Answer (New-Person -Enabled $false -SeenDaysAgo 900)).Findings | Should -BeNullOrEmpty
        }
    }

    Context 'without sign-in dates' {
        It 'still finds licences on switched-off accounts, and says what it missed' {
            $script:DemoAnswers = @{
                '/v1.0/users'          = [pscustomobject]@{ value = @((New-Person -Enabled $false -Licences 'e3'), (New-Person -Name 'Quiet' -SeenDaysAgo 400)) }
                '/v1.0/subscribedSkus' = [pscustomobject]@{ value = @() }
            }
            # Only the first read asks for signInActivity. Make that one fail, as it does without the licence.
            function Get-DemoAnswer { param([string] $Path) if ($Path -match 'signInActivity') { throw '403 Forbidden' }; $script:DemoAnswers[($Path -split '\?')[0]] }
            try { $result = Get-Result -Now $script:Now } finally { $script:DemoAnswers = $null; Remove-Item Function:\Get-DemoAnswer }
            $result.Findings.Text | Should -Be '1 switched-off account still holds licences'
            $result.Unseen.Name | Should -Contain 'Last sign-in dates'
            $result.Dates | Should -BeFalse
        }
    }

    Context 'the page and the screen' {
        It 'keeps names off the screen, and in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this company'
            foreach ($name in 'Okoro', 'Training', 'Jensen', 'Haddad', 'contoso') { $screen | Should -Not -Match $name }
            Get-Content -LiteralPath $out -Raw | Should -Match 'Ben Okoro'
        }
        It 'fills in every word on the page' {
            & $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'words.html') | Out-Null
            Get-Content -LiteralPath (Join-Path $TestDrive 'words.html') -Raw | Should -Not -Match '\$script:|\$\(|\$[A-Za-z]'
        }
        It 'never says all clear' {
            $page = ConvertTo-Page -Result (Get-Answer (New-Person)) -Now $script:Now
            $page | Should -Match 'never looks at'
            $page | Should -Not -Match 'all clear'
        }
        It 'makes names safe and loads nothing from the internet' {
            $page = ConvertTo-Page -Result (Get-Answer (New-Person -Name '<script>x</script>' -SeenDaysAgo 300)) -Now $script:Now
            $page | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
        }
        It 'does not overwrite a page unless told to' {
            $out = Join-Path $TestDrive 'there.html'; Set-Content -LiteralPath $out -Value 'mine'
            { & $script:ScriptPath -Demo -OutFile $out } | Should -Throw '*already there*'
        }
    }

    Context 'read-only' {
        BeforeAll {
            $script:Rules = @{
                AlsoAllowed = 'Get-MgContext', 'Connect-MgGraph', 'Disconnect-MgGraph'
                Exactly     = 'Invoke-MgGraphRequest -Method GET -Uri $next -OutputType PSObject -ErrorAction Stop'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Invoke-MgGraphRequest -Method PATCH -Uri /v1.0/users/x' }
            @{ Bad = 'Set-MgUserLicense -UserId x -RemoveLicenses @()' }
            @{ Bad = 'Update-MgUser -UserId x -AccountEnabled:$false' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'asks for read permissions only' { $script:GraphScopes | ForEach-Object { $_ | Should -Match '\.Read\.All$' } }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
