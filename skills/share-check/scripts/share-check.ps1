#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.1
.GUID e01dd73a-8348-52a6-8333-4e49cc2b80c0
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows SMB FileShare MappedDrive NetworkDrive Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"I can't get to the shared drive." This checks every mapped network drive on a PC, step by step: can the server's name be found, does it answer, can you open the share, and is an old saved password in the way.

.DESCRIPTION
Run it on the PC, as the person who can't reach the drive, since mapped drives are per person.
For each mapped drive, and any share you add with -Path, it looks up the server's name, knocks
on the file-sharing port (445) and closes it straight away, then tries to list the top of the
share to tell "no answer" from "no access". It also checks Windows' saved passwords for each
server, by name only, since an old saved password after a password change is a common cause.

It only reads. It doesn't map, remove or reconnect a drive, and never shows a password.

.PARAMETER Path
Extra shares to check that aren't mapped, like \\fs01\sales.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects.

.EXAMPLE
./share-check.ps1 -Demo

.EXAMPLE
./share-check.ps1 -Path \\fs01\sales

.LINK
https://kumimo.dev
#>
[CmdletBinding()]
param(
    [ValidatePattern('^\\\\[^\\]+\\[^\\]+')] [string[]] $Path = @(),
    [switch] $Demo,
    [string] $OutFile,
    [switch] $Force,
    [switch] $PassThru
)

$script:Learn = 'https://learn.microsoft.com'
$script:Title = 'Shared drives'
$script:Names = 'your company''s file servers and shares'
$script:CredentialHelp = 'https://support.microsoft.com/en-us/windows/accessing-credential-manager-1b5c916a-6a16-889f-8581-fc16e8165ac0'

# How long to wait for a server, in milliseconds.
$script:Wait = 3000

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Who has permission on the share. The server''s owner, or your IT team, can see that.'
    'Folders deeper in the share. It only lists the top.'
    'OneDrive and SharePoint libraries synced to the PC'
    'Drives that a script or Group Policy maps at sign-in but hasn''t mapped yet'
    'Whether the VPN is the right one. network-check in this toolkit looks at the connection itself.'
    'Other people who use this PC. It reads the drives of whoever runs it.'
)

# ---- Reading this PC ----

function Read-Part {
    # Runs one read. If it fails we keep the reason, so one locked door never hides the rest.
    param([scriptblock] $Read)

    try { @{ Ok = $true; Value = (& $Read); Problem = $null } }
    catch {
        $reason = "$($_.Exception.Message)".Trim()
        if ($reason -match 'denied|not allowed|unauthori[sz]ed|elevat') { $reason = 'Windows wants an administrator for this' }
        @{ Ok = $false; Value = $null; Problem = $reason }
    }
}

function Test-Server {
    # Looks up one name, then opens a connection to port 445 and closes it straight away. Sends no data.
    param([string] $Server)

    $check = @{ Server = $Server; Found = $false; Open = $false }
    try { $null = [System.Net.Dns]::GetHostAddresses($Server); $check.Found = $true }
    catch { return $check }

    $client = [System.Net.Sockets.TcpClient]::new()
    try { $check.Open = [bool] ($client.ConnectAsync($Server, 445).Wait($script:Wait) -and $client.Connected) }
    catch { $check.Open = $false }
    finally { $client.Dispose() }
    $check
}

