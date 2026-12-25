# Made-up devices only. Run with: Invoke-Pester ./tests
Describe 'quiet-devices' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/quiet-devices/scripts/quiet-devices.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:DemoAnswers = $null'))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0, [DateTimeKind]::Utc)
        function Get-Day { param($Days) if ($null -eq $Days) { $null } else { $script:Now.AddDays(-$Days).ToString('o') } }
        function New-Intune {
            # Days is how long ago it last checked in.
            param([string] $Id = 'd-1', [string] $Name = 'LT-1', $Days = 1, [string] $Owner = 'company')
            [pscustomobject]@{ id = "m-$Id"; deviceName = $Name; operatingSystem = 'Windows'; osVersion = '10.0.26100'; lastSyncDateTime = (Get-Day $Days); userPrincipalName = 'pat@contoso.com'; managedDeviceOwnerType = $Owner; azureADDeviceId = $Id }
        }
        function New-Entra {
            param([string] $Id = 'd-1', [string] $Name = 'LT-1', $Days = 1, [bool] $On = $true, $Made = 1000, [string] $Trust = 'AzureAd')
            [pscustomobject]@{ id = "e-$Id"; deviceId = $Id; displayName = $Name; operatingSystem = 'Windows'; accountEnabled = $On; approximateLastSignInDateTime = (Get-Day $Days); trustType = $Trust; registrationDateTime = (Get-Day $Made) }
        }
        function Get-Answer {
            param([object[]] $Intune = @(), [object[]] $Entra = @(), [switch] $NoIntune, [switch] $NoEntra)
            $answers = @{}
            if (-not $NoIntune) { $answers['/v1.0/deviceManagement/managedDevices'] = [pscustomobject]@{ value = $Intune } }
            if (-not $NoEntra) { $answers['/v1.0/devices'] = [pscustomobject]@{ value = $Entra } }
            $script:DemoAnswers = $answers
            try { Get-Result -Now $script:Now } finally { $script:DemoAnswers = $null }
        }
    }

    Context 'Intune' {
        It 'calls <Days> days quiet: <Quiet>' -ForEach @(@{ Days = 89; Quiet = $false }, @{ Days = 91; Quiet = $true }, @{ Days = 400; Quiet = $true }) {
            (Get-Answer (New-Intune -Days $Days)).Quiet -eq 1 | Should -Be $Quiet
        }
        It 'says how many are company-owned, and lists those first' {
            $result = Get-Answer @((New-Intune -Id 'd-1' -Name 'Phone' -Days 300 -Owner personal), (New-Intune -Id 'd-2' -Name 'Laptop' -Days 100))
            $result.Findings[0].Text | Should -Be '2 devices haven''t checked in with Intune for 90 days, 1 of them company-owned'
            $result.Findings[0].Items[0].Name | Should -Be 'Laptop'
        }
        It 'does not list a device twice when Entra has not seen it either' {
            $result = Get-Answer (New-Intune -Days 200) (New-Entra -Days 200)
            $result.Quiet | Should -Be 1
            $result.Findings.Count | Should -Be 1
        }
        It 'still checks Entra without Intune, and says so' {
            $result = Get-Answer -NoIntune -Entra (New-Entra -Days 200)
            $result.Findings[0].Text | Should -BeLike '1 device record in Entra*'
            $result.Unseen.Name | Should -Contain 'Devices in Intune'
        }
    }

    Context 'Entra' {
        It 'finds a record not seen for 90 days that is still switched on' {
            (Get-Answer -Entra (New-Entra -Days 120)).Findings[0].Text | Should -Be '1 device record in Entra hasn''t been seen for 90 days, but is still switched on'
        }
        It 'finds an old switched-off record, but not a recent one' {
            $result = Get-Answer -Entra @((New-Entra -Id 'd-1' -Days 200 -On $false), (New-Entra -Id 'd-2' -Days 120 -On $false))
            $result.Findings.Count | Should -Be 1
            $result.Findings[0].Text | Should -Be '1 switched-off device record hasn''t been seen for 180 days'
            $result.Quiet | Should -Be 0
        }
        It 'leaves out a record with no date, and says so' {
            $result = Get-Answer -Entra (New-Entra -Days $null)
            $result.Findings | Should -BeNullOrEmpty
            $result.Unseen.Name | Should -Contain 'Devices with no last-seen date'
        }
        It 'does not count a new device with no date yet' {
            (Get-Answer -Entra (New-Entra -Days $null -Made 5)).Unseen | Should -BeNullOrEmpty
        }
        It 'warns about BitLocker keys before anything is deleted' {
            (Get-Answer -Entra (New-Entra -Days 300 -On $false)).Findings[0].Do -join ' ' | Should -Match 'BitLocker'
        }
        It 'stops if neither Intune nor Entra can be read' {
            { Get-Answer -NoIntune -NoEntra } | Should -Throw '*Intune or Entra*'
        }
    }

    Context 'the page and the screen' {
        It 'keeps names off the screen, and in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this company'
            foreach ($name in 'LT-0142', 'oskar', 'Hana', 'RECEPTION', 'Galaxy') { $screen | Should -Not -Match $name }
            Get-Content -LiteralPath $out -Raw | Should -Match 'LT-0142'
        }
        It 'fills in every word on the page' {
            & $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'words.html') | Out-Null
            Get-Content -LiteralPath (Join-Path $TestDrive 'words.html') -Raw | Should -Not -Match '\$script:|\$\(|\$[A-Za-z]'
        }
        It 'never says all clear' {
            $page = ConvertTo-Page -Result (Get-Answer (New-Intune -Days 1)) -Now $script:Now
            $page | Should -Match 'never looks at'
            $page | Should -Not -Match 'all clear'
        }
        It 'makes names safe and loads nothing from the internet' {
            $page = ConvertTo-Page -Result (Get-Answer (New-Intune -Name '<script>x</script>' -Days 200)) -Now $script:Now
            $page | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
        }
        It 'does not overwrite a page unless told to' {
            $out = Join-Path $TestDrive 'there.html'; Set-Content -LiteralPath $out -Value 'mine'
            { & $script:ScriptPath -Demo -OutFile $out } | Should -Throw '*already there*'
        }
    }

    Context 'read-only' {
        BeforeAll {
            $script:Rules = @{
                AlsoAllowed = 'Get-MgContext', 'Connect-MgGraph', 'Disconnect-MgGraph'
                Exactly     = 'Invoke-MgGraphRequest -Method GET -Uri $next -OutputType PSObject -ErrorAction Stop'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Invoke-MgGraphRequest -Method POST -Uri /v1.0/deviceManagement/managedDevices/x/retire' }
            @{ Bad = 'Remove-MgDevice -DeviceId x' }
            @{ Bad = 'Invoke-RestMethod https://example.com' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'asks for read permissions only' { $script:GraphScopes | ForEach-Object { $_ | Should -Match '\.Read\.All$' } }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
