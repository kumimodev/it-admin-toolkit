# On a real PC any one read can fail: a stopped service, a locked key, a missing log.
# Each PC script must then still finish, and must not report a problem from the part it couldn't read.
Describe 'one failed read' {
    BeforeDiscovery {
        $root = Join-Path $PSScriptRoot '..'
        $script:Cases = @(foreach ($file in Get-ChildItem -Path (Join-Path $root 'skills/*/scripts/*.ps1')) {
                $code = Get-Content -LiteralPath $file.FullName -Raw
                if ($code -notmatch 'function Get-DemoFacts' -or $code -notmatch 'param\(\[hashtable\] \$Pc') { continue }
                @{ Name = $file.BaseName; Path = $file.FullName }
            })
    }

    It '<Name> finishes when any one part fails' -ForEach $script:Cases {
        $code = Get-Content -LiteralPath $Path -Raw
        $body = $code.Substring($code.IndexOf('$script:Learn = '))
        $body = $body.Substring(0, $body.IndexOf('# ---- Run it ----'))
        $test = [scriptblock]::Create($body + @'

$now = [datetime]::new(2026, 6, 1, 9, 0, 0)
$first = Get-DemoFacts -Now $now
$parts = @(foreach ($key in $first.Keys) {
        $value = $first[$key]
        if ($value -is [hashtable] -and $value.ContainsKey('Ok')) { , @($key) }
        elseif ($value -is [hashtable]) { foreach ($inner in $value.Keys) { if ($value[$inner] -is [hashtable] -and $value[$inner].ContainsKey('Ok')) { , @($key, $inner) } } }
    })
foreach ($part in $parts) {
    foreach ($broken in @{ Ok = $false; Value = $null; Problem = 'locked' }) {
        $pc = Get-DemoFacts -Now $now
        if ($part.Count -eq 1) { $pc[$part[0]] = $broken } else { $pc[$part[0]][$part[1]] = $broken }
        try { $null = ConvertTo-Page -Result (Get-Result -Pc $pc -Now $now) -Now $now }
        catch { "$($part -join '.'): $($_.Exception.Message)" }
    }
}
'@)
        @(& { . $test }) | Should -BeNullOrEmpty
    }

    It '<Name> says nothing about <Part> when it could not read it' -ForEach @(
        @{ Name = 'crash-check'; Part = 'Hardware'; Not = 'hardware error' }
        @{ Name = 'crash-check'; Part = 'Restarts'; Not = 'without warning' }
        @{ Name = 'network-check'; Part = 'Hosts'; Not = 'hosts file' }
        @{ Name = 'printer-check'; Part = 'Errors'; Not = 'print error' }
        @{ Name = 'onedrive-check'; Part = 'Scans'; Not = '260 characters|PST' }
    ) {
        $code = Get-Content -LiteralPath (Join-Path $PSScriptRoot "../skills/$Name/scripts/$Name.ps1") -Raw
        $body = $code.Substring($code.IndexOf('$script:Learn = '))
        $body = $body.Substring(0, $body.IndexOf('# ---- Run it ----'))
        $test = [scriptblock]::Create("param(`$Part)`n" + $body + @'

$now = [datetime]::new(2026, 6, 1, 9, 0, 0)
$pc = Get-DemoFacts -Now $now
$pc[$Part] = @{ Ok = $false; Value = $null; Problem = 'locked' }
$result = Get-Result -Pc $pc -Now $now
@($result.Findings | ForEach-Object Text)
'@)
        $texts = @(& $test $Part)
        $texts | Should -Not -BeNullOrEmpty
        ($texts -join "`n") | Should -Not -Match $Not
    }
}
