# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'pc-info' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/pc-info/scripts/pc-info.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        function New-Pc {
            # A healthy made-up PC. Pass a hashtable to change parts of it.
            param([hashtable] $Change = @{})
            $pc = Get-DemoFacts -Now $script:Now
            $pc['Disks'] = @{ Ok = $true; Value = @([pscustomobject]@{ DeviceID = 'C:'; Size = 500GB; FreeSpace = 200GB }) }
            $pc['Windows'].Value['LastBoot'] = $script:Now.AddDays(-1)
            $pc['Updates'] = @{ Ok = $true; Value = @([pscustomobject]@{ HotFixID = 'KB1'; InstalledOn = $script:Now.AddDays(-10) }) }
            $pc['Battery'] = @{ Ok = $true; Value = @{ Design = 50000; Full = 45000 } }
            $pc['Bios'].Value.ReleaseDate = $script:Now.AddDays(-200)
            $pc['BitLocker'] = @{ Ok = $true; Value = [pscustomobject]@{ DriveLetter = 'C:'; ProtectionStatus = 1 } }
            foreach ($key in $Change.Keys) { $pc[$key] = $Change[$key] }
            $pc
        }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now }
        function Get-Fact { param($Result, [string] $Name) ($Result.Facts | Where-Object { $_.Name -eq $Name }).Note }
    }

    Context 'the facts' {
        It 'shows the serial number, model, BIOS and Windows' {
            $result = Get-Answer (New-Pc)
            Get-Fact $result 'Serial number' | Should -Be 'PF3K9XQ2'
            Get-Fact $result 'Maker and model' | Should -Be 'Contoso Computers Notebook 14 G7'
            Get-Fact $result 'BIOS' | Should -BeLike 'N2CET61W (1.44), dated *'
            Get-Fact $result 'Windows' | Should -Be 'Microsoft Windows 11 Pro 24H2, build 26100.4061'
        }
        It 'says when the maker left the serial number blank' {
            $pc = New-Pc; $pc.Bios.Value.SerialNumber = ''
            Get-Fact (Get-Answer $pc) 'Serial number' | Should -Be 'Not set by the maker'
        }
        It 'names the join type: <Want>' -ForEach @(
            @{ Aad = 'YES'; Dom = 'YES'; Want = 'Entra and on-site Active Directory (hybrid)' }
            @{ Aad = 'YES'; Dom = 'NO'; Want = 'Microsoft Entra' }
            @{ Aad = 'NO'; Dom = 'YES'; Want = 'On-site Active Directory only' }
            @{ Aad = 'NO'; Dom = 'NO'; Want = 'Not joined to anything' }
        ) {
            $pc = New-Pc @{ Join = @{ Ok = $true; Value = @{ AzureAdJoined = $Aad; DomainJoined = $Dom; WorkplaceJoined = 'NO' } } }
            Get-Fact (Get-Answer $pc) 'Joined to' | Should -Be $Want
        }
        It 'finds nothing wrong with a healthy PC' {
            (Get-Answer (New-Pc)).Findings | Should -BeNullOrEmpty
        }
    }

    Context 'what is worth fixing' {
        It 'warns when the disk is nearly full' {
            $pc = New-Pc @{ Disks = @{ Ok = $true; Value = @([pscustomobject]@{ DeviceID = 'C:'; Size = 500GB; FreeSpace = 12GB }) } }
            (Get-Answer $pc).Findings[0].Text | Should -BeLike 'Drive C: is nearly full*'
        }
        It 'warns when a restart is waiting, before anything about uptime' {
            $pc = New-Pc @{ Restart = @{ Ok = $true; Value = $true } }
            $pc.Windows.Value['LastBoot'] = $script:Now.AddDays(-30)
            $texts = (Get-Answer $pc).Findings.Text
            $texts | Should -Contain 'A restart is waiting, to finish installing updates'
            $texts | Where-Object { $_ -like "*hasn't restarted*" } | Should -BeNullOrEmpty
        }
        It 'warns after <Days> days without a restart: <Warn>' -ForEach @(@{ Days = 13; Warn = $false }, @{ Days = 14; Warn = $true }) {
            $pc = New-Pc; $pc.Windows.Value['LastBoot'] = $script:Now.AddDays(-$Days)
            [bool] ((Get-Answer $pc).Findings.Text -like "*hasn't restarted*") | Should -Be $Warn
        }
        It 'warns about Windows 10' {
            $pc = New-Pc; $pc.Windows.Value['Caption'] = 'Microsoft Windows 10 Pro'
            (Get-Answer $pc).Findings.Text | Should -Contain 'It runs Windows 10, which Microsoft stopped supporting on 14 October 2025'
            $pc = New-Pc; $pc.Windows.Value['Caption'] = 'Microsoft Windows 10 Enterprise LTSC'
            $result = Get-Answer $pc
            $result.Findings.Text | Should -Not -Contain 'It runs Windows 10, which Microsoft stopped supporting on 14 October 2025'
            $result.Fine | Should -Contain 'It runs Microsoft Windows 10 Enterprise LTSC. LTSC editions have their own support dates, on Microsoft''s lifecycle pages.'
        }
        It 'warns when BitLocker is off, and says so when it could not look' {
            (Get-Answer (New-Pc @{ BitLocker = @{ Ok = $true; Value = [pscustomobject]@{ DriveLetter = 'C:'; ProtectionStatus = 0 } } })).Findings.Text | Should -Contain "BitLocker isn't protecting the Windows drive"
            $result = Get-Answer (New-Pc @{ BitLocker = @{ Ok = $false; Value = $null; Problem = 'Windows wants an administrator for this' } })
            $result.Findings | Should -BeNullOrEmpty
            $result.Unseen.Name | Should -Contain 'BitLocker'
        }
        It 'warns about Secure Boot: <State>' -ForEach @(@{ State = 'Off' }, @{ State = 'NoUefi' }) {
            (Get-Answer (New-Pc @{ SecureBoot = @{ Ok = $true; Value = $State } })).Findings.Count | Should -Be 1
        }
        It 'warns about an old TPM' {
            $pc = New-Pc @{ Tpm = @{ Ok = $true; Value = [pscustomobject]@{ IsEnabled_InitialValue = $true; IsActivated_InitialValue = $true; SpecVersion = '1.2, 2, 3' } } }
            (Get-Answer $pc).Findings.Text | Should -Contain 'The TPM is version 1.2'
        }
        It 'warns about a worn battery, and leaves out PCs with none' {
            (Get-Answer (New-Pc @{ Battery = @{ Ok = $true; Value = @{ Design = 50000; Full = 25000 } } })).Findings.Text | Should -Contain 'The battery only holds 50% of what it did when new'
            $result = Get-Answer (New-Pc @{ Battery = @{ Ok = $true; Value = $null } })
            Get-Fact $result 'Battery' | Should -BeNullOrEmpty
            $result.Findings | Should -BeNullOrEmpty
        }
        It 'warns when updates stopped' {
            (Get-Answer (New-Pc @{ Updates = @{ Ok = $true; Value = @([pscustomobject]@{ HotFixID = 'KB1'; InstalledOn = '3/1/2026' }) } })).Findings.Text | Should -Contain 'The last Windows update was 92 days ago'
        }
        It 'puts the most urgent first' {
            $pc = New-Pc @{ Disks = @{ Ok = $true; Value = @([pscustomobject]@{ DeviceID = 'C:'; Size = 500GB; FreeSpace = 1GB }) }; SecureBoot = @{ Ok = $true; Value = 'Off' } }
            (Get-Answer $pc).Findings[0].Text | Should -BeLike 'Drive C:*'
        }
    }

    Context 'the page and the screen' {
        It 'shows the facts on screen and in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match 'Serial number\s+PF3K9XQ2'
            Get-Content -LiteralPath $out -Raw | Should -Match '<th>Serial number</th><td>PF3K9XQ2</td>'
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
        It 'makes odd values safe and loads nothing from the internet' {
            $pc = New-Pc; $pc.Bios.Value.SerialNumber = '<script>x</script>'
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
                AlsoAllowed = 'Get-CimInstance', 'Get-ItemProperty'
                AlsoTypes   = 'double'
                Exactly     = 'dsregcmd.exe /status'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Invoke-CimMethod -ClassName Win32_OperatingSystem -MethodName Reboot' }
            @{ Bad = 'Set-ItemProperty -Path HKLM:\x -Name y -Value 1' }
            @{ Bad = 'Restart-Computer' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'never reads who is signed in' { $script:Code | Should -Not -Match 'UserName|USERNAME|whoami' }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
