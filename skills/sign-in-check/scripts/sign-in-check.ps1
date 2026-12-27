#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.0
.GUID b4144323-4b8c-5056-b6ae-a67fe41394c1
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows EntraID SingleSignOn PRT dsregcmd WindowsHello Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"Teams and Outlook keep asking me to sign in." This checks how the PC is joined to your organisation and whether Windows holds a working sign-in token for the person, and says why single sign-on isn't working.

.DESCRIPTION
Run it on the PC, as the person who keeps getting asked to sign in, in a normal window. It reads
what dsregcmd /status reports: how the PC is joined (Microsoft Entra joined, hybrid joined,
registered or not at all), whether Entra still knows the PC, whether Windows holds a Primary
Refresh Token for the person and when it was last renewed, and, when getting one failed, the
error Microsoft sent back. It also checks Windows Hello and that the clock is set automatically.

It only reads. It doesn't join, leave, sign in or change any setting.

On screen you get the join state and what to do. The organisation's name, the device ID and the
person's sign-in name stay in the saved page.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects, instead of the summary.

.EXAMPLE
./sign-in-check.ps1 -Demo

.EXAMPLE
./sign-in-check.ps1

.LINK
https://kumimo.dev
#>
[CmdletBinding()]
param(
    [switch] $Demo,
    [string] $OutFile,
    [switch] $Force,
    [switch] $PassThru
)

$script:Learn = 'https://learn.microsoft.com'
$script:Title = 'Sign-in on this PC'
$script:Names = 'your organisation''s name, this PC''s ID in Entra and the person''s sign-in name'
$script:DsregHelp = 'https://learn.microsoft.com/en-us/entra/identity/devices/troubleshoot-device-dsregcmd'
$script:PrtHelp = 'https://learn.microsoft.com/en-us/entra/identity/devices/concept-primary-refresh-token'

# Windows renews the token every 4 hours while someone is signed in. A day without one is worth a look.
$script:StaleHours = 24

# Errors Microsoft sends back when getting the token fails, in plain words. From Microsoft's list of AADSTS codes.
$script:SignInErrors = @{
    'AADSTS50126'  = @{ Says = 'wrong user name or password'; Do = 'Lock the PC and unlock it with the current password. If they''ve forgotten it, reset it.' }
    'AADSTS50053'  = @{ Says = 'the account is locked after too many wrong tries'; Do = 'Wait a few minutes, or use self-service password reset. Look for an old password saved on a phone or another PC that keeps trying.' }
    'AADSTS50057'  = @{ Says = 'the account is switched off'; Do = 'An admin has to switch the account back on. user-lookup in this toolkit shows the account.' }
    'AADSTS50055'  = @{ Says = 'the password has expired'; Do = 'Change the password, then lock the PC and unlock it with the new one.' }
    'AADSTS50144'  = @{ Says = 'the office network (Active Directory) password has expired'; Do = 'Change the password on the office network or VPN, then lock and unlock the PC with the new one.' }
    'AADSTS50173'  = @{ Says = 'the token was revoked, often because the password was changed or reset'; Do = 'Lock the PC and unlock it with the new password, while it''s online.' }
    'AADSTS50132'  = @{ Says = 'the session ended after a password change or expiry'; Do = 'Lock the PC and unlock it with the current password, while it''s online.' }
    'AADSTS50076'  = @{ Says = 'a second sign-in step is needed'; Do = 'Sign out of Windows and in again, and do the second step when asked.' }
    'AADSTS50079'  = @{ Says = 'the person has to set up a second sign-in step first'; Do = 'Help them set up the Authenticator app or another method at aka.ms/mysecurityinfo.' }
    'AADSTS53003'  = @{ Says = 'blocked by a Conditional Access policy'; Do = 'An admin can open the sign-in in Entra''s sign-in logs and see which policy blocked it, and why.' }
    'AADSTS700082' = @{ Says = 'the token ran out after a long time without use'; Do = 'Sign out of Windows and in again, while it''s online.' }
}

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Whether the person''s account itself is fine, like locked or without a licence. user-lookup in this toolkit checks that.'
    'Conditional Access policies, and why one asks for sign-in again. Those are in Entra.'
    'Accounts that apps keep on their own, like Office''s. office-check in this toolkit lists those.'
    'Personal Microsoft accounts, and sign-ins in the browser'
    'Whether the PC can reach Microsoft at all. network-check in this toolkit checks that.'
    'The exact time difference with Microsoft. It only checks that the clock is set automatically.'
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

