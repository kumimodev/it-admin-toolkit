#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.6.0
.GUID ccfb7699-a133-5198-83b5-cbbdb495fa10
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Microsoft365 Entra AppRegistration Secrets Certificates ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
Which app secrets and certificates in your Microsoft 365 run out soon, and who to tell.

.DESCRIPTION
When an app's secret or certificate runs out, whatever uses it stops working, often with no warning.
This lists the app registrations whose last secret or certificate ends within 90 days, the single
sign-on certificates that do, and the apps whose secrets have all run out already. It names the
owners to ask, and saves a one-page list on your PC, soonest first.

It only reads. Microsoft never hands back a secret itself, only its dates, and this can't renew,
delete or change anything.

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
./app-secrets.ps1 -Demo

.EXAMPLE
./app-secrets.ps1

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
$script:Title = 'App secrets'
$script:Names = 'apps and people'

# How far ahead to look. Soon means renew it this week, Later means plan it in.
$script:SoonDays = 30
$script:OwnerCache = @{}
$script:LaterDays = 90

# What this script never sees. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Which script, server or service uses each secret. Entra only knows the dates, so ask the owner.'
    'Secrets and certificates kept outside Entra, like on servers, in Azure Key Vault or in a script'
    'Apps made in other companies'' tenants. Their secrets are theirs to renew.'
    'Managed identities, which have no secret for you to look after'
    'Intune''s Apple push certificate, and the Apple tokens for enrolment and apps'
    'Certificates for websites, VPNs and Wi-Fi'
    'Single sign-on set up on another identity provider, not in Entra'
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

# Read-only. Lists app registrations with their secret and certificate dates, enterprise apps, and app owners.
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
            "To see a sample report without it, run: ./app-secrets.ps1 -Demo")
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

function Get-Credential {
    # Every secret and certificate on one object, each with its kind, name and end date.
    param($Object, [switch] $SigningOnly)
    @(
        if (-not $SigningOnly) {
            foreach ($secret in @($Object.passwordCredentials)) {
                if ($secret -and $secret.endDateTime) { [pscustomobject]@{ Kind = 'secret'; Name = [string] $secret.displayName; Ends = ConvertTo-UtcDate $secret.endDateTime } }
            }
        }
        foreach ($key in @($Object.keyCredentials)) {
            if (-not $key -or -not $key.endDateTime) { continue }
            # A single sign-on certificate is kept twice, once to sign and once to check. The Verify one is enough.
            if ($SigningOnly -and $key.usage -ne 'Verify') { continue }
            [pscustomobject]@{ Kind = 'certificate'; Name = [string] $key.displayName; Ends = ConvertTo-UtcDate $key.endDateTime }
        }
    )
}

function Get-OwnerName {
    # Names of an app's owners, for the page. Returns nothing if it has none, or they couldn't be read.
    param([string] $Id, $Unseen)
    try {
        @(Invoke-GraphRead -Path "/v1.0/applications/$Id/owners?`$select=id,displayName" -All | ForEach-Object { if ($_.displayName) { $_.displayName } else { 'an owner with no name' } })
    }
    catch {
        $Unseen.Add((New-Note 'Owners of one app' $_.Exception.Message))
        $null
    }
}

function Get-Owner {
    # The same app can come up twice, so each one's owners are read once.
    param([string] $Id, $Unseen)
    if (-not $script:OwnerCache.ContainsKey($Id)) { $script:OwnerCache[$Id] = @(Get-OwnerName -Id $Id -Unseen $Unseen) }
    $script:OwnerCache[$Id]
}

function Format-Item {
    # One line on the page: which secret or certificate, when it ends, and who to ask.
    param($App, $Credential, [datetime] $Now, [string[]] $Owners, [switch] $NoOwnerLookup)
    $label = if ($Credential.Name) { "$($Credential.Kind) '$($Credential.Name)'" } else { "a $($Credential.Kind) with no name" }
    $when = "ends $(Format-Day $Credential.Ends), $(Format-Left (Get-DaysLeft $Credential.Ends $Now))"
    $who = if ($NoOwnerLookup) { '' } elseif ($Owners.Count) { " Owners: $($Owners -join ', ')." } else { ' It has no owner, so nobody gets told.' }
    New-Note $App.displayName "The last $label $when.$who"
}