function Test-Share {
    # Lists the top of the share, to tell "no access" from "fine". Only reads.
    param([string] $Share)
    try { $null = Get-ChildItem -LiteralPath $Share -ErrorAction Stop | Select-Object -First 1; 'ok' }
    catch {
        if ($_.Exception -is [System.UnauthorizedAccessException] -or "$($_.Exception.Message)" -match 'denied') { 'denied' }
        else { 'failed' }
    }
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    param([string[]] $Extra)
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC that can''t reach the drive. To see what it does, add -Demo.' }

    $drives = Read-Part {
        $seen = @{}
        foreach ($connection in @(Get-CimInstance -ClassName Win32_NetworkConnection -ErrorAction Stop)) {
            if ($connection.RemoteName -notmatch '^\\\\') { continue }
            $seen[$connection.RemoteName + '|' + $connection.LocalName] = [pscustomobject]@{ Letter = [string] $connection.LocalName; Share = [string] $connection.RemoteName; State = [string] $connection.ConnectionState; Saved = [bool] $connection.Persistent }
        }
        # Drives saved to reconnect at sign-in, even if Windows hasn't reconnected them.
        foreach ($key in Get-ChildItem -LiteralPath 'HKCU:\Network' -ErrorAction SilentlyContinue) {
            $value = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
            $letter = "$($key.PSChildName.ToUpperInvariant()):"
            if ($value.RemotePath -and -not ($seen.Values | Where-Object { $_.Letter -eq $letter })) {
                $seen[$value.RemotePath + '|' + $letter] = [pscustomobject]@{ Letter = $letter; Share = [string] $value.RemotePath; State = 'Not connected'; Saved = $true }
            }
        }
        foreach ($share in $Extra) { $seen[$share + '|'] = [pscustomobject]@{ Letter = ''; Share = $share; State = 'Not mapped'; Saved = $false } }
        @($seen.Values | Sort-Object Letter, Share)
    }

    $servers = @($drives.Value | ForEach-Object { ($_.Share -split '\\')[2] } | Where-Object { $_ } | Sort-Object -Unique)
    @{
        Drives  = $drives
        Servers = Read-Part { @(foreach ($server in $servers) { [pscustomobject] (Test-Server $server) }) }
        Access  = Read-Part {
            $open = @{}
            foreach ($drive in $drives.Value) { $open[$drive.Share] = $null }
            foreach ($share in @($open.Keys)) {
                $server = ($share -split '\\')[2]
                # Only try shares whose server answered, so a missing server doesn't make it wait.
                $answer = Test-Server $server
                $open[$share] = if ($answer.Open) { Test-Share $share } else { 'skipped' }
            }
            $open
        }
        Saved   = Read-Part {
            @(cmdkey.exe /list | ForEach-Object { if ("$_" -match 'target=(.+)$') { $Matches[1].Trim() } } | Sort-Object -Unique)
        }
    }
}

# ---- Working out what it means ----

function New-Finding {
    # Text and Do are shown on screen, so they never hold a name. Names go in Why and Items, which stay in the page.
    param([int] $Rank, [string] $Text, [string] $Why, [object[]] $Items = @(), [string[]] $Do = @(), [string] $Link, [string] $LinkText)
    [pscustomobject]@{ Rank = $Rank; Text = $Text; Why = $Why; Items = $Items; Do = $Do; Link = $Link; LinkText = $LinkText }
}

function New-Note { param([string] $Name, [string] $Note) [pscustomobject]@{ Name = $Name; Note = $Note } }

function Get-Count { param([int] $Number, [string] $One, [string] $Many = "${One}s") if ($Number -eq 1) { "1 $One" } else { "$Number $Many" } }

function Join-Name {
    param([string[]] $Name, [int] $Max = 3)
    $shown = @($Name | Select-Object -First $Max)
    if ($Name.Count -gt $Max) { "$($shown -join ', ') and $($Name.Count - $Max) more" } else { $shown -join ', ' }
}


function ConvertTo-Day {
    # CIM gives dates as dates, the update list sometimes as text, and the demo as text.
    param($Value)
    if (-not $Value) { return $null }
    if ($Value -is [datetime]) { return $Value }
    try { [datetime]::Parse([string] $Value, [cultureinfo]::InvariantCulture) } catch { $null }
}

function Format-Day {
    param($Date)
    if (-not $Date) { return 'unknown' }
    $Date.ToString('d MMM yyyy', [cultureinfo]::InvariantCulture)
}

function Format-Gb { param($Bytes) '{0:0.#} GB' -f ([double] $Bytes / 1GB) }

function Get-Ago {
    param([datetime] $Then, [datetime] $Now)
    $days = [int] [math]::Floor(($Now - $Then).TotalDays)
    if ($days -lt 1) { 'today' } else { "$(Get-Count $days 'day') ago" }
}


function Get-ServerName { param([string] $Share) ($Share -split '\\')[2] }

