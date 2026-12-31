#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.0
.GUID b914dbd5-2537-5d68-b311-f98f9c7f93eb
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows BlueScreen BSOD Crash StopError EventLog Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"My PC keeps crashing." This reads Windows' own logs for blue screens, sudden power-offs, hardware errors and apps that keep crashing, and says what each one usually means.

.DESCRIPTION
Run it on the PC that crashes. It reads the System and Application logs for the last 30 days:
every unexpected restart, with the blue screen's stop code when there was one, hardware errors
that Windows recorded, and which apps crashed or stopped responding, and how often. Each stop
code is turned into its name from Microsoft's list and a plain-words hint about the usual cause.

It only reads. It doesn't open dump files or change any setting.

.PARAMETER Days
How far back to look. 30 days by default.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects.

.EXAMPLE
./crash-check.ps1 -Demo

.EXAMPLE
./crash-check.ps1 -Days 90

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
$script:BlueScreenHelp = "$script:Learn/en-us/troubleshoot/windows-client/performance/stop-error-or-blue-screen-error-troubleshooting"
$script:StopCodeList = "$script:Learn/en-us/windows-hardware/drivers/debugger/bug-check-code-reference2"
$script:PowerHelp = "$script:Learn/en-us/troubleshoot/windows-client/performance/event-id-41-restart"
$script:Title = 'Crashes'
$script:Names = 'the apps that crashed on this PC'

# When to speak up. Change them to suit your company.
$script:AppCrashes = 3
$script:AppHangs = 3

# Stop codes from Microsoft's bug check code reference, with the usual cause in plain words.
# Kind picks the advice: driver, memory, disk, hardware, graphics or boot.
$script:StopCodes = @{
    '0x0000000A' = @{ Name = 'IRQL_NOT_LESS_OR_EQUAL'; Says = 'usually a faulty or outdated driver'; Kind = 'driver' }
    '0x000000D1' = @{ Name = 'DRIVER_IRQL_NOT_LESS_OR_EQUAL'; Says = 'a driver used memory it shouldn''t have'; Kind = 'driver' }
    '0x0000001E' = @{ Name = 'KMODE_EXCEPTION_NOT_HANDLED'; Says = 'a driver hit an error it couldn''t handle'; Kind = 'driver' }
    '0x0000003B' = @{ Name = 'SYSTEM_SERVICE_EXCEPTION'; Says = 'a driver or part of Windows hit an error it couldn''t handle'; Kind = 'driver' }
    '0x0000007E' = @{ Name = 'SYSTEM_THREAD_EXCEPTION_NOT_HANDLED'; Says = 'a driver hit an error it couldn''t handle'; Kind = 'driver' }
    '0x0000009F' = @{ Name = 'DRIVER_POWER_STATE_FAILURE'; Says = 'a driver didn''t cope with sleep, wake or shut down'; Kind = 'driver' }
    '0x00000133' = @{ Name = 'DPC_WATCHDOG_VIOLATION'; Says = 'a driver took too long, often storage drivers or firmware'; Kind = 'driver' }
    '0x00000139' = @{ Name = 'KERNEL_SECURITY_CHECK_FAILURE'; Says = 'Windows found damaged data, often from a driver'; Kind = 'driver' }
    '0x0000001A' = @{ Name = 'MEMORY_MANAGEMENT'; Says = 'a memory problem: faulty memory or a driver'; Kind = 'memory' }
    '0x00000050' = @{ Name = 'PAGE_FAULT_IN_NONPAGED_AREA'; Says = 'memory that should be there wasn''t: faulty memory or a driver'; Kind = 'memory' }
    '0x00000019' = @{ Name = 'BAD_POOL_HEADER'; Says = 'damaged memory, often from a driver'; Kind = 'memory' }
    '0x000000C2' = @{ Name = 'BAD_POOL_CALLER'; Says = 'something misused memory, often a driver'; Kind = 'memory' }
    '0x0000007A' = @{ Name = 'KERNEL_DATA_INPAGE_ERROR'; Says = 'Windows couldn''t read what it needed from the disk'; Kind = 'disk' }
    '0x0000007B' = @{ Name = 'INACCESSIBLE_BOOT_DEVICE'; Says = 'Windows couldn''t reach its own disk while starting'; Kind = 'boot' }
    '0x000000EF' = @{ Name = 'CRITICAL_PROCESS_DIED'; Says = 'a part of Windows it can''t run without stopped'; Kind = 'disk' }
    '0x000000F4' = @{ Name = 'CRITICAL_OBJECT_TERMINATION'; Says = 'a part of Windows it can''t run without stopped, often after a disk error'; Kind = 'disk' }
    '0x00000116' = @{ Name = 'VIDEO_TDR_FAILURE'; Says = 'the graphics driver stopped responding and couldn''t recover'; Kind = 'graphics' }
    '0x00000124' = @{ Name = 'WHEA_UNCORRECTABLE_ERROR'; Says = 'the hardware itself reported a fault it couldn''t fix'; Kind = 'hardware' }
    '0x0000009C' = @{ Name = 'MACHINE_CHECK_EXCEPTION'; Says = 'the processor reported a hardware fault'; Kind = 'hardware' }
}
$script:CrashSteps = @{
    driver   = 'Update drivers, starting with any installed or updated just before the crashes began. If it started after a driver update, roll that driver back in Device Manager.'
    memory   = 'Test the memory with Windows Memory Diagnostic (mdsched.exe), then update drivers.'
    disk     = 'Back up now, in case the disk is failing, then check it with the disk maker''s tool.'
    hardware = 'Check it isn''t overheating (clean the vents, use it on a hard surface), update the BIOS, and run the PC maker''s hardware test.'
    graphics = 'Update the graphics driver from the PC maker or the graphics card maker.'
    boot     = 'Check the disk and the storage setting in the BIOS hasn''t changed. This one usually needs hands-on help.'
}
$script:Always = 'Install the latest Windows updates, and keep 10 to 15% of the disk free, as Microsoft suggests.'

