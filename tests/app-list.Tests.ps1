# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'app-list' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/app-list/scripts/app-list.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        function App { param([string] $Name, [string] $Version = '1.0', [int] $DaysAgo = 100) New-App $Name $Version 'Maker' $DaysAgo 1000 $false $script:Now }
        function Get-Answer { param([object[]] $Apps, [string] $Name) Get-Result -Pc @{ Apps = New-Part $Apps } -Now $script:Now -Name $Name }
    }

    It 'finds nothing on a quiet PC' {
        $result = Get-Answer @((App '7-Zip 24.09 (x64)'), (App 'Notepad++'))
        $result.Findings | Should -BeNullOrEmpty
        $result.Fine | Should -Contain 'No well-known remote access tools are installed.'
    }
    It 'flags remote access tools first' {
        $result = Get-Answer @((App 'Notepad++'), (App 'TeamViewer'), (App 'RustDesk'))
        $result.Findings[0].Text | Should -Be '2 remote access tools installed: TeamViewer, RustDesk'
        $result.Findings[0].Link | Should -Match 'cisa\.gov'
    }
    It 'flags <App> as out of support' -ForEach @(
        @{ App = 'Microsoft Office Professional Plus 2016'; Says = '2016' }
        @{ App = 'Microsoft Office LTSC Professional Plus 2021 - en-us'; Says = '2021' }
        @{ App = 'Teams Machine-Wide Installer'; Says = 'classic Teams' }
    ) {
        $finding = (Get-Answer @(App $App)).Findings[0]
        $finding.Text | Should -Be '1 program Microsoft no longer supports'
        $finding.Items[0].Note | Should -Match $Says
    }
    It 'leaves Microsoft 365 Apps and Office 2024 alone' {
        (Get-Answer @((App 'Microsoft 365 Apps for enterprise - en-us'), (App 'Microsoft Office LTSC Professional Plus 2024'))).Findings | Should -BeNullOrEmpty
    }
    It 'lists what changed in the last week, newest first' {
        $finding = (Get-Answer @((App 'Old'), (App 'Week' '1' 7), (App 'Today' '1' 0), (App 'Eight' '1' 8))).Findings[0]
        $finding.Text | Should -Be '2 programs installed or updated in the last 7 days'
        $finding.Items.Name | Should -Be @('Today', 'Week')
    }
    It 'finds a program installed twice, but not runtimes or a 32 and 64-bit pair of one version' {
        $apps = @(
            (App 'Java 8 Update 381 (64-bit)' '8.0.381'), (App 'Java 8 Update 202 (64-bit)' '8.0.202')
            (App 'Microsoft Visual C++ 2015-2022 Redistributable (x64)' '14.1'), (App 'Microsoft Visual C++ 2015-2022 Redistributable (x86)' '14.0')
            (App 'Tool (x64)' '2.0'), (App 'Tool (x86)' '2.0')
        )
        $finding = (Get-Answer $apps).Findings[0]
        $finding.Text | Should -Be '1 program installed more than once, in different versions'
        $finding.Items[0].Note | Should -Be '8.0.381, 8.0.202'
    }
    It 'looks for one program by name' {
        $result = Get-Answer @((App 'Google Chrome' '143.0'), (App 'Zoom')) 'chrome'
        ($result.Facts | Where-Object Name -EQ 'Google Chrome').Note | Should -Match '^version 143\.0'
        (Get-Answer @(App 'Zoom') 'chrome').Facts[-1].Note | Should -Be 'not installed, or not under that name'
    }
    It 'reads the install date the way Windows writes it' {
        ConvertTo-InstallDate '20260514' | Should -Be ([datetime]::new(2026, 5, 14))
        ConvertTo-InstallDate '14/05/2026' | Should -BeNullOrEmpty
        ConvertTo-InstallDate '' | Should -BeNullOrEmpty
    }
    It 'says when the list could not be read' {
        (Get-Result -Pc @{ Apps = @{ Ok = $false; Value = $null; Problem = 'nope' } } -Now $script:Now).Unseen.Name | Should -Contain 'Apps'
    }

    Context 'the page and the screen' {
        It 'runs the demo, and hands back the full list with -PassThru' {
            $result = & $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'demo.html') -PassThru
            @($result.Apps).Count | Should -Be 12
            $result.Findings[0].Text | Should -Match 'AnyDesk'
        }
        It 'fills in every word on the page' {
            & $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'words.html') | Out-Null
            Get-Content -LiteralPath (Join-Path $TestDrive 'words.html') -Raw | Should -Not -Match '\$script:|\$\(|\$[A-Za-z]'
        }
        It 'never says all clear' {
            $page = ConvertTo-Page -Result (Get-Answer @(App 'Notepad++')) -Now $script:Now
            $page | Should -Match 'never looks at'
            $page | Should -Not -Match 'all clear'
        }
        It 'makes odd names safe and loads nothing from the internet' {
            ConvertTo-Page -Result (Get-Answer @(App '<script>x</script> TeamViewer' '1' 1)) -Now $script:Now | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
        }
        It 'does not overwrite a page unless told to' {
            $out = Join-Path $TestDrive 'there.html'; Set-Content -LiteralPath $out -Value 'mine'
            { & $script:ScriptPath -Demo -OutFile $out } | Should -Throw '*already there*'
        }
    }

    Context 'read-only' {
        BeforeAll {
            $script:Rules = @{
                AlsoAllowed = 'Get-ItemProperty', 'Measure-Object'
                AlsoTypes   = 'double', 'ref'
                AlsoMethods = 'TryParseExact', 'ToLowerInvariant'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Uninstall-Package -Name AnyDesk' }
            @{ Bad = 'msiexec.exe /x {12345678-1234-1234-1234-123456789012} /qn' }
            @{ Bad = 'winget.exe uninstall AnyDesk' }
            @{ Bad = 'Get-CimInstance Win32_Product | Invoke-CimMethod -MethodName Uninstall' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'never reads Win32_Product, which repairs every program it lists' { $script:Code | Should -Not -Match 'Win32_Product' }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
