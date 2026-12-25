#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.6.0
.GUID bb09ed73-3f52-55d5-9885-34b1a0306e07
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Microsoft365 Entra OAuth Consent AI ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
Which AI apps have been let into your company's mail, files and chats, and how to switch them off.

.DESCRIPTION
People click "Accept" on an AI app and forget about it. This lists the ones in your Microsoft 365 that
look like AI, what each one can reach, who let it in, and whether anyone here can let in another one.
It saves a one-page list on your PC, widest reach first.

It only reads. It can't switch an app off or change anything.

Spotting AI is a guess, from the app's name, its publisher and its web address. So it also lists the other
outside apps that can reach the same data, in case one of them is AI under another name.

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
./ai-app-access.ps1 -Demo

.EXAMPLE
./ai-app-access.ps1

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

# Names that suggest AI. Whole words only, capitals don't matter. Add your own, one per line.
$script:AiNames = @(
    'AI'
    'GPT'
    'ChatGPT'
    'OpenAI'
    'Claude'
    'Anthropic'
    'Copilot'
    'Gemini'
    'Perplexity'
    'Mistral'
    'DeepSeek'
    'Grok'
    'Cursor'
    'Fireflies'
    'Otter'
    'Fathom'
    'tldv'
    'Grammarly'
    'Glean'
    'Jasper'
    'LLM'
    'Assistant'
    'Agent'
)

# Web addresses that belong to AI companies. Anything ending in .ai counts too.
$script:AiSites = 'openai.com', 'chatgpt.com', 'anthropic.com', 'claude.com', 'perplexity.com', 'deepseek.com', 'cursor.com', 'grammarly.com', 'glean.com'

# The two tenants Microsoft's own apps live in.
$script:MicrosoftTenants = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a', '72f988bf-86f1-41af-91ab-2d7cd011db47'

# The three doors to mail, files and chats: Microsoft Graph, Exchange Online and SharePoint Online.
$script:Doors = '00000003-0000-0000-c000-000000000000', '00000002-0000-0ff1-ce00-000000000000', '00000003-0000-0ff1-ce00-000000000000'

# What this script never sees. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'AI used in a web browser, where people paste text in or upload files'
    'AI used with a private account or an API key'
    'Add-ins for Outlook, Teams and Office, and apps added to one team or chat, unless they also asked for access here'
    "Microsoft's own Copilot, and agents made in Copilot Studio"
    'Limits set inside Exchange. An app shown with every mailbox may have been held to a few.'
    'How much each app is really used. Look in the sign-in logs.'
    'What the AI company does with your data. That is in its contract and privacy terms.'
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

# Both are read-only. The first lists apps and who let them in. The second reads the setting for who may let in new ones.
$script:GraphScopes = @(
    'Directory.Read.All'
    'Policy.Read.All'
)

