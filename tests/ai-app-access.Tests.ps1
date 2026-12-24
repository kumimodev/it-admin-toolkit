# Made-up companies only. Run with: Invoke-Pester ./tests
Describe 'ai-app-access' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/ai-app-access/scripts/ai-app-access.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:DemoAnswers = $null'))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Ms = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a'
        function New-Company {
            # One app, given whatever the test needs.
            param([string] $Name = 'Thing AI', [string] $Scope, [string] $Type = 'Principal', [string[]] $Role = @(), [hashtable] $App = @{}, [string[]] $People = @('u-1'), $Rule = 'ManagePermissionGrantsForSelf.microsoft-user-default-recommended')
            $app1 = @{ id = 's-1'; appId = 'a-1'; displayName = $Name; appOwnerOrganizationId = 't-other'; accountEnabled = $true; servicePrincipalType = 'Application' }
            foreach ($key in $App.Keys) { $app1[$key] = $App[$key] }
            $graph = @{ id = 'r'; appId = '00000003-0000-0000-c000-000000000000'; displayName = 'Microsoft Graph'; appOwnerOrganizationId = $script:Ms; accountEnabled = $true }
            $grants = @(if ($Scope) { if ($Type -eq 'AllPrincipals') { [pscustomobject]@{ clientId = 's-1'; consentType = $Type; resourceId = 'r'; scope = $Scope } } else { foreach ($one in $People) { [pscustomobject]@{ clientId = 's-1'; consentType = $Type; principalId = $one; resourceId = 'r'; scope = $Scope } } } })
            $answers = @{
                '/v1.0/servicePrincipals'                    = [pscustomobject]@{ value = @([pscustomobject] $graph, [pscustomobject] $app1) }
                '/v1.0/oauth2PermissionGrants'               = [pscustomobject]@{ value = $grants }
                '/v1.0/servicePrincipals/r'                  = [pscustomobject]@{ appRoles = @($Role | ForEach-Object { [pscustomobject]@{ id = "id-$_"; value = $_ } }) }
                '/v1.0/servicePrincipals/r/appRoleAssignedTo' = [pscustomobject]@{ value = @($Role | ForEach-Object { [pscustomobject]@{ principalId = 's-1'; principalType = 'ServicePrincipal'; appRoleId = "id-$_" } }) }
                '/v1.0/policies/authorizationPolicy'         = [pscustomobject]@{ defaultUserRolePermissions = [pscustomobject]@{ permissionGrantPoliciesAssigned = @($Rule | Where-Object { $_ }) } }
            }
            foreach ($one in $People) { $answers["/v1.0/users/$one"] = [pscustomobject]@{ displayName = "Person $one" } }
            $answers
        }
        function Get-Answer { param([hashtable] $Company) $script:DemoAnswers = $Company; try { Get-Result -HomeTenant 't-home' } finally { $script:DemoAnswers = $null } }
    }

    Context 'which pile an app goes in' {
        It 'works by itself' { (Get-Answer (New-Company -Role 'Mail.Read')).Findings.Text | Should -Be "1 AI app can reach everyone's data, with nobody signed in" }
        It 'was let in for everyone' { (Get-Answer (New-Company -Scope 'Files.Read.All' -Type 'AllPrincipals')).Findings.Text | Should -Be '1 AI app was let in by an admin for everyone' }
        It 'was let in by people, each counted once' {
            (Get-Answer (New-Company -Scope 'Mail.Read' -People 'u-1', 'u-2', 'u-1')).Findings.Text | Should -Be '1 AI app was let in by 2 people for themselves'
        }
        It 'goes in the widest pile only, but shows all it can do' {
            $result = Get-Answer (New-Company -Role 'Files.Read.All' -Scope 'Mail.Read')
            @($result.Findings).Count | Should -Be 1
            $result.Findings[0].Items[0].Note | Should -Match "read files\..*can also read mail"
        }
        It 'is left alone when it only signs people in' {
            $result = Get-Answer (New-Company -Scope 'openid profile User.Read offline_access')
            @($result.Findings).Count | Should -Be 0
            $result.Fine | Should -Contain "1 AI app can't reach mail, files, chats, meetings, calendars or notes."
        }
        It 'is not called wide when somebody picked its sites' {
            $result = Get-Answer (New-Company -Role 'Sites.Selected')
            @($result.Findings).Count | Should -Be 0
            $result.Fine | Should -Contain '1 AI app can only reach the sites or files picked for it.'
        }
        It 'is counted as off when it is switched off' {
            $result = Get-Answer (New-Company -Role 'Mail.Read' -App @{ accountEnabled = $false })
            @($result.Findings).Count | Should -Be 0
            $result.Fine | Should -Contain '1 AI app switched off already.'
        }
        It 'keeps an app that does not look like AI on its own line' {
            (Get-Answer (New-Company -Name 'Rota Helper' -Scope 'Mail.Read')).Findings.Text | Should -Be '1 other outside app can reach the same data'
            (Get-Answer (New-Company -Name 'Site Backup' -Role 'Sites.FullControl.All')).Findings.Text | Should -BeLike "*1 of them everyone's with nobody signed in"
        }
        It 'counts the ones that reach mail' {
            (Get-Answer (New-Company -Scope 'Mail.Send')).Mail | Should -Be 1
            (Get-Answer (New-Company -Scope 'Files.Read')).Mail | Should -Be 0
        }
        It "leaves out Microsoft's own" {
            $result = Get-Answer (New-Company -Name 'Copilot Thing' -Role 'Mail.Read' -App @{ appOwnerOrganizationId = $script:Ms })
            @($result.Findings).Count | Should -Be 0
            "$($result.Fine)" | Should -Match "Microsoft's own"
        }
        It "ignores permissions to another company's service" {
            $company = New-Company -Scope 'Files.Read'
            $company['/v1.0/servicePrincipals'].value[0].appOwnerOrganizationId = 't-else'
            @((Get-Answer $company).Findings).Count | Should -Be 0
        }
    }

    Context 'spotting AI' {
        It '<Why>' -ForEach @(
            @{ Why = 'by name'; App = @{ displayName = 'My ChatGPT thing' }; Expect = 'its name says ChatGPT' }
            @{ Why = 'by publisher'; App = @{ displayName = 'Notes'; verifiedPublisher = [pscustomobject]@{ displayName = 'Anthropic' } }; Expect = "its publisher's name says Anthropic" }
            @{ Why = 'by .ai address'; App = @{ displayName = 'Notes'; homepage = 'https://notes.example.ai/x' }; Expect = 'its web address ends in .ai' }
            @{ Why = 'by a known address'; App = @{ displayName = 'Notes'; replyUrls = @('https://auth.openai.com/cb') }; Expect = 'its web address is at openai.com' }
            @{ Why = 'by Microsoft marking it as an agent'; App = @{ displayName = 'Notes'; servicePrincipalType = 'ServiceIdentity' }; Expect = 'Microsoft marks it as an agent' }
        ) { Get-AiSign ([pscustomobject] $App) | Should -Be $Expect }
        It 'is not fooled by <Name>' -ForEach @(@{ Name = 'Mail Fair' }, @{ Name = 'Paint Retail' }, @{ Name = 'Agency Rota' }) { Get-AiSign ([pscustomobject]@{ displayName = $Name }) | Should -BeNullOrEmpty }
        It 'is not fooled by a lookalike address' { Get-AiSign ([pscustomobject]@{ displayName = 'X'; homepage = 'https://notopenai.com' }) | Should -BeNullOrEmpty }
    }

    Context 'what an app can do' {
        It '<In>' -ForEach @(
            @{ In = 'Mail.Read'; Out = 'read mail' }, @{ In = 'Mail.Send'; Out = 'send mail' }, @{ In = 'Mail.ReadWrite Mail.Send'; Out = 'read and change mail|send mail' }
            @{ In = 'EWS.AccessAsUser.All'; Out = 'read and change mail' }, @{ In = 'Sites.FullControl.All'; Out = 'read and change files' }, @{ In = 'Chat.Read OnlineMeetings.Read'; Out = 'read chats|read meetings' }
            @{ In = 'User.Read.All'; Out = '' }
        ) { (Get-Reach ($In -split ' ')) -join '|' | Should -Be $Out }
    }

    Context 'who may let in new apps' {
        It '<Rule> is <Expect>' -ForEach @(
            @{ Rule = 'ManagePermissionGrantsForSelf.microsoft-user-default-legacy'; Expect = 'Open' }
            @{ Rule = 'managePermissionGrantsForSelf.microsoft-user-default-recommended'; Expect = 'Managed' }
            @{ Rule = 'ManagePermissionGrantsForSelf.microsoft-user-default-low'; Expect = 'Low' }
            @{ Rule = 'ManagePermissionGrantsForOwnedResource.microsoft-dynamically-managed-permissions-for-team'; Expect = 'Closed' }
            @{ Rule = $null; Expect = 'Closed' }
            @{ Rule = 'ManagePermissionGrantsForSelf.our-own-rule'; Expect = 'Custom' }
        ) {
            $script:DemoAnswers = New-Company -Rule $Rule
            Get-ConsentRule -Unseen ([System.Collections.Generic.List[object]]::new()) | Should -Be $Expect
            $script:DemoAnswers = $null
        }
    }

    Context 'when something cannot be read' {
        It 'says so for <Path>, and keeps the rest' -ForEach @(
            @{ Path = '/v1.0/oauth2PermissionGrants'; Name = 'What people and admins said yes to' }
            @{ Path = '/v1.0/servicePrincipals/r/appRoleAssignedTo'; Name = 'What apps can do by themselves in Microsoft Graph' }
            @{ Path = '/v1.0/policies/authorizationPolicy'; Name = 'Who may let in new apps' }
        ) {
            $company = New-Company -Scope 'Mail.Read'
            $company.Remove($Path)
            $result = Get-Answer $company
            $result.Unseen.Name | Should -Contain $Name
            if ($Path -notlike '*oauth2*') { $result.Findings.Text | Should -Contain '1 AI app was let in by 1 person for themselves' }
        }
        It 'stops with a clear message when it cannot list the apps' {
            $company = New-Company; $company.Remove('/v1.0/servicePrincipals')
            { Get-Answer $company } | Should -Throw "I couldn't list the apps*"
        }
        It 'follows every page of a long list' {
            $company = New-Company -Scope 'Mail.Read'
            $list = $company['/v1.0/servicePrincipals']
            $company['/v1.0/more'] = [pscustomobject]@{ value = @($list.value[1]) }
            $list.value = @($list.value[0]); $list | Add-Member -NotePropertyName '@odata.nextLink' -NotePropertyValue 'https://graph.microsoft.com/v1.0/more?$skiptoken=x'
            @((Get-Answer $company).Findings).Count | Should -Be 1
        }
    }

    Context 'the page and the screen' {
        It 'keeps names off the screen, and in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this company'
            foreach ($name in 'Contract Reader', 'Meeting Notes', 'Rota Helper', 'Amara', 'Made Up Legal') { $screen | Should -Not -Match $name }
            Get-Content -LiteralPath $out -Raw | Should -Match 'Contract Reader GPT'
        }
        It 'never says all clear' {
            $result = Get-Answer (New-Company)
            $page = ConvertTo-Page -Result $result -Now (Get-Date)
            $page | Should -Match 'No AI apps found with company data'
            $page | Should -Match 'never looks at'
        }
        It 'does not say it found nothing when it could not look' {
            $company = New-Company -Scope 'Mail.Read'; $company.Remove('/v1.0/oauth2PermissionGrants')
            ConvertTo-Page -Result (Get-Answer $company) -Now (Get-Date) | Should -Match "No AI apps found yet, but some checks didn't work"
        }
        It 'makes names safe and loads nothing from the internet' {
            $page = ConvertTo-Page -Result (Get-Answer (New-Company -Name '<script>AI</script>' -Role 'Mail.Read')) -Now (Get-Date)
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
                AlsoMethods = @('EndsWith')
                Exactly     = 'Invoke-MgGraphRequest -Method GET -Uri $next -OutputType PSObject -ErrorAction Stop'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(@{ Bad = 'Invoke-MgGraphRequest -Method PATCH -Uri $next' }, @{ Bad = 'Remove-MgOauth2PermissionGrant -Id 1' }, @{ Bad = 'Invoke-RestMethod https://example.com' }) {
            Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty
        }
        It 'asks for read permissions only' { $script:GraphScopes | ForEach-Object { $_ | Should -Match '\.Read\.All$' } }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
