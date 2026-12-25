#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.5.0
.GUID f25cd1cc-71cc-5a51-b7b5-09114182c419
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Microsoft365 Entra MFA Admins Security ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
Do your Microsoft 365 admins sign in safely? Finds admins with no second step, a weak one, or too many Global Administrators.

.DESCRIPTION
Admin accounts are what attackers want most. This lists everyone who holds an admin role in Entra,
and for each one, what they have set up to sign in with. It flags admins with no second step at all,
admins who can only get a text, call or email, and admins with nothing phishing-resistant, like a
passkey. It also counts the Global Administrators against Microsoft's advice. It saves a one-page
list on your PC.

It only reads. It can't change a role, a sign-in method or a policy.

The sign-in methods need Microsoft Entra ID P1 or P2. Without them it still lists the admins and
counts the Global Administrators, and says what it couldn't check.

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
./admin-sign-in.ps1 -Demo

.EXAMPLE
./admin-sign-in.ps1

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
$script:Title = 'Admin sign-in'
$script:Names = 'your admins'

# The Global Administrator role has the same ID in every tenant.
$script:GlobalAdmin = '62e90394-69f5-4237-9190-012177145e10'

# How sign-in methods are sorted. Microsoft's names for them are matched by pattern, since new ones get added.
# Phishing-resistant: passkeys and FIDO2 keys, Windows Hello for Business and platform credentials, and certificates.
$script:StrongMethods = 'passkey|fido|windowshello|platformcredential|secureenclave|x509|certificate'
# An app on the phone, or a code from an app or token.
$script:AppMethods = 'authenticator|onetimepasscode|oath'

# What this script never sees. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Whether a Conditional Access policy really asks admins for the second step. Having one set up isn''t the same as being asked for it.'
    'Roles people are eligible for in Privileged Identity Management, but haven''t switched on right now'
    'Roles in Azure subscriptions, and in admin centres with their own, like Intune, Exchange and Defender'
    'Apps that hold admin roles. They don''t sign in with a second step at all.'
    'Partners and other companies that can manage your tenant'
    'Admin accounts that several people share'
    'Whether the PCs your admins sign in from are safe'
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

# Both are read-only. The first lists the admin roles and who holds them. The second reads how each admin can sign in.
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
            "To see a sample report without it, run: ./admin-sign-in.ps1 -Demo")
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

function Get-Admin {
    # Everyone who holds an admin role right now, one entry per person, with their roles. Groups are opened one level.
    param($Unseen, $Looked)

    $people = @{}
    $apps = 0
    $roles = @(Invoke-GraphRead -Path '/v1.0/directoryRoles?$select=id,displayName,roleTemplateId' -All | Sort-Object displayName)
    $fields = '$select=id,displayName,userPrincipalName,accountEnabled,onPremisesSyncEnabled'

    foreach ($role in $roles) {
        try { $members = @(Invoke-GraphRead -Path "/v1.0/directoryRoles/$($role.id)/members?$fields" -All) }
        catch { $Unseen.Add((New-Note "Who holds $($role.displayName)" $_.Exception.Message)); continue }

        foreach ($member in $members) {
            $type = [string] $member.'@odata.type'
            $via = ''
            $found = @($member)
            if ($type -eq '#microsoft.graph.group') {
                $via = " through the group $($member.displayName)"
                try { $found = @(Invoke-GraphRead -Path "/v1.0/groups/$($member.id)/members?$fields" -All) }
                catch { $Unseen.Add((New-Note "Members of the group $($member.displayName)" $_.Exception.Message)); continue }
            }
            foreach ($one in $found) {
                $kind = [string] $one.'@odata.type'
                if ($kind -eq '#microsoft.graph.servicePrincipal') { $apps++; continue }
                if ($kind -and $kind -ne '#microsoft.graph.user') { continue }
                if (-not $people.ContainsKey($one.id)) {
                    $people[$one.id] = [pscustomobject]@{
                        Id = $one.id; Name = [string] $one.displayName; Upn = [string] $one.userPrincipalName
                        Enabled = $one.accountEnabled -ne $false; Synced = $one.onPremisesSyncEnabled -eq $true
                        Roles = [System.Collections.Generic.List[string]]::new(); Global = $false
                    }
                }
                $people[$one.id].Roles.Add("$($role.displayName)$via")
                if ($role.roleTemplateId -eq $script:GlobalAdmin) { $people[$one.id] | Add-Member -NotePropertyName Global -NotePropertyValue $true -Force }
            }
        }
    }

    $Looked.Add("$(Get-Count $roles.Count 'admin role') in use, and who holds each one right now.")
    if ($apps) { $Looked.Add("$(Get-Count $apps 'app') also $(if ($apps -eq 1) { 'holds' } else { 'hold' }) admin roles. Those are left out, since apps don't sign in with a second step.") }
    @($people.Values | Sort-Object Name, Id)
}