function Get-Result {
    param([datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $looked = [System.Collections.Generic.List[string]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()

    $soonLine = $Now.AddDays($script:SoonDays)
    $laterLine = $Now.AddDays($script:LaterDays)

    try {
        $apps = @(Invoke-GraphRead -Path '/v1.0/applications?$select=id,appId,displayName,passwordCredentials,keyCredentials' -All | Sort-Object displayName, id)
        $looked.Add("$(Get-Count $apps.Count 'app registration') in your tenant, with the dates of their secrets and certificates.")
    }
    catch {
        throw "Couldn't list the app registrations, so there's nothing to check: $($_.Exception.Message)"
    }

    $soon = [System.Collections.Generic.List[object]]::new()
    $later = [System.Collections.Generic.List[object]]::new()
    $over = [System.Collections.Generic.List[object]]::new()
    $none = 0; $ok = 0; $spare = 0

    foreach ($app in $apps) {
        $all = @(Get-Credential $app)
        if (-not $all.Count) { $none++; continue }
        $last = $all | Sort-Object Ends | Select-Object -Last 1
        $entry = [pscustomobject]@{ App = $app; Last = $last }
        if ($last.Ends -lt $Now) { $over.Add($entry) }
        elseif ($last.Ends -le $soonLine) { $soon.Add($entry) }
        elseif ($last.Ends -le $laterLine) { $later.Add($entry) }
        else {
            $ok++
            # One runs out soon, but a newer one is ready. Fine, as long as whatever uses it has the new one.
            if (@($all | Where-Object { $_.Ends -ge $Now -and $_.Ends -le $soonLine }).Count) { $spare++ }
        }
    }

    $sso = @()
    try {
        $enterprise = @(Invoke-GraphRead -Path '/v1.0/servicePrincipals?$select=id,appId,displayName,preferredSingleSignOnMode,keyCredentials' -All)
        $saml = @($enterprise | Where-Object { $_.preferredSingleSignOnMode -eq 'saml' } | Sort-Object displayName, id)
        $looked.Add("$(Get-Count $saml.Count 'enterprise app') set up for SAML single sign-on, with the dates of their certificates.")
        $sso = @(foreach ($app in $saml) {
                $last = @(Get-Credential $app -SigningOnly) | Sort-Object Ends | Select-Object -Last 1
                if ($last -and $last.Ends -le $laterLine) { [pscustomobject]@{ App = $app; Last = $last } }
            })
        $ssoFine = $saml.Count - $sso.Count
        if ($ssoFine -gt 0) { $fine.Add("$(Get-Count $ssoFine 'single sign-on certificate') $(if ($ssoFine -eq 1) { 'has' } else { 'have' }) more than $script:LaterDays days left.") }
    }
    catch {
        $unseen.Add((New-Note 'Single sign-on certificates' $_.Exception.Message))
    }

    $renew = 'Make a new secret or certificate on the app, under Certificates and secrets in the Entra admin centre. Put it where the app uses it, check it works, then delete the old one.'
    $ask = 'Ask the owner what uses it before you change anything. Entra knows the dates, not where the secret lives.'
    $noOwner = 'If it has no owner, the audit logs in Entra may say who made it. Add an owner, so the next one doesn''t catch anyone out.'
    $script:OwnerCache = @{}

    $findings = @(
        if ($soon.Count) {
            New-Finding -Rank 10 -Text "$(Get-Count $soon.Count 'app') will stop working within $script:SoonDays days, when $(if ($soon.Count -eq 1) { 'its' } else { 'their' }) last secret or certificate runs out" -Why (Join-Name @($soon | Sort-Object { $_.Last.Ends } | ForEach-Object { $_.App.displayName })) -Items @(
                foreach ($entry in $soon | Sort-Object { $_.Last.Ends }) { Format-Item $entry.App $entry.Last $Now (Get-Owner -Id $entry.App.id -Unseen $unseen) }
            ) -Do @($renew, $ask, $noOwner) -Link "$script:Learn/en-us/entra/identity-platform/how-to-add-credentials" -LinkText 'Add and manage app secrets and certificates'
        }
        if ($sso.Count) {
            New-Finding -Rank 15 -Text "$(Get-Count $sso.Count 'single sign-on certificate') $(if ($sso.Count -eq 1) { 'runs' } else { 'run' }) out within $script:LaterDays days" -Why (Join-Name @($sso | Sort-Object { $_.Last.Ends } | ForEach-Object { $_.App.displayName })) -Items @(
                foreach ($entry in $sso | Sort-Object { $_.Last.Ends }) { Format-Item $entry.App $entry.Last $Now -NoOwnerLookup }
            ) -Do @(
                'In the Entra admin centre, open the app under Enterprise apps, then Single sign-on, then SAML Signing Certificate. Make a new certificate, but don''t make it active yet.'
                'Give the new certificate to whoever runs the other side, then make it active together. If one side changes first, nobody can sign in.'
                'Add an email address for the expiry warnings there, so Microsoft tells somebody next time.'
            ) -Link "$script:Learn/en-us/entra/identity/enterprise-apps/tutorial-manage-certificates-for-federated-single-sign-on" -LinkText 'Manage single sign-on certificates'
        }
        if ($later.Count) {
            New-Finding -Rank 20 -Text "$(Get-Count $later.Count 'app') $(if ($later.Count -eq 1) { 'runs' } else { 'run' }) out in the next $script:LaterDays days" -Why (Join-Name @($later | Sort-Object { $_.Last.Ends } | ForEach-Object { $_.App.displayName })) -Items @(
                foreach ($entry in $later | Sort-Object { $_.Last.Ends }) { Format-Item $entry.App $entry.Last $Now (Get-Owner -Id $entry.App.id -Unseen $unseen) }
            ) -Do @(
                'Put a date in the calendar for each, a couple of weeks before it ends.'
                $ask
            ) -Link "$script:Learn/en-us/entra/identity-platform/how-to-add-credentials" -LinkText 'Add and manage app secrets and certificates'
        }
        if ($over.Count) {
            New-Finding -Rank 30 -Text "$(Get-Count $over.Count 'app') $(if ($over.Count -eq 1) { 'has' } else { 'have' }) only run-out secrets and certificates" -Why 'Either nothing uses them any more, or something already broke.' -Items @(
                foreach ($entry in $over | Sort-Object { $_.Last.Ends }) { Format-Item $entry.App $entry.Last $Now (Get-Owner -Id $entry.App.id -Unseen $unseen) }
            ) -Do @(
                'An app that only signs people in doesn''t need a secret, so the old ones can go.'
                'If nobody knows what an app is for, ask around before you delete it. Deleted apps can be brought back for 30 days.'
            ) -Link "$script:Learn/en-us/entra/identity/enterprise-apps/delete-recover-faq" -LinkText 'Deleting and bringing back apps'
        }
    )

    if ($ok) { $fine.Add("$(Get-Count $ok 'app') $(if ($ok -eq 1) { 'has' } else { 'have' }) more than $script:LaterDays days left.") }
    if ($spare) { $fine.Add("$(Get-Count $spare 'app') $(if ($spare -eq 1) { 'has' } else { 'have' }) a secret that runs out soon, but a newer one ready. Check whatever uses it has the new one.") }
    if ($none) { $fine.Add("$(Get-Count $none 'app') $(if ($none -eq 1) { 'has' } else { 'have' }) no secrets or certificates, so nothing to run out.") }

    @{ Findings = $findings; Fine = $fine; Unseen = $unseen; Looked = $looked; Soon = $soon.Count + @($sso | Where-Object { $_.Last.Ends -le $soonLine }).Count; Total = $soon.Count + $later.Count + $sso.Count }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Result.Total -gt 0) {
        "$(Get-Count $Result.Total 'secret or certificate' 'secrets and certificates') run out in the next $script:LaterDays days"
        'Soonest first. When the last one on an app runs out, whatever uses it stops. Click a line for when, who owns it, and how to renew it.'
    }
    elseif ($Findings.Count -gt 0) {
        "Nothing runs out in the next $script:LaterDays days"
        'But there are some old ones to tidy up. Click a line for more.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some checks didn't work" } else { "Nothing runs out in the next $script:LaterDays days" }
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
"/v1.0/applications":{"value":[
{"id":"a-1","appId":"x-1","displayName":"Payroll Export","passwordCredentials":[{"displayName":"prod","endDateTime":"[[+9d]]"}],"keyCredentials":[]},
{"id":"a-2","appId":"x-2","displayName":"Warehouse Scanner Sync","passwordCredentials":[],"keyCredentials":[{"displayName":"CN=scanner","type":"AsymmetricX509Cert","usage":"Verify","endDateTime":"[[+23d]]"}]},
{"id":"a-3","appId":"x-3","displayName":"Intranet News Feed","passwordCredentials":[{"displayName":"2026","endDateTime":"[[+61d]]"}],"keyCredentials":[]},
{"id":"a-4","appId":"x-4","displayName":"Old Survey Tool","passwordCredentials":[{"displayName":"first","endDateTime":"[[-140d]]"}],"keyCredentials":[]},
{"id":"a-5","appId":"x-5","displayName":"Backup Reports","passwordCredentials":[{"displayName":"old","endDateTime":"[[+5d]]"},{"displayName":"new","endDateTime":"[[+360d]]"}],"keyCredentials":[]},
{"id":"a-6","appId":"x-6","displayName":"Staff Directory","passwordCredentials":[{"displayName":"main","endDateTime":"[[+500d]]"}],"keyCredentials":[]},
{"id":"a-7","appId":"x-7","displayName":"Room Booking","passwordCredentials":[],"keyCredentials":[]}]},
"/v1.0/applications/a-1/owners":{"value":[{"id":"u-1","displayName":"Priya Raman"}]},
"/v1.0/applications/a-2/owners":{"value":[]},
"/v1.0/applications/a-3/owners":{"value":[{"id":"u-2","displayName":"Lars Nyberg"},{"id":"u-3","displayName":"Ines Moreau"}]},
"/v1.0/applications/a-4/owners":{"value":[{"id":"u-4","displayName":"Tom Hale"}]},
"/v1.0/servicePrincipals":{"value":[
{"id":"s-1","appId":"y-1","displayName":"Expenses Portal","preferredSingleSignOnMode":"saml","keyCredentials":[{"displayName":"CN=Microsoft Azure Federated SSO Certificate","type":"AsymmetricX509Cert","usage":"Sign","endDateTime":"[[+44d]]"},{"displayName":"CN=Microsoft Azure Federated SSO Certificate","type":"AsymmetricX509Cert","usage":"Verify","endDateTime":"[[+44d]]"}]},
{"id":"s-2","appId":"y-2","displayName":"Learning Hub","preferredSingleSignOnMode":"saml","keyCredentials":[{"displayName":"CN=Microsoft Azure Federated SSO Certificate","type":"AsymmetricX509Cert","usage":"Verify","endDateTime":"[[+700d]]"}]},
{"id":"s-3","appId":"x-6","displayName":"Staff Directory","preferredSingleSignOnMode":null,"keyCredentials":[]}]}
}
'@

# ---- Run it ----

$now = (Get-Date).ToUniversalTime()
if (-not $OutFile) { $OutFile = 'app-secrets-{0}.html' -f $now.ToLocalTime().ToString('yyyy-MM-dd-HHmmss') }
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
"Running out in the next $script:LaterDays days: $($result.Total), and $($result.Soon) of them within $script:SoonDays days"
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