function Get-Result {
    param([hashtable] $Pc, [datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $named = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Drives', 'Servers', 'Access', 'Saved') { if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) } }

    $drives = @($Pc.Drives.Value | Where-Object { $null -ne $_ })
    $servers = @{}
    foreach ($server in @($Pc.Servers.Value | Where-Object { $null -ne $_ })) { $servers[$server.Server] = $server }
    $access = if ($Pc.Access.Value) { $Pc.Access.Value } else { @{} }
    $saved = @($Pc.Saved.Value | Where-Object { $null -ne $_ })

    # ---- The facts ----
    foreach ($drive in $drives) {
        $server = $servers[(Get-ServerName $drive.Share)]
        $status = if (-not $server) { 'not checked' }
        elseif (-not $server.Found) { 'server name not found' }
        elseif (-not $server.Open) { 'server not answering' }
        elseif ($access[$drive.Share] -eq 'denied') { 'no access' }
        elseif ($access[$drive.Share] -eq 'ok') { 'opens fine' }
        else { 'server answers, share won''t open' }
        $label = if ($drive.Letter) { "Drive $($drive.Letter)" } else { 'Share' }
        $facts.Add((New-Note $label "$($drive.Share): $status$(if ($drive.State -and $drive.State -ne 'Connected' -and $drive.State -ne 'Not mapped') { " (Windows says: $($drive.State.ToLowerInvariant()))" })"))
    }
    if ($Pc.Drives.Ok -and -not $drives.Count) { $facts.Add((New-Note 'Mapped drives' 'none for this person. Add -Path \\server\share to check one.')) }
    if ($Pc.Saved.Ok) { $facts.Add((New-Note 'Saved passwords in Windows' "$(Get-Count $saved.Count 'entry' 'entries'), names only, no passwords read")) }

    # ---- What to fix ----
    $lost = @($servers.Values | Where-Object { -not $_.Found })
    if ($lost.Count) {
        $findings.Add((New-Finding -Rank 10 -Text "$(Get-Count $lost.Count 'server') can't be found by name: $(($lost.Server | Sort-Object) -join ', ')" -Why 'The PC can''t look up the server''s address. Off the office network, that usually means the VPN isn''t connected.' -Do @(
                    'Connect the VPN if working from home, then try again.'
                    'Check the server''s name with your IT team: it may have been renamed or moved.'
                    'Run network-check from this toolkit to see if name lookups work at all.'
                )))
    }

    $silent = @($servers.Values | Where-Object { $_.Found -and -not $_.Open })
    if ($silent.Count) {
        $findings.Add((New-Finding -Rank 15 -Text "$(Get-Count $silent.Count 'server') found but not answering on the file-sharing port: $(($silent.Server | Sort-Object) -join ', ')" -Why 'File sharing uses port 445. No answer means the server is off, a firewall is in the way, or the VPN doesn''t reach it.' -Do @(
                    'Check whether colleagues can reach it. If nobody can, the server is the problem: tell your IT team.'
                    'If only this PC can''t, check the VPN, and that no security app blocks file sharing.'
                ) -Link "$script:Learn/en-us/troubleshoot/windows-server/networking/service-overview-and-network-port-requirements" -LinkText 'Windows ports, including SMB on 445'))
    }

    $denied = @($drives | Where-Object { $access[$_.Share] -eq 'denied' })
    if ($denied.Count) {
        $findings.Add((New-Finding -Rank 20 -Text "No access to $(Get-Count $denied.Count 'share'): $(($denied | ForEach-Object { if ($_.Letter) { "$($_.Letter) $($_.Share)" } else { $_.Share } }) -join ', ')" -Why 'The server answered, but turned this person away.' -Do @(
                    'Ask the share''s owner, or your IT team, to give access. Usually that means adding the person to a group.'
                    'If they were added recently, sign out of Windows and back in: group changes only count from the next sign-in.'
                    'If a saved password for this server is listed below, it may be old. See that line.'
                )))
    }

    $stuck = @($drives | Where-Object { $_.Letter -and $_.State -ne 'Connected' -and $servers[(Get-ServerName $_.Share)].Open -and $access[$_.Share] -ne 'denied' })
    if ($stuck.Count) {
        $findings.Add((New-Finding -Rank 25 -Text "$(Get-Count $stuck.Count 'drive') not connected, though the server answers: $(($stuck.Letter) -join ', ')" -Why 'Windows didn''t reconnect it at sign-in, often because the network or VPN came up after Windows tried.' -Do @(
                    'Open the drive in File Explorer: that usually reconnects it.'
                    'If it asks for a password, use the work account. If it still fails, check the saved password line below.'
                ) -Link 'https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-networkconnection' -LinkText 'How Windows reports mapped drives'))
    }

    $serverNames = @($servers.Keys)
    $match = @($saved | Where-Object { $entry = $_; $serverNames | Where-Object { $entry -ieq $_ -or $entry -ilike "$_.*" -or $entry -ilike "*$_" } })
    if ($match.Count) {
        $findings.Add((New-Finding -Rank 30 -Text "Windows has a saved password for $(Get-Count $match.Count 'of these servers' 'of these servers')" -Why 'If the person''s password changed since, Windows keeps trying the old one, which can lock the account or block the drive.' -Items @($match | ForEach-Object { New-Note 'Saved password for' $_ }) -Do @(
                    'If the password changed recently: Control Panel, Credential Manager, Windows Credentials, find the server, Edit, and put in the new one. Or Remove it and sign in again when asked.'
                ) -Link $script:CredentialHelp -LinkText 'Credential Manager'))
    }

    $byAddress = @($drives | Where-Object { (Get-ServerName $_.Share) -match '^\d{1,3}(\.\d{1,3}){3}$' })
    if ($byAddress.Count) {
        $findings.Add((New-Finding -Rank 40 -Text "$(Get-Count $byAddress.Count 'drive') mapped by address, not by name" -Why 'If the server ever gets a new address, the drive breaks. A name keeps working.' -Do @('Ask your IT team for the server''s name and map the drive with that instead.')))
    }

    if ($drives.Count -and -not $findings.Count) { $fine.Add('Every share opened fine from this PC.') }
    $ok = @($drives | Where-Object { $access[$_.Share] -eq 'ok' })
    if ($ok.Count -and $findings.Count) { $fine.Add("$(Get-Count $ok.Count 'share') opened fine.") }

    $looked = @(
        'Every network drive mapped for whoever runs it, including ones saved to reconnect at sign-in, plus any share given with -Path'
        'For each server: whether its name can be looked up, and whether it answers on port 445. The connection is closed straight away and no data is sent'
        'For each share whose server answered: whether the top of it can be listed'
        'The names of passwords Windows has saved for servers. No password is read'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts; Named = $named }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'thing') in the way of the shared drives"
        'In the order a help desk would check them. Click a line for what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some parts couldn't be checked" } else { 'Every shared drive opens from this PC' }
        'If one still misbehaves, check deeper folders and permissions, which this tool doesn''t look at.'
    }
}

