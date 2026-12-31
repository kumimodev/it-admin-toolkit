#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.1
.GUID 45ed5015-6704-5342-a1a9-0e80049b9651
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows InstalledSoftware Inventory RemoteAccess Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"Is it installed, and which version?" This lists the programs on a PC, and points out remote access tools, software Microsoft no longer supports, what was installed or updated in the last week, and programs installed twice.

.DESCRIPTION
Run it on the PC. It reads the same list Windows shows in Settings, Apps: every program
installed for the whole PC or for the person running it, with its version, maker, date and
size. Add -Name to look for one program, like -Name chrome.

Then it points out what a help desk would want to know: remote access tools, which scammers
also use, so each one should be one your company knows about; Office versions and the classic
Teams that Microsoft no longer supports; what was installed or updated in the last 7 days, the
first place to look when something broke yesterday; and the same program installed twice.

It only reads. It doesn't uninstall, update or start anything.

.PARAMETER Name
Part of a program's name to look for, like chrome or "visual c++".

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects, including the full list of programs.

.EXAMPLE
./app-list.ps1 -Demo

.EXAMPLE
./app-list.ps1 -Name chrome

.LINK
https://kumimo.dev
#>
[CmdletBinding()]
param(
    [string] $Name,
    [switch] $Demo,
    [string] $OutFile,
    [switch] $Force,
    [switch] $PassThru
)

$script:Learn = 'https://learn.microsoft.com'
$script:Title = 'Installed programs'
$script:Names = 'the programs on this PC'

# When to speak up. Change them to suit your company.
$script:RecentDays = 7
$script:Biggest = 15

# Remote access tools. Fine when your company uses them, a worry when nobody knows why they're there.
$script:RemoteTools = 'AnyDesk|TeamViewer|ScreenConnect|ConnectWise Control|RustDesk|UltraViewer|Splashtop|LogMeIn|GoTo Resolve|SimpleHelp|Supremo|Atera|NinjaOne Remote|Chrome Remote Desktop|RealVNC|TightVNC|UltraVNC'

# Software past its end of support, with the date and where that's written down.
$script:Ended = @(
    @{ Match = 'Microsoft Office .*\b2013\b|Office 2013'; Says = 'Office 2013, support ended 11 April 2023'; Link = 'https://learn.microsoft.com/en-us/lifecycle/end-of-support/end-of-support-2023' }
    @{ Match = 'Microsoft Office .*\b(2016|2019)\b|Office (2016|2019)'; Says = 'Office 2016 and 2019, support ended 14 October 2025'; Link = 'https://learn.microsoft.com/en-us/lifecycle/end-of-support/end-of-support-2025' }
    @{ Match = 'Microsoft Office .*\b2021\b|Office (LTSC )?2021'; Says = 'Office 2021, support ended 13 October 2026'; Link = 'https://learn.microsoft.com/en-us/lifecycle/products/office-ltsc-2021' }
    @{ Match = 'Teams Machine-Wide Installer|Microsoft Teams classic'; Says = 'classic Teams, no longer available since 1 July 2025'; Link = 'https://learn.microsoft.com/en-us/microsoftteams/teams-classic-client-end-of-availability' }
)

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Store apps (from the Microsoft Store or built into Windows). Settings, Apps shows those.'
    'Programs that were copied to the PC rather than installed, like portable apps'
    'Programs installed only for other people who use this PC'
    'Browser extensions'
    'Whether each version is the latest. That needs the maker''s site.'
    'Whether a remote access tool is one your company uses. Only your IT team knows.'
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

