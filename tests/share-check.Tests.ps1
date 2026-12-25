# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'share-check' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/share-check/scripts/share-check.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        function New-Drive { param([string] $Letter, [string] $Share, [string] $State = 'Connected') [pscustomobject]@{ Letter = $Letter; Share = $Share; State = $State; Saved = $true } }
        function New-Server { param([string] $Server, [bool] $Found = $true, [bool] $Open = $true) [pscustomobject]@{ Server = $Server; Found = $Found; Open = $Open } }
        function New-Pc {
            # One healthy drive by default.
            param([object[]] $Drives = @(New-Drive 'S:' '\\fs01\sales'), [object[]] $Servers = @(New-Server 'fs01'), [hashtable] $Access = @{ '\\fs01\sales' = 'ok' }, [object[]] $Saved = @())
            @{ Drives = New-Part $Drives; Servers = New-Part $Servers; Access = New-Part $Access; Saved = New-Part $Saved }
        }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now }
    }

    It 'finds nothing when every share opens' {
        $result = Get-Answer (New-Pc)
        $result.Findings | Should -BeNullOrEmpty
        $result.Fine | Should -Contain 'Every share opened fine from this PC.'
        $result.Facts[0].Note | Should -Be '\\fs01\sales: opens fine'
    }
    It 'spots a server whose name cannot be found' {
        $result = Get-Answer (New-Pc -Servers @(New-Server 'fs01' $false $false) -Access @{ '\\fs01\sales' = 'skipped' })
        $result.Findings[0].Text | Should -Be "1 server can't be found by name: fs01"
        $result.Findings[0].Do[0] | Should -Match 'VPN'
    }
    It 'spots a server that does not answer on 445' {
        (Get-Answer (New-Pc -Servers @(New-Server 'fs01' $true $false) -Access @{ '\\fs01\sales' = 'skipped' })).Findings[0].Text | Should -Match 'not answering on the file-sharing port: fs01'
    }
    It 'tells no access apart from no answer' {
        $finding = (Get-Answer (New-Pc -Access @{ '\\fs01\sales' = 'denied' })).Findings[0]
        $finding.Text | Should -Be 'No access to 1 share: S: \\fs01\sales'
        $finding.Do[1] | Should -Match 'sign out'
    }
    It 'finds a drive Windows did not reconnect, while the server answers' {
        (Get-Answer (New-Pc -Drives @(New-Drive 'P:' '\\fs01\sales' 'Disconnected'))).Findings.Text | Should -Contain '1 drive not connected, though the server answers: P:'
    }
    It 'matches a saved password to the server, short name or full name' {
        foreach ($entry in 'fs01', 'fs01.contoso.local', 'Domain:target=x') {
            $result = Get-Answer (New-Pc -Saved @($entry))
            if ($entry -eq 'Domain:target=x') { $result.Findings | Should -BeNullOrEmpty } else { $result.Findings.Text | Should -Contain 'Windows has a saved password for 1 of these servers' }
        }
    }
    It 'flags drives mapped by address' {
        $pc = New-Pc -Drives @(New-Drive 'T:' '\\192.168.1.20\scans') -Servers @(New-Server '192.168.1.20') -Access @{ '\\192.168.1.20\scans' = 'ok' }
        (Get-Answer $pc).Findings.Text | Should -Contain '1 drive mapped by address, not by name'
    }
    It 'puts the steps in the order a help desk checks them' {
        ((Get-Answer (Get-DemoFacts -Now $script:Now)).Findings | ForEach-Object Rank) -join ',' | Should -Be '10,15,20,25,30,40'
    }
    It 'says when no drives are mapped' {
        (Get-Answer (New-Pc -Drives @() -Servers @() -Access @{})).Facts[0].Note | Should -Match 'none for this person'
    }
    It 'says what it could not check' {
        $pc = New-Pc; $pc['Saved'] = @{ Ok = $false; Value = $null; Problem = 'cmdkey was blocked' }
        (Get-Answer $pc).Unseen.Name | Should -Contain 'Saved'
    }
    It 'takes the server name from a share path' { Get-ServerName '\\fs01.contoso.local\sales\2026' | Should -Be 'fs01.contoso.local' }
    It 'knocks on the port and gives up quickly' {
        # Windows has port 445 open on itself, Mac and Linux usually don't, so only the timing is checked.
        $script:Wait = 1000
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $check = Test-Server 'localhost'
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 5
        $check.Found | Should -BeTrue
        $check.Open | Should -BeOfType [bool]
    }

    Context 'the page and the screen' {
        It 'runs the demo' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match 'no access'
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
            $pc = New-Pc -Drives @(New-Drive 'S:' '\\fs01\<script>x</script>') -Access @{ '\\fs01\<script>x</script>' = 'denied' }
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
                AlsoAllowed = 'Get-CimInstance', 'Get-ChildItem', 'Get-ItemProperty'
                AlsoTypes   = 'double', 'ValidatePattern', 'System.Net.Dns', 'System.Net.Sockets.TcpClient', 'System.UnauthorizedAccessException'
                AlsoMethods = 'GetHostAddresses', 'ConnectAsync', 'Wait', 'Dispose', 'ToUpperInvariant'
                Exactly     = 'cmdkey.exe /list'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'net.exe use Z: \\fs01\sales' }
            @{ Bad = 'New-SmbMapping -LocalPath Z: -RemotePath \\fs01\sales' }
            @{ Bad = 'Remove-SmbMapping -LocalPath S: -Force' }
            @{ Bad = 'cmdkey.exe /delete:fs01' }
            @{ Bad = 'Remove-Item HKCU:\Network\S' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
