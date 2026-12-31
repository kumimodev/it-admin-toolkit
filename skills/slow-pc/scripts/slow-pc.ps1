#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.0
.GUID 5ab7a81c-1a48-53c8-9a7e-54d4661b2011
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows Performance SlowPC Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
Someone says their PC is slow. This watches it for a few seconds and lists the likely reasons, biggest first.

.DESCRIPTION
Run it on the slow PC, while it's slow. It looks at every running program twice, a few seconds
apart, to see which ones use the most processor and memory. It also looks at how full the memory
and the Windows drive are, whether the disk is an SSD or an old hard disk, when the PC last
restarted, and how many apps start with Windows. Then it saves a one-page list of likely reasons.

It only reads. It doesn't end any program, clean anything, or change any setting.

The screen shows program names, like msedge or ms-teams, because those are what you need. It
doesn't read window titles, files or who is signed in.

.PARAMETER Seconds
How long to watch the programs for. Three seconds by default.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects.

.EXAMPLE
./slow-pc.ps1 -Demo

.EXAMPLE
./slow-pc.ps1

.EXAMPLE
./slow-pc.ps1 -Seconds 10

.LINK
https://kumimo.dev
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 30)] [int] $Seconds = 3,
    [switch] $Demo,
    [string] $OutFile,
    [switch] $Force,
    [switch] $PassThru
)

$script:Learn = 'https://learn.microsoft.com'
$script:Title = 'Why this PC is slow'
$script:Names = 'this PC and the programs on it'

# When to speak up. Change them to suit your company.
$script:MemoryUsedPercent = 90
$script:CpuBusyPercent = 80
$script:OneProgramPercent = 40
$script:DiskFreePercent = 10
$script:DiskFreeGb = 15
$script:RestartDays = 14
$script:StartupApps = 10
$script:MemoryGb = 8
$script:TopCount = 5

# Plain names for programs people ask about. Add your own, one per line.
$script:KnownPrograms = @{
    'msedge' = 'Microsoft Edge'; 'chrome' = 'Google Chrome'; 'firefox' = 'Firefox'
    'ms-teams' = 'Microsoft Teams'; 'Teams' = 'Microsoft Teams (classic)'; 'OUTLOOK' = 'Outlook'; 'olk' = 'new Outlook'
    'WINWORD' = 'Word'; 'EXCEL' = 'Excel'; 'POWERPNT' = 'PowerPoint'; 'OneDrive' = 'OneDrive'
    'MsMpEng' = 'Microsoft Defender Antivirus'; 'MsSense' = 'Microsoft Defender for Endpoint'
    'TiWorker' = 'Windows Update, installing'; 'TrustedInstaller' = 'Windows Update, installing'
    'SearchIndexer' = 'Windows Search'; 'explorer' = 'File Explorer and the desktop'; 'svchost' = 'Windows services'
    'dwm' = 'Windows drawing the screen'; 'Microsoft.Management.Services.IntuneWindowsAgent' = 'Intune Management Extension'
    'Zoom' = 'Zoom'; 'Memory Compression' = 'Windows squeezing memory, a sign it is running out'
}

# What this script can't see from the PC. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Slowness that comes and goes. This is one snapshot, so run it while the PC is slow.'
    'The network, Wi-Fi and websites. Slow Teams calls or slow web pages are often those.'
    'Overheating, a failing disk or other hardware faults'
    'Malware. Run a full scan with your antivirus if nothing here explains it.'
    'Browser tabs and add-ons one by one. The browser''s own task manager (Shift+Esc in Edge and Chrome) shows those.'
    'Drivers and BIOS. pc-info in this toolkit shows the BIOS date.'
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

