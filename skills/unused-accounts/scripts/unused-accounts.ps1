#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.7.0
.GUID be381563-2455-5dc7-9a7c-be02dd708ef9
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Microsoft365 Entra Licences InactiveUsers ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
Which Microsoft 365 accounts nobody has signed in to for 90 days, and the licences they still hold.

.DESCRIPTION
Accounts that nobody uses are a way in for attackers, and the ones with licences cost money every month.
This lists the switched-on accounts with no successful sign-in for 90 days, guests nobody has used,
and switched-off accounts that still hold licences. It saves a one-page list on your PC.

It only reads. It can't block an account or take a licence off.

Sign-in dates need Microsoft Entra ID P1 or P2. Without them it still finds the switched-off accounts
that hold licences, and says what it couldn't check.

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
./unused-accounts.ps1 -Demo

.EXAMPLE
./unused-accounts.ps1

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
$script:Title = 'Unused accounts'
$script:Names = 'people'

# Microsoft says 90 to 180 days is a reasonable window in many companies. This uses the short end.
$script:QuietDays = 90

# What this script never sees. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Accounts in your on-site Active Directory that never sync to Entra'
    'Sign-ins to apps and systems that don''t use Entra, like an old server or a VPN with its own accounts'
    'What each licence costs you. Prices depend on your contract.'
    'Mailboxes and OneDrive files that other people still open, even though the owner never signs in'
    'Devices, apps and groups the account owns. The leaver check looks at those.'
    'Guests'' access to Teams and SharePoint sites shared with them by link'
    'Sign-ins before December 2023, when Microsoft started keeping the last successful one'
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

# Both are read-only. The first lists accounts and licences. The second reads the last sign-in dates.
$script:GraphScopes = @(
    'Directory.Read.All'
    'AuditLog.Read.All'
)

