#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.0
.GUID 832f0d91-cc15-5d03-90d3-9258c4f9603e
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Intune Windows MDM Troubleshooting ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
A policy or an app isn't landing on a Windows PC. This looks at the PC and says what to try first.

.DESCRIPTION
Run it on the PC with the problem. It reads what Windows and Intune already wrote down on that PC:
how it is joined, when it last checked in, which settings were refused, how the apps got on, and LAPS.
Then it saves a one-page list, likeliest first.

It only reads. It doesn't sign in to anything, send anything or change anything.

On screen you get what it found and what to do, with no names. The names of the PC, settings and apps are in the
saved page. So if an AI helper runs this for you, it sees that much, unless you let it open the page.

It works in a normal PowerShell window. Run as administrator, it can read a bit more.

.PARAMETER Setting
The one setting you are chasing, for example AllowWindowsSpotlight. You get a straight answer on it first.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects, names included.

.EXAMPLE
./intune-fault-finder.ps1 -Demo

.EXAMPLE
./intune-fault-finder.ps1

.EXAMPLE
./intune-fault-finder.ps1 -Setting AllowWindowsSpotlight

.LINK
https://kumimo.dev
#>
[CmdletBinding()]
param(
    [ValidatePattern('^[\w ./~\-]+$')] [string] $Setting,
    [switch] $Demo,
    [string] $OutFile,
    [switch] $Force,
    [switch] $PassThru
)

$script:Learn = 'https://learn.microsoft.com'
$script:MdmLog = 'Microsoft-Windows-DeviceManagement-Enterprise-Diagnostics-Provider/Admin'
$script:LapsLog = 'Microsoft-Windows-LAPS/Operational'
$script:DaysBack = 14

# Settings that trip people up, from Microsoft's own tables. Add your own, one per line.
# NoPro    = Microsoft doesn't list Windows Pro for it, so Pro ignores it.
# UserOnly = it works for the person, not for the PC as a whole.
$script:KnownSettings = @{
    'Experience/AllowWindowsSpotlight'                       = @{ NoPro = $true; UserOnly = $true }
    'Experience/ConfigureWindowsSpotlightOnLockScreen'       = @{ NoPro = $true; UserOnly = $true }
    'Experience/AllowWindowsConsumerFeatures'                = @{ NoPro = $true; UserOnly = $false }
    'ApplicationManagement/BlockNonAdminUserInstall'         = @{ NoPro = $true; UserOnly = $false }
    'ApplicationManagement/DisableStoreOriginatedApps'       = @{ NoPro = $true; UserOnly = $false }
    'ApplicationManagement/RemoveDefaultMicrosoftStorePackages' = @{ NoPro = $true; UserOnly = $false }
    'ApplicationManagement/RequirePrivateStoreOnly'          = @{ NoPro = $true; UserOnly = $false }
    'ApplicationManagement/ScheduleForceRestartForUpdateFailures' = @{ NoPro = $true; UserOnly = $false }
}

# What this script can't see from the PC. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Whether the policy or app is assigned to this person or PC in Intune, and any filters on it'
    'Two Intune policies fighting over one setting, or Group Policy setting it too'
    'Licences'
    'Scripts, remediations, certificates, Wi-Fi, BitLocker, compliance and Conditional Access'
    'Store apps and plain MSI apps. It reads Win32 apps only.'
    'Firewalls, proxies and anything else on the network'
    'Autopilot and the setup screens'
)

# ---- Reading this PC ----

function Read-Part {
    # Runs one read. If it fails we keep the reason, so one locked door never hides the rest.
    param([scriptblock] $Read, [switch] $List)

    try {
        $value = & $Read
        if ($List) { $value = @($value) }
        @{ Ok = $true; Value = $value; Problem = $null }
    }
    catch {
        $reason = "$($_.Exception.Message)".Trim()
        if ($reason -match 'denied|not allowed|unauthori[sz]ed|elevat') { $reason = 'Windows wants an administrator for this' }
        @{ Ok = $false; Value = $null; Problem = $reason }
    }
}

function Read-Key {
    # One registry key. Gives nothing if it isn't there, and complains if we aren't allowed in.
    param([string] $Path)

    try { Get-ItemProperty -LiteralPath "Registry::HKEY_LOCAL_MACHINE\$Path" -ErrorAction Stop }
    catch { if ("$($_.CategoryInfo.Category)" -ne 'ObjectNotFound') { throw } }
}

function Read-SubKey {
    param([string] $Path)

    try { Get-ChildItem -LiteralPath "Registry::HKEY_LOCAL_MACHINE\$Path" -ErrorAction Stop }
    catch { if ("$($_.CategoryInfo.Category)" -ne 'ObjectNotFound') { throw } }
}

function Read-Log {
    # Events from one log, newest first. An empty log isn't an error.
    param([string] $Name, [int[]] $Id, [datetime] $Since)

    try { Get-WinEvent -FilterHashtable @{ LogName = $Name; Id = $Id; StartTime = $Since } -MaxEvents 3000 -ErrorAction Stop }
    catch { if ("$($_.FullyQualifiedErrorId)" -notmatch '^NoMatching(Events|Logs)Found') { throw } }
}

function Get-JoinState {
    # dsregcmd /status only prints. Everything it says about people or tenants is left behind.
    $wanted = 'AzureAdJoined', 'DomainJoined', 'WorkplaceJoined', 'AzureAdPrt', 'DeviceAuthStatus'
    $state = @{}
    foreach ($line in (dsregcmd.exe /status)) {
        if ($line -match '^\s*(\w+)\s*:\s*(.*?)\s*$' -and $wanted -contains $Matches[1]) { $state[$Matches[1]] = $Matches[2] }
    }
    if (-not $state.ContainsKey('AzureAdJoined')) { throw 'dsregcmd gave an answer I could not read' }
    $state
}

