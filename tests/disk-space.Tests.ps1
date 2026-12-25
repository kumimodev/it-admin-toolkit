# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'disk-space' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/disk-space/scripts/disk-space.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        function New-Pc {
            # A tidy made-up PC. Pass a hashtable of place sizes, in GB, to fill it up.
            param([hashtable] $Places = @{}, [double] $FreeGb = 200, [object[]] $Profiles)
            $pc = Get-DemoFacts -Now $script:Now
            $pc['Disks'] = New-Part @([pscustomobject]@{ DeviceID = 'C:'; Size = 500GB; FreeSpace = $FreeGb * 1GB })
            foreach ($key in @($pc.Places.Keys)) { $pc.Places[$key] = New-Part 0 }
            foreach ($key in $Places.Keys) { $pc.Places[$key] = New-Part ($Places[$key] * 1GB) }
            $pc['Profiles'] = New-Part $(if ($PSBoundParameters.ContainsKey('Profiles')) { $Profiles } else { @([pscustomobject]@{ Name = 'ana'; Bytes = 20GB; LastUse = $script:Now; Loaded = $true; Mine = $true }) })
            $pc['Mine'] = New-Part @{ Bytes = 20GB; Big = @() }
            $pc
        }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now }
    }

    It 'finds nothing to clean on a tidy PC' {
        (Get-Answer (New-Pc)).Findings | Should -BeNullOrEmpty
    }
    It 'warns when the drive is nearly full' {
        (Get-Answer (New-Pc -FreeGb 8)).Findings[0].Text | Should -Be 'Drive C: is nearly full: 8 GB free, 1%'
    }
    It 'puts the biggest place first' {
        $result = Get-Answer (New-Pc -Places @{ UpdateCache = 3; OldWindows = 20; Downloads = 6 })
        $result.Findings.Text | Should -Be @('The old copy of Windows from the last upgrade takes 20 GB', 'Your Downloads folder holds 6 GB', 'Windows Update downloads take 3 GB')
    }
    It 'leaves small places alone' {
        (Get-Answer (New-Pc -Places @{ UpdateCache = 0.5; RecycleBin = 0.9; Downloads = 4 })).Findings | Should -BeNullOrEmpty
    }
    It 'adds both temp folders together' {
        (Get-Answer (New-Pc -Places @{ WindowsTemp = 0.6; MyTemp = 0.6 })).Findings[0].Text | Should -Be 'Temp folders take 1.2 GB'
    }
    It 'finds old profiles, but never yours or one in use' {
        $profiles = @(
            [pscustomobject]@{ Name = 'gone'; Bytes = 30GB; LastUse = $script:Now.AddDays(-200); Loaded = $false; Mine = $false }
            [pscustomobject]@{ Name = 'recent'; Bytes = 30GB; LastUse = $script:Now.AddDays(-10); Loaded = $false; Mine = $false }
            [pscustomobject]@{ Name = 'me'; Bytes = 30GB; LastUse = $script:Now.AddDays(-200); Loaded = $false; Mine = $true }
            [pscustomobject]@{ Name = 'busy'; Bytes = 30GB; LastUse = $script:Now.AddDays(-200); Loaded = $true; Mine = $false }
        )
        $finding = (Get-Answer (New-Pc -Profiles $profiles)).Findings[0]
        $finding.Text | Should -Be '1 profile nobody has used for 90 days takes 30 GB'
        $finding.Items[0].Name | Should -Be 'Profile: gone'
    }
    It 'raises the hibernation file only when space is tight' {
        (Get-Answer (New-Pc -Places @{ Hibernation = 6 })).Findings | Should -BeNullOrEmpty
        (Get-Answer (New-Pc -Places @{ Hibernation = 6 } -FreeGb 8)).Findings.Text | Should -Contain 'The hibernation file takes 6 GB'
    }
    It 'keeps profile and file names off the screen text' {
        $result = Get-Answer (Get-DemoFacts -Now $script:Now)
        ($result.Findings.Text + $result.Findings.Do + $result.Facts.Name + $result.Facts.Note) -join ' ' | Should -Not -Match 'tom\.old|ana|offsite|\.iso'
        ($result.Named.Note -join ' ') | Should -Match 'offsite'
    }
    It 'says what it could not measure' {
        $pc = New-Pc; $pc.Places['RecycleBin'] = @{ Ok = $false; Value = $null; Problem = 'Windows wants an administrator for this' }
        (Get-Answer $pc).Unseen.Name | Should -Contain 'RecycleBin'
    }
    It 'measures a real folder, and its biggest files' {
        $folder = Join-Path $TestDrive 'measure'
        New-Item -ItemType Directory -Path (Join-Path $folder 'sub') -Force | Out-Null
        [System.IO.File]::WriteAllBytes((Join-Path $folder 'a.bin'), [byte[]]::new(3000))
        [System.IO.File]::WriteAllBytes((Join-Path $folder 'sub/b.bin'), [byte[]]::new(5000))
        $size = Measure-Folder $folder -Keep 1
        $size.Bytes | Should -Be 8000
        $size.Big[0].Path | Should -BeLike '*b.bin'
        (Measure-Folder (Join-Path $TestDrive 'nothing-here')).There | Should -BeFalse
    }

    Context 'the page and the screen' {
        It 'shows sizes on screen and names in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Not -Match 'tom\.old|offsite'
            Get-Content -LiteralPath $out -Raw | Should -Match 'tom\.old'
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
            $pc = New-Pc -Profiles @([pscustomobject]@{ Name = '<script>x</script>'; Bytes = 1GB; LastUse = $script:Now; Loaded = $false; Mine = $false })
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
                AlsoAllowed = 'Get-CimInstance', 'Get-ChildItem', 'Get-Item', 'Measure-Object'
                AlsoTypes   = 'double'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Remove-Item C:\Windows\Temp\* -Recurse' }
            @{ Bad = 'Clear-RecycleBin -Force' }
            @{ Bad = 'cleanmgr.exe /sagerun:1' }
            @{ Bad = '[System.IO.File]::Delete($path)' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
