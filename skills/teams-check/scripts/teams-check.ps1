#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.1
.GUID 12c3615f-2ded-527b-a37c-c790da57c163
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows Teams Outlook TeamsMeetingAddin WebView2 Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"The Teams button is gone from Outlook" or "Teams is playing up." This checks the Teams app on a PC: new or classic Teams, WebView2, the Teams Meeting add-in for Outlook, and how big the cache has grown.

.DESCRIPTION
Run it on the PC, as the person with the problem, in a normal window. It checks which Teams is
installed (the new Teams, classic Teams, or both), whether it's running, and the WebView2
Runtime it needs. For classic Outlook it checks the Teams Meeting add-in is installed and set to
load, and that no policy blocks it. It also measures the Teams cache and checks the Windows
version Teams needs.

It only reads. It doesn't clear the cache, register the add-in, or start, stop or install anything.

The screen shows versions and sizes. It reads no chats, meetings or files.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects, instead of the summary.

.EXAMPLE
./teams-check.ps1 -Demo

.EXAMPLE
./teams-check.ps1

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
$script:Title = 'Teams'
$script:Names = 'the Teams and Outlook versions on this PC'
$script:AddinHelp = 'https://learn.microsoft.com/en-us/troubleshoot/microsoftteams/meetings/resolve-teams-meeting-add-in-issues'
$script:Requirements = 'https://learn.microsoft.com/en-us/microsoftteams/teams-client-system-requirements'
$script:CacheHelp = 'https://learn.microsoft.com/en-us/troubleshoot/microsoftteams/teams-administration/clear-teams-cache'
$script:WebView2 = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'

# Teams needs Windows 10 build 19041 or later.
$script:MinBuild = 19041
# When the cache is worth clearing. A rule of thumb; change it to suit your company.
$script:BigCacheGb = 2

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Teams in the browser, and the new Outlook, which has Teams meetings built in instead of the add-in'
    'Whether the person can sign in. sign-in-check in this toolkit checks that.'
    'Cameras, microphones and headsets. device-check in this toolkit checks those.'
    'Whether Teams can reach Microsoft. network-check in this toolkit checks that.'
    'Teams policies set by your admin, like who can schedule meetings'
    'Whether Outlook was started as administrator, which also hides the add-in'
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

