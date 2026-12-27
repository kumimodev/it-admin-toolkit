# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'teams-check' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/teams-check/scripts/teams-check.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        function New-Pc {
            # A healthy PC: new Teams only, WebView2, the add-in loading in classic Outlook.
            param([hashtable] $Teams = @{ New = '25335.1'; Classic = $false; Running = $true }, $WebView2 = '143.0', [hashtable] $Addin = @{ Outlook = $true; LoadBehavior = 3; Versions = @('1.25.1'); Policy = $null }, $Cache = [long] 300MB, $Build = 26100)
            @{ Teams = New-Part $Teams; WebView2 = New-Part $WebView2; Addin = New-Part $Addin; Cache = New-Part $Cache; Build = New-Part $Build }
        }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now }
    }

    It 'finds nothing on a healthy PC' {
        $result = Get-Answer (New-Pc)
        $result.Findings | Should -BeNullOrEmpty
        $result.Fine | Should -Contain 'The Teams Meeting add-in is set to load in Outlook.'
        ($result.Facts | Where-Object Name -EQ 'Teams Meeting add-in').Note | Should -Be 'version 1.25.1, LoadBehavior 3, loads when Outlook starts'
    }
    It 'says when only classic Teams is left, or no Teams at all' {
        (Get-Answer (New-Pc -Teams @{ New = $null; Classic = $true; Running = $false })).Findings[0].Text | Should -Be 'Only classic Teams is on this PC, and it''s no longer available'
        (Get-Answer (New-Pc -Teams @{ New = $null; Classic = $false; Running = $false })).Findings[0].Text | Should -Be 'The Teams app isn''t installed for this person'
    }
    It 'flags classic Teams left next to the new one' {
        (Get-Answer (New-Pc -Teams @{ New = '25335.1'; Classic = $true; Running = $true })).Findings[0].Rank | Should -Be 30
    }
    It 'says when WebView2 is missing' {
        (Get-Answer (New-Pc -WebView2 $null)).Findings[0].Text | Should -Be 'The WebView2 Runtime isn''t installed'
    }
    It 'spots the add-in Outlook turned off' {
        $finding = (Get-Answer (New-Pc -Addin @{ Outlook = $true; LoadBehavior = 2; Versions = @('1.25.1'); Policy = $null })).Findings[0]
        $finding.Text | Should -Be 'Outlook has the Teams Meeting add-in turned off (LoadBehavior 2)'
        $finding.Do[0] | Should -Match 'COM Add-ins'
    }
    It 'tells a missing add-in from one Outlook does not know' {
        (Get-Answer (New-Pc -Addin @{ Outlook = $true; LoadBehavior = $null; Versions = @(); Policy = $null })).Findings[0].Text | Should -Match 'add-in isn''t installed$'
        (Get-Answer (New-Pc -Addin @{ Outlook = $true; LoadBehavior = $null; Versions = @('1.0.1'); Policy = $null })).Findings[0].Text | Should -Match 'isn''t set up in Outlook$'
    }
    It 'leaves the add-in alone without classic Outlook' {
        (Get-Answer (New-Pc -Addin @{ Outlook = $false; LoadBehavior = $null; Versions = @(); Policy = $null })).Findings | Should -BeNullOrEmpty
    }
    It 'flags the policy that denies add-ins, but not other values' {
        (Get-Answer (New-Pc -Addin @{ Outlook = $true; LoadBehavior = 3; Versions = @('1.0.1'); Policy = 0 })).Findings[0].Rank | Should -Be 25
        (Get-Answer (New-Pc -Addin @{ Outlook = $true; LoadBehavior = 3; Versions = @('1.0.1'); Policy = 2 })).Findings | Should -BeNullOrEmpty
    }
    It 'picks the newest add-in version by number, not by text' {
        Get-NewestVersion @('1.9.1', '1.10.0', 'junk') | Should -Be '1.10.0'
        Get-NewestVersion @() | Should -BeNullOrEmpty
    }
    It 'flags an old Windows build and a big cache' {
        (Get-Answer (New-Pc -Build 18363)).Findings[0].Text | Should -Be 'Windows is too old for Teams: build 18363'
        (Get-Answer (New-Pc -Cache ([long] 2.5GB))).Findings[0].Text | Should -Be 'The Teams cache has grown to 2.5 GB'
    }
    It 'puts the demo steps in order' {
        ((Get-Answer (Get-DemoFacts -Now $script:Now)).Findings | ForEach-Object Rank) -join ',' | Should -Be '20,30,45'
    }
    It 'says what it could not check' {
        $pc = New-Pc; $pc['Teams'] = @{ Ok = $false; Value = $null; Problem = 'nope' }
        (Get-Answer $pc).Unseen.Name | Should -Contain 'Teams'
    }

    Context 'the page and the screen' {
        It 'runs the demo' {
            $screen = (& $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'demo.html')) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match 'LoadBehavior 2'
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
            ConvertTo-Page -Result (Get-Answer (New-Pc -Teams @{ New = '<script>x</script>'; Classic = $false; Running = $true })) -Now $script:Now | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
        }
        It 'does not overwrite a page unless told to' {
            $out = Join-Path $TestDrive 'there.html'; Set-Content -LiteralPath $out -Value 'mine'
            { & $script:ScriptPath -Demo -OutFile $out } | Should -Throw '*already there*'
        }
    }

    Context 'read-only' {
        BeforeAll {
            $script:Rules = @{
                AlsoAllowed = 'Get-AppxPackage', 'Get-ItemProperty', 'Get-ChildItem', 'Get-Process', 'Measure-Object'
                AlsoTypes   = 'double', 'long', 'version'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'regsvr32.exe /n /i:user Microsoft.Teams.AddinLoader.dll' }
            @{ Bad = 'Remove-Item -LiteralPath $cache -Recurse -Force' }
            @{ Bad = 'Remove-AppxPackage -Package MSTeams' }
            @{ Bad = 'Reset-AppxPackage -Package MSTeams' }
            @{ Bad = 'Stop-Process -Name ms-teams' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
