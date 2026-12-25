#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.6.0
.GUID 7033f337-bf46-5815-9e01-679b0ebe4784
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Microsoft365 Entra Offboarding Leaver ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
Someone is leaving. This lists what to sort out before you disable their Microsoft 365 account.

.DESCRIPTION
It reads one person's groups, Teams, apps, admin roles, reports and devices, and saves a one-page
to-do list on your PC. It only reads. It can't disable the account or change anything.

On screen you get counts only, with no names from your tenant. The names are in the saved page.
So if an AI helper runs this for you, it sees the counts, unless you let it open the page.

.PARAMETER User
The person's sign-in name, for example sam.okafor@contoso.com.

.PARAMETER Demo
Runs on a made-up person. No sign-in, and nothing is sent anywhere.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER TenantId
Which tenant to sign in to, if your account can reach more than one.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects, names included.

.EXAMPLE
./leaver-check.ps1 -Demo

.EXAMPLE
./leaver-check.ps1 -User sam.okafor@contoso.com

.LINK
https://kumimo.dev
#>
[CmdletBinding(DefaultParameterSetName = 'Real')]
param(
    [Parameter(Mandatory, Position = 0, ParameterSetName = 'Real')] [ValidateNotNullOrEmpty()] [string] $User,
    [Parameter(Mandatory, ParameterSetName = 'Demo')] [switch] $Demo,
    [Parameter(ParameterSetName = 'Real')] [string] $TenantId,
    [string] $OutFile,
    [switch] $Force,
    [switch] $PassThru
)

# When this holds a set of made-up answers, nothing is sent to Microsoft at all.
$script:DemoAnswers = $null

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

# The two permissions the check asks for. Both are read-only.
# Directory.Read.All is what Microsoft asks for to list the apps someone gave access to,
# and it already covers users, groups, apps and roles, so there is no need to ask for more.
$script:GraphScopes = @(
    'Directory.Read.All'
    'DeviceManagementManagedDevices.Read.All'
)

function Connect-GraphReadOnly {
    # Signs in if needed. Returns $true when we opened the session, so we know to close it.
    [CmdletBinding()]
    [OutputType([bool])]
    param([string] $TenantId)

    if (-not (Get-Command -Name 'Invoke-MgGraphRequest' -ErrorAction SilentlyContinue)) {
        throw ("This needs Microsoft's sign-in module. Install it with: " +
            "Install-Module Microsoft.Graph.Authentication -Scope CurrentUser. " +
            "To see a sample report without it, run: ./leaver-check.ps1 -Demo")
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

function New-Finding {
    # One line in the report.
    param(
        [Parameter(Mandatory)]
        [ValidateSet('NeedsSomeone', 'KeepsRunning', 'StopsWorking', 'CouldntCheck')]
        [string] $Section,

        [Parameter(Mandatory)] [string] $Kind,
        [Parameter(Mandatory)] [string] $Title,
        [string] $Detail,
        [string] $ToDo,
        [string] $Badge,
        [string] $LearnMore,

        # The line in the to-do list at the top: what to do, and why in a few words.
        [string] $Step,
        [string] $Why,

        # Used in place of Step when there are a lot of the same kind. {0} is the number.
        [string] $StepForMany,

        # Lower comes first within a section.
        [int] $Order = 50
    )

    [pscustomobject]@{
        Section     = $Section
        Kind        = $Kind
        Title       = $Title
        Detail      = $Detail
        ToDo        = $ToDo
        Badge       = $Badge
        LearnMore   = $LearnMore
        Step        = $Step
        Why         = $Why
        StepForMany = $StepForMany
        Order       = $Order
    }
}

function New-Unchecked {
    # Something we tried to read and couldn't. Saying so matters more than a tidy report.
    param([string] $Kind, [string] $Title, $Problem, [string] $ToDo)

    $reason = $Problem.Exception.Message
    New-Finding -Section CouldntCheck -Kind $Kind -Title $Title -Order 10 -ToDo $ToDo `
        -Detail ('Reason: {0}.' -f $reason.TrimEnd('.'))
}

function Get-Name {
    # Graph hands back only an id when we aren't allowed to read something.
    param($Object)
    if ($Object.displayName) { return [string] $Object.displayName }
    'Unnamed ({0})' -f $Object.id
}

function Get-Count {
    # "1 device", "3 devices"
    param([int] $Number, [string] $One, [string] $Many = "${One}s")
    if ($Number -eq 1) { "1 $One" } else { "$Number $Many" }
}

function Join-Name {
    # "A", "A and B", "A, B and C", and "A, B, C and 4 more" once it gets long.
    param([string[]] $Name, [int] $Max = 5)
    $list = @($Name | Where-Object { $_ })
    if ($list.Count -eq 0) { return '' }
    if ($list.Count -eq 1) { return $list[0] }
    if ($list.Count -gt $Max) {
        return '{0} and {1} more' -f (($list | Select-Object -First $Max) -join ', '), ($list.Count - $Max)
    }
    '{0} and {1}' -f (($list | Select-Object -SkipLast 1) -join ', '), $list[-1]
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

function Get-OtherOwner {
    <#
    Who else owns this group or app, leaving out the leaver and anyone already disabled.
    A disabled co-owner looks fine in the admin centre but can't actually do anything.
    #>
    param([string] $Path, $Check)

    foreach ($owner in Invoke-GraphRead -Path $Path -All) {
        if ($owner.id -eq $Check.Person.id) { continue }
        if ($owner.'@odata.type' -and $owner.'@odata.type' -ne '#microsoft.graph.user') { continue }

        $enabled = $owner.accountEnabled
        if ($null -eq $enabled) {
            if (-not $Check.Accounts.ContainsKey($owner.id)) {
                $Check.Accounts[$owner.id] = Invoke-GraphRead -Path "/v1.0/users/$($owner.id)?`$select=id,displayName,accountEnabled"
            }
            $enabled = $Check.Accounts[$owner.id].accountEnabled
        }

        [pscustomobject]@{ Name = Get-Name $owner; Enabled = [bool] $enabled }
    }
}

