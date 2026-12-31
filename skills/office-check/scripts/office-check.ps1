#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.1
.GUID 0428533f-b767-570c-80fb-fb8bbf297a5a
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows Office Microsoft365 Outlook AddIns OST Helpdesk Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"Outlook is playing up." This reads how Office is set up on a PC: which version and update channel, Outlook's add-ins and data files, and the accounts Office is signed in with.

.DESCRIPTION
Run it on the PC, as the person who has the problem, since Outlook's settings are per person.
It reads which Office is installed and whether Microsoft still supports it, the update channel
and whether updates are on, every Outlook add-in and whether Outlook turned it off after an
error, how full each Outlook data file (.ost and .pst) is against its limit, and how many
accounts Office is signed in with.

It only reads. It doesn't start Outlook, change an add-in or touch a data file.

On screen you get sizes and counts. Email addresses and data file names go in the saved page.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects, names included.

.EXAMPLE
./office-check.ps1 -Demo

.EXAMPLE
./office-check.ps1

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
$script:Title = 'Office and Outlook'
$script:Names = 'the email addresses Office is signed in with and the names of Outlook''s data files'

# When to speak up. Change them to suit your company.
$script:FullPercent = 90
$script:ManyAddIns = 6
$script:DefaultLimitMb = 51200

# Update channels by the ID in their address, from Microsoft's own post on managing channels.
$script:Channels = @{
    '492350f6-3a01-4f97-b9c0-c7c6ddf67d60' = 'Current Channel'
    '64256afe-f5d9-4f86-8936-8840a6a4f5be' = 'Current Channel (Preview)'
    '55336b82-a18d-4dd6-b5f6-9e5095c314a6' = 'Monthly Enterprise Channel'
    '7ffbc6bf-bc32-4f92-8982-f9dd17fd3114' = 'Semi-Annual Enterprise Channel'
    'b8f9b850-328d-4355-9145-c59439a0c4cf' = 'Semi-Annual Enterprise Channel (Preview)'
}
# Plain names for the product IDs Office keeps in ProductReleaseIds.
$script:Products = @{
    'O365ProPlusRetail' = 'Microsoft 365 Apps for enterprise'; 'O365BusinessRetail' = 'Microsoft 365 Apps for business'
    'O365HomePremRetail' = 'Microsoft 365 Family or Personal'; 'VisioProRetail' = 'Visio'; 'ProjectProRetail' = 'Project'
}
# Office versions Microsoft no longer supports, with the date support ended.
$script:Ended = [ordered]@{
    '2013' = '11 April 2023'
    '2016' = '14 October 2025'
    '2019' = '14 October 2025'
    '2021' = '13 October 2026'
}

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Whether Office is activated and the licence is right. Word, File, Account shows that.'
    'The new Outlook (olk.exe) and Outlook on the web, which don''t use these add-ins or data files'
    'Whether the mailbox itself is full in Exchange Online. That limit is separate from the data file on the PC.'
    'Web add-ins installed from the Office store, which live in the mailbox, not on the PC'
    'Mail rules, shared mailboxes and calendar permissions'
    'Whether this Office version is the latest one. Microsoft lists the latest builds online.'
    'Other people who use this PC. It reads the settings of whoever runs it.'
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

