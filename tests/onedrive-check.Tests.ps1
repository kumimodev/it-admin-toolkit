# Made-up PCs only. Run with: Invoke-Pester ./tests
Describe 'onedrive-check' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/onedrive-check/scripts/onedrive-check.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:Learn = '))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0)
        $script:Root = '%USERPROFILE%\OneDrive - Contoso'
        function New-Scan { param([int] $Items = 1000, [string[]] $Long = @(), [object[]] $Pst = @()) @{ Folder = $script:Root; Items = $Items; CloudOnly = 600; LocalBytes = [long] 2GB; Long = $Long; Pst = $Pst; Stopped = $false } }
        function New-Pc {
            # A healthy PC: OneDrive running, one work account, every known folder inside it.
            param([hashtable] $App = @{ Installed = $true; Version = '25.1'; Running = $true }, [object[]] $Accounts = @([pscustomobject]@{ Kind = 'work'; Email = 'jonas@contoso.com'; Folder = $script:Root }), [hashtable] $Folders = @{ Desktop = "$script:Root\Desktop"; Documents = "$script:Root\Documents"; Pictures = "$script:Root\Pictures" }, [object[]] $Scans = @(New-Scan), [hashtable] $Disk = @{ Letter = 'C:'; Free = [long] 100GB; Size = [long] 250GB })
            @{ App = New-Part $App; Accounts = New-Part $Accounts; Folders = New-Part $Folders; Scans = New-Part $Scans; Disk = New-Part $Disk }
        }
        function Get-Answer { param([hashtable] $Pc) Get-Result -Pc $Pc -Now $script:Now }
    }

    It 'finds nothing on a healthy PC' {
        $result = Get-Answer (New-Pc)
        $result.Findings | Should -BeNullOrEmpty
        $result.Fine | Should -Contain 'Desktop, Documents and Pictures are backed up by OneDrive.'
        ($result.Facts | Where-Object Name -EQ 'Items in OneDrive').Note | Should -Be '1,000, 600 files only in the cloud, 2 GB on this PC'
    }
    It 'says when OneDrive is missing, and stops there' {
        $result = Get-Answer (New-Pc -App @{ Installed = $false; Running = $false } -Accounts @())
        $result.Findings.Text | Should -Be @('OneDrive isn''t installed for this person')
    }
    It 'says when OneDrive is not running' {
        (Get-Answer (New-Pc -App @{ Installed = $true; Version = '25.1'; Running = $false })).Findings[0].Text | Should -Be 'OneDrive isn''t running'
    }
    It 'says when nobody has signed in to OneDrive yet' {
        $pc = New-Pc -Accounts @(); $pc['Accounts'] = @{ Ok = $true; Value = $null; Problem = $null }
        $result = Get-Answer $pc
        $result.Findings[0].Text | Should -Be 'OneDrive isn''t signed in to a work account'
        $result.Unseen | Should -BeNullOrEmpty
    }
    It 'does not call a folder kept on a server unprotected' {
        $result = Get-Answer (New-Pc -Folders @{ Desktop = '\\fs01\home$\jonas\Desktop'; Documents = "$script:Root\Documents"; Pictures = "$script:Root\Pictures" })
        $result.Findings | Should -BeNullOrEmpty
        $result.Fine | Should -Contain 'Desktop is kept on a network share, \\fs01\home$\jonas\Desktop, not only on this PC.'
        $result.Fine | Should -Not -Contain 'Desktop, Documents and Pictures are backed up by OneDrive.'
    }
    It 'says when only a personal account is signed in' {
        $result = Get-Answer (New-Pc -Accounts @([pscustomobject]@{ Kind = 'personal'; Email = ''; Folder = '%USERPROFILE%\OneDrive' }))
        $result.Findings[0].Text | Should -Be 'OneDrive isn''t signed in to a work account'
        $result.Facts[1].Note | Should -Be 'a personal account'
    }
    It 'tells a nearly full disk' {
        (Get-Answer (New-Pc -Disk @{ Letter = 'C:'; Free = [long] 3GB; Size = [long] 250GB })).Findings[0].Text | Should -Be 'The disk OneDrive uses is nearly full: 3 GB free'
    }
    It 'lists paths too long for Office, with their full length' {
        $finding = (Get-Answer (New-Pc -Scans @(New-Scan -Long @('a\b.docx')))).Findings[0]
        $finding.Text | Should -Be '1 file or folder with a path longer than 260 characters'
        $finding.Items[0].Name | Should -Be "$('a\b.docx'.Length + $script:Root.Length) characters"
    }
    It 'warns past the number of items Microsoft recommends' {
        (Get-Answer (New-Pc -Scans @(New-Scan -Items 300001))).Findings[0].Text | Should -Be 'More than 300,000 items in OneDrive'
        (Get-Answer (New-Pc -Scans @(New-Scan -Items 300000))).Findings | Should -BeNullOrEmpty
    }
    It 'finds Outlook data files inside OneDrive' {
        (Get-Answer (New-Pc -Scans @(New-Scan -Pst @([pscustomobject]@{ Path = 'x.pst'; Bytes = 1GB })))).Findings[0].Text | Should -Be '1 Outlook data file (PST) inside OneDrive'
    }
    It 'names the known folders kept only on the PC' {
        $result = Get-Answer (New-Pc -Folders @{ Desktop = '%USERPROFILE%\Desktop'; Documents = '%USERPROFILE%\Documents'; Pictures = "$script:Root\Pictures" })
        $result.Findings[0].Text | Should -Be 'Not backed up by OneDrive: Desktop, Documents'
        ($result.Facts | Where-Object Name -EQ 'Kept in OneDrive').Note | Should -Be 'Pictures'
    }
    It 'does not mistake a folder with a longer name for one inside OneDrive' {
        Test-Inside '%USERPROFILE%\OneDrive - Contoso Old\Desktop' @($script:Root) | Should -BeFalse
        Test-Inside "$script:Root\Desktop" @($script:Root) | Should -BeTrue
        Test-Inside $script:Root.ToLowerInvariant() @($script:Root) | Should -BeTrue
    }
    It 'puts the demo steps in order' {
        ((Get-Answer (Get-DemoFacts -Now $script:Now)).Findings | ForEach-Object Rank) -join ',' | Should -Be '25,35,40'
    }
    It 'keeps addresses, folders and file names off the screen' {
        $result = Get-Answer (Get-DemoFacts -Now $script:Now)
        $screen = ($result.Facts | ForEach-Object { "$($_.Name) $($_.Note)" }) + ($result.Findings | ForEach-Object { $_.Text; $_.Do }) -join ' '
        $screen | Should -Not -Match 'Contoso|jonas|Northwind|archive'
    }
    It 'says what it could not check' {
        $pc = New-Pc; $pc['Accounts'] = @{ Ok = $false; Value = $null; Problem = 'no OneDrive settings' }
        (Get-Answer $pc).Unseen.Name | Should -Contain 'Accounts'
    }
    It 'measures a real folder, telling long paths and PST files apart' {
        $deep = Join-Path $TestDrive ('x' * 120)
        $deeper = Join-Path $deep ('y' * 120)
        New-Item -ItemType Directory -Path $deeper -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $deeper 'note.txt') -Value 'hi'
        Set-Content -LiteralPath (Join-Path $TestDrive 'old.pst') -Value 'pst'
        $scan = Measure-OneDriveFolder $TestDrive
        $scan.Items | Should -Be 4
        $scan.Pst[0].Path | Should -Be 'old.pst'
        $long = @($scan.Long)
        ($long.Count -ge 1 -or (Join-Path $deeper 'note.txt').Length -le 260) | Should -BeTrue
    }

    Context 'the page and the screen' {
        It 'runs the demo' {
            $screen = (& $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'demo.html')) -join "`n"
            $screen | Should -Match '^Demo: this PC'
            $screen | Should -Match 'longer than 260'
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
            ConvertTo-Page -Result (Get-Answer (New-Pc -Scans @(New-Scan -Long @('<script>x</script>.docx')))) -Now $script:Now | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
        }
        It 'does not overwrite a page unless told to' {
            $out = Join-Path $TestDrive 'there.html'; Set-Content -LiteralPath $out -Value 'mine'
            { & $script:ScriptPath -Demo -OutFile $out } | Should -Throw '*already there*'
        }
    }

    Context 'read-only' {
        BeforeAll {
            $script:Rules = @{
                AlsoAllowed = 'Get-ChildItem', 'Get-ItemProperty', 'Get-Item', 'Get-Process', 'Get-CimInstance', 'Split-Path'
                AlsoTypes   = 'double', 'long', 'Environment', 'System.StringComparison'
                AlsoMethods = 'ExpandEnvironmentVariables', 'StartsWith', 'TrimEnd', 'TrimStart', 'Substring'
            }
        }
        It 'uses only what is on the allowed list' { Find-WriteRisk -Code $script:Code @script:Rules | Should -BeNullOrEmpty }
        It 'would catch <Bad>' -ForEach @(
            @{ Bad = 'Start-Process OneDrive.exe' }
            @{ Bad = 'Stop-Process -Name OneDrive' }
            @{ Bad = 'Remove-Item -LiteralPath $folder -Recurse' }
            @{ Bad = 'attrib.exe +U -P $file' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