# ---- The checks ----

function Find-Group {
    # Groups and Teams that would be left with nobody in charge.
    param($Check)

    $learn = 'https://learn.microsoft.com/en-us/microsoft-365/admin/create-groups/ownerless-groups-teams'
    $groups = @($Check.Owned | Where-Object { $_.'@odata.type' -eq '#microsoft.graph.group' })
    $stuck = 0

    foreach ($group in $groups) {
        try {
            $details = Invoke-GraphRead -Path "/v1.0/groups/$($group.id)?`$select=id,displayName,groupTypes,resourceProvisioningOptions"
            $kind = if ($details.resourceProvisioningOptions -contains 'Team') { 'Team' } else { 'Group' }

            $others = @(Get-OtherOwner -Check $Check -Path "/v1.0/groups/$($group.id)/owners?`$select=id,displayName,accountEnabled")
            if (@($others | Where-Object Enabled).Count -gt 0) { continue }

            $stuck++
            $detail = if ($others.Count -gt 0) {
                $why = 'every other owner is already disabled'
                if ($others.Count -eq 1) { 'The only other owner, {0}, is already disabled.' -f $others[0].Name }
                else { 'The other owners, {0}, are all disabled already.' -f (Join-Name $others.Name) }
            }
            else {
                $why = 'they are the only owner'
                'They are the only owner. Without one, only an admin can add members or change its settings.'
            }
            New-Finding -Section NeedsSomeone -Kind $kind -Title (Get-Name $details) -Detail $detail `
                -ToDo 'Add another owner before you disable the account.' -LearnMore $learn -Order 20 `
                -Step "Add an owner to the $(if ($kind -eq 'Team') { 'Team' } else { 'group' }) $(Get-Name $details)" -Why $why `
                -StepForMany 'Add an owner to {0} groups and Teams'
        }
        catch {
            New-Unchecked -Kind 'Group' -Title ('Who else owns {0}' -f (Get-Name $group)) -Problem $_ `
                -ToDo 'Look at its owners in the Microsoft 365 admin centre.'
        }
    }

    $Check.Looked.Add([pscustomobject]@{
            What = 'Groups and Teams they own'; Found = $groups.Count; Note = "$stuck with no other working owner"
        })
}

function Find-App {
    # Apps they registered or own. These don't sign in as the person, so disabling the
    # person doesn't stop them: they run until their secret or certificate ends.
    param($Check)

    $learnOwner = 'https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/overview-assign-app-owners'
    $learnRun = 'https://learn.microsoft.com/en-us/entra/identity-platform/v2-oauth2-client-creds-grant-flow'

    $apps = @($Check.Owned | Where-Object { $_.'@odata.type' -eq '#microsoft.graph.application' })
    $live = 0

    foreach ($app in $apps) {
        try {
            $details = Invoke-GraphRead -Path "/v1.0/applications/$($app.id)?`$select=id,appId,displayName,passwordCredentials,keyCredentials"
            $name = Get-Name $details

            $keys = @(
                foreach ($secret in $details.passwordCredentials) {
                    [pscustomobject]@{ Type = 'secret'; Ends = ConvertTo-UtcDate $secret.endDateTime }
                }
                foreach ($certificate in $details.keyCredentials) {
                    [pscustomobject]@{ Type = 'certificate'; Ends = ConvertTo-UtcDate $certificate.endDateTime }
                }
            )
            # No end date means it doesn't end, so it counts as working.
            $working = @($keys | Where-Object { -not $_.Ends -or $_.Ends -gt $Check.Now })

            if ($working.Count -gt 0) {
                $live++
                $dated = @($working | Where-Object Ends | Sort-Object Ends)
                if ($dated.Count -lt $working.Count) {
                    $when = 'It has a {0} with no end date.' -f @($working | Where-Object { -not $_.Ends })[0].Type
                    $order = 40
                }
                else {
                    $last = $dated[-1]
                    $days = [int] [math]::Floor(($last.Ends - $Check.Now).TotalDays)
                    $when = 'Its {0} works until {1}, {2} from now.' -f $last.Type, (Format-Day $last.Ends), (Get-Count $days 'day')
                    $order = 20
                }
                New-Finding -Section KeepsRunning -Kind 'App' -Title $name -Order $order -LearnMore $learnRun `
                    -Detail $when `
                    -ToDo 'Find out what uses it. If you keep it, replace the secret or certificate, as the leaver may have a copy.'
            }

            $others = @(Get-OtherOwner -Check $Check -Path "/v1.0/applications/$($app.id)/owners")
            if (@($others | Where-Object Enabled).Count -eq 0) {
                $state = if ($working.Count -gt 0) { 'and it still has a working secret or certificate' }
                elseif ($keys.Count -gt 0) { 'though every secret and certificate on it has run out' }
                else { 'and it has no secret or certificate' }
                $todo = if ($working.Count -gt 0) { 'Give it a new owner, two if you can.' }
                else { 'Check if anyone needs it. If not, it is a good one to retire.' }
                New-Finding -Section NeedsSomeone -Kind 'App' -Title $name -Order $(if ($working.Count) { 15 } else { 40 }) `
                    -Detail "No other person with a working account owns it, $state." -ToDo $todo -LearnMore $learnOwner `
                    -Step $(if ($working.Count) { "Find a new owner for the app $name" } else { "Decide if the app $name can go" }) `
                    -Why $(if ($working.Count) { 'it keeps running with nobody in charge' } elseif ($keys.Count) { 'its secrets have all run out' } else { 'nobody else owns it' }) `
                    -StepForMany $(if ($working.Count) { 'Find a new owner for {0} apps' } else { 'Decide if {0} unused apps can go' })
            }
        }
        catch {
            New-Unchecked -Kind 'App' -Title ('The app {0}' -f (Get-Name $app)) -Problem $_ `
                -ToDo 'Look at it under App registrations in the Entra admin centre.'
        }
    }

    # Enterprise apps are the copy of an app that lives in this tenant. Skip the ones already covered above.
    $enterprise = @($Check.Owned | Where-Object {
            $_.'@odata.type' -eq '#microsoft.graph.servicePrincipal' -and (-not $_.appId -or @($apps.appId) -notcontains $_.appId)
        })
    foreach ($app in $enterprise) {
        try {
            $others = @(Get-OtherOwner -Check $Check -Path "/v1.0/servicePrincipals/$($app.id)/owners")
            if (@($others | Where-Object Enabled).Count -eq 0) {
                New-Finding -Section NeedsSomeone -Kind 'Enterprise app' -Title (Get-Name $app) -Order 25 -LearnMore $learnOwner `
                    -Detail 'No other person with a working account looks after its sign-in and who can use it.' `
                    -ToDo 'Give it a new owner, two if you can.' `
                    -Step "Find a new owner for the enterprise app $(Get-Name $app)" -Why 'nobody else looks after its sign-in' `
                    -StepForMany 'Find a new owner for {0} enterprise apps'
            }
        }
        catch {
            New-Unchecked -Kind 'Enterprise app' -Title ('Who else owns {0}' -f (Get-Name $app)) -Problem $_ `
                -ToDo 'Look under Enterprise applications in the Entra admin centre.'
        }
    }

    $Check.Looked.Add([pscustomobject]@{
            What = 'Apps they own'; Found = $apps.Count + $enterprise.Count; Note = "$live with a working secret or certificate"
        })
}

