#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.0
.GUID cd1c2731-b7c3-55ba-8df9-4b9fded6f24a
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows Camera Microphone Headset Audio Bluetooth DeviceManager Teams Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"My camera or headset doesn't work in Teams." This checks the camera, microphones, speakers and Bluetooth on a PC: whether Windows lets apps use them, whether another app is holding the camera, and which devices Device Manager says have a problem.

.DESCRIPTION
Run it on the PC, as the person with the problem, in a normal window. It lists the cameras,
microphones, speakers and headsets Windows can see, and reads the privacy switches for the camera
and microphone: for all apps, for desktop apps like Zoom and browsers, and for Teams, plus any
company policy that turns them off. It says when an app is using the camera right now, checks
the Windows Audio service, and lists every device with a Device Manager error code, in plain words.

It only reads. It doesn't turn on the camera or microphone, change a privacy switch, or touch a driver.

The screen shows device and app names, because those are what you need. It reads no recordings.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects, instead of the summary.

.EXAMPLE
./device-check.ps1 -Demo

.EXAMPLE
./device-check.ps1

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
# How Windows names microphones and headsets, in English and the main European languages, like Mikrofon, Microfoon and Microfono.
$script:MicWords = 'micr.(phone|fone?|foon|fono)|mikrofon|\bmic\b|line in|headset'
$script:NotMicWords = 'earphone|headphone|speaker|kopfh|lautsprecher|haut-parleur|altavoz|luidspreker|altoparlant'
$script:Title = 'Camera, microphone and headset'
$script:Names = 'the devices and apps on this PC'
$script:Codes = 'https://learn.microsoft.com/en-us/windows-hardware/drivers/install/device-manager-error-messages'
$script:Teams = 'MSTeams_8wekyb3d8bbwe'

# Device Manager's error codes in plain words, with Microsoft's own advice. Codes not here show their number.
$script:DeviceErrors = @{
    1  = @{ Says = 'not set up, no driver installed'; Do = 'Update the driver in Device Manager.' }
    10 = @{ Says = 'it can''t start'; Do = 'Update the driver in Device Manager. For a USB headset or camera, try another USB port.' }
    14 = @{ Says = 'it needs a restart'; Do = 'Restart the PC.' }
    22 = @{ Says = 'switched off in Device Manager'; Do = 'If it should work, right-click it in Device Manager and select Enable device.' }
    28 = @{ Says = 'its driver isn''t installed'; Do = 'Get the latest driver from the maker''s website, or from Windows Update, optional updates.' }
    29 = @{ Says = 'switched off in the BIOS'; Do = 'Turn it on in the BIOS settings.' }
    31 = @{ Says = 'Windows can''t load its driver'; Do = 'Update the driver in Device Manager.' }
    32 = @{ Says = 'its driver is switched off'; Do = 'Ask IT, as the driver''s start type was set to disabled.' }
    39 = @{ Says = 'its driver is damaged or missing'; Do = 'Reinstall the driver, or get a new one from the maker.' }
    43 = @{ Says = 'Windows stopped it after it reported a problem'; Do = 'Uninstall it in Device Manager and restart, so Windows sets it up again. Unplug and replug USB devices.' }
    48 = @{ Says = 'its driver is blocked as known to cause problems'; Do = 'Get a newer driver from the maker.' }
    52 = @{ Says = 'its driver''s signature can''t be checked'; Do = 'Get a properly signed driver from the maker or Windows Update.' }
}

# Device Manager groups that matter for calls.
$script:CallClasses = 'Camera', 'Image', 'AudioEndpoint', 'MEDIA', 'Bluetooth'

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Which camera, microphone and speaker Teams or Zoom has chosen. That''s in each app''s own device settings.'
    'Whether a headset is muted, or its volume is turned down, on the headset itself'
    'Sound levels, and whether the right microphone is the Windows default'
    'Devices that aren''t plugged in or paired right now'
    'Whether a newer driver exists. Device Manager or the maker''s site says that.'
    'Camera covers and privacy shutters on the laptop itself'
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

function Get-SwitchValue { param([string] $Path) (Get-ItemProperty -Path $Path -ErrorAction SilentlyContinue).Value }