# Plain names for apps people know by a different name.
$script:KnownApps = @{
    'outlook.exe' = 'Outlook'; 'winword.exe' = 'Word'; 'excel.exe' = 'Excel'; 'powerpnt.exe' = 'PowerPoint'; 'onenote.exe' = 'OneNote'
    'ms-teams.exe' = 'Teams'; 'teams.exe' = 'Teams (classic)'; 'msedge.exe' = 'Microsoft Edge'; 'chrome.exe' = 'Google Chrome'; 'firefox.exe' = 'Firefox'
    'explorer.exe' = 'File Explorer and the taskbar'; 'onedrive.exe' = 'OneDrive'; 'acrobat.exe' = 'Adobe Acrobat'; 'acrord32.exe' = 'Adobe Reader'
    'olk.exe' = 'new Outlook'; 'searchhost.exe' = 'Windows search'; 'shellexperiencehost.exe' = 'Start menu and notifications'
}

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'What''s inside the crash dump files. That needs WinDbg, Microsoft''s debugger.'
    'Which driver caused a blue screen. The stop code points at the kind of problem, the dump names the driver.'
    'Crashes older than the days it looked at, or after the logs were cleared'
    'Disk health (SMART). The PC maker''s tool or the disk maker''s tool can read it.'
    'Temperatures and fans'
    'Apps that close without Windows logging a crash'
    'Crashes inside a browser tab, which the browser handles itself'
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