# What the common permissions mean in plain words. Anything not listed is shown as it is.
$script:PlainScopes = @{
    'Mail.Read'            = 'read their email'
    'Mail.ReadWrite'       = 'read and change their email'
    'Mail.Send'            = 'send email as them'
    'Calendars.Read'       = 'read their calendar'
    'Calendars.ReadWrite'  = 'change their calendar'
    'Files.Read'           = 'read their files'
    'Files.Read.All'       = 'read every file they can open'
    'Files.ReadWrite'      = 'change their files'
    'Files.ReadWrite.All'  = 'change every file they can open'
    'Sites.Read.All'       = 'read the SharePoint sites they can open'
    'Sites.ReadWrite.All'  = 'change the SharePoint sites they can open'
    'Chat.Read'            = 'read their Teams chats'
    'Contacts.Read'        = 'read their contacts'
    'OnlineMeetings.Read'  = 'read their meetings'
}

# Just signing in and staying signed in, which tells nobody anything useful.
$script:QuietScopes = 'openid', 'profile', 'email', 'offline_access', 'User.Read'

function Find-AppAccess {
    # Apps the person said yes to, which act through the person's own sign-in.
    param($Check)

    $learn = 'https://learn.microsoft.com/en-us/entra/identity/users/users-revoke-access'
    $grants = @(Invoke-GraphRead -Path "/v1.0/users/$($Check.Person.id)/oauth2PermissionGrants" -All)
    $apps = @($grants | Group-Object -Property clientId)
    $known = $script:KnownTools
    $helpers = 0

    foreach ($app in $apps) {
        try {
            $details = Invoke-GraphRead -Path "/v1.0/servicePrincipals/$($app.Name)?`$select=id,displayName"
            $name = Get-Name $details

            $badge = ''
            if ($name -match "(?i)\b($(($known.AI | ForEach-Object { [regex]::Escape($_) }) -join '|'))\b") { $badge = 'Looks like AI' }
            elseif ($name -match "(?i)\b($(($known.Automation | ForEach-Object { [regex]::Escape($_) }) -join '|'))\b") { $badge = 'Looks like automation' }
            if ($badge) { $helpers++ }

            $scopes = @($app.Group.scope -split '\s+' | Where-Object { $_ -and $script:QuietScopes -notcontains $_ } | Sort-Object -Unique)
            $can = Join-Name @($scopes | ForEach-Object { if ($script:PlainScopes[$_]) { $script:PlainScopes[$_] } else { $_ } })
            $detail = if ($can) { "It can $can, through their sign-in." } else { 'It only uses their sign-in to know who they are.' }

            New-Finding -Section StopsWorking -Kind 'Connected app' -Title $name -Detail $detail -Badge $badge -LearnMore $learn `
                -ToDo $(if ($badge) { 'Ask if the team relies on it. If the account stays open for a handover, this stays on too.' } else { '' }) `
                -Order $(if ($badge) { 10 } elseif ($can) { 30 } else { 60 })
        }
        catch {
            New-Unchecked -Kind 'Connected app' -Title "An app they gave access to ($($app.Name))" -Problem $_ `
                -ToDo 'Look under Enterprise applications in the Entra admin centre.'
        }
    }

    $Check.Looked.Add([pscustomobject]@{
            What = 'Apps they gave access to'; Found = $apps.Count; Note = "$helpers that look like AI or automation"
        })
}

function Find-Role {
    # Admin roles, and whether anyone else could step in.
    param($Check)

    $learn = 'https://learn.microsoft.com/en-us/entra/identity/role-based-access-control/best-practices'
    $roles = @(Invoke-GraphRead -Path "/v1.0/users/$($Check.Person.id)/memberOf" -All |
            Where-Object { $_.'@odata.type' -eq '#microsoft.graph.directoryRole' })
    $alone = 0

    foreach ($role in $roles) {
        try {
            $members = @(Invoke-GraphRead -Path "/v1.0/directoryRoles/$($role.id)/members?`$select=id,displayName,accountEnabled" -All |
                    Where-Object { $_.id -ne $Check.Person.id })
            $people = @($members | Where-Object { $_.'@odata.type' -eq '#microsoft.graph.user' -and $_.accountEnabled -ne $false })
            $groups = @($members | Where-Object { $_.'@odata.type' -eq '#microsoft.graph.group' })

            if ($people.Count -eq 0 -and $groups.Count -eq 0) {
                $alone++
                New-Finding -Section NeedsSomeone -Kind 'Admin role' -Title (Get-Name $role) -Order 10 -LearnMore $learn `
                    -Detail 'Nobody else with a working account holds this role right now.' `
                    -ToDo 'Give it to someone else first, or check that a stand-by admin can cover it.' `
                    -Step "Give the $(Get-Name $role) role to someone else" -Why 'nobody else has it' `
                    -StepForMany 'Give {0} admin roles to someone else'
            }
            else {
                $who = if ($people.Count -gt 0) { '{0} also {1} it.' -f (Get-Count $people.Count 'other person' 'other people'), $(if ($people.Count -eq 1) { 'holds' } else { 'hold' }) }
                else { 'It is also given out through {0}.' -f (Join-Name @($groups | ForEach-Object { Get-Name $_ })) }
                New-Finding -Section StopsWorking -Kind 'Admin role' -Title (Get-Name $role) -Order 20 -LearnMore $learn `
                    -Detail $who -ToDo 'Take the role off the account as part of the leaver steps.'
            }
        }
        catch {
            New-Unchecked -Kind 'Admin role' -Title ('Who else is {0}' -f (Get-Name $role)) -Problem $_ `
                -ToDo 'Look under Roles and administrators in the Entra admin centre.'
        }
    }

    $Check.Looked.Add([pscustomobject]@{
            What = 'Admin roles they hold now'; Found = $roles.Count; Note = "$alone held by nobody else"
        })
}