function Connect-GraphReadOnly {
    # Signs in if needed. Returns $true when we opened the session, so we know to close it.
    [CmdletBinding()]
    [OutputType([bool])]
    param([string] $TenantId)

    if (-not (Get-Command -Name 'Invoke-MgGraphRequest' -ErrorAction SilentlyContinue)) {
        throw ("This needs Microsoft's sign-in module. Install it with: " +
            "Install-Module Microsoft.Graph.Authentication -Scope CurrentUser. " +
            "To see a sample report without it, run: ./unused-accounts.ps1 -Demo")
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

function Get-LicenceName {
    # Turns licence IDs into the names Microsoft uses, like SPE_E3. Falls back to "a licence".
    param([object[]] $Licences, [hashtable] $Skus)
    @(foreach ($licence in $Licences) {
            $id = [string] $licence.skuId
            if ($Skus.ContainsKey($id)) { $Skus[$id] } else { 'a licence' }
        })
}

function Get-Result {
    param([datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $looked = [System.Collections.Generic.List[string]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()

    $line = $Now.AddDays(-$script:QuietDays)
    $dates = $true

    try {
        $people = @(Invoke-GraphRead -Path '/v1.0/users?$select=id,displayName,userPrincipalName,accountEnabled,userType,createdDateTime,assignedLicenses,signInActivity&$top=500' -All)
    }
    catch {
        $dates = $false
        $unseen.Add((New-Note 'Last sign-in dates' "$($_.Exception.Message). They need Microsoft Entra ID P1 or P2, the AuditLog.Read.All permission and a role such as Reports Reader or Global Reader. Without them, only the switched-off accounts were checked."))
        try {
            $people = @(Invoke-GraphRead -Path '/v1.0/users?$select=id,displayName,userPrincipalName,accountEnabled,userType,createdDateTime,assignedLicenses&$top=999' -All)
        }
        catch {
            throw "Couldn't list the accounts, so there's nothing to check: $($_.Exception.Message)"
        }
    }
    $looked.Add("$(Get-Count $people.Count 'account') in your tenant, people and guests.")
    if ($dates) { $looked.Add("The last successful sign-in of each, interactive or not. Anything before $(Format-Day $line) counts as unused.") }

    $skus = @{}
    try {
        foreach ($sku in @(Invoke-GraphRead -Path '/v1.0/subscribedSkus?$select=skuId,skuPartNumber' -All)) { $skus[[string] $sku.skuId] = [string] $sku.skuPartNumber }
    }
    catch {
        $unseen.Add((New-Note 'Licence names' "$($_.Exception.Message). The licences are still counted, just not named."))
    }

    $quietPaid = [System.Collections.Generic.List[object]]::new()
    $quietFree = [System.Collections.Generic.List[object]]::new()
    $quietGuests = [System.Collections.Generic.List[object]]::new()
    $offPaid = [System.Collections.Generic.List[object]]::new()
    $active = 0; $new = 0; $offFree = 0

    foreach ($person in $people | Sort-Object displayName, id) {
        $licences = @($person.assignedLicenses | Where-Object { $_ })
        $label = if ($person.userPrincipalName) { "$($person.displayName) ($($person.userPrincipalName))" } else { [string] $person.displayName }

        if ($person.accountEnabled -eq $false) {
            if ($licences.Count) { $offPaid.Add(((New-Note $label "Switched off, but holds $(Join-Name (Get-LicenceName $licences $skus) 5).") | Add-Member -NotePropertyName Licences -NotePropertyValue $licences.Count -PassThru)) }
            else { $offFree++ }
            continue
        }
        if (-not $dates) { continue }

        $made = ConvertTo-UtcDate $person.createdDateTime
        if ($made -and $made -gt $line) { $new++; continue }

        $seen = ConvertTo-UtcDate $person.signInActivity.lastSuccessfulSignInDateTime
        if ($seen -and $seen -ge $line) { $active++; continue }

        $when = if ($seen) { "Last signed in $(Format-Day $seen)." } else { 'No successful sign-in recorded.' }
        $madeText = if ($made) { " Made $(Format-Day $made)." } else { '' }
        if ($person.userType -eq 'Guest') {
            $quietGuests.Add((New-Note $label "$when$madeText"))
        }
        elseif ($licences.Count) {
            $quietPaid.Add(((New-Note $label "$when$madeText Holds $(Join-Name (Get-LicenceName $licences $skus) 5).") | Add-Member -NotePropertyName Licences -NotePropertyValue $licences.Count -PassThru))
        }
        else {
            $quietFree.Add((New-Note $label "$when$madeText"))
        }
    }

    $paidCount = 0
    foreach ($item in $quietPaid) { $paidCount += $item.Licences }
    $offCount = 0
    foreach ($item in $offPaid) { $offCount += $item.Licences }

    $ask = 'Ask the person''s manager if the account is still needed. If not, block sign-in first, and take the licences off a few weeks later, once nobody misses it.'
    $glass = 'Leave your emergency access accounts alone. They''re meant to sit unused, though somebody should sign in to them now and then to check they work.'
    $mailboxes = 'Shared mailboxes and room accounts never sign in, so one may show up here. Those are fine to leave.'

    $findings = @(
        if ($quietPaid.Count) {
            New-Finding -Rank 10 -Text "$(Get-Count $quietPaid.Count 'account') nobody has used in $script:QuietDays days still $(if ($quietPaid.Count -eq 1) { 'holds' } else { 'hold' }) $(Get-Count $paidCount 'licence')" -Why 'You pay for these every month.' -Items @($quietPaid) -Do @($ask, $glass) -Link "$script:Learn/en-us/entra/identity/monitoring-health/howto-manage-inactive-user-accounts" -LinkText 'Manage inactive accounts'
        }
        if ($offPaid.Count) {
            New-Finding -Rank 20 -Text "$(Get-Count $offPaid.Count 'switched-off account') still $(if ($offPaid.Count -eq 1) { 'holds' } else { 'hold' }) licences" -Why 'Nobody can sign in to them, but you still pay.' -Items @($offPaid) -Do @(
                'Take the licences off in the Microsoft 365 admin centre, under Users, Active users, Licences and apps.'
                'Some keep one on purpose, like a mailbox on hold for legal reasons, or a big shared mailbox. Check before you take it off.'
                $mailboxes
            ) -Link "$script:Learn/en-us/microsoft-365/admin/manage/remove-licenses-from-users" -LinkText 'Take licences off'
        }
        if ($quietFree.Count) {
            New-Finding -Rank 30 -Text "$(Get-Count $quietFree.Count 'account') nobody has used in $script:QuietDays days $(if ($quietFree.Count -eq 1) { 'is' } else { 'are' }) still switched on" -Why 'No licence, but still a way in if the password leaks.' -Items @($quietFree) -Do @($ask, $glass, $mailboxes) -Link "$script:Learn/en-us/entra/identity/monitoring-health/howto-manage-inactive-user-accounts" -LinkText 'Manage inactive accounts'
        }
        if ($quietGuests.Count) {
            New-Finding -Rank 40 -Text "$(Get-Count $quietGuests.Count 'guest') $(if ($quietGuests.Count -eq 1) { 'hasn''t' } else { 'haven''t' }) signed in for $script:QuietDays days" -Why 'Guests from other companies keep their access until somebody takes it away.' -Items @($quietGuests) -Do @(
                'Ask whoever invited them if they still need access. If not, delete the guest. Deleted accounts can be brought back for 30 days.'
                'An access review in Entra can ask the owners for you, every few months. That needs an extra licence, Microsoft Entra ID Governance.'
            ) -Link "$script:Learn/en-us/entra/identity/users/clean-up-stale-guest-accounts" -LinkText 'Clean up unused guests'
        }
    )

    if ($dates) {
        $fine.Add("$(Get-Count $active 'account') signed in during the last $script:QuietDays days.")
        if ($new) { $fine.Add("$(Get-Count $new 'account') made in the last $script:QuietDays days $(if ($new -eq 1) { 'was' } else { 'were' }) left out, since they may be new starters.") }
    }
    if ($offFree) { $fine.Add("$(Get-Count $offFree 'switched-off account') $(if ($offFree -eq 1) { 'holds' } else { 'hold' }) no licence.") }

    @{ Findings = $findings; Fine = $fine; Unseen = $unseen; Looked = $looked; Dates = $dates; Quiet = $quietPaid.Count + $quietFree.Count + $quietGuests.Count; Licences = $paidCount + $offCount }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Result.Quiet -gt 0) {
        "$(Get-Count $Result.Quiet 'account') nobody has used in $script:QuietDays days"
        'Licences first, since those cost money. Click a line for the names and what to do.'
    }
    elseif ($Findings.Count -gt 0) {
        'Switched-off accounts still hold licences'
        'Click a line for the names and what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some checks didn't work" } else { "Every switched-on account was used in the last $script:QuietDays days" }
        "That's only what Entra knows about. Have a look at what this tool never checks."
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
"/v1.0/users":{"value":[
{"id":"u-1","displayName":"Anna Kowalski","userPrincipalName":"anna.kowalski@contoso.com","accountEnabled":true,"userType":"Member","createdDateTime":"[[-900d]]","assignedLicenses":[{"skuId":"sku-e3"}],"signInActivity":{"lastSuccessfulSignInDateTime":"[[-1d]]"}},
{"id":"u-2","displayName":"Ben Okoro","userPrincipalName":"ben.okoro@contoso.com","accountEnabled":true,"userType":"Member","createdDateTime":"[[-700d]]","assignedLicenses":[{"skuId":"sku-e3"},{"skuId":"sku-visio"}],"signInActivity":{"lastSuccessfulSignInDateTime":"[[-210d]]"}},
{"id":"u-3","displayName":"Training Laptop","userPrincipalName":"training@contoso.com","accountEnabled":true,"userType":"Member","createdDateTime":"[[-400d]]","assignedLicenses":[{"skuId":"sku-e3"}],"signInActivity":{"lastSuccessfulSignInDateTime":null}},
{"id":"u-4","displayName":"Clara Jensen","userPrincipalName":"clara.jensen@contoso.com","accountEnabled":false,"userType":"Member","createdDateTime":"[[-1200d]]","assignedLicenses":[{"skuId":"sku-e5"}],"signInActivity":{"lastSuccessfulSignInDateTime":"[[-95d]]"}},
{"id":"u-5","displayName":"Old Scanner","userPrincipalName":"scanner@contoso.com","accountEnabled":true,"userType":"Member","createdDateTime":"[[-1500d]]","assignedLicenses":[],"signInActivity":{"lastSuccessfulSignInDateTime":"[[-400d]]"}},
{"id":"u-6","displayName":"Mo Haddad","userPrincipalName":"mo_partner.example#EXT#@contoso.onmicrosoft.com","accountEnabled":true,"userType":"Guest","createdDateTime":"[[-300d]]","assignedLicenses":[],"signInActivity":{"lastSuccessfulSignInDateTime":"[[-180d]]"}},
{"id":"u-7","displayName":"Dev Patel","userPrincipalName":"dev.patel@contoso.com","accountEnabled":true,"userType":"Member","createdDateTime":"[[-10d]]","assignedLicenses":[{"skuId":"sku-e3"}],"signInActivity":{"lastSuccessfulSignInDateTime":null}},
{"id":"u-8","displayName":"Eva Lindqvist","userPrincipalName":"eva.lindqvist@contoso.com","accountEnabled":true,"userType":"Member","createdDateTime":"[[-600d]]","assignedLicenses":[{"skuId":"sku-e3"}],"signInActivity":{"lastSuccessfulSignInDateTime":"[[-3d]]"}},
{"id":"u-9","displayName":"Reception Shared","userPrincipalName":"reception@contoso.com","accountEnabled":false,"userType":"Member","createdDateTime":"[[-800d]]","assignedLicenses":[],"signInActivity":{"lastSuccessfulSignInDateTime":null}}]},
"/v1.0/subscribedSkus":{"value":[
{"skuId":"sku-e3","skuPartNumber":"SPE_E3"},{"skuId":"sku-e5","skuPartNumber":"SPE_E5"},{"skuId":"sku-visio","skuPartNumber":"VISIOCLIENT"}]}
}
'@

# ---- Run it ----

$now = (Get-Date).ToUniversalTime()
if (-not $OutFile) { $OutFile = 'unused-accounts-{0}.html' -f $now.ToLocalTime().ToString('yyyy-MM-dd-HHmmss') }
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
if ($result.Dates) { "Accounts nobody has used in $script:QuietDays days: $($result.Quiet)" } else { "Accounts nobody has used in $script:QuietDays days: couldn't be checked" }
"Licences on unused or switched-off accounts: $($result.Licences)"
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
