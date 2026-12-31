#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.1
.GUID 6630d127-41d7-53e2-b224-7f7b1bba21cd
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows OneDrive Sync KnownFolderMove Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"OneDrive isn't syncing." This checks OneDrive on a PC: is it running and signed in, are Desktop and Documents backed up, and which files it will struggle with, like paths that are too long.

.DESCRIPTION
Run it on the PC, as the person whose OneDrive it is, in a normal window. It checks that OneDrive
is installed and running, which accounts are signed in, and whether Desktop, Documents and
Pictures are kept in OneDrive. Then it goes through the OneDrive folder and counts what's in it,
how much is only in the cloud, files whose full path is too long for Office and File Explorer,
Outlook data files, and whether there are more items than Microsoft recommends syncing.

It only reads. It doesn't start, stop or sign in to OneDrive, and it doesn't download or open
any file. Files that are only in the cloud stay in the cloud. Going through a big OneDrive can
take a minute or two.

On screen you get counts. Email addresses, folder names and file names stay in the saved page.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects, instead of the summary.

.EXAMPLE
./onedrive-check.ps1 -Demo

.EXAMPLE
./onedrive-check.ps1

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
$script:Title = 'OneDrive'
$script:Names = 'email addresses, folder names and file names'
$script:Limits = 'https://support.microsoft.com/en-us/onedrive/restrictions-and-limitations-in-onedrive-and-sharepoint'

# Office and File Explorer can't open a file whose full path is longer than this.
$script:LongPath = 260
# Microsoft recommends syncing no more than this many items.
$script:MostItems = 300000
# Going through the folder stops here, so a huge OneDrive can't keep it busy for ever.
$script:StopAt = 400000
# When to speak up about the disk. Change them to suit your company.
$script:LowGb = 5
$script:LowPercent = 10
$script:Shown = 25

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'What OneDrive itself says is wrong. Its own messages are in the OneDrive icon by the clock.'
    'Whether the OneDrive storage in the cloud is full'
    'File types your admin blocks from syncing'
    'SharePoint and Teams libraries kept on this PC, apart from where they sit under the OneDrive folder'
    'Whether the person can sign in at all. sign-in-check in this toolkit checks that.'
    'Whether the PC can reach Microsoft. network-check in this toolkit checks that.'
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

