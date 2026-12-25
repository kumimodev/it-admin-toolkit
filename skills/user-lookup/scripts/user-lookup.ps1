#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.6.0
.GUID d71dbb91-6b83-56e1-9e01-a054c1a13468
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Microsoft365 Entra User Helpdesk SignIn MFA Licence ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"Sam can't sign in." Everything about one Microsoft 365 person on one page: account, licences, sign-in methods, recent sign-ins and why they failed.

.DESCRIPTION
It reads one person's account: whether it's switched on, when the password last changed, their
licences and any licence errors, how they can do the second sign-in step, their last ten
sign-ins and why any of them failed, their groups, admin roles, manager and devices. Then it
saves a one-page summary on your PC with what's worth fixing first.

It only reads. It can't reset a password, unlock an account or change anything.

On screen you get the account's details with no other people's names: no groups, manager or
device names. Those are in the saved page.

.PARAMETER User
The person's sign-in name, for example lena.fischer@contoso.com.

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
./user-lookup.ps1 -Demo

.EXAMPLE
./user-lookup.ps1 -User lena.fischer@contoso.com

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

$script:Learn = 'https://learn.microsoft.com'
$script:Title = 'User lookup'
$script:Names = 'this person, their manager, groups and devices'

# When to speak up. Change them to suit your company.
$script:QuietDays = 90
$script:RecentSignIns = 10

# What this script never sees. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'The mailbox: its size, forwarding rules, and who else can open it. Those are in the Exchange admin centre.'
    'Which Conditional Access policies apply to this person. A failed sign-in shows the policy in Entra''s sign-in logs.'
    'OneDrive, SharePoint and Teams, beyond the groups they''re in'
    'Intune details of their devices, like compliance. intune-fault-finder in this toolkit looks at one PC.'
    'Risky sign-ins and Identity Protection, which need Entra ID P2'
    'Where they signed in from. Microsoft sends it with each sign-in, and this script leaves it out.'
    'On-site Active Directory, for accounts synced from there'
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
# Both are read-only. Directory.Read.All covers the account, groups, roles and devices.
# AuditLog.Read.All is for sign-in dates, recent sign-ins and sign-in methods.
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
            "To see a sample report without it, run: ./user-lookup.ps1 -Demo")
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


