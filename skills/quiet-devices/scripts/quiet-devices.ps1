#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.6.0
.GUID 35ecc9cc-c4ca-56ce-989a-39219f64459b
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Intune Entra StaleDevices BitLocker ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
Which PCs and phones have gone quiet: not checked in with Intune, or not seen by Entra, for 90 days.

.DESCRIPTION
A device that stops checking in misses every policy, app and update you send. Usually it's in a
drawer, given back or lost, and its record just sits there. This lists the devices Intune hasn't
heard from in 90 days, the ones Entra hasn't seen in 90 days that are still switched on, and old
switched-off records that may have been forgotten. It saves a one-page list on your PC, oldest first.

It only reads. It can't retire, wipe, switch off or delete a device.

On screen you get counts and what to do, with no names from your tenant. The names are in the saved page.
So if an AI helper runs this for you, it sees the counts, unless you let it open the page.

.PARAMETER Demo
Runs on a made-up company. No sign-in, and nothing is sent anywhere.

.PARAMETER TenantId
Which tenant to sign in to, if your account can reach more than one.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects, names included.

.EXAMPLE
./quiet-devices.ps1 -Demo

.EXAMPLE
./quiet-devices.ps1

.LINK
https://kumimo.dev
#>
[CmdletBinding()]
param(
    [switch] $Demo,
    [string] $TenantId,
    [string] $OutFile,
    [switch] $Force,
    [switch] $PassThru
)

# When this holds a set of made-up answers, nothing is sent to Microsoft at all.
$script:DemoAnswers = $null

$script:Learn = 'https://learn.microsoft.com'
$script:Title = 'Quiet devices'
$script:Names = 'devices and people'

# How long a device can go quiet. Entra only updates its date every couple of weeks, so keep this well over 21 days.
$script:QuietDays = 90
# A switched-off record this much older than that is probably forgotten.
$script:ForgottenDays = 180

# What this script never sees. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Whether a quiet device is in a drawer, lost or stolen. Ask the person who had it.'
    'Devices that were never in Intune or Entra'
    'The Autopilot device list, which is kept apart from Intune and Entra'
    'BitLocker recovery keys and Windows LAPS passwords kept with each device'
    'Devices managed only by Configuration Manager or another management tool'
    'Whether policies landed on the devices that do check in. The intune-fault-finder in this toolkit helps there.'
    'Devices in other companies'' tenants'
)

# ---- Reading from Microsoft ----

function Invoke-GraphRead {
    <#
    The only place in this script that talks to Microsoft Graph.
    The method is written in as GET and there is no parameter to change it,
    so nothing else in here can ask for a write by accident.
    #>
    [CmdletBinding()]
    param(
        # Path on the Graph host, starting with /v1.0/
        [Parameter(Mandatory)]
        [ValidatePattern('^/v1\.0/')]
        [string] $Path,

        # Follow the "next page" links and hand back every item in the list.
        [switch] $All
    )

    $next = $Path
    do {
        try {
            if ($null -ne $script:DemoAnswers) {
                $answer = Get-DemoAnswer -Path $next
            }
            else {
                $answer = Invoke-MgGraphRequest -Method GET -Uri $next -OutputType PSObject -ErrorAction Stop
            }
        }
        catch {
            throw (ConvertTo-GraphProblem -ErrorRecord $_ -Path $next)
        }

        if (-not $All) { return $answer }

        foreach ($item in $answer.value) { $item }

        $next = $null
        $link = $answer.'@odata.nextLink'
        if ($link) {
            # Keep only the path, so a page link can never send us to another host.
            $next = ([uri] $link).PathAndQuery
            if ($next -notmatch '^/v1\.0/') {
                throw "Graph gave a next page outside /v1.0/, so I stopped reading: $next"
            }
        }
    } while ($next)
}