function Get-OutlookAddIn {
    # Outlook's COM add-ins, from the machine and from the person. The person's LoadBehavior wins.
    $found = @{}
    foreach ($root in 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Office\Outlook\Addins', 'HKLM:\SOFTWARE\Microsoft\Office\Outlook\Addins', 'HKCU:\SOFTWARE\Microsoft\Office\Outlook\Addins') {
        foreach ($key in Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue) {
            $value = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
            $id = $key.PSChildName
            $name = if ($value.FriendlyName) { [string] $value.FriendlyName } elseif ($found.ContainsKey($id)) { $found[$id].Name } else { $id }
            $found[$id] = [pscustomobject]@{ Id = $id; Name = $name; LoadBehavior = [int] $value.LoadBehavior; Mine = $root.StartsWith('HKCU') }
        }
    }
    @($found.Values)
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC with the Office problem. To see what it does, add -Demo.' }

    @{
        Office   = Read-Part {
            $c2r = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue
            if ($c2r) {
                [pscustomobject]@{ Version = [string] $c2r.VersionToReport; Platform = [string] $c2r.Platform; Products = [string] $c2r.ProductReleaseIds; Channel = $(if ($c2r.UpdateChannel) { [string] $c2r.UpdateChannel } else { [string] $c2r.CDNBaseUrl }); UpdatesOn = ([string] $c2r.UpdatesEnabled -ne 'False'); Msi = '' }
            }
            else {
                # Older Office installed the classic way shows up only in the list of programs.
                $msi = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
                    Where-Object { $_.DisplayName -match '^Microsoft Office (Professional|Standard|Home|Small Business).*20\d\d' } | Select-Object -First 1
                if ($msi) { [pscustomobject]@{ Version = [string] $msi.DisplayVersion; Platform = ''; Products = ''; Channel = ''; UpdatesOn = $true; Msi = [string] $msi.DisplayName } }
            }
        }
        Policy   = Read-Part { [string] (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Policies\Microsoft\office\16.0\common\officeupdate' -ErrorAction SilentlyContinue).updatebranch }
        AddIns   = Read-Part { Get-OutlookAddIn }
        Files    = Read-Part {
            # Documents may live in OneDrive or on a server, so ask Windows where it is.
            $documents = [Environment]::GetFolderPath('MyDocuments')
            if (-not $documents) { $documents = Join-Path $env:USERPROFILE 'Documents' }
            @(foreach ($folder in (Join-Path $env:LOCALAPPDATA 'Microsoft\Outlook'), (Join-Path $documents 'Outlook Files')) {
                    Get-ChildItem -LiteralPath $folder -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.ost', '.pst' } |
                        ForEach-Object { [pscustomobject]@{ Name = $_.Name; Kind = $_.Extension.Trim('.').ToUpperInvariant(); Bytes = $_.Length; Changed = $_.LastWriteTime } }
                })
        }
        LimitMb  = Read-Part {
            $limit = $null
            foreach ($key in 'HKCU:\SOFTWARE\Policies\Microsoft\Office\16.0\Outlook\PST', 'HKCU:\SOFTWARE\Microsoft\Office\16.0\Outlook\PST') {
                $value = (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).MaxLargeFileSize
                if ($value -and -not $limit) { $limit = [int] $value }
            }
            if ($limit) { $limit } else { $script:DefaultLimitMb }
        }
        Accounts = Read-Part { @(Get-ChildItem -LiteralPath 'HKCU:\SOFTWARE\Microsoft\Office\16.0\Common\Identity\Identities' -ErrorAction SilentlyContinue | Get-ItemProperty | Where-Object { $_.EmailAddress } | ForEach-Object { [string] $_.EmailAddress } | Sort-Object -Unique) }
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


function Get-ProductName {
    param([string] $Products)
    $names = foreach ($id in $Products -split ',' | Where-Object { $_ } | ForEach-Object { $_.Trim() }) {
        if ($script:Products.ContainsKey($id)) { $script:Products[$id] } else { $id }
    }
    ($names | Select-Object -Unique) -join ', '
}

function Get-ChannelName {
    param([string] $Channel, [string] $Policy)
    $text = "$Policy $Channel"
    foreach ($id in $script:Channels.Keys) { if ($text -match $id) { return $script:Channels[$id] } }
    if ($Policy) { return $Policy }
    ''
}

function Get-Result {
    param([hashtable] $Pc, [datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $named = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Office', 'Policy', 'AddIns', 'Files', 'LimitMb', 'Accounts') { if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) } }

    $office = $Pc.Office.Value
    $addIns = @($Pc.AddIns.Value | Where-Object { $null -ne $_ })
    $files = @($Pc.Files.Value | Where-Object { $null -ne $_ })
    $limitMb = if ($Pc.LimitMb.Ok -and $Pc.LimitMb.Value) { [double] $Pc.LimitMb.Value } else { [double] $script:DefaultLimitMb }
    $accounts = @($Pc.Accounts.Value | Where-Object { $null -ne $_ })

    # ---- The facts ----
    $product = ''
    if ($office) {
        $product = if ($office.Msi) { $office.Msi } else { Get-ProductName $office.Products }
        $facts.Add((New-Note 'Office' "$product$(if ($office.Platform) { ", $($office.Platform)" })"))
        if ($office.Version) { $facts.Add((New-Note 'Version' $office.Version)) }
        $channel = Get-ChannelName $office.Channel $Pc.Policy.Value
        if ($channel) { $facts.Add((New-Note 'Update channel' "$channel$(if ($Pc.Policy.Value) { ', set by your IT team' })")) }
        if (-not $office.Msi) { $facts.Add((New-Note 'Updates' $(if ($office.UpdatesOn) { 'on' } else { 'off' }))) }
    }
    elseif ($Pc.Office.Ok) { $facts.Add((New-Note 'Office' 'not found on this PC')) }
    $loading = @($addIns | Where-Object { $_.LoadBehavior -eq 3 })
    if ($Pc.AddIns.Ok) { $facts.Add((New-Note 'Outlook add-ins' "$($addIns.Count), $($loading.Count) load when Outlook starts")) }
    if ($Pc.Files.Ok) { $facts.Add((New-Note 'Outlook data files' "$(@($files | Where-Object Kind -EQ 'OST').Count) OST, $(@($files | Where-Object Kind -EQ 'PST').Count) PST, limit $(Format-Gb ($limitMb * 1MB)) each")) }
    if ($Pc.Accounts.Ok) { $facts.Add((New-Note 'Signed in to Office as' (Get-Count $accounts.Count 'account'))) }

    # ---- Names, for the page only ----
    foreach ($account in $accounts) { $named.Add((New-Note 'Office account' $account)) }
    foreach ($file in $files | Sort-Object Bytes -Descending) { $named.Add((New-Note "$($file.Kind) file" "$($file.Name), $(Format-Gb $file.Bytes)")) }
    foreach ($addIn in $addIns | Sort-Object Name) { $named.Add((New-Note 'Add-in' "$($addIn.Name), LoadBehavior $($addIn.LoadBehavior)")) }

    # ---- What to fix ----
    $year = [regex]::Match("$product $($office.Products)", '20(13|16|19|21)').Value
    if ($year -and $script:Ended.Contains($year)) {
        $findings.Add((New-Finding -Rank 10 -Text "Office $year is no longer supported: support ended on $($script:Ended[$year])" -Why 'No more security fixes, and Microsoft no longer supports it for connecting to Microsoft 365 either, though it may still work for now.' -Do @('Plan the move to Microsoft 365 Apps, or a supported Office version.') -Link "$script:Learn/en-us/deployoffice/endofsupport/microsoft-365-services-connectivity" -LinkText 'Office versions and connecting to Microsoft 365'))
    }
    elseif ($office) { $fine.Add('This Office version is still supported.') }

    $number = 0
    $full = @()
    foreach ($file in $files | Sort-Object Bytes -Descending) {
        $number++
        $percent = [int] [math]::Floor(100 * [double] $file.Bytes / ($limitMb * 1MB))
        if ($percent -ge $script:FullPercent) { $full += [pscustomobject]@{ Number = $number; Kind = $file.Kind; Bytes = $file.Bytes; Percent = $percent; Name = $file.Name } }
    }
    if ($full.Count) {
        $findings.Add((New-Finding -Rank 15 -Text "$(Get-Count $full.Count 'Outlook data file') $(if ($full.Count -eq 1) { 'is' } else { 'are' }) nearly full: $(($full | ForEach-Object { "$($_.Kind) $(Format-Gb $_.Bytes), $($_.Percent)%" }) -join '; ')" -Why "The limit is $(Format-Gb ($limitMb * 1MB)). When a file reaches it, Outlook adds no more mail to it." -Items @($full | ForEach-Object { New-Note "$($_.Kind) file" $_.Name }) -Do @(
                    'For an OST: set File, Account Settings, Account Settings, Change, "Download email for the past" to a shorter time, then let Outlook rebuild it.'
                    'For a PST: archive or delete old mail in it, then File, Account Settings, Data Files, Settings, Compact Now.'
                ) -Link "$script:Learn/en-us/microsoft-365-apps/outlook/data-files/configure-size-limit-outlook-data-files" -LinkText 'Outlook data file size limits'))
    }
    elseif ($files.Count) { $fine.Add("No Outlook data file is over $script:FullPercent% of its limit.") }

    $failed = @($addIns | Where-Object { $_.LoadBehavior -eq 2 -and $_.Mine })
    if ($failed.Count) {
        $findings.Add((New-Finding -Rank 20 -Text "Outlook stopped loading $(Get-Count $failed.Count 'add-in') after an error" -Why 'When an add-in fails at start-up, Outlook marks it to stay off (LoadBehavior 2). A button or feature from it will be missing.' -Items @($failed | ForEach-Object { New-Note $_.Name 'turned off after an error' }) -Do @(
                    'If the person needs it: Outlook, File, Options, Add-ins, Manage COM Add-ins, Go, tick it. If it fails again, update or reinstall that add-in.'
                    'If nobody needs it, leave it off.'
                ) -Link "$script:Learn/en-us/visualstudio/vsto/registry-entries-for-vsto-add-ins" -LinkText 'What LoadBehavior means'))
    }

    if ($office -and -not $office.Msi -and -not $office.UpdatesOn -and -not $Pc.Policy.Value) {
        $findings.Add((New-Finding -Rank 25 -Text 'Office updates are turned off' -Why 'No security fixes or new features arrive until they''re turned back on.' -Do @('Word, File, Account, Update Options, Enable Updates. If your IT team turned them off on purpose, leave it.') -Link "$script:Learn/en-us/microsoft-365-apps/updates/overview-update-channels" -LinkText 'Microsoft 365 Apps update channels'))
    }

    $psts = @($files | Where-Object Kind -EQ 'PST')
    if ($psts.Count) {
        $bytes = ($psts | Measure-Object -Property Bytes -Sum).Sum
        $findings.Add((New-Finding -Rank 30 -Text "$(Get-Count $psts.Count 'PST file') with $(Format-Gb $bytes) of mail, stored only on this PC" -Why 'Mail in a PST isn''t in the mailbox, so it isn''t on the person''s phone or other PCs, and is lost with the PC unless something backs it up.' -Items @($psts | ForEach-Object { New-Note 'PST file' "$($_.Name), $(Format-Gb $_.Bytes)" }) -Do @('Check the PST is backed up, or ask your IT team about moving the mail into the mailbox or its archive.')))
    }

    if ($loading.Count -ge $script:ManyAddIns) {
        $findings.Add((New-Finding -Rank 35 -Text "$($loading.Count) add-ins load every time Outlook starts" -Why 'Each one makes Outlook slower to open, and any of them can make it freeze or crash.' -Do @('If Outlook is slow or crashes, start it with outlook.exe /safe. If that''s fine, turn add-ins off one at a time to find the one to blame.')))
    }
    elseif ($Pc.AddIns.Ok) { $fine.Add("$(Get-Count $loading.Count 'add-in') load$(if ($loading.Count -eq 1) { 's' }) with Outlook, which isn't many.") }

    if ($accounts.Count -gt 1) { $fine.Add("Office is signed in with $($accounts.Count) accounts. If files or licences look wrong, check the right one is in use in Word, File, Account.") }

    $looked = @(
        'Which Office is installed, its version, update channel, and whether updates are on'
        'Whether Microsoft still supports that Office version'
        'Every Outlook COM add-in, for the machine and for you, and whether Outlook turned it off after an error'
        'Each Outlook data file (.ost and .pst) in the usual folders, against its size limit'
        'How many accounts Office is signed in with'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts; Named = $named }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'thing') worth fixing in Office on this PC"
        'Most urgent first. Click a line for why it matters and what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some parts couldn't be read" } else { 'Nothing found in how Office is set up' }
        'Have a look at what this tool never checks, like activation and the mailbox in the cloud.'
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
    # A made-up laptop where Outlook keeps stalling.
    param([datetime] $Now)
    @{
        Office   = New-Part ([pscustomobject]@{ Version = '16.0.19127.20154'; Platform = 'x64'; Products = 'O365ProPlusRetail'; Channel = 'http://officecdn.microsoft.com/pr/55336b82-a18d-4dd6-b5f6-9e5095c314a6'; UpdatesOn = $true; Msi = '' })
        Policy   = New-Part ''
        AddIns   = New-Part @(
            [pscustomobject]@{ Id = 'Contoso.CrmConnector'; Name = 'Contoso CRM Connector'; LoadBehavior = 2; Mine = $true }
            [pscustomobject]@{ Id = 'TeamsAddin.FastConnect'; Name = 'Microsoft Teams Meeting Add-in for Microsoft Office'; LoadBehavior = 3; Mine = $false }
            [pscustomobject]@{ Id = 'PDFMOutlook.PDFMOutlook'; Name = 'PDF Tools for Outlook'; LoadBehavior = 3; Mine = $false }
            [pscustomobject]@{ Id = 'OneNote.OutlookAddin'; Name = 'OneNote Notes about Outlook Items'; LoadBehavior = 3; Mine = $false }
            [pscustomobject]@{ Id = 'Contoso.Signatures'; Name = 'Contoso Email Signatures'; LoadBehavior = 3; Mine = $false }
        )
        Files    = New-Part @(
            [pscustomobject]@{ Name = 'mia.weber@contoso.com.ost'; Kind = 'OST'; Bytes = 49392123904; Changed = $Now }
            [pscustomobject]@{ Name = 'Archive 2019-2022.pst'; Kind = 'PST'; Bytes = 9126805504; Changed = $Now.AddDays(-400) }
        )
        LimitMb  = New-Part 51200
        Accounts = New-Part @('mia.weber@contoso.com', 'mia.weber@example.com')
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'office-check-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we read anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$pc = if ($Demo) { Get-DemoFacts -Now $now } else { Get-PcFacts }
$result = Get-Result -Pc $pc -Now $now
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Named = $result.Named; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

# Counts and what to do. Email addresses and file names stay in the saved page.
if ($Demo) { 'Demo: this PC and everything on it are made up.' }
foreach ($fact in $result.Facts) { '{0,-24} {1}' -f $fact.Name, $fact.Note }
''
"Worth fixing, most urgent first: $(@($result.Findings).Count)"
$number = 0
foreach ($finding in $result.Findings) { $number++; "  $number. $($finding.Text)"; foreach ($line in $finding.Do) { "       - $line" } }
"Looks fine: $($result.Fine.Count)"
"Couldn't be read: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name): $($item.Note)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
