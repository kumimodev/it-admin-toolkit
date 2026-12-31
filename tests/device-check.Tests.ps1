# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'device-check' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/device-check/scripts/device-check.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        function New-Access { param([hashtable] $Change = @{}) $a = @{ Policy = $null; Device = 'Allow'; Apps = 'Allow'; Desktop = 'Allow'; Teams = 'Allow'; InUse = @() }; foreach ($k in $Change.Keys) { $a[$k] = $Change[$k] }; $a }
        function New-Pc {
            # A healthy laptop: a camera, a microphone, speakers, everything allowed.
            param([object[]] $Devices = @((New-Device 'Integrated Camera' 'Camera'), (New-Device 'Microphone Array (Realtek)' 'AudioEndpoint'), (New-Device 'Speakers (Realtek)' 'AudioEndpoint')), [hashtable] $Camera = (New-Access), [hashtable] $Microphone = (New-Access), [bool] $AudioRunning = $true)
            @{ Devices = New-Part $Devices; Camera = New-Part $Camera; Microphone = New-Part $Microphone; Audio = New-Part @([pscustomobject]@{ Name = 'Audiosrv'; Running = $AudioRunning }) }
        }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now }
    }

    It 'finds nothing on a healthy laptop' {
        $result = Get-Answer (New-Pc)
        $result.Findings | Should -BeNullOrEmpty
        $result.Fine | Should -Contain 'No device has an error in Device Manager.'
        ($result.Facts | Where-Object Name -EQ 'Camera access').Note | Should -Be 'allowed'
    }
    It 'tells microphones from speakers by name' {
        $devices = @((New-Device 'Headset Microphone (Jabra)' 'AudioEndpoint'), (New-Device 'Headphones (Jabra)' 'AudioEndpoint'), (New-Device 'Headset Earphone (Poly)' 'AudioEndpoint'), (New-Device 'Integrated Camera' 'Camera'))
        $result = Get-Answer (New-Pc -Devices $devices)
        ($result.Facts | Where-Object Name -EQ 'Microphones').Note | Should -Be 'Headset Microphone (Jabra)'
        ($result.Facts | Where-Object Name -EQ 'Speakers and headphones').Note | Should -Be 'Headphones (Jabra), Headset Earphone (Poly)'
    }
    It 'finds microphones on Windows in other languages' -ForEach @(
        @{ Mic = 'Mikrofon (Realtek(R) Audio)'; Speaker = 'Lautsprecher (Realtek(R) Audio)' }
        @{ Mic = 'Microfoon (Realtek(R) Audio)'; Speaker = 'Luidsprekers (Realtek(R) Audio)' }
        @{ Mic = 'Microfono (Realtek(R) Audio)'; Speaker = 'Altoparlanti (Realtek(R) Audio)' }
        @{ Mic = 'Microphone (Realtek(R) Audio)'; Speaker = 'Haut-parleurs (Realtek(R) Audio)' }
        @{ Mic = 'Mikrofoni (Realtek(R) Audio)'; Speaker = 'Kaiuttimet (Realtek(R) Audio)' }
    ) {
        $result = Get-Answer (New-Pc -Devices @((New-Device 'Integrated Camera' 'Camera'), (New-Device $Mic 'AudioEndpoint'), (New-Device $Speaker 'AudioEndpoint')))
        ($result.Facts | Where-Object Name -EQ 'Microphones').Note | Should -Be $Mic
        ($result.Facts | Where-Object Name -EQ 'Speakers and headphones').Note | Should -Be $Speaker
        @($result.Findings | ForEach-Object Text) | Should -Not -Contain 'No microphone found'
    }
    It 'puts a company policy above the switches in Settings' {
        $result = Get-Answer (New-Pc -Camera (New-Access @{ Policy = 2; Apps = 'Deny' }))
        $result.Findings[0].Text | Should -Be 'Your organisation''s policy turns the camera off for apps'
        @($result.Findings).Count | Should -Be 1
    }
    It 'lets a Force Allow policy win over a switch turned off' {
        (Get-Answer (New-Pc -Camera (New-Access @{ Policy = 1; Apps = 'Deny' }))).Findings | Should -BeNullOrEmpty
    }
    It 'lists every switch that blocks the microphone' {
        $finding = (Get-Answer (New-Pc -Microphone (New-Access @{ Desktop = 'Deny'; Teams = 'Deny' }))).Findings[0]
        $finding.Text | Should -Be 'The microphone is blocked in Settings: desktop apps like Zoom and browsers aren''t allowed; Teams isn''t allowed'
        $finding.Do[0] | Should -Match 'Privacy and security, Microphone'
    }
    It 'explains Device Manager codes for call devices, in plain words' {
        $pc = New-Pc -Devices @((New-Device 'Integrated Camera' 'Camera' 10), (New-Device 'Microphone Array' 'AudioEndpoint'))
        $finding = (Get-Answer $pc).Findings[0]
        $finding.Text | Should -Be '1 camera, sound or Bluetooth device with a problem: Integrated Camera'
        $finding.Items[0].Note | Should -Be 'Code 10, it can''t start'
        $finding.Do[-1] | Should -Be 'Then run this again.'
    }
    It 'shows the number of a code it does not know' {
        ((Get-Answer (New-Pc -Devices @((New-Device 'Integrated Camera' 'Camera'), (New-Device 'Microphone' 'AudioEndpoint'), (New-Device 'Odd thing' 'System' 57)))).Findings[0].Items[0].Note) | Should -Be 'Code 57'
    }
    It 'ignores devices that are simply unplugged (Code 45)' {
        (Get-Answer (New-Pc -Devices @((New-Device 'Integrated Camera' 'Camera'), (New-Device 'Microphone' 'AudioEndpoint'), (New-Device 'Old headset' 'AudioEndpoint' 45)))).Findings | Should -BeNullOrEmpty
    }
    It 'says when there is no camera or no microphone' {
        (Get-Answer (New-Pc -Devices @(New-Device 'Speakers' 'AudioEndpoint'))).Findings.Text | Should -Be @('No camera found', 'No microphone found')
    }
    It 'says when Windows Audio is not running' {
        (Get-Answer (New-Pc -AudioRunning $false)).Findings[0].Text | Should -Be 'The Windows Audio service isn''t running'
    }
    It 'names the app holding the camera' {
        $camera = New-Access @{ InUse = @('C:#Program Files#Zoom#bin#Zoom.exe', 'MSTeams_8wekyb3d8bbwe') }
        (Get-Answer (New-Pc -Camera $camera)).Findings[0].Text | Should -Be 'An app is using the camera right now: Zoom.exe, Microsoft Teams'
        Get-AppName 'Microsoft.WindowsCamera_8wekyb3d8bbwe' | Should -Be 'Microsoft.WindowsCamera'
    }
    It 'puts the demo steps in order' {
        ((Get-Answer (Get-DemoFacts -Now $script:Now)).Findings | ForEach-Object Rank) -join ',' | Should -Be '11,20,35,40'
    }
    It 'says what it could not check' {
        $pc = New-Pc; $pc['Camera'] = @{ Ok = $false; Value = $null; Problem = 'nope' }
        (Get-Answer $pc).Unseen.Name | Should -Contain 'Camera'
    }

    Context 'the page and the screen' {
        It 'runs the demo' {
            $screen = (& $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'demo.html')) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match 'Zoom\.exe'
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
            ConvertTo-Page -Result (Get-Answer (New-Pc -Devices @(New-Device '<script>x</script>' 'Camera' 10))) -Now $script:Now | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
        }
        It 'does not overwrite a page unless told to' {
            $out = Join-Path $TestDrive 'there.html'; Set-Content -LiteralPath $out -Value 'mine'
            { & $script:ScriptPath -Demo -OutFile $out } | Should -Throw '*already there*'
        }
    }

    Context 'read-only' {
        BeforeAll {
            $script:Rules = @{
                AlsoAllowed = 'Get-CimInstance', 'Get-ItemProperty', 'Get-ChildItem', 'Get-Service'
                AlsoTypes   = 'double'
                AlsoMethods = 'ToLowerInvariant'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Enable-PnpDevice -InstanceId $id -Confirm:$false' }
            @{ Bad = 'Disable-PnpDevice -InstanceId $id' }
            @{ Bad = 'pnputil.exe /remove-device $id' }
            @{ Bad = 'Restart-Service Audiosrv' }
            @{ Bad = 'Set-ItemProperty -Path HKCU:\x -Name Value -Value Allow' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