function Read-Access {
    # The switches Settings, Privacy keeps for one kind of device: webcam or microphone.
    param([string] $Kind, [string] $Policy)
    $store = "SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\$Kind"
    $inUse = @(foreach ($key in @(Get-ChildItem -Path "HKCU:\$store" -ErrorAction SilentlyContinue) + @(Get-ChildItem -Path "HKCU:\$store\NonPackaged" -ErrorAction SilentlyContinue)) {
            $times = Get-ItemProperty -Path $key.PSPath -ErrorAction SilentlyContinue
            if ($times.LastUsedTimeStart -and $times.LastUsedTimeStop -eq 0) { $key.PSChildName }
        })
    @{
        Policy  = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy' -ErrorAction SilentlyContinue).$Policy
        Device  = Get-SwitchValue "HKLM:\$store"
        Apps    = Get-SwitchValue "HKCU:\$store"
        Desktop = Get-SwitchValue "HKCU:\$store\NonPackaged"
        Teams   = Get-SwitchValue "HKCU:\$store\$script:Teams"
        InUse   = $inUse
    }
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC with the camera or headset problem. To see what it does, add -Demo.' }

    @{
        Devices    = Read-Part { @(Get-CimInstance -ClassName Win32_PnPEntity -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Name = [string] $_.Name; Class = [string] $_.PNPClass; Code = [int] $_.ConfigManagerErrorCode } }) }
        Camera     = Read-Part { Read-Access 'webcam' 'LetAppsAccessCamera' }
        Microphone = Read-Part { Read-Access 'microphone' 'LetAppsAccessMicrophone' }
        Audio      = Read-Part { @(Get-Service -Name Audiosrv, AudioEndpointBuilder -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Running = $_.Status -eq 'Running' } }) }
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


function Get-AppName {
    # Settings keeps desktop apps as their path with # for \, and Store apps by package name.
    param([string] $Key)
    if ($Key -eq $script:Teams) { return 'Microsoft Teams' }
    if ($Key -match '#') { return ($Key -split '#')[-1] }
    ($Key -split '_')[0]
}

function Get-DeviceNote { param($Device) $known = $script:DeviceErrors[$Device.Code]; New-Note $Device.Name "Code $($Device.Code)$(if ($known) { ", $($known.Says)" })" }

function Get-DeviceStep { param([object[]] $List) @($List | ForEach-Object { $script:DeviceErrors[$_.Code].Do } | Where-Object { $_ } | Select-Object -Unique) }

function Get-Blocked {
    # Which privacy switches stop apps using this kind of device. The company policy beats the rest.
    param([hashtable] $Access)
    $off = [System.Collections.Generic.List[string]]::new()
    if ([int] $Access.Policy -eq 2) { $off.Add('your organisation''s policy turns it off for apps') }
    elseif ([int] $Access.Policy -ne 1) {
        if ($Access.Device -eq 'Deny') { $off.Add('access is off for everyone on this PC') }
        if ($Access.Apps -eq 'Deny') { $off.Add('access is off for apps') }
        if ($Access.Desktop -eq 'Deny') { $off.Add('desktop apps like Zoom and browsers aren''t allowed') }
        if ($Access.Teams -eq 'Deny') { $off.Add('Teams isn''t allowed') }
    }
    $off
}