function Find-Report {
    # People who would be left with a manager who is gone.
    param($Check)

    $people = @(Invoke-GraphRead -Path "/v1.0/users/$($Check.Person.id)/directReports?`$select=id,displayName" -All |
            Where-Object { -not $_.'@odata.type' -or $_.'@odata.type' -eq '#microsoft.graph.user' })

    if ($people.Count -gt 0) {
        New-Finding -Section NeedsSomeone -Kind 'People' -Order 30 `
            -Title ('{0} {1} to them' -f (Get-Count $people.Count 'person' 'people'), $(if ($people.Count -eq 1) { 'reports' } else { 'report' })) `
            -Detail ('{0}. Anything that goes to their manager for approval may still go to the leaver.' -f (Join-Name @($people | ForEach-Object { Get-Name $_ }))) `
            -ToDo 'Set their new manager in Entra.' `
            -Step ('Set a new manager for {0}' -f (Get-Count $people.Count 'person' 'people')) -Why 'approvals may still go to the leaver' `
            -LearnMore 'https://learn.microsoft.com/en-us/graph/api/user-list-directreports'
    }

    $Check.Looked.Add([pscustomobject]@{ What = 'People who report to them'; Found = $people.Count; Note = '' })
}

function Find-Device {
    # Kit to get back, and personal phones that still hold work data.
    param($Check)

    $learn = 'https://learn.microsoft.com/en-us/intune/device-management/actions/retire'
    $id = $Check.Person.id
    $managed = @()

    try {
        $managed = @(Invoke-GraphRead -Path "/v1.0/users/$id/managedDevices?`$select=id,deviceName,operatingSystem,managedDeviceOwnerType,lastSyncDateTime,azureADDeviceId" -All)
    }
    catch {
        New-Unchecked -Kind 'Device' -Title 'Devices in Intune' -Problem $_ `
            -ToDo 'This needs an Intune licence and an account that can read Intune. The Entra list was still checked.'
    }

    foreach ($device in $managed) {
        $seen = ConvertTo-UtcDate $device.lastSyncDateTime
        $detail = if ($seen -and $seen.Year -gt 2000) { '{0}, last checked in {1}.' -f $device.operatingSystem, (Format-Day $seen) } else { "$($device.operatingSystem)." }

        if ($device.managedDeviceOwnerType -eq 'personal') {
            $todo = 'It is their own, so use Retire. That takes work data off and leaves personal things alone.'
            if ($device.operatingSystem -eq 'Windows') { $todo += ' Check it has a local admin account first, as a work sign-in can stop working on it.' }
            New-Finding -Section NeedsSomeone -Kind 'Personal device' -Title $device.deviceName -Detail $detail -Order 37 -LearnMore $learn -ToDo $todo `
                -Step "Take work data off $($device.deviceName)" -Why 'it is their own device' -StepForMany 'Take work data off {0} personal devices'
        }
        else {
            New-Finding -Section NeedsSomeone -Kind 'Company device' -Title $device.deviceName -Detail $detail -Order 35 -LearnMore $learn `
                -ToDo 'Get it back, then wipe it or hand it to the next person.' `
                -Step "Get $($device.deviceName) back" -Why "company $($device.operatingSystem) device" -StepForMany 'Get {0} company devices back'
        }
    }

    # Entra also lists devices that were never managed in Intune.
    $seenIds = @($managed.azureADDeviceId)
    $owned = @(Invoke-GraphRead -Path "/v1.0/users/$id/ownedDevices" -All | Where-Object { $_.deviceId -and $seenIds -notcontains $_.deviceId })
    foreach ($device in $owned) {
        New-Finding -Section NeedsSomeone -Kind 'Device' -Title (Get-Name $device) -Order 38 `
            -Detail ('{0}, known to Entra but not found in Intune.' -f $device.operatingSystem) `
            -ToDo 'Ask whose it is, then disable or remove it in Entra.' `
            -Step "Find out whose $(Get-Name $device) is" -Why 'it has signed in to work but nobody manages it' -StepForMany 'Find out whose {0} other devices are' `
            -LearnMore 'https://learn.microsoft.com/en-us/entra/identity/devices/manage-device-identities'
    }

    $Check.Looked.Add([pscustomobject]@{
            What = 'Devices'; Found = $managed.Count + $owned.Count; Note = "$($managed.Count) managed in Intune"
        })
}

