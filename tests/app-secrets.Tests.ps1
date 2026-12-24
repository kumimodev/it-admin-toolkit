# Made-up apps only. Run with: Invoke-Pester ./tests
Describe 'app-secrets' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/app-secrets/scripts/app-secrets.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:DemoAnswers = $null'))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0, [DateTimeKind]::Utc)
        function New-App {
            # One app registration. Each number is a secret that ends that many days from now.
            param([string] $Id = 'a-1', [string] $Name = 'Thing', [int[]] $Secrets = @(), [int[]] $Certificates = @())
            [pscustomobject]@{
                id = $Id; displayName = $Name
                passwordCredentials = @($Secrets | ForEach-Object { [pscustomobject]@{ displayName = "s$_"; endDateTime = $script:Now.AddDays($_).ToString('o') } })
                keyCredentials = @($Certificates | ForEach-Object { [pscustomobject]@{ displayName = "c$_"; usage = 'Verify'; endDateTime = $script:Now.AddDays($_).ToString('o') } })
            }
        }
        function Get-Answer {
            param([object[]] $Apps = @(), [object[]] $Enterprise = @(), [hashtable] $Owners = @{})
            $answers = @{
                '/v1.0/applications'      = [pscustomobject]@{ value = $Apps }
                '/v1.0/servicePrincipals' = [pscustomobject]@{ value = $Enterprise }
            }
            foreach ($app in $Apps) {
                $names = if ($Owners.ContainsKey($app.id)) { $Owners[$app.id] } else { @() }
                $answers["/v1.0/applications/$($app.id)/owners"] = [pscustomobject]@{ value = @($names | ForEach-Object { [pscustomobject]@{ displayName = $_ } }) }
            }
            $script:DemoAnswers = $answers
            try { Get-Result -Now $script:Now } finally { $script:DemoAnswers = $null }
        }
    }

    Context 'when it runs out' {
        It 'puts <Days> days in the <Pile> pile' -ForEach @(
            @{ Days = 3; Pile = 'within 30 days' }, @{ Days = 30; Pile = 'within 30 days' }, @{ Days = 31; Pile = 'in the next 90 days' }
            @{ Days = 90; Pile = 'in the next 90 days' }, @{ Days = -1; Pile = 'only run-out' }
        ) {
            (Get-Answer (New-App -Secrets $Days)).Findings.Text | Should -BeLike "*$Pile*"
        }
        It 'leaves out an app with more than 90 days left' {
            $result = Get-Answer (New-App -Secrets 91)
            $result.Findings | Should -BeNullOrEmpty
            $result.Fine | Should -Contain '1 app has more than 90 days left.'
        }
        It 'goes by the last one, so a newer secret means it is fine' {
            $result = Get-Answer (New-App -Secrets 5, 400)
            $result.Findings | Should -BeNullOrEmpty
            $result.Fine -join ' ' | Should -Match 'newer one ready'
        }
        It 'counts certificates as well as secrets' {
            (Get-Answer (New-App -Certificates 10)).Findings.Text | Should -BeLike '*within 30 days*'
        }
        It 'treats an app with nothing as fine' {
            (Get-Answer (New-App)).Fine | Should -Contain '1 app has no secrets or certificates, so nothing to run out.'
        }
        It 'puts the soonest first' {
            $result = Get-Answer @((New-App -Id 'a-1' -Name 'Later' -Secrets 20), (New-App -Id 'a-2' -Name 'Sooner' -Secrets 2))
            $result.Findings[0].Items[0].Name | Should -Be 'Sooner'
        }
    }

    Context 'owners' {
        It 'names the owners in the page' {
            $result = Get-Answer (New-App -Secrets 5) -Owners @{ 'a-1' = @('Pat Doe') }
            $result.Findings[0].Items[0].Note | Should -Match 'Owners: Pat Doe'
        }
        It 'says so when nobody owns it' {
            (Get-Answer (New-App -Secrets 5)).Findings[0].Items[0].Note | Should -Match 'no owner'
        }
    }

    Context 'single sign-on certificates' {
        It 'finds one that runs out, using the Verify copy only' {
            $sp = [pscustomobject]@{ id = 's-1'; displayName = 'Portal'; preferredSingleSignOnMode = 'saml'; keyCredentials = @(
                    [pscustomobject]@{ usage = 'Sign'; endDateTime = $script:Now.AddDays(400).ToString('o') }
                    [pscustomobject]@{ usage = 'Verify'; endDateTime = $script:Now.AddDays(40).ToString('o') }) }
            (Get-Answer -Enterprise $sp).Findings.Text | Should -Be '1 single sign-on certificate runs out within 90 days'
        }
        It 'ignores apps that are not set up for SAML' {
            $sp = [pscustomobject]@{ id = 's-1'; displayName = 'Other'; preferredSingleSignOnMode = 'oidc'; keyCredentials = @([pscustomobject]@{ usage = 'Verify'; endDateTime = $script:Now.AddDays(5).ToString('o') }) }
            (Get-Answer -Enterprise $sp).Findings | Should -BeNullOrEmpty
        }
    }

    Context 'the page and the screen' {
        It 'keeps names off the screen, and in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this company'
            foreach ($name in 'Payroll', 'Scanner', 'Priya', 'Expenses', 'Survey') { $screen | Should -Not -Match $name }
            Get-Content -LiteralPath $out -Raw | Should -Match 'Payroll Export'
        }
        It 'fills in every word on the page' {
            & $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'words.html') | Out-Null
            Get-Content -LiteralPath (Join-Path $TestDrive 'words.html') -Raw | Should -Not -Match '\$script:|\$\(|\$[A-Za-z]'
        }
        It 'never says all clear' {
            $page = ConvertTo-Page -Result (Get-Answer (New-App -Secrets 400)) -Now $script:Now
            $page | Should -Match 'never looks at'
            $page | Should -Not -Match 'all clear'
        }
        It 'makes names safe and loads nothing from the internet' {
            $page = ConvertTo-Page -Result (Get-Answer (New-App -Name '<script>x</script>' -Secrets 5)) -Now $script:Now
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
            @{ Bad = 'Invoke-MgGraphRequest -Method POST -Uri /v1.0/applications/x/addPassword' }
            @{ Bad = 'Remove-MgApplicationPassword -ApplicationId x' }
            @{ Bad = 'Invoke-RestMethod https://example.com' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'asks for read permissions only' { $script:GraphScopes | ForEach-Object { $_ | Should -Match '\.Read\.All$' } }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
