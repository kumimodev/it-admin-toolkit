#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.6.0
.GUID 686ca1c8-8a10-5cce-bf1e-f4610f9c9002
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Microsoft365 Teams Groups Governance ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
Which Teams and groups in your Microsoft 365 have nobody looking after them.

.DESCRIPTION
A team or group needs an owner to add and remove people and change its settings. When the last
owner leaves, it carries on, but nobody can look after it except an admin. This lists the Teams,
Microsoft 365 groups and security groups with no owner, the ones whose only owners are switched
off, and the ones hanging on a single owner. It saves a one-page list on your PC, worst first.

It only reads. It can't add an owner or change a group.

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
./ownerless-groups.ps1 -Demo

.EXAMPLE
./ownerless-groups.ps1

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
$script:Title = 'Teams and groups with no owner'
$script:Names = 'teams, groups and people'

# What this script never sees. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Groups synced from your on-site Active Directory. Their owners are set there, not in Entra.'
    'Distribution lists and mail-enabled security groups. Exchange keeps their owners, so look in the Exchange admin centre.'
    'SharePoint sites with no group behind them, and their site owners'
    'Whether the owners still work on what the group is for'
    'Who is in each group, and whether they should be'
    'Shared channels and private channels inside a team, which have owners of their own'
    'Teams and groups in other companies'' tenants that your people are guests in'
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

# Read-only. Lists groups with their owners, and which accounts are switched off.
$script:GraphScopes = @(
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
            "To see a sample report without it, run: ./ownerless-groups.ps1 -Demo")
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

function Get-GroupKind {
    # Team, Microsoft 365 group, security group, or one this script leaves alone.
    param($Group)
    if ($Group.onPremisesSyncEnabled) { return 'Synced' }
    if (@($Group.groupTypes) -contains 'Unified') {
        if (@($Group.resourceProvisioningOptions) -contains 'Team') { return 'Team' }
        return 'Group'
    }
    if ($Group.mailEnabled) { return 'Mail' }
    if ($Group.securityEnabled) { return 'Security' }
    'Mail'
}

function Get-KindName {
    param([string] $Kind, [int] $Number)
    $one = switch ($Kind) { 'Team' { 'team' } 'Group' { 'Microsoft 365 group' } default { 'security group' } }
    Get-Count $Number $one
}

function Get-MixName {
    # "2 teams", "1 Microsoft 365 group", or "3 teams and groups" when they're mixed.
    param([object[]] $Entries)
    $kinds = @($Entries | ForEach-Object { $_.Kind } | Select-Object -Unique)
    if ($kinds.Count -eq 1) { Get-KindName $kinds[0] $Entries.Count } else { Get-Count $Entries.Count 'team or group' 'teams and groups' }
}

function Format-Group {
    # One line on the page: the group, what it is, and who owns it.
    param($Entry, [string] $Extra)
    $what = switch ($Entry.Kind) { 'Team' { 'Team' } 'Group' { 'Microsoft 365 group' } default { 'Security group' } }
    $name = if ($Entry.Group.displayName) { $Entry.Group.displayName } else { 'A group with no name' }
    New-Note $name "$what. $Extra"
}

