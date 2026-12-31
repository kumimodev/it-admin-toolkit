#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.1
.GUID 6848831a-a886-555a-9038-c211a9f168c4
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows Printer Printing Spooler Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"It won't print." This checks the print spooler, every printer, stuck jobs and whether network printers answer, and says what's wrong.

.DESCRIPTION
Run it on the PC that won't print. It checks the print spooler, which every print job goes
through. Then for each printer it reads what Windows knows: whether it's the default, offline,
paused or set to "use printer offline", what the printer itself reports, like a jam or no
paper, and which jobs are stuck in its queue. For network printers it checks the printer
answers at its address. It also counts print errors in the last week.

It changes nothing. It doesn't cancel jobs, restart the spooler or touch any printer. To check
network printers it opens a connection to each one and closes it straight away, sending no data.

It never reads document names or who sent a job.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects.

.EXAMPLE
./printer-check.ps1 -Demo

.EXAMPLE
./printer-check.ps1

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
$script:Help = 'https://support.microsoft.com/en-us/windows/fix-printer-connection-and-printing-problems-in-windows-fb830bff-7702-6349-33cd-9443fe987f73'
$script:Title = 'Printer check'
$script:Names = 'this PC''s printers'

# When to speak up. Change them to suit your company.
$script:StuckMinutes = 10
$script:EventDays = 7
$script:WaitMs = 2000

# Printers that only save a file. They don't count as real printers.
$script:FilePrinters = 'Microsoft Print to PDF|Microsoft XPS Document Writer|OneNote|^Fax$|Adobe PDF|PDF24|CutePDF|Snagit'

# What Windows says a printer is doing, and what the printer itself reports. From Microsoft's Win32_Printer page.
$script:PrinterStates = @{ 3 = 'Ready'; 4 = 'Printing'; 5 = 'Warming up'; 6 = 'Stopped printing'; 7 = 'Offline'; 8 = 'Paused'; 9 = 'Error'; 10 = 'Busy'; 11 = 'Not available'; 12 = 'Waiting'; 13 = 'Processing'; 14 = 'Starting up'; 15 = 'Power save'; 16 = 'Being removed'; 18 = 'Waiting for manual feed' }
$script:PrinterErrors = @{ 3 = 'is low on paper'; 4 = 'is out of paper'; 5 = 'is low on toner'; 6 = 'is out of toner'; 7 = 'has a door open'; 8 = 'is jammed'; 9 = 'needs a service'; 10 = 'has a full output tray'; 11 = 'has a paper problem'; 12 = 'can''t print a page'; 13 = 'needs someone to look at it'; 14 = 'is out of memory' }
$script:SoftErrors = @(3, 5)

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'The printer''s own screen and settings, beyond what it tells Windows. Many printers tell Windows very little.'
    'Print servers, and print queues managed by Universal Print or Intune'
    'Drivers: whether the right or newest one is installed'
    'Printers that aren''t installed on this PC yet'
    'Document names and who sent each job. It never reads them.'
    'Paper, toner and jams on printers that don''t report them'
    'Anything about the person who uses it'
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