function ConvertTo-GraphProblem {
    # Turns a Graph error into a plain sentence with the status code at the front.
    param($ErrorRecord, [string] $Path)

    $status = 0
    $response = $ErrorRecord.Exception.Response
    if ($response -and $response.StatusCode) { $status = [int] $response.StatusCode }

    $text = "$($ErrorRecord.Exception.Message) $($ErrorRecord.ErrorDetails.Message)"
    if (-not $status -and $text -match '\b(400|401|403|404|429|5\d\d)\b') { $status = [int] $Matches[1] }

    $reason = switch ($status) {
        401     { 'the sign-in was not accepted' }
        403     { 'the account running the check is not allowed to read this' }
        404     { 'Microsoft says it does not exist' }
        429     { 'Microsoft asked us to slow down' }
        default { 'Microsoft gave an error: ' + ($text.Trim() -split "`r?`n")[0] }
    }

    $problem = [System.Exception]::new($reason)
    $problem.Data['Status'] = $status
    $problem.Data['Path'] = $Path
    $problem
}

# Read-only. Lists the devices Intune manages, and the devices in Entra.
$script:GraphScopes = @(
    'DeviceManagementManagedDevices.Read.All'
    'Directory.Read.All'
)

function Connect-GraphReadOnly {
    # Signs in if needed. Returns $true when we opened the session, so we know to close it.
    [CmdletBinding()]
    [OutputType([bool])]
    param([string] $TenantId)

    if (-not (Get-Command -Name 'Invoke-MgGraphRequest' -ErrorAction SilentlyContinue)) {
        throw ("This needs Microsoft's sign-in module. Install it with: " +
            "Install-Module Microsoft.Graph.Authentication -Scope CurrentUser. " +
            "To see a sample report without it, run: ./quiet-devices.ps1 -Demo")
    }

    $context = Get-MgContext
    $opened = $false

    $missing = @($script:GraphScopes | Where-Object { $context.Scopes -notcontains $_ })
    $otherTenant = $TenantId -and $context.TenantId -ne $TenantId

    if (-not $context -or $missing.Count -gt 0 -or $otherTenant) {
        $signIn = @{
            Scopes       = $script:GraphScopes
            ContextScope = 'Process'
            NoWelcome    = $true
            ErrorAction  = 'Stop'
        }
        if ($TenantId) { $signIn.TenantId = $TenantId }
        Connect-MgGraph @signIn
        $context = Get-MgContext
        $opened = $true
    }

    $canWrite = @($context.Scopes | Where-Object { $_ -match 'Write|Manage\b|FullControl|AccessAsUser' })
    if ($canWrite.Count -gt 0) {
        Write-Warning ("This sign-in is also allowed to change things ({0}), from an earlier use. " -f ($canWrite -join ', ') +
            'The check only ever reads, but you may want to tidy that up.')
    }

    $opened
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

function ConvertTo-UtcDate {
    # Dates arrive as text on Windows PowerShell and as dates on PowerShell 7.
    param($Value)
    if (-not $Value) { return $null }
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    [datetime]::Parse([string] $Value, [cultureinfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal)
}

function Format-Day {
    param([datetime] $Date)
    $Date.ToString('d MMM yyyy', [cultureinfo]::InvariantCulture)
}

function Get-DaysLeft {
    param([datetime] $Ends, [datetime] $Now)
    [int] [math]::Floor(($Ends - $Now).TotalDays)
}

function Format-Left {
    # "in 12 days", "today", "3 days ago"
    param([int] $Days)
    if ($Days -gt 0) { "in $(Get-Count $Days 'day')" } elseif ($Days -eq 0) { 'today' } else { "$(Get-Count (-$Days) 'day') ago" }
}

function Get-Quiet {
    # How long ago, in days, as a positive number.
    param([datetime] $Seen, [datetime] $Now)
    -(Get-DaysLeft $Seen $Now)
}

function Format-Intune {
    param($Device, [datetime] $Seen, [datetime] $Now)
    $os = (@($Device.operatingSystem, $Device.osVersion) | Where-Object { $_ }) -join ' '
    $owner = switch ($Device.managedDeviceOwnerType) { 'company' { 'company-owned' } 'personal' { 'personal' } default { 'owner unknown' } }
    $who = if ($Device.userPrincipalName) { " Used by $($Device.userPrincipalName)." } else { ' No user.' }
    $name = if ($Device.deviceName) { $Device.deviceName } else { 'A device with no name' }
    New-Note $name "$(if ($os) { "$os, " })$owner. Last checked in $(Format-Day $Seen), $(Get-Count (Get-Quiet $Seen $Now) 'day') ago.$who"
}

function Format-Entra {
    param($Device, $Seen, [datetime] $Now, [string] $Prefix)
    $join = switch ($Device.trustType) { 'AzureAd' { 'joined to Entra' } 'ServerAd' { 'joined to on-site Active Directory and Entra' } 'Workplace' { 'registered, often a personal device' } default { 'join type unknown' } }
    $when = if ($Seen) { "Last seen $(Format-Day $Seen), $(Get-Count (Get-Quiet $Seen $Now) 'day') ago." } else { 'Never seen.' }
    $name = if ($Device.displayName) { $Device.displayName } else { 'A device with no name' }
    New-Note $name "$Prefix$(if ($Device.operatingSystem) { "$($Device.operatingSystem), " })$join. $when"
}

function Get-Result {
    param([datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $looked = [System.Collections.Generic.List[string]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()

    $line = $Now.AddDays(-$script:QuietDays)
    $oldLine = $Now.AddDays(-$script:ForgottenDays)

    $managed = $null
    try {
        $managed = @(Invoke-GraphRead -Path '/v1.0/deviceManagement/managedDevices?$select=id,deviceName,operatingSystem,osVersion,lastSyncDateTime,userPrincipalName,managedDeviceOwnerType,azureADDeviceId' -All)
        $looked.Add("$(Get-Count $managed.Count 'device') Intune manages, and when each last checked in. Anything before $(Format-Day $line) counts as quiet.")
    }
    catch {
        $unseen.Add((New-Note 'Devices in Intune' "$($_.Exception.Message). This needs an Intune licence and the DeviceManagementManagedDevices.Read.All permission. Only the Entra records were checked."))
    }

    $entra = $null
    try {
        $entra = @(Invoke-GraphRead -Path '/v1.0/devices?$select=id,deviceId,displayName,operatingSystem,accountEnabled,approximateLastSignInDateTime,trustType,registrationDateTime' -All)
        $looked.Add("$(Get-Count $entra.Count 'device record') in Entra, and roughly when each was last seen. Entra only updates that date every couple of weeks.")
    }
    catch {
        if ($null -eq $managed) { throw "Couldn't list the devices in Intune or Entra, so there's nothing to check: $($_.Exception.Message)" }
        $unseen.Add((New-Note 'Device records in Entra' $_.Exception.Message))
    }

    $quietIntune = [System.Collections.Generic.List[object]]::new()
    $handled = @{}
    $intuneOk = 0
    foreach ($device in @($managed)) {
        if (-not $device) { continue }
        $seen = ConvertTo-UtcDate $device.lastSyncDateTime
        if ($seen -and $seen -lt $line) {
            $quietIntune.Add([pscustomobject]@{ Device = $device; Seen = $seen; Company = $device.managedDeviceOwnerType -eq 'company' })
            if ($device.azureADDeviceId) { $handled[[string] $device.azureADDeviceId] = $true }
        }
        else { $intuneOk++ }
    }

    $quietEntra = [System.Collections.Generic.List[object]]::new()
    $forgotten = [System.Collections.Generic.List[object]]::new()
    $blank = 0; $entraOk = 0; $offRecent = 0
    foreach ($device in @($entra)) {
        if (-not $device) { continue }
        # Already on the Intune list. Retiring it there comes first.
        if ($device.deviceId -and $handled.ContainsKey([string] $device.deviceId)) { continue }
        $seen = ConvertTo-UtcDate $device.approximateLastSignInDateTime
        $made = ConvertTo-UtcDate $device.registrationDateTime
        if (-not $seen) {
            if (-not $made -or $made -lt $line) { $blank++ } else { $entraOk++ }
            continue
        }
        if ($device.accountEnabled -eq $false) {
            if ($seen -lt $oldLine) { $forgotten.Add([pscustomobject]@{ Device = $device; Seen = $seen }) } else { $offRecent++ }
        }
        elseif ($seen -lt $line) { $quietEntra.Add([pscustomobject]@{ Device = $device; Seen = $seen }) }
        else { $entraOk++ }
    }

    if ($blank) { $unseen.Add((New-Note 'Devices with no last-seen date' "$(Get-Count $blank 'device record') in Entra $(if ($blank -eq 1) { 'has' } else { 'have' }) no date at all, so $(if ($blank -eq 1) { 'it was' } else { 'they were' }) left out. Microsoft says some active devices do.")) }

    $bitlocker = 'Before you delete a Windows device, copy its BitLocker recovery key if anyone might need it. Deleting the device deletes the key, and there''s no way to get it back.'
    $autopilot = 'Don''t delete Autopilot devices from Entra. They can''t be set up again. Tidy those up in the Intune admin centre.'

    $findings = @(
        if ($quietIntune.Count) {
            $company = @($quietIntune | Where-Object { $_.Company }).Count
            New-Finding -Rank 10 -Text "$(Get-Count $quietIntune.Count 'device') $(if ($quietIntune.Count -eq 1) { 'hasn''t' } else { 'haven''t' }) checked in with Intune for $script:QuietDays days$(if ($company) { ", $company of them company-owned" })" -Why 'They miss every policy, app and update you send. Either they''re gone, or something broke.' -Items @(
                foreach ($entry in $quietIntune | Sort-Object @{ Expression = { $_.Company }; Descending = $true }, Seen) { Format-Intune $entry.Device $entry.Seen $Now }
            ) -Do @(
                'Ask the person who had it. If it''s still in use, turning it on and connecting it to the internet is often enough.'
                'If it''s gone, retire it in the Intune admin centre, then switch off its record in Entra. Company-owned ones may also need finding and handing back.'
                'Intune''s device clean-up rules can hide devices that haven''t checked in for 30 to 270 days. They only tidy the list. They don''t retire or wipe anything.'
            ) -Link "$script:Learn/en-us/intune/governance/configure-cleanup-rules" -LinkText 'Device clean-up rules in Intune'
        }
        if ($quietEntra.Count) {
            New-Finding -Rank 20 -Text "$(Get-Count $quietEntra.Count 'device record') in Entra $(if ($quietEntra.Count -eq 1) { 'hasn''t' } else { 'haven''t' }) been seen for $script:QuietDays days, but $(if ($quietEntra.Count -eq 1) { 'is' } else { 'are' }) still switched on" -Why 'A lost device can still sign in to Entra until its record is switched off.' -Items @(
                foreach ($entry in $quietEntra | Sort-Object Seen) { Format-Entra $entry.Device $entry.Seen $Now '' }
            ) -Do @(
                'Switch the record off first, and wait a while before you delete it. Microsoft''s own example switches off at 90 days and deletes at 120.'
                'If Intune manages it, retire it there before you switch it off.'
                $bitlocker
                $autopilot
            ) -Link "$script:Learn/en-us/entra/identity/devices/manage-stale-devices" -LinkText 'Manage stale devices in Entra'
        }
        if ($forgotten.Count) {
            New-Finding -Rank 30 -Text "$(Get-Count $forgotten.Count 'switched-off device record') $(if ($forgotten.Count -eq 1) { 'hasn''t' } else { 'haven''t' }) been seen for $script:ForgottenDays days" -Why 'Probably switched off to be deleted later, and then forgotten.' -Items @(
                foreach ($entry in $forgotten | Sort-Object Seen) { Format-Entra $entry.Device $entry.Seen $Now 'Switched off. ' }
            ) -Do @(
                $bitlocker
                $autopilot
                'Deleted devices can''t be brought back, so check the list with whoever looks after the devices first.'
            ) -Link "$script:Learn/en-us/entra/identity/devices/manage-stale-devices" -LinkText 'Manage stale devices in Entra'
        }
    )

    if ($intuneOk) { $fine.Add("$(Get-Count $intuneOk 'device') checked in with Intune in the last $script:QuietDays days.") }
    if ($entraOk) { $fine.Add("$(Get-Count $entraOk 'device record') in Entra $(if ($entraOk -eq 1) { 'was' } else { 'were' }) seen in the last $script:QuietDays days, or $(if ($entraOk -eq 1) { 'is' } else { 'are' }) new.") }
    if ($offRecent) { $fine.Add("$(Get-Count $offRecent 'device record') $(if ($offRecent -eq 1) { 'was' } else { 'were' }) switched off recently, probably on the way to being deleted.") }

    @{ Findings = $findings; Fine = $fine; Unseen = $unseen; Looked = $looked; Quiet = $quietIntune.Count + $quietEntra.Count }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Result.Quiet -gt 0) {
        "$(Get-Count $Result.Quiet 'device') $(if ($Result.Quiet -eq 1) { 'has' } else { 'have' }) gone quiet for $script:QuietDays days or more"
        'Intune first, since those miss your policies and updates. Click a line for the names and what to do.'
    }
    elseif ($Findings.Count -gt 0) {
        "No device has gone quiet for $script:QuietDays days"
        'But there are some old records to tidy up. Click a line for more.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some checks didn't work" } else { "No device has gone quiet for $script:QuietDays days" }
        "That's only what Intune and Entra know about. Have a look at what this tool never checks."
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

    if ($Demo) { & $add '<p class="demo">Demo. The company and everything here are made up.</p>' }
    & $add "<h1>$headline</h1><p class=""purpose"">$purpose</p>"
    if ($unseen.Count -gt 0) {
        & $add "<p class=""alert""><a href=""#unchecked"">$(Get-Count $unseen.Count 'thing') couldn't be checked</a>, so this list may be missing something.</p>"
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

function Import-DemoAnswer {
    # Loads the made-up answers. Dates are written as [[+12d]] so the demo never goes out of date.
    param([datetime] $Now)

    $text = $script:DemoData
    foreach ($token in [regex]::Matches($text, '\[\[([+-]\d+)d\]\]')) {
        $day = $Now.Date.AddDays([int] $token.Groups[1].Value).ToString('yyyy-MM-ddT00:00:00Z', [cultureinfo]::InvariantCulture)
        $text = $text.Replace($token.Value, $day)
    }

    $answers = @{}
    foreach ($entry in (ConvertFrom-Json $text).PSObject.Properties) { $answers[$entry.Name] = $entry.Value }
    $answers
}

function Get-DemoAnswer {
    # Stands in for Microsoft Graph. Looks the path up, leaving off the ?$select part.
    param([string] $Path)

    $key = ($Path -split '\?')[0]
    if (-not $script:DemoAnswers.ContainsKey($key)) { throw "404 The demo has no answer for $key" }
    $script:DemoAnswers[$key]
}

$script:DemoData = @'
{
"/v1.0/deviceManagement/managedDevices":{"value":[
{"id":"m-1","deviceName":"LT-0142","operatingSystem":"Windows","osVersion":"10.0.26100.2894","lastSyncDateTime":"[[-214d]]","userPrincipalName":"oskar.lind@contoso.com","managedDeviceOwnerType":"company","azureADDeviceId":"d-1"},
{"id":"m-2","deviceName":"LT-0177","operatingSystem":"Windows","osVersion":"10.0.22631.4602","lastSyncDateTime":"[[-97d]]","userPrincipalName":"chloe.dubois@contoso.com","managedDeviceOwnerType":"company","azureADDeviceId":"d-2"},
{"id":"m-3","deviceName":"Hana's iPhone","operatingSystem":"iOS","osVersion":"18.6","lastSyncDateTime":"[[-130d]]","userPrincipalName":"hana.novak@contoso.com","managedDeviceOwnerType":"personal","azureADDeviceId":"d-3"},
{"id":"m-4","deviceName":"LT-0201","operatingSystem":"Windows","osVersion":"10.0.26100.2894","lastSyncDateTime":"[[-1d]]","userPrincipalName":"pat.byrne@contoso.com","managedDeviceOwnerType":"company","azureADDeviceId":"d-4"},
{"id":"m-5","deviceName":"LT-0203","operatingSystem":"Windows","osVersion":"10.0.26100.2894","lastSyncDateTime":"[[-3d]]","userPrincipalName":"mia.koch@contoso.com","managedDeviceOwnerType":"company","azureADDeviceId":"d-5"}]},
"/v1.0/devices":{"value":[
{"id":"e-1","deviceId":"d-1","displayName":"LT-0142","operatingSystem":"Windows","accountEnabled":true,"approximateLastSignInDateTime":"[[-210d]]","trustType":"AzureAd","registrationDateTime":"[[-700d]]"},
{"id":"e-4","deviceId":"d-4","displayName":"LT-0201","operatingSystem":"Windows","accountEnabled":true,"approximateLastSignInDateTime":"[[-4d]]","trustType":"AzureAd","registrationDateTime":"[[-300d]]"},
{"id":"e-5","deviceId":"d-5","displayName":"LT-0203","operatingSystem":"Windows","accountEnabled":true,"approximateLastSignInDateTime":"[[-8d]]","trustType":"AzureAd","registrationDateTime":"[[-200d]]"},
{"id":"e-6","deviceId":"d-6","displayName":"RECEPTION-PC","operatingSystem":"Windows","accountEnabled":true,"approximateLastSignInDateTime":"[[-160d]]","trustType":"ServerAd","registrationDateTime":"[[-1200d]]"},
{"id":"e-7","deviceId":"d-7","displayName":"Old Galaxy Tab","operatingSystem":"Android","accountEnabled":true,"approximateLastSignInDateTime":"[[-400d]]","trustType":"Workplace","registrationDateTime":"[[-900d]]"},
{"id":"e-8","deviceId":"d-8","displayName":"LT-0099","operatingSystem":"Windows","accountEnabled":false,"approximateLastSignInDateTime":"[[-380d]]","trustType":"AzureAd","registrationDateTime":"[[-1500d]]"},
{"id":"e-9","deviceId":"d-9","displayName":"LT-0118","operatingSystem":"Windows","accountEnabled":false,"approximateLastSignInDateTime":"[[-120d]]","trustType":"AzureAd","registrationDateTime":"[[-1000d]]"},
{"id":"e-10","deviceId":"d-10","displayName":"MEETING-ROOM-2","operatingSystem":"Windows","accountEnabled":true,"approximateLastSignInDateTime":null,"trustType":"AzureAd","registrationDateTime":"[[-500d]]"}]}
}
'@

# ---- Run it ----

$now = (Get-Date).ToUniversalTime()
if (-not $OutFile) { $OutFile = 'quiet-devices-{0}.html' -f $now.ToLocalTime().ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before anyone has to sign in.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$opened = $false
try {
    if ($Demo) { $script:DemoAnswers = Import-DemoAnswer -Now $now }
    else { $opened = Connect-GraphReadOnly -TenantId $TenantId }
    $result = Get-Result -Now $now
}
finally {
    $script:DemoAnswers = $null
    if ($opened) { $null = Disconnect-MgGraph -ErrorAction SilentlyContinue }
}
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

# Counts and what to do, with no names. Those stay in the saved page.
if ($Demo) { 'Demo: this company and everything in it are made up.' }
"Devices quiet for $script:QuietDays days or more: $($result.Quiet)"
$number = 0
$said = @{}
foreach ($finding in $result.Findings) {
    $number++
    "  $number. $($finding.Text)"
    # The same advice can fit two findings. Once is enough on screen, and the page has it under each.
    foreach ($line in $finding.Do) { if (-not $said[$line]) { $said[$line] = $true; "       - $line" } }
}
"Looks fine: $($result.Fine.Count)"
"Couldn't be checked: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
