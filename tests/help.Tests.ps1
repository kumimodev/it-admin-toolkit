# Checks that Get-Help works for every script, and that each is ready for the PowerShell Gallery.
Describe 'help and version' {
    BeforeDiscovery {
        $root = Join-Path $PSScriptRoot '..'
        $script:Scripts = @(Get-ChildItem -Path (Join-Path $root 'skills/*/scripts/*.ps1') | ForEach-Object { @{ Name = $_.BaseName; Path = $_.FullName; Gallery = $true } })
        $script:Scripts += @{ Name = 'check-all'; Path = (Join-Path $root 'check-all.ps1'); Gallery = $false }
    }
    BeforeAll {
        $log = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../CHANGELOG.md') -Raw
        $script:Latest = [regex]::Match($log, '(?m)^## (\d+\.\d+\.\d+)').Groups[1].Value
    }

    It '<Name> has help that Get-Help can read, with a demo example' -ForEach $script:Scripts {
        $help = Get-Help -Name $Path -Full
        $help.Synopsis | Should -Not -Match "^$([regex]::Escape($Name))\.ps1 \["
        $help.Synopsis.Length | Should -BeGreaterThan 20
        (@($help.examples.example).code -join ' ') | Should -Match '-Demo'
    }
    It '<Name> carries Gallery details, with the version from the change log' -ForEach @($script:Scripts | Where-Object { $_.Gallery }) {
        $code = Get-Content -LiteralPath $Path -Raw
        $code | Should -Match '(?m)^<#PSScriptInfo'
        [regex]::Match($code, '(?m)^\.VERSION (\S+)').Groups[1].Value | Should -Be $script:Latest
        $code | Should -Match '(?m)^\.GUID [0-9a-f-]{36}\r?$'
        if (Get-Command -Name Test-ScriptFileInfo -ErrorAction SilentlyContinue) {
            (Test-ScriptFileInfo -Path $Path).Name | Should -Be $Name
        }
    }
}