# ---- The page ----

# Things this version never looks at. They are always in the report, so nobody
# reads a short page as an all-clear.
$script:NotCovered = @(
    'Their OneDrive files, and the mail in their mailbox'
    'Mailbox rules, forwarding, and shared mailboxes they can open'
    'Power Automate flows and Power Apps they built'
    'Admin roles they can switch on when needed (PIM), or hold through a group'
    'Distribution lists, and groups that sync from an on-site server'
    'Apps that sign in with a federated credential in place of a secret'
    'Anything outside Microsoft 365, like a domain name or a card on a subscription'
)

function ConvertTo-ReportHtml {
    # One page, no scripts, nothing loaded from anywhere else.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] $Person,
        [AllowEmptyCollection()] [object[]] $Finding = @(),
        [AllowEmptyCollection()] [object[]] $Looked = @(),
        [Parameter(Mandatory)] [datetime] $Now,
        [switch] $Demo
    )

    # Every value from the tenant goes through here before it reaches the page.
    function Protect([string] $Text) { [System.Net.WebUtility]::HtmlEncode($Text) }

    # One finding, spelled out. Used inside the lines that open when clicked.
    function Format-Finding($Item, [switch] $WithTitle) {
        if ($WithTitle) {
            $badge = if ($Item.Badge) { " <span class=""badge"">$(Protect $Item.Badge)</span>" } else { '' }
            "<h3>$(Protect $Item.Title)$badge <span class=""kind"">$(Protect $Item.Kind)</span></h3>"
        }
        if ($Item.Detail) { "<p>$(Protect $Item.Detail)</p>" }
        if ($Item.ToDo) { "<p>$(Protect $Item.ToDo)</p>" }
        if ($Item.LearnMore) { "<p><a href=""$(Protect $Item.LearnMore)"" rel=""noreferrer"">Microsoft's page on this</a></p>" }
    }

    $needs = @($Finding | Where-Object Section -EQ 'NeedsSomeone')
    $runs = @($Finding | Where-Object Section -EQ 'KeepsRunning')
    $stops = @($Finding | Where-Object Section -EQ 'StopsWorking')
    $failed = @($Finding | Where-Object Section -EQ 'CouldntCheck')
    $name = Protect $Person.displayName

    # The to-do list. Four or more of the same kind share one line, so it stays short in a big tenant.
    $steps = @(
        foreach ($group in $needs | Group-Object -Property { if ($_.StepForMany) { $_.StepForMany } else { $_.Step } }) {
            if ($group.Count -gt 3) {
                [pscustomobject]@{
                    Text  = $group.Name -f $group.Count
                    Why   = Join-Name @($group.Group.Title) -Max 3
                    Items = $group.Group
                    Order = $group.Group[0].Order
                }
            }
            else {
                foreach ($item in $group.Group) {
                    [pscustomobject]@{ Text = $item.Step; Why = $item.Why; Items = @($item); Order = $item.Order }
                }
            }
        }
    ) | Sort-Object -Property Order, Text
    $steps = @($steps)

    if ($steps.Count -gt 0) {
        $headline = "$name is leaving: $(Get-Count $steps.Count 'thing') to do first"
        $purpose = 'Do these before you disable the account, so nothing breaks or gets forgotten. Click a line for more.'
    }
    elseif ($failed.Count -gt 0) {
        $headline = "${name}: nothing to hand over found yet, but some checks didn't work"
        $purpose = 'Use this before you disable the account. Look at what it could not check first.'
    }
    else {
        $headline = "${name}: nothing found to hand over"
        $purpose = 'Use this before you disable the account. First have a look at what this tool never checks.'
    }

    $page = [System.Text.StringBuilder]::new()
    $add = { param($Line) $null = $page.AppendLine($Line) }

    & $add '<!DOCTYPE html>'
    & $add '<html lang="en-GB"><head><meta charset="utf-8">'
    & $add '<meta name="viewport" content="width=device-width, initial-scale=1">'
    & $add '<meta name="robots" content="noindex">'
    & $add "<title>Leaver check: $name</title>"
    & $add "<style>$script:ReportStyle</style></head><body><main>"

    # The first screen: what this is, what to do, and what it could not see.
    if ($Demo) { & $add '<p class="demo">Demo. Sam and everything here are made up.</p>' }
    & $add "<h1>$headline</h1><p class=""purpose"">$purpose</p>"
    if ($Person.accountEnabled -eq $false) { & $add '<p class="alert">This account is already disabled, so some of this may have happened already.</p>' }
    if ($failed.Count -gt 0) {
        & $add "<p class=""alert""><a href=""#unchecked"">$(Get-Count $failed.Count 'thing') couldn't be checked</a>, so this list may be missing something.</p>"
    }

    if ($steps.Count -gt 0) {
        & $add '<ol class="steps">'
        foreach ($step in $steps) {
            & $add "<li><details><summary><b>$(Protect $step.Text)</b> <span>$(Protect $step.Why)</span></summary><div class=""more"">"
            foreach ($item in $step.Items) { & $add ((Format-Finding $item -WithTitle:($step.Items.Count -gt 1)) -join "`n") }
            & $add '</div></details></li>'
        }
        & $add '</ol>'
    }

    # Everything else stays shut until someone wants it. The counts still show.
    & $add '<div class="rest">'
    $folded = @(
        @{ Id = 'runs'; One = 'thing keeps running after they go'; Many = 'things keep running after they go'; Items = $runs; Hint = "These sign in as themselves, so disabling the person doesn't touch them." }
        @{ Id = 'stops'; One = 'thing stops when you disable the account'; Many = 'things stop when you disable the account'; Items = $stops; Hint = 'Access already handed out can last about an hour more.' }
    )
    foreach ($section in $folded) {
        $label = if ($section.Items.Count -eq 1) { $section.One } else { $section.Many }
        & $add "<details><summary><b>$($section.Items.Count)</b> $label</summary><div class=""more"" id=""$($section.Id)"">"
        if ($section.Items.Count -gt 0) { & $add "<p>$($section.Hint)</p>" } else { & $add '<p>Nothing found.</p>' }
        foreach ($item in $section.Items) { & $add ((Format-Finding $item -WithTitle) -join "`n") }
        & $add '</div></details>'
    }

    & $add "<details><summary><b>$($failed.Count)</b> $(if ($failed.Count -eq 1) { 'thing' } else { 'things' }) couldn't be checked, and $($script:NotCovered.Count) more this tool never looks at</summary><div class=""more"" id=""unchecked"">"
    foreach ($item in $failed) { & $add ((Format-Finding $item -WithTitle) -join "`n") }
    & $add '<h3>Look at these by hand</h3><ul>'
    foreach ($gap in $script:NotCovered) { & $add "<li>$(Protect $gap)</li>" }
    & $add '</ul></div></details>'

    $about = @($Person.userPrincipalName, $Person.jobTitle | Where-Object { $_ } | ForEach-Object { Protect $_ }) -join ', '
    & $add "<details><summary>What was checked, on $(Format-Day $Now)</summary><div class=""more""><p>$about</p>"
    & $add '<table><thead><tr><th scope="col">Looked at</th><th scope="col">Found</th><th scope="col">Of those</th></tr></thead><tbody>'
    foreach ($row in $Looked) { & $add "<tr><td>$(Protect $row.What)</td><td>$($row.Found)</td><td>$(Protect $row.Note)</td></tr>" }
    & $add '</tbody></table></div></details></div>'

    & $add '<footer>Nothing was changed, this only reads. It names people, so keep it private. Free tool from <a href="https://kumimo.dev" rel="noreferrer">kumimo.dev</a>.</footer>'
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

