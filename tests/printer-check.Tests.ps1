# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'printer-check' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/printer-check/scripts/printer-check.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        function New-Pc {
            # A healthy made-up PC with one network printer. Pass a hashtable to change parts of it.
            param([hashtable] $Change = @{})
            $pc = @{
                Spooler  = New-Part ([pscustomobject]@{ Status = 'Running'; StartType = 'Automatic' })
                Printers = New-Part @((New-Printer 'Office' -Default $true -Network $true), (New-Printer 'Microsoft Print to PDF'))
                Jobs     = New-Part @()
                Reach    = New-Part @{ 'Office' = @{ Where = '10.0.0.9'; Answers = $true } }
                Errors   = New-Part @()
                Managed  = New-Part $false
            }
            foreach ($key in $Change.Keys) { $pc[$key] = $Change[$key] }
            $pc
        }
        function New-Job { param($Printer = 'Office', $Id = 1, $Status = '', $Minutes = 1) [pscustomobject]@{ Name = "$Printer, $Id"; JobStatus = $Status; TimeSubmitted = $script:Now.AddMinutes(-$Minutes); TotalPages = 2 } }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now }
    }

    It 'finds nothing wrong with a healthy PC' {
        $result = Get-Answer (New-Pc)
        $result.Findings | Should -BeNullOrEmpty
        ($result.Facts | Where-Object Name -EQ 'Office').Note | Should -Be 'network, Ready, answers at 10.0.0.9'
    }
    It 'puts a stopped spooler first, and treats switched off differently' {
        $result = Get-Answer (New-Pc @{ Spooler = (New-Part ([pscustomobject]@{ Status = 'Stopped'; StartType = 'Automatic' })) })
        $result.Findings[0].Text | Should -Be 'The print spooler isn''t running, so nothing can print'
        $result.Findings[0].Do[0] | Should -BeLike 'Open Services*'
        (Get-Answer (New-Pc @{ Spooler = (New-Part ([pscustomobject]@{ Status = 'Stopped'; StartType = 'Disabled' })) })).Findings[0].Do[0] | Should -BeLike '*Ask your IT team*'
    }
    It 'does not call the printer list empty while the spooler is stopped' {
        $result = Get-Answer (New-Pc @{ Spooler = (New-Part ([pscustomobject]@{ Status = 'Stopped'; StartType = 'Automatic' })); Printers = (New-Part @()); Reach = (New-Part @{}) })
        $result.Findings.Text | Should -Not -Contain 'No real printer is installed, only ones that save a file'
        $result.Unseen.Name | Should -Contain 'Printers'
    }
    It 'says when only file printers are installed' {
        (Get-Answer (New-Pc @{ Printers = (New-Part @(New-Printer 'Microsoft Print to PDF' -Default $true)) })).Findings[0].Text | Should -Be 'No real printer is installed, only ones that save a file'
    }
    It 'warns when the default printer only saves a file' {
        $printers = New-Part @((New-Printer 'Office' -Network $true), (New-Printer 'Microsoft Print to PDF' -Default $true))
        (Get-Answer (New-Pc @{ Printers = $printers })).Findings[0].Text | Should -Be 'The default printer is Microsoft Print to PDF, which only saves a file'
    }
    It 'counts every job in a stuck queue' {
        $jobs = New-Part @((New-Job -Id 1 -Minutes 30), (New-Job -Id 2 -Minutes 2))
        (Get-Answer (New-Pc @{ Jobs = $jobs })).Findings[0].Text | Should -Be '2 print jobs stuck on Office, the oldest from 30 minutes ago'
    }
    It 'counts a job in error as stuck, even a new one' {
        (Get-Answer (New-Pc @{ Jobs = (New-Part @(New-Job -Status 'Error | Printing')) })).Findings[0].Text | Should -BeLike '1 print job stuck on Office*'
    }
    It 'leaves a fresh job alone' {
        $result = Get-Answer (New-Pc @{ Jobs = (New-Part @(New-Job -Minutes 2)) })
        $result.Findings | Should -BeNullOrEmpty
        $result.Fine | Should -Contain '1 job waiting, none stuck.'
    }
    It 'puts a printer that does not answer before its stuck jobs' {
        $result = Get-Answer (New-Pc @{ Jobs = (New-Part @(New-Job -Minutes 30)); Reach = (New-Part @{ 'Office' = @{ Where = '10.0.0.9'; Answers = $false } }) })
        $result.Findings[0].Text | Should -Be 'Office doesn''t answer at 10.0.0.9'
        $result.Findings[1].Text | Should -BeLike '1 print job stuck on Office*'
    }
    It 'reports what the printer says: <Fault>' -ForEach @(
        @{ Fault = 8; Want = 'Office is jammed'; Rank = 35 }
        @{ Fault = 4; Want = 'Office is out of paper'; Rank = 35 }
        @{ Fault = 5; Want = 'Office is low on toner'; Rank = 50 }
    ) {
        $finding = (Get-Answer (New-Pc @{ Printers = (New-Part @(New-Printer 'Office' -Default $true -Fault $Fault)) })).Findings[0]
        $finding.Text | Should -Be $Want
        $finding.Rank | Should -Be $Rank
    }
    It 'spots use printer offline, paused and offline' {
        (Get-Answer (New-Pc @{ Printers = (New-Part @(New-Printer 'Office' -Default $true -Offline $true)) })).Findings[0].Text | Should -Be 'Office is set to Use printer offline'
        (Get-Answer (New-Pc @{ Printers = (New-Part @(New-Printer 'Office' -Default $true -State 8)) })).Findings[0].Text | Should -Be 'Office is paused'
        (Get-Answer (New-Pc @{ Printers = (New-Part @(New-Printer 'Office' -Default $true -State 7)) })).Findings[0].Text | Should -Be 'Windows says Office is offline'
    }
    It 'counts print errors by event number' {
        $errors = New-Part @(1..3 | ForEach-Object { [pscustomobject]@{ Id = 372; TimeCreated = $script:Now } }) + @()
        $finding = (Get-Answer (New-Pc @{ Errors = $errors })).Findings[0]
        $finding.Text | Should -Be '3 print errors in the last 7 days'
        $finding.Items[0].Name | Should -Be 'Event 372'
    }
    It 'says when Windows manages the default printer' {
        ($(Get-Answer (New-Pc @{ Managed = (New-Part $true) })).Facts | Where-Object Name -EQ 'Default printer').Note | Should -Be 'Office. Windows changes it to the last one used.'
    }
    It 'gets no answer from a closed port on this machine' {
        Test-Door -HostName '127.0.0.1' -Port 9 -Wait 1000 | Should -BeFalse
    }

    Context 'the page and the screen' {
        It 'shows what it found on screen and in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match '1\. Office MFP 2F doesn''t answer at 192\.168\.1\.50'
            Get-Content -LiteralPath $out -Raw | Should -Match '3 print jobs stuck on Office MFP 2F'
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
            ConvertTo-Page -Result (Get-Answer (New-Pc @{ Printers = (New-Part @(New-Printer '<script>x</script>' -Default $true)) })) -Now $script:Now | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
        }
        It 'does not overwrite a page unless told to' {
            $out = Join-Path $TestDrive 'there.html'; Set-Content -LiteralPath $out -Value 'mine'
            { & $script:ScriptPath -Demo -OutFile $out } | Should -Throw '*already there*'
        }
    }

    Context 'read-only' {
        BeforeAll {
            $script:Rules = @{
                AlsoAllowed = 'Get-CimInstance', 'Get-ItemProperty', 'Get-Service', 'Get-WinEvent'
                AlsoTypes   = 'System.Net.Sockets.TcpClient'
                AlsoMethods = 'ConnectAsync', 'Wait', 'Dispose', 'TrimStart'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Restart-Service -Name Spooler' }
            @{ Bad = 'Remove-PrintJob -PrinterName Office -ID 1' }
            @{ Bad = 'Get-CimInstance Win32_Printer | Invoke-CimMethod -MethodName CancelAllJobs' }
            @{ Bad = 'Remove-Item C:\Windows\System32\spool\PRINTERS\*' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'never reads document names or who sent a job' { $script:Code | Should -Not -Match '\bDocument\b\s*[,}]|Owner|UserName|NotifyName' }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
