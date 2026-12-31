# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'update-check' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/update-check/scripts/update-check.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        $script:Cu = '2026-06 Cumulative Update for Windows 11, version 24H2 for x64-based Systems (KB5060000)'
        function New-Pc {
            # A healthy made-up PC: last month's update went in a week ago.
            param([object[]] $History = @(New-Entry $script:Now.AddDays(-7) $script:Cu 2))
            $pc = Get-DemoFacts -Now $script:Now
            $pc['History'] = New-Part $History
            $pc['Restart'] = New-Part $false
            $pc['Disk'] = New-Part ([pscustomobject]@{ DeviceID = 'C:'; Size = 500GB; FreeSpace = 200GB })
            $pc
        }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now -Days 30 }
    }

    It 'finds nothing on a healthy PC' {
        (Get-Answer (New-Pc)).Findings | Should -BeNullOrEmpty
    }
    It 'explains a failed update in plain words' {
        $finding = (Get-Answer (New-Pc -History @((New-Entry $script:Now.AddDays(-1) $script:Cu 4 '0x800F081F'), (New-Entry $script:Now.AddDays(-7) 'old one Cumulative Update for Windows 11' 2)))).Findings[0]
        $finding.Text | Should -Be '1 update failed to install in the last 30 days'
        $finding.Items[0].Note | Should -Match '0x800F081F: files Windows needs'
        $finding.Do | Should -Match 'RestoreHealth'
    }
    It 'forgets a failure that installed on a later try' {
        $history = @((New-Entry $script:Now.AddDays(-2) $script:Cu 2), (New-Entry $script:Now.AddDays(-3) $script:Cu 4 '0x80072EFD'))
        (Get-Answer (New-Pc -History $history)).Findings | Should -BeNullOrEmpty
    }
    It 'ignores failures older than the window' {
        $history = @((New-Entry $script:Now.AddDays(-7) $script:Cu 2), (New-Entry $script:Now.AddDays(-40) 'something else' 4 '0x80072EFD'))
        (Get-Answer (New-Pc -History $history)).Findings | Should -BeNullOrEmpty
    }
    It 'groups tries of the same update and gives each fix once' {
        $history = @(
            (New-Entry $script:Now.AddDays(-1) $script:Cu 4 '0x80072EFD'), (New-Entry $script:Now.AddDays(-2) $script:Cu 4 '0x80072EFD')
            (New-Entry $script:Now.AddDays(-3) 'Another one' 4 '0x8024402C'), (New-Entry $script:Now.AddDays(-7) 'Old Cumulative Update for Windows 11' 2)
        )
        $finding = (Get-Answer (New-Pc -History $history)).Findings[0]
        $finding.Items[0].Note | Should -Match '^2 tries'
        @($finding.Do).Count | Should -Be 1
    }
    It 'says plainly when a code is not on the list' {
        $finding = (Get-Answer (New-Pc -History @((New-Entry $script:Now.AddDays(-1) $script:Cu 4 '0x8BADF00D'), (New-Entry $script:Now.AddDays(-7) 'x Cumulative Update for Windows 11' 2)))).Findings[0]
        $finding.Items[0].Note | Should -Match 'not on Microsoft'
        $finding.Do[0] | Should -Match '0x8BADF00D'
    }
    It 'counts only the monthly update for the quiet check, not the removal tool' {
        $history = @((New-Entry $script:Now.AddDays(-3) 'Windows Malicious Software Removal Tool x64 - v5.150 (KB890830)' 2), (New-Entry $script:Now.AddDays(-80) $script:Cu 2))
        (Get-Answer (New-Pc -History $history)).Findings.Text | Should -Contain 'No monthly Windows update has installed for 80 days'
    }
    It 'keeps Defender signatures out of the Windows count, and flags old ones' {
        $history = @((New-Entry $script:Now.AddDays(-7) $script:Cu 2), (New-Entry $script:Now.AddDays(-12) 'Security Intelligence Update for Microsoft Defender Antivirus - KB2267602 (Version 1.1)' 2))
        $result = Get-Answer (New-Pc -History $history)
        ($result.Facts | Where-Object Name -EQ 'Last Windows update').Note | Should -Match 'KB5060000'
        $result.Findings.Text | Should -Contain "Microsoft Defender's signatures haven't updated for 12 days"
    }
    It 'spots the service turned off, a waiting restart, a full disk and updates turned off' {
        $pc = New-Pc
        $pc['Service'] = New-Part @([pscustomobject]@{ Name = 'wuauserv'; Status = 'Stopped'; StartType = 'Disabled' })
        $pc['Restart'] = New-Part $true
        $pc['Disk'] = New-Part ([pscustomobject]@{ DeviceID = 'C:'; Size = 500GB; FreeSpace = 4GB })
        $pc['Policy'] = New-Part ([pscustomobject]@{ Server = 'http://wsus01:8530'; NoAutoUpdate = $true; TargetRelease = '24H2'; DeferQuality = 7; DeferFeature = 0 })
        $result = Get-Answer $pc
        (($result.Findings | ForEach-Object Rank) -join ',') | Should -Be '10,20,25,35'
        ($result.Facts | Where-Object Name -EQ 'Updates come from').Note | Should -Match 'WSUS'
        ($result.Facts.Note -join ' ') | Should -Not -Match 'wsus01'
        $result.Named.Note | Should -Contain 'http://wsus01:8530'
    }
    It 'flags Windows 10' {
        $pc = New-Pc; $pc['Windows'] = New-Part ([pscustomobject]@{ Caption = 'Microsoft Windows 10 Pro'; Build = '19045'; Release = '22H2'; Ubr = 6000 })
        (Get-Answer $pc).Findings.Text | Should -Match 'Windows 10'
        $pc['Windows'] = New-Part ([pscustomobject]@{ Caption = 'Microsoft Windows 10 Enterprise LTSC'; Build = '17763'; Release = ''; Ubr = 6000 })
        (Get-Answer $pc).Findings.Text | Should -Not -Match 'Windows 10'
    }
    It 'says when there is no history at all, instead of guessing' {
        (Get-Answer (New-Pc -History @())).Unseen.Note | Should -Match 'no update history'
    }
    It 'says what it could not read' {
        $pc = New-Pc; $pc['History'] = @{ Ok = $false; Value = $null; Problem = 'Windows wants an administrator for this' }
        (Get-Answer $pc).Unseen.Name | Should -Contain 'History'
    }
    It 'shortens long update names' {
        Get-ShortTitle '2026-05 Cumulative Update for Windows 11, version 24H2 for x64-based Systems (KB5058411)' | Should -Be '2026-05 Cumulative Update for Windows 11, version 24H2 (KB5058411)'
    }
    It 'only uses fixes that exist' {
        foreach ($code in $script:UpdateErrors.Keys) { $script:FixSteps.ContainsKey($script:UpdateErrors[$code].Fix) | Should -BeTrue -Because $code }
    }

    Context 'the page and the screen' {
        It 'runs the demo' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match '0x800F0922'
            Test-Path -LiteralPath $out | Should -BeTrue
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
            $pc = New-Pc -History @((New-Entry $script:Now.AddDays(-1) '<script>x</script>' 4 '0x80072EFD'))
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
                AlsoAllowed = 'Get-CimInstance', 'Get-ItemProperty', 'Get-Service'
                AlsoTypes   = 'double', 'ValidateRange'
                AlsoMethods = 'CreateUpdateSearcher', 'GetTotalHistoryCount', 'QueryHistory', 'Min', 'Match', 'Contains'
                Exactly     = 'New-Object -ComObject Microsoft.Update.Session'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = '$searcher.Search("IsInstalled=0")' }
            @{ Bad = '$session.CreateUpdateInstaller().Install()' }
            @{ Bad = 'New-Object -ComObject Microsoft.Update.ServiceManager' }
            @{ Bad = 'Stop-Service wuauserv' }
            @{ Bad = 'Remove-Item C:\Windows\SoftwareDistribution -Recurse' }
            @{ Bad = 'UsoClient.exe StartScan' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
