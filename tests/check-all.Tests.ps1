# Made-up data only. Run with: Invoke-Pester ./tests
Describe 'check-all' {
    BeforeAll {
        $script:Root = Join-Path $PSScriptRoot '..'
        $script:ScriptPath = Join-Path $script:Root 'check-all.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Names from the demos. None of them may reach the screen or the front page.
        $script:Names = 'Payroll', 'Priya', 'Summer Campaign', 'Marta', 'LT-0142', 'oskar', 'Lars', 'Expenses Portal'

        $script:Out = Join-Path $TestDrive 'demo'
        $script:Screen = (& $script:ScriptPath -Demo -Folder $script:Out 6>$null) -join "`n"
        $script:Index = Get-Content -LiteralPath (Join-Path $script:Out 'index.html') -Raw

        # The six checks it runs, read from the script itself.
        $script:Listed = @([regex]::Matches($script:Code, "Name = '([a-z-]+)'") | ForEach-Object { $_.Groups[1].Value })
    }

    It 'runs the six tenant-wide checks' {
        $script:Listed | Sort-Object | Should -Be @('admin-sign-in', 'ai-app-access', 'app-secrets', 'ownerless-groups', 'quiet-devices', 'unused-accounts')
    }
    It 'saves a page for each, and a front page that links to them' {
        foreach ($name in $script:Listed) {
            Join-Path $script:Out "$name.html" | Should -Exist
            $script:Index | Should -Match ([regex]::Escape("href=""$name.html"""))
        }
    }
    It 'adds up what the checks found' {
        $script:Index | Should -Match '<h1>\d+ things to look at, across 6 checks</h1>'
    }
    It 'keeps names off the screen and the front page' {
        $script:Screen | Should -Match '^Demo: this company'
        foreach ($name in $script:Names) {
            $script:Screen | Should -Not -Match $name
            $script:Index | Should -Not -Match $name
        }
    }
    It 'loads nothing from the internet, and never says all clear' {
        $script:Index | Should -Not -Match '<(script|link|img|iframe)|url\(|@import'
        $script:Index | Should -Not -Match 'all clear'
    }
    It 'will not reuse a folder, so no earlier pages get replaced' {
        { & $script:ScriptPath -Demo -Folder $script:Out 6>$null } | Should -Throw '*already there*'
    }
    It 'carries on and says so when one check fails' {
        $copy = Join-Path $TestDrive 'copy'
        Copy-Item -Path $script:Root -Destination $copy -Recurse
        Set-Content -LiteralPath (Join-Path $copy 'skills/app-secrets/scripts/app-secrets.ps1') -Value "param([switch] `$Demo, [string] `$OutFile, [switch] `$PassThru)`nthrow 'made-up failure'"
        $screen = (& (Join-Path $copy 'check-all.ps1') -Demo -Folder (Join-Path $TestDrive 'broken') 6>$null) -join "`n"
        $screen | Should -Match "app-secrets: didn't run. made-up failure"
        $screen | Should -Match 'quiet-devices: \d+ things'
        Get-Content -LiteralPath (Join-Path $TestDrive 'broken/index.html') -Raw | Should -Match "1 check didn&#39;t run"
    }

    Context 'read-only' {
        BeforeAll {
            $script:Risks = @(Find-WriteRisk -Code $script:Code -AlsoAllowed 'Get-MgContext', 'Connect-MgGraph', 'Disconnect-MgGraph', 'Write-Host', 'New-Item', 'Measure-Object')
        }
        It 'only runs the toolkit''s own checks, each with its own read-only test' {
            $script:Risks | Should -HaveCount 1
            $script:Risks[0] | Should -Match 'runs a command that is only known at run time: & \$path @options$'
            $script:Code | Should -Match ([regex]::Escape('$path = Join-Path $PSScriptRoot "skills/$($check.Name)/scripts/$($check.Name).ps1"'))
        }
        It 'asks for every permission the checks need, and only read ones' {
            foreach ($name in $script:Listed) {
                $check = Get-Content -LiteralPath (Join-Path $script:Root "skills/$name/scripts/$name.ps1") -Raw
                $block = [regex]::Match($check, '(?s)\$script:GraphScopes = @\((.*?)\)').Groups[1].Value
                foreach ($scope in [regex]::Matches($block, "'([A-Za-z.]+)'") | ForEach-Object { $_.Groups[1].Value }) {
                    $script:Code | Should -Match ([regex]::Escape("'$scope'")) -Because "$name asks for $scope"
                }
            }
            $block = [regex]::Match($script:Code, '(?s)\$script:GraphScopes = @\((.*?)\)').Groups[1].Value
            [regex]::Matches($block, "'([A-Za-z.]+)'") | ForEach-Object { $_.Groups[1].Value | Should -Match '\.Read\.All$' }
        }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