function Test-Door {
    # Opens a connection to a printer or print server and closes it straight away. Sends no data.
    param([string] $HostName, [int] $Port, [int] $Wait)

    $client = [System.Net.Sockets.TcpClient]::new()
    try { [bool] ($client.ConnectAsync($HostName, $Port).Wait($Wait) -and $client.Connected) }
    catch { $false }
    finally { $client.Dispose() }
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC that won''t print. To see what it does, add -Demo.' }

    $printers = Read-Part { @(Get-CimInstance -ClassName Win32_Printer -ErrorAction Stop | Select-Object -Property Name, Default, Network, PortName, DriverName, ServerName, ExtendedPrinterStatus, ExtendedDetectedErrorState, WorkOffline) }
    $ports = Read-Part { @(Get-CimInstance -ClassName Win32_TCPIPPrinterPort -ErrorAction Stop | Select-Object -Property Name, HostAddress, PortNumber) }

    # Which network printers answer: by their address for a direct one, by the print server for a shared one.
    $reach = @{}
    foreach ($printer in @($printers.Value)) {
        $port = @($ports.Value | Where-Object { $_.Name -eq $printer.PortName }) | Select-Object -First 1
        if ($port.HostAddress) { $reach[$printer.Name] = @{ Where = "$($port.HostAddress)"; Answers = (Test-Door -HostName $port.HostAddress -Port $(if ($port.PortNumber) { [int] $port.PortNumber } else { 9100 }) -Wait $script:WaitMs) } }
        elseif ($printer.ServerName) {
            $server = "$($printer.ServerName)".TrimStart('\')
            $reach[$printer.Name] = @{ Where = "the print server $server"; Answers = (Test-Door -HostName $server -Port 445 -Wait $script:WaitMs) }
        }
    }

    @{
        Spooler  = Read-Part { Get-Service -Name Spooler -ErrorAction Stop | Select-Object -Property Status, StartType }
        Printers = $printers
        # Never the document name or who sent it.
        Jobs     = Read-Part { @(Get-CimInstance -ClassName Win32_PrintJob -ErrorAction Stop | Select-Object -Property Name, JobStatus, TimeSubmitted, TotalPages) }
        Reach    = @{ Ok = $printers.Ok -and $ports.Ok; Value = $reach; Problem = $(if (-not $ports.Ok) { $ports.Problem }) }
        Errors   = Read-Part { @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-PrintService/Admin'; Level = 2; StartTime = (Get-Date).AddDays(-$script:EventDays) } -MaxEvents 200 -ErrorAction SilentlyContinue | Select-Object -Property Id, TimeCreated) }
        Managed  = Read-Part {
            $mode = Get-ItemProperty -LiteralPath 'Registry::HKEY_CURRENT_USER\Software\Microsoft\Windows NT\CurrentVersion\Windows' -ErrorAction SilentlyContinue
            -not ($mode -and $mode.LegacyDefaultPrinterMode -eq 1)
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


function Get-Result {
    param([hashtable] $Pc, [datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Spooler', 'Printers', 'Jobs', 'Reach', 'Errors', 'Managed') {
        if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) }
    }
    $spooler = $Pc.Spooler.Value
    $printers = @($Pc.Printers.Value | Where-Object { $null -ne $_ })
    $real = @($printers | Where-Object { $_.Name -notmatch $script:FilePrinters })
    $default = $printers | Where-Object { $_.Default } | Select-Object -First 1
    $jobs = @($Pc.Jobs.Value | Where-Object { $null -ne $_ })
    $reach = $Pc.Reach.Value
    if (-not $reach) { $reach = @{} }

    # ---- The facts ----
    if ($spooler) {
        $start = switch ("$($spooler.StartType)") { 'Automatic' { 'starts with Windows' } 'Manual' { 'starts when needed' } 'Disabled' { 'switched off' } default { "starts $_" } }
        $facts.Add((New-Note 'Print spooler' "$("$($spooler.Status)".ToLowerInvariant()), $start"))
    }
    if ($Pc.Printers.Ok) {
        $facts.Add((New-Note 'Default printer' $(if ($default) { "$($default.Name)$(if ($Pc.Managed.Value -eq $true) { '. Windows changes it to the last one used.' })" } else { 'none' })))
    }
    foreach ($printer in $printers | Sort-Object { -not $_.Default }, Name) {
        $bits = @()
        $bits += if ($printer.Name -match $script:FilePrinters) { 'saves a file' } elseif ($printer.Network -or $reach.ContainsKey($printer.Name)) { 'network' } else { 'on this PC' }
        $state = $script:PrinterStates[[int] $printer.ExtendedPrinterStatus]
        if ($state) { $bits += $state }
        if ($printer.WorkOffline) { $bits += 'set to use offline' }
        if ($script:PrinterErrors.ContainsKey([int] $printer.ExtendedDetectedErrorState)) { $bits += "says it $($script:PrinterErrors[[int] $printer.ExtendedDetectedErrorState])" }
        $waiting = @($jobs | Where-Object { "$($_.Name)" -like "$($printer.Name),*" }).Count
        if ($waiting) { $bits += "$(Get-Count $waiting 'job') waiting" }
        if ($reach.ContainsKey($printer.Name)) { $bits += $(if ($reach[$printer.Name].Answers) { "answers at $($reach[$printer.Name].Where)" } else { "no answer at $($reach[$printer.Name].Where)" }) }
        $facts.Add((New-Note $printer.Name ($bits -join ', ')))
    }

    # ---- What's wrong, most basic first ----
    if ($spooler -and "$($spooler.Status)" -ne 'Running') {
        $findings.Add((New-Finding -Rank 10 -Text 'The print spooler isn''t running, so nothing can print' -Why 'Every print job goes through this Windows service.' -Do @(
                    $(if ("$($spooler.StartType)" -eq 'Disabled') { 'It''s switched off on purpose (Disabled). Ask your IT team before turning it on. Some companies disable it for security.' } else { 'Open Services, find Print Spooler, and click Start. That needs an administrator.' })
                    'If it stops again by itself, a printer driver is usually to blame. The print errors below may say which.'
                ) -Link $script:Help -LinkText 'Fix printer problems in Windows'))
    }
    elseif ($spooler) { $fine.Add('The print spooler is running.') }

    # With the spooler stopped, Windows can't list its printers, so an empty list proves nothing.
    $spoolerDown = $spooler -and "$($spooler.Status)" -ne 'Running'
    if ($Pc.Printers.Ok -and -not $real.Count -and $spoolerDown) {
        $unseen.Add((New-Note 'Printers' 'Windows can''t list its printers while the print spooler is stopped. Start it, then run this again.'))
    }
    elseif ($Pc.Printers.Ok -and -not $real.Count) {
        $findings.Add((New-Finding -Rank 15 -Text 'No real printer is installed, only ones that save a file' -Why 'There''s nothing to print to.' -Do @('Open Settings, Bluetooth and devices, Printers and scanners, and add the printer. In an office, ask which one to add.')))
    }
    elseif ($default -and $default.Name -match $script:FilePrinters -and $real.Count) {
        $findings.Add((New-Finding -Rank 20 -Text "The default printer is $($default.Name), which only saves a file" -Why 'Anything printed without picking a printer ends up as a file, not on paper.' -Do @(
                    'Open Settings, Bluetooth and devices, Printers and scanners, pick the real printer and choose Set as default.'
                    'If Windows keeps changing it, turn off "Let Windows manage my default printer" on that page first.'
                )))
    }

    $stuck = @($jobs | Where-Object { "$($_.JobStatus)" -match 'Error|Offline|Paused|Blocked|Deleting|Paper' -or ($_.TimeSubmitted -and ($Now - [datetime] $_.TimeSubmitted).TotalMinutes -ge $script:StuckMinutes) })
    # One stuck job blocks the whole queue, so count every job on a printer that has one.
    foreach ($queue in @($stuck | ForEach-Object { ("$($_.Name)" -split ',')[0] } | Sort-Object -Unique)) {
        $queued = @($jobs | Where-Object { ("$($_.Name)" -split ',')[0] -eq $queue })
        $oldest = @($queued | Where-Object { $_.TimeSubmitted } | Sort-Object TimeSubmitted) | Select-Object -First 1
        $findings.Add((New-Finding -Rank 25 -Text "$(Get-Count $queued.Count 'print job') stuck on $queue$(if ($oldest) { ", the oldest from $([int] [math]::Floor(($Now - [datetime] $oldest.TimeSubmitted).TotalMinutes)) minutes ago" })" -Why 'One stuck job blocks every job behind it.' -Items @($queued | ForEach-Object { New-Note "Job $(("$($_.Name)" -split ',\s*')[-1])" "$(if ($_.JobStatus) { $_.JobStatus } else { 'waiting' })$(if ($_.TotalPages) { ", $($_.TotalPages) pages" })" }) -Do @(
                    'Open the printer''s queue (Printers and scanners, the printer, Open print queue) and cancel the top job.'
                    'If it won''t go away, an administrator can stop the Print Spooler service, empty C:\Windows\System32\spool\PRINTERS, and start it again.'
                    'Fix whatever else this page finds for that printer first, or the jobs will just get stuck again.'
                )))
    }
    if ($Pc.Jobs.Ok -and -not $stuck.Count) { $fine.Add($(if ($jobs.Count) { "$(Get-Count $jobs.Count 'job') waiting, none stuck." } else { 'No print jobs are waiting.' })) }

    foreach ($printer in $real) {
        if ($reach.ContainsKey($printer.Name) -and -not $reach[$printer.Name].Answers) {
            $findings.Add((New-Finding -Rank 22 -Text "$($printer.Name) doesn't answer at $($reach[$printer.Name].Where)" -Why 'Windows sends jobs there, and nobody picks them up.' -Do @(
                        'Check the printer is on and not asleep, and its network cable or Wi-Fi is connected.'
                        'Print a settings page from the printer''s own menu and check its address is still the same. Printers often get a new address after a restart.'
                        'If the address changed, ask your IT team to give the printer a fixed one, then update the port on this PC.'
                    )))
        }
        $fault = [int] $printer.ExtendedDetectedErrorState
        if ($script:PrinterErrors.ContainsKey($fault)) {
            $soft = $script:SoftErrors -contains $fault
            $findings.Add((New-Finding -Rank $(if ($soft) { 50 } else { 35 }) -Text "$($printer.Name) $($script:PrinterErrors[$fault])" -Why $(if ($soft) { 'It still prints for now.' } else { 'It won''t print until someone sorts it out at the printer.' }) -Do @('Go to the printer and look at its screen. It usually says what to do.')))
        }
        if ($printer.WorkOffline) {
            $findings.Add((New-Finding -Rank 40 -Text "$($printer.Name) is set to Use printer offline" -Why 'Jobs wait on this PC and never go to the printer.' -Do @('Open the printer''s queue, click Printer in the menu, and untick Use printer offline.')))
        }
        elseif ([int] $printer.ExtendedPrinterStatus -eq 8) {
            $findings.Add((New-Finding -Rank 40 -Text "$($printer.Name) is paused" -Why 'Jobs wait on this PC and never go to the printer.' -Do @('Open the printer''s queue, click Printer in the menu, and untick Pause printing.')))
        }
        elseif ([int] $printer.ExtendedPrinterStatus -in 7, 9 -and -not ($reach.ContainsKey($printer.Name) -and -not $reach[$printer.Name].Answers)) {
            $findings.Add((New-Finding -Rank 45 -Text "Windows says $($printer.Name) is $("$($script:PrinterStates[[int] $printer.ExtendedPrinterStatus])".ToLowerInvariant())" -Why 'It won''t take jobs until it''s back.' -Do @('Turn the printer off and on, and check its cable or Wi-Fi. Then open its queue and see if the status changes.')))
        }
    }

    $faults = @($Pc.Errors.Value | Where-Object { $null -ne $_ })
    if ($faults.Count) {
        $findings.Add((New-Finding -Rank 55 -Text "$(Get-Count $faults.Count 'print error') in the last $script:EventDays days" -Why 'These come from Windows'' own print log. Repeated ones often point to a bad driver.' -Items @($faults | Group-Object Id | Sort-Object Count -Descending | ForEach-Object { New-Note "Event $($_.Name)" (Get-Count $_.Count 'time') }) -Do @(
                    'Open Event Viewer, Applications and Services Logs, Microsoft, Windows, PrintService, Admin, to read them.'
                    'Search for the event number with the printer''s make. A driver update from the maker often fixes repeated ones.'
                )))
    }
    elseif ($Pc.Errors.Ok) { $fine.Add("No print errors in the last $script:EventDays days.") }

    $looked = @(
        'The Print Spooler service'
        'Every printer Windows knows, whether it''s the default, and what it and the printer report'
        'The jobs in each queue: their number, status, age and page count. Never the document name or who sent it.'
        'Whether each network printer answers at its address, or its print server answers, by opening a connection and closing it straight away'
        "Errors in Windows' print log in the last $script:EventDays days, by event number"
        'Whether Windows changes the default printer by itself'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'reason') this PC may not print"
        'Most basic first. Click a line for what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing wrong found yet, but some checks didn't work" } else { 'Nothing wrong found with printing on this PC' }
        'Have a look at what this tool never checks, like the printer''s own screen.'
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

    if ($Result.Facts.Count) {
        & $add '<table class="facts"><tbody>'
        foreach ($fact in $Result.Facts) { & $add "<tr><th>$(Protect $fact.Name)</th><td>$(Protect $fact.Note)</td></tr>" }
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

    & $add "<footer>Nothing was changed. It only read, and knocked on network printers without sending anything. It names $script:Names, so keep it private. Free tool from <a href=""https://kumimo.dev"" rel=""noreferrer"">kumimo.dev</a>.</footer>"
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

function New-Printer {
    param($Name, [bool] $Default, [bool] $Network, $State = 3, $Fault = 2, [bool] $Offline)
    [pscustomobject]@{ Name = $Name; Default = $Default; Network = $Network; PortName = $Name; DriverName = 'Made-up driver'; ServerName = $null; ExtendedPrinterStatus = $State; ExtendedDetectedErrorState = $Fault; WorkOffline = $Offline }
}

function Get-DemoFacts {
    # A made-up office PC: the big printer moved to a new address, so jobs pile up.
    param([datetime] $Now)
    @{
        Spooler  = New-Part ([pscustomobject]@{ Status = 'Running'; StartType = 'Automatic' })
        Printers = New-Part @(
            New-Printer 'Office MFP 2F' -Default $true -Network $true
            New-Printer 'Reception label printer' -Fault 4
            New-Printer 'Microsoft Print to PDF'
        )
        Jobs     = New-Part @(
            [pscustomobject]@{ Name = 'Office MFP 2F, 14'; JobStatus = 'Error'; TimeSubmitted = $Now.AddMinutes(-47); TotalPages = 3 }
            [pscustomobject]@{ Name = 'Office MFP 2F, 15'; JobStatus = ''; TimeSubmitted = $Now.AddMinutes(-31); TotalPages = 1 }
            [pscustomobject]@{ Name = 'Office MFP 2F, 16'; JobStatus = ''; TimeSubmitted = $Now.AddMinutes(-4); TotalPages = 12 }
        )
        Reach    = New-Part @{ 'Office MFP 2F' = @{ Where = '192.168.1.50'; Answers = $false } }
        Errors   = New-Part @(1..4 | ForEach-Object { [pscustomobject]@{ Id = 372; TimeCreated = $Now.AddMinutes(-10 * $_) } })
        Managed  = New-Part $true
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'printer-check-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we read anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$pc = if ($Demo) { Get-DemoFacts -Now $now } else { Get-PcFacts }
$result = Get-Result -Pc $pc -Now $now
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

# What it found, then what's wrong. Never document names or who sent them.
if ($Demo) { 'Demo: this PC and everything on it are made up.' }
foreach ($fact in $result.Facts) { '{0,-26} {1}' -f $fact.Name, $fact.Note }
''
"Problems, most basic first: $(@($result.Findings).Count)"
$number = 0
foreach ($finding in $result.Findings) { $number++; "  $number. $($finding.Text)"; foreach ($line in $finding.Do) { "       - $line" } }
"Looks fine: $($result.Fine.Count)"
"Couldn't be checked: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name): $($item.Note)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
