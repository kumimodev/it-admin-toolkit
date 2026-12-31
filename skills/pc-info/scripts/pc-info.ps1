#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.0
.GUID 6e9fa2f7-c05b-52a2-95d7-f7a0c1967a18
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows Inventory SerialNumber BIOS Helpdesk ReadOnly PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
Everything the help desk asks about a Windows PC on one page: serial number, BIOS, model, Windows, disk, battery and security.

.DESCRIPTION
Run it on the PC. It reads the serial number, the maker and model, the BIOS version and date, the
Windows edition, version and build, the processor, memory and disks, when it last restarted and
last got an update, how it's joined, and the TPM, Secure Boot, BitLocker and battery health.
Then it saves a one-page sheet with what's worth fixing first, like a full disk or a restart that's due.

It only reads. It doesn't sign in to anything, send anything or change anything.

The screen shows the PC's details, like its serial number, because that's what you'll want to
copy into a ticket. It doesn't read who is signed in.

It works in a normal PowerShell window. Run as administrator, it can also read the TPM and BitLocker.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects.

.EXAMPLE
./pc-info.ps1 -Demo

.EXAMPLE
./pc-info.ps1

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
$script:Title = 'PC info'
$script:Names = 'this PC and its serial number'

# When to speak up. Change them to suit your company.
$script:DiskFreePercent = 10
$script:DiskFreeGb = 15
$script:RestartDays = 14
$script:UpdateDays = 45
$script:BatteryPercent = 60
$script:BiosYears = 3
$script:MemoryGb = 8

# What this script can't see from the PC. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Warranty. Look the serial number up on the maker''s website.'
    'Whether a newer BIOS or driver is out. Only the maker''s site or tool knows.'
    'Hardware faults, like a failing disk or a bad memory stick'
    'Antivirus, firewall and other security software'
    'Which apps are installed, and whether they are up to date'
    'Intune policies and apps. The intune-fault-finder in this toolkit does those.'
    'Anything about the person who uses it'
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

