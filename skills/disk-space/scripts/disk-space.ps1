#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.0
.GUID b6af16de-1d5f-5b98-b5d5-f89af9cc8eeb
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows DiskSpace Storage Cleanup Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"My C: drive is full." This measures the usual space eaters on a Windows PC and says what's safe to clean, biggest first.

.DESCRIPTION
Run it on the PC that's running out of space. It measures the places that usually fill a disk:
old Windows after an upgrade, the Windows Update cache, temp folders, the recycle bin, crash
dumps, the hibernation file, the Downloads folder, and every user profile on the PC, including
ones nobody has used for months. Then it saves a one-page list with the safe way to free each one.

It only reads. It deletes nothing. Measuring folders can take a minute or two on a big disk.

OneDrive files that are only in the cloud take no space, so it leaves them out of the sums.

On screen you get sizes, with no names. The names of profiles and big files are in the saved page.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects, names included.

.EXAMPLE
./disk-space.ps1 -Demo

.EXAMPLE
./disk-space.ps1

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
$script:Help = 'https://support.microsoft.com/en-us/windows/free-up-drive-space-in-windows-85529ccb-c365-490d-b548-831022bc9b32'
$script:Title = 'Disk space'
$script:Names = 'the people with a profile on this PC and their biggest files'

# When to speak up. Change them to suit your company.
$script:DiskFreePercent = 10
$script:DiskFreeGb = 15
$script:WorthGb = 1
$script:DownloadsGb = 5
$script:OldProfileDays = 90
$script:BigFiles = 10

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Folders inside other people''s profiles, beyond their total, unless you run it as administrator'
    'Programs and games, and whether they''re still needed. Settings, Apps shows their sizes.'
    'System restore points and shadow copies'
    'Other drives, beyond how full they are'
    'Files that are only in OneDrive and not on the PC. They take no space, so they''re left out.'
    'Whether a big file is still needed. Only the person who owns it knows.'
    'Anything that changed while it was measuring'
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

function Measure-Folder {
    # Adds up a folder. Files only in OneDrive are skipped, since they take no space here.
    param([string] $Path, [int] $Keep = 0)

    $total = [long] 0
    $big = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-Path -LiteralPath $Path)) { return @{ Bytes = $total; Big = @(); There = $false } }
    foreach ($file in Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue) {
        # 0x400000 is "recall on data access", 0x1000 is "offline": both mean the file lives in the cloud.
        if (([long] $file.Attributes -band 0x401000) -ne 0) { continue }
        $total += $file.Length
        if ($Keep) { $big.Add([pscustomobject]@{ Path = $file.FullName; Bytes = $file.Length }) }
    }
    @{ Bytes = $total; Big = @($big | Sort-Object Bytes -Descending | Select-Object -First $Keep); There = $true }
}

function Get-FileSize {
    param([string] $Path)
    $file = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($file) { [long] $file.Length } else { [long] 0 }
}

