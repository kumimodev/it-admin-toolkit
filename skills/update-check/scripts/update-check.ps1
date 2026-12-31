#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.1
.GUID 03eab5e0-c0fa-5ab4-8075-a063be259dc9
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows WindowsUpdate Updates Patching Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"Windows Update keeps failing." This reads the update history on a PC and says, in plain words, what failed, why, and what to try.

.DESCRIPTION
Run it on the PC that won't update. It reads Windows' own update history and turns the error
codes into plain words, using Microsoft's own list of what each code means. It also checks the
things that most often stop updates: a restart that's waiting, a disk that's too full, the
Windows Update service turned off, automatic updates turned off by policy, and Windows 10,
which no longer gets updates without paid extended support.

It only reads. It doesn't search for, download or install anything.

.PARAMETER Days
How far back to look for failures. 30 days by default.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects.

.EXAMPLE
./update-check.ps1 -Demo

.EXAMPLE
./update-check.ps1 -Days 90

.LINK
https://kumimo.dev
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 365)] [int] $Days = 30,
    [switch] $Demo,
    [string] $OutFile,
    [switch] $Force,
    [switch] $PassThru
)

$script:Learn = 'https://learn.microsoft.com'
$script:Errors = "$script:Learn/en-us/troubleshoot/windows-client/installing-updates-features-roles/common-windows-update-errors"
$script:Reference = "$script:Learn/en-us/windows/deployment/update/windows-update-error-reference"
$script:Title = 'Windows Update'
$script:Names = 'the update server your company uses, if it has one'

# When to speak up. Change them to suit your company.
$script:QuietDays = 45
$script:DefenderDays = 7
$script:FreeGb = 10
$script:HistoryLimit = 200
$script:MonthlyPattern = 'Cumulative Update for Windows|Cumulative Update Preview for Windows|Security Update for Windows|Feature update to Windows|Security Monthly Quality Rollup'

# What each error code means, in plain words, from Microsoft's two lists linked above.
# Fix says which advice goes with it: restart, repair, network, service, log or wait.
$script:UpdateErrors = @{
    '0x80070422' = @{ Says = 'the Windows Update service is turned off or not running'; Fix = 'service' }
    '0x8024A000' = @{ Says = 'the Automatic Updates service wasn''t available'; Fix = 'service' }
    '0x80070BC9' = @{ Says = 'Windows needs a restart to finish, or undo, an earlier change'; Fix = 'restart' }
    '0x800F0922' = @{ Says = 'part of the update failed to install, so it was rolled back'; Fix = 'log' }
    '0x800F081F' = @{ Says = 'files Windows needs to install it are missing or damaged (the component store)'; Fix = 'repair' }
    '0x800F0831' = @{ Says = 'Windows'' store of system parts is damaged'; Fix = 'repair' }
    '0x800F0920' = @{ Says = 'the install stopped responding part-way'; Fix = 'repair' }
    '0x80073701' = @{ Says = 'a part the update needs couldn''t be found'; Fix = 'repair' }
    '0x80070020' = @{ Says = 'another program had a file open that the update needed, often antivirus or a backup'; Fix = 'log' }
    '0x80070005' = @{ Says = 'Windows was refused access to a file or a registry key'; Fix = 'log' }
    '0x8024402C' = @{ Says = 'the update server''s name, or the proxy''s, couldn''t be looked up'; Fix = 'network' }
    '0x8024401B' = @{ Says = 'a proxy asked for a sign-in, which Windows Update can''t give'; Fix = 'network' }
    '0x80244018' = @{ Says = 'the update server or a proxy refused the request (403)'; Fix = 'network' }
    '0x80244022' = @{ Says = 'the update server said it was unavailable (503)'; Fix = 'network' }
    '0x80072EFD' = @{ Says = 'the connection timed out, often a firewall or proxy in the way'; Fix = 'network' }
    '0x80072EFE' = @{ Says = 'the connection timed out, often a firewall or proxy in the way'; Fix = 'network' }
    '0x80D02002' = @{ Says = 'the download timed out, often a firewall or proxy in the way'; Fix = 'network' }
    '0x8024001F' = @{ Says = 'there was no network connection'; Fix = 'network' }
    '0x80246007' = @{ Says = 'the update hadn''t finished downloading'; Fix = 'wait' }
    '0x80240020' = @{ Says = 'it needed someone to be signed in to the PC'; Fix = 'wait' }
    '0x80240022' = @{ Says = 'every update in the batch failed, so look at the other codes'; Fix = 'log' }
    '0x80240FFF' = @{ Says = 'something failed that has no more specific code'; Fix = 'log' }
}
$script:FixSteps = @{
    restart = 'Restart the PC (Restart, not Shut down), then try Windows Update again.'
    repair  = 'In an administrator window run: DISM /Online /Cleanup-Image /RestoreHealth, then sfc /scannow. Restart and try again.'
    network = 'Run network-check from this toolkit. If it can reach Microsoft, ask whoever runs the firewall or proxy to allow Windows Update''s addresses.'
    service = 'Open Services and check Windows Update isn''t set to Disabled. If a policy turned it off, ask your IT team.'
    log     = 'Look in C:\Windows\Logs\CBS\CBS.log around the time it failed: the lines with "error" say which part.'
    wait    = 'Usually nothing to fix: leave the PC on and signed in, and Windows Update tries again by itself.'
}

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Whether new updates are waiting. It reads the history and doesn''t search, so it can''t start a download.'
    'Whether someone paused updates in Settings'
    'Intune update rings and Windows Update for Business settings that come through MDM. It reads the Group Policy ones.'
    'Driver and firmware updates from the PC maker''s own tool'
    'Microsoft Store app updates and Microsoft 365 app updates'
    'Updates installed by hand with a .msu file, if Windows didn''t record them in its history'
    'What''s inside the CBS log. It points you there.'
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