function Get-SignInKind {
    # Sorts what someone has set up into None, Weak (text, call or email only), App, or Strong (phishing-resistant).
    param([string[]] $Methods, [bool] $Registered)
    $all = ($Methods | Where-Object { $_ }) -join ' '
    if ($all -match $script:StrongMethods) { return 'Strong' }
    if ($all -match $script:AppMethods) { return 'App' }
    if ($Registered -or $all) { return 'Weak' }
    'None'
}

function Format-Admin {
    param($Admin, [string] $Note)
    $label = if ($Admin.Upn) { "$($Admin.Name) ($($Admin.Upn))" } else { $Admin.Name }
    New-Note $label "$(Join-Name @($Admin.Roles) 4). $Note"
}

function Format-Method {
    param([string[]] $Methods)
    $shown = @($Methods | Where-Object { $_ })
    if ($shown.Count) { "Set up: $($shown -join ', ')." } else { 'Nothing set up.' }
}

function Get-Result {
    $unseen = [System.Collections.Generic.List[object]]::new()
    $looked = [System.Collections.Generic.List[string]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()

    try { $admins = @(Get-Admin -Unseen $unseen -Looked $looked) }
    catch { throw "Couldn't list the admin roles, so there's nothing to check: $($_.Exception.Message)" }

    $on = @($admins | Where-Object Enabled)
    $off = @($admins | Where-Object { -not $_.Enabled })
    $globals = @($on | Where-Object Global)

    # How each switched-on admin can sign in. The report leaves out switched-off accounts, so those aren't asked about.
    $methods = $true
    foreach ($admin in $on) {
        if (-not $methods) { break }
        try {
            $details = Invoke-GraphRead -Path "/v1.0/reports/authenticationMethods/userRegistrationDetails/$($admin.Id)"
            $list = @($details.methodsRegistered | Where-Object { $_ })
            $admin | Add-Member -NotePropertyName Methods -NotePropertyValue $list -Force
            $admin | Add-Member -NotePropertyName Kind -NotePropertyValue (Get-SignInKind -Methods $list -Registered ($details.isMfaRegistered -eq $true)) -Force
        }
        catch {
            if ($_.Exception.Data['Status'] -eq 404) {
                # Not in the report yet, which can happen for a new account. Better to say so than to guess.
                $admin | Add-Member -NotePropertyName Kind -NotePropertyValue 'Unknown' -Force
                $unseen.Add((New-Note "How $($admin.Name) signs in" 'Entra''s sign-in methods report has nothing on this account yet. Look under the person in the Entra admin centre, then Authentication methods.'))
                continue
            }
            $methods = $false
            $unseen.Add((New-Note 'How the admins sign in' "$($_.Exception.Message). It needs Microsoft Entra ID P1 or P2, the AuditLog.Read.All permission and a role such as Reports Reader or Global Reader."))
        }
    }
    if ($methods) { $looked.Add("What each of the $(Get-Count $on.Count 'switched-on admin') has set up to sign in with, from Entra's sign-in methods report.") }

    $none = @(); $weak = @(); $app = @(); $strong = @()
    if ($methods) {
        $none = @($on | Where-Object { $_.Kind -eq 'None' })
        $weak = @($on | Where-Object { $_.Kind -eq 'Weak' })
        $app = @($on | Where-Object { $_.Kind -eq 'App' })
        $strong = @($on | Where-Object { $_.Kind -eq 'Strong' })
    }
    $synced = @($on | Where-Object Synced)

    $setUp = 'Ask them to add one today at https://aka.ms/mysecurityinfo. The Microsoft Authenticator app is a quick start, and a passkey is better.'
    $strongHow = 'Microsoft recommends phishing-resistant sign-in for admins: a passkey or FIDO2 security key, Windows Hello for Business, or certificate-based sign-in.'
    $policy = 'Once they all have one, require it with Conditional Access. Microsoft has a ready-made policy for this, for admins only.'

    $findings = @(
        if ($none.Count) {
            New-Finding -Rank 10 -Text "$(Get-Count $none.Count 'admin') $(if ($none.Count -eq 1) { 'has' } else { 'have' }) no second sign-in step set up" -Why 'A leaked password is all it takes.' -Items @(
                foreach ($admin in $none) { Format-Admin $admin (Format-Method $admin.Methods) }
            ) -Do @($setUp, 'Until then, check the sign-in logs for anything odd on these accounts.') -Link "$script:Learn/en-us/entra/identity/authentication/concept-authentication-methods" -LinkText 'The sign-in methods Entra offers'
        }
        if ($weak.Count) {
            New-Finding -Rank 20 -Text "$(Get-Count $weak.Count 'admin') can only use a text, call or email as the second step" -Why 'Better than nothing, but codes sent by text can be caught or tricked out of people.' -Items @(
                foreach ($admin in $weak) { Format-Admin $admin (Format-Method $admin.Methods) }
            ) -Do @($setUp, $strongHow) -Link "$script:Learn/en-us/entra/identity/authentication/concept-authentication-methods" -LinkText 'The sign-in methods Entra offers'
        }
        if ($methods -and ($app.Count -or $weak.Count -or $none.Count)) {
            $without = $app.Count + $weak.Count + $none.Count
            New-Finding -Rank 30 -Text "$(Get-Count $without 'admin') $(if ($without -eq 1) { 'has' } else { 'have' }) no phishing-resistant way to sign in" -Why 'A fake sign-in page can still pass on an app approval or a code.' -Items @(
                foreach ($admin in $app) { Format-Admin $admin (Format-Method $admin.Methods) }
                if ($weak.Count + $none.Count) { New-Note 'Also' "the $(Get-Count ($weak.Count + $none.Count) 'admin') in the lines above." }
            ) -Do @($strongHow, $policy) -Link "$script:Learn/en-us/entra/identity/conditional-access/policy-admin-phish-resistant-mfa" -LinkText 'Require phishing-resistant sign-in for admins'
        }
        if ($globals.Count -ge 5) {
            New-Finding -Rank 40 -Text "$($globals.Count) people are Global Administrators" -Why 'Microsoft recommends fewer than five.' -Items @(
                foreach ($admin in $globals) { Format-Admin $admin '' }
            ) -Do @(
                'Give each person the smallest role that covers their job, like User Administrator or Intune Administrator, and take Global Administrator off.'
                'Keep two emergency access accounts as Global Administrators, as Microsoft recommends, kept apart from anyone''s daily account.'
            ) -Link "$script:Learn/en-us/entra/identity/role-based-access-control/best-practices" -LinkText 'Best practice for admin roles'
        }
        elseif ($globals.Count -eq 1) {
            New-Finding -Rank 40 -Text 'Only 1 person is a Global Administrator' -Why 'If that account gets locked out, nobody can fix it.' -Items @(
                foreach ($admin in $globals) { Format-Admin $admin '' }
            ) -Do @(
                'Microsoft recommends two emergency access accounts with Global Administrator, made in the cloud, kept safe and used only when everything else fails.'
            ) -Link "$script:Learn/en-us/entra/identity/role-based-access-control/security-emergency-access" -LinkText 'Emergency access accounts'
        }
        if ($synced.Count) {
            New-Finding -Rank 50 -Text "$(Get-Count $synced.Count 'admin account') $(if ($synced.Count -eq 1) { 'comes' } else { 'come' }) from your on-site Active Directory" -Why 'If the on-site servers are broken into, these admins go with them.' -Items @(
                foreach ($admin in $synced) { Format-Admin $admin 'Synced from Active Directory.' }
            ) -Do @(
                'Microsoft recommends cloud-only accounts for Entra admin roles. Make one for each admin and move the roles over.'
            ) -Link "$script:Learn/en-us/entra/identity/role-based-access-control/best-practices" -LinkText 'Best practice for admin roles'
        }
        if ($off.Count) {
            New-Finding -Rank 60 -Text "$(Get-Count $off.Count 'switched-off account') still $(if ($off.Count -eq 1) { 'holds' } else { 'hold' }) admin roles" -Why 'Nobody can sign in to them now, but switching one back on brings the role back too.' -Items @(
                foreach ($admin in $off) { Format-Admin $admin 'Switched off.' }
            ) -Do @(
                'Take the roles off, under Roles and admins in the Entra admin centre.'
            ) -Link "$script:Learn/en-us/entra/identity/role-based-access-control/manage-roles-portal" -LinkText 'Assign and remove admin roles'
        }
    )

    if ($strong.Count) { $fine.Add("$(Get-Count $strong.Count 'admin') $(if ($strong.Count -eq 1) { 'has' } else { 'have' }) a phishing-resistant way to sign in.") }
    if ($globals.Count -ge 2 -and $globals.Count -lt 5) { $fine.Add("$($globals.Count) Global Administrators, within Microsoft's advice of fewer than five.") }
    if ($on.Count -and -not $synced.Count) { $fine.Add('Every admin account was made in the cloud, not synced from Active Directory.') }

    @{ Findings = $findings; Fine = $fine; Unseen = $unseen; Looked = $looked; Admins = $on.Count; Methods = $methods; None = $none.Count; Strong = $strong.Count; Globals = $globals.Count }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Result.Methods -and $Result.Admins -gt 0) {
        "$($Result.Strong) of $(Get-Count $Result.Admins 'admin') $(if ($Result.Strong -eq 1) { 'has' } else { 'have' }) a phishing-resistant way to sign in"
        'Worst first. Click a line for who, what they have set up, and what to do.'
    }
    elseif ($Findings.Count -gt 0) {
        "$(Get-Count $Result.Admins 'admin') found, but how they sign in couldn't be checked"
        'Click a line for more, and see what couldn''t be checked.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing found yet, but some checks didn't work" } else { 'No admins found to check' }
        "That's only the roles in Entra. Have a look at what this tool never checks."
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
"/v1.0/directoryRoles":{"value":[
{"id":"r-ga","displayName":"Global Administrator","roleTemplateId":"62e90394-69f5-4237-9190-012177145e10"},
{"id":"r-ua","displayName":"User Administrator","roleTemplateId":"fe930be7-5e62-47db-91af-98c3a49a38b1"},
{"id":"r-ia","displayName":"Intune Administrator","roleTemplateId":"3a2c62db-5318-420d-8d74-23affee5d9d5"}]},
"/v1.0/directoryRoles/r-ga/members":{"value":[
{"@odata.type":"#microsoft.graph.user","id":"u-1","displayName":"Hana Sato","userPrincipalName":"hana.sato@contoso.com","accountEnabled":true,"onPremisesSyncEnabled":null},
{"@odata.type":"#microsoft.graph.user","id":"u-2","displayName":"Break Glass 1","userPrincipalName":"bg1@contoso.onmicrosoft.com","accountEnabled":true,"onPremisesSyncEnabled":null},
{"@odata.type":"#microsoft.graph.user","id":"u-3","displayName":"Marco Rossi","userPrincipalName":"marco.rossi@contoso.com","accountEnabled":true,"onPremisesSyncEnabled":true}]},
"/v1.0/directoryRoles/r-ua/members":{"value":[
{"@odata.type":"#microsoft.graph.user","id":"u-4","displayName":"Nora Field","userPrincipalName":"nora.field@contoso.com","accountEnabled":true,"onPremisesSyncEnabled":null},
{"@odata.type":"#microsoft.graph.group","id":"g-1","displayName":"Helpdesk Admins"}]},
"/v1.0/directoryRoles/r-ia/members":{"value":[
{"@odata.type":"#microsoft.graph.user","id":"u-6","displayName":"Old Contractor","userPrincipalName":"contractor@contoso.com","accountEnabled":false,"onPremisesSyncEnabled":null},
{"@odata.type":"#microsoft.graph.servicePrincipal","id":"s-1","displayName":"Device Sync App"}]},
"/v1.0/groups/g-1/members":{"value":[
{"@odata.type":"#microsoft.graph.user","id":"u-5","displayName":"Sipho Dlamini","userPrincipalName":"sipho.dlamini@contoso.com","accountEnabled":true,"onPremisesSyncEnabled":null}]},
"/v1.0/reports/authenticationMethods/userRegistrationDetails/u-1":{"id":"u-1","isMfaRegistered":true,"methodsRegistered":["microsoftAuthenticatorPush","passKeyDeviceBound"]},
"/v1.0/reports/authenticationMethods/userRegistrationDetails/u-2":{"id":"u-2","isMfaRegistered":true,"methodsRegistered":["passKeyDeviceBound"]},
"/v1.0/reports/authenticationMethods/userRegistrationDetails/u-3":{"id":"u-3","isMfaRegistered":true,"methodsRegistered":["mobilePhone"]},
"/v1.0/reports/authenticationMethods/userRegistrationDetails/u-4":{"id":"u-4","isMfaRegistered":true,"methodsRegistered":["microsoftAuthenticatorPush","softwareOneTimePasscode"]},
"/v1.0/reports/authenticationMethods/userRegistrationDetails/u-5":{"id":"u-5","isMfaRegistered":false,"methodsRegistered":[]}
}
'@

# ---- Run it ----

$now = (Get-Date).ToUniversalTime()
if (-not $OutFile) { $OutFile = 'admin-sign-in-{0}.html' -f $now.ToLocalTime().ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before anyone has to sign in.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$opened = $false
try {
    if ($Demo) { $script:DemoAnswers = Import-DemoAnswer }
    else { $opened = Connect-GraphReadOnly -TenantId $TenantId }
    $result = Get-Result
}
finally {
    $script:DemoAnswers = $null
    if ($opened) { $null = Disconnect-MgGraph -ErrorAction SilentlyContinue }
}
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

# Counts and what to do, with no names. Those stay in the saved page.
if ($Demo) { 'Demo: this company and everything in it are made up.' }
"Admins: $($result.Admins), and $($result.Globals) of them Global Administrators"
if ($result.Methods) { "With no second step: $($result.None). With a phishing-resistant one: $($result.Strong)" } else { 'How they sign in: couldn''t be checked' }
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