function ConvertFrom-Dsreg {
    # dsregcmd /status prints "Name : value" lines. The first one of each name wins, since the
    # failure details repeat for the second kind of token.
    param([string[]] $Lines)
    $found = @{}
    foreach ($line in $Lines) {
        if ($line -match '^\s*([A-Za-z][A-Za-z ]*?)\s+:\s(.*)$') {
            $key = $Matches[1].Trim()
            if (-not $found.ContainsKey($key)) { $found[$key] = $Matches[2].Trim() }
        }
    }
    $found
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC with the sign-in problem. To see what it does, add -Demo.' }

    @{
        Dsreg = Read-Part {
            $lines = @(dsregcmd.exe /status)
            if (-not $lines.Count) { throw 'dsregcmd printed nothing' }
            ConvertFrom-Dsreg $lines
        }
        Clock = Read-Part { [string] (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' -ErrorAction Stop).Type }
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


function ConvertFrom-UtcText {
    # dsregcmd writes times like "2026-05-14 08:30:12.000 UTC".
    param([string] $Text)
    if ($Text -notmatch '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})') { return $null }
    [datetime]::SpecifyKind([datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', [cultureinfo]::InvariantCulture), [System.DateTimeKind]::Utc).ToLocalTime()
}

function Get-JoinState {
    param([hashtable] $D)
    $entra = $D['AzureAdJoined'] -eq 'YES'
    $domain = $D['DomainJoined'] -eq 'YES'
    if ($entra -and $domain) { 'Microsoft Entra hybrid joined' }
    elseif ($entra) { 'Microsoft Entra joined' }
    elseif ($domain) { 'Domain joined only, not to Entra' }
    elseif ($D['WorkplaceJoined'] -eq 'YES') { 'Microsoft Entra registered (a work account added)' }
    else { 'Not joined or registered' }
}

function Get-Result {
    param([hashtable] $Pc, [datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $named = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Dsreg', 'Clock') { if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) } }
    $d = if ($Pc.Dsreg.Ok) { $Pc.Dsreg.Value } else { @{} }

    if ($Pc.Dsreg.Ok) {
        $join = Get-JoinState $d
        $joined = $d['AzureAdJoined'] -eq 'YES'
        $facts.Add((New-Note 'Joined to' $join))
        if ($d['TenantName']) { $named.Add((New-Note 'Organisation' $d['TenantName'])) }
        if ($d['DeviceId']) { $named.Add((New-Note 'Device ID in Entra' $d['DeviceId'])) }

        if ($joined) {
            if ($d['DeviceAuthStatus']) { $facts.Add((New-Note 'Entra knows this PC' $(if ($d['DeviceAuthStatus'] -eq 'SUCCESS') { 'yes, and it''s switched on' } elseif ($d['DeviceAuthStatus'] -match 'disabled|deleted') { 'no: switched off or deleted' } else { "couldn't check ($($d['DeviceAuthStatus']))" }))) }
            if ($d['TpmProtected']) { $facts.Add((New-Note 'Device key kept in' $(if ($d['TpmProtected'] -eq 'YES') { 'the TPM chip' } else { 'software, not the TPM chip' }))) }

            $prt = $d['AzureAdPrt'] -eq 'YES'
            $renewed = ConvertFrom-UtcText $d['AzureAdPrtUpdateTime']
            $facts.Add((New-Note 'Sign-in token (PRT)' $(if ($prt -and $renewed) { "yes, renewed $(Get-Ago $renewed $Now)$(if (($Now - $renewed).TotalHours -lt 24 -and ($Now - $renewed).TotalHours -ge 0) { " at $($renewed.ToString('HH:mm', [cultureinfo]::InvariantCulture))" })" } elseif ($prt) { 'yes' } else { 'no' })))
            if ($d['NgcSet']) { $facts.Add((New-Note 'Windows Hello' $(if ($d['NgcSet'] -eq 'YES') { 'set up' } else { 'not set up' }))) }
        }
    }
    if ($Pc.Clock.Ok) {
        $facts.Add((New-Note 'Clock' $(switch ($Pc.Clock.Value) { 'NoSync' { 'not set automatically' } 'NT5DS' { 'set automatically, from the office network' } 'AllSync' { 'set automatically' } 'NTP' { 'set automatically, from a time server' } default { "set by: $($Pc.Clock.Value)" } })))
    }

    # ---- What to fix ----
    if ($Pc.Dsreg.Ok) {
        if (-not $joined -and $d['DomainJoined'] -ne 'YES' -and $d['WorkplaceJoined'] -ne 'YES') {
            $findings.Add((New-Finding -Rank 10 -Text 'This PC isn''t joined to an organisation, and no work account is added' -Why 'Without that, Windows can''t sign the person in to Microsoft 365 apps for them, so each app asks on its own. That''s normal on a home PC.' -Do @(
                        'If it''s a company PC, it should have been joined when it was set up. Ask whoever sets up PCs.'
                        'If it''s the person''s own PC, they can add their work account in Settings, Accounts, Access work or school.'
                    ) -Link $script:DsregHelp -LinkText 'Join states, from dsregcmd'))
        }
        elseif ($d['DomainJoined'] -eq 'YES' -and -not $joined) {
            $findings.Add((New-Finding -Rank 12 -Text 'Joined to the office domain, but not to Microsoft Entra' -Why 'Single sign-on to Microsoft 365 works best on a hybrid joined PC. If your company uses hybrid join, this PC hasn''t finished it.' -Do @(
                        'If your company uses hybrid join, ask an admin to check this PC in Entra. Running dsregcmd /status as administrator shows why joining failed, under Diagnostic Data.'
                    ) -Link $script:DsregHelp -LinkText 'Pre-join diagnostics, from dsregcmd'))
        }

        if ($joined -and $d['DeviceAuthStatus'] -match 'disabled|deleted') {
            $findings.Add((New-Finding -Rank 15 -Text 'Entra says this PC is switched off or deleted' -Why 'Entra no longer accepts this PC, so Windows can''t get a sign-in token for anyone on it.' -Do @(
                        'An admin checks the PC in Entra, Devices. If it''s only switched off, switching it on fixes it.'
                        'If it was deleted, the PC has to leave and join again. Before that, check its BitLocker recovery key is saved somewhere other than the deleted record.'
                    ) -Link 'https://learn.microsoft.com/en-us/entra/identity/devices/faq' -LinkText 'Microsoft Entra device management FAQ'))
        }

        if ($joined -and $d['AzureAdPrt'] -ne 'YES') {
            $code = if ("$($d['Server Error Code']) $($d['Server Error Description'])" -match '(AADSTS\d+)') { $Matches[1] }
            $known = if ($code) { $script:SignInErrors[$code] }
            $items = @()
            if ($d['Previous Prt Attempt']) { $items += New-Note 'Last try' $d['Previous Prt Attempt'] }
            if ($d['Credential Type']) { $items += New-Note 'Signed in with' $d['Credential Type'] }
            if ($d['User Identity']) { $items += New-Note 'For' $d['User Identity'] }
            if ($d['Server Error Description']) { $items += New-Note 'Microsoft said' $d['Server Error Description'] }
            $steps = @()
            if ($known) { $steps += $known.Do } else { $steps += 'Make sure the PC is online, then lock it and unlock it, or sign out and in again. Windows gets a new token at sign-in.' }
            $steps += 'If it still says no, restart the PC while it''s online and run this again.'
            $findings.Add((New-Finding -Rank 20 -Text "No sign-in token for this person, so apps keep asking$(if ($code) { ": last try failed with $code$(if ($known) { ", $($known.Says)" })" })" -Why 'Windows uses this token, the Primary Refresh Token, to sign the person in to Teams, Outlook and the rest without asking. Without one, each app asks on its own.' -Items $items -Do $steps -Link $script:PrtHelp -LinkText 'What a Primary Refresh Token is'))
        }
        elseif ($joined -and $renewed -and ($Now - $renewed).TotalHours -gt $script:StaleHours) {
            $findings.Add((New-Finding -Rank 25 -Text "The sign-in token hasn't been renewed for $(Get-Count ([int] [math]::Floor(($Now - $renewed).TotalDays)) 'day')" -Why 'Windows renews it every 4 hours while someone is signed in and online. An old one can stop working, and then apps ask to sign in again.' -Do @(
                        'Lock the PC and unlock it while it''s online, so Windows renews it. If the company network needs the VPN, connect it first.'
                    ) -Link $script:PrtHelp -LinkText 'How the token is renewed'))
        }
        elseif ($joined -and $d['AzureAdPrt'] -eq 'YES') { $fine.Add('Windows holds a sign-in token for this person.') }

        if ($joined -and $d['NgcSet'] -eq 'NO') {
            $findings.Add((New-Finding -Rank 40 -Text 'Windows Hello isn''t set up for this person' -Why 'With Windows Hello, a PIN or face sign-in also signs them in to Microsoft 365, and it counts as a strong second step. Many companies ask for it.' -Do @('If your company uses Windows Hello for Business, set it up in Settings, Accounts, Sign-in options.') -Link 'https://learn.microsoft.com/en-us/windows/security/identity-protection/hello-for-business/' -LinkText 'Windows Hello for Business'))
        }
    }

    if ($Pc.Clock.Ok -and $Pc.Clock.Value -eq 'NoSync') {
        $findings.Add((New-Finding -Rank 30 -Text 'The clock isn''t set automatically' -Why 'Sign-in tokens carry times. If the clock drifts far enough, sign-ins can fail.' -Do @('Turn on Set time automatically in Settings, Time and language, Date and time, then select Sync now.') -Link 'https://learn.microsoft.com/en-us/windows-server/networking/windows-time-service/windows-time-service-tools-and-settings' -LinkText 'Windows Time settings'))
    }
    elseif ($Pc.Clock.Ok) { $fine.Add('The clock is set automatically.') }

    $looked = @(
        'What dsregcmd /status reports: how the PC is joined, whether Entra still knows it, and the device key'
        'Whether Windows holds a sign-in token (PRT) for the person, when it was renewed, and the error from the last failed try'
        'Whether Windows Hello is set up for the person'
        'Whether the clock is set automatically'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts; Named = $named }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'thing') in the way of signing in on this PC"
        'Most likely first. Click a line for why it matters and what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some parts couldn't be checked" } else { 'Single sign-on looks set up on this PC' }
        'If apps still ask, look at the account itself and Conditional Access, which this tool doesn''t check.'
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

function Get-DemoStamp {
    # A time the way dsregcmd writes it, some hours before now.
    param([datetime] $Now, [int] $HoursAgo)
    $Now.ToUniversalTime().AddHours(-$HoursAgo).ToString('yyyy-MM-dd HH:mm:ss.000', [cultureinfo]::InvariantCulture) + ' UTC'
}

function Get-DemoFacts {
    # A made-up laptop whose owner changed their password on Monday while working from home.
    param([datetime] $Now)
    @{
        Dsreg = New-Part (ConvertFrom-Dsreg @(
                '                         AzureAdJoined : YES'
                '                      EnterpriseJoined : NO'
                '                          DomainJoined : NO'
                '                              DeviceId : 00aa00aa-bb11-cc22-dd33-44ee44ee44ee'
                '                          TpmProtected : YES'
                '                      DeviceAuthStatus : SUCCESS'
                '                            TenantName : Contoso'
                '                                NgcSet : NO'
                '                       WorkplaceJoined : NO'
                '                            AzureAdPrt : NO'
                "                  AzureAdPrtUpdateTime : $(Get-DemoStamp $Now 70)"
                '                 AcquirePrtDiagnostics : PRESENT'
                "                  Previous Prt Attempt : $(Get-DemoStamp $Now 1)"
                '                        Attempt Status : 0xc000006d'
                '                         User Identity : jonas.berg@contoso.com'
                '                       Credential Type : Password'
                '                     Server Error Code : invalid_grant'
                '              Server Error Description : AADSTS50173: The provided grant has expired due to it being revoked, a fresh auth token is needed.'
            ))
        Clock = New-Part 'NoSync'
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'sign-in-check-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we read anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$pc = if ($Demo) { Get-DemoFacts -Now $now } else { Get-PcFacts }
$result = Get-Result -Pc $pc -Now $now
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Named = $result.Named; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

if ($Demo) { 'Demo: this PC and everything on it are made up.' }
foreach ($fact in $result.Facts) { '{0,-28} {1}' -f $fact.Name, $fact.Note }
''
"Worth fixing, most likely first: $(@($result.Findings).Count)"
$number = 0
foreach ($finding in $result.Findings) { $number++; "  $number. $($finding.Text)"; foreach ($line in $finding.Do) { "       - $line" } }
"Looks fine: $($result.Fine.Count)"
"Couldn't be checked: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name): $($item.Note)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
