# Made-up groups only. Run with: Invoke-Pester ./tests
Describe 'ownerless-groups' {
    BeforeAll {
        $script:ScriptPath = Join-Path $PSScriptRoot '../skills/ownerless-groups/scripts/ownerless-groups.ps1'
        $script:Code = Get-Content -LiteralPath $script:ScriptPath -Raw
        . (Join-Path $PSScriptRoot 'ReadOnlyGuard.ps1')

        # Load the functions without running the script.
        $body = $script:Code.Substring($script:Code.IndexOf('$script:DemoAnswers = $null'))
        . ([scriptblock]::Create($body.Substring(0, $body.IndexOf('# ---- Run it ----'))))

        $script:Now = [datetime]::new(2026, 6, 1, 9, 0, 0, [DateTimeKind]::Utc)
        function New-Group {
            # Kind is Team, Group, Security, Mail or Synced. Owners are ids; u-off-* ones are switched off.
            param([string] $Id = 'g-1', [string] $Name = 'Thing', [string] $Kind = 'Team', [string[]] $Owners = @())
            [pscustomobject]@{
                id = $Id; displayName = $Name
                groupTypes = @(if ($Kind -in 'Team', 'Group') { 'Unified' })
                resourceProvisioningOptions = @(if ($Kind -eq 'Team') { 'Team' })
                mailEnabled = $Kind -in 'Team', 'Group', 'Mail'
                securityEnabled = $Kind -in 'Security', 'Synced'
                onPremisesSyncEnabled = if ($Kind -eq 'Synced') { $true } else { $null }
                owners = @($Owners | ForEach-Object { [pscustomobject]@{ id = $_; displayName = "Person $_" } })
            }
        }
        function Get-Answer {
            param([object[]] $Groups = @(), [string[]] $Off = @('u-off-1', 'u-off-2'), [switch] $NoUsers)
            $answers = @{ '/v1.0/groups' = [pscustomobject]@{ value = $Groups } }
            if (-not $NoUsers) { $answers['/v1.0/users'] = [pscustomobject]@{ value = @($Off | ForEach-Object { [pscustomobject]@{ id = $_ } }) } }
            $script:DemoAnswers = $answers
            try { Get-Result -Now $script:Now } finally { $script:DemoAnswers = $null }
        }
    }

    Context 'who looks after it' {
        It 'finds a team with no owner' {
            (Get-Answer (New-Group)).Findings[0].Text | Should -Be '1 team has no owner'
        }
        It 'names both kinds when a team and a group have no owner' {
            (Get-Answer @((New-Group -Id 'g-1'), (New-Group -Id 'g-2' -Kind Group))).Findings[0].Text | Should -Be '1 team and 1 Microsoft 365 group have no owner'
        }
        It 'finds a team whose only owners are switched off' {
            $result = Get-Answer (New-Group -Owners 'u-off-1', 'u-off-2')
            $result.Findings[0].Text | Should -Be '1 team only has owners who are switched off'
            $result.Findings[0].Items[0].Note | Should -Match 'Person u-off-1'
        }
        It 'counts a team as fine if one owner can still sign in' {
            $result = Get-Answer (New-Group -Owners 'u-off-1', 'u-1', 'u-2')
            $result.Findings | Should -BeNullOrEmpty
            $result.Orphans | Should -Be 0
        }
        It 'warns about a team hanging on one owner' {
            (Get-Answer (New-Group -Owners 'u-1')).Findings[0].Text | Should -Be '1 team hangs on one owner'
        }
        It 'keeps security groups with no owner low, and never warns about one owner on them' {
            $result = Get-Answer @((New-Group -Id 'g-1' -Kind Security), (New-Group -Id 'g-2' -Kind Security -Owners 'u-1'))
            $result.Findings.Count | Should -Be 1
            $result.Findings[0].Rank | Should -Be 40
            $result.Orphans | Should -Be 0
        }
        It 'leaves out <Kind> groups, whose owners are kept elsewhere' -ForEach @(@{ Kind = 'Mail' }, @{ Kind = 'Synced' }) {
            $result = Get-Answer (New-Group -Kind $Kind)
            $result.Findings | Should -BeNullOrEmpty
            $result.Looked -join ' ' | Should -Match '1 group left out'
        }
        It 'puts Teams first' {
            $result = Get-Answer @((New-Group -Id 'g-1' -Name 'Aaa group' -Kind Group), (New-Group -Id 'g-2' -Name 'Zzz team'))
            $result.Findings[0].Items[0].Name | Should -Be 'Zzz team'
        }
    }

    Context 'when a read fails' {
        It 'says so, and still checks for no owner at all, if switched-off accounts cannot be read' {
            $result = Get-Answer @((New-Group -Id 'g-1'), (New-Group -Id 'g-2' -Owners 'u-off-1')) -NoUsers
            $result.Findings[0].Text | Should -Be '1 team has no owner'
            $result.Unseen.Name | Should -Contain 'Owners who are switched off'
        }
        It 'stops if the groups cannot be listed' {
            $script:DemoAnswers = @{}
            try { { Get-Result -Now $script:Now } | Should -Throw '*list the groups*' } finally { $script:DemoAnswers = $null }
        }
    }

    Context 'the page and the screen' {
        It 'keeps names off the screen, and in the page' {
            $out = Join-Path $TestDrive 'demo.html'
            $screen = (& $script:ScriptPath -Demo -OutFile $out) -join "`n"
            $screen | Should -Match '^Demo: this company'
            foreach ($name in 'Summer', 'Lyon', 'Marta', 'Ana Silva', 'Design Share') { $screen | Should -Not -Match $name }
            Get-Content -LiteralPath $out -Raw | Should -Match 'Summer Campaign 2026'
        }
        It 'fills in every word on the page' {
            & $script:ScriptPath -Demo -OutFile (Join-Path $TestDrive 'words.html') | Out-Null
            Get-Content -LiteralPath (Join-Path $TestDrive 'words.html') -Raw | Should -Not -Match '\$script:|\$\(|\$[A-Za-z]'
        }
        It 'never says all clear' {
            $page = ConvertTo-Page -Result (Get-Answer (New-Group -Owners 'u-1', 'u-2')) -Now $script:Now
            $page | Should -Match 'never looks at'
            $page | Should -Not -Match 'all clear'
        }
        It 'makes names safe and loads nothing from the internet' {
            $page = ConvertTo-Page -Result (Get-Answer (New-Group -Name '<script>x</script>')) -Now $script:Now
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
            @{ Bad = 'Invoke-MgGraphRequest -Method POST -Uri /v1.0/groups/x/owners/$ref' }
            @{ Bad = 'New-MgGroupOwnerByRef -GroupId x' }
            @{ Bad = 'Invoke-RestMethod https://example.com' }
        ) { Find-WriteRisk -Code ($script:Code + "`n$Bad") @script:Rules | Should -Not -BeNullOrEmpty }
        It 'asks for read permissions only' { $script:GraphScopes | ForEach-Object { $_ | Should -Match '\.Read\.All$' } }
        It 'sticks to plain characters, so old PowerShell reads it right' { $script:Code | Should -Not -Match '[^\x00-\x7F]' }
    }
}