function ConvertTo-Day {
    # Graph dates come as text, and newer PowerShell turns them into dates by itself. This takes either.
    param($Value)
    if (-not $Value) { return $null }
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    try { [datetime]::Parse([string] $Value, [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal) } catch { $null }
}

function Format-Day {
    param($Date)
    if (-not $Date) { return 'unknown' }
    $Date.ToString('d MMM yyyy', [cultureinfo]::InvariantCulture)
}

function Get-Ago {
    param($Then, [datetime] $Now)
    if (-not $Then) { return 'at a time Microsoft didn''t give' }
    $days = [int] [math]::Floor(($Now - $Then).TotalDays)
    if ($days -lt 1) { 'today' } else { "$(Get-Count $days 'day') ago" }
}

# Licence names people know, for the most common ones. From Microsoft's product names and service plan list.
$script:SkuNames = @{
    'ENTERPRISEPACK' = 'Office 365 E3'; 'STANDARDPACK' = 'Office 365 E1'; 'ENTERPRISEPREMIUM' = 'Office 365 E5'; 'DESKLESSPACK' = 'Office 365 F3'
    'SPE_E3' = 'Microsoft 365 E3'; 'SPE_E5' = 'Microsoft 365 E5'; 'SPE_F1' = 'Microsoft 365 F3'; 'M365_F1' = 'Microsoft 365 F1'
    'SPB' = 'Microsoft 365 Business Premium'; 'O365_BUSINESS_PREMIUM' = 'Microsoft 365 Business Standard'; 'O365_BUSINESS_ESSENTIALS' = 'Microsoft 365 Business Basic'
    'EXCHANGESTANDARD' = 'Exchange Online (Plan 1)'; 'EXCHANGEENTERPRISE' = 'Exchange Online (Plan 2)'
    'AAD_PREMIUM' = 'Microsoft Entra ID P1'; 'AAD_PREMIUM_P2' = 'Microsoft Entra ID P2'; 'EMS' = 'Enterprise Mobility + Security E3'; 'INTUNE_A' = 'Intune'
    'POWER_BI_PRO' = 'Power BI Pro'; 'FLOW_FREE' = 'Power Automate Free'; 'VISIOCLIENT' = 'Visio Plan 2'; 'Microsoft_365_Copilot' = 'Copilot for Microsoft 365'
    'TEAMS_EXPLORATORY' = 'Teams Exploratory'; 'Microsoft_Teams_Enterprise_New' = 'Microsoft Teams Enterprise'
}

# Why a licence couldn't be given. From Microsoft's licenseAssignmentState page.
$script:LicenceErrors = @{
    'CountViolation'                     = 'there are no licences left to give'
    'MutuallyExclusiveViolation'         = 'it clashes with another licence they have'
    'DependencyViolation'                = 'it needs another licence first'
    'ProhibitedInUsageLocationViolation' = 'it isn''t sold in their usage location'
    'UniquenessViolation'                = 'another account already uses one of their addresses'
}

# Sign-in error codes a help desk sees most, in plain words, with what to do. From Microsoft's AADSTS error code list.
$script:SignInErrors = @{
    50126 = @{ Says = 'wrong user name or password'; Do = 'Check they type the full sign-in name. If they''ve forgotten the password, reset it, or let them use self-service reset. Many failures from places they''ve never been can mean someone else is trying.' }
    50053 = @{ Says = 'locked after too many wrong tries'; Do = 'Smart lockout lasts a minute at first, and longer each time. They can get back in with self-service password reset, or an admin can unlock it by resetting the password. If they didn''t make the tries, someone else may be guessing.' }
    50057 = @{ Says = 'the account is switched off'; Do = 'See the first line on this page.' }
    50055 = @{ Says = 'the password has expired'; Do = 'Let them change it at the sign-in prompt, or reset it.' }
    50144 = @{ Says = 'the on-site Active Directory password has expired'; Do = 'Reset it in Active Directory, or let them use self-service reset if password writeback is on.' }
    53003 = @{ Says = 'blocked by a Conditional Access policy'; Do = 'Open this sign-in in Entra''s sign-in logs and look at the Conditional Access tab to see which policy, and why.' }
    53000 = @{ Says = 'Conditional Access wants a compliant device, and this one isn''t'; Do = 'Check the device in Intune. On the PC itself, intune-fault-finder in this toolkit can say why it isn''t compliant.' }
    50074 = @{ Says = 'the second sign-in step wasn''t passed'; Do = 'Check their phone or app still works, and that the right methods are set up.' }
    50158 = @{ Says = 'an extra security check wasn''t passed'; Do = 'This is often a second step from another company''s tool. Check with whoever looks after it.' }
    50034 = @{ Says = 'no account by that name'; Do = 'They may be typing the name wrong, or an old one.' }
}
# Codes that only mean "asked for more", not a failure.
$script:AskedForMore = @(50076, 50140, 50072, 50125, 50097, 50079, 16000, 16001, 50199, 81010, 81012)

function Get-MethodName {
    # Plain names for the ways someone can do the second step. Unknown ones keep Microsoft's own name.
    param([string] $Method)
    switch -Regex ($Method) {
        'passKey' { 'a passkey'; break }
        'fido' { 'a security key'; break }
        'windowsHello' { 'Windows Hello for Business'; break }
        'microsoftAuthenticatorPasswordless' { 'Microsoft Authenticator, without a password'; break }
        'microsoftAuthenticator' { 'Microsoft Authenticator app'; break }
        'softwareOneTimePasscode' { 'a code from an authenticator app'; break }
        'hardwareOneTimePasscode' { 'a hardware token'; break }
        'officePhone' { 'a call to an office phone'; break }
        'mobilePhone' { 'a text or call to a mobile'; break }
        '^email$' { 'email, for password reset only'; break }
        'securityQuestion' { 'security questions, for password reset only'; break }
        'temporaryAccessPass' { 'a Temporary Access Pass'; break }
        default { $Method }
    }
}

function Read-Part {
    # Runs one read. If it fails we keep the reason, so one locked door never hides the rest.
    param([string] $Name, [scriptblock] $Read, [string] $Licence)

    try { @{ Ok = $true; Value = (& $Read) } }
    catch {
        $reason = $_.Exception.Message
        if ($Licence -and $_.Exception.Data['Status'] -in 400, 403) { $reason = "$reason. This needs $Licence." }
        $script:Unseen.Add((New-Note $Name $reason))
        @{ Ok = $false; Value = $null }
    }
}

function Get-Result {
    param([string] $User, [datetime] $Now)

    $script:Unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $named = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    $fields = 'id,displayName,userPrincipalName,accountEnabled,userType,createdDateTime,lastPasswordChangeDateTime,passwordPolicies,onPremisesSyncEnabled,usageLocation,jobTitle,department,assignedLicenses,licenseAssignmentStates'
    $path = "/v1.0/users/$([uri]::EscapeDataString($User))?`$select=$fields"
    try { $person = Invoke-GraphRead -Path "$path,signInActivity" }
    catch {
        if ($_.Exception.Data['Status'] -eq 404) { throw "There's no account called $User. Check the spelling, or try their email address." }
        if ($_.Exception.Data['Status'] -notin 400, 403) { throw "Couldn't read the account, so there's nothing to show: $($_.Exception.Message)" }
        # Sign-in dates need Entra ID P1 or P2. Read the rest without them.
        try { $person = Invoke-GraphRead -Path $path }
        catch { throw "Couldn't read the account, so there's nothing to show: $($_.Exception.Message)" }
        $script:Unseen.Add((New-Note 'Last sign-in date' 'This needs Entra ID P1 or P2, and the AuditLog.Read.All permission.'))
    }
    $id = [uri]::EscapeDataString([string] $person.id)

    $skus = Read-Part 'Licence names' { $names = @{}; foreach ($sku in @(Invoke-GraphRead -Path '/v1.0/subscribedSkus?$select=skuId,skuPartNumber' -All)) { $names[[string] $sku.skuId] = [string] $sku.skuPartNumber }; $names }
    $methods = Read-Part 'Sign-in methods' { Invoke-GraphRead -Path "/v1.0/reports/authenticationMethods/userRegistrationDetails/$id" } -Licence 'Entra ID P1 or P2, and the AuditLog.Read.All permission'
    $signIns = Read-Part 'Recent sign-ins' { @((Invoke-GraphRead -Path "/v1.0/auditLogs/signIns?`$filter=userId eq '$id'&`$top=$script:RecentSignIns").value) } -Licence 'Entra ID P1 or P2, and the AuditLog.Read.All permission'
    $memberOf = Read-Part 'Groups and admin roles' { @(Invoke-GraphRead -Path "/v1.0/users/$id/memberOf?`$select=id,displayName" -All) }
    $devices = Read-Part 'Devices' { @(Invoke-GraphRead -Path "/v1.0/users/$id/ownedDevices?`$select=id,displayName,operatingSystem,approximateLastSignInDateTime,accountEnabled" -All) }
    $manager = $null
    try { $manager = Invoke-GraphRead -Path "/v1.0/users/$id/manager?`$select=displayName" }
    catch { if ($_.Exception.Data['Status'] -ne 404) { $script:Unseen.Add((New-Note 'Manager' $_.Exception.Message)) } }

    $synced = $person.onPremisesSyncEnabled -eq $true
    $guest = "$($person.userType)" -eq 'Guest'
    $groups = @($memberOf.Value | Where-Object { "$($_.'@odata.type')" -ne '#microsoft.graph.directoryRole' })
    $roles = @($memberOf.Value | Where-Object { "$($_.'@odata.type')" -eq '#microsoft.graph.directoryRole' })
    $licences = @($person.assignedLicenses | ForEach-Object {
            $part = if ($skus.Ok) { $skus.Value[[string] $_.skuId] } else { $null }
            if (-not $part) { [string] $_.skuId } elseif ($script:SkuNames.ContainsKey($part)) { $script:SkuNames[$part] } else { $part }
        } | Sort-Object)
    $registration = $methods.Value
    $ways = @($registration.methodsRegistered | Where-Object { $_ } | ForEach-Object { Get-MethodName $_ } | Select-Object -Unique)
    $activity = $person.signInActivity
    $lastSignIn = @((ConvertTo-Day $activity.lastSuccessfulSignInDateTime), (ConvertTo-Day $activity.lastSignInDateTime)) | Where-Object { $_ } | Select-Object -First 1
    $tries = @($signIns.Value | Sort-Object { ConvertTo-Day $_.createdDateTime } -Descending)
    $failed = @($tries | Where-Object { [int] $_.status.errorCode -ne 0 -and $script:AskedForMore -notcontains [int] $_.status.errorCode })

    # ---- The facts, safe for the screen ----
    $facts.Add((New-Note 'Account' "$(if ($person.accountEnabled) { 'switched on' } else { 'switched off' }), $(if ($guest) { 'a guest' } else { 'a member' }), $(if ($synced) { 'synced from on-site Active Directory' } else { 'cloud only' })"))
    $created = ConvertTo-Day $person.createdDateTime
    if ($created) { $facts.Add((New-Note 'Created' (Format-Day $created))) }
    $changed = ConvertTo-Day $person.lastPasswordChangeDateTime
    $facts.Add((New-Note 'Password last changed' "$(if ($changed) { "$(Format-Day $changed), $(Get-Ago $changed $Now)" } else { 'unknown' })$(if ("$($person.passwordPolicies)" -match 'DisablePasswordExpiration') { '. Set never to expire.' })$(if ($synced) { '. Changed in on-site Active Directory.' })"))
    if ($lastSignIn) { $facts.Add((New-Note 'Last sign-in' "$(Format-Day $lastSignIn), $(Get-Ago $lastSignIn $Now)")) }
    elseif ($activity) { $facts.Add((New-Note 'Last sign-in' 'never, as far as Microsoft has kept')) }
    $facts.Add((New-Note 'Licences' $(if ($licences.Count) { $licences -join ', ' } else { 'none' })))
    if ($methods.Ok) {
        $facts.Add((New-Note 'Second step' $(if ($ways.Count) { $ways -join ', ' } else { 'nothing set up' })))
        $default = switch ("$($registration.userPreferredMethodForSecondaryAuthentication)") {
            'push' { 'Microsoft Authenticator notification' } 'oath' { 'a code from an authenticator app' } 'voiceMobile' { 'a call to their mobile' }
            'voiceAlternateMobile' { 'a call to another mobile' } 'voiceOffice' { 'a call to their office phone' } 'sms' { 'a text message' } default { $null }
        }
        if ($default) { $facts.Add((New-Note 'Default second step' $default)) }
    }
    $worked = @($tries | Where-Object { [int] $_.status.errorCode -eq 0 }).Count
    $asked = $tries.Count - $worked - $failed.Count
    if ($signIns.Ok) { $facts.Add((New-Note 'Recent sign-ins' $(if ($tries.Count) { "of the last $($tries.Count): $worked worked, $($failed.Count) failed$(if ($asked) { ", $asked asked for a second step or more" })" } else { 'none in the logs' }))) }
    if ($memberOf.Ok) {
        $facts.Add((New-Note 'Groups' "$($groups.Count)"))
        $facts.Add((New-Note 'Admin roles' $(if ($roles.Count) { (@($roles | ForEach-Object { $_.displayName } | Sort-Object) -join ', ') } else { 'none' })))
    }
    if ($devices.Ok) { $facts.Add((New-Note 'Devices' "$($devices.Value.Count)")) }

    # ---- Names, for the page only ----
    $named.Add((New-Note 'Name' "$($person.displayName), $($person.userPrincipalName)"))
    if ($person.jobTitle -or $person.department) { $named.Add((New-Note 'Job' ((@($person.jobTitle, $person.department) | Where-Object { $_ }) -join ', '))) }
    if ($manager) { $named.Add((New-Note 'Manager' "$($manager.displayName)")) }
    if ($groups.Count) { $named.Add((New-Note 'Group names' ((@($groups | ForEach-Object { $_.displayName } | Sort-Object)) -join ', '))) }
    foreach ($device in @($devices.Value)) {
        $seen = ConvertTo-Day $device.approximateLastSignInDateTime
        $named.Add((New-Note "Device: $($device.displayName)" "$($device.operatingSystem)$(if ($seen) { ", last seen $(Get-Ago $seen $Now)" })$(if ($device.accountEnabled -eq $false) { ', switched off' })"))
    }

    # ---- What's worth fixing, most likely first ----
    if (-not $person.accountEnabled) {
        $findings.Add((New-Finding -Rank 10 -Text 'The account is switched off, so it can''t sign in at all' -Why 'Someone turned off sign-in for this account. That''s normal for leavers.' -Do @(
                    $(if ($synced) { 'It''s synced from on-site Active Directory, so switch it on there, then wait for the next sync.' } else { 'If they should be able to sign in, an admin can switch it on in the Entra admin centre: Users, the person, Edit properties, Settings, Account enabled.' })
                    'Check with their manager first, if you don''t know why it was switched off.'
                ) -Link "$script:Learn/en-us/entra/fundamentals/how-to-manage-user-profile-info" -LinkText 'Manage a user''s profile'))
    }

    if ($failed.Count) {
        $latest = $failed[0]
        $code = [int] $latest.status.errorCode
        $known = $script:SignInErrors[$code]
        $says = if ($known) { $known.Says } elseif ($latest.status.failureReason) { "$($latest.status.failureReason)".TrimEnd('.') } else { "error $code" }
        $findings.Add((New-Finding -Rank 15 -Text "$($failed.Count) of the last $($tries.Count) sign-ins failed. The latest: $says" -Why "Error $code, $(Get-Ago (ConvertTo-Day $latest.createdDateTime) $Now)." -Items @($failed | ForEach-Object {
                        $when = ConvertTo-Day $_.createdDateTime
                        $what = $script:SignInErrors[[int] $_.status.errorCode]
                        New-Note "$(if ($when) { $when.ToString('d MMM HH:mm', [cultureinfo]::InvariantCulture) }) UTC, $($_.appDisplayName)" "$(if ($what) { $what.Says } else { "$($_.status.failureReason)" }), error $($_.status.errorCode)"
                    }) -Do @(
                    $(if ($known) { $known.Do } else { "Search for AADSTS$code on Microsoft's error code list." })
                    $(if ($changed -and ($Now - $changed).TotalDays -le 7 -and @($failed | Where-Object { [int] $_.status.errorCode -in 50126, 50053 }).Count) { "The password changed $(Get-Ago $changed $Now). A phone or app still trying the old one is a common cause of this: sign out and back in on each of their devices, starting with the phone." })
                    'Entra''s sign-in logs show more about each one, like the device and which policy applied.'
                ) -Link "$script:Learn/en-us/entra/identity-platform/reference-error-codes" -LinkText 'Sign-in error codes'))
    }
    elseif ($signIns.Ok -and $tries.Count) { $fine.Add("The last $(Get-Count $tries.Count 'sign-in') worked.") }

    if ($methods.Ok -and -not $registration.isMfaRegistered -and -not $guest) {
        $findings.Add((New-Finding -Rank 20 -Text 'They have no second sign-in step set up' -Why 'When Microsoft or a policy asks for one, they''ll be stuck. And a password alone is easy to steal.' -Do @(
                    'Ask them to add one at https://mysignins.microsoft.com/security-info. The Microsoft Authenticator app is the usual choice.'
                    'If they''ve lost their phone, an admin can give them a Temporary Access Pass to get back in and set up a new one.'
                ) -Link "$script:Learn/en-us/entra/identity/authentication/howto-authentication-temporary-access-pass" -LinkText 'Temporary Access Pass'))
    }
    elseif ($methods.Ok -and $registration.isMfaRegistered) { $fine.Add("They can do the second step with $(Join-Name $ways).") }

    foreach ($state in @($person.licenseAssignmentStates | Where-Object { "$($_.state)" -in 'Error', 'ActiveWithError' })) {
        $part = if ($skus.Ok) { $skus.Value[[string] $state.skuId] } else { $null }
        $name = if ($part -and $script:SkuNames.ContainsKey($part)) { $script:SkuNames[$part] } elseif ($part) { $part } else { [string] $state.skuId }
        $why = if ($script:LicenceErrors.ContainsKey("$($state.error)")) { $script:LicenceErrors["$($state.error)"] } else { "Microsoft says: $($state.error)" }
        $findings.Add((New-Finding -Rank 25 -Text "The $name licence couldn't be given: $why" -Why "$(if ($state.assignedByGroup) { 'It comes from a group, so it''s retried when the problem is fixed.' } else { 'It was given directly.' })" -Do @(
                    'Fix the reason above, like buying more licences or setting their usage location.'
                ) -Link "$script:Learn/en-us/microsoft-365/admin/manage/manage-group-licenses" -LinkText 'Fix licence errors'))
    }

    if (-not $licences.Count -and $person.accountEnabled -and -not $guest) {
        $findings.Add((New-Finding -Rank 30 -Text 'They have no licence' -Why 'Without one there''s no mailbox, no Office apps and no Teams.' -Do @('Give them a licence in the Microsoft 365 admin centre, or add them to the group that gives one. Usage location has to be set first.')))
    }

    if ($lastSignIn -and ($Now - $lastSignIn).TotalDays -ge $script:QuietDays -and $person.accountEnabled) {
        $findings.Add((New-Finding -Rank 40 -Text "They haven't signed in for $([int] [math]::Floor(($Now - $lastSignIn).TotalDays)) days" -Why 'A quiet account may belong to someone who left, or be one nobody needs. unused-accounts in this toolkit lists them all.' -Do @('Check with their manager whether they still need it.')))
    }
    elseif ($lastSignIn) { $fine.Add("They signed in $(Get-Ago $lastSignIn $Now).") }

    $looked = @(
        'The account: switched on or off, guest or member, synced or cloud only, password date, licences and licence errors'
        'Their last sign-in date, and their last ten sign-ins with the error code of any that failed. Where they signed in from is left out.'
        'How they can do the second sign-in step, from Microsoft''s registration report'
        'Their groups, admin roles, manager and devices'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $script:Unseen; Looked = $looked; Facts = $facts; Named = $named }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'thing') worth fixing for this person"
        'Most likely first. Click a line for what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing to fix found yet, but some checks didn't work" } else { 'Nothing to fix found for this person' }
        'Have a look at what this tool never checks, like the mailbox.'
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

    if ($Demo) { & $add '<p class="demo">Demo. This person and everything about them are made up.</p>' }
    & $add "<h1>$headline</h1><p class=""purpose"">$purpose</p>"
    if ($unseen.Count -gt 0) {
        & $add "<p class=""alert""><a href=""#unchecked"">$(Get-Count $unseen.Count 'thing') couldn't be checked</a>, so this list may be missing something.</p>"
    }

    if ($Result.Facts.Count -or $Result.Named.Count) {
        & $add '<table class="facts"><tbody>'
        foreach ($fact in @($Result.Named) + @($Result.Facts)) { & $add "<tr><th>$(Protect $fact.Name)</th><td>$(Protect $fact.Note)</td></tr>" }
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


$script:DemoUser = 'lena.fischer@contoso.com'
$script:DemoData = @'
{
"/v1.0/users/lena.fischer%40contoso.com":{"id":"u-1","displayName":"Lena Fischer","userPrincipalName":"lena.fischer@contoso.com","accountEnabled":true,"userType":"Member","createdDateTime":"[[-640d]]","lastPasswordChangeDateTime":"[[-1d]]","passwordPolicies":null,"onPremisesSyncEnabled":null,"usageLocation":"DE","jobTitle":"Account Manager","department":"Sales",
 "assignedLicenses":[{"skuId":"sku-bp"}],
 "licenseAssignmentStates":[{"skuId":"sku-bp","state":"Active","error":"None","assignedByGroup":null},{"skuId":"sku-visio","state":"Error","error":"CountViolation","assignedByGroup":"g-9"}],
 "signInActivity":{"lastSignInDateTime":"[[-0d]]","lastSuccessfulSignInDateTime":"[[-3d]]"}},
"/v1.0/subscribedSkus":{"value":[{"skuId":"sku-bp","skuPartNumber":"SPB"},{"skuId":"sku-visio","skuPartNumber":"VISIOCLIENT"}]},
"/v1.0/reports/authenticationMethods/userRegistrationDetails/u-1":{"id":"u-1","isMfaRegistered":true,"methodsRegistered":["mobilePhone"],"userPreferredMethodForSecondaryAuthentication":"sms"},
"/v1.0/auditLogs/signIns":{"value":[
 {"createdDateTime":"[[-0d]]","appDisplayName":"Microsoft Teams","status":{"errorCode":50053,"failureReason":"Account is locked."}},
 {"createdDateTime":"[[-0d]]","appDisplayName":"Microsoft Teams","status":{"errorCode":50126,"failureReason":"Invalid username or password."}},
 {"createdDateTime":"[[-0d]]","appDisplayName":"Microsoft Teams","status":{"errorCode":50126,"failureReason":"Invalid username or password."}},
 {"createdDateTime":"[[-0d]]","appDisplayName":"Outlook","status":{"errorCode":50126,"failureReason":"Invalid username or password."}},
 {"createdDateTime":"[[-1d]]","appDisplayName":"Outlook","status":{"errorCode":50076,"failureReason":"Strong authentication is required."}},
 {"createdDateTime":"[[-3d]]","appDisplayName":"Microsoft Teams","status":{"errorCode":0,"failureReason":null}},
 {"createdDateTime":"[[-3d]]","appDisplayName":"Outlook","status":{"errorCode":0,"failureReason":null}}]},
"/v1.0/users/u-1/memberOf":{"value":[
 {"@odata.type":"#microsoft.graph.group","id":"g-1","displayName":"Sales DACH"},
 {"@odata.type":"#microsoft.graph.group","id":"g-2","displayName":"All Staff"},
 {"@odata.type":"#microsoft.graph.group","id":"g-9","displayName":"Licence - Visio"}]},
"/v1.0/users/u-1/ownedDevices":{"value":[{"id":"d-1","displayName":"LT-0388","operatingSystem":"Windows","approximateLastSignInDateTime":"[[-3d]]","accountEnabled":true},{"id":"d-2","displayName":"Lena's iPhone","operatingSystem":"iOS","approximateLastSignInDateTime":"[[-1d]]","accountEnabled":true}]},
"/v1.0/users/u-1/manager":{"displayName":"Tobias Wagner"}
}
'@

# ---- Run it ----

$now = (Get-Date).ToUniversalTime()
if ($Demo) { $User = $script:DemoUser }
if (-not $OutFile) { $OutFile = 'user-lookup-{0}.html' -f $now.ToLocalTime().ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before anyone has to sign in.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$opened = $false
try {
    if ($Demo) { $script:DemoAnswers = Import-DemoAnswer -Now $now }
    else { $opened = Connect-GraphReadOnly -TenantId $TenantId }
    $result = Get-Result -User $User -Now $now
}
finally {
    $script:DemoAnswers = $null
    if ($opened) { $null = Disconnect-MgGraph -ErrorAction SilentlyContinue }
}
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Named = $result.Named; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

# The account's details and what to do, with no other people's names. Those stay in the saved page.
if ($Demo) { 'Demo: this person and everything about them are made up.' }
foreach ($fact in $result.Facts) { '{0,-22} {1}' -f $fact.Name, $fact.Note }
''
"Worth fixing, most likely first: $(@($result.Findings).Count)"
$number = 0
foreach ($finding in $result.Findings) { $number++; "  $number. $($finding.Text)"; foreach ($line in $finding.Do) { "       - $line" } }
"Looks fine: $($result.Fine.Count)"
"Couldn't be checked: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