function Get-LogEvent {
    # Reads one kind of event. Finding none is fine and just means an empty list.
    param([hashtable] $Filter)
    try { @(Get-WinEvent -FilterHashtable $Filter -ErrorAction Stop) }
    catch {
        if ($_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { @() } else { throw }
    }
}

function Get-EventValue {
    # One named value from an event, such as BugcheckCode.
    param($Entry, [string] $Name)
    $data = ([xml] $Entry.ToXml()).Event.EventData.Data | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if ($data) { $data.'#text' }
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    param([int] $Days)
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC that crashes. To see what it does, add -Demo.' }

    $since = (Get-Date).AddDays(-$Days)
    @{
        Windows   = Read-Part {
            $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
            [pscustomobject]@{ Caption = $os.Caption; Build = $os.BuildNumber; LastBoot = $os.LastBootUpTime }
        }
        Restarts  = Read-Part {
            @(Get-LogEvent @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since } | ForEach-Object {
                    $code = [long] (Get-EventValue $_ 'BugcheckCode')
                    [pscustomobject]@{ Date = $_.TimeCreated; Code = $(if ($code) { '0x{0:X8}' -f $code } else { '' }); Sleeping = ((Get-EventValue $_ 'SleepInProgress') -match 'true|^[1-9]') }
                })
        }
        Hardware  = Read-Part { @(Get-LogEvent @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; Level = 1, 2, 3; StartTime = $since } | ForEach-Object { [pscustomobject]@{ Date = $_.TimeCreated; Id = $_.Id } }) }
        AppCrash  = Read-Part { @(Get-LogEvent @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $since } | ForEach-Object { [pscustomobject]@{ Date = $_.TimeCreated; App = [string] $_.Properties[0].Value } }) }
        AppHang   = Read-Part { @(Get-LogEvent @{ LogName = 'Application'; ProviderName = 'Application Hang'; Id = 1002; StartTime = $since } | ForEach-Object { [pscustomobject]@{ Date = $_.TimeCreated; App = [string] $_.Properties[0].Value } }) }
        Dumps     = Read-Part { @(Get-ChildItem -LiteralPath (Join-Path $env:SystemRoot 'Minidump') -Filter '*.dmp' -File -ErrorAction SilentlyContinue | ForEach-Object { [pscustomobject]@{ Date = $_.LastWriteTime } }) }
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
    param([string] $App)
    $known = $script:KnownApps[$App.ToLowerInvariant()]
    if ($known) { "$known ($App)" } else { $App }
}

