# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'sign-in-check' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/sign-in-check/scripts/sign-in-check.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        function Stamp { param([double] $HoursAgo) $script:Now.ToUniversalTime().AddHours(-$HoursAgo).ToString('yyyy-MM-dd HH:mm:ss.000', [cultureinfo]::InvariantCulture) + ' UTC' }
        function New-Pc {
            # A healthy Entra joined PC, unless told otherwise.
            param([hashtable] $Change = @{}, [string] $Clock = 'NTP')
            $d = @{ AzureAdJoined = 'YES'; DomainJoined = 'NO'; WorkplaceJoined = 'NO'; DeviceAuthStatus = 'SUCCESS'; TpmProtected = 'YES'; AzureAdPrt = 'YES'; AzureAdPrtUpdateTime = (Stamp 2); NgcSet = 'YES'; TenantName = 'Contoso' }
            foreach ($key in $Change.Keys) { $d[$key] = $Change[$key] }
            @{ Dsreg = New-Part $d; Clock = New-Part $Clock }
        }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now }
    }

    It 'finds nothing on a healthy PC' {
        $result = Get-Answer (New-Pc)
        $result.Findings | Should -BeNullOrEmpty
        $result.Fine | Should -Contain 'Windows holds a sign-in token for this person.'
        ($result.Facts | Where-Object Name -EQ 'Sign-in token (PRT)').Note | Should -Match '^yes, renewed today at \d\d:\d\d$'
    }
    It 'reads dsregcmd, keeping the first of each name' {
        $d = ConvertFrom-Dsreg @('  AzureAdJoined : YES', '  Previous Prt Attempt : first', '  Previous Prt Attempt : second', '+-----+', '| Device State |', '  Server Error Description : AADSTS50126: Error validating credentials : bad')
        $d['AzureAdJoined'] | Should -Be 'YES'
        $d['Previous Prt Attempt'] | Should -Be 'first'
        $d['Server Error Description'] | Should -Be 'AADSTS50126: Error validating credentials : bad'
    }
    It 'reads the times dsregcmd writes, in UTC' {
        (ConvertFrom-UtcText '2026-05-14 08:30:12.000 UTC').ToUniversalTime() | Should -Be ([datetime]::new(2026, 5, 14, 8, 30, 12))
        ConvertFrom-UtcText '' | Should -BeNullOrEmpty
    }
    It 'names the join state' -ForEach @(
        @{ Change = @{}; Says = 'Microsoft Entra joined' }
        @{ Change = @{ DomainJoined = 'YES' }; Says = 'Microsoft Entra hybrid joined' }
        @{ Change = @{ AzureAdJoined = 'NO'; DomainJoined = 'YES' }; Says = 'Domain joined only, not to Entra' }
        @{ Change = @{ AzureAdJoined = 'NO'; WorkplaceJoined = 'YES' }; Says = 'Microsoft Entra registered (a work account added)' }
        @{ Change = @{ AzureAdJoined = 'NO' }; Says = 'Not joined or registered' }
    ) { (Get-Answer (New-Pc $Change)).Facts[0].Note | Should -Be $Says }
    It 'says when the PC is not joined at all' {
        (Get-Answer (New-Pc @{ AzureAdJoined = 'NO' })).Findings[0].Text | Should -Match 'isn''t joined to an organisation'
    }
    It 'says when a domain PC has not finished hybrid join' {
        (Get-Answer (New-Pc @{ AzureAdJoined = 'NO'; DomainJoined = 'YES' })).Findings[0].Rank | Should -Be 12
    }
    It 'spots a PC that Entra switched off or deleted' {
        $result = Get-Answer (New-Pc @{ DeviceAuthStatus = 'FAILED. Device is either disabled or deleted' })
        $result.Findings[0].Text | Should -Be 'Entra says this PC is switched off or deleted'
        $result.Findings[0].Do[1] | Should -Match 'BitLocker'
    }
    It 'explains a missing token with the error Microsoft sent back' {
        $pc = New-Pc @{ AzureAdPrt = 'NO'; 'Server Error Description' = 'AADSTS50126: Error validating credentials due to invalid username or password.'; 'User Identity' = 'jonas@contoso.com' }
        $finding = (Get-Answer $pc).Findings[0]
        $finding.Text | Should -Be 'No sign-in token for this person, so apps keep asking: last try failed with AADSTS50126, wrong user name or password'
        $finding.Do[0] | Should -Match 'current password'
        ($finding.Items | Where-Object Name -EQ 'For').Note | Should -Be 'jonas@contoso.com'
    }
    It 'still helps with an error it does not know, or none' {
        (Get-Answer (New-Pc @{ AzureAdPrt = 'NO'; 'Server Error Code' = 'AADSTS99999' })).Findings[0].Text | Should -Match 'AADSTS99999$'
        $plain = (Get-Answer (New-Pc @{ AzureAdPrt = 'NO' })).Findings[0]
        $plain.Text | Should -Be 'No sign-in token for this person, so apps keep asking'
        $plain.Do[0] | Should -Match 'lock it and unlock it'
    }
    It 'spots a token that has not been renewed for days' {
        (Get-Answer (New-Pc @{ AzureAdPrtUpdateTime = (Stamp 75) })).Findings[0].Text | Should -Be 'The sign-in token hasn''t been renewed for 3 days'
        (Get-Answer (New-Pc @{ AzureAdPrtUpdateTime = (Stamp 20) })).Findings | Should -BeNullOrEmpty
    }
    It 'flags a clock that is not set automatically' {
        (Get-Answer (New-Pc -Clock 'NoSync')).Findings[0].Text | Should -Be 'The clock isn''t set automatically'
        (Get-Answer (New-Pc -Clock 'NT5DS')).Fine | Should -Contain 'The clock is set automatically.'
    }
    It 'mentions Windows Hello last' {
        (Get-Answer (New-Pc @{ NgcSet = 'NO' })).Findings[0].Rank | Should -Be 40
    }
    It 'puts the demo steps in order' {
        ((Get-Answer (Get-DemoFacts -Now $script:Now)).Findings | ForEach-Object Rank) -join ',' | Should -Be '20,30,40'
    }
    It 'keeps the organisation, device ID and sign-in name off the screen' {
        $result = Get-Answer (Get-DemoFacts -Now $script:Now)
        $screen = ($result.Facts | ForEach-Object { "$($_.Name) $($_.Note)" }) + ($result.Findings | ForEach-Object { $_.Text; $_.Do }) -join ' '
        $screen | Should -Not -Match 'Contoso|jonas|00aa00aa'
        $result.Named.Name | Should -Contain 'Organisation'
    }
    It 'says what it could not check' {
        $pc = New-Pc; $pc['Dsreg'] = @{ Ok = $false; Value = $null; Problem = 'dsregcmd printed nothing' }
        $result = Get-Answer $pc
        $result.Unseen.Name | Should -Contain 'Dsreg'
        $result.Findings | Should -BeNullOrEmpty
    }

    Context 'the page and the screen' {
        It 'runs the demo' {
            $screen = (& $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'demo.html')) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match 'AADSTS50173'
        }
        It 'fills in every word on the page' {
            & $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'words.html') | Out-Null
            Get-Content -LiteralPath (Join-Path $TestDrive 'words.html') -Raw | Should -Not -Match '\$script:|\$\(|\$[A-Za-z]'
        }
        It 'never says all clear' {
            $page = ConvertTo-Page -Result (Get-Answer (New-Pc)) -Now $script:Now
            $page | Should -Match 'never looks at'
            $page | Should -Not -Match 'all clear'
        }
        It 'makes odd names safe and loads nothing from the internet' {
            $pc = New-Pc @{ TenantName = '<script>x</script>'; AzureAdPrt = 'NO'; 'Server Error Description' = '<img src=x>' }
            ConvertTo-Page -Result (Get-Answer $pc) -Now $script:Now | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
        }
        It 'does not overwrite a page unless told to' {
            $out = Join-Path $TestDrive 'there.html'; Set-Content -LiteralPath $out -Value 'mine'
            { & $script:ScriptPath -Demo -OutFile $out } | Should -Throw '*already there*'
        }
    }

    Context 'read-only' {
        BeforeAll {
            $script:Rules = @{
                AlsoAllowed = 'Get-ItemProperty'
                AlsoTypes   = 'System.DateTimeKind', 'double'
                AlsoMethods = 'SpecifyKind', 'ParseExact', 'ToLocalTime', 'ToUniversalTime', 'ContainsKey'
                Exactly     = 'dsregcmd.exe /status'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'dsregcmd.exe /leave' }
            @{ Bad = 'dsregcmd.exe /join' }
            @{ Bad = 'w32tm.exe /resync' }
            @{ Bad = 'Set-ItemProperty -Path HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters -Name Type -Value NTP' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