function Get-UpdateHistory {
    # Windows' own update history, newest first. This only reads it: nothing is searched for or installed.
    $session = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
    $count = $searcher.GetTotalHistoryCount()
    if ($count -lt 1) { return @() }
    @($searcher.QueryHistory(0, [math]::Min($count, $script:HistoryLimit)) | Where-Object { $_.Title } | ForEach-Object {
            [pscustomobject]@{
                Date   = ([datetime] $_.Date).ToLocalTime()
                Title  = [string] $_.Title
                Result = [int] $_.ResultCode
                Code   = '0x{0:X8}' -f ([int] $_.HResult)
            }
        })
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC that won''t update. To see what it does, add -Demo.' }

    @{
        Windows = Read-Part {
            $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
            $version = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
            [pscustomobject]@{ Caption = $os.Caption; Build = $os.BuildNumber; Release = $version.DisplayVersion; Ubr = $version.UBR }
        }
        History = Read-Part { Get-UpdateHistory }
        Restart = Read-Part {
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
        }
        Disk    = Read-Part { Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction Stop | Select-Object -Property DeviceID, Size, FreeSpace }
        Service = Read-Part { @(Get-Service -Name wuauserv, BITS -ErrorAction Stop | Select-Object -Property Name, Status, @{ Name = 'StartType'; Expression = { [string] $_.StartType } }) }
        Policy  = Read-Part {
            $wu = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -ErrorAction SilentlyContinue
            $au = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -ErrorAction SilentlyContinue
            [pscustomobject]@{
                Server        = if ($au.UseWUServer -eq 1) { [string] $wu.WUServer } else { '' }
                NoAutoUpdate  = ($au.NoAutoUpdate -eq 1)
                TargetRelease = if ($wu.TargetReleaseVersion -eq 1) { [string] $wu.TargetReleaseVersionInfo } else { '' }
                DeferQuality  = [int] $wu.DeferQualityUpdatesPeriodInDays
                DeferFeature  = [int] $wu.DeferFeatureUpdatesPeriodInDays
            }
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


function Test-Defender {
    # Microsoft Defender's daily signature updates fill the history, so they're counted on their own.
    param([string] $Title)
    $Title -match 'Security Intelligence Update|Definition Update|Microsoft Defender Antivirus antimalware platform'
}

function Get-ShortTitle {
    # "2026-05 Cumulative Update for Windows 11, version 24H2 for x64-based Systems (KB5058411)" is long for a screen.
    param([string] $Title)
    $kb = [regex]::Match($Title, 'KB\d+').Value
    $short = ($Title -replace '\s*\(KB\d+\)', '' -replace ' for (x64|ARM64)(-based Systems)?$', '').Trim()
    if ($kb) { "$short ($kb)" } else { $short }
}

function Get-Result {
    param([hashtable] $Pc, [datetime] $Now, [int] $Days = 30)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $named = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Windows', 'History', 'Restart', 'Disk', 'Service', 'Policy') { if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) } }

    $history = @($Pc.History.Value | Sort-Object Date -Descending)
    $windowsOnes = @($history | Where-Object { -not (Test-Defender $_.Title) })
    $defenderOnes = @($history | Where-Object { Test-Defender $_.Title })
    # The monthly update is the one that matters. Small tools like the removal tool install even when it fails.
    $monthly = @($windowsOnes | Where-Object { $_.Title -match $script:MonthlyPattern })
    $lastGood = @($(if ($monthly.Count) { $monthly } else { $windowsOnes }) | Where-Object { $_.Result -in 2, 3 }) | Select-Object -First 1
    $lastDefender = $defenderOnes | Where-Object { $_.Result -in 2, 3 } | Select-Object -First 1
    $since = $Now.AddDays(-$Days)
    # A failure only counts if the same update hasn't installed since. Windows often gets there on the second try.
    $failed = @($windowsOnes | Where-Object { $_.Result -in 4, 5 -and $_.Date -ge $since } | Where-Object {
            $attempt = $_
            -not ($windowsOnes | Where-Object { $_.Title -eq $attempt.Title -and $_.Result -in 2, 3 -and $_.Date -gt $attempt.Date })
        })

    # ---- The facts ----
    $windows = $Pc.Windows.Value
    if ($windows) { $facts.Add((New-Note 'Windows' "$($windows.Caption -replace '^Microsoft ', '')$(if ($windows.Release) { ", version $($windows.Release)" }), build $($windows.Build)$(if ($windows.Ubr) { ".$($windows.Ubr)" })")) }
    if ($lastGood) { $facts.Add((New-Note 'Last Windows update' "$(Get-Ago $lastGood.Date $Now): $(Get-ShortTitle $lastGood.Title)")) }
    elseif ($Pc.History.Ok) { $facts.Add((New-Note 'Last Windows update' 'none in the history')) }
    if ($lastDefender) { $facts.Add((New-Note 'Defender signatures' "updated $(Get-Ago $lastDefender.Date $Now)")) }
    if ($Pc.History.Ok) { $facts.Add((New-Note "Failed in $Days days" "$(Get-Count @($failed | Select-Object -ExpandProperty Title -Unique).Count 'update') ($(Get-Count @($failed).Count 'try' 'tries')), not counting ones that installed later")) }
    if ($Pc.Restart.Ok) { $facts.Add((New-Note 'Restart waiting' $(if ($Pc.Restart.Value) { 'yes' } else { 'no' }))) }
    $disk = $Pc.Disk.Value
    if ($disk -and $disk.Size) { $facts.Add((New-Note "Free on $($disk.DeviceID)" (Format-Gb $disk.FreeSpace))) }
    $policy = $Pc.Policy.Value
    if ($policy) {
        $facts.Add((New-Note 'Updates come from' $(if ($policy.Server) { 'your company''s update server (WSUS)' } else { 'Windows Update' })))
        if ($policy.Server) { $named.Add((New-Note 'Update server' $policy.Server)) }
        if ($policy.TargetRelease) { $facts.Add((New-Note 'Held at version' $policy.TargetRelease)) }
        if ($policy.DeferQuality -or $policy.DeferFeature) { $facts.Add((New-Note 'Delayed by policy' "monthly updates $($policy.DeferQuality) days, new versions $($policy.DeferFeature) days")) }
    }

    # ---- What to fix ----
    $service = @($Pc.Service.Value | Where-Object { $_.Name -eq 'wuauserv' }) | Select-Object -First 1
    if ($service -and $service.StartType -eq 'Disabled') {
        $findings.Add((New-Finding -Rank 10 -Text 'The Windows Update service is turned off' -Why 'Set to Disabled, nothing can update. Error 0x80070422 is what that looks like in the history.' -Do @($script:FixSteps.service) -Link $script:Errors -LinkText 'Common Windows Update errors'))
    }
    elseif ($service) { $fine.Add('The Windows Update service is allowed to run.') }

    if (@($failed).Count) {
        $groups = @($failed | Group-Object Title | Sort-Object Count -Descending)
        $items = [System.Collections.Generic.List[object]]::new()
        $fixes = [System.Collections.Generic.List[string]]::new()
        foreach ($group in $groups) {
            $latest = $group.Group | Sort-Object Date -Descending | Select-Object -First 1
            $known = $script:UpdateErrors[$latest.Code]
            $meaning = if ($known) { $known.Says } else { 'a code not on Microsoft''s common list: search for it in the error reference' }
            $items.Add((New-Note (Get-ShortTitle $group.Name) "$(Get-Count $group.Count 'try' 'tries'), last $(Get-Ago $latest.Date $Now). $($latest.Code): $meaning"))
            $step = if ($known) { $script:FixSteps[$known.Fix] } else { "Look up $($latest.Code) in Microsoft's Windows Update error reference." }
            if (-not $fixes.Contains($step)) { $fixes.Add($step) }
        }
        $findings.Add((New-Finding -Rank 15 -Text "$(Get-Count $groups.Count 'update') failed to install in the last $Days days" -Why 'Each line says what Windows reported, in plain words. The same code twice usually means the same cause.' -Items $items -Do $fixes -Link $script:Errors -LinkText 'Common Windows Update errors'))
    }
    elseif ($Pc.History.Ok) { $fine.Add("No update has failed in the last $Days days without installing later.") }

    if ($Pc.Restart.Value -eq $true) {
        $findings.Add((New-Finding -Rank 20 -Text 'A restart is waiting, to finish installing updates' -Why 'Until it restarts, the next updates often wait or fail.' -Do @('Save your work and restart. Use Restart, not Shut down.')))
    }

    if ($disk -and $disk.Size -and [double] $disk.FreeSpace -lt $script:FreeGb * 1GB) {
        $findings.Add((New-Finding -Rank 25 -Text "Only $(Format-Gb $disk.FreeSpace) free on $($disk.DeviceID)" -Why 'Updates need room to download and unpack, and big ones need much more.' -Do @('Run disk-space from this toolkit to see what''s safe to clean.')))
    }

    if ($lastGood -and ($Now - $lastGood.Date).TotalDays -ge $script:QuietDays) {
        $findings.Add((New-Finding -Rank 30 -Text "No monthly Windows update has installed for $([int] [math]::Floor(($Now - $lastGood.Date).TotalDays)) days" -Why 'Microsoft releases security updates every month, so this PC is missing at least one.' -Do @('Open Settings, Windows Update, and check for updates. If it says it''s up to date, look at Delayed by policy and Updates come from above.') -Link 'https://learn.microsoft.com/en-us/windows/deployment/update/release-cycle' -LinkText 'How often Windows updates come out'))
    }
    elseif ($lastGood) { $fine.Add("A monthly Windows update installed in the last $script:QuietDays days.") }
    elseif ($Pc.History.Ok -and -not $history.Count) { $unseen.Add((New-Note 'History' 'Windows has no update history on this PC. It may have been cleared, or the PC is new.')) }

    if ($policy -and $policy.NoAutoUpdate) {
        $findings.Add((New-Finding -Rank 35 -Text 'Automatic updates are turned off by a policy' -Why 'Updates only install when someone starts them by hand.' -Do @('Ask your IT team whether that''s on purpose. It''s set in Group Policy (NoAutoUpdate).') -Link 'https://learn.microsoft.com/en-us/windows/deployment/update/waas-wu-settings' -LinkText 'Windows Update settings'))
    }

    # The LTSC editions of Windows 10 have their own, longer support dates, so they're left out here.
    if ($windows -and $windows.Caption -match 'Windows 10' -and $windows.Caption -notmatch 'LTSC') {
        $findings.Add((New-Finding -Rank 40 -Text 'This PC runs Windows 10, which stopped getting updates on 14 October 2025' -Why 'Without paid Extended Security Updates, there are no more security fixes for it.' -Do @('Run pc-info from this toolkit to see if it can run Windows 11.') -Link 'https://learn.microsoft.com/en-us/lifecycle/products/windows-10-home-and-pro' -LinkText 'Windows 10 support dates'))
    }

    if ($lastDefender -and ($Now - $lastDefender.Date).TotalDays -ge $script:DefenderDays) {
        $findings.Add((New-Finding -Rank 45 -Text "Microsoft Defender's signatures haven't updated for $([int] [math]::Floor(($Now - $lastDefender.Date).TotalDays)) days" -Why 'They normally update every day. Old ones miss new threats. Another antivirus may have taken over, which is fine.' -Do @('Open Windows Security, Virus and threat protection, Protection updates, and check for updates.')))
    }

    $looked = @(
        "The last $script:HistoryLimit entries in Windows' own update history, with failures from the last $Days days"
        'Each error code, matched against Microsoft''s list of common Windows Update errors'
        'Whether a restart is waiting, and the free space on the Windows drive'
        'Whether the Windows Update service is set to Disabled'
        'Group Policy for Windows Update: company update server, automatic updates off, held version, delays'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts; Named = $named }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'thing') stopping or slowing updates on this PC"
        'Most urgent first. Click a line for what Windows said and what to try.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some parts couldn't be read" } else { 'Nothing found that''s stopping updates' }
        'Have a look at what this tool never checks, like paused updates and Intune update rings.'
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
        foreach ($fact in @($Result.Named) + @($Result.Facts)) { & $add "<tr><th>$(Protect $fact.Name)</th><td>$(Protect $fact.Note)</td></tr>" }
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

function New-Entry {
    param([datetime] $Date, [string] $Title, [int] $Result, [string] $Code = '0x00000000')
    [pscustomobject]@{ Date = $Date; Title = $Title; Result = $Result; Code = $Code }
}

function Get-DemoFacts {
    # A made-up laptop that hasn't managed an update for two months.
    param([datetime] $Now)
    $month = $Now.ToString('yyyy-MM')
    $cu = "$month Cumulative Update for Windows 11, version 24H2 for x64-based Systems (KB5058411)"
    $net = "$month Cumulative Update for .NET Framework 3.5 and 4.8.1 for Windows 11, version 24H2 for x64 (KB5056580)"
    @{
        Windows = New-Part ([pscustomobject]@{ Caption = 'Microsoft Windows 11 Pro'; Build = '26100'; Release = '24H2'; Ubr = 3775 })
        History = New-Part @(
            New-Entry $Now.AddDays(-1) $cu 4 '0x800F0922'
            New-Entry $Now.AddDays(-2).AddHours(-3) 'Security Intelligence Update for Microsoft Defender Antivirus - KB2267602 (Version 1.429.88.0)' 2
            New-Entry $Now.AddDays(-4) $cu 4 '0x800F0922'
            New-Entry $Now.AddDays(-9) $net 4 '0x80070BC9'
            New-Entry $Now.AddDays(-11) $cu 4 '0x800F0922'
            New-Entry $Now.AddDays(-12) 'Windows Malicious Software Removal Tool x64 - v5.148 (KB890830)' 4 '0x80072EFD'
            New-Entry $Now.AddDays(-12).AddHours(2) 'Windows Malicious Software Removal Tool x64 - v5.148 (KB890830)' 2
            New-Entry $Now.AddDays(-63) "$($Now.AddDays(-63).ToString('yyyy-MM')) Cumulative Update for Windows 11, version 24H2 for x64-based Systems (KB5053598)" 2
        )
        Restart = New-Part $true
        Disk    = New-Part ([pscustomobject]@{ DeviceID = 'C:'; Size = 255466762240; FreeSpace = 7516192768 })
        Service = New-Part @(
            [pscustomobject]@{ Name = 'BITS'; Status = 'Stopped'; StartType = 'Manual' }
            [pscustomobject]@{ Name = 'wuauserv'; Status = 'Running'; StartType = 'Manual' }
        )
        Policy  = New-Part ([pscustomobject]@{ Server = ''; NoAutoUpdate = $false; TargetRelease = ''; DeferQuality = 0; DeferFeature = 0 })
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'update-check-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we read anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$pc = if ($Demo) { Get-DemoFacts -Now $now } else { Get-PcFacts }
$result = Get-Result -Pc $pc -Now $now -Days $Days
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Named = $result.Named; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

if ($Demo) { 'Demo: this PC and everything on it are made up.' }
foreach ($fact in $result.Facts) { '{0,-24} {1}' -f $fact.Name, $fact.Note }
''
"Worth fixing, most urgent first: $(@($result.Findings).Count)"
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