function Get-ProgramSample {
    # Looks at every program twice, a few seconds apart, to see how much processor each used in between.
    param([int] $Seconds)

    $before = @{}
    foreach ($process in Get-Process) { if ($process.TotalProcessorTime) { $before[$process.Id] = $process.TotalProcessorTime.TotalSeconds } }
    Start-Sleep -Seconds $Seconds
    $cores = [Environment]::ProcessorCount
    $rows = foreach ($process in Get-Process) {
        if ($process.ProcessName -eq 'Idle') { continue }
        $cpu = 0
        if ($before.ContainsKey($process.Id) -and $process.TotalProcessorTime) { $cpu = 100 * ($process.TotalProcessorTime.TotalSeconds - $before[$process.Id]) / ($Seconds * $cores) }
        [pscustomobject]@{ Name = $process.ProcessName; Cpu = $cpu; Memory = $process.WorkingSet64 }
    }
    # Browsers and Teams run as many copies, so add them up under one name.
    @($rows | Group-Object -Property Name | ForEach-Object {
            [pscustomobject]@{
                Name   = $_.Name
                Copies = $_.Count
                Cpu    = ($_.Group | Measure-Object -Property Cpu -Sum).Sum
                Memory = ($_.Group | Measure-Object -Property Memory -Sum).Sum
            }
        })
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    param([int] $Seconds)
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the slow Windows PC. To see what it does, add -Demo.' }

    @{
        Programs = Read-Part { Get-ProgramSample -Seconds $Seconds }
        Cpu      = Read-Part {
            $chips = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop)
            @{ Load = ($chips | Measure-Object -Property LoadPercentage -Average).Average; Name = "$($chips[0].Name)".Trim() }
        }
        Memory   = Read-Part {
            $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
            @{ TotalKb = $os.TotalVisibleMemorySize; FreeKb = $os.FreePhysicalMemory; LastBoot = $os.LastBootUpTime }
        }
        Disk     = Read-Part { Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'" -ErrorAction Stop | Select-Object -First 1 -Property DeviceID, Size, FreeSpace }
        DiskType = Read-Part { @(Get-CimInstance -Namespace 'root/Microsoft/Windows/Storage' -ClassName MSFT_PhysicalDisk -ErrorAction Stop | ForEach-Object { [int] $_.MediaType }) }
        Startup  = Read-Part { @(Get-CimInstance -ClassName Win32_StartupCommand -ErrorAction Stop | Select-Object -Property Name, Location) }
        Restart  = Read-Part {
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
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


function Get-ProgramLabel {
    # "MsMpEng (Microsoft Defender Antivirus)", or just the name if we don't know it.
    param([string] $Name)
    if ($script:KnownPrograms.ContainsKey($Name)) { "$Name ($($script:KnownPrograms[$Name]))" } else { $Name }
}

function Format-Program {
    # "msedge (14 copies): 1.9 GB, 12% of the processor"
    param($Program)
    $copies = if ($Program.Copies -gt 1) { " ($($Program.Copies) copies)" } else { '' }
    New-Note "$(Get-ProgramLabel $Program.Name)$copies" "$(Format-Gb $Program.Memory) of memory, $([int] [math]::Floor($Program.Cpu))% of the processor"
}

function Get-Result {
    param([hashtable] $Pc, [datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Programs', 'Cpu', 'Memory', 'Disk', 'DiskType', 'Startup', 'Restart') {
        if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) }
    }
    $programs = @($Pc.Programs.Value | Where-Object { $null -ne $_ })
    $byMemory = @($programs | Sort-Object -Property Memory -Descending | Select-Object -First $script:TopCount)
    $byCpu = @($programs | Where-Object { $_.Cpu -ge 1 } | Sort-Object -Property Cpu -Descending | Select-Object -First $script:TopCount)

    # ---- The facts ----
    $load = $Pc.Cpu.Value.Load
    if ($null -ne $load) { $facts.Add((New-Note 'Processor now' "$([int] $load)% busy$(if ($Pc.Cpu.Value.Name) { ", $($Pc.Cpu.Value.Name)" })")) }
    $memory = $Pc.Memory.Value
    $usedPercent = $null
    if ($memory.TotalKb) {
        $usedPercent = [int] [math]::Floor(100 * (1 - [double] $memory.FreeKb / [double] $memory.TotalKb))
        $facts.Add((New-Note 'Memory now' "$usedPercent% used, $(Format-Gb ([double] $memory.FreeKb * 1KB)) free of $(Format-Gb ([double] $memory.TotalKb * 1KB))"))
    }
    $disk = $Pc.Disk.Value
    if ($disk.Size) { $facts.Add((New-Note "Drive $($disk.DeviceID)" "$(Format-Gb $disk.FreeSpace) free of $(Format-Gb $disk.Size)")) }
    $types = @($Pc.DiskType.Value | Where-Object { $null -ne $_ })
    if ($types.Count) {
        $named = @($types | ForEach-Object { switch ($_) { 3 { 'hard disk (HDD)' } 4 { 'SSD' } 5 { 'SCM' } default { 'type not reported' } } })
        $facts.Add((New-Note 'Disks' ($named -join ', ')))
    }
    $boot = ConvertTo-Day $memory.LastBoot
    if ($boot) { $facts.Add((New-Note 'Last restart' "$(Format-Day $boot), $(Get-Ago $boot $Now)")) }
    if ($Pc.Startup.Ok) { $facts.Add((New-Note 'Startup apps' "$(@($Pc.Startup.Value | Where-Object { $null -ne $_ }).Count)")) }
    if ($byCpu.Count) { $facts.Add((New-Note 'Busiest now' ((@($byCpu | ForEach-Object { "$($_.Name) $([int] [math]::Floor($_.Cpu))%" })) -join ', '))) }
    if ($byMemory.Count) { $facts.Add((New-Note 'Most memory' ((@($byMemory | ForEach-Object { "$($_.Name) $(Format-Gb $_.Memory)" })) -join ', '))) }

    # ---- Likely reasons ----
    if ($null -ne $usedPercent -and $usedPercent -ge $script:MemoryUsedPercent) {
        $findings.Add((New-Finding -Rank 10 -Text "Memory is $usedPercent% used" -Why 'When memory runs out, Windows swaps to the disk, and everything crawls.' -Items @($byMemory | ForEach-Object { Format-Program $_ }) -Do @(
                    'Close what isn''t needed, starting from the top of the list below. Browser tabs add up fast.'
                    'If it''s always this full, the PC may need more memory. pc-info in this toolkit shows how much it has.'
                ) -Link 'https://support.microsoft.com/en-us/windows/tips-to-improve-pc-performance-in-windows-b3b3ef5b-5953-fb6a-2528-4bbed82fba96' -LinkText 'Tips to improve PC performance'))
    }
    elseif ($null -ne $usedPercent) { $fine.Add("Memory is $usedPercent% used.") }

    $hog = $byCpu | Where-Object { $_.Cpu -ge $script:OneProgramPercent } | Select-Object -First 1
    if (($null -ne $load -and $load -ge $script:CpuBusyPercent) -or $hog) {
        $text = if ($hog) { "$(Get-ProgramLabel $hog.Name) is using $([int] [math]::Floor($hog.Cpu))% of the processor" } else { "The processor is $([int] $load)% busy" }
        $findings.Add((New-Finding -Rank 15 -Text $text -Why 'Everything else has to wait its turn.' -Items @($byCpu | ForEach-Object { Format-Program $_ }) -Do @(
                    'If it''s something you know, like a browser or Teams, close it and open it again.'
                    'If it''s Windows Update, an antivirus scan or OneDrive syncing, it usually calms down on its own. Give it half an hour, or leave it on over lunch.'
                    'If a name means nothing to you, search for it before ending it. Some belong to Windows.'
                )))
    }
    elseif ($null -ne $load) { $fine.Add("The processor is $([int] $load)% busy.") }

    if ($disk.Size) {
        $percent = [int] [math]::Floor(100 * [double] $disk.FreeSpace / [double] $disk.Size)
        if ($percent -lt $script:DiskFreePercent -or [double] $disk.FreeSpace -lt $script:DiskFreeGb * 1GB) {
            $findings.Add((New-Finding -Rank 20 -Text "Drive $($disk.DeviceID) is nearly full: $(Format-Gb $disk.FreeSpace) free, $percent%" -Why 'Windows needs free space to work in, and updates fail without it.' -Do @(
                        'Open Settings, System, Storage, and run Cleanup recommendations. Turning on Storage Sense keeps it tidy after that.'
                    ) -Link "$script:Learn/en-us/windows/configuration/storage/storage-sense" -LinkText 'Storage Sense'))
        }
        else { $fine.Add("Drive $($disk.DeviceID) has $(Format-Gb $disk.FreeSpace) free.") }
    }

    if ($types -contains 3) {
        $findings.Add((New-Finding -Rank 25 -Text 'It has a spinning hard disk, not an SSD' -Why 'A hard disk is many times slower than an SSD. On a modern PC, this alone makes it feel slow.' -Do @(
                    'Swapping it for an SSD is often the cheapest way to make an older PC feel new. Check the model on the maker''s site.'
                    'If Windows is on an SSD and the hard disk only holds files, this matters less.'
                )))
    }
    elseif ($types.Count) { $fine.Add('The disks are SSDs.') }

    if ($Pc.Restart.Value -eq $true) {
        $findings.Add((New-Finding -Rank 30 -Text 'A restart is waiting, to finish installing updates' -Why 'Half-installed updates can keep the PC busy.' -Do @('Save your work and restart. Use Restart, not Shut down.')))
    }
    elseif ($boot -and ($Now - $boot).TotalDays -ge $script:RestartDays) {
        $findings.Add((New-Finding -Rank 35 -Text "It hasn't restarted for $([int] [math]::Floor(($Now - $boot).TotalDays)) days" -Why 'Programs leak memory over time, and a restart clears it.' -Do @('Restart it. Use Restart, not Shut down: with Fast Startup on, Shut down doesn''t fully restart Windows.')))
    }
    elseif ($boot) { $fine.Add("It restarted $(Get-Ago $boot $Now).") }

    $startup = @($Pc.Startup.Value | Where-Object { $null -ne $_ })
    if ($startup.Count -gt $script:StartupApps) {
        $findings.Add((New-Finding -Rank 40 -Text "$($startup.Count) apps start with Windows" -Why 'Each one slows the start and keeps running in the background. The line at 10 is a rule of thumb.' -Items @($startup | Sort-Object Name | ForEach-Object { New-Note $_.Name "starts from $($_.Location)" }) -Do @(
                    'Open Task Manager, Startup apps, and turn off the ones that don''t need to start straight away. Turning off doesn''t remove anything.'
                ) -Link 'https://support.microsoft.com/en-us/windows/tips-to-improve-pc-performance-in-windows-b3b3ef5b-5953-fb6a-2528-4bbed82fba96' -LinkText 'Tips to improve PC performance'))
    }
    elseif ($Pc.Startup.Ok) { $fine.Add("$(Get-Count $startup.Count 'app') $(if ($startup.Count -eq 1) { 'starts' } else { 'start' }) with Windows.") }

    if ($memory.TotalKb -and [double] $memory.TotalKb * 1KB -lt ($script:MemoryGb - 0.5) * 1GB) {
        $findings.Add((New-Finding -Rank 45 -Text "It only has $(Format-Gb ([double] $memory.TotalKb * 1KB)) of memory" -Why 'With Teams, a browser and Office open, under 8 GB makes most PCs slow.' -Do @('Check whether the model takes more memory, on the maker''s site.')))
    }

    $looked = @(
        "Every running program, twice, $(Get-Count $script:SampleSeconds 'second') apart, for how much processor and memory each used. Copies of one program are added up."
        'How busy the processor is, and how full the memory is, right now'
        'Free space on the Windows drive, and whether the disks are SSDs or hard disks'
        'When it last restarted, whether a restart is waiting, and the apps that start with Windows'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'likely reason') why this PC is slow"
        'Biggest first. Click a line for what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some checks didn't work" } else { 'Nothing here explains the slowness' }
        "This is one snapshot. Run it again while the PC is slow, and have a look at what this tool never checks."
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
    # A made-up laptop that's slow for the usual reasons.
    param([datetime] $Now)
    @{
        Programs = New-Part @(
            [pscustomobject]@{ Name = 'msedge'; Copies = 23; Cpu = 9.4; Memory = 3221225472 }
            [pscustomobject]@{ Name = 'ms-teams'; Copies = 6; Cpu = 6.1; Memory = 1610612736 }
            [pscustomobject]@{ Name = 'MsMpEng'; Copies = 1; Cpu = 46.2; Memory = 314572800 }
            [pscustomobject]@{ Name = 'OUTLOOK'; Copies = 1; Cpu = 2.3; Memory = 524288000 }
            [pscustomobject]@{ Name = 'OneDrive'; Copies = 1; Cpu = 1.2; Memory = 209715200 }
            [pscustomobject]@{ Name = 'explorer'; Copies = 1; Cpu = 0.4; Memory = 157286400 }
        )
        Cpu      = New-Part @{ Load = 71; Name = 'Contoso Core i5-8250U @ 1.60GHz' }
        Memory   = New-Part @{ TotalKb = 8270000; FreeKb = 496200; LastBoot = $Now.AddDays(-19) }
        Disk     = New-Part ([pscustomobject]@{ DeviceID = 'C:'; Size = 255466762240; FreeSpace = 61203283968 })
        DiskType = New-Part @(4)
        Startup  = New-Part @('OneDrive', 'Teams', 'Spotify', 'Zoom', 'Adobe Updater', 'Dropbox', 'Steam', 'Discord', 'Logi Options', 'Printer Helper', 'Skype', 'Grammarly' | ForEach-Object { [pscustomobject]@{ Name = $_; Location = 'HKU\...\Run' } })
        Restart  = New-Part $false
    }
}

# ---- Run it ----

$script:SampleSeconds = $Seconds
$now = Get-Date
if (-not $OutFile) { $OutFile = 'slow-pc-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we read anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

if (-not $Demo -and -not $PassThru) { "Watching the PC for $(Get-Count $Seconds 'second')..." }
$pc = if ($Demo) { Get-DemoFacts -Now $now } else { Get-PcFacts -Seconds $Seconds }
$result = Get-Result -Pc $pc -Now $now
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

# What it saw, then the likely reasons. Nothing about the person who uses it.
if ($Demo) { 'Demo: this PC and everything on it are made up.' }
foreach ($fact in $result.Facts) { '{0,-15} {1}' -f $fact.Name, $fact.Note }
''
"Likely reasons, biggest first: $(@($result.Findings).Count)"
$number = 0
foreach ($finding in $result.Findings) { $number++; "  $number. $($finding.Text)"; foreach ($line in $finding.Do) { "       - $line" } }
"Looks fine: $($result.Fine.Count)"
"Couldn't be checked: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name): $($item.Note)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