function Get-JoinState {
    # dsregcmd /status only prints. Everything it says about people or tenants is left behind.
    $wanted = 'AzureAdJoined', 'DomainJoined', 'WorkplaceJoined'
    $state = @{}
    foreach ($line in (dsregcmd.exe /status)) {
        if ($line -match '^\s*(\w+)\s*:\s*(.*?)\s*$' -and $wanted -contains $Matches[1]) { $state[$Matches[1]] = $Matches[2] }
    }
    if (-not $state.ContainsKey('AzureAdJoined')) { throw 'dsregcmd gave an answer I could not read' }
    $state
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC you want to know about. To see what it does, add -Demo.' }

    @{
        Name     = $env:COMPUTERNAME
        Bios     = Read-Part { Get-CimInstance -ClassName Win32_BIOS -ErrorAction Stop | Select-Object -First 1 -Property Manufacturer, SMBIOSBIOSVersion, SerialNumber, ReleaseDate }
        Computer = Read-Part { Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop | Select-Object -First 1 -Property Manufacturer, Model, TotalPhysicalMemory, PCSystemType }
        Windows  = Read-Part {
            $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
            $about = Get-ItemProperty -LiteralPath 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
            @{ Caption = $os.Caption; Version = $about.DisplayVersion; Build = "$($os.BuildNumber).$($about.UBR)"; LastBoot = $os.LastBootUpTime; Installed = $os.InstallDate }
        }
        Cpu      = Read-Part { (Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop | Select-Object -First 1).Name }
        Disks    = Read-Part { @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop | Select-Object -Property DeviceID, Size, FreeSpace) }
        Updates  = Read-Part { @(Get-CimInstance -ClassName Win32_QuickFixEngineering -ErrorAction Stop | Select-Object -Property HotFixID, InstalledOn) }
        Restart  = Read-Part {
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
        }
        Join     = Read-Part { Get-JoinState }
        SecureBoot = Read-Part {
            $state = Get-ItemProperty -LiteralPath 'Registry::HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -ErrorAction SilentlyContinue
            if ($null -eq $state) { 'NoUefi' } elseif ($state.UEFISecureBootEnabled -eq 1) { 'On' } else { 'Off' }
        }
        Tpm      = Read-Part { Get-CimInstance -Namespace 'root/cimv2/security/microsofttpm' -ClassName Win32_Tpm -ErrorAction Stop | Select-Object -First 1 -Property IsEnabled_InitialValue, IsActivated_InitialValue, SpecVersion }
        BitLocker = Read-Part { Get-CimInstance -Namespace 'root/cimv2/security/microsoftvolumeencryption' -ClassName Win32_EncryptableVolume -Filter "DriveLetter='$($env:SystemDrive)'" -ErrorAction Stop | Select-Object -First 1 -Property DriveLetter, ProtectionStatus }
        Battery  = Read-Part {
            if (-not (Get-CimInstance -ClassName Win32_Battery -ErrorAction Stop)) { return $null }
            @{
                Design = (Get-CimInstance -Namespace 'root/wmi' -ClassName BatteryStaticData -ErrorAction Stop | Select-Object -First 1).DesignedCapacity
                Full   = (Get-CimInstance -Namespace 'root/wmi' -ClassName BatteryFullChargedCapacity -ErrorAction Stop | Select-Object -First 1).FullChargedCapacity
            }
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

function Get-Result {
    param([hashtable] $Pc, [datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Bios', 'Computer', 'Windows', 'Cpu', 'Disks', 'Updates', 'Restart', 'Join', 'SecureBoot', 'Tpm', 'BitLocker', 'Battery') {
        if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) }
    }
    $bios = $Pc.Bios.Value; $computer = $Pc.Computer.Value; $windows = $Pc.Windows.Value

    # ---- The facts sheet ----
    $facts.Add((New-Note 'PC name' $Pc.Name))
    if ($computer) { $facts.Add((New-Note 'Maker and model' "$($computer.Manufacturer) $($computer.Model)".Trim())) }
    if ($bios) {
        $facts.Add((New-Note 'Serial number' $(if ($bios.SerialNumber) { "$($bios.SerialNumber)".Trim() } else { 'Not set by the maker' })))
        $facts.Add((New-Note 'BIOS' "$($bios.SMBIOSBIOSVersion), dated $(Format-Day (ConvertTo-Day $bios.ReleaseDate))"))
    }
    if ($windows) { $facts.Add((New-Note 'Windows' "$($windows.Caption) $($windows.Version), build $($windows.Build)".Trim())) }
    if ($Pc.Cpu.Value) { $facts.Add((New-Note 'Processor' "$($Pc.Cpu.Value)".Trim())) }
    if ($computer.TotalPhysicalMemory) { $facts.Add((New-Note 'Memory' (Format-Gb $computer.TotalPhysicalMemory))) }
    foreach ($disk in @($Pc.Disks.Value | Where-Object { $null -ne $_ })) {
        if ($disk.Size) { $facts.Add((New-Note "Drive $($disk.DeviceID)" "$(Format-Gb $disk.FreeSpace) free of $(Format-Gb $disk.Size)")) }
    }
    $boot = ConvertTo-Day $windows.LastBoot
    if ($boot) { $facts.Add((New-Note 'Last restart' "$(Format-Day $boot), $(Get-Ago $boot $Now)")) }
    $lastUpdate = @($Pc.Updates.Value | ForEach-Object { ConvertTo-Day $_.InstalledOn } | Where-Object { $_ } | Sort-Object) | Select-Object -Last 1
    if ($lastUpdate) { $facts.Add((New-Note 'Last Windows update' "$(Format-Day $lastUpdate), $(Get-Ago $lastUpdate $Now)")) }
    if ($Pc.Join.Ok) {
        $join = $Pc.Join.Value
        $how = if ($join.AzureAdJoined -eq 'YES' -and $join.DomainJoined -eq 'YES') { 'Entra and on-site Active Directory (hybrid)' }
        elseif ($join.AzureAdJoined -eq 'YES') { 'Microsoft Entra' }
        elseif ($join.DomainJoined -eq 'YES') { 'On-site Active Directory only' }
        elseif ($join.WorkplaceJoined -eq 'YES') { 'Registered with Entra, often a personal PC' }
        else { 'Not joined to anything' }
        $facts.Add((New-Note 'Joined to' $how))
    }

    # ---- What's worth fixing ----
    foreach ($disk in @($Pc.Disks.Value | Where-Object { $_.Size })) {
        $percent = [int] [math]::Floor(100 * [double] $disk.FreeSpace / [double] $disk.Size)
        if ($percent -lt $script:DiskFreePercent -or [double] $disk.FreeSpace -lt $script:DiskFreeGb * 1GB) {
            $findings.Add((New-Finding -Rank 10 -Text "Drive $($disk.DeviceID) is nearly full: $(Format-Gb $disk.FreeSpace) free, $percent%" -Why 'Updates fail and everything slows down when the disk is full.' -Do @(
                        'Open Settings, System, Storage, and run Cleanup recommendations. Turning on Storage Sense keeps it tidy after that.'
                        'Look in Downloads, and for big old files in the user''s folders. OneDrive Files On-Demand frees space without deleting anything.'
                    ) -Link "$script:Learn/en-us/windows/configuration/storage/storage-sense" -LinkText 'Storage Sense'))
        }
        else { $fine.Add("Drive $($disk.DeviceID) has $(Format-Gb $disk.FreeSpace) free.") }
    }

    if ($Pc.Restart.Value -eq $true) {
        $findings.Add((New-Finding -Rank 20 -Text 'A restart is waiting, to finish installing updates' -Why 'Until it restarts, some updates and fixes are only half done.' -Do @('Save your work and restart. Use Restart, not Shut down.')))
    }
    elseif ($boot -and ($Now - $boot).TotalDays -ge $script:RestartDays) {
        $findings.Add((New-Finding -Rank 25 -Text "It hasn't restarted for $([int] [math]::Floor(($Now - $boot).TotalDays)) days" -Why 'A lot of odd problems go away after a restart, and updates need one.' -Do @(
                    'Restart it. Use Restart, not Shut down: with Fast Startup on, Shut down doesn''t fully restart Windows.'
                )))
    }
    elseif ($boot) { $fine.Add("It restarted $(Get-Ago $boot $Now).") }

    # The LTSC editions of Windows 10 have their own, longer support dates, so they're left out here.
    if ($windows.Caption -match 'Windows 10' -and $windows.Caption -notmatch 'LTSC') {
        $findings.Add((New-Finding -Rank 30 -Text 'It runs Windows 10, which Microsoft stopped supporting on 14 October 2025' -Why 'No more security fixes, unless your company pays for Extended Security Updates.' -Do @(
                    'Check whether it can run Windows 11. It needs TPM 2.0 and Secure Boot, which this page shows below.'
                    'If it can''t, plan to replace it, or check whether your company has Extended Security Updates.'
                ) -Link "$script:Learn/en-us/lifecycle/products/windows-10-home-and-pro" -LinkText 'Windows 10 end of support'))
    }
    elseif ($windows.Caption -match 'LTSC') { $fine.Add("It runs $($windows.Caption). LTSC editions have their own support dates, on Microsoft's lifecycle pages.") }
    elseif ($windows.Caption) { $fine.Add("It runs $($windows.Caption).") }

    if ($lastUpdate -and ($Now - $lastUpdate).TotalDays -ge $script:UpdateDays) {
        $findings.Add((New-Finding -Rank 35 -Text "The last Windows update was $(Get-Ago $lastUpdate $Now)" -Why 'Windows normally gets security updates every month.' -Do @(
                    'Open Settings, Windows Update, and check for updates. If it shows an error, search for the error code on Microsoft''s site.'
                    'If your company manages updates with Intune, check the PC is in an update ring.'
                )))
    }
    elseif ($lastUpdate) { $fine.Add("The last Windows update was $(Get-Ago $lastUpdate $Now).") }

    if ($Pc.BitLocker.Ok) {
        if ($Pc.BitLocker.Value.ProtectionStatus -eq 1) { $fine.Add("BitLocker protects drive $($Pc.BitLocker.Value.DriveLetter).") }
        else {
            $findings.Add((New-Finding -Rank 40 -Text 'BitLocker isn''t protecting the Windows drive' -Why 'If the PC is lost or stolen, anyone can read the disk.' -Do @(
                        'If your company manages BitLocker with Intune, check the PC gets the disk encryption policy.'
                        'Otherwise turn it on in Control Panel, BitLocker Drive Encryption, and keep the recovery key somewhere safe, like Entra.'
                    ) -Link "$script:Learn/en-us/windows/security/operating-system-security/data-protection/bitlocker/" -LinkText 'BitLocker overview'))
        }
    }

    switch ($Pc.SecureBoot.Value) {
        'On' { $fine.Add('Secure Boot is on.') }
        'Off' { $findings.Add((New-Finding -Rank 45 -Text 'Secure Boot is off' -Why 'It stops harmful software loading before Windows starts, and Windows 11 needs it.' -Do @('Turn it on in the PC''s firmware settings. The maker''s site says how for this model. Check BitLocker''s recovery key is saved first, as it may ask for it.'))) }
        'NoUefi' { $findings.Add((New-Finding -Rank 45 -Text 'It starts the old way, without UEFI, so there''s no Secure Boot' -Why 'Windows 11 needs UEFI and Secure Boot.' -Do @('Switching to UEFI means changing the disk layout. Plan it, or replace the PC.'))) }
    }

    if ($Pc.Tpm.Ok) {
        $tpm = $Pc.Tpm.Value
        $version = if ($tpm.SpecVersion) { ("$($tpm.SpecVersion)" -split ',')[0].Trim() } else { '' }
        if (-not $tpm) { $findings.Add((New-Finding -Rank 50 -Text 'No TPM found' -Why 'BitLocker and Windows 11 both need one.' -Do @('Look in the firmware settings: some PCs ship with it switched off. It may be called PTT or fTPM.'))) }
        elseif (-not $tpm.IsEnabled_InitialValue -or -not $tpm.IsActivated_InitialValue) { $findings.Add((New-Finding -Rank 50 -Text 'The TPM is there, but switched off' -Why 'BitLocker and Windows 11 both need it.' -Do @('Switch it on in the PC''s firmware settings.'))) }
        elseif ($version -and $version -notlike '2*') { $findings.Add((New-Finding -Rank 50 -Text "The TPM is version $version" -Why 'Windows 11 needs TPM 2.0.' -Do @('Some makers offer a firmware update to TPM 2.0. Otherwise plan to replace the PC.'))) }
        else { $fine.Add("The TPM is on$(if ($version) { ", version $version" }).") }
    }

    if ($Pc.Battery.Ok -and $Pc.Battery.Value -and $Pc.Battery.Value.Design -gt 0 -and $Pc.Battery.Value.Full -gt 0) {
        $health = [int] [math]::Floor(100 * [double] $Pc.Battery.Value.Full / [double] $Pc.Battery.Value.Design)
        $facts.Add((New-Note 'Battery' "holds $health% of what it did when new"))
        if ($health -lt $script:BatteryPercent) {
            $findings.Add((New-Finding -Rank 55 -Text "The battery only holds $health% of what it did when new" -Why 'It won''t last long away from the charger. The line at 60% is a rule of thumb, not a Microsoft one.' -Do @(
                        'For a full report, run powercfg /batteryreport in a command window and open the page it makes.'
                        'If the PC is under warranty, ask the maker about a new battery.'
                    )))
        }
        else { $fine.Add("The battery holds $health% of what it did when new.") }
    }

    $made = ConvertTo-Day $bios.ReleaseDate
    if ($made -and ($Now - $made).TotalDays -ge 365 * $script:BiosYears) {
        $findings.Add((New-Finding -Rank 60 -Text "The BIOS is from $($made.Year)" -Why 'Makers fix security holes and bugs in BIOS updates.' -Do @('Look the model up on the maker''s site, or use their update tool, to see if there''s a newer one. Check BitLocker''s recovery key is saved before updating.')))
    }
    elseif ($made) { $fine.Add("The BIOS is from $(Format-Day $made).") }

    if ($computer.TotalPhysicalMemory -and [double] $computer.TotalPhysicalMemory -lt ($script:MemoryGb - 0.5) * 1GB) {
        $findings.Add((New-Finding -Rank 65 -Text "It has $(Format-Gb $computer.TotalPhysicalMemory) of memory" -Why 'With Teams, a browser and Office open, under 8 GB makes most PCs slow.' -Do @('Check whether the model takes more memory, on the maker''s site.')))
    }

    $looked = @(
        'The BIOS, maker, model and serial number, from Windows'' own hardware list'
        'Windows, the processor, memory and disks'
        'When it last restarted, whether a restart is waiting, and the list of installed updates'
        'How it is joined, from dsregcmd /status'
        'Secure Boot, the TPM and BitLocker on the Windows drive. The last two need an administrator.'
        'The battery''s full charge against what it held when new'
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    $model = ($Result.Facts | Where-Object { $_.Name -eq 'Maker and model' }).Note
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'thing') worth fixing on this PC"
        "$(if ($model) { "$model. " })Most urgent first. Click a line for what to do."
    }
    else {
        if ($Unseen.Count -gt 0) { "Nothing to fix found yet, but some checks didn't work" } else { 'Nothing to fix found on this PC' }
        "$(if ($model) { "$model. " })That's only what Windows can tell. Have a look at what this tool never checks."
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

    if ($Result.Facts.Count) {
        & $add '<table class="facts"><tbody>'
        foreach ($fact in $Result.Facts) { & $add "<tr><th>$(Protect $fact.Name)</th><td>$(Protect $fact.Note)</td></tr>" }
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
    # A made-up laptop with a few of the usual problems.
    param([datetime] $Now)
    @{
        Name       = 'LT-0217'
        Bios       = New-Part ([pscustomobject]@{ Manufacturer = 'Contoso Computers'; SMBIOSBIOSVersion = 'N2CET61W (1.44)'; SerialNumber = 'PF3K9XQ2'; ReleaseDate = $Now.AddDays(-1460) })
        Computer   = New-Part ([pscustomobject]@{ Manufacturer = 'Contoso Computers'; Model = 'Notebook 14 G7'; TotalPhysicalMemory = 17012137984; PCSystemType = 2 })
        Windows    = New-Part @{ Caption = 'Microsoft Windows 11 Pro'; Version = '24H2'; Build = '26100.4061'; LastBoot = $Now.AddDays(-23); Installed = $Now.AddDays(-700) }
        Cpu        = New-Part 'Contoso Core i5-1145G7 @ 2.60GHz'
        Disks      = New-Part @([pscustomobject]@{ DeviceID = 'C:'; Size = 255466762240; FreeSpace = 9126805504 })
        Updates    = New-Part @([pscustomobject]@{ HotFixID = 'KB5000001'; InstalledOn = $Now.AddDays(-80) }, [pscustomobject]@{ HotFixID = 'KB5000002'; InstalledOn = $Now.AddDays(-52) })
        Restart    = New-Part $false
        Join       = New-Part @{ AzureAdJoined = 'YES'; DomainJoined = 'NO'; WorkplaceJoined = 'NO' }
        SecureBoot = New-Part 'On'
        Tpm        = New-Part ([pscustomobject]@{ IsEnabled_InitialValue = $true; IsActivated_InitialValue = $true; SpecVersion = '2.0, 0, 1.59' })
        BitLocker  = @{ Ok = $false; Value = $null; Problem = 'Windows wants an administrator for this' }
        Battery    = New-Part @{ Design = 52000; Full = 27560 }
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'pc-info-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we read anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$pc = if ($Demo) { Get-DemoFacts -Now $now } else { Get-PcFacts }
$result = Get-Result -Pc $pc -Now $now
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

# The PC's details, then what to fix. Nothing about the person who uses it.
if ($Demo) { 'Demo: this PC and everything on it are made up.' }
foreach ($fact in $result.Facts) { '{0,-20} {1}' -f $fact.Name, $fact.Note }
''
"Worth fixing, most urgent first: $(@($result.Findings).Count)"
$number = 0
foreach ($finding in $result.Findings) { $number++; "  $number. $($finding.Text)"; foreach ($line in $finding.Do) { "       - $line" } }
"Looks fine: $($result.Fine.Count)"
"Couldn't be checked: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name): $($item.Note)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
