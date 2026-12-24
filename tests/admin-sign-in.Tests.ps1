# Made-up admins only. Run with: Invoke-Pester ./tests
Describe 'admin-sign-in' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/admin-sign-in/scripts/admin-sign-in.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:DemoAnswers = $null'))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Ga = '62e90394-69f5-4237-9190-012177145e10'
        function New-Tenant {
            # Admins as name = methods. All hold the one role given.
            param([hashtable] $Admins, [string] $Role = 'User Administrator', [string] $Template = 'other', [hashtable] $Extra = @{})
            $members = @(foreach ($name in $Admins.Keys | Sort-Object) {
                    $one = @{ '@odata.type' = '#microsoft.graph.user'; id = "u-$name"; displayName = $name; userPrincipalName = "$name@contoso.com"; accountEnabled = $true; onPremisesSyncEnabled = $null }
                    if ($Extra.ContainsKey($name)) { foreach ($key in $Extra[$name].Keys) { $one[$key] = $Extra[$name][$key] } }
                    [pscustomobject] $one
                })
            $answers = @{
                '/v1.0/directoryRoles'           = [pscustomobject]@{ value = @([pscustomobject]@{ id = 'r-1'; displayName = $Role; roleTemplateId = $Template }) }
                '/v1.0/directoryRoles/r-1/members' = [pscustomobject]@{ value = $members }
            }
            foreach ($name in $Admins.Keys) {
                $list = @($Admins[$name])
                $answers["/v1.0/reports/authenticationMethods/userRegistrationDetails/u-$name"] = [pscustomobject]@{ isMfaRegistered = [bool] ($list | Where-Object { $_ }); methodsRegistered = $list }
            }
            $answers
        }
        function Get-Answer { param([hashtable] $Tenant) $script:DemoAnswers = $Tenant; try { Get-Result } finally { $script:DemoAnswers = $null } }
    }

    Context 'how each admin signs in' {
        It 'sorts <Methods> as <Kind>' -ForEach @(
            @{ Methods = @(); Kind = 'None' }, @{ Methods = @('mobilePhone'); Kind = 'Weak' }, @{ Methods = @('email', 'officePhone'); Kind = 'Weak' }
            @{ Methods = @('microsoftAuthenticatorPush'); Kind = 'App' }, @{ Methods = @('softwareOneTimePasscode'); Kind = 'App' }
            @{ Methods = @('passKeyDeviceBound'); Kind = 'Strong' }, @{ Methods = @('windowsHelloForBusiness', 'mobilePhone'); Kind = 'Strong' }
            @{ Methods = @('fido2SecurityKey'); Kind = 'Strong' }
        ) {
            Get-SignInKind -Methods $Methods -Registered ([bool] $Methods.Count) | Should -Be $Kind
        }
        It 'puts an admin with nothing first' {
            $result = Get-Answer (New-Tenant @{ Ann = @(); Bob = @('mobilePhone') })
            $result.Findings[0].Text | Should -Be '1 admin has no second sign-in step set up'
            $result.Findings[1].Text | Should -Be '1 admin can only use a text, call or email as the second step'
            $result.Findings[2].Text | Should -Be '2 admins have no phishing-resistant way to sign in'
        }
        It 'is happy with a passkey' {
            $result = Get-Answer (New-Tenant @{ Ann = @('passKeyDeviceBound') })
            $result.Findings | Should -BeNullOrEmpty
            $result.Fine -join ' ' | Should -Match '1 admin has a phishing-resistant way'
        }
        It 'says so, and does not guess, when an admin is missing from the report' {
            $tenant = New-Tenant @{ Ann = @('passKeyDeviceBound') }
            $tenant.Remove('/v1.0/reports/authenticationMethods/userRegistrationDetails/u-Ann')
            $result = Get-Answer $tenant
            $result.Findings | Should -BeNullOrEmpty
            $result.Unseen.Name | Should -Contain 'How Ann signs in'
        }
        It 'still lists the admins when the report is not allowed' {
            $tenant = New-Tenant @{ Ann = @() } -Template $script:Ga -Role 'Global Administrator'
            function Get-DemoAnswer { param([string] $Path) if ($Path -match 'reports') { throw '403 Forbidden' }; $script:DemoAnswers[($Path -split '\?')[0]] }
            try { $result = Get-Answer $tenant } finally { Remove-Item Function:\Get-DemoAnswer }
            $result.Methods | Should -BeFalse
            $result.Unseen.Name | Should -Contain 'How the admins sign in'
            $result.Findings.Text | Should -Contain 'Only 1 person is a Global Administrator'
        }
    }

    Context 'roles' {
        It 'counts <Count> Global Administrators as <Says>' -ForEach @(
            @{ Count = 1; Says = 'Only 1 person is a Global Administrator' }, @{ Count = 5; Says = '5 people are Global Administrators' }
        ) {
            $admins = @{}; foreach ($n in 1..$Count) { $admins["G$n"] = @('passKeyDeviceBound') }
            (Get-Answer (New-Tenant $admins -Template $script:Ga -Role 'Global Administrator')).Findings.Text | Should -Contain $Says
        }
        It 'is happy with between two and four' {
            $result = Get-Answer (New-Tenant @{ A = @('passKeyDeviceBound'); B = @('passKeyDeviceBound') } -Template $script:Ga -Role 'Global Administrator')
            $result.Findings | Should -BeNullOrEmpty
            $result.Fine -join ' ' | Should -Match 'fewer than five'
        }
        It 'finds admins synced from Active Directory' {
            (Get-Answer (New-Tenant @{ Ann = @('passKeyDeviceBound') } -Extra @{ Ann = @{ onPremisesSyncEnabled = $true } })).Findings.Text | Should -BeLike '*on-site Active Directory'
        }
        It 'finds switched-off accounts that still hold a role, and does not ask the report about them' {
            $tenant = New-Tenant @{ Ann = @() } -Extra @{ Ann = @{ accountEnabled = $false } }
            $tenant.Remove('/v1.0/reports/authenticationMethods/userRegistrationDetails/u-Ann')
            $result = Get-Answer $tenant
            $result.Findings.Text | Should -Be '1 switched-off account still holds admin roles'
            $result.Unseen | Should -BeNullOrEmpty
        }
        It 'opens groups that hold a role, and leaves apps out' {
            $tenant = New-Tenant @{}
            $tenant['/v1.0/directoryRoles/r-1/members'] = [pscustomobject]@{ value = @(
                    [pscustomobject]@{ '@odata.type' = '#microsoft.graph.group'; id = 'g-1'; displayName = 'Helpdesk' }
                    [pscustomobject]@{ '@odata.type' = '#microsoft.graph.servicePrincipal'; id = 's-1'; displayName = 'Some App' }) }
            $tenant['/v1.0/groups/g-1/members'] = [pscustomobject]@{ value = @([pscustomobject]@{ '@odata.type' = '#microsoft.graph.user'; id = 'u-Zed'; displayName = 'Zed'; accountEnabled = $true }) }
            $tenant['/v1.0/reports/authenticationMethods/userRegistrationDetails/u-Zed'] = [pscustomobject]@{ isMfaRegistered = $false; methodsRegistered = @() }
            $result = Get-Answer $tenant
            $result.Admins | Should -Be 1
            $result.Findings[0].Items[0].Note | Should -Match 'through the group Helpdesk'
            $result.Looked -join ' ' | Should -Match '1 app also holds admin roles'
        }
    }

    Context 'the page and the screen' {
        It 'keeps names off the screen, and in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this company'
            foreach ($name in 'Hana', 'Marco', 'Sipho', 'Helpdesk', 'contoso') { $screen | Should -Not -Match $name }
            Get-Content -LiteralPath $out -Raw | Should -Match 'Marco Rossi'
        }
        It 'fills in every word on the page' {
            & $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'words.html') | Out-Null
            Get-Content -LiteralPath (Join-Path $TestDrive 'words.html') -Raw | Should -Not -Match '\$script:|\$\(|\$[A-Za-z]'
        }
        It 'never says all clear' {
            $page = ConvertTo-Page -Result (Get-Answer (New-Tenant @{ Ann = @('passKeyDeviceBound') })) -Now (Get-Date)
            $page | Should -Match 'never looks at'
            $page | Should -Not -Match 'all clear'
        }
        It 'makes names safe and loads nothing from the internet' {
            $page = ConvertTo-Page -Result (Get-Answer (New-Tenant @{ '<script>x</script>' = @() })) -Now (Get-Date)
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
                AlsoAllowed = 'Get-MgContext', 'Connect-MgGraph', 'Disconnect-MgGraph', 'Add-Member'
                Exactly     = 'Invoke-MgGraphRequest -Method GET -Uri $next -OutputType PSObject -ErrorAction Stop'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Invoke-MgGraphRequest -Method DELETE -Uri /v1.0/directoryRoles/x/members/y/$ref' }
            @{ Bad = 'New-MgIdentityConditionalAccessPolicy -BodyParameter @{}' }
            @{ Bad = 'Remove-MgUserAuthenticationPhoneMethod -UserId x -PhoneAuthenticationMethodId y' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'asks for read permissions only' { $script:GraphScopes | ForEach-Object { $_ | Should -Match '\.Read\.All$' } }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