function Connect-GraphReadOnly {
    # Signs in if needed. Returns $true when we opened the session, so we know to close it.
    [CmdletBinding()]
    [OutputType([bool])]
    param([string] $TenantId)

    if (-not (Get-Command -Name 'Invoke-MgGraphRequest' -ErrorAction SilentlyContinue)) {
        throw ("This needs Microsoft's sign-in module. Install it with: " +
            "Install-Module Microsoft.Graph.Authentication -Scope CurrentUser. " +
            "To see a sample report without it, run: ./ai-app-access.ps1 -Demo")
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

function Get-Reach {
    # Turns permission names into what an app can get at. Anything not listed here is left out of the piles.
    param([string[]] $Permission)

    $kinds = [ordered]@{
        'mail'                    = '^(Mail\.|MailboxItem|MailboxFolder|EWS\.|IMAP\.|POP\.|EAS\.|full_access_as_app$)'
        'files'                   = '^(Files\.|Sites\.|AllSites\.|MyFiles\.)'
        'chats'                   = '^(Chat\.|ChatMessage\.|ChannelMessage\.)'
        'meetings'                = '^(OnlineMeeting|CallRecord|CallTranscript)'
        'calendars'               = '^Calendars\.'
        'notes'                   = '^Notes\.'
        'who can do what in your tenant' = '^(Directory\.ReadWrite|RoleManagement\.ReadWrite|AppRoleAssignment\.ReadWrite|Application\.ReadWrite)'
    }
    $can = foreach ($kind in $kinds.Keys) {
        # "Selected" means only the sites or files somebody picked for it, so that isn't wide reach.
        $match = @($Permission | Where-Object { $_ -match $kinds[$kind] -and $_ -notmatch '\.Selected$' })
        if ($match.Count -eq 0) { continue }
        $send = @($match | Where-Object { $_ -match '^(Mail|ChatMessage|ChannelMessage)\.Send' })
        $change = @($match | Where-Object { $_ -match 'Write|FullControl|Manage|AccessAsUser|full_access' })
        if ($change.Count) { "read and change $kind" }
        elseif ($match.Count -gt $send.Count) { "read $kind" }
        if ($send.Count) { "send $kind" }
    }
    @($can | Where-Object { $_ })
}

function Get-AiSign {
    # Why an app looks like AI, or nothing. It's a guess, so the page always says what it was based on.
    param($App)

    if ($App.servicePrincipalType -eq 'ServiceIdentity') { return 'Microsoft marks it as an agent' }
    $words = ($script:AiNames | ForEach-Object { [regex]::Escape($_) }) -join '|'
    if ("$($App.displayName)" -match "(?i)\b($words)\b") { return "its name says $($Matches[1])" }
    if ("$($App.verifiedPublisher.displayName)" -match "(?i)\b($words)\b") { return "its publisher's name says $($Matches[1])" }
    foreach ($address in @($App.homepage) + @($App.replyUrls)) {
        $site = "$(($address -as [uri]).Host)".ToLowerInvariant()
        if (-not $site) { continue }
        if ($site -match '\.ai$') { return "its web address ends in .ai" }
        foreach ($known in $script:AiSites) { if ($site -eq $known -or $site.EndsWith(".$known")) { return "its web address is at $known" } }
    }
}

function Get-Entry {
    # The running notes on one app: what it may do alone, for everyone, and for the people who said yes.
    param([hashtable] $Given, [string] $Id)

    if (-not $Given.ContainsKey($Id)) {
        $Given[$Id] = @{
            Alone    = [System.Collections.Generic.List[string]]::new()
            Everyone = [System.Collections.Generic.List[string]]::new()
            Some     = [System.Collections.Generic.List[string]]::new()
            People   = @{}
        }
    }
    $Given[$Id]
}

function Get-AppAccess {
    # Reads every app in the tenant and joins on what it was given. One object per app that has something.
    param([string] $HomeTenant, $Unseen, $Looked)

    $fields = 'id,appId,displayName,appOwnerOrganizationId,accountEnabled,servicePrincipalType,verifiedPublisher,homepage,replyUrls'
    try { $all = @(Invoke-GraphRead -Path "/v1.0/servicePrincipals?`$select=$fields" -All) }
    catch { throw "I couldn't list the apps in this tenant, because $($_.Exception.Message)." }
    $Looked.Add("$(Get-Count $all.Count 'app') in the tenant, Microsoft's own included")

    $byId = @{}
    foreach ($app in $all) { $byId[$app.id] = $app }
    $given = @{}

    # What apps may do through somebody's sign-in.
    try {
        $grants = @(Invoke-GraphRead -Path '/v1.0/oauth2PermissionGrants' -All)
        foreach ($grant in $grants) {
            # Only count access to Microsoft's own services. Another company's app can call its permissions anything.
            if ($script:MicrosoftTenants -notcontains $byId[$grant.resourceId].appOwnerOrganizationId) { continue }
            $entry = Get-Entry -Given $given -Id $grant.clientId
            foreach ($scope in "$($grant.scope)" -split '\s+' | Where-Object { $_ }) {
                if ($grant.consentType -eq 'AllPrincipals') { $entry.Everyone.Add($scope) } else { $entry.Some.Add($scope) }
            }
            if ($grant.consentType -ne 'AllPrincipals' -and $grant.principalId) { $entry.People[$grant.principalId] = $true }
        }
        $Looked.Add("$(Get-Count $grants.Count 'yes' 'yeses') from people and admins")
    }
    catch { $Unseen.Add((New-Note 'What people and admins said yes to' $_.Exception.Message)) }

    # What apps may do by themselves, with nobody signed in.
    foreach ($door in @($all | Where-Object { $script:Doors -contains $_.appId })) {
        try {
            $names = @{}
            foreach ($role in (Invoke-GraphRead -Path "/v1.0/servicePrincipals/$($door.id)?`$select=id,appRoles").appRoles) { $names[$role.id] = $role.value }
            foreach ($one in Invoke-GraphRead -Path "/v1.0/servicePrincipals/$($door.id)/appRoleAssignedTo" -All) {
                if ($one.principalType -ne 'ServicePrincipal' -or -not $names[$one.appRoleId]) { continue }
                (Get-Entry -Given $given -Id $one.principalId).Alone.Add($names[$one.appRoleId])
            }
        }
        catch { $Unseen.Add((New-Note "What apps can do by themselves in $($door.displayName)" $_.Exception.Message)) }
    }

    foreach ($id in $given.Keys) {
        $app = $byId[$id]
        if (-not $app) { continue }
        [pscustomobject]@{
            Id        = $id
            Name      = if ($app.displayName) { $app.displayName } else { "Unnamed app ($id)" }
            Microsoft = $script:MicrosoftTenants -contains $app.appOwnerOrganizationId
            Ours      = $HomeTenant -and $app.appOwnerOrganizationId -eq $HomeTenant
            Off       = $app.accountEnabled -eq $false
            Publisher = $app.verifiedPublisher.displayName
            Sign      = Get-AiSign $app
            Alone     = @(Get-Reach $given[$id].Alone)
            Everyone  = @(Get-Reach $given[$id].Everyone)
            Some      = @(Get-Reach $given[$id].Some)
            Picked    = @(@($given[$id].Alone) + @($given[$id].Everyone) + @($given[$id].Some) | Where-Object { $_ -match '\.Selected$' }).Count -gt 0
            People    = @($given[$id].People.Keys)
        }
    }
}

function Get-PersonName {
    # Up to five names, so you know who to ask.
    param([string[]] $Id, [hashtable] $Seen)

    foreach ($one in $Id | Sort-Object | Select-Object -First 5) {
        if (-not $Seen.ContainsKey($one)) {
            $Seen[$one] = 'someone I could not look up'
            try { $Seen[$one] = (Invoke-GraphRead -Path "/v1.0/users/$one`?`$select=id,displayName").displayName } catch { $null = $_ }
        }
        $Seen[$one]
    }
}

function Join-And {
    param([string[]] $Part)
    if ($Part.Count -lt 2) { return "$Part" }
    "$(@($Part | Select-Object -First ($Part.Count - 1)) -join ', ') and $($Part[-1])"
}

function Format-App {
    # What the page says about one app.
    param($App, [string[]] $Can, [string] $Who)

    $from = if ($App.Ours) { 'Made in your own tenant.' }
    elseif ($App.Publisher) { "Publisher checked by Microsoft: $($App.Publisher)." }
    else { "Microsoft hasn't checked who makes it." }
    $sign = if ($App.Sign) { " Looks like AI because $($App.Sign)." }
    # An app can hold both kinds of access. Don't let the wide one hide the rest.
    $also = @(@($App.Everyone) + @($App.Some) | Where-Object { $_ -and $Can -notcontains $_ } | Select-Object -Unique)
    $extra = if ($also.Count) { " Through people's sign-ins it can also $(Join-And $also)." }
    New-Note $App.Name "it can $(Join-And $Can). $Who$extra $from$sign"
}

function Get-ConsentRule {
    # Who may let in a new app. The names are Microsoft's built-in rules.
    param($Unseen)

    try { $policy = Invoke-GraphRead -Path '/v1.0/policies/authorizationPolicy' }
    catch { $Unseen.Add((New-Note 'Who may let in new apps' $_.Exception.Message)); return 'Unknown' }

    $rules = @($policy.defaultUserRolePermissions.permissionGrantPoliciesAssigned | Where-Object { $_ -match '^ManagePermissionGrantsForSelf\.' } | ForEach-Object { ($_ -split '\.', 2)[1] })
    if ($rules -contains 'microsoft-user-default-legacy') { 'Open' }
    elseif ($rules.Count -eq 0) { 'Closed' }
    elseif (@($rules | Where-Object { $_ -notmatch '^microsoft-user-(default-recommended|default-low|default-allow-consent-apps|allow-default-consent-apps)$' }).Count) { 'Custom' }
    elseif ($rules -contains 'microsoft-user-default-recommended') { 'Managed' }
    else { 'Low' }
}

function Get-Result {
    param([string] $HomeTenant)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $looked = [System.Collections.Generic.List[string]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $seen = @{}

    $rule = Get-ConsentRule -Unseen $unseen
    $apps = @(Get-AppAccess -HomeTenant $HomeTenant -Unseen $unseen -Looked $looked | Sort-Object Name, Id)

    $outside = @($apps | Where-Object { -not $_.Microsoft -and -not $_.Off })
    $wide = @($outside | Where-Object { $_.Alone.Count + $_.Everyone.Count + $_.Some.Count -gt 0 })
    $ai = @($wide | Where-Object Sign)
    $rest = @($wide | Where-Object { -not $_.Sign })

    # Each app goes in one pile only, the widest one it fits.
    $alone = @($ai | Where-Object { $_.Alone.Count })
    $everyone = @($ai | Where-Object { -not $_.Alone.Count -and $_.Everyone.Count })
    $some = @($ai | Where-Object { -not $_.Alone.Count -and -not $_.Everyone.Count })

    $off = "To switch one off, open it under Enterprise apps in the Entra admin centre, then Properties, and set 'Enabled for users to sign in' to No. Access it already has can last about an hour more."
    $offPage = "$script:Learn/en-us/entra/identity/enterprise-apps/application-properties"

    $findings = @(
        if ($alone.Count) {
            New-Finding -Rank 10 -Text "$(Get-Count $alone.Count 'AI app') can reach everyone's data, with nobody signed in" -Why (Join-Name $alone.Name) -Items @(
                foreach ($app in $alone) { Format-App $app $app.Alone "For the whole company, by itself. An admin let it in. Entra's audit logs can say who, if it was recent." }
            ) -Do @(
                'Find out who looks after each one and if you still need it.'
                $off
                "If you keep one that reads mail, limit it to the mailboxes it needs. Set that up in Exchange with RBAC for Applications, then take the mail permission away in Entra. While it's still there, the limit does nothing."
            ) -Link "$script:Learn/graph/auth-limit-mailbox-access" -LinkText 'Limit which mailboxes an app can reach'
        }
        if ($everyone.Count) {
            New-Finding -Rank 20 -Text "$(Get-Count $everyone.Count 'AI app') $(if ($everyone.Count -eq 1) { 'was' } else { 'were' }) let in by an admin for everyone" -Why (Join-Name $everyone.Name) -Items @(
                foreach ($app in $everyone) { Format-App $app $app.Everyone 'For anyone who signs in to it, with what that person can open.' }
            ) -Do @(
                'Check it was a real decision, and that you have a contract with the company behind it.'
                "If only a few people need it, set 'Assignment required' to Yes on the app and add just them."
                $off
            ) -Link $offPage -LinkText 'What the app settings do'
        }
        if ($some.Count) {
            $people = @($some.People | Sort-Object -Unique).Count
            New-Finding -Rank 30 -Text "$(Get-Count $some.Count 'AI app') $(if ($some.Count -eq 1) { 'was' } else { 'were' }) let in by $(Get-Count $people 'person' 'people') for themselves" -Why (Join-Name $some.Name) -Items @(
                foreach ($app in $some) {
                    $names = @(Get-PersonName -Id $app.People -Seen $seen)
                    $more = $app.People.Count - $names.Count
                    Format-App $app $app.Some "Let in by $($names -join ', ')$(if ($more -gt 0) { " and $more more" })."
                }
            ) -Do @(
                'Ask them what they use it for. Offer an approved one if you have it.'
                "The Entra admin centre can't take back what people said yes to one by one, but switching the app off stops it."
                $off
            ) -Link "$script:Learn/en-us/entra/identity/enterprise-apps/manage-application-permissions" -LinkText 'Review and take back permissions'
        }
        if ($rule -eq 'Open') {
            New-Finding -Rank 40 -Text 'Anyone here can let a new app into their own mail' -Why "So this list can grow without you knowing." -Do @(
                "In the Entra admin centre, open Enterprise apps, Consent and permissions, User consent settings. Microsoft's managed choice stops people letting in apps that read mail, chats, calendars or every file they can open."
                "Turn on the admin consent request too, so people can still ask you."
                'This only counts for new apps. What was already let in stays.'
            ) -Link "$script:Learn/en-us/entra/identity/enterprise-apps/configure-user-consent" -LinkText 'Set who can let in apps'
        }
        if ($rest.Count) {
            $wideRest = @($rest | Where-Object { $_.Alone.Count }).Count
            $hint = if ($wideRest) { ", $wideRest of them everyone's with nobody signed in" }
            New-Finding -Rank 50 -Text "$(Get-Count $rest.Count 'other outside app') can reach the same data$hint" -Why 'They may be AI under another name, so have a quick look.' -Items @(
                foreach ($app in $rest | Sort-Object { -not $_.Alone.Count }, Name) {
                    $can = if ($app.Alone.Count) { $app.Alone } elseif ($app.Everyone.Count) { $app.Everyone } else { $app.Some }
                    $who = if ($app.Alone.Count) { 'For the whole company, by itself.' } elseif ($app.Everyone.Count) { 'For anyone who signs in to it.' } else { "Let in by $(Get-Count $app.People.Count 'person' 'people')." }
                    Format-App $app $can $who
                }
            ) -Do @('Look up any name you don''t know. If one is AI, add its name to the list at the top of the script.') -Link $offPage -LinkText 'What the app settings do'
        }
    )

    $quiet = @($outside | Where-Object { $_.Sign -and $_.Alone.Count + $_.Everyone.Count + $_.Some.Count -eq 0 })
    $picked = @($quiet | Where-Object Picked).Count
    if ($picked) { $fine.Add("$(Get-Count $picked 'AI app') can only reach the sites or files picked for it.") }
    if ($quiet.Count - $picked) { $fine.Add("$(Get-Count ($quiet.Count - $picked) 'AI app') can't reach mail, files, chats, meetings, calendars or notes.") }
    $switchedOff = @($apps | Where-Object { $_.Sign -and $_.Off -and -not $_.Microsoft }).Count
    if ($switchedOff) { $fine.Add("$(Get-Count $switchedOff 'AI app') switched off already.") }
    $theirs = @($apps | Where-Object { $_.Sign -and $_.Microsoft }).Count
    if ($theirs) { $fine.Add("$(Get-Count $theirs 'app') of Microsoft's own that $(if ($theirs -eq 1) { 'looks' } else { 'look' }) like AI. Not on the list, since they come with your Microsoft 365.") }
    switch ($rule) {
        'Closed' { $fine.Add('People here can''t let in new apps themselves.') }
        'Managed' { $fine.Add("Microsoft manages who can let in new apps. People can't let in ones that read mail, chats, calendars or every file they can open.") }
        'Low' { $fine.Add('People here can only let in low-risk apps.') }
        'Custom' { $unseen.Add((New-Note 'Who may let in new apps' 'your company has its own rule for this, so read it under Consent and permissions in the Entra admin centre.')) }
    }

    @{ Findings = $findings; Fine = $fine; Unseen = $unseen; Looked = $looked; Reach = $ai.Count; Mail = @($ai | Where-Object { @($_.Alone) + @($_.Everyone) + @($_.Some) -match ' mail$' }).Count }
}

# ---- The page ----

function Protect { param([string] $Text) [System.Net.WebUtility]::HtmlEncode($Text) }

function ConvertTo-Page {
    param([hashtable] $Result, [datetime] $Now, [switch] $Demo)

    $findings = @($Result.Findings)
    $unseen = @($Result.Unseen)

    if ($findings.Count -gt 0) {
        $headline = if ($Result.Reach -gt 0) { "$(Get-Count $Result.Reach 'AI app') can reach company data" } elseif ($unseen.Count -gt 0) { "No AI apps found yet, but some checks didn't work" } else { 'No AI apps found with company data' }
        $purpose = "Apps that people or admins let into your Microsoft 365, widest reach first. Click a line for what each one can do, and how to switch it off."
    }
    else {
        $headline = if ($unseen.Count -gt 0) { "No AI apps found yet, but some checks didn't work" } else { 'No AI apps found with company data' }
        $purpose = "That's only the apps that were let into your Microsoft 365. Have a look at what this tool never checks."
    }

    $page = [System.Text.StringBuilder]::new()
    $add = { param($Line) $null = $page.AppendLine($Line) }

    & $add '<!DOCTYPE html>'
    & $add '<html lang="en-GB"><head><meta charset="utf-8">'
    & $add '<meta name="viewport" content="width=device-width, initial-scale=1">'
    & $add '<meta name="robots" content="noindex">'
    & $add "<title>AI app access</title>"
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

    & $add "<details><summary>What was checked, on $($Now.ToString('d MMMM yyyy, HH:mm'))</summary><div class=""more""><ul>"
    foreach ($line in $Result.Looked) { & $add "<li>$(Protect $line)</li>" }
    & $add '</ul></div></details></div>'

    & $add '<footer>Nothing was changed, this only reads. It names apps and people, so keep it private. Free tool from <a href="https://kumimo.dev" rel="noreferrer">kumimo.dev</a>.</footer>'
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
"/v1.0/servicePrincipals":{"value":[
{"id":"r-graph","appId":"00000003-0000-0000-c000-000000000000","displayName":"Microsoft Graph","appOwnerOrganizationId":"f8cdef31-a31e-4b4a-93e4-5f571e91255a","accountEnabled":true,"servicePrincipalType":"Application"},
{"id":"s-1","appId":"a-1","displayName":"Contract Reader GPT","appOwnerOrganizationId":"t-other","accountEnabled":true,"servicePrincipalType":"Application","verifiedPublisher":{"displayName":"Made Up Legal Tools"}},
{"id":"s-2","appId":"a-2","displayName":"Slide Writer AI","appOwnerOrganizationId":"t-other","accountEnabled":true,"servicePrincipalType":"Application","verifiedPublisher":{"displayName":"Made Up Slides"}},
{"id":"s-3","appId":"a-3","displayName":"Meeting Notes AI","appOwnerOrganizationId":"t-other","accountEnabled":true,"servicePrincipalType":"Application"},
{"id":"s-4","appId":"a-4","displayName":"Inbox Sorting Assistant","appOwnerOrganizationId":"t-other","accountEnabled":true,"servicePrincipalType":"Application"},
{"id":"s-5","appId":"a-5","displayName":"Helpdesk Agent","appOwnerOrganizationId":"t-home","accountEnabled":true,"servicePrincipalType":"Application"},
{"id":"s-6","appId":"a-6","displayName":"Quiet Quiz AI","appOwnerOrganizationId":"t-other","accountEnabled":true,"servicePrincipalType":"Application"},
{"id":"s-7","appId":"a-7","displayName":"Old Transcriber AI","appOwnerOrganizationId":"t-other","accountEnabled":false,"servicePrincipalType":"Application"},
{"id":"s-8","appId":"a-8","displayName":"Site Backup","appOwnerOrganizationId":"t-other","accountEnabled":true,"servicePrincipalType":"Application","verifiedPublisher":{"displayName":"Made Up Backups"}},
{"id":"s-9","appId":"a-9","displayName":"Rota Helper","appOwnerOrganizationId":"t-other","accountEnabled":true,"servicePrincipalType":"Application"},
{"id":"s-10","appId":"a-10","displayName":"Parcel Tracker","appOwnerOrganizationId":"t-other","accountEnabled":true,"servicePrincipalType":"Application"}]},
"/v1.0/oauth2PermissionGrants":{"value":[
{"clientId":"s-2","consentType":"AllPrincipals","principalId":null,"resourceId":"r-graph","scope":"User.Read Files.Read.All Chat.Read"},
{"clientId":"s-3","consentType":"Principal","principalId":"u-1","resourceId":"r-graph","scope":"OnlineMeetings.Read Calendars.Read Files.ReadWrite offline_access"},
{"clientId":"s-3","consentType":"Principal","principalId":"u-2","resourceId":"r-graph","scope":"OnlineMeetings.Read Calendars.Read Files.ReadWrite offline_access"},
{"clientId":"s-3","consentType":"Principal","principalId":"u-3","resourceId":"r-graph","scope":"OnlineMeetings.Read Calendars.Read offline_access"},
{"clientId":"s-4","consentType":"Principal","principalId":"u-1","resourceId":"r-graph","scope":"Mail.ReadWrite Mail.Send offline_access"},
{"clientId":"s-6","consentType":"Principal","principalId":"u-2","resourceId":"r-graph","scope":"openid profile User.Read"},
{"clientId":"s-7","consentType":"Principal","principalId":"u-2","resourceId":"r-graph","scope":"OnlineMeetings.Read"},
{"clientId":"s-9","consentType":"Principal","principalId":"u-3","resourceId":"r-graph","scope":"Calendars.ReadWrite"},
{"clientId":"s-10","consentType":"Principal","principalId":"u-3","resourceId":"r-graph","scope":"openid profile"}]},
"/v1.0/servicePrincipals/r-graph":{"id":"r-graph","appRoles":[{"id":"role-mail","value":"Mail.Read"},{"id":"role-files","value":"Files.Read.All"},{"id":"role-sites","value":"Sites.FullControl.All"},{"id":"role-picked","value":"Sites.Selected"}]},
"/v1.0/servicePrincipals/r-graph/appRoleAssignedTo":{"value":[
{"principalId":"s-1","principalType":"ServicePrincipal","appRoleId":"role-mail"},
{"principalId":"s-1","principalType":"ServicePrincipal","appRoleId":"role-files"},
{"principalId":"s-5","principalType":"ServicePrincipal","appRoleId":"role-picked"},
{"principalId":"s-8","principalType":"ServicePrincipal","appRoleId":"role-sites"}]},
"/v1.0/users/u-1":{"id":"u-1","displayName":"Amara Diallo"},
"/v1.0/users/u-2":{"id":"u-2","displayName":"Jonas Berg"},
"/v1.0/users/u-3":{"id":"u-3","displayName":"Mei Tanaka"},
"/v1.0/policies/authorizationPolicy":{"id":"authorizationPolicy","defaultUserRolePermissions":{"permissionGrantPoliciesAssigned":["ManagePermissionGrantsForSelf.microsoft-user-default-legacy"]}}
}
'@

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'ai-app-access-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before anyone has to sign in.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$opened = $false
try {
    if ($Demo) { $script:DemoAnswers = Import-DemoAnswer; $homeTenant = 't-home' }
    else { $opened = Connect-GraphReadOnly -TenantId $TenantId; $homeTenant = (Get-MgContext).TenantId }
    $result = Get-Result -HomeTenant $homeTenant
}
finally {
    $script:DemoAnswers = $null
    if ($opened) { $null = Disconnect-MgGraph -ErrorAction SilentlyContinue }
}
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

# Counts and what to do, with no names. Those stay in the saved page.
if ($Demo) { 'Demo: this company and everything in it are made up.' }
"AI apps that can reach company data: $($result.Reach), and $($result.Mail) of them reach mail"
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