function Protect { param([string] $Text) [System.Net.WebUtility]::HtmlEncode($Text) }

function ConvertTo-Page {
    param([hashtable] $Result, [datetime] $Now, [switch] $Demo)

    $findings = @($Result.Findings)
    $unseen = @($Result.Unseen)

    $headline, $purpose = Get-Headline -Result $Result -Findings $findings -Unseen $unseen

    $page = [System.Text.StringBuilder]::new()
    $add = { param($Line) $null = $page.AppendLine($Line) }

    & $add '<!DOCTYPE html>'
    & $add '<html lang="en-GB"><head><meta charset="utf-8">'
    & $add '<meta name="viewport" content="width=device-width, initial-scale=1">'
    & $add '<meta name="robots" content="noindex">'
    & $add "<title>$script:Title</title>"
    & $add "<style>$script:ReportStyle</style></head><body><main>"

    if ($Demo) { & $add '<p class="demo">Demo. This PC and everything on it are made up.</p>' }
    & $add "<h1>$headline</h1><p class=""purpose"">$purpose</p>"
    if ($unseen.Count -gt 0) {
        & $add "<p class=""alert""><a href=""#unchecked"">$(Get-Count $unseen.Count 'thing') couldn't be checked</a>, so this list may be missing something.</p>"
    }

    if ($Result.Facts.Count -or $Result.Named.Count) {
        & $add '<table class="facts"><tbody>'
        foreach ($fact in @($Result.Facts) + @($Result.Named)) { & $add "<tr><th>$(Protect $fact.Name)</th><td>$(Protect $fact.Note)</td></tr>" }
        & $add '</tbody></table>'
    }

    if ($findings.Count -gt 0) {
        & $add '<ol class="steps">'
        foreach ($finding in $findings) {
            & $add "<li><details><summary><b>$(Protect $finding.Text)</b> <span>$(Protect $finding.Why)</span></summary><div class=""more"">"
            if ($finding.Do.Count) {
                & $add '<h3>What to do</h3><ul>'
                foreach ($line in $finding.Do) { & $add "<li>$(Protect $line)</li>" }
                & $add '</ul>'
            }
            if ($finding.Items.Count) {
                & $add '<h3>What I saw</h3><ul>'
                foreach ($item in $finding.Items) { & $add "<li><b>$(Protect $item.Name)</b>: $(Protect $item.Note)</li>" }
                & $add '</ul>'
            }
            if ($finding.Link) { & $add "<p><a href=""$($finding.Link)"" rel=""noreferrer"">$(Protect $finding.LinkText)</a> (Microsoft)</p>" }
            & $add '</div></details></li>'
        }
        & $add '</ol>'
    }

    & $add '<div class="rest">'
    if ($Result.Fine.Count -gt 0) {
        & $add "<details><summary><b>$($Result.Fine.Count)</b> $(if ($Result.Fine.Count -eq 1) { 'thing looks' } else { 'things look' }) fine</summary><div class=""more""><ul>"
        foreach ($line in $Result.Fine) { & $add "<li>$(Protect $line)</li>" }
        & $add '</ul></div></details>'
    }
    & $add "<details><summary><b>$($unseen.Count)</b> $(if ($unseen.Count -eq 1) { 'thing' } else { 'things' }) couldn't be checked, and $($script:NotCovered.Count) more this tool never looks at</summary><div class=""more"" id=""unchecked"">"
    if ($unseen.Count -gt 0) {
        & $add '<ul>'
        foreach ($item in $unseen) { & $add "<li><b>$(Protect $item.Name)</b>: $(Protect $item.Note)</li>" }
        & $add '</ul>'
    }
    & $add '<h3>Look at these by hand</h3><ul>'
    foreach ($gap in $script:NotCovered) { & $add "<li>$(Protect $gap)</li>" }
    & $add '</ul></div></details>'

    & $add "<details><summary>What was checked, on $($Now.ToLocalTime().ToString('d MMMM yyyy, HH:mm', [cultureinfo]::InvariantCulture))</summary><div class=""more""><ul>"
    foreach ($line in $Result.Looked) { & $add "<li>$(Protect $line)</li>" }
    & $add '</ul></div></details></div>'

    & $add "<footer>Nothing was changed, this only reads. It names $script:Names, so keep it private. Free tool from <a href=""https://kumimo.dev"" rel=""noreferrer"">kumimo.dev</a>.</footer>"
    & $add '</main></body></html>'

    $page.ToString().Replace("`r`n", "`n")
}