function ConvertTo-InstallDate {
    # Windows keeps InstallDate as text like 20260514.
    param([string] $Text)
    $date = [datetime]::MinValue
    if ($Text -match '^\d{8}$' -and [datetime]::TryParseExact($Text, 'yyyyMMdd', [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref] $date)) { $date }
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC you want the list for. To see what it does, add -Demo.' }

    @{
        Apps = Read-Part {
            $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
            @(Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue |
                    Where-Object { $_.DisplayName -and $_.SystemComponent -ne 1 -and -not $_.ParentKeyName } |
                    ForEach-Object {
                        [pscustomobject]@{
                            Name      = ([string] $_.DisplayName).Trim()
                            Version   = [string] $_.DisplayVersion
                            Publisher = [string] $_.Publisher
                            Date      = ConvertTo-InstallDate ([string] $_.InstallDate)
                            Kb        = [long] $_.EstimatedSize
                            ForMe     = $_.PSPath -match 'HKEY_CURRENT_USER'
                        }
                    } | Sort-Object Name, Version -Unique)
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


function Get-AppFamily {
    # "Java 8 Update 381 (64-bit)" and "Java 8 Update 202 (64-bit)" are the same program twice.
    param([string] $Name)
    (($Name -replace '\((x64|x86|64-bit|32-bit)\)', '' -replace '\b\d+(\.\d+)+\b', '' -replace '\bUpdate \d+\b', '' -replace '\s+', ' ').Trim()).ToLowerInvariant()
}

function Get-Result {
    param([hashtable] $Pc, [datetime] $Now, [string] $Name)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $named = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    if (-not $Pc.Apps.Ok) { $unseen.Add((New-Note 'Apps' $Pc.Apps.Problem)) }
    $apps = @($Pc.Apps.Value | Where-Object { $null -ne $_ })

    # ---- The facts ----
    if ($Pc.Apps.Ok) {
        $facts.Add((New-Note 'Programs installed' "$($apps.Count), $(@($apps | Where-Object ForMe).Count) of them just for you"))
        $kb = ($apps | Measure-Object -Property Kb -Sum).Sum
        if ($kb) { $facts.Add((New-Note 'Space they say they use' (Format-Gb ($kb * 1KB)))) }
    }
    if ($Name) {
        $hits = @($apps | Where-Object { $_.Name -like "*$Name*" })
        if ($hits.Count) { foreach ($app in $hits) { $facts.Add((New-Note $app.Name "version $(if ($app.Version) { $app.Version } else { 'not given' })$(if ($app.Date) { ", installed or updated $(Get-Ago $app.Date $Now)" })")) } }
        else { $facts.Add((New-Note "Looking for $Name" 'not installed, or not under that name')) }
    }

    # ---- For the page ----
    foreach ($app in $apps | Where-Object Kb | Sort-Object Kb -Descending | Select-Object -First $script:Biggest) {
        $named.Add((New-Note $app.Name "$(Format-Gb ($app.Kb * 1KB)), version $($app.Version)"))
    }

    # ---- What to know ----
    $remote = @($apps | Where-Object { $_.Name -match $script:RemoteTools })
    if ($remote.Count) {
        $findings.Add((New-Finding -Rank 10 -Text "$(Get-Count $remote.Count 'remote access tool') installed: $(($remote.Name | Select-Object -Unique) -join ', ')" -Why 'They let someone control the PC from far away. Your IT team may use one, which is fine, but scammers ask people to install them too, as the US cyber agency CISA warns.' -Items @($remote | ForEach-Object { New-Note $_.Name "version $($_.Version)$(if ($_.Date) { ", installed or updated $(Get-Ago $_.Date $Now)" })" }) -Do @(
                    'Check each one is a tool your company uses.'
                    'If nobody knows why it''s there, and above all if someone called the person and asked them to install it, take the PC off the network and tell your security team.'
                ) -Link 'https://www.cisa.gov/news-events/cybersecurity-advisories/aa23-025a' -LinkText 'CISA: misuse of remote access software'))
    }
    elseif ($Pc.Apps.Ok) { $fine.Add('No well-known remote access tools are installed.') }

    $old = [System.Collections.Generic.List[object]]::new()
    foreach ($rule in $script:Ended) {
        foreach ($app in $apps | Where-Object { $_.Name -match $rule.Match }) { $old.Add((New-Note $app.Name $rule.Says)) }
    }
    if ($old.Count) {
        $link = ($script:Ended | Where-Object { $first = $old[0].Name; $first -match $_.Match } | Select-Object -First 1).Link
        $findings.Add((New-Finding -Rank 15 -Text "$(Get-Count $old.Count 'program') Microsoft no longer supports" -Why 'No more security fixes for them.' -Items $old -Do @('Plan to remove or replace each one. Classic Teams can usually just be uninstalled, since the new Teams replaces it.') -Link $link -LinkText 'Microsoft''s support dates'))
    }

    $recent = @($apps | Where-Object { $_.Date -and ($Now.Date - $_.Date).TotalDays -le $script:RecentDays } | Sort-Object Date -Descending)
    if ($recent.Count) {
        $findings.Add((New-Finding -Rank 20 -Text "$(Get-Count $recent.Count 'program') installed or updated in the last $script:RecentDays days" -Why 'If something broke recently, start here: a new program or an update is a common cause.' -Items @($recent | ForEach-Object { New-Note $_.Name "$(Get-Ago $_.Date $Now), version $($_.Version)" }) -Do @('If the problem started on one of these days, try updating or repairing that program first, or ask whether it''s needed.') -Link 'https://learn.microsoft.com/en-us/windows/win32/msi/uninstall-registry-key' -LinkText 'Where Windows keeps this list'))
    }

    $twice = @($apps | Group-Object { Get-AppFamily $_.Name } | Where-Object { $_.Name -and $_.Name -notmatch 'visual c\+\+|\.net|runtime|redistributable' -and @($_.Group.Version | Select-Object -Unique).Count -gt 1 } | Sort-Object Name)
    if ($twice.Count) {
        $findings.Add((New-Finding -Rank 30 -Text "$(Get-Count $twice.Count 'program') installed more than once, in different versions" -Why 'Old copies usually stay behind after an upgrade. They take space, and old versions can have security holes. Runtimes like Visual C++ and .NET are left out, since those are meant to be there side by side.' -Items @($twice | ForEach-Object { New-Note $_.Group[0].Name (($_.Group | ForEach-Object { $_.Version }) -join ', ') }) -Do @('Check whether the older copies are still needed before removing any.')))
    }

    $looked = @(
        'Every program in the list Windows uses for Settings, Apps: installed for the whole PC (64-bit and 32-bit) and just for you'
        'Each program''s version, maker, the date it was installed or last updated, and the size it reports'
        'Well-known remote access tools by name'
        'Office versions and classic Teams that Microsoft no longer supports'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts; Named = $named }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'thing') worth knowing about the programs on this PC"
        'Most important first. Click a line for the programs and what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but the list couldn't be read" } else { 'Nothing stands out in the programs on this PC' }
        'Have a look at what this tool never checks, like Store apps and browser extensions.'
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

function New-App {
    param([string] $Name, [string] $Version, [string] $Publisher, [int] $DaysAgo, [long] $Kb, [bool] $ForMe = $false, [datetime] $Now)
    [pscustomobject]@{ Name = $Name; Version = $Version; Publisher = $Publisher; Date = $Now.Date.AddDays(-$DaysAgo); Kb = $Kb; ForMe = $ForMe }
}

function Get-DemoFacts {
    # A made-up laptop where someone "from Microsoft" phoned yesterday.
    param([datetime] $Now)
    @{
        Apps = New-Part @(
            New-App 'AnyDesk' '9.0.4' 'AnyDesk Software GmbH' 1 6200 $true $Now
            New-App 'Microsoft 365 Apps for enterprise - en-us' '16.0.19127.20154' 'Microsoft Corporation' 12 3145728 $false $Now
            New-App 'Microsoft Edge' '143.0.3650.66' 'Microsoft Corporation' 3 712000 $false $Now
            New-App 'Google Chrome' '143.0.7499.110' 'Google LLC' 5 620000 $false $Now
            New-App 'Teams Machine-Wide Installer' '1.6.0.18681' 'Microsoft Corporation' 700 145000 $false $Now
            New-App 'Java 8 Update 381 (64-bit)' '8.0.3810.9' 'Oracle Corporation' 420 220000 $false $Now
            New-App 'Java 8 Update 202 (64-bit)' '8.0.2020.8' 'Oracle Corporation' 980 216000 $false $Now
            New-App 'Zoom Workplace' '6.6.11' 'Zoom Video Communications, Inc.' 2 410000 $true $Now
            New-App '7-Zip 24.09 (x64)' '24.09' 'Igor Pavlov' 200 5900 $false $Now
            New-App 'Adobe Acrobat (64-bit)' '25.001.20937' 'Adobe' 30 1650000 $false $Now
            New-App 'Microsoft Visual C++ 2015-2022 Redistributable (x64) - 14.44.35211' '14.44.35211.0' 'Microsoft Corporation' 90 20000 $false $Now
            New-App 'Microsoft Visual C++ 2015-2022 Redistributable (x86) - 14.44.35211' '14.44.35211.0' 'Microsoft Corporation' 90 18000 $false $Now
        )
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'app-list-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we read anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$pc = if ($Demo) { Get-DemoFacts -Now $now } else { Get-PcFacts }
$result = Get-Result -Pc $pc -Now $now -Name $Name
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Named = $result.Named; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Apps = @($pc.Apps.Value); Page = $OutFile } }

if ($Demo) { 'Demo: this PC and everything on it are made up.' }
foreach ($fact in $result.Facts) { '{0,-28} {1}' -f $fact.Name, $fact.Note }
''
"Worth knowing, most important first: $(@($result.Findings).Count)"
$number = 0
foreach ($finding in $result.Findings) {
    $number++
    "  $number. $($finding.Text)"
    foreach ($item in $finding.Items) { "       $($item.Name): $($item.Note)" }
    foreach ($line in $finding.Do) { "       - $line" }
}
"Looks fine: $($result.Fine.Count)"
"Couldn't be read: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name): $($item.Note)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