function Get-Result {
    param([hashtable] $Pc, [datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $named = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Devices', 'Camera', 'Microphone', 'Audio') { if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) } }
    $devices = @($Pc.Devices.Value | Where-Object { $null -ne $_ })
    $cameras = @($devices | Where-Object { $_.Class -eq 'Camera' -or ($_.Class -eq 'Image' -and $_.Name -match 'cam') })
    $endpoints = @($devices | Where-Object Class -EQ 'AudioEndpoint')
    # Windows names these in its own language, so the usual European words for a microphone count too.
    $mics = @($endpoints | Where-Object { $_.Name -match $script:MicWords -and $_.Name -notmatch $script:NotMicWords })
    $speakers = @($endpoints | Where-Object { $mics -notcontains $_ })

    # ---- The facts ----
    if ($Pc.Devices.Ok) {
        $facts.Add((New-Note 'Cameras' $(if ($cameras.Count) { Join-Name $cameras.Name } else { 'none found' })))
        $facts.Add((New-Note 'Microphones' $(if ($mics.Count) { Join-Name $mics.Name } else { 'none found' })))
        $facts.Add((New-Note 'Speakers and headphones' $(if ($speakers.Count) { Join-Name $speakers.Name } else { 'none found' })))
    }
    foreach ($kind in 'Camera', 'Microphone') {
        if ($Pc[$kind].Ok) { $off = @(Get-Blocked $Pc[$kind].Value); $facts.Add((New-Note "$kind access" $(if ($off.Count) { "limited: $($off -join '; ')" } else { 'allowed' }))) }
    }
    if ($Pc.Audio.Ok) { $facts.Add((New-Note 'Windows Audio service' $(if (@($Pc.Audio.Value | Where-Object { -not $_.Running }).Count) { 'not running' } else { 'running' }))) }

    # ---- What to fix ----
    $rank = 10
    foreach ($kind in 'Camera', 'Microphone') {
        if (-not $Pc[$kind].Ok) { $rank++; continue }
        $access = $Pc[$kind].Value
        $off = @(Get-Blocked $access)
        $word = $kind.ToLowerInvariant()
        if ([int] $access.Policy -eq 2) {
            $findings.Add((New-Finding -Rank $rank -Text "Your organisation's policy turns the $word off for apps" -Why "A company policy (Let Windows apps access the $word) is set to Force Deny, so no app can use it and the switch in Settings is greyed out." -Do @('Ask IT whether that''s meant to apply to this PC. It''s set in Intune or Group Policy.') -Link 'https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-privacy' -LinkText "Policy: Let apps access the $word"))
        }
        elseif ($off.Count) {
            $findings.Add((New-Finding -Rank $rank -Text "The $word is blocked in Settings: $($off -join '; ')" -Why "Windows won't hand the $word to an app the switch blocks. The app then finds no $word at all$(if ($kind -eq 'Camera') { ', or shows a black picture' } else { ', or nobody can hear the person' })." -Do @("Open Settings, Privacy and security, $kind. Turn on $kind access, Let apps access your $word, Let desktop apps access your $word, and the switch for Teams.") -Link 'https://support.microsoft.com/en-us/windows/manage-app-permissions-for-your-camera-in-windows-87ebc757-1f87-7bbf-84b5-0686afb6ca6b' -LinkText 'Camera and microphone permissions in Windows'))
        }
        $rank++
    }

    $broken = @($devices | Where-Object { $_.Code -and $_.Code -ne 45 })
    $callBroken = @($broken | Where-Object { $_.Class -in $script:CallClasses })
    $otherBroken = @($broken | Where-Object { $_.Class -notin $script:CallClasses })
    if ($callBroken.Count) {
        $findings.Add((New-Finding -Rank 20 -Text "$(Get-Count $callBroken.Count 'camera, sound or Bluetooth device' 'camera, sound and Bluetooth devices') with a problem: $(Join-Name $callBroken.Name)" -Why 'Device Manager marks these with an error code, so apps can''t use them.' -Items @($callBroken | ForEach-Object { Get-DeviceNote $_ }) -Do (@(Get-DeviceStep $callBroken) + 'Then run this again.') -Link $script:Codes -LinkText 'Device Manager error codes'))
    }

    if ($Pc.Devices.Ok -and -not $cameras.Count) {
        $findings.Add((New-Finding -Rank 25 -Text 'No camera found' -Why 'Windows doesn''t see a working camera, so no app can use one.' -Do @('Check the laptop''s camera switch or shutter, and for a USB camera, the cable and another port.', 'Some laptops turn the camera off with a key, often F8 or F10, or in the BIOS.')))
    }
    if ($Pc.Devices.Ok -and -not $mics.Count) {
        $findings.Add((New-Finding -Rank 26 -Text 'No microphone found' -Why 'Windows doesn''t see a microphone, so no app can use one.' -Do @('Plug the headset in again, or pair it again for Bluetooth. For a built-in microphone, check it isn''t switched off in Device Manager.')))
    }

    if ($Pc.Audio.Ok -and @($Pc.Audio.Value | Where-Object { -not $_.Running }).Count) {
        $findings.Add((New-Finding -Rank 30 -Text 'The Windows Audio service isn''t running' -Why 'Without it, no app can play or record sound.' -Do @('Restart the PC. If it''s still not running, ask IT to check the Windows Audio service.')))
    }
    elseif ($Pc.Audio.Ok) { $fine.Add('The Windows Audio service is running.') }

    if ($Pc.Camera.Ok -and @($Pc.Camera.Value.InUse).Count) {
        $users = @($Pc.Camera.Value.InUse | ForEach-Object { Get-AppName $_ } | Select-Object -Unique)
        $findings.Add((New-Finding -Rank 35 -Text "An app is using the camera right now: $($users -join ', ')" -Why 'Most cameras work with one app at a time. While another app holds it, Teams can show no picture.' -Do @('Close that app fully, including from the icons by the clock, then try again.')))
    }

    if ($otherBroken.Count) {
        $findings.Add((New-Finding -Rank 40 -Text "$(Get-Count $otherBroken.Count 'other device') with a problem in Device Manager" -Why 'Not about calls, but worth knowing.' -Items @($otherBroken | ForEach-Object { Get-DeviceNote $_ }) -Do (@(Get-DeviceStep $otherBroken) | Select-Object -First 3) -Link $script:Codes -LinkText 'Device Manager error codes'))
    }
    elseif ($Pc.Devices.Ok -and -not $callBroken.Count) { $fine.Add('No device has an error in Device Manager.') }

    $looked = @(
        'Every device Device Manager shows, its group and any error code'
        'The camera and microphone switches in Settings, Privacy: for everyone, for apps, for desktop apps and for Teams'
        'The company policies that turn the camera and microphone off for apps'
        'Whether an app is using the camera right now'
        'The Windows Audio services'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts; Named = $named }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'thing') in the way of the camera and sound"
        'Most likely first. Click a line for why it matters and what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some parts couldn't be checked" } else { 'Windows lets apps use the camera and microphone' }
        'If a call still has no picture or sound, check which devices the app itself has chosen.'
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

function New-Device { param([string] $Name, [string] $Class, [int] $Code = 0) [pscustomobject]@{ Name = $Name; Class = $Class; Code = $Code } }

function Get-DemoFacts {
    # A made-up laptop: Zoom still holds the camera, and the microphone is off for desktop apps.
    param([datetime] $Now)
    @{
        Devices    = New-Part @(
            New-Device 'Integrated Camera' 'Camera'
            New-Device 'Microphone Array (Realtek(R) Audio)' 'AudioEndpoint'
            New-Device 'Headset Microphone (Jabra Evolve2 65)' 'AudioEndpoint'
            New-Device 'Speakers (Realtek(R) Audio)' 'AudioEndpoint'
            New-Device 'Headphones (Jabra Evolve2 65)' 'AudioEndpoint'
            New-Device 'Realtek(R) Audio' 'MEDIA'
            New-Device 'Intel(R) Wireless Bluetooth(R)' 'Bluetooth' 43
            New-Device 'Synaptics FS7605 Touch Fingerprint Sensor' 'Biometric' 28
            New-Device 'USB Root Hub (USB 3.0)' 'USB'
        )
        Camera     = New-Part @{ Policy = $null; Device = 'Allow'; Apps = 'Allow'; Desktop = 'Allow'; Teams = 'Allow'; InUse = @('C:#Users#demo#AppData#Roaming#Zoom#bin#Zoom.exe') }
        Microphone = New-Part @{ Policy = $null; Device = 'Allow'; Apps = 'Allow'; Desktop = 'Deny'; Teams = 'Allow'; InUse = @() }
        Audio      = New-Part @([pscustomobject]@{ Name = 'Audiosrv'; Running = $true }, [pscustomobject]@{ Name = 'AudioEndpointBuilder'; Running = $true })
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'device-check-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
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