function ConvertFrom-RefusedEvent {
    # Intune sent a setting and Windows couldn't do it. Pulls out which one and why.
    # 404 and 454 give the full address. 824 and 827 give the name, and say plainly what was wrong.
    param($LogEvent)

    $text = "$($LogEvent.Message)"
    if (@(824, 827) -contains $LogEvent.Id) {
        if ($text -notmatch 'Policy:\s*\(([^)]*)\).*?Area:\s*\(([^)]*)\)') { return }
        return @{
            Name     = "$($Matches[2])/$($Matches[1])"
            ForUser  = $false
            Reason   = if ($LogEvent.Id -eq 824) { 'Windows says it is a setting for a person, sent to the whole PC.' } else { 'Windows says its licence does not cover it.' }
            Cause    = if ($LogEvent.Id -eq 824) { 'Scope' } else { 'Edition' }
            NotThere = $false
            When     = $LogEvent.TimeCreated
        }
    }

    $values = @($LogEvent.Properties | ForEach-Object { "$($_.Value)" })
    $path = ''
    $reason = ''
    if ($text -match '\((\./(?:User|Device|Vendor)/[^)]*)\)(.*)$') {
        $path = $Matches[1]
        if ($Matches[2] -match '\((.+)\)\.?\s*$') { $reason = $Matches[1] }
    }
    else { $path = "$($values | Where-Object { $_ -match '^\./(User|Device|Vendor)/' } | Select-Object -First 1)" }
    if (-not $path) { return }

    # The same "isn't there" answer, as the numbers Windows uses for it, so it works in any language.
    $missing = @('-2147024894', '2147942402', '2248146946', '-2046820350')
    $notThere = $reason -match 'cannot find' -or @($values | Where-Object { $missing -contains $_ }).Count -gt 0

    @{
        Name     = $path -replace '^\./(User/|Device/)?Vendor/MSFT/', '' -replace '^Policy/Config/', ''
        ForUser  = $path -match '^\./User/'
        Reason   = $reason
        NotThere = $notThere
        When     = $LogEvent.TimeCreated
    }
}

function Get-SettingList {
    # The settings Windows has taken in from Intune, for the PC or for one person.
    param([string] $Who)

    $list = @{}
    foreach ($area in Read-SubKey "SOFTWARE\Microsoft\PolicyManager\current\$Who") {
        $values = Read-Key "SOFTWARE\Microsoft\PolicyManager\current\$Who\$($area.PSChildName)"
        foreach ($entry in $values.PSObject.Properties) {
            # Windows keeps notes next to each setting. The winning provider note means a manager set it.
            if ($entry.Name -match '^(.+)_WinningProvider$') {
                $name = $Matches[1]
                $list["$($area.PSChildName)/$name"] = "$($values.$name)"
            }
        }
    }
    $list
}

function Get-AppName {
    # Intune's app helper writes app names in its log. Without them, all we have is an id.
    $names = @{}
    foreach ($file in 'IntuneManagementExtension.log', 'AppWorkload.log') {
        $path = Join-Path $env:ProgramData "Microsoft\IntuneManagementExtension\Logs\$file"
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $text = Get-Content -LiteralPath $path -Raw -ErrorAction SilentlyContinue
        foreach ($found in [regex]::Matches("$text", '\\?"Id\\?":\\?"([0-9a-fA-F-]{36})\\?",\\?"Name\\?":\\?"(.*?)\\?"')) {
            $names[$found.Groups[1].Value.ToLowerInvariant()] = $found.Groups[2].Value
        }
    }
    $names
}

function Get-AppList {
    # How each Win32 app got on, from the notes the app helper keeps in the registry.
    $root = 'SOFTWARE\Microsoft\IntuneManagementExtension\Win32Apps'
    $names = Get-AppName
    $newest = @{}

    foreach ($owner in Read-SubKey $root) {
        if ($owner.PSChildName -notmatch '^[0-9a-fA-F-]{36}$') { continue }
        foreach ($app in Read-SubKey "$root\$($owner.PSChildName)") {
            if ($app.PSChildName -notmatch '^([0-9a-fA-F-]{36})_(\d+)$') { continue }
            $id = $Matches[1].ToLowerInvariant()
            $revision = [int] $Matches[2]
            $key = "$($owner.PSChildName)/$id"
            if ($newest.ContainsKey($key) -and $newest[$key].Revision -ge $revision) { continue }

            $note = @{}
            foreach ($part in 'ComplianceStateMessage', 'EnforcementStateMessage') {
                $raw = (Read-Key "$root\$($owner.PSChildName)\$($app.PSChildName)\$part").$part
                if ($raw) { $note[$part] = ConvertFrom-Json $raw }
            }
            $newest[$key] = @{
                Revision   = $revision
                Id         = $id
                Name       = $names[$id]
                State      = [int] $note['EnforcementStateMessage'].EnforcementState
                Code       = [long] $note['EnforcementStateMessage'].ErrorCode
                Applies    = [int] $note['ComplianceStateMessage'].Applicability
                Installed  = $note['ComplianceStateMessage'].ComplianceState -eq 1
            }
        }
    }
    @($newest.Values | Sort-Object { "$($_.Name)" }, { $_.Id })
}

function Get-LapsPolicy {
    # Windows looks in these places in this order and uses the first one that has anything in it.
    $places = @(
        @{ Name = 'Intune'; Path = 'SOFTWARE\Microsoft\Policies\LAPS' }
        @{ Name = 'Group Policy'; Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\LAPS' }
    )
    foreach ($place in $places) {
        $values = Read-Key $place.Path
        if (@($values.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }).Count -gt 0) {
            return @{ From = $place.Name; Backup = [int] $values.BackupDirectory }
        }
    }
    @{ From = $null; Backup = 0 }
}