function Get-PcFacts {
    # Everything we measure, in one go, before anyone starts drawing conclusions.
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC that''s running out of space. To see what it does, add -Demo.' }

    $system = $env:SystemDrive
    $windows = $env:SystemRoot
    $me = $env:USERPROFILE
    @{
        Disks    = Read-Part { @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop | Select-Object -Property DeviceID, Size, FreeSpace) }
        System   = $system
        # The places that usually fill a disk. Each one gets measured on its own.
        Places   = @{
            OldWindows  = Read-Part { (Measure-Folder (Join-Path $system 'Windows.old')).Bytes }
            UpdateCache = Read-Part { (Measure-Folder (Join-Path $windows 'SoftwareDistribution\Download')).Bytes }
            WindowsTemp = Read-Part { (Measure-Folder (Join-Path $windows 'Temp')).Bytes }
            MyTemp      = Read-Part { (Measure-Folder $env:TEMP).Bytes }
            RecycleBin  = Read-Part { (Measure-Folder (Join-Path $system '$Recycle.Bin')).Bytes }
            CrashDumps  = Read-Part { (Get-FileSize (Join-Path $windows 'MEMORY.DMP')) + (Measure-Folder (Join-Path $windows 'Minidump')).Bytes + (Measure-Folder (Join-Path $env:ProgramData 'Microsoft\Windows\WER')).Bytes }
            Hibernation = Read-Part { Get-FileSize (Join-Path $system 'hiberfil.sys') }
            PageFile    = Read-Part { Get-FileSize (Join-Path $system 'pagefile.sys') }
            Downloads   = Read-Part { (Measure-Folder (Join-Path $me 'Downloads')).Bytes }
        }
        Mine     = Read-Part {
            # Big files are shown from inside the profile, like Videos\offsite.mp4, so the sign-in name isn't repeated on every line.
            $mine = Measure-Folder $me -Keep $script:BigFiles
            $mine['Big'] = @($mine.Big | ForEach-Object { [pscustomobject]@{ Path = $_.Path -replace ('^' + [regex]::Escape($me) + '\\?'), ''; Bytes = $_.Bytes } })
            $mine
        }
        Profiles = Read-Part {
            @(Get-CimInstance -ClassName Win32_UserProfile -ErrorAction Stop | Where-Object { -not $_.Special -and $_.LocalPath } | ForEach-Object {
                    $size = Measure-Folder $_.LocalPath
                    [pscustomobject]@{ Name = Split-Path -Path $_.LocalPath -Leaf; Bytes = $size.Bytes; LastUse = $_.LastUseTime; Loaded = [bool] $_.Loaded; Mine = ($_.LocalPath -eq $me) }
                })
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


function Get-Result {
    param([hashtable] $Pc, [datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $named = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Disks', 'Mine', 'Profiles') { if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) } }
    foreach ($place in $Pc.Places.Keys) { if (-not $Pc.Places[$place].Ok) { $unseen.Add((New-Note $place $Pc.Places[$place].Problem)) } }
    $size = @{}
    foreach ($place in $Pc.Places.Keys) { $size[$place] = if ($Pc.Places[$place].Ok) { [double] $Pc.Places[$place].Value } else { 0 } }
    $worth = $script:WorthGb * 1GB

    # ---- The facts ----
    foreach ($disk in @($Pc.Disks.Value | Where-Object { $_.Size })) {
        $facts.Add((New-Note "Drive $($disk.DeviceID)" "$(Format-Gb $disk.FreeSpace) free of $(Format-Gb $disk.Size), $([int] [math]::Floor(100 * [double] $disk.FreeSpace / [double] $disk.Size))% free"))
    }
    $labels = [ordered]@{
        OldWindows = 'Old Windows (Windows.old)'; UpdateCache = 'Windows Update downloads'; WindowsTemp = 'Windows temp folder'; MyTemp = 'Your temp folder'
        RecycleBin = 'Recycle bin'; CrashDumps = 'Crash dumps and reports'; Hibernation = 'Hibernation file'; PageFile = 'Page file'; Downloads = 'Your Downloads folder'
    }
    $eaters = [double] 0
    foreach ($place in $labels.Keys) { $eaters += $size[$place] }
    $facts.Add((New-Note 'Usual space eaters' "$(Format-Gb $eaters) in all, measured one by one below"))
    # Small ones go under "looks fine", so the list up top stays short.
    foreach ($place in $labels.Keys) { if ($Pc.Places[$place].Ok -and $size[$place] -lt $worth -and $place -notin 'Hibernation', 'PageFile') { $fine.Add("$($labels[$place]): $(Format-Gb $size[$place]), too little to bother with.") } }
    if ($size.PageFile -gt 0) { $fine.Add("$($labels.PageFile): $(Format-Gb $size.PageFile). Windows needs it, so leave it alone.") }
    $profiles = @($Pc.Profiles.Value | Where-Object { $null -ne $_ })
    if ($profiles.Count) { $facts.Add((New-Note 'User profiles' "$($profiles.Count), $(Format-Gb (($profiles | Measure-Object -Property Bytes -Sum).Sum)) in all")) }

    # ---- Names, for the page only ----
    foreach ($person in $profiles | Sort-Object Bytes -Descending) {
        $used = ConvertTo-Day $person.LastUse
        $named.Add((New-Note "Profile: $($person.Name)" "$(Format-Gb $person.Bytes)$(if ($used) { ", last used $(Get-Ago $used $Now)" })$(if ($person.Mine) { ', yours' })"))
    }
    foreach ($file in @($Pc.Mine.Value.Big)) { $named.Add((New-Note 'Big file in your profile' "$(Format-Gb $file.Bytes), $($file.Path)")) }

    # ---- What to free, biggest first ----
    $system = @($Pc.Disks.Value | Where-Object { $_.DeviceID -eq $Pc.System }) | Select-Object -First 1
    foreach ($disk in @($Pc.Disks.Value | Where-Object { $_.Size })) {
        $percent = [int] [math]::Floor(100 * [double] $disk.FreeSpace / [double] $disk.Size)
        if ($percent -lt $script:DiskFreePercent -or [double] $disk.FreeSpace -lt $script:DiskFreeGb * 1GB) {
            $findings.Add((New-Finding -Rank 1 -Text "Drive $($disk.DeviceID) is nearly full: $(Format-Gb $disk.FreeSpace) free, $percent%" -Why 'Windows slows down and updates fail when the disk is full. The lines below say where the space went.' -Do @(
                        'Start with the biggest line below. Settings, System, Storage, Cleanup recommendations does most of them safely.'
                    ) -Link $script:Help -LinkText 'Free up drive space in Windows'))
        }
        else { $fine.Add("Drive $($disk.DeviceID) has $(Format-Gb $disk.FreeSpace) free.") }
    }

    # Each place that's worth cleaning becomes a finding, ranked by size so the biggest win comes first.
    $cleanable = [System.Collections.Generic.List[object]]::new()
    if ($size.OldWindows -ge $worth) { $cleanable.Add(@{ Bytes = $size.OldWindows; Text = "The old copy of Windows from the last upgrade takes $(Format-Gb $size.OldWindows)"; Why = 'It''s only there so you can go back. Once Windows works fine, it can go.'; Do = @('Settings, System, Storage, Cleanup recommendations, or Temporary files, then tick Previous Windows installation(s). After that you can''t go back to the old version.') }) }
    if ($size.UpdateCache -ge $worth) { $cleanable.Add(@{ Bytes = $size.UpdateCache; Text = "Windows Update downloads take $(Format-Gb $size.UpdateCache)"; Why = 'Updates that are already installed don''t need their downloads.'; Do = @('Settings, System, Storage, Temporary files, then tick Windows Update Cleanup. Don''t delete the folder by hand while an update is running.') }) }
    $temp = $size.WindowsTemp + $size.MyTemp
    if ($temp -ge $worth) { $cleanable.Add(@{ Bytes = $temp; Text = "Temp folders take $(Format-Gb $temp)"; Why = 'Programs leave files there and often forget them.'; Do = @('Settings, System, Storage, Temporary files, then tick Temporary files. Files still in use are left alone.') }) }
    if ($size.RecycleBin -ge $worth) { $cleanable.Add(@{ Bytes = $size.RecycleBin; Text = "The recycle bin holds $(Format-Gb $size.RecycleBin)"; Why = 'Deleted files still take space until the bin is emptied.'; Do = @('Check nothing in it is needed, then right-click the Recycle Bin and choose Empty Recycle Bin. Storage Sense can empty it by itself.') }) }
    if ($size.CrashDumps -ge $worth) { $cleanable.Add(@{ Bytes = $size.CrashDumps; Text = "Crash dumps and error reports take $(Format-Gb $size.CrashDumps)"; Why = 'Windows saves these after a blue screen or an app crash. They''re only useful for finding out why.'; Do = @('If the crashes are understood, tick System error memory dump files in Temporary files. crash-check in this toolkit reads what they were.') }) }
    if ($size.Downloads -ge $script:DownloadsGb * 1GB) { $cleanable.Add(@{ Bytes = $size.Downloads; Text = "Your Downloads folder holds $(Format-Gb $size.Downloads)"; Why = 'Installers and old downloads pile up here.'; Do = @('Sort Downloads by size and delete what isn''t needed. Installers can usually go once the program is installed.') }) }
    $old = @($profiles | Where-Object { -not $_.Loaded -and -not $_.Mine -and (ConvertTo-Day $_.LastUse) -and ($Now - (ConvertTo-Day $_.LastUse)).TotalDays -ge $script:OldProfileDays })
    if ($old.Count) {
        $bytes = [double] ($old | Measure-Object -Property Bytes -Sum).Sum
        $cleanable.Add(@{ Bytes = $bytes; Text = "$(Get-Count $old.Count 'profile') nobody has used for $script:OldProfileDays days $(if ($old.Count -eq 1) { 'takes' } else { 'take' }) $(Format-Gb $bytes)"; Why = 'Profiles stay on a PC after people move on, with all their files.'
                Items = @($old | Sort-Object Bytes -Descending | ForEach-Object { New-Note "Profile: $($_.Name)" "$(Format-Gb $_.Bytes), last used $(Get-Ago (ConvertTo-Day $_.LastUse) $Now)" })
                Do = @(
                    'Check with the people first: their files may not be anywhere else.'
                    'Remove a profile in System Properties, Advanced, User Profiles, Settings, Delete. Don''t just delete the folder, or Windows gets confused the next time they sign in.'
                ) })
    }

    $rank = 10
    foreach ($item in $cleanable | Sort-Object { $_.Bytes } -Descending) {
        $findings.Add((New-Finding -Rank $rank -Text $item.Text -Why $item.Why -Items $item.Items -Do $item.Do -Link $script:Help -LinkText 'Free up drive space in Windows'))
        $rank++
    }

    if ($size.Hibernation -ge 4GB -and $system -and [double] $system.FreeSpace -lt $script:DiskFreeGb * 1GB) {
        $findings.Add((New-Finding -Rank 50 -Text "The hibernation file takes $(Format-Gb $size.Hibernation)" -Why 'It''s as big as a good part of the memory. Turning hibernation off frees it, but also turns off Fast Startup.' -Do @('Only if space is really tight, and your IT team agrees: powercfg /hibernate off in an administrator window.') -Link "$script:Learn/en-us/troubleshoot/windows-client/setup-upgrade-and-drivers/disable-and-re-enable-hibernation" -LinkText 'Turn hibernation off and on'))
    }

    if ($Pc.Mine.Ok -and $Pc.Mine.Value.Big.Count) { $fine.Add("Your $(Get-Count @($Pc.Mine.Value.Big).Count 'biggest file') $(if (@($Pc.Mine.Value.Big).Count -eq 1) { 'is' } else { 'are' }) listed in the page, in case one can go.") }

    $looked = @(
        'How full each drive is'
        'Old Windows, the Windows Update downloads, both temp folders, the recycle bin, crash dumps and error reports, the hibernation and page files, and your Downloads folder'
        'Every user profile on the PC: its size and when it was last used'
        "The $script:BigFiles biggest files in your own profile"
        'Files only in OneDrive are left out of every sum, since they take no space on the PC'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts; Named = $named }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    $spaces = @($Findings | Where-Object { $_.Rank -ge 10 })
    if ($spaces.Count -gt 0) {
        "$(Get-Count $spaces.Count 'place') worth cleaning on this PC"
        'Biggest win first. Click a line for the safe way to free it.'
    }
    elseif ($Findings.Count -gt 0) {
        'The disk is nearly full, but none of the usual places is big'
        'Have a look at the user profiles and big files below, and at programs in Settings, Apps.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing big found yet, but some places couldn't be measured" } else { 'Nothing big to clean on this PC' }
        'Have a look at what this tool never checks, like programs and restore points.'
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
    # A made-up laptop that filled up after a Windows upgrade.
    param([datetime] $Now)
    @{
        Disks    = New-Part @([pscustomobject]@{ DeviceID = 'C:'; Size = 255466762240; FreeSpace = 6979321856 })
        System   = 'C:'
        Places   = @{
            OldWindows  = New-Part 24696061952
            UpdateCache = New-Part 6227702579
            WindowsTemp = New-Part 1288490188
            MyTemp      = New-Part 2147483648
            RecycleBin  = New-Part 3328599654
            CrashDumps  = New-Part 1073741824
            Hibernation = New-Part 6764573491
            PageFile    = New-Part 2550136832
            Downloads   = New-Part 14495514624
        }
        Mine     = New-Part @{ Bytes = 98784247808; Big = @(
                [pscustomobject]@{ Path = 'Videos\Team offsite 2025.mp4'; Bytes = 9663676416 }
                [pscustomobject]@{ Path = 'Downloads\Win11_24H2_English_x64.iso'; Bytes = 5798205849 }
                [pscustomobject]@{ Path = 'AppData\Local\Microsoft\Outlook\ana@contoso.com.ost'; Bytes = 4724464025 }
            )
        }
        Profiles = New-Part @(
            [pscustomobject]@{ Name = 'ana'; Bytes = 98784247808; LastUse = $Now; Loaded = $true; Mine = $true }
            [pscustomobject]@{ Name = 'tom.old'; Bytes = 31138512896; LastUse = $Now.AddDays(-412); Loaded = $false; Mine = $false }
            [pscustomobject]@{ Name = 'helpdesk'; Bytes = 1610612736; LastUse = $Now.AddDays(-35); Loaded = $false; Mine = $false }
        )
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'disk-space-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we measure anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

if (-not $Demo -and -not $PassThru) { 'Measuring folders. This can take a minute or two on a big disk...' }
$pc = if ($Demo) { Get-DemoFacts -Now $now } else { Get-PcFacts }
$result = Get-Result -Pc $pc -Now $now
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Named = $result.Named; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

# Sizes and what to do, with no names. Profile names and file names stay in the saved page.
if ($Demo) { 'Demo: this PC and everything on it are made up.' }
foreach ($fact in $result.Facts) { '{0,-28} {1}' -f $fact.Name, $fact.Note }
''
"Worth cleaning, biggest first: $(@($result.Findings).Count)"
$number = 0
foreach ($finding in $result.Findings) { $number++; "  $number. $($finding.Text)"; foreach ($line in $finding.Do) { "       - $line" } }
"Looks fine: $($result.Fine.Count)"
"Couldn't be measured: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name): $($item.Note)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
