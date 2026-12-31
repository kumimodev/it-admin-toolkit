# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'office-check' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/office-check/scripts/office-check.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 12, 1, 9, 0, 0)
        function New-Office { param([string] $Products = 'O365ProPlusRetail', [string] $Msi = '', [bool] $UpdatesOn = $true) [pscustomobject]@{ Version = '16.0.1'; Platform = 'x64'; Products = $Products; Channel = 'http://officecdn.microsoft.com/pr/492350f6-3a01-4f97-b9c0-c7c6ddf67d60'; UpdatesOn = $UpdatesOn; Msi = $Msi } }
        function New-AddIn { param([string] $Name, [int] $Load = 3, [bool] $Mine = $false) [pscustomobject]@{ Id = $Name; Name = $Name; LoadBehavior = $Load; Mine = $Mine } }
        function New-File { param([string] $Name, [double] $Gb) [pscustomobject]@{ Name = $Name; Kind = ($Name -split '\.')[-1].ToUpperInvariant(); Bytes = [long] ($Gb * 1GB); Changed = $script:Now } }
        function New-Pc {
            # A tidy made-up PC: Microsoft 365 Apps, one small OST, two add-ins.
            $pc = Get-DemoFacts -Now $script:Now
            $pc['Office'] = New-Part (New-Office)
            $pc['AddIns'] = New-Part @((New-AddIn 'Teams'), (New-AddIn 'OneNote'))
            $pc['Files'] = New-Part @(New-File 'someone@contoso.com.ost' 5)
            $pc['Accounts'] = New-Part @('someone@contoso.com')
            $pc
        }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now }
    }

    It 'finds nothing on a tidy PC, and names the channel' {
        $result = Get-Answer (New-Pc)
        $result.Findings | Should -BeNullOrEmpty
        ($result.Facts | Where-Object Name -EQ 'Update channel').Note | Should -Be 'Current Channel'
        ($result.Facts | Where-Object Name -EQ 'Office').Note | Should -Match 'Microsoft 365 Apps for enterprise'
    }
    It 'flags Office <Year> as out of support' -ForEach @(
        @{ Year = '2016'; Products = 'ProPlus2016Retail'; Msi = '' }
        @{ Year = '2019'; Products = 'ProPlus2019Volume'; Msi = '' }
        @{ Year = '2021'; Products = 'ProPlus2021Volume'; Msi = '' }
        @{ Year = '2013'; Products = ''; Msi = 'Microsoft Office Professional Plus 2013' }
    ) {
        $pc = New-Pc; $pc['Office'] = New-Part (New-Office -Products $Products -Msi $Msi)
        (Get-Answer $pc).Findings[0].Text | Should -Match "Office $Year is no longer supported"
    }
    It 'leaves Office LTSC 2024 alone' {
        $pc = New-Pc; $pc['Office'] = New-Part (New-Office -Products 'ProPlus2024Volume')
        (Get-Answer $pc).Findings | Should -BeNullOrEmpty
    }
    It 'warns when a data file is nearly full, against the limit that is set' {
        $pc = New-Pc; $pc['Files'] = New-Part @(New-File 'a.ost' 19); $pc['LimitMb'] = New-Part 20480
        $finding = (Get-Answer $pc).Findings[0]
        $finding.Text | Should -Be '1 Outlook data file is nearly full: OST 19 GB, 95%'
        $finding.Text | Should -Not -Match 'a\.ost'
    }
    It 'finds add-ins Outlook turned off after an error, but only the person''s own' {
        $pc = New-Pc; $pc['AddIns'] = New-Part @((New-AddIn 'Broken' 2 $true), (New-AddIn 'Off by design' 2 $false))
        $finding = (Get-Answer $pc).Findings[0]
        $finding.Text | Should -Be 'Outlook stopped loading 1 add-in after an error'
        $finding.Items[0].Name | Should -Be 'Broken'
    }
    It 'flags updates turned off, unless a policy runs them' {
        $pc = New-Pc; $pc['Office'] = New-Part (New-Office -UpdatesOn $false)
        (Get-Answer $pc).Findings.Text | Should -Contain 'Office updates are turned off'
        $pc['Policy'] = New-Part 'MonthlyEnterprise'
        (Get-Answer $pc).Findings | Should -BeNullOrEmpty
    }
    It 'points out PST files kept only on this PC' {
        $pc = New-Pc; $pc['Files'] = New-Part @((New-File 'a.ost' 5), (New-File 'Old mail.pst' 3))
        (Get-Answer $pc).Findings.Text | Should -Contain '1 PST file with 3 GB of mail, stored only on this PC'
    }
    It 'notices many add-ins loading at start' {
        $pc = New-Pc; $pc['AddIns'] = New-Part @(1..6 | ForEach-Object { New-AddIn "A$_" })
        (Get-Answer $pc).Findings.Text | Should -Contain '6 add-ins load every time Outlook starts'
    }
    It 'says when Office is not installed' {
        $pc = New-Pc; $pc['Office'] = New-Part $null
        ($pc | ForEach-Object { (Get-Answer $_).Facts } | Where-Object Name -EQ 'Office').Note | Should -Be 'not found on this PC'
    }
    It 'keeps email addresses and file names off the screen text' {
        $result = Get-Answer (Get-DemoFacts -Now $script:Now)
        ($result.Findings.Text + $result.Findings.Do + $result.Facts.Name + $result.Facts.Note) -join ' ' | Should -Not -Match '@|Archive 2019'
        ($result.Named.Note -join ' ') | Should -Match 'mia\.weber@contoso\.com'
    }
    It 'says what it could not read' {
        $pc = New-Pc; $pc['AddIns'] = @{ Ok = $false; Value = $null; Problem = 'Windows wants an administrator for this' }
        (Get-Answer $pc).Unseen.Name | Should -Contain 'AddIns'
    }

    Context 'the page and the screen' {
        It 'shows counts on screen and names in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Not -Match '@'
            Get-Content -LiteralPath $out -Raw | Should -Match 'mia\.weber@contoso\.com'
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
            $pc = New-Pc; $pc['AddIns'] = New-Part @(New-AddIn '<script>x</script>' 2 $true)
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
                AlsoAllowed = 'Get-ItemProperty', 'Get-ChildItem', 'Measure-Object'
                AlsoTypes   = 'double', 'Environment'
                AlsoMethods = 'StartsWith', 'ToUpperInvariant', 'Match', 'Contains', 'GetFolderPath'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Set-ItemProperty HKCU:\SOFTWARE\Microsoft\Office\Outlook\Addins\x -Name LoadBehavior -Value 3' }
            @{ Bad = 'Remove-Item $env:LOCALAPPDATA\Microsoft\Outlook\*.ost' }
            @{ Bad = 'Start-Process outlook.exe' }
            @{ Bad = 'OfficeC2RClient.exe /update user' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