function Get-Me {
    # Which account this is running as. The name is only compared, never kept.
    $me = [Security.Principal.WindowsIdentity]::GetCurrent()
    @{
        Name  = $me.Name
        Sid   = $me.User.Value
        Admin = ([Security.Principal.WindowsPrincipal] $me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
}

function Get-PcEvidence {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    param([datetime] $Now)

    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC with the problem. To see what it does, add -Demo.' }
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        throw 'This is the 32-bit PowerShell, which sees a different registry. Open the normal PowerShell and run it again.'
    }

    $since = $Now.AddDays(-$script:DaysBack)
    $me = Get-Me

    @{
        Admin    = $me.Admin

        Windows  = Read-Part {
            $about = Read-Key 'SOFTWARE\Microsoft\Windows NT\CurrentVersion'
            $computer = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
            @{
                PcName     = $env:COMPUTERNAME
                Edition    = $about.EditionID
                Version    = $about.DisplayVersion
                Build      = "$($about.CurrentBuild).$($about.UBR)"
                SMode      = (Read-Key 'SYSTEM\CurrentControlSet\Control\CI\Policy').SkuPolicyRequired -eq 1
                Virtual    = "$($computer.Manufacturer) $($computer.Model)" -match 'Virtual|VMware|KVM|QEMU|Xen|Parallels'
                OtherLogin = [bool] ($computer.UserName -and $computer.UserName -ne $me.Name)
            }
        }

        Join     = Read-Part { Get-JoinState }

        Managers = Read-Part -List { @(Read-SubKey 'SOFTWARE\Microsoft\Enrollments' | ForEach-Object { (Read-Key "SOFTWARE\Microsoft\Enrollments\$($_.PSChildName)").ProviderID } | Where-Object { $_ }) }

        CheckIn  = Read-Part {
            $log = @(Read-Log -Name $script:MdmLog -Id 11, 76, 404, 454, 824, 827 -Since $since)
            @{
                Last       = ($log | Where-Object Id -EQ 11 | Select-Object -First 1).TimeCreated
                JoinFailed = ($log | Where-Object Id -EQ 76 | Select-Object -First 1).TimeCreated
                Refused    = @($log | Where-Object { @(404, 454, 824, 827) -contains $_.Id } | ForEach-Object { ConvertFrom-RefusedEvent $_ })
            }
        }

        Settings = Read-Part { @{ Pc = (Get-SettingList 'device'); Person = (Get-SettingList $me.Sid) } }

        Helper   = Read-Part {
            $service = Get-Service -Name IntuneManagementExtension -ErrorAction SilentlyContinue
            $file = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Intune Management Extension\Microsoft.Management.Services.IntuneWindowsAgent.exe'
            @{
                Installed = [bool] $service
                Running   = "$($service.Status)" -eq 'Running'
                Version   = if (Test-Path -LiteralPath $file) { (Get-Item -LiteralPath $file).VersionInfo.FileVersion }
            }
        }

        Apps     = Read-Part -List { Get-AppList }

        Restart  = Read-Part {
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
        }

        Laps     = Read-Part { Get-LapsPolicy }

        LapsLog  = Read-Part -List {
            @(Read-Log -Name $script:LapsLog -Id 10005, 10013, 10018, 10025, 10026, 10027, 10028, 10029, 10032, 10059 -Since $since |
                    ForEach-Object { @{ Id = $_.Id; When = $_.TimeCreated } })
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

function Get-Count { param([int] $Number, [string] $One) if ($Number -eq 1) { "1 $One" } else { "$Number ${One}s" } }

function Get-Ago {
    param([datetime] $When, [datetime] $Now)
    $gap = $Now - $When
    if ($gap.TotalMinutes -lt 2) { 'just now' }
    elseif ($gap.TotalHours -lt 2) { "$([math]::Floor($gap.TotalMinutes)) minutes ago" }
    elseif ($gap.TotalDays -lt 2) { "$([math]::Floor($gap.TotalHours)) hours ago" }
    else { "$([math]::Floor($gap.TotalDays)) days ago" }
}

function Join-Name {
    param([string[]] $Name, [int] $Max = 3)
    $shown = @($Name | Select-Object -First $Max)
    if ($Name.Count -gt $Max) { "$($shown -join ', ') and $($Name.Count - $Max) more" } else { $shown -join ', ' }
}

function Find-NotManaged {
    # If Intune isn't managing the PC, nothing else matters yet.
    param($Pc)

    if (-not $Pc.Managers.Ok -or $Pc.Managers.Value -contains 'MS DM Server') { return }

    $join = $Pc.Join.Value
    $signIn = "$script:Learn/en-us/troubleshoot/mem/intune/device-enrollment/troubleshoot-windows-auto-enrollment"
    if ($join.AzureAdJoined -eq 'YES') {
        $items = @()
        if ($Pc.CheckIn.Value.JoinFailed) { $items += New-Note 'Windows tried to sign up and failed' "last on $($Pc.CheckIn.Value.JoinFailed.ToString('d MMM, HH:mm')). It's event 76 in the DeviceManagement log." }
        return New-Finding -Rank 1 -Text "This PC is joined to Entra, but Intune isn't managing it" -Why 'So no policy or app can land.' -Items $items -Do @(
            'In Intune, look at automatic enrolment. The MDM user scope has to cover this person.'
            'Check the person has an Intune licence.'
            'Then sign out of Windows and back in, and run this again.'
        ) -Link $signIn -LinkText 'Fix automatic enrolment'
    }
    $why = 'So no policy or app can land.'
    if ($join.WorkplaceJoined -eq 'YES') { $why = 'A work account was added, but the PC itself was never enrolled.' }
    New-Finding -Rank 1 -Text "Intune isn't managing this PC" -Why $why -Do @(
        'If it should be managed, open Settings, Accounts, Access work or school, and connect the work account there.'
        "If this is your own PC and you're only trying the tool, this is the right answer."
    ) -Link "$script:Learn/windows/client-management/mdm-diagnose-enrollment" -LinkText 'How Windows enrols'
}

function Find-CheckIn {
    param($Pc, [datetime] $Now)

    if ("$($Pc.Join.Value.DeviceAuthStatus)" -match 'disabled or deleted') {
        New-Finding -Rank 5 -Text 'Entra says this PC is disabled or deleted' -Why "Until that's fixed, sign-ins from it fail and LAPS can't save a password." -Do @(
            'Find the PC in the Entra admin centre, under Devices. If it is only disabled, enable it.'
            'If it is gone, the PC has to leave and join again. Back up first, and check you have a local admin account that works.'
        ) -Link "$script:Learn/entra/identity/devices/troubleshoot-device-dsregcmd" -LinkText 'What the join checks mean'
    }

    $last = $Pc.CheckIn.Value.Last
    if ($last -and ($Now - $last).TotalHours -gt 24) {
        New-Finding -Rank 10 -Text "This PC hasn't checked in with Intune for over a day" -Why "Last seen $(Get-Ago $last $Now). Nothing new can arrive until it does." -Do @(
            'Open Settings, Accounts, Access work or school, pick the account, then Info, then Sync.'
            'If the sync fails, look at the internet connection, the proxy and the clock on the PC.'
        ) -Link "$script:Learn/en-us/troubleshoot/mem/intune/device-configuration/troubleshoot-policies-in-microsoft-intune" -LinkText 'When a PC stops checking in'
    }
}

function Find-Restart {
    param($Pc, [object[]] $Waiting = @())

    if (-not $Pc.Restart.Value -and $Waiting.Count -eq 0) { return }
    $why = if ($Pc.Restart.Value) { 'Windows is waiting for one.' } else { Join-Name @($Waiting | ForEach-Object { Get-AppLabel $_ }) }
    $text = if ($Waiting.Count) { "Restart the PC, $(Get-Count $Waiting.Count 'app') can't finish without it" } else { 'Restart the PC' }
    New-Finding -Rank 15 -Text $text -Why $why -Items @($Waiting | ForEach-Object { New-Note (Get-AppLabel $_) 'waiting for a restart' }) -Do @(
        'Use Restart, not Shut down. Then give it ten minutes and run this again.'
    )
}

function Find-Person {
    param($Pc)

    if (-not $Pc.Join.Ok -or $Pc.Windows.Value.OtherLogin) { return }
    if ($Pc.Join.Value.AzureAdPrt -eq 'NO' -and $Pc.Join.Value.AzureAdJoined -eq 'YES') {
        New-Finding -Rank 20 -Text "Whoever is signed in to Windows isn't signed in with a working work account" -Why "Settings and apps meant for a person can't find them." -Do @(
            'Sign in to Windows with the work account, not a local one.'
            "If it is the work account, lock the PC and unlock it while it's online, then run this again."
        ) -Link "$script:Learn/entra/identity/devices/troubleshoot-device-dsregcmd" -LinkText 'What AzureAdPrt means'
    }
}

function Get-SettingTrap {
    # What Microsoft's tables say about a setting on this edition, if we know it.
    param([string] $Name, $Pc)

    $known = $script:KnownSettings[$Name]
    if (-not $known) { return }
    @{
        WrongEdition = $known.NoPro -and $Pc.Windows.Value.Edition -match '^(Professional|Core)'
        UserOnly     = $known.UserOnly
    }
}

function Find-Asked {
    # A straight answer on the one setting someone asked about.
    param($Pc, [string] $Asked)

    if (-not $Pc.Settings.Ok) { return }
    $short = ($Asked.Trim() -split '/')[-1]
    $landed = @(
        foreach ($who in 'Pc', 'Person') {
            foreach ($name in $Pc.Settings.Value[$who].Keys) {
                if (($name -split '/')[-1] -eq $short) { @{ Who = $who; Name = $name; Value = $Pc.Settings.Value[$who][$name] } }
            }
        }
    )
    if ($landed.Count) {
        $items = foreach ($one in $landed) {
            $value = $one.Value
            if ($value.Length -gt 120) { $value = $value.Substring(0, 120) + '...' }
            New-Note $one.Name "$(if ($one.Who -eq 'Pc') { 'for the whole PC' } else { 'for this person' }), set to $value"
        }
        $name = $landed[0].Name
        $trap = Get-SettingTrap $name $Pc
        if ($trap.WrongEdition) {
            return New-Finding -Rank 2 -Text 'The setting you asked about arrived, but this Windows edition ignores it' -Why $short -Items $items -Do @(
                "Microsoft lists it for Enterprise and Education, not for this edition. Upgrade the PC, or drop the setting."
            ) -Link (Get-SettingPage $name) -LinkText "Microsoft's page on it"
        }
        return New-Finding -Rank 2 -Text 'The setting you asked about did land on this PC' -Why $short -Items $items -Do @(
            "So Intune did its part. If Windows still doesn't behave, sign out and back in, then check the setting does what you think it does."
        ) -Link (Get-SettingPage $name) -LinkText "Microsoft's page on it"
    }

    $name = @($script:KnownSettings.Keys | Where-Object { ($_ -split '/')[-1] -eq $short })[0]
    $refused = @($Pc.CheckIn.Value.Refused | Where-Object { ($_.Name -split '/')[-1] -eq $short } | Sort-Object { $_.When } -Descending)[0]
    if (-not $name -and $refused) { $name = $refused.Name }
    $trap = Get-SettingTrap "$name" $Pc
    $items = @()
    if ($refused) { $items += New-Note $refused.Name "refused on $($refused.When.ToString('d MMM, HH:mm')). $($refused.Reason)" }
    $do = @()
    if ($trap.WrongEdition) { $do += "Microsoft lists it for Enterprise and Education, not for this Windows edition. Upgrade the PC, or drop the setting." }
    if ($trap.UserOnly) { $do += 'It only works for a person, not for a whole PC. Check the policy uses the user version of it, and that the person is signed in with their work account.' }
    if (-not $refused -and -not $trap.WrongEdition) { $do += "I saw no refusal, so it may never have been sent. In Intune, open the policy and check it's assigned to this PC or person, and that no filter leaves them out." }
    elseif ($refused -and -not $do) { $do += "Look the reason up on Microsoft's page, and check the value you're sending is one it accepts." }
    New-Finding -Rank 2 -Text "The setting you asked about isn't on this PC" -Why $short -Items $items -Do $do -Link (Get-SettingPage "$name") -LinkText "Microsoft's page on it"
}

function Get-SettingPage {
    param([string] $Name)
    $area = ($Name -split '/')[0]
    if ($script:KnownSettings.ContainsKey($Name)) { "$script:Learn/windows/client-management/mdm/policy-csp-$($area.ToLowerInvariant())" }
    else { "$script:Learn/en-us/windows/client-management/mdm/policy-configuration-service-provider" }
}

function Find-Refused {
    param($Pc, [string] $Asked)

    $short = ("$Asked".Trim() -split '/')[-1]
    # One line per setting, newest try only. Windows can log one refusal twice, and only one of the two
    # says why, so remember the cause by name.
    $newest = @{}
    $cause = @{}
    foreach ($one in @($Pc.CheckIn.Value.Refused | Sort-Object { $_.When }, { [bool] $_.Cause })) {
        if ($short -and ($one.Name -split '/')[-1] -eq $short) { continue }
        $newest[$one.Name] = $one
        if ($one.Cause) { $cause[$one.Name] = $one.Cause }
    }
    if ($newest.Count -eq 0) { return }

    $edition = [System.Collections.Generic.List[object]]::new()
    $person = [System.Collections.Generic.List[object]]::new()
    $missing = [System.Collections.Generic.List[object]]::new()
    $other = [System.Collections.Generic.List[object]]::new()
    foreach ($one in $newest.Values | Sort-Object { $_.Name }, { $_.ForUser }) {
        $trap = Get-SettingTrap $one.Name $Pc
        if ($trap.WrongEdition -or $cause[$one.Name] -eq 'Edition') { $edition.Add($one) }
        elseif (($trap.UserOnly -and -not $one.ForUser) -or $cause[$one.Name] -eq 'Scope') { $person.Add($one) }
        elseif ($one.NotThere) { $missing.Add($one) }
        else { $other.Add($one) }
    }

    if ($edition.Count) {
        $do = @(
            if (@($edition | Where-Object { (Get-SettingTrap $_.Name $Pc).WrongEdition }).Count) { 'Microsoft lists these for Enterprise and Education. Move the PC to Enterprise, or take the setting out of the policy for Pro PCs.' }
            else { "Windows turned these down because of its edition or licence. Look up which editions each one needs, then change the edition or leave this PC out of the policy." }
        )
        if (@($edition | Where-Object { -not $_.ForUser -and (Get-SettingTrap $_.Name $Pc).UserOnly }).Count) {
            $do += 'If you do move to Enterprise, send the user version of it. This one went to the PC, and it only works for a person.'
        }
        New-Finding -Rank 30 -Text "$(Get-Count $edition.Count 'setting') won't work on this edition of Windows" -Why (Join-Name @($edition | ForEach-Object { $_.Name })) -Items (Format-Refused $edition) -Do $do -Link (Get-SettingPage $edition[0].Name) -LinkText 'Which editions each setting needs'
    }
    if ($person.Count) {
        New-Finding -Rank 31 -Text "$(Get-Count $person.Count 'setting') went to the PC, but only works for a person" -Why (Join-Name @($person | ForEach-Object { $_.Name })) -Items (Format-Refused $person) -Do @(
            'In the policy, use the user version of the setting. In the settings catalog it has (User) after its name.'
        ) -Link "$script:Learn/mem/intune/configuration/settings-catalog" -LinkText 'Settings for a PC and settings for a person'
    }
    if ($other.Count) {
        New-Finding -Rank 35 -Text "Windows refused $(Get-Count $other.Count 'setting')" -Why (Join-Name @($other | ForEach-Object { $_.Name })) -Items (Format-Refused $other) -Do @(
            "Open the policy in Intune, find the setting under per-setting status, and check the value against Microsoft's page."
            'If the refusal is a few days old and the PC has checked in since, it may already be sorted.'
        ) -Link "$script:Learn/en-us/windows/client-management/mdm/policy-configuration-service-provider" -LinkText "Look the setting up"
    }
    if ($missing.Count) {
        New-Finding -Rank 90 -Text "Windows couldn't find $(Get-Count $missing.Count 'thing') Intune asked about" -Why "This can be harmless, so leave it till last." -Items (Format-Refused $missing) -Do @(
            "Only chase one of these if it's the setting you're missing."
        ) -Link "$script:Learn/en-us/training/modules/troubleshoot-intune-devices/5-logs-diagnostics-investigation" -LinkText 'Reading the DeviceManagement log'
    }
}

function Format-Refused {
    param([object[]] $List)
    foreach ($one in $List | Sort-Object { $_.Name }) {
        $for = if ($one.ForUser) { 'for the person' } else { 'for the PC' }
        New-Note $one.Name "$for, $($one.When.ToString('d MMM, HH:mm')). $($one.Reason)".Trim()
    }
}

function Get-AppLabel { param($App) if ($App.Name) { $App.Name } else { "App $($App.Id)" } }

$script:AppCodes = @{
    '0x87D1041C' = "it installed, but Intune's check couldn't find it afterwards"
    '0x00000643' = 'the installer gave its general "something went wrong" (1603)'
    '0x00000652' = 'another install was already running (1618)'
    '0x00000666' = 'another version is already installed (1638)'
    '0x00000653' = "the installer couldn't open its own package (1619)"
    '0x00000659' = 'a policy on this PC blocks the install (1625)'
}

$script:AppMisses = @{
    1000 = "it doesn't fit this processor"
    1001 = 'not enough disk space'
    1002 = 'this Windows version is too old for it'
    1003 = 'not enough memory'
    1004 = 'not enough processors'
    1005 = 'the processor is too slow'
    1006 = 'a file rule said no'
    1007 = 'a registry rule said no'
    1008 = 'a script rule said no'
    1010 = 'an assignment filter leaves this PC out'
}

function Get-AppProblem {
    # Puts one app in a pile. The numbers are the ones the app helper writes in the registry.
    param($App)
    $hex = '0x{0:X8}' -f ($App.Code -band 0xFFFFFFFFL)
    if (@(1006, 1011, 1013, 2008, 2011, 6002, 6010) -contains $App.State) { 'Restart' }
    elseif ($App.Installed) { 'Fine' }
    elseif ($App.State -ge 5000 -and $App.State -lt 6000) { if ($hex -eq '0x87D1041C') { 'NotFound' } else { 'Failed' } }
    elseif ($App.State -eq 3000 -or $App.Applies -ne 0) { 'Skipped' }
    elseif (@(6001, 6003, 6005, 6012) -contains $App.State) { 'NeedsOther' }
    elseif ($App.State -ge 2000 -and $App.State -lt 3000) { 'Busy' }
    elseif ($App.State -ge 1000 -and $App.State -lt 2000) { 'Fine' }
    else { 'Unclear' }
}

function Find-Helper {
    param($Pc)

    $helper = $Pc.Helper.Value
    if (-not $Pc.Helper.Ok) { return }
    $page = "$script:Learn/en-us/intune/device-management/tools/management-extension-windows"
    $why = if ($Pc.Windows.Value.SMode) { "This PC is in S mode, and the app helper can't run there." }
    elseif ($Pc.Windows.Value.Edition -match '^Core') { "This is Windows Home, and the app helper doesn't support it." }
    if ($why) {
        return New-Finding -Rank 50 -Text "Win32 apps and scripts can't run on this kind of Windows" -Why $why -Do @('Move the PC to Pro or Enterprise, or switch S mode off, before you send it Win32 apps.') -Link $page -LinkText 'What the app helper needs'
    }
    if ($helper.Installed -and -not $helper.Running) {
        return New-Finding -Rank 50 -Text "Intune's app helper isn't running" -Why 'Win32 apps and scripts wait for it.' -Do @(
            'Start the service called Microsoft Intune Management Extension, or restart the PC.'
        ) -Link $page -LinkText 'About the app helper'
    }
    $version = $helper.Version -as [version]
    if ($version -and $version -lt [version] '1.58.103.0') {
        New-Finding -Rank 50 -Text "Intune's app helper is too old" -Why "It's version $($helper.Version). Microsoft wants 1.58.103.0 or later." -Do @(
            "It should update itself, so check the PC can reach Intune's addresses through your firewall."
        ) -Link $page -LinkText 'About the app helper'
    }
}

function Find-App {
    param([hashtable] $Pile)

    $page = "$script:Learn/en-au/intune/app-management/deployment/troubleshoot-win32"
    if ($Pile.NotFound) {
        New-Finding -Rank 51 -Text "$(Get-Count $Pile.NotFound.Count 'app') installed, but Intune can't tell" -Why (Join-Name @($Pile.NotFound | ForEach-Object { Get-AppLabel $_ })) -Items @(
            $Pile.NotFound | ForEach-Object { New-Note (Get-AppLabel $_) $script:AppCodes['0x87D1041C'] }
        ) -Do @(
            "Open the app in Intune and fix its detection rule. Compare the path, version or registry key with what's really on this PC."
            "Until then Intune may keep trying, about once a day."
        ) -Link "$script:Learn/mem/intune/apps/app-install-error-codes" -LinkText 'About error 0x87D1041C'
    }
    if ($Pile.Failed) {
        New-Finding -Rank 52 -Text "$(Get-Count $Pile.Failed.Count 'app') failed to install" -Why (Join-Name @($Pile.Failed | ForEach-Object { Get-AppLabel $_ })) -Items @(
            foreach ($app in $Pile.Failed) {
                $hex = '0x{0:X8}' -f ($app.Code -band 0xFFFFFFFFL)
                $reason = $script:AppCodes[$hex]
                if (-not $reason -and $app.State -eq 5003) { $reason = "it couldn't be downloaded" }
                if (-not $reason) { $reason = 'no plain meaning for this one yet' }
                New-Note (Get-AppLabel $app) "$reason. Code $hex"
            }
        ) -Do @(
            'Run the same install command by hand on a test PC, as the system account if the app installs that way.'
            'The full story is in AppWorkload.log, in C:\ProgramData\Microsoft\IntuneManagementExtension\Logs.'
        ) -Link $page -LinkText 'Sort out a Win32 app'
    }
    if ($Pile.NeedsOther) {
        New-Finding -Rank 53 -Text "$(Get-Count $Pile.NeedsOther.Count 'app') waiting on another app" -Why (Join-Name @($Pile.NeedsOther | ForEach-Object { Get-AppLabel $_ })) -Items @(
            $Pile.NeedsOther | ForEach-Object { New-Note (Get-AppLabel $_) "an app it depends on didn't go in" }
        ) -Do @('Open the app in Intune, look at its dependencies, and fix that one first.') -Link $page -LinkText 'Sort out a Win32 app'
    }
    if ($Pile.Skipped) {
        New-Finding -Rank 54 -Text "$(Get-Count $Pile.Skipped.Count 'app') skipped, because this PC doesn't meet a rule" -Why (Join-Name @($Pile.Skipped | ForEach-Object { Get-AppLabel $_ })) -Items @(
            foreach ($app in $Pile.Skipped) {
                $reason = $script:AppMisses[$app.Applies]
                if (-not $reason) { $reason = 'a requirement said no' }
                New-Note (Get-AppLabel $app) $reason
            }
        ) -Do @("If this PC should have it, change the rule on the app's requirements page or in its filter. If not, all is well.") -Link "$script:Learn/mem/intune/apps/apps-win32-add" -LinkText 'About requirement rules'
    }
}

function Find-Laps {
    param($Pc, [datetime] $Now)

    if (-not $Pc.Laps.Ok -or $Pc.Laps.Value.From -ne 'Intune') { return }
    $page = "$script:Learn/entra/identity/devices/howto-manage-local-admin-passwords"
    $guide = "$script:Learn/en-us/troubleshoot/windows-server/windows-security/windows-laps-troubleshooting-guidance"

    if ($Pc.Laps.Value.Backup -eq 0) {
        return New-Finding -Rank 60 -Text "LAPS is here, but it isn't told where to save the password" -Why "So Intune can say it worked while there's no password to find." -Do @(
            'In the LAPS policy, set the backup directory to Microsoft Entra ID. Left alone, it saves the password nowhere.'
        ) -Link "$script:Learn/windows-server/identity/laps/laps-management-policy-settings" -LinkText 'LAPS settings and their defaults'
    }
    if ($Pc.Laps.Value.Backup -ne 1 -or -not $Pc.LapsLog.Ok) { return }

    $log = @($Pc.LapsLog.Value | Sort-Object { $_.When } -Descending)
    $saved = @($log | Where-Object { $_.Id -eq 10029 })[0]
    # A failed round writes a general 10005 as well, so look for the one that names the cause first.
    $failed = @($log | Where-Object { @(10018, 10029, 10005) -notcontains $_.Id })[0]
    if (-not $failed) { $failed = @($log | Where-Object { $_.Id -eq 10005 })[0] }
    if ($saved -and (-not $failed -or $saved.When -ge $failed.When)) { return }

    if (-not $failed) {
        return New-Finding -Rank 60 -Text "The LAPS policy landed, but I see no password saved yet" -Why "Those are two separate steps, so Intune can say 'Succeeded' before there's a password." -Do @(
            'LAPS does its round once an hour. Wait for the next one, or run Invoke-LapsPolicyProcessing in PowerShell as administrator.'
            'Then look for event 10029 in the LAPS log. That is the one that means the password was saved.'
        ) -Link "$script:Learn/windows-server/identity/laps/laps-scenarios-azure-active-directory" -LinkText 'LAPS with Entra ID'
    }

    $when = $failed.When.ToString('d MMM, HH:mm')
    switch ($failed.Id) {
        10013 {
            $why = "The admin account it should look after isn't on this PC."
            $do = @('Check the account name in the LAPS policy, spaces included. LAPS only makes the account for you from Windows 11 24H2 on, and only if you ask it to.')
        }
        10025 {
            $why = "This PC couldn't reach Entra to save the password."
            $do = @('Check the PC can reach enterpriseregistration.windows.net, also through the proxy the system account uses.')
        }
        10027 {
            $why = "It couldn't make a password that fits the rules on this PC."
            $do = @('Compare the length and complexity in the LAPS policy with your password policy. They have to agree.')
        }
        default {
            $why = 'Entra turned the password away, or never answered.'
            $do = @(
                "In the Entra admin centre, open Devices, Device settings, and check LAPS is switched on. It's off until somebody turns it on."
                "If it's on, check the PC isn't disabled or deleted there."
            )
        }
    }
    New-Finding -Rank 60 -Text "The LAPS policy landed, but the password couldn't be saved" -Why $why -Items @(New-Note "Event $($failed.Id) in the LAPS log" $when) -Do $do -Link $(if (@(10013, 10025, 10027) -contains $failed.Id) { $guide } else { $page }) -LinkText 'LAPS with Entra ID'
}

function Get-Diagnosis {
    # Takes the evidence and gives back what to look at, what is fine and what we couldn't see.
    param($Pc, [datetime] $Now, [string] $Asked)

    $fine = [System.Collections.Generic.List[string]]::new()
    $unseen = [System.Collections.Generic.List[object]]::new()

    $parts = [ordered]@{
        Windows  = 'What Windows this is'
        Join     = 'How the PC is joined'
        Managers = 'Whether Intune manages it'
        CheckIn  = 'Check-ins and refused settings'
        Settings = 'Which settings arrived'
        Helper   = "Intune's app helper"
        Apps     = 'How the apps got on'
        Restart  = 'Whether a restart is due'
        Laps     = 'The LAPS policy'
        LapsLog  = 'What LAPS did'
    }
    foreach ($part in $parts.Keys) {
        if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $parts[$part] $Pc[$part].Problem)) }
    }

    $blocked = @(Find-NotManaged -Pc $Pc)
    if ($blocked.Count) { return @{ Findings = $blocked; Fine = $fine; Unseen = $unseen } }

    # Reads that worked but may not be the whole truth.
    if ($Pc.CheckIn.Ok -and -not $Pc.CheckIn.Value.Last) {
        $unseen.Add((New-Note 'The last check-in' "no check-in in the log for the past $script:DaysBack days$(if (-not $Pc.Admin) { ', but I may need an administrator to see it' }). Settings shows the last sync under Access work or school, Info."))
    }
    if ($Pc.Windows.Value.OtherLogin) {
        $unseen.Add((New-Note 'Settings for the person' "this ran as a different account from the one signed in to Windows, so it can't see theirs. Run it once from their own window too."))
    }
    if ($Pc.Laps.Value.Backup -eq 1 -and $Pc.LapsLog.Ok -and @($Pc.LapsLog.Value | Where-Object { $null -ne $_ }).Count -eq 0 -and -not $Pc.Admin) {
        $unseen.Add((New-Note 'What LAPS did' 'the log looked empty, but it may need an administrator.'))
    }

    $pile = @{}
    foreach ($app in @($Pc.Apps.Value | Where-Object { $null -ne $_ })) {
        if (-not $app) { continue }
        $kind = Get-AppProblem $app
        if (-not $pile.ContainsKey($kind)) { $pile[$kind] = [System.Collections.Generic.List[object]]::new() }
        $pile[$kind].Add($app)
    }

    $findings = @(
        if ($Asked) { Find-Asked -Pc $Pc -Asked $Asked }
        Find-CheckIn -Pc $Pc -Now $Now
        Find-Restart -Pc $Pc -Waiting @($pile.Restart | Where-Object { $_ })
        Find-Person -Pc $Pc
        Find-Refused -Pc $Pc -Asked $Asked
        Find-Helper -Pc $Pc
        Find-App -Pile $pile
        Find-Laps -Pc $Pc -Now $Now
    ) | Sort-Object -Property Rank

    if ($Pc.Managers.Ok) { $fine.Add('Intune manages this PC.') }
    if ($Pc.Join.Value.AzureAdJoined -eq 'YES') { $fine.Add("It's joined to Entra.") }
    $last = $Pc.CheckIn.Value.Last
    if ($last -and ($Now - $last).TotalHours -le 24) { $fine.Add("It last checked in $(Get-Ago $last $Now).") }
    if ($Pc.Settings.Ok) { $fine.Add("$(Get-Count $Pc.Settings.Value.Pc.Count 'setting') landed for the PC, and $($Pc.Settings.Value.Person.Count) for the person running this.") }
    if ($Pc.Helper.Value.Running) { $fine.Add("The app helper is running, version $($Pc.Helper.Value.Version).") }
    elseif ($Pc.Helper.Ok -and -not $Pc.Helper.Value.Installed) { $fine.Add("The app helper isn't installed. That's normal until a Win32 app or a script is assigned.") }
    if ($pile.Fine) { $fine.Add("$(Get-Count $pile.Fine.Count 'Win32 app') went in fine.") }
    if ($pile.Busy) { $fine.Add("$(Get-Count $pile.Busy.Count 'Win32 app') still on the way.") }
    if ($pile.Unclear) { $unseen.Add((New-Note (Get-Count $pile.Unclear.Count 'Win32 app') "no clear result yet: $(Join-Name @($pile.Unclear | ForEach-Object { Get-AppLabel $_ }))")) }
    if ($Pc.Laps.Ok -and -not $Pc.Laps.Value.From) { $fine.Add('There is no LAPS policy here. If you expected one, treat it as a policy that never arrived.') }
    if ($Pc.Laps.Value.Backup -eq 1 -and @($Pc.LapsLog.Value | Where-Object { $_.Id -eq 10029 }).Count -and -not @($findings | Where-Object Rank -EQ 60).Count) { $fine.Add('LAPS has saved a password in Entra.') }
    if ($Pc.Windows.Value.Virtual) { $fine.Add("It's a virtual machine. Everything here still counts, but Autopilot's self-deploying mode doesn't work on one.") }

    @{ Findings = @($findings); Fine = $fine; Unseen = $unseen }
}

# ---- The page ----

function Protect { param([string] $Text) [System.Net.WebUtility]::HtmlEncode($Text) }

function ConvertTo-Page {
    param($Pc, [hashtable] $Diagnosis, [datetime] $Now, [switch] $Demo)

    $findings = @($Diagnosis.Findings)
    $unseen = @($Diagnosis.Unseen)
    $pcName = Protect "$($Pc.Windows.Value.PcName)"
    if (-not $pcName) { $pcName = 'This PC' }

    if ($findings.Count -gt 0) {
        $headline = "${pcName}: $(Get-Count $findings.Count 'thing') to look at"
        $purpose = "For when a policy or app isn't landing. Start at the top, because an early one can cause a later one. Click a line for what to do."
    }
    else {
        $headline = "${pcName}: nothing wrong that I can see from here"
        $purpose = "So the reason is probably in Intune itself. Start with whether the policy or app is really assigned to this PC or person."
    }

    $page = [System.Text.StringBuilder]::new()
    $add = { param($Line) $null = $page.AppendLine($Line) }

    & $add '<!DOCTYPE html>'
    & $add '<html lang="en-GB"><head><meta charset="utf-8">'
    & $add '<meta name="viewport" content="width=device-width, initial-scale=1">'
    & $add '<meta name="robots" content="noindex">'
    & $add "<title>Intune fault finder: $pcName</title>"
    & $add "<style>$script:ReportStyle</style></head><body><main>"

    if ($Demo) { & $add '<p class="demo">Demo. This PC and everything on it are made up.</p>' }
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
    if ($Diagnosis.Fine.Count -gt 0) {
        & $add "<details><summary><b>$($Diagnosis.Fine.Count)</b> $(if ($Diagnosis.Fine.Count -eq 1) { 'thing looks' } else { 'things look' }) fine</summary><div class=""more""><ul>"
        foreach ($line in $Diagnosis.Fine) { & $add "<li>$(Protect $line)</li>" }
        & $add '</ul></div></details>'
    }
    & $add "<details><summary><b>$($unseen.Count)</b> $(if ($unseen.Count -eq 1) { 'thing' } else { 'things' }) couldn't be checked, and $($script:NotCovered.Count) more this tool never looks at</summary><div class=""more"" id=""unchecked"">"
    if ($unseen.Count -gt 0) {
        & $add '<ul>'
        foreach ($item in $unseen) { & $add "<li><b>$(Protect $item.Name)</b>: $(Protect $item.Note)</li>" }
        & $add '</ul>'
        if (-not $Pc.Admin) { & $add '<p>Some of these may work if you run it again as administrator.</p>' }
    }
    & $add '<h3>Look at these in Intune, by hand</h3><ul>'
    foreach ($gap in $script:NotCovered) { & $add "<li>$(Protect $gap)</li>" }
    & $add '</ul></div></details>'

    $windows = $Pc.Windows.Value
    & $add "<details><summary>About this PC, on $($Now.ToString('d MMMM yyyy, HH:mm'))</summary><div class=""more""><p>$(Protect "Windows $($windows.Edition) $($windows.Version), build $($windows.Build)")</p><p>It looked back $script:DaysBack days in the logs$(if ($Pc.Admin) { ', as administrator' }).</p></div></details></div>"

    & $add '<footer>Nothing was changed, this only reads. It names your PC, settings and apps, so keep it private. Free tool from <a href="https://kumimo.dev" rel="noreferrer">kumimo.dev</a>.</footer>'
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

function Get-DemoEvidence {
    # A made-up PC with a few of the usual faults. Same shape as Get-PcEvidence.
    param([datetime] $Now)

    $checked = $Now.AddHours(-3)
    $refused = @(
        @{ Name = 'Experience/AllowWindowsSpotlight'; ForUser = $false; Reason = 'The request is not supported.'; NotThere = $false; When = $checked }
        @{ Name = 'Update/ConfigureDeadlineForFeatureUpdates'; ForUser = $false; Reason = 'The parameter is incorrect.'; NotThere = $false; When = $checked }
        @{ Name = 'Bluetooth/ServicesAllowedList'; ForUser = $false; Reason = 'The system cannot find the file specified.'; NotThere = $true; When = $checked }
    )
    $apps = @(
        @{ Id = '00000000-0000-4000-8000-000000000001'; Name = 'Van Route Planner'; State = 5000; Code = -2016345060; Applies = 0; Installed = $false }
        @{ Id = '00000000-0000-4000-8000-000000000002'; Name = 'Timesheet Desktop'; State = 5000; Code = 1603; Applies = 0; Installed = $false }
        @{ Id = '00000000-0000-4000-8000-000000000003'; Name = 'Label Printer Tools'; State = 2008; Code = 3010; Applies = 0; Installed = $false }
        @{ Id = '00000000-0000-4000-8000-000000000004'; Name = 'PDF Reader'; State = 1000; Code = 0; Applies = 0; Installed = $true }
        @{ Id = '00000000-0000-4000-8000-000000000005'; Name = 'Company Fonts'; State = 1000; Code = 0; Applies = 0; Installed = $true }
    )
    $pcSettings = @{}
    foreach ($number in 1..41) { $pcSettings["Demo/Setting$number"] = '1' }

    @{
        Admin    = $true
        Windows  = @{ Ok = $true; Value = @{ PcName = 'DEMO-LT-07'; Edition = 'Professional'; Version = '24H2'; Build = '26100.1'; SMode = $false; Virtual = $false; OtherLogin = $false } }
        Join     = @{ Ok = $true; Value = @{ AzureAdJoined = 'YES'; DomainJoined = 'NO'; WorkplaceJoined = 'NO'; AzureAdPrt = 'YES'; DeviceAuthStatus = 'SUCCESS' } }
        Managers = @{ Ok = $true; Value = @('MS DM Server') }
        CheckIn  = @{ Ok = $true; Value = @{ Last = $checked; JoinFailed = $null; Refused = $refused } }
        Settings = @{ Ok = $true; Value = @{ Pc = $pcSettings; Person = @{ 'Demo/Mine' = '1' } } }
        Helper   = @{ Ok = $true; Value = @{ Installed = $true; Running = $true; Version = '1.90.0.0' } }
        Apps     = @{ Ok = $true; Value = $apps }
        Restart  = @{ Ok = $true; Value = $true }
        Laps     = @{ Ok = $true; Value = @{ From = 'Intune'; Backup = 1 } }
        LapsLog  = @{ Ok = $true; Value = @(@{ Id = 10028; When = $Now.AddMinutes(-40) }, @{ Id = 10005; When = $Now.AddMinutes(-40) }) }
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'intune-fault-finder-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we read anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$pc = if ($Demo) { Get-DemoEvidence -Now $now } else { Get-PcEvidence -Now $now }
$diagnosis = Get-Diagnosis -Pc $pc -Now $now -Asked $Setting
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Pc $pc -Diagnosis $diagnosis -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Findings = $diagnosis.Findings; Fine = $diagnosis.Fine; Unseen = $diagnosis.Unseen; Page = $OutFile } }

# What it found and what to do, with no names. Those stay in the saved page.
if ($Demo) { 'Demo: this PC and everything on it are made up.' }
"Things to look at, start at the top: $(@($diagnosis.Findings).Count)"
$number = 0
foreach ($finding in $diagnosis.Findings) { $number++; "  $number. $($finding.Text)"; foreach ($line in $finding.Do) { "       - $line" } }
"Looks fine: $($diagnosis.Fine.Count)"
"Couldn't be checked: $($diagnosis.Unseen.Count)"
foreach ($item in $diagnosis.Unseen) { "  $($item.Name)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