function Get-Result {
    param([hashtable] $Pc, [datetime] $Now, [int] $Days = 30)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $named = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Windows', 'Restarts', 'Hardware', 'AppCrash', 'AppHang', 'Dumps') { if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) } }

    $restarts = @($Pc.Restarts.Value | Where-Object { $null -ne $_ })
    $blue = @($restarts | Where-Object { $_.Code })
    $sudden = @($restarts | Where-Object { -not $_.Code })
    $hardware = @($Pc.Hardware.Value | Where-Object { $null -ne $_ })
    $crashes = @($Pc.AppCrash.Value | Where-Object { $_.App })
    $hangs = @($Pc.AppHang.Value | Where-Object { $_.App })
    $dumps = @($Pc.Dumps.Value | Where-Object { $null -ne $_ })

    # ---- The facts ----
    $windows = $Pc.Windows.Value
    if ($windows) {
        $facts.Add((New-Note 'Windows' "$($windows.Caption -replace '^Microsoft ', ''), build $($windows.Build)"))
        $boot = ConvertTo-Day $windows.LastBoot
        if ($boot) { $facts.Add((New-Note 'Last started' (Get-Ago $boot $Now))) }
    }
    if ($Pc.Restarts.Ok) {
        $facts.Add((New-Note 'Blue screens' "$($blue.Count) in $Days days"))
        $facts.Add((New-Note 'Sudden power-offs' "$($sudden.Count) in $Days days"))
    }
    if ($Pc.Hardware.Ok) { $facts.Add((New-Note 'Hardware errors' "$($hardware.Count) in $Days days")) }
    if ($Pc.AppCrash.Ok) { $facts.Add((New-Note 'App crashes' "$($crashes.Count) in $Days days")) }
    if ($Pc.AppHang.Ok) { $facts.Add((New-Note 'Apps not responding' "$($hangs.Count) in $Days days")) }
    if ($Pc.Dumps.Ok -and $dumps.Count) { $facts.Add((New-Note 'Crash dump files' "$($dumps.Count), newest $(Get-Ago ($dumps | Sort-Object Date -Descending | Select-Object -First 1).Date $Now)")) }

    # ---- What to fix ----
    if ($blue.Count) {
        $items = [System.Collections.Generic.List[object]]::new()
        $steps = [System.Collections.Generic.List[string]]::new()
        foreach ($group in $blue | Group-Object Code | Sort-Object Count -Descending) {
            $last = ($group.Group | Sort-Object Date -Descending | Select-Object -First 1).Date
            $known = $script:StopCodes[$group.Name]
            $label = if ($known) { "$($group.Name) $($known.Name)" } else { $group.Name }
            $says = if ($known) { $known.Says } else { 'not one of the common codes: look it up in Microsoft''s list' }
            $items.Add((New-Note $label "$(Get-Count $group.Count 'time'), last $(Get-Ago $last $Now). $says"))
            if ($known -and -not $steps.Contains($script:CrashSteps[$known.Kind])) { $steps.Add($script:CrashSteps[$known.Kind]) }
        }
        $steps.Add($script:Always)
        $findings.Add((New-Finding -Rank 10 -Text "$(Get-Count $blue.Count 'blue screen') in the last $Days days" -Why 'Each line is a stop code from the blue screen, and what usually causes it. The same code again and again points at one cause.' -Items $items -Do $steps -Link $script:BlueScreenHelp -LinkText 'Troubleshoot blue screen errors'))
    }
    elseif ($Pc.Restarts.Ok) { $fine.Add("No blue screens in the last $Days days.") }

    if ($sudden.Count) {
        $asleep = @($sudden | Where-Object { $_.Sleeping }).Count
        $findings.Add((New-Finding -Rank 15 -Text "The PC turned off or restarted without warning $(if ($sudden.Count -eq 1) { 'once' } else { "$($sudden.Count) times" })" -Why "No blue screen was recorded, so Windows didn't choose to stop. Microsoft lists the usual causes: the power button held down because it froze, a drained or removed battery, the plug pulled or a power cut, or a weak or faulty power supply.$(if ($asleep) { " $asleep happened while it was asleep." })" -Do @(
                    'Ask the person first: did they hold the power button because it froze? That counts here too.'
                    'On a laptop, check the battery and charger: pc-info in this toolkit shows battery health.'
                    'On a desktop, check the plug and the power supply. If it happens when the PC is working hard, check the vents and fans too.'
                ) -Link $script:PowerHelp -LinkText 'Event ID 41: unexpected restarts'))
    }
    elseif ($Pc.Restarts.Ok) { $fine.Add("No sudden power-offs in the last $Days days.") }

    if ($hardware.Count) {
        $findings.Add((New-Finding -Rank 20 -Text "Windows recorded $(Get-Count $hardware.Count 'hardware error') in the last $Days days" -Why 'These come from the hardware itself (WHEA): the processor, memory, or a connected card. A few corrected ones can be harmless, but repeats point at failing hardware.' -Do @($script:CrashSteps.hardware) -Link "$script:Learn/en-us/windows-hardware/drivers/whea/" -LinkText 'Windows Hardware Error Architecture'))
    }
    elseif ($Pc.Hardware.Ok) { $fine.Add('No hardware errors recorded.') }

    $often = @($crashes | Group-Object App | Where-Object { $_.Count -ge $script:AppCrashes } | Sort-Object Count -Descending)
    if ($often.Count) {
        $findings.Add((New-Finding -Rank 30 -Text "$(Get-Count $often.Count 'app') $(if ($often.Count -eq 1) { 'keeps' } else { 'keep' }) crashing" -Why "$(if ($often.Count -eq 1) { 'It' } else { 'Each' }) crashed at least $script:AppCrashes times in $Days days." -Items @($often | ForEach-Object { New-Note (Get-AppName $_.Name) "$(Get-Count $_.Count 'crash' 'crashes'), last $(Get-Ago ($_.Group | Sort-Object Date -Descending | Select-Object -First 1).Date $Now)" }) -Do @(
                    'Update the app. For Microsoft 365 apps, open Word or Outlook, File, Account, Update Options, Update Now.'
                    'Repair it: Settings, Apps, Installed apps, the app''s menu, Modify or Advanced options, Repair.'
                    'If it''s Outlook, try starting it with outlook.exe /safe to rule out add-ins.'
                )))
    }
    elseif ($Pc.AppCrash.Ok) { $fine.Add("No app crashed $script:AppCrashes or more times.") }

    $stuck = @($hangs | Group-Object App | Where-Object { $_.Count -ge $script:AppHangs } | Sort-Object Count -Descending)
    if ($stuck.Count) {
        $findings.Add((New-Finding -Rank 35 -Text "$(Get-Count $stuck.Count 'app') $(if ($stuck.Count -eq 1) { 'keeps' } else { 'keep' }) freezing (not responding)" -Why "$(if ($stuck.Count -eq 1) { 'It' } else { 'Each' }) stopped responding at least $script:AppHangs times, and was closed. That's often a slow PC, a full disk or an add-in rather than the app itself." -Items @($stuck | ForEach-Object { New-Note (Get-AppName $_.Name) "$(Get-Count $_.Count 'time'), last $(Get-Ago ($_.Group | Sort-Object Date -Descending | Select-Object -First 1).Date $Now)" }) -Do @(
                    'Run slow-pc from this toolkit while it happens, to see if memory or the disk is the real cause.'
                    'Update the app, and turn off add-ins one at a time.'
                )))
    }
    elseif ($Pc.AppHang.Ok) { $fine.Add("No app froze $script:AppHangs or more times.") }

    $looked = @(
        "The System log for the last $Days days: every unexpected restart (Kernel-Power 41), with its stop code if there was a blue screen"
        'Hardware error reports (WHEA-Logger)'
        'The Application log: app crashes (Application Error 1000) and apps that stopped responding (Application Hang 1002)'
        'How many crash dump files are in the Minidump folder, without opening them'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts; Named = $named }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'kind') of crash on this PC"
        'Most serious first. Click a line for what it usually means and what to try.'
    }
    else {
        if ($Unseen.Count -gt 0) { "No crashes found yet, but some logs couldn't be read" } else { 'No crashes recorded on this PC' }
        'Have a look at what this tool never checks, like dump files and temperatures.'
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

function Get-DemoFacts {
    # A made-up laptop with a graphics driver problem and one person who keeps holding the power button.
    param([datetime] $Now)
    @{
        Windows  = New-Part ([pscustomobject]@{ Caption = 'Microsoft Windows 11 Pro'; Build = '26100'; LastBoot = $Now.AddHours(-5) })
        Restarts = New-Part @(
            [pscustomobject]@{ Date = $Now.AddHours(-5); Code = '0x00000116'; Sleeping = $false }
            [pscustomobject]@{ Date = $Now.AddDays(-3); Code = '0x00000116'; Sleeping = $false }
            [pscustomobject]@{ Date = $Now.AddDays(-8); Code = '0x00000116'; Sleeping = $false }
            [pscustomobject]@{ Date = $Now.AddDays(-15); Code = '0x0000009F'; Sleeping = $true }
            [pscustomobject]@{ Date = $Now.AddDays(-6); Code = ''; Sleeping = $false }
        )
        Hardware = New-Part @()
        AppCrash = New-Part @(
            [pscustomobject]@{ Date = $Now.AddDays(-1); App = 'OUTLOOK.EXE' }
            [pscustomobject]@{ Date = $Now.AddDays(-2); App = 'OUTLOOK.EXE' }
            [pscustomobject]@{ Date = $Now.AddDays(-2); App = 'OUTLOOK.EXE' }
            [pscustomobject]@{ Date = $Now.AddDays(-9); App = 'OUTLOOK.EXE' }
            [pscustomobject]@{ Date = $Now.AddDays(-4); App = 'msedge.exe' }
        )
        AppHang  = New-Part @(
            [pscustomobject]@{ Date = $Now.AddDays(-1); App = 'EXCEL.EXE' }
        )
        Dumps    = New-Part @(
            [pscustomobject]@{ Date = $Now.AddHours(-5) }
            [pscustomobject]@{ Date = $Now.AddDays(-3) }
            [pscustomobject]@{ Date = $Now.AddDays(-8) }
            [pscustomobject]@{ Date = $Now.AddDays(-15) }
        )
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'crash-check-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we read anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$pc = if ($Demo) { Get-DemoFacts -Now $now } else { Get-PcFacts -Days $Days }
$result = Get-Result -Pc $pc -Now $now -Days $Days
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Named = $result.Named; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

if ($Demo) { 'Demo: this PC and everything on it are made up.' }
foreach ($fact in $result.Facts) { '{0,-22} {1}' -f $fact.Name, $fact.Note }
''
"Worth fixing, most serious first: $(@($result.Findings).Count)"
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