$script:ReportStyle = @'
:root {
  color-scheme: light dark;
  --page: #f6f7f5; --card: #ffffff; --ink: #1b2320; --soft: #56625c; --line: #dbe0dc; --tone: #b3431e; --link: #1f5f8b;
}
@media (prefers-color-scheme: dark) {
  :root { --page: #131816; --card: #1c2320; --ink: #e8ece9; --soft: #a3aea8; --line: #323b37; --tone: #f0906b; --link: #8dbbe6; }
}
* { box-sizing: border-box; }
body { margin: 0; background: var(--page); color: var(--ink); font: 16px/1.45 system-ui, "Segoe UI", sans-serif; }
main { max-width: 56rem; margin: 0 auto; padding: 1.5rem 1.25rem 2.5rem; }
h1 { font-size: clamp(1.45rem, 4vw, 1.9rem); line-height: 1.2; margin: 0; text-wrap: balance; overflow-wrap: anywhere; }
h3 { font-size: 1rem; margin: 1rem 0 0; overflow-wrap: anywhere; }
p { margin: .3rem 0 0; overflow-wrap: anywhere; }
a { color: var(--link); }
.demo { color: var(--soft); font-size: .9rem; margin: 0 0 .5rem; }
.purpose { font-size: 1.05rem; margin-top: .4rem; }
.alert { border-left: 4px solid var(--tone); background: var(--card); padding: .5rem .85rem; margin-top: .75rem; }

summary { cursor: pointer; padding: .5rem 2rem .5rem .9rem; position: relative; list-style: none; overflow-wrap: anywhere; }
summary::-webkit-details-marker { display: none; }
summary::after { content: ""; position: absolute; right: 1rem; top: 1rem; width: .45rem; height: .45rem; border: solid var(--soft); border-width: 0 2px 2px 0; transform: rotate(45deg); }
details[open] > summary::after { transform: rotate(225deg); top: 1.2rem; }
summary:hover { background: color-mix(in srgb, var(--ink) 5%, transparent); }
summary:focus-visible { outline: 2px solid var(--link); outline-offset: -2px; }

.steps { list-style: none; counter-reset: step; margin: 1rem 0 0; padding: 0; background: var(--card); border: 1px solid var(--line); border-radius: .5rem; overflow: hidden; }
.steps > li { counter-increment: step; }
.steps > li + li { border-top: 1px solid var(--line); }
.steps summary { padding-left: 3rem; }
.steps summary::before { content: counter(step); position: absolute; left: 1.1rem; color: var(--tone); font-weight: 700; font-variant-numeric: tabular-nums; }
.steps summary span { color: var(--soft); margin-left: .35rem; }
.steps .more { padding-left: 3rem; }

.rest { margin-top: 1rem; }
.rest > details { border-bottom: 1px solid var(--line); }
.rest summary { padding-top: .4rem; padding-bottom: .4rem; }
.rest summary::after { top: .85rem; }
.more { padding: 0 1rem 1rem .9rem; }
.more ul { margin: .4rem 0 0; padding-left: 1.2rem; }
.kind { color: var(--soft); font-weight: 400; font-size: .9rem; margin-left: .35rem; }
.badge { border: 1px solid var(--soft); color: var(--soft); border-radius: 1rem; padding: .05rem .5rem; margin-left: .35rem; font-size: .8rem; font-weight: 400; }
table { width: 100%; border-collapse: collapse; margin-top: .5rem; }
th, td { text-align: left; padding: .35rem .75rem .35rem 0; border-bottom: 1px solid var(--line); vertical-align: top; }
th { color: var(--soft); font-size: .9rem; }
table.facts th { width: 11rem; color: var(--soft); font-weight: 400; }
footer { margin-top: 1rem; color: var(--soft); font-size: .9rem; }

@media (max-width: 40rem) {
  .steps summary span { display: block; margin-left: 0; }
}
@media print {
  :root { --page: #fff; --card: #fff; --ink: #000; --soft: #444; --line: #bbb; }
  main { max-width: none; padding: 0; }
  summary::after { display: none; }
}
'@


# ---- The demo ----

function New-Part { param($Value) @{ Ok = $true; Value = $Value; Problem = $null } }

function Get-DemoFacts {
    # A made-up laptop at home: the VPN reaches one server, one share turns her away, one drive never reconnected.
    param([datetime] $Now)
    @{
        Drives  = New-Part @(
            [pscustomobject]@{ Letter = 'H:'; Share = '\\fs01\home$\jonas'; State = 'Connected'; Saved = $true }
            [pscustomobject]@{ Letter = 'P:'; Share = '\\fs01\projects'; State = 'Disconnected'; Saved = $true }
            [pscustomobject]@{ Letter = 'S:'; Share = '\\fs01\sales'; State = 'Connected'; Saved = $true }
            [pscustomobject]@{ Letter = 'T:'; Share = '\\192.168.1.20\scans'; State = 'Error'; Saved = $true }
            [pscustomobject]@{ Letter = 'X:'; Share = '\\oldnas\archive'; State = 'Not connected'; Saved = $true }
        )
        Servers = New-Part @(
            [pscustomobject]@{ Server = 'fs01'; Found = $true; Open = $true }
            [pscustomobject]@{ Server = '192.168.1.20'; Found = $true; Open = $false }
            [pscustomobject]@{ Server = 'oldnas'; Found = $false; Open = $false }
        )
        Access  = New-Part @{ '\\fs01\home$\jonas' = 'ok'; '\\fs01\projects' = 'ok'; '\\fs01\sales' = 'denied'; '\\192.168.1.20\scans' = 'skipped'; '\\oldnas\archive' = 'skipped' }
        Saved   = New-Part @('fs01', 'MicrosoftAccount:user=someone@example.com')
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'share-check-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we check anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$pc = if ($Demo) { Get-DemoFacts -Now $now } else { Get-PcFacts -Extra $Path }
$result = Get-Result -Pc $pc -Now $now
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Named = $result.Named; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

if ($Demo) { 'Demo: this PC and everything on it are made up.' }
foreach ($fact in $result.Facts) { '{0,-28} {1}' -f $fact.Name, $fact.Note }
''
"Worth fixing, in the order to check: $(@($result.Findings).Count)"
$number = 0
foreach ($finding in $result.Findings) { $number++; "  $number. $($finding.Text)"; foreach ($line in $finding.Do) { "       - $line" } }
"Looks fine: $($result.Fine.Count)"
"Couldn't be checked: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name): $($item.Note)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
