# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'crash-check' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/crash-check/scripts/crash-check.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        function New-Pc {
            # A calm made-up PC with nothing in its logs.
            $pc = Get-DemoFacts -Now $script:Now
            foreach ($part in 'Restarts', 'Hardware', 'AppCrash', 'AppHang', 'Dumps') { $pc[$part] = New-Part @() }
            $pc
        }
        function New-Restart { param([int] $DaysAgo, [string] $Code = '', [bool] $Sleeping = $false) [pscustomobject]@{ Date = $script:Now.AddDays(-$DaysAgo); Code = $Code; Sleeping = $Sleeping } }
        function New-App { param([string] $App, [int] $DaysAgo = 1) [pscustomobject]@{ Date = $script:Now.AddDays(-$DaysAgo); App = $App } }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now -Days 30 }
    }

    It 'finds nothing on a calm PC' {
        $result = Get-Answer (New-Pc)
        $result.Findings | Should -BeNullOrEmpty
        $result.Fine | Should -Contain 'No blue screens in the last 30 days.'
    }
    It 'names a blue screen and says what it usually means' {
        $pc = New-Pc; $pc['Restarts'] = New-Part @((New-Restart 2 '0x00000116'), (New-Restart 5 '0x00000116'))
        $finding = (Get-Answer $pc).Findings[0]
        $finding.Text | Should -Be '2 blue screens in the last 30 days'
        $finding.Items[0].Name | Should -Be '0x00000116 VIDEO_TDR_FAILURE'
        $finding.Do[0] | Should -Match 'graphics driver'
        $finding.Do[-1] | Should -Match 'latest Windows updates'
    }
    It 'handles a stop code that is not on the list' {
        $pc = New-Pc; $pc['Restarts'] = New-Part @(New-Restart 2 '0x00000BAD')
        $finding = (Get-Answer $pc).Findings[0]
        $finding.Items[0].Note | Should -Match 'look it up'
        @($finding.Do).Count | Should -Be 1
    }
    It 'tells a sudden power-off apart from a blue screen' {
        $pc = New-Pc; $pc['Restarts'] = New-Part @((New-Restart 2), (New-Restart 3 '' $true))
        $result = Get-Answer $pc
        $result.Findings.Text | Should -Be @('The PC turned off or restarted without warning 2 times')
        $result.Findings[0].Why | Should -Match '1 happened while it was asleep'
        $result.Fine | Should -Contain 'No blue screens in the last 30 days.'
    }
    It 'flags hardware errors' {
        $pc = New-Pc; $pc['Hardware'] = New-Part @([pscustomobject]@{ Date = $script:Now; Id = 17 })
        (Get-Answer $pc).Findings.Text | Should -Be @('Windows recorded 1 hardware error in the last 30 days')
    }
    It 'finds an app that keeps crashing, with its plain name, but not one-offs' {
        $pc = New-Pc; $pc['AppCrash'] = New-Part @((New-App 'OUTLOOK.EXE'), (New-App 'OUTLOOK.EXE' 2), (New-App 'OUTLOOK.EXE' 3), (New-App 'notepad.exe'))
        $finding = (Get-Answer $pc).Findings[0]
        $finding.Text | Should -Be '1 app keeps crashing'
        @($finding.Items).Count | Should -Be 1
        $finding.Items[0].Name | Should -Be 'Outlook (OUTLOOK.EXE)'
    }
    It 'finds apps that keep freezing' {
        $pc = New-Pc; $pc['AppHang'] = New-Part @((New-App 'EXCEL.EXE'), (New-App 'EXCEL.EXE'), (New-App 'EXCEL.EXE'), (New-App 'Teams.exe'), (New-App 'Teams.exe'), (New-App 'Teams.exe'))
        (Get-Answer $pc).Findings[0].Text | Should -Be '2 apps keep freezing (not responding)'
    }
    It 'puts the most serious first' {
        $pc = New-Pc
        $pc['Restarts'] = New-Part @((New-Restart 1), (New-Restart 2 '0x0000000A'))
        $pc['Hardware'] = New-Part @([pscustomobject]@{ Date = $script:Now; Id = 19 })
        $pc['AppCrash'] = New-Part @((New-App 'a.exe'), (New-App 'a.exe'), (New-App 'a.exe'))
        ((Get-Answer $pc).Findings | ForEach-Object Rank) -join ',' | Should -Be '10,15,20,30'
    }
    It 'says what it could not read' {
        $pc = New-Pc; $pc['Restarts'] = @{ Ok = $false; Value = $null; Problem = 'Windows wants an administrator for this' }
        $result = Get-Answer $pc
        $result.Unseen.Name | Should -Contain 'Restarts'
        $result.Fine | Should -Not -Contain 'No blue screens in the last 30 days.'
    }
    It 'only uses advice that exists' {
        foreach ($code in $script:StopCodes.Keys) { $script:CrashSteps.ContainsKey($script:StopCodes[$code].Kind) | Should -BeTrue -Because $code }
    }

    Context 'the page and the screen' {
        It 'runs the demo' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match 'VIDEO_TDR_FAILURE'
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
            $pc = New-Pc; $pc['AppCrash'] = New-Part @((New-App '<script>x</script>'), (New-App '<script>x</script>'), (New-App '<script>x</script>'))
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
                AlsoAllowed = 'Get-CimInstance', 'Get-WinEvent', 'Get-ChildItem'
                AlsoTypes   = 'ValidateRange', 'xml', 'double'
                AlsoMethods = 'ToXml', 'Contains'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Clear-EventLog -LogName System' }
            @{ Bad = 'wevtutil.exe cl System' }
            @{ Bad = 'Remove-Item C:\Windows\Minidump\*' }
            @{ Bad = '[System.Diagnostics.Eventing.Reader.EventLogSession]::GlobalSession.ClearLog("System")' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