# ---- Names that look like AI or automation ----

# Names that suggest an app is an AI helper or an automation tool.
# It is only a guess from the name, so the report says "looks like".
# Add your own, one per line. Whole words only, capitals don't matter.
$script:KnownTools = @{
    AI         = @(
        'AI'
        'ChatGPT'
        'OpenAI'
        'Claude'
        'Anthropic'
        'Copilot'
        'Gemini'
        'Perplexity'
        'Mistral'
        'Fireflies'
        'Otter'
        'Assistant'
        'Agent'
    )
    Automation = @(
        'Zapier'
        'n8n'
        'IFTTT'
        'Workato'
        'Automate'
        'Automation'
    )
}

# ---- The demo ----

function Import-DemoAnswer {
    # Loads the made-up answers. Dates are written as [[+83d]] so the demo never goes out of date.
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

    $key = [uri]::UnescapeDataString(($Path -split '\?')[0])
    if (-not $script:DemoAnswers.ContainsKey($key)) { throw "404 The demo has no answer for $key" }

    $answer = $script:DemoAnswers[$key]
    if ($answer.error) { throw "$($answer.error) $key" }
    $answer
}

$script:DemoData = @'
{
"/v1.0/users/sam.okafor@contoso.com":{"id":"u-sam","displayName":"Sam Okafor","userPrincipalName":"sam.okafor@contoso.com","jobTitle":"Operations Systems Lead","accountEnabled":true},
"/v1.0/groups/g-1":{"id":"g-1","displayName":"Warehouse Rota","groupTypes":["Unified"],"resourceProvisioningOptions":["Team"]},
"/v1.0/groups/g-1/owners":{"value":[{"@odata.type":"#microsoft.graph.user","id":"u-sam","displayName":"Sam Okafor","accountEnabled":true}]},
"/v1.0/groups/g-2":{"id":"g-2","displayName":"Supplier Invoices","groupTypes":["Unified"],"resourceProvisioningOptions":[]},
"/v1.0/groups/g-2/owners":{"value":[{"@odata.type":"#microsoft.graph.user","id":"u-sam","displayName":"Sam Okafor","accountEnabled":true},{"@odata.type":"#microsoft.graph.user","id":"u-dana","displayName":"Dana Fox","accountEnabled":false}]},
"/v1.0/groups/g-3":{"id":"g-3","displayName":"Operations Leads","groupTypes":["Unified"],"resourceProvisioningOptions":["Team"]},
"/v1.0/groups/g-3/owners":{"value":[{"@odata.type":"#microsoft.graph.user","id":"u-sam","displayName":"Sam Okafor","accountEnabled":true},{"@odata.type":"#microsoft.graph.user","id":"u-iris","displayName":"Iris Lindqvist","accountEnabled":true},{"@odata.type":"#microsoft.graph.user","id":"u-tom","displayName":"Tomasz Zielinski","accountEnabled":true}]},
"/v1.0/groups/g-4":{"id":"g-4","displayName":"Site Visitors 2025","groupTypes":["Unified"],"resourceProvisioningOptions":[]},
"/v1.0/groups/g-4/owners":{"value":[{"@odata.type":"#microsoft.graph.user","id":"u-sam","displayName":"Sam Okafor","accountEnabled":true},{"@odata.type":"#microsoft.graph.user","id":"u-iris","displayName":"Iris Lindqvist","accountEnabled":true}]},
"/v1.0/applications/a-1":{"id":"a-1","appId":"app-a-1","displayName":"Stock Level Sync","passwordCredentials":[{"displayName":"main","endDateTime":"[[+83d]]"}],"keyCredentials":[]},
"/v1.0/applications/a-1/owners":{"value":[{"@odata.type":"#microsoft.graph.user","id":"u-sam","displayName":"Sam Okafor"}]},
"/v1.0/applications/a-2":{"id":"a-2","appId":"app-a-2","displayName":"Shift Planner Bot","passwordCredentials":[],"keyCredentials":[{"displayName":"main","endDateTime":"[[+402d]]"}]},
"/v1.0/applications/a-2/owners":{"value":[{"@odata.type":"#microsoft.graph.user","id":"u-sam","displayName":"Sam Okafor"},{"@odata.type":"#microsoft.graph.user","id":"u-iris","displayName":"Iris Lindqvist"}]},
"/v1.0/applications/a-3":{"id":"a-3","appId":"app-a-3","displayName":"Old Timesheet Export","passwordCredentials":[{"displayName":"main","endDateTime":"[[-210d]]"}],"keyCredentials":[]},
"/v1.0/applications/a-3/owners":{"value":[{"@odata.type":"#microsoft.graph.user","id":"u-sam","displayName":"Sam Okafor"},{"@odata.type":"#microsoft.graph.user","id":"u-dana","displayName":"Dana Fox"}]},
"/v1.0/users/u-sam/ownedObjects":{"value":[{"@odata.type":"#microsoft.graph.group","id":"g-1","displayName":"Warehouse Rota"},{"@odata.type":"#microsoft.graph.group","id":"g-2","displayName":"Supplier Invoices"},{"@odata.type":"#microsoft.graph.group","id":"g-3","displayName":"Operations Leads"},{"@odata.type":"#microsoft.graph.group","id":"g-4","displayName":"Site Visitors 2025"},{"@odata.type":"#microsoft.graph.application","id":"a-1","appId":"app-a-1","displayName":"Stock Level Sync"},{"@odata.type":"#microsoft.graph.application","id":"a-2","appId":"app-a-2","displayName":"Shift Planner Bot"},{"@odata.type":"#microsoft.graph.application","id":"a-3","appId":"app-a-3","displayName":"Old Timesheet Export"}]},
"/v1.0/users/u-dana":{"id":"u-dana","displayName":"Dana Fox","accountEnabled":false},
"/v1.0/users/u-iris":{"id":"u-iris","displayName":"Iris Lindqvist","accountEnabled":true},
"/v1.0/users/u-sam/oauth2PermissionGrants":{"value":[{"id":"gr-s-1","clientId":"s-1","consentType":"Principal","principalId":"u-sam","scope":"OnlineMeetings.Read Calendars.Read Files.ReadWrite offline_access"},{"id":"gr-s-2","clientId":"s-2","consentType":"Principal","principalId":"u-sam","scope":"Mail.ReadWrite Mail.Send offline_access"},{"id":"gr-s-3","clientId":"s-3","consentType":"Principal","principalId":"u-sam","scope":"openid profile User.Read"}]},
"/v1.0/servicePrincipals/s-1":{"id":"s-1","displayName":"Meeting Notes AI"},
"/v1.0/servicePrincipals/s-2":{"id":"s-2","displayName":"Inbox Sorting Assistant"},
"/v1.0/servicePrincipals/s-3":{"id":"s-3","displayName":"Parcel Tracker"},
"/v1.0/users/u-sam/memberOf":{"value":[{"@odata.type":"#microsoft.graph.group","id":"g-9","displayName":"All staff"},{"@odata.type":"#microsoft.graph.directoryRole","id":"r-1","displayName":"Teams Administrator"},{"@odata.type":"#microsoft.graph.directoryRole","id":"r-2","displayName":"Reports Reader"}]},
"/v1.0/directoryRoles/r-1/members":{"value":[{"@odata.type":"#microsoft.graph.user","id":"u-sam","displayName":"Sam Okafor","accountEnabled":true}]},
"/v1.0/directoryRoles/r-2/members":{"value":[{"@odata.type":"#microsoft.graph.user","id":"u-sam","displayName":"Sam Okafor","accountEnabled":true},{"@odata.type":"#microsoft.graph.user","id":"u-iris","displayName":"Iris Lindqvist","accountEnabled":true},{"@odata.type":"#microsoft.graph.user","id":"u-tom","displayName":"Tomasz Zielinski","accountEnabled":true}]},
"/v1.0/users/u-sam/directReports":{"value":[{"@odata.type":"#microsoft.graph.user","id":"u-1","displayName":"Amara Diallo"},{"@odata.type":"#microsoft.graph.user","id":"u-2","displayName":"Jonas Berg"},{"@odata.type":"#microsoft.graph.user","id":"u-3","displayName":"Mei Tanaka"}]},
"/v1.0/users/u-sam/managedDevices":{"value":[{"id":"m-1","deviceName":"CON-LT-0412","operatingSystem":"Windows","managedDeviceOwnerType":"company","lastSyncDateTime":"[[-1d]]","azureADDeviceId":"d-1"},{"id":"m-2","deviceName":"Sam's iPhone","operatingSystem":"iOS","managedDeviceOwnerType":"personal","lastSyncDateTime":"[[-3d]]","azureADDeviceId":"d-2"}]},
"/v1.0/users/u-sam/ownedDevices":{"value":[{"@odata.type":"#microsoft.graph.device","id":"o-1","deviceId":"d-1","displayName":"CON-LT-0412","operatingSystem":"Windows"},{"@odata.type":"#microsoft.graph.device","id":"o-2","deviceId":"d-2","displayName":"Sam's iPhone","operatingSystem":"iOS"}]}}
'@