function Get-Value { param([string] $Path, [string] $Name) (Get-ItemProperty -Path $Path -ErrorAction SilentlyContinue).$Name }

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC with the Teams problem. To see what it does, add -Demo.' }

    @{
        Teams    = Read-Part {
            # Get-AppxPackage can fail in PowerShell 7. Then Teams' own folder at least says it's there.
            $new = try { @(Get-AppxPackage -Name MSTeams -ErrorAction Stop | Sort-Object Version -Descending) | Select-Object -First 1 } catch { $null }
            $version = if ($new) { [string] $new.Version } elseif (Test-Path -LiteralPath "$env:LOCALAPPDATA\Packages\MSTeams_8wekyb3d8bbwe") { 'not read' }
            $machineWide = @(Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -eq 'Teams Machine-Wide Installer' }).Count
            @{
                New     = $version
                Classic = (Test-Path -LiteralPath "$env:LOCALAPPDATA\Microsoft\Teams\current\Teams.exe") -or [bool] $machineWide
                Running = [bool] @(Get-Process -Name 'ms-teams' -ErrorAction SilentlyContinue).Count
            }
        }
        WebView2 = Read-Part { @((Get-Value "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\$script:WebView2" 'pv'), (Get-Value "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\$script:WebView2" 'pv'), (Get-Value "HKCU:\Software\Microsoft\EdgeUpdate\Clients\$script:WebView2" 'pv')) | Where-Object { $_ -and $_ -ne '0.0.0.0' } | Select-Object -First 1 }
        Addin    = Read-Part {
            @{
                Outlook      = [bool] (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\OUTLOOK.EXE')
                LoadBehavior = Get-Value 'HKCU:\SOFTWARE\Microsoft\Office\Outlook\Addins\TeamsAddin.FastConnect' 'LoadBehavior'
                Versions     = @(Get-ChildItem -LiteralPath "$env:LOCALAPPDATA\Microsoft\TeamsMeetingAddin" -Directory -ErrorAction SilentlyContinue | ForEach-Object Name)
                Policy       = @((Get-Value 'HKCU:\SOFTWARE\Policies\Microsoft\Cloud\Office\16.0\Outlook\Security' 'promptoomaddressinformationaccess'), (Get-Value 'HKCU:\SOFTWARE\Policies\Microsoft\Office\16.0\Outlook\Security' 'promptoomaddressinformationaccess')) | Where-Object { $null -ne $_ } | Select-Object -First 1
            }
        }
        Cache    = Read-Part {
            $folder = "$env:LOCALAPPDATA\Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams"
            if (Test-Path -LiteralPath $folder) { [long] (Get-ChildItem -LiteralPath $folder -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum }
        }
        Build    = Read-Part { [int] (Get-Value 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuild') }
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


function Get-NewestVersion {
    # The add-in keeps one folder per version, like 1.0.23334.11. The highest one is in use.
    param([string[]] $Names)
    $versions = @($Names | Where-Object { $_ -match '^\d+(\.\d+){1,3}$' } | ForEach-Object { [version] $_ } | Sort-Object -Descending)
    if ($versions.Count) { [string] $versions[0] }
}

function Get-Result {
    param([hashtable] $Pc, [datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $named = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Teams', 'WebView2', 'Addin', 'Cache', 'Build') { if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) } }
    $teams = $Pc.Teams.Value
    $addin = $Pc.Addin.Value

    # ---- The facts ----
    if ($Pc.Teams.Ok) {
        $facts.Add((New-Note 'New Teams' $(if ($teams.New) { "version $($teams.New), $(if ($teams.Running) { 'running' } else { 'not running' })" } else { 'not installed for this person' })))
        $facts.Add((New-Note 'Classic Teams' $(if ($teams.Classic) { 'still on this PC' } else { 'not found' })))
    }
    if ($Pc.WebView2.Ok) { $facts.Add((New-Note 'WebView2 Runtime' $(if ($Pc.WebView2.Value) { "version $($Pc.WebView2.Value)" } else { 'not installed' }))) }
    if ($Pc.Addin.Ok) {
        $newest = Get-NewestVersion $addin.Versions
        $facts.Add((New-Note 'Classic Outlook' $(if ($addin.Outlook) { 'installed' } else { 'not found' })))
        if ($addin.Outlook) {
            $facts.Add((New-Note 'Teams Meeting add-in' $(if (-not $newest) { 'not installed' } elseif ($null -eq $addin.LoadBehavior) { "version $newest, not set up in Outlook" } else { "version $newest, LoadBehavior $($addin.LoadBehavior)$(if ([int] $addin.LoadBehavior -eq 3) { ', loads when Outlook starts' })" })))
        }
    }
    if ($Pc.Cache.Ok -and $null -ne $Pc.Cache.Value) { $facts.Add((New-Note 'Teams cache' (Format-Gb $Pc.Cache.Value))) }
    if ($Pc.Build.Ok -and $Pc.Build.Value) { $facts.Add((New-Note 'Windows build' "$($Pc.Build.Value)")) }

    # ---- What to fix ----
    if ($Pc.Teams.Ok -and -not $teams.New) {
        $findings.Add((New-Finding -Rank 10 -Text $(if ($teams.Classic) { 'Only classic Teams is on this PC, and it''s no longer available' } else { 'The Teams app isn''t installed for this person' }) -Why 'Classic Teams stopped being available on 1 July 2025. The new Teams is the desktop app now, and the Outlook add-in comes with it.' -Do @('Install the new Teams, or ask IT if your company installs it for you.') -Link 'https://learn.microsoft.com/en-us/microsoftteams/teams-classic-client-end-of-availability' -LinkText 'End of availability for classic Teams'))
    }
    elseif ($Pc.Teams.Ok -and $teams.Classic) {
        $findings.Add((New-Finding -Rank 30 -Text 'Classic Teams is still on this PC, next to the new Teams' -Why 'It''s no longer available, and leftovers can start at sign-in and confuse people about which Teams to use.' -Do @('Uninstall Microsoft Teams classic and the Teams Machine-Wide Installer in Settings, Apps.') -Link 'https://learn.microsoft.com/en-us/microsoftteams/teams-classic-client-end-of-availability' -LinkText 'End of availability for classic Teams'))
    }
    elseif ($Pc.Teams.Ok) { $fine.Add('The new Teams is installed, without classic Teams next to it.') }

    if ($Pc.WebView2.Ok -and -not $Pc.WebView2.Value) {
        $findings.Add((New-Finding -Rank 15 -Text 'The WebView2 Runtime isn''t installed' -Why 'The new Teams needs it, and Microsoft asks for the latest version.' -Do @('Install the Evergreen WebView2 Runtime from Microsoft, or ask IT.') -Link 'https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/distribution' -LinkText 'Detect and install WebView2'))
    }

    if ($Pc.Addin.Ok -and $addin.Outlook -and $teams.New) {
        $newest = Get-NewestVersion $addin.Versions
        if (-not $newest -or $null -eq $addin.LoadBehavior) {
            $findings.Add((New-Finding -Rank 20 -Text "The Teams button in Outlook can't show: the add-in $(if (-not $newest) { 'isn''t installed' } else { 'isn''t set up in Outlook' })" -Why 'The Teams Meeting add-in for classic Outlook comes with the Teams desktop app. Without it, there''s no New Teams Meeting button.' -Do @('Quit Outlook and Teams, start Teams, sign out and in again, then start Outlook.', 'If it''s still missing, an admin can register the add-in again, as Microsoft describes.') -Link $script:AddinHelp -LinkText 'Fix Teams Meeting add-in problems'))
        }
        elseif ([int] $addin.LoadBehavior -ne 3) {
            $findings.Add((New-Finding -Rank 20 -Text "Outlook has the Teams Meeting add-in turned off (LoadBehavior $($addin.LoadBehavior))" -Why 'It should be 3, so it loads when Outlook starts. Outlook turns add-ins off when they fail or slow down its start, and then the Teams button is gone.' -Do @('In Outlook, open File, Options, Add-ins. Set Manage to COM Add-ins, select Go, tick Microsoft Teams Meeting Add-in for Microsoft Office, then restart Outlook.') -Link $script:AddinHelp -LinkText 'Fix Teams Meeting add-in problems'))
        }
        else { $fine.Add('The Teams Meeting add-in is set to load in Outlook.') }

        if ($null -ne $addin.Policy -and [int] $addin.Policy -eq 0) {
            $findings.Add((New-Finding -Rank 25 -Text 'A policy makes Outlook block add-ins that read addresses' -Why 'The Outlook object model prompt policy is set to Automatically deny, which stops the Teams Meeting add-in.' -Do @('Ask IT to change the policy, or to add the Teams add-in loader to the trusted add-ins.') -Link $script:AddinHelp -LinkText 'Fix Teams Meeting add-in problems'))
        }
    }

    if ($Pc.Build.Ok -and $Pc.Build.Value -and $Pc.Build.Value -lt $script:MinBuild) {
        $findings.Add((New-Finding -Rank 35 -Text "Windows is too old for Teams: build $($Pc.Build.Value)" -Why "Teams needs Windows 10 build $script:MinBuild or later." -Do @('Update Windows. update-check in this toolkit shows why updates fail.') -Link $script:Requirements -LinkText 'Teams system requirements'))
    }

    if ($Pc.Cache.Ok -and $Pc.Cache.Value -gt $script:BigCacheGb * 1GB) {
        $findings.Add((New-Finding -Rank 45 -Text "The Teams cache has grown to $(Format-Gb $Pc.Cache.Value)" -Why 'Clearing it is Microsoft''s usual first step when Teams misbehaves: it starts slowly, shows old pictures or won''t load. Teams builds it again.' -Do @('Quit Teams from the icon by the clock, then in Settings, Apps, Installed apps, Microsoft Teams, Advanced options, select Reset. Reset also clears personal Teams settings. Or delete the cache folder, as Microsoft describes.') -Link $script:CacheHelp -LinkText 'Clear the Teams cache'))
    }

    $looked = @(
        'Which Teams is installed for this person: the new Teams, classic Teams or both, and whether it''s running'
        'The WebView2 Runtime version'
        'For classic Outlook: the Teams Meeting add-in''s files, its LoadBehavior, and the policy that can block it'
        'The size of the Teams cache'
        'The Windows build'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts; Named = $named }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'thing') worth fixing in Teams on this PC"
        'Most likely first. Click a line for why it matters and what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some parts couldn't be checked" } else { 'Teams looks set up on this PC' }
        'If it still misbehaves, clearing the cache is Microsoft''s usual first step.'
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
    # A made-up laptop that moved to the new Teams, where Outlook turned the add-in off after a slow start.
    param([datetime] $Now)
    @{
        Teams    = New-Part @{ New = '25335.1702.4112.4207'; Classic = $true; Running = $true }
        WebView2 = New-Part '143.0.3650.66'
        Addin    = New-Part @{ Outlook = $true; LoadBehavior = 2; Versions = @('1.25.24302', '1.25.32705'); Policy = $null }
        Cache    = New-Part ([long] 3.4GB)
        Build    = New-Part 26100
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'teams-check-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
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