function Measure-OneDriveFolder {
    # Walks the folder without opening anything. Attributes say whether a file is only in the cloud.
    param([string] $Folder)
    $scan = @{ Folder = $Folder; Items = 0; CloudOnly = 0; LocalBytes = [long] 0; Long = [System.Collections.Generic.List[string]]::new(); Pst = [System.Collections.Generic.List[object]]::new(); Stopped = $false }
    foreach ($item in Get-ChildItem -LiteralPath $Folder -Recurse -Force -ErrorAction SilentlyContinue) {
        $scan['Items']++
        if ($scan.Items -ge $script:StopAt) { $scan['Stopped'] = $true; break }
        if ($item.FullName.Length -gt $script:LongPath) { $scan.Long.Add($item.FullName.Substring($Folder.Length).TrimStart('\', '/')) }
        if ($item.PSIsContainer) { continue }
        if ([int] $item.Attributes -band 0x401000) { $scan['CloudOnly']++ } else { $scan['LocalBytes'] += $item.Length }
        if ($item.Extension -eq '.pst') { $scan.Pst.Add([pscustomobject]@{ Path = $item.FullName.Substring($Folder.Length).TrimStart('\', '/'); Bytes = $item.Length }) }
    }
    $scan
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC where OneDrive isn''t syncing. To see what it does, add -Demo.' }

    $accounts = Read-Part {
        # Until someone signs in for the first time, the Accounts key isn't there. That means no accounts, not a failed read.
        if (-not (Test-Path -LiteralPath 'HKCU:\Software\Microsoft\OneDrive\Accounts')) { return @() }
        @(Get-ChildItem -Path 'HKCU:\Software\Microsoft\OneDrive\Accounts' -ErrorAction Stop | ForEach-Object {
                $values = Get-ItemProperty -Path $_.PSPath
                if ($values.UserFolder) {
                    [pscustomobject]@{ Kind = $(if ($_.PSChildName -like 'Business*') { 'work' } else { 'personal' }); Email = [string] $values.UserEmail; Folder = [string] $values.UserFolder }
                }
            })
    }
    $work = @($accounts.Value | Where-Object Kind -EQ 'work')

    @{
        App      = Read-Part {
            $exe = @("$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe", "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
            @{ Installed = [bool] $exe; Version = $(if ($exe) { (Get-Item -LiteralPath $exe).VersionInfo.FileVersion }); Running = [bool] @(Get-Process -Name OneDrive -ErrorAction SilentlyContinue).Count }
        }
        Accounts = $accounts
        Folders  = Read-Part {
            $shell = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction Stop
            @{ Desktop = [Environment]::ExpandEnvironmentVariables([string] $shell.Desktop); Documents = [Environment]::ExpandEnvironmentVariables([string] $shell.Personal); Pictures = [Environment]::ExpandEnvironmentVariables([string] $shell.'My Pictures') }
        }
        Scans    = Read-Part { @(foreach ($account in $accounts.Value) { if (Test-Path -LiteralPath $account.Folder) { Measure-OneDriveFolder $account.Folder } }) }
        Disk     = Read-Part {
            $folder = if ($work.Count) { $work[0].Folder } else { $env:USERPROFILE }
            $letter = (Split-Path -Path $folder -Qualifier)
            $disk = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$letter'" -ErrorAction Stop
            @{ Letter = $letter; Free = [long] $disk.FreeSpace; Size = [long] $disk.Size }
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


function Test-Inside {
    # Is this folder the OneDrive folder or inside it?
    param([string] $Path, [string[]] $Roots)
    foreach ($root in $Roots) { if ($root -and $Path -and ($Path.TrimEnd('\') -eq $root.TrimEnd('\') -or $Path.StartsWith($root.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase))) { return $true } }
    $false
}

function Get-Result {
    param([hashtable] $Pc, [datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $named = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'App', 'Accounts', 'Folders', 'Scans', 'Disk') { if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) } }
    $app = $Pc.App.Value
    $accounts = @($Pc.Accounts.Value | Where-Object { $null -ne $_ })
    $work = @($accounts | Where-Object Kind -EQ 'work')
    $scans = @($Pc.Scans.Value | Where-Object { $null -ne $_ })
    $roots = @($accounts | ForEach-Object Folder)

    # ---- The facts ----
    if ($Pc.App.Ok) { $facts.Add((New-Note 'OneDrive' $(if (-not $app.Installed) { 'not installed' } else { "version $($app.Version), $(if ($app.Running) { 'running' } else { 'not running' })" }))) }
    if ($Pc.Accounts.Ok) {
        $facts.Add((New-Note 'Signed in' $(if ($accounts.Count) { (@($(if ($work.Count) { Get-Count $work.Count 'work account' }), $(if (@($accounts | Where-Object Kind -EQ 'personal').Count) { 'a personal account' })) | Where-Object { $_ }) -join ' and ' } else { 'no accounts' })))
        foreach ($account in $accounts) { $named.Add((New-Note "OneDrive, $($account.Kind)" "$(if ($account.Email) { "$($account.Email), " })$($account.Folder)")) }
    }
    if ($Pc.Folders.Ok -and $roots.Count) {
        $inside = @('Desktop', 'Documents', 'Pictures' | Where-Object { Test-Inside $Pc.Folders.Value[$_] $roots })
        $facts.Add((New-Note 'Kept in OneDrive' $(if ($inside.Count) { $inside -join ', ' } else { 'none of Desktop, Documents and Pictures' })))
    }
    foreach ($scan in $scans) {
        $facts.Add((New-Note 'Items in OneDrive' "$('{0:N0}' -f $scan.Items)$(if ($scan.Stopped) { ' or more, it stopped counting' }), $('{0:N0}' -f $scan.CloudOnly) files only in the cloud, $(Format-Gb $scan.LocalBytes) on this PC"))
    }
    if ($Pc.Disk.Ok -and $Pc.Disk.Value.Size) { $facts.Add((New-Note "Free on $($Pc.Disk.Value.Letter)" "$(Format-Gb $Pc.Disk.Value.Free) of $(Format-Gb $Pc.Disk.Value.Size)")) }

    # ---- What to fix ----
    if ($Pc.App.Ok -and -not $app.Installed) {
        $findings.Add((New-Finding -Rank 10 -Text 'OneDrive isn''t installed for this person' -Why 'Nothing syncs without the OneDrive app.' -Do @('Install it from microsoft.com/onedrive, or ask IT if your company installs it for you.') -Link $script:Limits -LinkText 'OneDrive system requirements'))
    }
    elseif ($Pc.App.Ok -and -not $app.Running) {
        $findings.Add((New-Finding -Rank 12 -Text 'OneDrive isn''t running' -Why 'It only syncs while it runs. It may have been closed, or it didn''t start with Windows.' -Do @('Start it: type OneDrive in the Start menu and open it. It should then appear by the clock.') -Link 'https://support.microsoft.com/en-us/office/fix-onedrive-sync-problems-0899b115-05f7-45ec-95b2-e4cc8c4670b2' -LinkText 'Fix OneDrive sync problems'))
    }
    if ($Pc.Accounts.Ok -and -not $work.Count -and ($app.Installed -or -not $Pc.App.Ok)) {
        $findings.Add((New-Finding -Rank 15 -Text 'OneDrive isn''t signed in to a work account' -Why 'Work files only sync once OneDrive is signed in with the work account.' -Do @('Select the OneDrive icon by the clock, then Settings, Account, Add an account, and sign in with the work address.') -Link 'https://support.microsoft.com/en-us/office/fix-onedrive-sync-problems-0899b115-05f7-45ec-95b2-e4cc8c4670b2' -LinkText 'Fix OneDrive sync problems'))
    }

    if ($Pc.Disk.Ok -and $Pc.Disk.Value.Size -and ($Pc.Disk.Value.Free -lt $script:LowGb * 1GB -or ($Pc.Disk.Value.Free / $Pc.Disk.Value.Size) * 100 -lt $script:LowPercent)) {
        $findings.Add((New-Finding -Rank 20 -Text "The disk OneDrive uses is nearly full: $(Format-Gb $Pc.Disk.Value.Free) free" -Why 'OneDrive needs room to download files, and a full disk stops it.' -Do @('Free some space. disk-space in this toolkit shows what''s safe to clean.', 'In OneDrive, files you don''t need on the PC can be set to Free up space, so they stay only in the cloud.')))
    }

    $long = @($scans | ForEach-Object { $_.Long })
    if ($long.Count) {
        $findings.Add((New-Finding -Rank 25 -Text "$(Get-Count $long.Count 'file or folder' 'files and folders') with a path longer than $script:LongPath characters" -Why 'Office and File Explorer can''t open a file whose full path on the PC is longer than that, even when it synced. Long folder names inside long folder names add up.' -Items @($long | Select-Object -First $script:Shown | ForEach-Object { New-Note "$($_.Length + $roots[0].Length) characters" $_ }) -Do @('Shorten folder names near the top, or move deep folders up a level.') -Link 'https://support.microsoft.com/en-us/onedrive/what-are-file-path-length-limits' -LinkText 'File path length limits'))
    }

    $big = @($scans | Where-Object { $_.Items -gt $script:MostItems })
    if ($big.Count) {
        $findings.Add((New-Finding -Rank 30 -Text "More than $('{0:N0}' -f $script:MostItems) items in OneDrive" -Why 'Microsoft recommends no more. Past that, syncing can get slow, even for items not kept on this PC.' -Do @('Stop syncing libraries the person doesn''t need on this PC, in OneDrive settings, Account, Choose folders.') -Link $script:Limits -LinkText 'Number of items to sync'))
    }

    $pst = @($scans | ForEach-Object { $_.Pst })
    if ($pst.Count) {
        $findings.Add((New-Finding -Rank 35 -Text "$(Get-Count $pst.Count 'Outlook data file') (PST) inside OneDrive" -Why 'OneDrive syncs PST files less often than other files, and Outlook keeps them open, so changes upload late.' -Items @($pst | ForEach-Object { New-Note $_.Path (Format-Gb $_.Bytes) }) -Do @('Move PST files out of OneDrive, with Outlook closed, then point Outlook at the new place.') -Link 'https://support.microsoft.com/en-us/onedrive/how-to-remove-an-outlook-pst-data-file-from-onedrive' -LinkText 'Remove a PST file from OneDrive'))
    }

    if ($Pc.Folders.Ok -and $work.Count) {
        # A folder redirected to a server (\\server\share) is kept there, not only on this PC.
        $onServer = @('Desktop', 'Documents', 'Pictures' | Where-Object { "$($Pc.Folders.Value[$_])".StartsWith('\\') })
        foreach ($name in $onServer) { $fine.Add("$name is kept on a network share, $($Pc.Folders.Value[$name]), not only on this PC.") }
        $outside = @('Desktop', 'Documents', 'Pictures' | Where-Object { $onServer -notcontains $_ -and -not (Test-Inside $Pc.Folders.Value[$_] $roots) })
        if ($outside.Count) {
            $findings.Add((New-Finding -Rank 40 -Text "Not backed up by OneDrive: $($outside -join ', ')" -Why 'Files there stay only on this PC. If it breaks or is lost, they go with it.' -Do @('In OneDrive settings, open the Backup tab, select Manage backup and turn these folders on. Your company may want them on for everyone.') -Link 'https://learn.microsoft.com/en-us/sharepoint/redirect-known-folders' -LinkText 'Known Folder Move'))
        }
        elseif (-not $onServer.Count) { $fine.Add('Desktop, Documents and Pictures are backed up by OneDrive.') }
    }
    if ($Pc.App.Ok -and $app.Running) { $fine.Add('OneDrive is running.') }

    $looked = @(
        'Whether OneDrive is installed and running, and its version'
        'Which OneDrive accounts are signed in, and their folders'
        'Whether Desktop, Documents and Pictures are kept in OneDrive'
        'Every item in the OneDrive folders: how many, how many only in the cloud, paths too long to open, and Outlook data files'
        'Free space on the disk OneDrive uses'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts; Named = $named }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'thing') worth fixing in OneDrive on this PC"
        'Most urgent first. Click a line for why it matters and what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some parts couldn't be checked" } else { 'Nothing stands out in OneDrive on this PC' }
        'If it still won''t sync, open the OneDrive icon by the clock: its own messages say which file is stuck.'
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
    # A made-up laptop whose owner keeps project folders inside project folders.
    param([datetime] $Now)
    $folder = '%USERPROFILE%\OneDrive - Contoso'
    $deep = 'Projects\2026 Customer Projects\Northwind Traders Warehouse Redesign\Phase 2 Detailed Design and Planning Documents\Meeting Notes and Minutes from Weekly Client Review Meetings'
    @{
        App      = New-Part @{ Installed = $true; Version = '25.226.1116.0002'; Running = $true }
        Accounts = New-Part @([pscustomobject]@{ Kind = 'work'; Email = 'jonas.berg@contoso.com'; Folder = $folder })
        Folders  = New-Part @{ Desktop = '%USERPROFILE%\Desktop'; Documents = "$folder\Documents"; Pictures = "$folder\Pictures" }
        Scans    = New-Part @(@{
                Folder = $folder; Items = 34218; CloudOnly = 29870; LocalBytes = [long] 18.4GB; Stopped = $false
                Long = @("$deep\2026-03-12 Review with the warehouse operations team and facilities.docx", "$deep\2026-03-19 Follow-up actions agreed with the client project steering group.docx")
                Pst = @([pscustomobject]@{ Path = 'Documents\Outlook Files\archive 2024.pst'; Bytes = [long] 3.2GB })
            })
        Disk     = New-Part @{ Letter = 'C:'; Free = [long] 61.5GB; Size = [long] 237GB }
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'onedrive-check-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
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
"Worth fixing, most urgent first: $(@($result.Findings).Count)"
$number = 0
foreach ($finding in $result.Findings) { $number++; "  $number. $($finding.Text)"; foreach ($line in $finding.Do) { "       - $line" } }
"Looks fine: $($result.Fine.Count)"
"Couldn't be checked: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name): $($item.Note)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
