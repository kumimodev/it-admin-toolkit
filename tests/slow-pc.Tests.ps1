# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'slow-pc' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/slow-pc/scripts/slow-pc.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))
        $script:SampleSeconds = 3

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        function New-Pc {
            # A healthy made-up PC. Pass a hashtable to change parts of it.
            param([hashtable] $Change = @{})
            $pc = @{
                Programs = New-Part @([pscustomobject]@{ Name = 'msedge'; Copies = 4; Cpu = 3; Memory = 800MB })
                Cpu      = New-Part @{ Load = 12; Name = 'Some CPU' }
                Memory   = New-Part @{ TotalKb = 16GB / 1KB; FreeKb = 8GB / 1KB; LastBoot = $script:Now.AddDays(-2) }
                Disk     = New-Part ([pscustomobject]@{ DeviceID = 'C:'; Size = 500GB; FreeSpace = 200GB })
                DiskType = New-Part @(4)
                Startup  = New-Part @([pscustomobject]@{ Name = 'OneDrive'; Location = 'Startup' })
                Restart  = New-Part $false
            }
            foreach ($key in $Change.Keys) { $pc[$key] = $Change[$key] }
            $pc
        }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now }
    }

    It 'finds nothing wrong with a healthy PC' {
        (Get-Answer (New-Pc)).Findings | Should -BeNullOrEmpty
    }
    It 'warns when memory is nearly full, and lists the biggest programs' {
        $result = Get-Answer (New-Pc @{ Memory = (New-Part @{ TotalKb = 16GB / 1KB; FreeKb = 1GB / 1KB; LastBoot = $script:Now }) })
        $result.Findings[0].Text | Should -Be 'Memory is 93% used'
        $result.Findings[0].Items[0].Name | Should -Be 'msedge (Microsoft Edge) (4 copies)'
    }
    It 'names one program hogging the processor, in plain words' {
        $pc = New-Pc @{ Programs = (New-Part @([pscustomobject]@{ Name = 'MsMpEng'; Copies = 1; Cpu = 55; Memory = 300MB })) }
        (Get-Answer $pc).Findings[0].Text | Should -Be 'MsMpEng (Microsoft Defender Antivirus) is using 55% of the processor'
    }
    It 'warns when the whole processor is busy' {
        (Get-Answer (New-Pc @{ Cpu = (New-Part @{ Load = 95 }) })).Findings[0].Text | Should -Be 'The processor is 95% busy'
    }
    It 'warns about a spinning hard disk' {
        (Get-Answer (New-Pc @{ DiskType = (New-Part @(3)) })).Findings.Text | Should -Contain 'It has a spinning hard disk, not an SSD'
    }
    It 'warns about too many startup apps' {
        $many = New-Part @(1..12 | ForEach-Object { [pscustomobject]@{ Name = "App $_"; Location = 'Startup' } })
        (Get-Answer (New-Pc @{ Startup = $many })).Findings.Text | Should -Contain '12 apps start with Windows'
    }
    It 'warns about a full disk, a waiting restart, and little memory' {
        $pc = New-Pc @{
            Disk    = (New-Part ([pscustomobject]@{ DeviceID = 'C:'; Size = 500GB; FreeSpace = 5GB }))
            Restart = (New-Part $true)
            Memory  = (New-Part @{ TotalKb = 4GB / 1KB; FreeKb = 2GB / 1KB; LastBoot = $script:Now })
        }
        $texts = (Get-Answer $pc).Findings.Text
        $texts | Should -Contain 'A restart is waiting, to finish installing updates'
        ($texts -like 'Drive C: is nearly full*').Count | Should -Be 1
        $texts | Should -Contain 'It only has 4 GB of memory'
    }
    It 'says what it could not read' {
        $result = Get-Answer (New-Pc @{ DiskType = @{ Ok = $false; Value = $null; Problem = 'nope' } })
        $result.Unseen.Name | Should -Contain 'DiskType'
    }
    It 'adds up copies of a program, from a real look at this machine' {
        $sample = Get-ProgramSample -Seconds 1
        $sample.Count | Should -BeGreaterThan 0
        ($sample.Name | Group-Object | Where-Object Count -GT 1) | Should -BeNullOrEmpty
    }

    Context 'the page and the screen' {
        It 'shows what it saw on screen and in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match 'Memory now\s+94% used'
            Get-Content -LiteralPath $out -Raw | Should -Match 'msedge \(Microsoft Edge\) \(23 copies\)'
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
            $pc = New-Pc @{ Programs = (New-Part @([pscustomobject]@{ Name = '<script>x</script>'; Copies = 1; Cpu = 90; Memory = 1GB })) }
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
                AlsoAllowed = 'Get-CimInstance', 'Get-Process', 'Start-Sleep', 'Measure-Object'
                AlsoTypes   = 'double', 'Environment', 'ValidateRange'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Stop-Process -Name msedge' }
            @{ Bad = 'Get-Process msedge | ForEach-Object { $_.Kill() }' }
            @{ Bad = 'Disable-ScheduledTask -TaskName x' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'never reads window titles, command lines or who is signed in' { $script:Code | Should -Not -Match 'MainWindowTitle|CommandLine|UserName|IncludeUserName|\.Command\b' }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