function Get-Result {
    param([datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $looked = [System.Collections.Generic.List[string]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()

    try {
        $groups = @(Invoke-GraphRead -Path '/v1.0/groups?$select=id,displayName,groupTypes,resourceProvisioningOptions,mailEnabled,securityEnabled,onPremisesSyncEnabled&$expand=owners($select=id,displayName)' -All | Sort-Object displayName, id)
    }
    catch {
        throw "Couldn't list the groups, so there's nothing to check: $($_.Exception.Message)"
    }

    # Owners who are switched off can't look after anything. One list of them is cheaper than asking about each owner.
    $off = @{}
    try {
        foreach ($user in @(Invoke-GraphRead -Path '/v1.0/users?$filter=accountEnabled eq false&$select=id' -All)) { $off[[string] $user.id] = $true }
        $looked.Add("$(Get-Count $off.Count 'switched-off account'), to spot owners who can't sign in any more.")
    }
    catch {
        $unseen.Add((New-Note 'Owners who are switched off' "So a group whose only owner is switched off counts as owned here. $($_.Exception.Message)"))
    }

    $none = [System.Collections.Generic.List[object]]::new()
    $gone = [System.Collections.Generic.List[object]]::new()
    $single = [System.Collections.Generic.List[object]]::new()
    $skipped = 0; $ok = 0

    foreach ($group in $groups) {
        $kind = Get-GroupKind $group
        if ($kind -in 'Synced', 'Mail') { $skipped++; continue }
        $owners = @($group.owners | Where-Object { $_ })
        $active = @($owners | Where-Object { -not $off.ContainsKey([string] $_.id) })
        $entry = [pscustomobject]@{ Group = $group; Kind = $kind; Owners = $owners; Active = $active }
        if (-not $owners.Count) { $none.Add($entry) }
        elseif (-not $active.Count) { $gone.Add($entry) }
        elseif ($active.Count -eq 1 -and $kind -ne 'Security') { $single.Add($entry) }
        else { $ok++ }
    }

    $counts = @{}
    foreach ($kind in 'Team', 'Group', 'Security') { $counts[$kind] = @($groups | Where-Object { (Get-GroupKind $_) -eq $kind }).Count }
    $looked.Add("$(Get-KindName 'Team' $counts['Team']), $(Get-KindName 'Group' $counts['Group']) and $(Get-KindName 'Security' $counts['Security']), with their owners.")
    if ($skipped) { $looked.Add("$(Get-Count $skipped 'group') left out: synced from on-site Active Directory, distribution lists, or mail-enabled security groups. Their owners are kept elsewhere.") }

    $shared = @($none | Where-Object { $_.Kind -ne 'Security' })
    $security = @($none | Where-Object { $_.Kind -eq 'Security' })
    $teamsFirst = { if ($_.Kind -eq 'Team') { 0 } elseif ($_.Kind -eq 'Group') { 1 } else { 2 } }

    $policy = 'Turn on the ownerless group policy in the Microsoft 365 admin centre, under Settings, then Org settings, then Services, then Microsoft 365 Groups. It asks the most active members to take over. It covers Microsoft 365 groups and Teams only.'
    $addOwner = 'Ask the people in it who should look after it, and add them as owners in the Teams or Microsoft 365 admin centre. Two owners is safer than one.'

    $findings = @(
        if ($shared.Count) {
            $teams = @($shared | Where-Object { $_.Kind -eq 'Team' }).Count
            $text = if ($teams -and $teams -lt $shared.Count) { "$(Get-KindName 'Team' $teams) and $(Get-KindName 'Group' ($shared.Count - $teams)) have no owner" }
            else { "$(Get-MixName $shared) $(if ($shared.Count -eq 1) { 'has' } else { 'have' }) no owner" }
            New-Finding -Rank 10 -Text $text -Why 'Nobody can add or remove people or change the settings, except an admin.' -Items @(
                foreach ($entry in $shared | Sort-Object $teamsFirst, { $_.Group.displayName }) { Format-Group $entry 'No owner at all.' }
            ) -Do @($addOwner, $policy) -Link "$script:Learn/en-us/microsoft-365/admin/create-groups/ownerless-groups-teams" -LinkText 'Ownerless groups and teams'
        }
        if ($gone.Count) {
            New-Finding -Rank 20 -Text "$(Get-MixName $gone) only $(if ($gone.Count -eq 1) { 'has' } else { 'have' }) owners who are switched off" -Why 'Those owners have left or are blocked, so nobody looks after it.' -Items @(
                foreach ($entry in $gone | Sort-Object $teamsFirst, { $_.Group.displayName }) { Format-Group $entry "Its owners are switched off: $(Join-Name @($entry.Owners | ForEach-Object { if ($_.displayName) { $_.displayName } else { 'an owner with no name' } }) -Max 5)." }
            ) -Do @(
                $addOwner
                'Add the new owner before anyone deletes the old accounts. Once an account is deleted, the group shows no owner at all.'
            ) -Link "$script:Learn/en-us/microsoft-365/admin/create-groups/ownerless-groups-teams" -LinkText 'Ownerless groups and teams'
        }
        if ($single.Count) {
            New-Finding -Rank 30 -Text "$(Get-MixName $single) $(if ($single.Count -eq 1) { 'hangs' } else { 'hang' }) on one owner" -Why 'When that person leaves, nobody looks after it.' -Items @(
                foreach ($entry in $single | Sort-Object $teamsFirst, { $_.Group.displayName }) { Format-Group $entry "Its one owner: $(if ($entry.Active[0].displayName) { $entry.Active[0].displayName } else { 'an owner with no name' })." }
            ) -Do @(
                'Ask each owner to add a second owner. They can do it themselves, in Teams or Outlook.'
                'Add this to your leaver list: before an account goes, hand over the teams and groups it owns.'
            ) -Link "$script:Learn/en-us/microsoft-365/admin/create-groups/ownerless-groups-teams" -LinkText 'Ownerless groups and teams'
        }
        if ($security.Count) {
            New-Finding -Rank 40 -Text "$(Get-KindName 'Security' $security.Count) $(if ($security.Count -eq 1) { 'has' } else { 'have' }) no owner" -Why 'Fine if IT looks after them, but nobody else can say who should be in them.' -Items @(
                foreach ($entry in $security) { Format-Group $entry 'No owner at all.' }
            ) -Do @(
                'If IT looks after these, that''s fine. Write that down somewhere, so the next person knows.'
                'If a group gives access to something a team runs, like a shared folder or an app, make someone from that team the owner.'
            ) -Link "$script:Learn/en-us/entra/fundamentals/how-to-manage-groups" -LinkText 'Manage groups and their owners'
        }
    )

    if ($ok) { $fine.Add("$(Get-Count $ok 'team or group' 'teams and groups') $(if ($ok -eq 1) { 'has' } else { 'have' }) owners who can still sign in.") }
    if ($groups.Count -and -not ($shared.Count + $gone.Count)) { $fine.Add('Every team and Microsoft 365 group has an owner who can still sign in.') }

    @{ Findings = $findings; Fine = $fine; Unseen = $unseen; Looked = $looked; Orphans = $shared.Count + $gone.Count; Single = $single.Count; Security = $security.Count }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Result.Orphans -gt 0) {
        "$(Get-Count $Result.Orphans 'team or group' 'teams and groups') $(if ($Result.Orphans -eq 1) { 'has' } else { 'have' }) nobody looking after $(if ($Result.Orphans -eq 1) { 'it' } else { 'them' })"
        'Worst first. Click a line for the names and what to do.'
    }
    elseif ($Findings.Count -gt 0) {
        'Every team and Microsoft 365 group has an owner'
        'But a few are worth a look. Click a line for more.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some checks didn't work" } else { 'Every team and group has an owner' }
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
    # Loads the made-up answers.
    param([datetime] $Now)
    $answers = @{}
    foreach ($entry in (ConvertFrom-Json $script:DemoData).PSObject.Properties) { $answers[$entry.Name] = $entry.Value }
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
"/v1.0/groups":{"value":[
{"id":"g-1","displayName":"Summer Campaign 2026","groupTypes":["Unified"],"resourceProvisioningOptions":["Team"],"mailEnabled":true,"securityEnabled":false,"onPremisesSyncEnabled":null,"owners":[]},
{"id":"g-2","displayName":"Office Move Lyon","groupTypes":["Unified"],"resourceProvisioningOptions":[],"mailEnabled":true,"securityEnabled":false,"onPremisesSyncEnabled":null,"owners":[]},
{"id":"g-3","displayName":"Finance Close","groupTypes":["Unified"],"resourceProvisioningOptions":["Team"],"mailEnabled":true,"securityEnabled":false,"onPremisesSyncEnabled":null,"owners":[{"id":"u-9","displayName":"Marta Kowalski"}]},
{"id":"g-4","displayName":"Product Launch","groupTypes":["Unified"],"resourceProvisioningOptions":["Team"],"mailEnabled":true,"securityEnabled":false,"onPremisesSyncEnabled":null,"owners":[{"id":"u-1","displayName":"Ana Silva"}]},
{"id":"g-5","displayName":"Leadership","groupTypes":["Unified"],"resourceProvisioningOptions":["Team"],"mailEnabled":true,"securityEnabled":false,"onPremisesSyncEnabled":null,"owners":[{"id":"u-2","displayName":"Jonas Weber"},{"id":"u-3","displayName":"Elif Demir"}]},
{"id":"g-6","displayName":"Design Share","groupTypes":[],"resourceProvisioningOptions":[],"mailEnabled":false,"securityEnabled":true,"onPremisesSyncEnabled":null,"owners":[]},
{"id":"g-7","displayName":"VPN Users","groupTypes":[],"resourceProvisioningOptions":[],"mailEnabled":false,"securityEnabled":true,"onPremisesSyncEnabled":null,"owners":[{"id":"u-4","displayName":"Sofia Rossi"}]},
{"id":"g-8","displayName":"All Staff","groupTypes":[],"resourceProvisioningOptions":[],"mailEnabled":true,"securityEnabled":false,"onPremisesSyncEnabled":null,"owners":[]},
{"id":"g-9","displayName":"File Server Admins","groupTypes":[],"resourceProvisioningOptions":[],"mailEnabled":false,"securityEnabled":true,"onPremisesSyncEnabled":true,"owners":[]},
{"id":"g-10","displayName":"Social Club","groupTypes":["Unified"],"resourceProvisioningOptions":[],"mailEnabled":true,"securityEnabled":false,"onPremisesSyncEnabled":null,"owners":[{"id":"u-5","displayName":"Noah Jensen"},{"id":"u-6","displayName":"Lea Martin"}]}]},
"/v1.0/users":{"value":[{"id":"u-9"},{"id":"u-8"}]}
}
'@

# ---- Run it ----

$now = (Get-Date).ToUniversalTime()
if (-not $OutFile) { $OutFile = 'ownerless-groups-{0}.html' -f $now.ToLocalTime().ToString('yyyy-MM-dd-HHmmss') }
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
"Teams and groups with nobody looking after them: $($result.Orphans)"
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
