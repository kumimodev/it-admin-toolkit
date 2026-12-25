# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'network-check' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/network-check/scripts/network-check.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        function New-Connection {
            param($Address = '192.168.1.23', $Gateway = '192.168.1.1', $Kind = 'Wired', $Mbps = 1000, $Name = 'Ethernet')
            [pscustomobject]@{ Name = $Name; Kind = $Kind; Address = $Address; Gateway = $Gateway; Dns = @('192.168.1.1'); Dhcp = $true; Mbps = $Mbps }
        }
        function New-Pc {
            # A healthy made-up PC on a cable. Pass a hashtable to change parts of it.
            param([hashtable] $Change = @{})
            $pc = @{
                Connections = New-Part @(New-Connection)
                Router      = New-Part @{ Answered = 3; Ms = 2 }
                Wifi        = New-Part $null
                Proxy       = New-Part @{ User = $null; Script = $null; System = $null }
                Hosts       = New-Part @()
                Doors       = @($script:Doors | ForEach-Object { New-Door $_.Name $_.Host $_.Port 40 $null })
            }
            foreach ($key in $Change.Keys) { $pc[$key] = $Change[$key] }
            $pc
        }
        function Set-Door {
            # The made-up doors, with some of them shut. Found = $false means the name lookup failed too.
            param([string[]] $Shut = @(), [switch] $NotFound, [int] $Ms = 40)
            @($script:Doors | ForEach-Object {
                    $door = New-Door $_.Name $_.Host $_.Port $Ms $(if ($Shut -contains $_.Host -or $Shut -contains '*') { 'No answer within 3 seconds' })
                    if ($NotFound -and -not $door.Open) { $door['Found'] = $false }
                    $door
                })
        }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now }
    }

    It 'finds nothing wrong with a healthy PC' {
        $result = Get-Answer (New-Pc)
        $result.Findings | Should -BeNullOrEmpty
        $result.Fine | Should -Contain 'All 6 places answer.'
    }
    It 'says when there is no connection at all' {
        (Get-Answer (New-Pc @{ Connections = (New-Part @()); Doors = (Set-Door -Shut '*' -NotFound) })).Findings[0].Text | Should -Be 'This PC isn''t connected to any network'
    }
    It 'never says there is no connection when things answer' {
        $result = Get-Answer (New-Pc @{ Connections = (New-Part @()) })
        $result.Findings | Should -BeNullOrEmpty
        $result.Unseen.Name | Should -Contain 'Connections'
    }
    It 'spots a 169.254 address' {
        (Get-Answer (New-Pc @{ Connections = (New-Part @(New-Connection -Address '169.254.10.2' -Gateway $null)); Doors = (Set-Door -Shut '*' -NotFound) })).Findings[0].Text | Should -BeLike 'The PC gave itself the address 169.254.10.2*'
    }
    It 'says when there is no router' {
        (Get-Answer (New-Pc @{ Connections = (New-Part @(New-Connection -Gateway $null)) })).Findings[0].Text | Should -BeLike 'The connection has no router*'
    }
    It 'blames the router only when nothing gets out' {
        (Get-Answer (New-Pc @{ Router = (New-Part @{ Answered = 0; Ms = $null }); Doors = (Set-Door -Shut '*') })).Findings.Text | Should -Contain "The router, 192.168.1.1, doesn't answer"
        $result = Get-Answer (New-Pc @{ Router = (New-Part @{ Answered = 0; Ms = $null }) })
        $result.Findings | Should -BeNullOrEmpty
        $result.Fine | Should -Contain 'The router ignores pings, but other things answer, so that''s fine.'
    }
    It 'tells DNS trouble apart from blocked connections' {
        (Get-Answer (New-Pc @{ Doors = (Set-Door -Shut '*' -NotFound) })).Findings[0].Text | Should -BeLike 'Names can''t be looked up*'
        (Get-Answer (New-Pc @{ Doors = (Set-Door -Shut '*') })).Findings[0].Text | Should -Be 'Names can be looked up, but nothing on the internet answers'
    }
    It 'lists the places that are blocked when others answer' {
        $result = Get-Answer (New-Pc @{ Doors = (Set-Door -Shut 'teams.microsoft.com', 'manage.microsoft.com') })
        $result.Findings[0].Text | Should -Be '2 places can''t be reached: Teams, Intune'
    }
    It 'blames a hosts file line for the place it breaks' {
        $pc = New-Pc @{ Hosts = (New-Part @('10.0.0.5  outlook.office365.com')); Doors = (Set-Door -Shut 'outlook.office365.com') }
        $result = Get-Answer $pc
        $result.Findings.Count | Should -Be 1
        $result.Findings[0].Text | Should -Be 'The hosts file sends outlook.office365.com to 10.0.0.5, which is likely why Outlook and Exchange can''t be reached'
    }
    It 'mentions a hosts file line even when nothing breaks yet' {
        (Get-Answer (New-Pc @{ Hosts = (New-Part @('1.2.3.4 login.live.com')) })).Findings[0].Text | Should -Be 'The hosts file sends 1 Microsoft name to a fixed address'
    }
    It 'raises the proxy only when it might explain something' {
        $proxy = New-Part @{ User = 'proxy:8080'; Script = $null; System = $null }
        (Get-Answer (New-Pc @{ Proxy = $proxy })).Findings | Should -BeNullOrEmpty
        (Get-Answer (New-Pc @{ Proxy = $proxy; Doors = (Set-Door -Shut 'teams.microsoft.com') })).Findings.Text | Should -Contain 'A proxy is set for this person'
    }
    It 'warns about weak Wi-Fi only on Wi-Fi' {
        (Get-Answer (New-Pc @{ Connections = (New-Part @(New-Connection -Kind 'Wi-Fi' -Name 'Wi-Fi')); Wifi = (New-Part 30) })).Findings.Text | Should -Contain 'The Wi-Fi signal is weak, 30%'
        (Get-Answer (New-Pc @{ Wifi = (New-Part 30) })).Findings | Should -BeNullOrEmpty
    }
    It 'warns about a slow cable' {
        (Get-Answer (New-Pc @{ Connections = (New-Part @(New-Connection -Mbps 100)) })).Findings.Text | Should -Contain 'The cable connection runs at only 100 Mb/s'
    }
    It 'warns about slow answers' {
        (Get-Answer (New-Pc @{ Doors = (Set-Door -Ms 500) })).Findings[0].Text | Should -Be '6 places answered slowly'
    }
    It 'prefers the real connection over a VPN or a virtual one' {
        $connections = New-Part @(
            (New-Connection -Kind 'Virtual' -Name 'vEthernet' -Address '172.1.1.1' -Gateway '172.1.1.254')
            (New-Connection -Kind 'VPN' -Name 'Contoso VPN' -Address '10.8.0.2' -Gateway '10.8.0.1')
            (New-Connection -Kind 'Wi-Fi' -Name 'Wi-Fi')
        )
        $result = Get-Answer (New-Pc @{ Connections = $connections })
        ($result.Facts | Where-Object Name -EQ 'Connected by').Note | Should -BeLike 'Wi-Fi*'
        ($result.Facts | Where-Object Name -EQ 'VPN').Note | Should -Be 'on, Contoso VPN'
    }
    It 'names connection kinds: <Text>' -ForEach @(
        @{ Text = 'Wi-Fi Intel(R) Wi-Fi 6 AX201'; Want = 'Wi-Fi' }
        @{ Text = 'Ethernet Realtek PCIe GbE'; Want = 'Wired' }
        @{ Text = 'Local Area Connection PANGP Virtual Ethernet Adapter'; Want = 'VPN' }
        @{ Text = 'vEthernet (Default Switch) Hyper-V Virtual Ethernet Adapter'; Want = 'Virtual' }
        @{ Text = 'Ethernet Microsoft Hyper-V Network Adapter'; Want = 'Wired' }
        @{ Text = 'Ethernet0 vmxnet3 Ethernet Adapter'; Want = 'Wired' }
    ) { Get-ConnectionKind $Text | Should -Be $Want }

    Context 'knocking on doors, on this machine only' {
        It 'says when a name cannot be looked up' {
            $check = Test-Door -Door @{ Name = 'x'; Host = 'nothing-here.invalid'; Port = 443 } -Wait 2000
            $check.Found | Should -BeFalse
            $check.Problem | Should -Be 'The name couldn''t be looked up'
        }
        It 'says when nobody answers' {
            $check = Test-Door -Door @{ Name = 'x'; Host = '127.0.0.1'; Port = 9 } -Wait 2000
            $check.Open | Should -BeFalse
            $check.Problem | Should -Not -BeNullOrEmpty
        }
    }

    Context 'the page and the screen' {
        It 'shows what it found on screen and in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match '1\. The hosts file sends outlook\.office365\.com'
            Get-Content -LiteralPath $out -Raw | Should -Match '<th>Wi-Fi signal</th><td>34%</td>'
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
            ConvertTo-Page -Result (Get-Answer (New-Pc @{ Hosts = (New-Part @('<script>x</script> office.com')) })) -Now $script:Now | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
        }
        It 'turns down an odd extra address' {
            { & $script:ScriptPath -Demo -Also 'bad name; rm' -OutFile (Join-Path $TestDrive 'x.html') } | Should -Throw
        }
        It 'does not overwrite a page unless told to' {
            $out = Join-Path $TestDrive 'there.html'; Set-Content -LiteralPath $out -Value 'mine'
            { & $script:ScriptPath -Demo -OutFile $out } | Should -Throw '*already there*'
        }
    }

    Context 'read-only' {
        BeforeAll {
            $script:Rules = @{
                AlsoAllowed = 'Get-CimInstance', 'Get-ItemProperty', 'Get-Content', 'Measure-Object'
                AlsoTypes   = 'double', 'System.Net.Dns', 'System.Net.Sockets.TcpClient', 'System.Diagnostics.Stopwatch', 'System.Net.NetworkInformation.Ping'
                AlsoMethods = 'GetHostAddresses', 'ConnectAsync', 'Wait', 'StartNew', 'Send', 'Dispose', 'StartsWith'
                Exactly     = 'netsh.exe wlan show interfaces', 'netsh.exe winhttp show proxy'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'netsh.exe winhttp reset proxy' }
            @{ Bad = 'ipconfig.exe /release' }
            @{ Bad = 'Set-DnsClientServerAddress -InterfaceIndex 1 -ServerAddresses 1.1.1.1' }
            @{ Bad = '$client.GetStream().Write($bytes, 0, 1)' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'opens connections only to its own list and the ones you add' { ([regex]::Matches($script:Code, 'ConnectAsync\(')).Count | Should -Be 1 }
        It 'never reads the Wi-Fi name or who is signed in' { $script:Code | Should -Not -Match 'SSID|UserName|whoami' }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
