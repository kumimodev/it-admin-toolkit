# Made-up people only. Run with: Invoke-Pester ./tests
Describe 'user-lookup' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/user-lookup/scripts/user-lookup.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:DemoAnswers = $null'))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0, [DateTimeKind]::Utc)
        $script:Key = '/v1.0/users/pat%40contoso.com'
        function New-Answers {
            # A healthy made-up person. Change the parts a test needs afterwards.
            @{
                $script:Key                                                  = [pscustomobject]@{
                    id = 'u-1'; displayName = 'Pat Doe'; userPrincipalName = 'pat@contoso.com'; accountEnabled = $true; userType = 'Member'
                    createdDateTime = '2024-01-01T00:00:00Z'; lastPasswordChangeDateTime = '2026-03-01T00:00:00Z'; passwordPolicies = $null; onPremisesSyncEnabled = $null
                    assignedLicenses = @([pscustomobject]@{ skuId = 'e3' }); licenseAssignmentStates = @([pscustomobject]@{ skuId = 'e3'; state = 'Active'; error = 'None'; assignedByGroup = $null })
                    signInActivity = [pscustomobject]@{ lastSuccessfulSignInDateTime = '2026-05-31T08:00:00Z' }
                }
                '/v1.0/subscribedSkus'                                       = [pscustomobject]@{ value = @([pscustomobject]@{ skuId = 'e3'; skuPartNumber = 'SPE_E3' }, [pscustomobject]@{ skuId = 'v'; skuPartNumber = 'VISIOCLIENT' }) }
                '/v1.0/reports/authenticationMethods/userRegistrationDetails/u-1' = [pscustomobject]@{ isMfaRegistered = $true; methodsRegistered = @('microsoftAuthenticatorPush', 'softwareOneTimePasscode'); userPreferredMethodForSecondaryAuthentication = 'push' }
                '/v1.0/auditLogs/signIns'                                    = [pscustomobject]@{ value = @(New-SignIn 0) }
                '/v1.0/users/u-1/memberOf'                                   = [pscustomobject]@{ value = @([pscustomobject]@{ '@odata.type' = '#microsoft.graph.group'; id = 'g-1'; displayName = 'Sales' }) }
                '/v1.0/users/u-1/ownedDevices'                               = [pscustomobject]@{ value = @() }
            }
        }
        function New-SignIn { param([int] $Code, [int] $HoursAgo = 1) [pscustomobject]@{ createdDateTime = $script:Now.AddHours(-$HoursAgo).ToString('o'); appDisplayName = 'Outlook'; status = [pscustomobject]@{ errorCode = $Code; failureReason = "Reason $Code." } } }
        function Get-Answer {
            param([hashtable] $Answers)
            $script:DemoAnswers = $Answers
            try { Get-Result -User 'pat@contoso.com' -Now $script:Now } finally { $script:DemoAnswers = $null }
        }
        function Get-Fact { param($Result, [string] $Name) ($Result.Facts | Where-Object { $_.Name -eq $Name }).Note }
    }

    It 'finds nothing wrong with a healthy person, and names their licence' {
        $result = Get-Answer (New-Answers)
        $result.Findings | Should -BeNullOrEmpty
        Get-Fact $result 'Licences' | Should -Be 'Microsoft 365 E3'
        Get-Fact $result 'Second step' | Should -Be 'Microsoft Authenticator app, a code from an authenticator app'
        Get-Fact $result 'Default second step' | Should -Be 'Microsoft Authenticator notification'
    }
    It 'says plainly when the account does not exist' {
        $answers = New-Answers; $answers.Remove($script:Key)
        { Get-Answer $answers } | Should -Throw "*There's no account called pat@contoso.com*"
    }
    It 'puts a switched-off account first' {
        $answers = New-Answers; $answers[$script:Key].accountEnabled = $false
        (Get-Answer $answers).Findings[0].Text | Should -Be 'The account is switched off, so it can''t sign in at all'
    }
    It 'explains failed sign-ins in plain words: <Code>' -ForEach @(
        @{ Code = 50126; Says = 'wrong user name or password' }
        @{ Code = 50053; Says = 'locked after too many wrong tries' }
        @{ Code = 53003; Says = 'blocked by a Conditional Access policy' }
        @{ Code = 53000; Says = 'Conditional Access wants a compliant device, and this one isn''t' }
    ) {
        $answers = New-Answers; $answers['/v1.0/auditLogs/signIns'] = [pscustomobject]@{ value = @((New-SignIn $Code), (New-SignIn 0 -HoursAgo 30)) }
        (Get-Answer $answers).Findings[0].Text | Should -Be "1 of the last 2 sign-ins failed. The latest: $Says"
    }
    It 'falls back to Microsoft''s own words for a code it does not know' {
        $answers = New-Answers; $answers['/v1.0/auditLogs/signIns'] = [pscustomobject]@{ value = @(New-SignIn 90099) }
        (Get-Answer $answers).Findings[0].Text | Should -Be '1 of the last 1 sign-ins failed. The latest: Reason 90099'
    }
    It 'does not count being asked for a second step as a failure' {
        $answers = New-Answers; $answers['/v1.0/auditLogs/signIns'] = [pscustomobject]@{ value = @((New-SignIn 50076), (New-SignIn 0)) }
        $result = Get-Answer $answers
        $result.Findings | Should -BeNullOrEmpty
        Get-Fact $result 'Recent sign-ins' | Should -Be 'of the last 2: 1 worked, 0 failed, 1 asked for a second step or more'
    }
    It 'links a recent password change to wrong-password failures' {
        $answers = New-Answers
        $answers[$script:Key].lastPasswordChangeDateTime = $script:Now.AddDays(-2).ToString('o')
        $answers['/v1.0/auditLogs/signIns'] = [pscustomobject]@{ value = @(New-SignIn 50126) }
        (Get-Answer $answers).Findings[0].Do -join ' ' | Should -Match 'The password changed 2 days ago'
    }
    It 'warns when there is no second step' {
        $answers = New-Answers; $answers['/v1.0/reports/authenticationMethods/userRegistrationDetails/u-1'] = [pscustomobject]@{ isMfaRegistered = $false; methodsRegistered = @() }
        $result = Get-Answer $answers
        $result.Findings[0].Text | Should -Be 'They have no second sign-in step set up'
        Get-Fact $result 'Second step' | Should -Be 'nothing set up'
    }
    It 'explains a licence error' {
        $answers = New-Answers
        $answers[$script:Key].licenseAssignmentStates = @([pscustomobject]@{ skuId = 'v'; state = 'Error'; error = 'CountViolation'; assignedByGroup = 'g-9' })
        (Get-Answer $answers).Findings[0].Text | Should -Be 'The Visio Plan 2 licence couldn''t be given: there are no licences left to give'
    }
    It 'warns when a member has no licence, but not a guest' {
        $answers = New-Answers; $answers[$script:Key].assignedLicenses = @()
        (Get-Answer $answers).Findings.Text | Should -Contain 'They have no licence'
        $answers[$script:Key].userType = 'Guest'
        (Get-Answer $answers).Findings | Should -BeNullOrEmpty
    }
    It 'warns about a quiet account' {
        $answers = New-Answers; $answers[$script:Key].signInActivity = [pscustomobject]@{ lastSuccessfulSignInDateTime = '2026-01-01T00:00:00Z' }
        (Get-Answer $answers).Findings.Text | Should -Contain 'They haven''t signed in for 151 days'
    }
    It 'shows admin roles but keeps group names for the page' {
        $answers = New-Answers
        $answers['/v1.0/users/u-1/memberOf'].value += [pscustomobject]@{ '@odata.type' = '#microsoft.graph.directoryRole'; id = 'r-1'; displayName = 'Helpdesk Administrator' }
        $result = Get-Answer $answers
        Get-Fact $result 'Admin roles' | Should -Be 'Helpdesk Administrator'
        Get-Fact $result 'Groups' | Should -Be '1'
        ($result.Named | Where-Object Name -EQ 'Group names').Note | Should -Be 'Sales'
    }
    It 'still works without Entra ID P1, and says what it missed' {
        function Get-DemoAnswer {
            param([string] $Path)
            if ($Path -match 'signInActivity|auditLogs|userRegistrationDetails') { throw '403 Forbidden' }
            $script:DemoAnswers[($Path -split '\?')[0]]
        }
        $result = Get-Answer (New-Answers)
        $result.Unseen.Name | Should -Contain 'Last sign-in date'
        ($result.Unseen | Where-Object Name -EQ 'Recent sign-ins').Note | Should -Match 'Entra ID P1 or P2'
        Get-Fact $result 'Licences' | Should -Be 'Microsoft 365 E3'
    }
    It 'turns a missing manager into nothing, not an error' {
        (Get-Answer (New-Answers)).Unseen | Should -BeNullOrEmpty
    }
    It 'names sign-in methods: <Method>' -ForEach @(
        @{ Method = 'passKeyDeviceBound'; Want = 'a passkey' }
        @{ Method = 'fido2SecurityKey'; Want = 'a security key' }
        @{ Method = 'windowsHelloForBusiness'; Want = 'Windows Hello for Business' }
        @{ Method = 'mobilePhone'; Want = 'a text or call to a mobile' }
        @{ Method = 'somethingNew'; Want = 'somethingNew' }
    ) { Get-MethodName $Method | Should -Be $Want }

    Context 'the page and the screen' {
        It 'keeps other people''s names off the screen' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this person'
            $screen | Should -Not -Match 'Tobias|Sales DACH|LT-0388|Lena'
            $page = Get-Content -LiteralPath $out -Raw
            $page | Should -Match 'Tobias Wagner'
            $page | Should -Match 'Sales DACH'
        }
        It 'fills in every word on the page' {
            & $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'words.html') | Out-Null
            Get-Content -LiteralPath (Join-Path $TestDrive 'words.html') -Raw | Should -Not -Match '\$script:|\$\(|\$[A-Za-z]'
        }
        It 'never says all clear' {
            $page = ConvertTo-Page -Result (Get-Answer (New-Answers)) -Now $script:Now
            $page | Should -Match 'never looks at'
            $page | Should -Not -Match 'all clear'
        }
        It 'makes odd names safe and loads nothing from the internet' {
            $answers = New-Answers; $answers[$script:Key].displayName = '<script>x</script>'
            ConvertTo-Page -Result (Get-Answer $answers) -Now $script:Now | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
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
            @{ Bad = 'Invoke-MgGraphRequest -Method PATCH -Uri /v1.0/users/x -Body @{ accountEnabled = $true }' }
            @{ Bad = 'Update-MgUser -UserId x -AccountEnabled' }
            @{ Bad = 'Reset-MgUserAuthenticationMethodPassword -UserId x' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'talks to Graph in one place, with GET' { ([regex]::Matches($script:Code, 'Invoke-MgGraphRequest -Method GET -Uri \$next -OutputType PSObject -ErrorAction Stop')).Count | Should -Be 1 }
        It 'asks for read permissions only' { $script:GraphScopes | ForEach-Object { $_ | Should -Match '\.Read\.All$' } }
        It 'never shows where someone signed in from' { $script:Code | Should -Not -Match '\.location\b|ipAddress|\.city\b|countryOrRegion' }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