# ---- Putting it together ----

function Get-OffboardingCheck {
    [CmdletBinding(DefaultParameterSetName = 'Real')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, Position = 0, ParameterSetName = 'Real')]
        [ValidateNotNullOrEmpty()]
        [string] $User,

        [Parameter(Mandatory, ParameterSetName = 'Demo')]
        [switch] $Demo,

        [Parameter(ParameterSetName = 'Real')]
        [string] $TenantId,

        [string] $OutFile,

        [switch] $Force,

        [switch] $PassThru,

        [datetime] $Now = (Get-Date)
    )

    $Now = $Now.ToUniversalTime()

    if ($Demo) { $User = 'sam.okafor@contoso.com' }
    if (-not $OutFile) {
        # No name in the file name, because the screen shows it.
        $OutFile = 'leaver-check-{0}.html' -f $Now.ToLocalTime().ToString('yyyy-MM-dd-HHmmss')
    }
    # Work out the full path now, so a bad one fails before anyone has to sign in.
    $OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
    if ((Test-Path -LiteralPath $OutFile) -and -not $Force) {
        throw "$OutFile is already there. Pick another name, or add -Force to replace it."
    }
    if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) {
        throw "The folder for $OutFile doesn't exist."
    }

    $opened = $false
    try {
        if ($Demo) { $script:DemoAnswers = Import-DemoAnswer -Now $Now }
        else { $opened = Connect-GraphReadOnly -TenantId $TenantId }

        try {
            $person = Invoke-GraphRead -Path "/v1.0/users/$([uri]::EscapeDataString($User))?`$select=id,displayName,userPrincipalName,jobTitle,accountEnabled"
        }
        catch {
            if ($_.Exception.Data['Status'] -eq 404) { throw "I can't find $User in this tenant. Check the spelling, or use their object id." }
            throw "I couldn't look up $User, because $($_.Exception.Message)."
        }

        # Everything the checks share. Accounts remembers who we've already looked up.
        $check = [pscustomobject]@{
            Person   = $person
            Now      = $Now
            Owned    = @()
            Accounts = @{}
            Looked   = [System.Collections.Generic.List[object]]::new()
        }

        $findings = @(
            $ownedOk = $true
            try { $check.Owned = @(Invoke-GraphRead -Path "/v1.0/users/$($person.id)/ownedObjects" -All) }
            catch {
                $ownedOk = $false
                New-Unchecked -Kind 'Groups and apps' -Title 'What they own' -Problem $_ -ToDo 'Check their groups, Teams and apps by hand before you go on.'
            }

            # Each check stands alone, so one that fails never hides the others.
            if ($ownedOk) {
                try { Find-Group -Check $check } catch { New-Unchecked -Kind 'Group' -Title 'Groups and Teams' -Problem $_ -ToDo 'Check these by hand.' }
                try { Find-App -Check $check } catch { New-Unchecked -Kind 'App' -Title 'Apps they own' -Problem $_ -ToDo 'Check these by hand.' }
            }
            try { Find-AppAccess -Check $check } catch { New-Unchecked -Kind 'Connected app' -Title 'Apps they gave access to' -Problem $_ -ToDo 'Look at their Applications page in the Entra admin centre.' }
            try { Find-Role -Check $check } catch { New-Unchecked -Kind 'Admin role' -Title 'Admin roles' -Problem $_ -ToDo 'Look at their Assigned roles page in the Entra admin centre.' }
            try { Find-Report -Check $check } catch { New-Unchecked -Kind 'People' -Title 'People who report to them' -Problem $_ -ToDo 'Ask HR, or look at the org chart.' }
            try { Find-Device -Check $check } catch { New-Unchecked -Kind 'Device' -Title 'Devices in Entra' -Problem $_ -ToDo 'Look at their Devices page in the Entra admin centre.' }
        )
    }
    finally {
        $script:DemoAnswers = $null
        if ($opened) { $null = Disconnect-MgGraph -ErrorAction SilentlyContinue }
    }

    $findings = @($findings | Sort-Object -Property Order, Kind, Title)

    $html = ConvertTo-ReportHtml -Person $person -Finding $findings -Looked $check.Looked -Now $Now -Demo:$Demo
    [System.IO.File]::WriteAllText($OutFile, $html, [System.Text.UTF8Encoding]::new($false))

    $result = [pscustomobject]@{
        Person       = $person.displayName
        NeedsSomeone = @($findings | Where-Object Section -EQ 'NeedsSomeone').Count
        KeepsRunning = @($findings | Where-Object Section -EQ 'KeepsRunning').Count
        StopsWorking = @($findings | Where-Object Section -EQ 'StopsWorking').Count
        CouldntCheck = @($findings | Where-Object Section -EQ 'CouldntCheck').Count
        Report       = $OutFile
        Findings     = $findings
    }
    # Keep the screen output short. Findings is still there when you ask for it.
    $shown = [System.Management.Automation.PSPropertySet]::new('DefaultDisplayPropertySet',
        [string[]] ('Person', 'NeedsSomeone', 'KeepsRunning', 'StopsWorking', 'CouldntCheck', 'Report'))
    $result | Add-Member -MemberType MemberSet -Name PSStandardMembers -Value ([System.Management.Automation.PSMemberInfo[]] @($shown)) -PassThru
}

# ---- Run it ----

$result = Get-OffboardingCheck @PSBoundParameters
if ($PassThru) { return $result }

# Counts and kinds only. The names stay in the saved page.
if ($Demo) { 'Demo: Sam and everything here are made up.' }
"To do before you disable the account: $($result.NeedsSomeone)"
# Old and new PowerShell group in a different order, so put them in the page's order ourselves.
$kinds = $result.Findings | Where-Object Section -EQ 'NeedsSomeone' | Group-Object -Property Kind
foreach ($kind in $kinds | Sort-Object -Property { $_.Group[0].Order }, Name) { "  $($kind.Name): $($kind.Count)" }
"Keeps running after they go: $($result.KeepsRunning)"
"Stops when you disable the account: $($result.StopsWorking)"
"Couldn't be checked: $($result.CouldntCheck)"
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $($result.Report)"
