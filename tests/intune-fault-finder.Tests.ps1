# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'intune-fault-finder' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/intune-fault-finder/scripts/intune-fault-finder.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn ='))
        $body = $body.Substring(0, $body.IndexOf('# ---- Run it ----'))
        . ([scriptblock]::Create($body))

        $script:Now = [datetime] '2026-12-24T12:00:00'

        function Get-HealthyPc {
            $pc = Get-DemoEvidence -Now $script:Now
            $pc.Windows.Value.Edition = 'Enterprise'
            $pc.CheckIn.Value.Refused = @()
            $pc.Apps.Value = @($pc.Apps.Value | Where-Object { $_.State -eq 1000 })
            $pc.Restart.Value = $false
            $pc.LapsLog.Value = @(@{ Id = 10029; When = $script:Now.AddHours(-1) })
            $pc
        }
        function Get-Text { param($Pc, [string] $Asked) @((Get-Diagnosis -Pc $Pc -Now $script:Now -Asked $Asked).Findings.Text) }
        function New-Refusal { param($Name, $ForUser = $false, $NotThere = $false, $HoursAgo = 3) @{ Name = $Name; ForUser = $ForUser; Reason = 'Made up.'; NotThere = $NotThere; When = $script:Now.AddHours(-$HoursAgo) } }
        function New-App { param($State, $Code = 0, $Applies = 0, $Installed = $false, $Name = 'Thing') @{ Id = '00000000-0000-4000-8000-000000000009'; Name = $Name; State = $State; Code = $Code; Applies = $Applies; Installed = $Installed } }
    }

    Context 'a healthy PC' {
        It 'finds nothing, but never says all clear' {
            $result = Get-Diagnosis -Pc (Get-HealthyPc) -Now $script:Now
            @($result.Findings).Count | Should -Be 0
            $page = ConvertTo-Page -Pc (Get-HealthyPc) -Diagnosis $result -Now $script:Now
            $page | Should -Match 'nothing wrong that I can see from here'
            $page | Should -Match 'never looks at'
        }
    }

    Context 'joining and checking in' {
        It 'stops at the first problem when Intune is not managing the PC' {
            $pc = Get-DemoEvidence -Now $script:Now
            $pc.Managers.Value = @()
            Get-Text $pc | Should -Be "This PC is joined to Entra, but Intune isn't managing it"
        }
        It 'says it plainly for a home PC' {
            $pc = Get-DemoEvidence -Now $script:Now
            $pc.Managers.Value = @()
            $pc.Join.Value.AzureAdJoined = 'NO'
            Get-Text $pc | Should -Be "Intune isn't managing this PC"
        }
        It 'does not call a PC unmanaged when it could not read the answer' {
            $pc = Get-HealthyPc
            $pc.Managers = @{ Ok = $false; Value = $null; Problem = 'no' }
            $result = Get-Diagnosis -Pc $pc -Now $script:Now
            @($result.Findings).Count | Should -Be 0
            $result.Unseen.Name | Should -Contain 'Whether Intune manages it'
            $result.Fine | Should -Not -Contain 'Intune manages this PC.'
        }
        It 'notices a PC that went quiet for <Hours> hours: <Found>' -ForEach @(@{ Hours = 23; Found = $false }, @{ Hours = 25; Found = $true }) {
            $pc = Get-HealthyPc
            $pc.CheckIn.Value.Last = $script:Now.AddHours(-$Hours)
            (@(Get-Text $pc) -contains "This PC hasn't checked in with Intune for over a day") | Should -Be $Found
        }
        It 'says so when it saw no check-in at all, and does not guess' {
            $pc = Get-HealthyPc
            $pc.CheckIn.Value.Last = $null
            $result = Get-Diagnosis -Pc $pc -Now $script:Now
            @($result.Findings).Count | Should -Be 0
            $result.Unseen.Name | Should -Contain 'The last check-in'
        }
        It 'notices a PC that Entra has disabled' {
            $pc = Get-HealthyPc
            $pc.Join.Value.DeviceAuthStatus = 'FAILED. Device is either disabled or deleted'
            Get-Text $pc | Should -Be 'Entra says this PC is disabled or deleted'
        }
        It 'notices a person with no working work sign-in' {
            $pc = Get-HealthyPc
            $pc.Join.Value.AzureAdPrt = 'NO'
            Get-Text $pc | Should -BeLike "Whoever is signed in*"
        }
        It 'does not judge the person when another account ran it' {
            $pc = Get-HealthyPc
            $pc.Join.Value.AzureAdPrt = 'NO'
            $pc.Windows.Value.OtherLogin = $true
            $result = Get-Diagnosis -Pc $pc -Now $script:Now
            @($result.Findings).Count | Should -Be 0
            $result.Unseen.Name | Should -Contain 'Settings for the person'
        }
    }

    Context 'refused settings' {
        It 'blames the edition on Pro' {
            $pc = Get-HealthyPc
            $pc.Windows.Value.Edition = 'Professional'
            $pc.CheckIn.Value.Refused = @(New-Refusal 'Experience/AllowWindowsSpotlight' $true)
            Get-Text $pc | Should -Be "1 setting won't work on this edition of Windows"
        }
        It 'on Enterprise, notices a person setting that was sent to the PC' {
            $pc = Get-HealthyPc
            $pc.CheckIn.Value.Refused = @(New-Refusal 'Experience/AllowWindowsSpotlight' $false)
            Get-Text $pc | Should -Be '1 setting went to the PC, but only works for a person'
        }
        It 'warns about the second trap when both apply' {
            $pc = Get-HealthyPc
            $pc.Windows.Value.Edition = 'Professional'
            $pc.CheckIn.Value.Refused = @(New-Refusal 'Experience/AllowWindowsSpotlight' $false)
            "$((Get-Diagnosis -Pc $pc -Now $script:Now).Findings[0].Do)" | Should -Match 'user version'
        }
        It 'reads the plain reasons Windows gives in events 824 and 827' {
            $made = { param($Id, $Text) [pscustomobject]@{ Id = $Id; TimeCreated = $script:Now; Message = $Text; Properties = @() } }
            $scope = ConvertFrom-RefusedEvent (& $made 824 'MDM PolicyManager: Per user policy has device wide scope specified, Policy: (SomeSetting), Area: (Experience), Result:(0x86000011) Unknown Win32 Error code: 0x86000011.')
            $licence = ConvertFrom-RefusedEvent (& $made 827 'MDM PolicyManager: Policy is rejected by licensing, Policy: (OtherSetting), Area: (DeviceGuard), Result:(0x82B00006) Unknown Win32 Error code: 0x82b00006.')
            $scope.Name | Should -Be 'Experience/SomeSetting'
            $licence.Cause | Should -Be 'Edition'
            $pc = Get-HealthyPc
            # The same refusal as a plain 404 too, a moment later. It should still be one line, with the cause.
            $again = New-Refusal 'Experience/SomeSetting'; $again.When = $script:Now.AddSeconds(1)
            $pc.CheckIn.Value.Refused = @($scope, $licence, $again)
            $found = Get-Text $pc
            $found | Should -Be @("1 setting won't work on this edition of Windows", '1 setting went to the PC, but only works for a person')
        }
        It 'counts one setting once, however often it was refused' {
            $pc = Get-HealthyPc
            $pc.CheckIn.Value.Refused = @(New-Refusal 'A/B'; New-Refusal 'A/B' -HoursAgo 11; New-Refusal 'A/C')
            Get-Text $pc | Should -Be 'Windows refused 2 settings'
        }
        It 'leaves "not found" answers till last' {
            $pc = Get-HealthyPc
            $pc.CheckIn.Value.Refused = @(New-Refusal 'A/B' $false $true; New-Refusal 'A/C')
            (Get-Text $pc)[-1] | Should -BeLike "Windows couldn't find 1 thing*"
        }
        It 'reads the setting and reason out of event 404' {
            $made = [pscustomobject]@{
                TimeCreated = $script:Now
                Message     = 'MDM ConfigurationManager: Command failure status. Configuration Source ID: (0000), Enrollment Name: (MDMDeviceWithAAD), Provider Name: (Policy), Command Type: (Add: from Replace or Add), CSP URI: (./User/Vendor/MSFT/Policy/Config/Experience/AllowWindowsSpotlight), Result: (The request is not supported.).'
                Properties  = @()
            }
            $read = ConvertFrom-RefusedEvent $made
            $read.Name | Should -Be 'Experience/AllowWindowsSpotlight'
            $read.ForUser | Should -BeTrue
            $read.Reason | Should -Be 'The request is not supported.'
            $read.NotThere | Should -BeFalse
        }
        It 'still reads event 404 when Windows gives no message text' {
            $made = [pscustomobject]@{ TimeCreated = $script:Now; Message = $null; Properties = @([pscustomobject]@{ Value = './Device/Vendor/MSFT/Policy/Config/A/B' }, [pscustomobject]@{ Value = [uint32] 2147942402 }) }
            $read = ConvertFrom-RefusedEvent $made
            $read.Name | Should -Be 'A/B'
            $read.NotThere | Should -BeTrue
        }
    }

    Context 'asking about one setting' {
        It 'says when it landed' {
            $pc = Get-HealthyPc
            $pc.Settings.Value.Person['Experience/AllowWindowsSpotlight'] = '1'
            Get-Text $pc 'AllowWindowsSpotlight' | Should -Be 'The setting you asked about did land on this PC'
        }
        It 'says when it landed on an edition that ignores it' {
            $pc = Get-HealthyPc
            $pc.Windows.Value.Edition = 'Professional'
            $pc.Settings.Value.Pc['Experience/AllowWindowsConsumerFeatures'] = '0'
            Get-Text $pc 'AllowWindowsConsumerFeatures' | Should -BeLike '*this Windows edition ignores it'
        }
        It 'says when it is missing, takes a full path, and does not list it twice' {
            $pc = Get-HealthyPc
            $pc.CheckIn.Value.Refused = @(New-Refusal 'Experience/AllowWindowsSpotlight')
            Get-Text $pc './User/Vendor/MSFT/Policy/Config/Experience/AllowWindowsSpotlight' | Should -Be "The setting you asked about isn't on this PC"
        }
        It 'does not send you looking at assignments when the edition is the reason' {
            $pc = Get-HealthyPc
            $pc.Windows.Value.Edition = 'Professional'
            $do = "$((Get-Diagnosis -Pc $pc -Now $script:Now -Asked 'AllowWindowsSpotlight').Findings[0].Do)"
            $do | Should -Match 'not for this Windows edition'
            $do | Should -Not -Match 'never have been sent'
        }
        It 'points at the assignment when nothing was refused' {
            $finding = (Get-Diagnosis -Pc (Get-HealthyPc) -Now $script:Now -Asked 'NoSuchThing').Findings[0]
            "$($finding.Do)" | Should -Match 'assigned'
        }
    }

    Context 'apps' {
        It '<Name>' -ForEach @(
            @{ Name = 'installed but not detected'; State = 5000; Code = -2016345060; Applies = 0; Expect = "1 app installed, but Intune can't tell" }
            @{ Name = 'failed'; State = 5000; Code = 1603; Applies = 0; Expect = '1 app failed to install' }
            @{ Name = 'could not download'; State = 5003; Code = 0; Applies = 0; Expect = '1 app failed to install' }
            @{ Name = 'waiting for a restart'; State = 2008; Code = 3010; Applies = 0; Expect = "Restart the PC, 1 app can't finish without it" }
            @{ Name = 'waiting on another app'; State = 6001; Code = 0; Applies = 0; Expect = '1 app waiting on another app' }
            @{ Name = 'left out by a filter'; State = 0; Code = 0; Applies = 1010; Expect = "1 app skipped, because this PC doesn't meet a rule" }
        ) {
            $pc = Get-HealthyPc
            $pc.Apps.Value = @(New-App $State $Code $Applies)
            Get-Text $pc | Should -Be $Expect
        }
        It 'ignores an old failure once the app is there' {
            $pc = Get-HealthyPc
            $pc.Apps.Value = @(New-App 5000 1603 0 $true)
            @(Get-Diagnosis -Pc $pc -Now $script:Now).Findings.Count | Should -Be 0
        }
        It 'gives the code in the form Intune shows it, both ways round' -ForEach @(-2016345060, 2278622236) {
            Get-AppProblem (New-App 5000 $_) | Should -Be 'NotFound'
        }
        It 'does not hide an app with no result yet' {
            $pc = Get-HealthyPc
            $pc.Apps.Value = @(New-App 0)
            (Get-Diagnosis -Pc $pc -Now $script:Now).Unseen.Name | Should -Contain '1 Win32 app'
        }
        It 'notices a stopped, old or impossible app helper' {
            $pc = Get-HealthyPc; $pc.Helper.Value.Running = $false
            Get-Text $pc | Should -Be "Intune's app helper isn't running"
            $pc = Get-HealthyPc; $pc.Helper.Value.Version = '1.50.0.0'
            Get-Text $pc | Should -Be "Intune's app helper is too old"
            $pc = Get-HealthyPc; $pc.Windows.Value.SMode = $true
            Get-Text $pc | Should -BeLike "Win32 apps and scripts can't run*"
        }
    }

    Context 'LAPS' {
        It '<Name>' -ForEach @(
            @{ Name = 'landed, no password yet'; Backup = 1; Events = @(); Expect = 'The LAPS policy landed, but I see no password saved yet' }
            @{ Name = 'landed, refused by Entra'; Backup = 1; Events = @(10005, 10028); Expect = "The LAPS policy landed, but the password couldn't be saved" }
            @{ Name = 'told to save nowhere'; Backup = 0; Events = @(); Expect = "LAPS is here, but it isn't told where to save the password" }
        ) {
            $pc = Get-HealthyPc
            $pc.Laps.Value.Backup = $Backup
            $pc.LapsLog.Value = @($Events | ForEach-Object { @{ Id = $_; When = $script:Now.AddHours(-1) } })
            Get-Text $pc | Should -Be $Expect
        }
        It 'names the missing account instead of the general failure' {
            $pc = Get-HealthyPc
            $pc.LapsLog.Value = @(@{ Id = 10005; When = $script:Now }, @{ Id = 10013; When = $script:Now.AddSeconds(-1) })
            (Get-Diagnosis -Pc $pc -Now $script:Now).Findings[0].Why | Should -Match "isn't on this PC"
        }
        It 'forgets an old failure after a later save' {
            $pc = Get-HealthyPc
            $pc.LapsLog.Value = @(@{ Id = 10028; When = $script:Now.AddDays(-2) }, @{ Id = 10029; When = $script:Now.AddHours(-1) })
            @(Get-Diagnosis -Pc $pc -Now $script:Now).Findings.Count | Should -Be 0
        }
        It 'brings back a failure that came after the last save' {
            $pc = Get-HealthyPc
            $pc.LapsLog.Value = @(@{ Id = 10028; When = $script:Now.AddHours(-1) }, @{ Id = 10029; When = $script:Now.AddDays(-2) })
            Get-Text $pc | Should -BeLike '*could*be saved'
        }
        It 'says the log may need an administrator when it looks empty' {
            $pc = Get-HealthyPc
            $pc.Admin = $false
            $pc.LapsLog.Value = @()
            (Get-Diagnosis -Pc $pc -Now $script:Now).Unseen.Name | Should -Contain 'What LAPS did'
        }
    }

    Context 'reading Windows' {
        BeforeAll {
            # Stand-ins for the Windows-only commands.
            function dsregcmd.exe { '  AzureAdJoined : YES'; '     AzureAdPrt : NO'; '     TenantName : Secret Co'; ' DeviceAuthStatus : SUCCESS' }
            function Get-WinEvent { [CmdletBinding()] param($FilterHashtable, $MaxEvents) }
        }
        It 'takes only the join answers it needs, and no tenant name' {
            $state = Get-JoinState
            $state.AzureAdJoined | Should -Be 'YES'
            $state.AzureAdPrt | Should -Be 'NO'
            $state.DeviceAuthStatus | Should -Be 'SUCCESS'
            $state.Values | Should -Not -Contain 'Secret Co'
        }
        It 'keeps going when one read fails, and says why' {
            $part = Read-Part { throw 'Access is denied.' }
            $part.Ok | Should -BeFalse
            $part.Problem | Should -Be 'Windows wants an administrator for this'
        }
        It 'treats an empty log as empty' {
            Mock Get-WinEvent { Write-Error -Message 'none' -ErrorId 'NoMatchingEventsFound' -ErrorAction Stop }
            Read-Log -Name x -Id 1 -Since $script:Now | Should -BeNullOrEmpty
        }
        It 'does not treat a locked log as empty' {
            Mock Get-WinEvent { throw 'Attempted to perform an unauthorized operation.' }
            { Read-Log -Name x -Id 1 -Since $script:Now } | Should -Throw
        }
        It 'treats a missing key as nothing, and a locked one as a failure' {
            Mock Get-ItemProperty { Write-Error -Message 'no' -Category ObjectNotFound -ErrorAction Stop }
            Read-Key 'A' | Should -BeNullOrEmpty
            Mock Get-ItemProperty { Write-Error -Message 'no' -Category PermissionDenied -ErrorAction Stop }
            { Read-Key 'A' } | Should -Throw
        }
        It 'counts only settings a manager set' {
            Mock Read-SubKey { [pscustomobject]@{ PSChildName = 'Experience' } }
            Mock Read-Key { [pscustomobject]@{ AllowX = 1; AllowX_ProviderSet = 1; AllowX_WinningProvider = 'guid'; Leftover = 0 } }
            $list = Get-SettingList 'device'
            $list.Count | Should -Be 1
            $list['Experience/AllowX'] | Should -Be '1'
        }
        It 'reads the newest revision of each app, with its name' {
            $user = '00000000-0000-0000-0000-000000000000'; $id = 'aaaaaaaa-0000-4000-8000-00000000000a'
            Mock Get-AppName { @{ $id = 'Van Route Planner' } }
            Mock Read-SubKey { if ($Path -like '*Win32Apps') { 'Reporting', $user | ForEach-Object { [pscustomobject]@{ PSChildName = $_ } } } else { "${id}_1", "${id}_2", 'GRS' | ForEach-Object { [pscustomobject]@{ PSChildName = $_ } } } }
            Mock Read-Key {
                if ($Path -like '*EnforcementStateMessage') { [pscustomobject]@{ EnforcementStateMessage = if ($Path -like '*_2\*') { '{"EnforcementState":5000,"ErrorCode":-2016345060}' } else { '{"EnforcementState":1000,"ErrorCode":0}' } } }
                else { [pscustomobject]@{ ComplianceStateMessage = '{"Applicability":0,"ComplianceState":2}' } }
            }
            $apps = @(Get-AppList)
            $apps.Count | Should -Be 1
            $apps[0].Name | Should -Be 'Van Route Planner'
            Get-AppProblem $apps[0] | Should -Be 'NotFound'
        }
        It 'reads a whole PC, start to finish' {
            # Every Windows command is a stand-in, so this checks the joins between the parts, not Windows itself.
            function Get-CimInstance { [CmdletBinding()] param($ClassName) [pscustomobject]@{ UserName = 'CO\me'; Manufacturer = 'Contoso'; Model = 'Laptop' } }
            function Get-Service { [CmdletBinding()] param($Name) [pscustomobject]@{ Status = 'Running' } }
            $was = $env:OS, $env:ProgramData, ${env:ProgramFiles(x86)}
            try {
                $env:OS = 'Windows_NT'; $env:ProgramData = "$TestDrive"; ${env:ProgramFiles(x86)} = "$TestDrive"
                Mock Get-Me { @{ Name = 'CO\me'; Sid = 'S-1-5-21-1'; Admin = $false } }
                Mock Read-SubKey { if ($Path -like '*Enrollments') { [pscustomobject]@{ PSChildName = 'one' } } }
                Mock Read-Key {
                    if ($Path -like '*Enrollments*') { [pscustomobject]@{ ProviderID = 'MS DM Server' } }
                    elseif ($Path -like '*Windows NT*') { [pscustomobject]@{ EditionID = 'Professional'; DisplayVersion = '24H2'; CurrentBuild = '26100'; UBR = 1 } }
                    elseif ($Path -eq 'SOFTWARE\Microsoft\Policies\LAPS') { [pscustomobject]@{ BackupDirectory = 1 } }
                }
                $pc = Get-PcEvidence -Now $script:Now
            }
            finally { $env:OS, $env:ProgramData, ${env:ProgramFiles(x86)} = $was }

            foreach ($part in $pc.Keys | Where-Object { $_ -ne 'Admin' }) { $pc[$part].Problem | Should -BeNullOrEmpty -Because $part }
            $result = Get-Diagnosis -Pc $pc -Now $script:Now
            $result.Findings.Text | Should -Contain 'The LAPS policy landed, but I see no password saved yet'
            $result.Unseen.Name | Should -Contain 'What LAPS did'
            $result.Unseen.Name | Should -Contain 'The last check-in'
            $result.Unseen.Name | Should -Not -Contain 'Settings for the person'
        }
        It 'finds app names in the log, escaped or not' {
            $env:ProgramData = $TestDrive
            $folder = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'Microsoft\IntuneManagementExtension\Logs') -Force
            Mock Test-Path { $true }
            Mock Get-Content { '{"Id":"AAAAAAAA-0000-4000-8000-00000000000a","Name":"One"} {\"Id\":\"bbbbbbbb-0000-4000-8000-00000000000b\",\"Name\":\"Two\"}' }
            $names = Get-AppName
            $names['aaaaaaaa-0000-4000-8000-00000000000a'] | Should -Be 'One'
            $names['bbbbbbbb-0000-4000-8000-00000000000b'] | Should -Be 'Two'
        }
    }

    Context 'the page and the screen' {
        It 'keeps names off the screen' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            foreach ($name in 'DEMO-LT-07', 'Van Route Planner', 'Timesheet', 'Spotlight', 'ConfigureDeadline') { $screen | Should -Not -Match $name }
            Get-Content -LiteralPath $out -Raw | Should -Match 'Van Route Planner'
        }
        It 'prints what to do, so nobody has to open the page to get an answer' {
            $screen = (& $script:ScriptPath -Demo -Setting AllowWindowsSpotlight -OutFile (Join-Path $TestDrive 'asked.html')) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match 'not for this Windows edition'
            $screen | Should -Match 'only works for a person'
        }
        It 'does not overwrite a page unless told to' {
            $out = Join-Path $TestDrive 'there.html'
            Set-Content -LiteralPath $out -Value 'mine'
            { & $script:ScriptPath -Demo -OutFile $out } | Should -Throw '*already there*'
            Get-Content -LiteralPath $out | Should -Be 'mine'
        }
        It 'makes names safe for a web page' {
            $pc = Get-HealthyPc
            $pc.Apps.Value = @(New-App 5000 1603 -Name '<script>alert(1)</script>')
            $page = ConvertTo-Page -Pc $pc -Diagnosis (Get-Diagnosis -Pc $pc -Now $script:Now) -Now $script:Now
            $page | Should -Not -Match '<script'
        }
        It 'loads nothing from the internet' {
            $page = ConvertTo-Page -Pc (Get-HealthyPc) -Diagnosis (Get-Diagnosis -Pc (Get-HealthyPc) -Now $script:Now) -Now $script:Now
            $page | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
        }
    }

    Context 'read-only' {
        BeforeAll {
            $script:Rules = @{
                AlsoAllowed = 'Get-ItemProperty', 'Get-ChildItem', 'Get-Item', 'Get-Content', 'Get-WinEvent', 'Get-CimInstance', 'Get-Service'
                AlsoTypes   = 'Environment', 'Security.Principal.WindowsIdentity', 'Security.Principal.WindowsPrincipal', 'Security.Principal.WindowsBuiltInRole'
                AlsoMethods = 'GetCurrent', 'IsInRole'
                Exactly     = 'dsregcmd.exe /status'
            }
        }
        It 'uses only what is on the allowed list' {
            Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty
        }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'dsregcmd.exe /leave' }, @{ Bad = 'Set-ItemProperty -Path HKLM:\x -Name y -Value 1' }, @{ Bad = 'Restart-Service IntuneManagementExtension' }
            @{ Bad = 'Invoke-RestMethod https://example.com' }, @{ Bad = '$s.Delete()' }, @{ Bad = '& $anything' }, @{ Bad = '"x" > file.txt' }
            @{ Bad = '$service.StartType = 4' }, @{ Bad = 'Invoke-CimMethod -ClassName Win32_Process' }
        ) {
            Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty
        }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
