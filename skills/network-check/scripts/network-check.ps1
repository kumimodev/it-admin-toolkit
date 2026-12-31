#requires -Version 5.1
<#PSScriptInfo
.VERSION 0.8.0
.GUID 88bbfa3d-5a21-5ccb-b859-a4260fe7ea48
.AUTHOR kumimo
.COMPANYNAME kumimo.dev
.COPYRIGHT MIT licence
.TAGS Windows Network DNS Proxy WiFi Microsoft365 Helpdesk Troubleshooting PowerShell
.LICENSEURI https://github.com/kumimodev/it-admin-toolkit/blob/main/LICENSE
.PROJECTURI https://github.com/kumimodev/it-admin-toolkit
.RELEASENOTES https://github.com/kumimodev/it-admin-toolkit/blob/main/CHANGELOG.md
#>

<#
.SYNOPSIS
"Teams won't connect" or "the internet is down". This checks the PC's network step by step and says where it breaks.

.DESCRIPTION
Run it on the PC with the problem. It goes through the network the way a help desk would:
is there a connection and an address, does the router answer, can names be looked up, and can
the PC reach the internet, Microsoft 365 sign-in, Outlook, Teams, Intune and Entra. It also
reads the Wi-Fi signal, the proxy settings, any VPN, and the hosts file. Then it saves a
one-page list of where it breaks, most basic first.

It changes nothing. It does go out on the network, which is the point: it looks up a few
Microsoft names, opens a connection to each and closes it again straight away, and pings the
router. It sends no data, and nothing about the PC or the person.

.PARAMETER Also
More places to test, like your own file server or app: a name, or a name and port, such as
fs01.contoso.local:445. Port 443 if you leave it out.

.PARAMETER Demo
Runs on a made-up PC. Works anywhere, even on a Mac or Linux, and goes nowhere on the network.

.PARAMETER OutFile
Where to save the page. By default it goes in the current folder.

.PARAMETER Force
Replace the file at OutFile if it is already there.

.PARAMETER PassThru
Hand back everything it found as objects.

.EXAMPLE
./network-check.ps1 -Demo

.EXAMPLE
./network-check.ps1

.EXAMPLE
./network-check.ps1 -Also fs01.contoso.local:445, intranet.contoso.com

.LINK
https://kumimo.dev
#>
[CmdletBinding()]
param(
    [ValidatePattern('^[A-Za-z0-9.-]+(:\d{1,5})?$')] [string[]] $Also = @(),
    [switch] $Demo,
    [string] $OutFile,
    [switch] $Force,
    [switch] $PassThru
)

$script:Learn = 'https://learn.microsoft.com'
$script:Title = 'Network check'
$script:Names = 'this PC''s network addresses'

# The doors it knocks on. Each is a name Microsoft lists for its own service.
$script:Doors = @(
    @{ Name = 'The internet, Windows'' own test'; Host = 'www.msftconnecttest.com'; Port = 80 }
    @{ Name = 'Microsoft 365 sign-in'; Host = 'login.microsoftonline.com'; Port = 443 }
    @{ Name = 'Outlook and Exchange'; Host = 'outlook.office365.com'; Port = 443 }
    @{ Name = 'Teams'; Host = 'teams.microsoft.com'; Port = 443 }
    @{ Name = 'Intune'; Host = 'manage.microsoft.com'; Port = 443 }
    @{ Name = 'Entra, for joining PCs'; Host = 'enterpriseregistration.windows.net'; Port = 443 }
)

# When to speak up. Change them to suit your company.
$script:WaitMs = 3000
$script:SlowMs = 300
$script:WifiPercent = 50
$script:WiredMbps = 1000

# What this script can't see. Always listed, so nobody takes a short list as all clear.
$script:NotCovered = @(
    'Speed. It checks that things answer, not how fast a download is.'
    'Whether the proxy itself works. It tests direct connections, so behind a company proxy some may fail on purpose.'
    'Teams calls and video, which use other ports and UDP'
    'SharePoint and OneDrive, whose names are different for each company'
    'Certificates, and firewalls that let a connection open but then block what goes through it'
    'Other PCs, and the router''s own settings'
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

function Get-ConnectionKind {
    param([string] $Text)
    if ($Text -match 'VPN|TAP-|WireGuard|AnyConnect|GlobalProtect|Fortinet|Pulse Secure|Zscaler|PANGP|OpenVPN|Tailscale') { 'VPN' }
    # Only the PC's own virtual switches. A virtual machine's real card says Hyper-V or VMware too, and counts as wired.
    elseif ($Text -match 'vEthernet|Hyper-V Virtual Ethernet|VMware Virtual Ethernet|VirtualBox Host-Only|Loopback|WSL|Docker|Bluetooth') { 'Virtual' }
    elseif ($Text -match 'Wi-?Fi|Wireless|WLAN|802\.11') { 'Wi-Fi' }
    else { 'Wired' }
}

function Get-Connections {
    # Every network connection that has an address, with its router and name servers.
    $adapters = @{}
    foreach ($adapter in Get-CimInstance -ClassName Win32_NetworkAdapter -ErrorAction Stop) { $adapters["$($adapter.Index)"] = $adapter }
    foreach ($config in Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=TRUE' -ErrorAction Stop) {
        $adapter = $adapters["$($config.Index)"]
        $label = "$($adapter.NetConnectionID)"
        [pscustomobject]@{
            Name    = if ($label) { $label } else { "$($config.Description)" }
            Kind    = Get-ConnectionKind "$label $($config.Description)"
            Address = @($config.IPAddress | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' }) | Select-Object -First 1
            Gateway = @($config.DefaultIPGateway | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' }) | Select-Object -First 1
            Dns     = @($config.DNSServerSearchOrder)
            Dhcp    = [bool] $config.DHCPEnabled
            Mbps    = if ($adapter.Speed) { [long] [math]::Floor([double] $adapter.Speed / 1000000) } else { $null }
        }
    }
}

function Get-WifiSignal {
    # The signal as a percentage, from netsh. Reads the number, not the label, so it works in any language.
    $lines = @(netsh.exe wlan show interfaces)
    foreach ($line in $lines) { if ($line -match ':\s*(\d{1,3})\s*%\s*$') { return [int] $Matches[1] } }
    $null
}

function Get-ProxySetting {
    $user = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
    $system = (@(netsh.exe winhttp show proxy) -join ' ')
    @{
        User   = if ($user.ProxyEnable -eq 1 -and $user.ProxyServer) { "$($user.ProxyServer)" } else { $null }
        Script = if ($user.AutoConfigURL) { "$($user.AutoConfigURL)" } else { $null }
        System = if ($system -match 'Proxy Server\(s\)\s*:\s*(\S+)') { $Matches[1] } else { $null }
    }
}

function Get-HostsLine {
    # Lines in the hosts file that send a Microsoft name somewhere fixed. Old tests and migrations leave these behind.
    $path = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    @(Get-Content -LiteralPath $path -ErrorAction Stop | ForEach-Object { "$_".Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') -and $_ -match 'microsoft|office|outlook|live\.com|windows\.net|skype|lync|sharepoint' })
}

function Test-Router {
    # Pings the router three times. Some routers ignore pings, so this only counts when other things fail too.
    param([string] $Address)
    $ping = [System.Net.NetworkInformation.Ping]::new()
    try {
        $answers = @(1..3 | ForEach-Object { $ping.Send($Address, 1000) } | Where-Object { "$($_.Status)" -eq 'Success' })
        @{ Answered = $answers.Count; Ms = if ($answers.Count) { [int] ($answers | Measure-Object -Property RoundtripTime -Average).Average } else { $null } }
    }
    finally { $ping.Dispose() }
}

function Test-Door {
    # Looks up one name, then opens a connection to it and closes it straight away. Sends no data.
    param([hashtable] $Door, [int] $Wait)

    $check = @{ Name = $Door.Name; Host = $Door.Host; Port = $Door.Port; Found = $false; Open = $false; Ms = $null; Problem = $null }
    try { $null = [System.Net.Dns]::GetHostAddresses($Door.Host); $check.Found = $true }
    catch { $check.Problem = 'The name couldn''t be looked up'; return $check }

    $client = [System.Net.Sockets.TcpClient]::new()
    try {
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        if ($client.ConnectAsync($Door.Host, $Door.Port).Wait($Wait) -and $client.Connected) { $check.Open = $true; $check.Ms = [int] $clock.ElapsedMilliseconds }
        else { $check.Problem = "No answer within $([int] ($Wait / 1000)) seconds" }
    }
    catch { $check.Problem = 'The connection was refused or blocked' }
    finally { $client.Dispose() }
    $check
}

function Get-PcFacts {
    # Everything we read, in one go, before anyone starts drawing conclusions.
    param([object[]] $Doors)
    if ($env:OS -ne 'Windows_NT') { throw 'This has to run on the Windows PC with the problem. To see what it does, add -Demo.' }

    $connections = Read-Part { @(Get-Connections) }
    $main = @($connections.Value | Where-Object { $_.Gateway -and $_.Kind -ne 'Virtual' } | Sort-Object { if ($_.Kind -eq 'Wired') { 0 } elseif ($_.Kind -eq 'Wi-Fi') { 1 } else { 2 } }) | Select-Object -First 1
    @{
        Connections = $connections
        Router      = if ($main) { Read-Part { Test-Router -Address $main.Gateway } } else { @{ Ok = $true; Value = $null; Problem = $null } }
        Wifi        = Read-Part { Get-WifiSignal }
        Proxy       = Read-Part { Get-ProxySetting }
        Hosts       = Read-Part { Get-HostsLine }
        Doors       = @($Doors | ForEach-Object { Test-Door -Door $_ -Wait $script:WaitMs })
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


function Get-Result {
    param([hashtable] $Pc, [datetime] $Now)

    $unseen = [System.Collections.Generic.List[object]]::new()
    $fine = [System.Collections.Generic.List[string]]::new()
    $facts = [System.Collections.Generic.List[object]]::new()
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($part in 'Connections', 'Router', 'Wifi', 'Proxy', 'Hosts') {
        if (-not $Pc[$part].Ok) { $unseen.Add((New-Note $part $Pc[$part].Problem)) }
    }

    $all = @($Pc.Connections.Value | Where-Object { $_.Kind -ne 'Virtual' })
    $withAddress = @($all | Where-Object { $_.Address })
    $main = @($withAddress | Where-Object { $_.Gateway -and $_.Kind -ne 'VPN' } | Sort-Object { if ($_.Kind -eq 'Wired') { 0 } else { 1 } }) + @($withAddress | Where-Object { $_.Kind -ne 'VPN' }) | Select-Object -First 1
    $vpn = @($withAddress | Where-Object { $_.Kind -eq 'VPN' }) | Select-Object -First 1
    $doors = @($Pc.Doors)
    $shut = @($doors | Where-Object { -not $_.Open })
    $unfound = @($doors | Where-Object { -not $_.Found })
    $proxy = $Pc.Proxy.Value
    $hosts = @($Pc.Hosts.Value | Where-Object { $null -ne $_ })

    # ---- The facts ----
    if ($main) {
        $facts.Add((New-Note 'Connected by' "$($main.Kind)$(if ($main.Name -ne $main.Kind) { ", $($main.Name)" })$(if ($main.Mbps) { ", $($main.Mbps) Mb/s" })"))
        $facts.Add((New-Note 'Address' "$($main.Address)$(if ($main.Dhcp) { ', handed out by the network' } else { ', set by hand' })"))
        $facts.Add((New-Note 'Router' $(if ($main.Gateway) { $main.Gateway } else { 'none' })))
        $facts.Add((New-Note 'Name servers' $(if ($main.Dns.Count) { $main.Dns -join ', ' } else { 'none' })))
    }
    if ($null -ne $Pc.Wifi.Value) { $facts.Add((New-Note 'Wi-Fi signal' "$($Pc.Wifi.Value)%")) }
    if ($vpn) { $facts.Add((New-Note 'VPN' "on, $($vpn.Name)")) }
    if ($proxy) {
        $set = @()
        if ($proxy.User) { $set += "$($proxy.User) for this person" }
        if ($proxy.Script) { $set += "a setup script, $($proxy.Script)" }
        if ($proxy.System) { $set += "$($proxy.System) for Windows itself" }
        $facts.Add((New-Note 'Proxy' $(if ($set.Count) { $set -join '; ' } else { 'none' })))
    }
    if ($Pc.Router.Value) { $facts.Add((New-Note 'Router answers' "$($Pc.Router.Value.Answered) of 3 pings$(if ($null -ne $Pc.Router.Value.Ms) { ", $($Pc.Router.Value.Ms) ms" })")) }
    foreach ($door in $doors) { $facts.Add((New-Note $door.Name $(if ($door.Open) { "answers, $($door.Ms) ms" } else { $door.Problem }))) }

    # ---- Where it breaks, most basic first ----
    $blamed = @($shut | Where-Object { $door = $_; @($hosts | Where-Object { ($_ -split '\s+') -contains $door.Host }).Count })
    $unexplained = @($shut | Where-Object { $blamed -notcontains $_ })
    $anyOpen = @($doors | Where-Object { $_.Open }).Count -gt 0
    if (-not $withAddress.Count -and $Pc.Connections.Ok -and $anyOpen) {
        $unseen.Add((New-Note 'Connections' 'No connection with an address was found, yet the internet answers. Windows may be using one this script doesn''t recognise.'))
    }
    elseif (-not $withAddress.Count -and $Pc.Connections.Ok) {
        $findings.Add((New-Finding -Rank 10 -Text 'This PC isn''t connected to any network' -Why 'Nothing else can work until it is.' -Do @(
                    'Check Wi-Fi is on and flight mode is off: click the network icon by the clock.'
                    'On a cable, check both ends are pushed in and the little light on the port is on. Try another cable or port.'
                )))
    }
    elseif ($main.Address -like '169.254.*') {
        $findings.Add((New-Finding -Rank 12 -Text "The PC gave itself the address $($main.Address), because the network didn't hand one out" -Why 'A 169.254 address means nobody answered when the PC asked for one. It can''t reach anything like this.' -Do @(
                    'Unplug the cable or turn Wi-Fi off and on. At home, restart the router.'
                    'Or run ipconfig /renew in a command window.'
                    'If other PCs on the same network are fine, the problem is this PC''s connection. If none are, it''s the network.'
                )))
    }
    elseif ($main -and -not $main.Gateway) {
        $findings.Add((New-Finding -Rank 15 -Text 'The connection has no router, so it can''t reach the internet' -Why 'Without a router (the default gateway), the PC only sees its own little network.' -Do @('If the address was set by hand, check the gateway in the adapter''s settings. Otherwise try ipconfig /renew.')))
    }

    $internet = $doors | Where-Object { $_.Host -eq 'www.msftconnecttest.com' } | Select-Object -First 1
    $router = $Pc.Router.Value
    if ($router -and $router.Answered -eq 0 -and $shut.Count -eq $doors.Count -and $doors.Count) {
        $findings.Add((New-Finding -Rank 18 -Text "The router, $($main.Gateway), doesn't answer" -Why 'The PC has an address, but can''t talk to the router, so nothing gets out.' -Do @(
                    'At home, restart the router. In an office, check whether others nearby have the same problem.'
                    'On Wi-Fi, move closer, or forget the network and connect again.'
                )))
    }
    elseif ($router -and $router.Answered -eq 0) { $fine.Add('The router ignores pings, but other things answer, so that''s fine.') }
    elseif ($router) { $fine.Add("The router answers, in $($router.Ms) ms.") }

    if ($doors.Count -and $unfound.Count -eq $doors.Count) {
        $findings.Add((New-Finding -Rank 20 -Text 'Names can''t be looked up, so nothing on the internet can be found' -Why 'This is DNS: the PC asks its name servers where a name like outlook.office365.com lives, and gets no answer.' -Do @(
                    "Check the name servers above. $(if ($main.Dns.Count) { "This PC uses $($main.Dns -join ', ')." }) If they were set by hand, try setting them back to automatic."
                    'Run ipconfig /flushdns, then try again.'
                    'Try another network, like a phone hotspot. If it works there, the network''s name servers are the problem.'
                ) -Link "$script:Learn/en-us/troubleshoot/windows-server/networking/troubleshoot-dns-guidance" -LinkText 'Troubleshooting DNS'))
    }
    elseif ($shut.Count -eq $doors.Count -and $doors.Count) {
        $findings.Add((New-Finding -Rank 22 -Text 'Names can be looked up, but nothing on the internet answers' -Why 'Something between the PC and the internet blocks the connections: a firewall, a proxy, or a sign-in page for guest Wi-Fi.' -Do @(
                    'On hotel or guest Wi-Fi, open a browser. A sign-in page may be waiting.'
                    $(if ($proxy.User -or $proxy.Script -or $proxy.System) { 'A proxy is set. Behind a company proxy, direct connections often fail on purpose. If the browser and Teams work, this is fine.' } else { 'Check whether a firewall or security app on the PC is blocking connections.' })
                )))
    }
    elseif ($unexplained.Count) {
        $findings.Add((New-Finding -Rank 30 -Text "$(Get-Count $unexplained.Count 'place') can't be reached: $(Join-Name @($unexplained | ForEach-Object { $_.Name }))" -Why 'Other places answer, so the connection works. Something blocks these ones.' -Items @($unexplained | ForEach-Object { New-Note "$($_.Name), $($_.Host)" $_.Problem }) -Do @(
                    'Check the hosts file and the proxy, which this page shows.'
                    'If a VPN is on, try with it off, or on, and compare.'
                    'Check Microsoft''s service health page, in case it''s on their side.'
                ) -Link "$script:Learn/en-us/microsoft-365/enterprise/urls-and-ip-address-ranges" -LinkText 'Microsoft 365 addresses'))
    }
    elseif ($doors.Count -and -not $shut.Count) { $fine.Add("All $(Get-Count $doors.Count 'place') answer.") }
    if ($shut.Count -lt $doors.Count -and $unfound.Count -eq 0 -and $doors.Count) { $fine.Add('Names can be looked up.') }
    if ($main.Address -and $main.Address -notlike '169.254.*') { $fine.Add("The PC has an address, $($main.Address).") }

    if ($blamed.Count) {
        $line = @($hosts | Where-Object { ($_ -split '\s+') -contains $blamed[0].Host })[0]
        $findings.Add((New-Finding -Rank 28 -Text "The hosts file sends $($blamed[0].Host) to $(($line -split '\s+')[0]), which is likely why $($blamed[0].Name) can't be reached" -Why 'This line overrides the real address. Old tests and migrations leave these behind.' -Items @($hosts | ForEach-Object { New-Note $_ 'in the hosts file' }) -Do @(
                    'Open C:\Windows\System32\drivers\etc\hosts in Notepad, run as administrator, and put a # in front of the line. Ask first if you don''t know why it''s there.'
                    'Then run ipconfig /flushdns and this check again.'
                )))
    }
    elseif ($hosts.Count) {
        $findings.Add((New-Finding -Rank 35 -Text "The hosts file sends $(Get-Count $hosts.Count 'Microsoft name') to a fixed address" -Why 'This overrides the real address. Old tests and migrations leave these lines behind, and they break things later.' -Items @($hosts | ForEach-Object { New-Note $_ 'in the hosts file' }) -Do @(
                    'Open C:\Windows\System32\drivers\etc\hosts in Notepad, run as administrator, and put a # in front of these lines. Ask first if you don''t know why they''re there.'
                )))
    }
    elseif ($Pc.Hosts.Ok) { $fine.Add('The hosts file has nothing for Microsoft names.') }

    if ($unexplained.Count -and $shut.Count -lt $doors.Count -and ($proxy.User -or $proxy.Script)) {
        $findings.Add((New-Finding -Rank 40 -Text 'A proxy is set for this person' -Why 'A proxy left over from the office is a common reason things fail at home.' -Do @(
                    'Open Settings, Network and internet, Proxy. If the person is at home and the proxy is the office one, ask your IT team before turning it off. It may be set on purpose.'
                )))
    }

    if ($null -ne $Pc.Wifi.Value -and $main.Kind -eq 'Wi-Fi' -and $Pc.Wifi.Value -lt $script:WifiPercent) {
        $findings.Add((New-Finding -Rank 45 -Text "The Wi-Fi signal is weak, $($Pc.Wifi.Value)%" -Why 'Calls break up and things time out. The line at 50% is a rule of thumb.' -Do @(
                    'Move closer to the router, or out of the way of walls and metal.'
                    'For calls, a cable is always better than Wi-Fi.'
                )))
    }
    elseif ($null -ne $Pc.Wifi.Value -and $main.Kind -eq 'Wi-Fi') { $fine.Add("The Wi-Fi signal is $($Pc.Wifi.Value)%.") }

    if ($main.Kind -eq 'Wired' -and $main.Mbps -and $main.Mbps -lt $script:WiredMbps -and $main.Mbps -le 100) {
        $findings.Add((New-Finding -Rank 50 -Text "The cable connection runs at only $($main.Mbps) Mb/s" -Why 'Most cables and ports today do 1000. 100 or 10 usually means a damaged cable or an old port.' -Do @('Try another cable, and another port on the wall or switch.')))
    }

    $slow = @($doors | Where-Object { $_.Open -and $_.Ms -ge $script:SlowMs })
    if ($slow.Count) {
        $findings.Add((New-Finding -Rank 55 -Text $(if ($slow.Count -eq 1) { "$($slow[0].Name) answered slowly, in $($slow[0].Ms) ms" } else { "$(Get-Count $slow.Count 'place') answered slowly" }) -Why 'Over 300 ms to open a connection feels sluggish. The line is a rule of thumb, and one slow answer can be a blip.' -Items @($slow | ForEach-Object { New-Note $_.Name "$($_.Ms) ms" }) -Do @('Run it again. If it''s slow every time, check the Wi-Fi signal and any VPN.')))
    }

    $looked = @(
        'The network connections with an address, their router, name servers, and whether a VPN is on'
        'The Wi-Fi signal, from netsh wlan show interfaces'
        'The proxy for this person and for Windows, and the hosts file'
        'Three pings to the router'
        "$(Get-Count $doors.Count 'place'), each looked up by name and then opened and closed straight away: $(Join-Name @($doors | ForEach-Object { $_.Host }))"
    )

    @{ Findings = @($findings | Sort-Object Rank); Fine = $fine; Unseen = $unseen; Looked = $looked; Facts = $facts }
}

# ---- The page ----

function Get-Headline {
    param([hashtable] $Result, [object[]] $Findings, [object[]] $Unseen)
    if ($Findings.Count -gt 0) {
        "$(Get-Count $Findings.Count 'problem') found on this PC's network"
        'Most basic first: fix the top one, then run it again. Click a line for what to do.'
    }
    else {
        if ($Unseen.Count -gt 0) { "No problem found yet, but some checks didn't work" } else { 'No problem found on this PC''s network' }
        'Everything it tried answered. Have a look at what this tool never checks.'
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

    & $add "<footer>Nothing was changed. It only looked things up and knocked on a few doors, sending no data. It names $script:Names, so keep it private. Free tool from <a href=""https://kumimo.dev"" rel=""noreferrer"">kumimo.dev</a>.</footer>"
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

function New-Door {
    param($Name, $HostName, $Port, $Ms, $Problem)
    @{ Name = $Name; Host = $HostName; Port = $Port; Found = $true; Open = -not $Problem; Ms = $Ms; Problem = $Problem }
}

function Get-DemoFacts {
    # A made-up laptop at home, with a leftover line in its hosts file.
    @{
        Connections = New-Part @(
            [pscustomobject]@{ Name = 'Wi-Fi'; Kind = 'Wi-Fi'; Address = '192.168.1.23'; Gateway = '192.168.1.1'; Dns = @('192.168.1.1'); Dhcp = $true; Mbps = 144 }
            [pscustomobject]@{ Name = 'vEthernet (WSL)'; Kind = 'Virtual'; Address = '172.20.16.1'; Gateway = $null; Dns = @(); Dhcp = $false; Mbps = 10000 }
        )
        Router      = New-Part @{ Answered = 3; Ms = 9 }
        Wifi        = New-Part 34
        Proxy       = New-Part @{ User = 'proxy.contoso.local:8080'; Script = $null; System = $null }
        Hosts       = New-Part @('192.168.1.10  outlook.office365.com')
        Doors       = @(
            New-Door 'The internet, Windows'' own test' 'www.msftconnecttest.com' 80 41 $null
            New-Door 'Microsoft 365 sign-in' 'login.microsoftonline.com' 443 63 $null
            New-Door 'Outlook and Exchange' 'outlook.office365.com' 443 $null 'No answer within 3 seconds'
            New-Door 'Teams' 'teams.microsoft.com' 443 412 $null
            New-Door 'Intune' 'manage.microsoft.com' 443 88 $null
            New-Door 'Entra, for joining PCs' 'enterpriseregistration.windows.net' 443 71 $null
        )
    }
}

# ---- Run it ----

$now = Get-Date
if (-not $OutFile) { $OutFile = 'network-check-{0}.html' -f $now.ToString('yyyy-MM-dd-HHmmss') }
# Work out the full path now, so a bad one fails before we read anything.
$OutFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutFile)
if ((Test-Path -LiteralPath $OutFile) -and -not $Force) { throw "$OutFile is already there. Pick another name, or add -Force to replace it." }
if (-not (Test-Path -LiteralPath (Split-Path -Path $OutFile -Parent))) { throw "The folder for $OutFile doesn't exist." }

$doors = @($script:Doors) + @($Also | ForEach-Object {
        $part = $_ -split ':'
        @{ Name = "Yours: $($part[0])"; Host = $part[0]; Port = $(if ($part.Count -gt 1) { [int] $part[1] } else { 443 }) }
    })
if (-not $Demo -and -not $PassThru) { "Trying $(Get-Count $doors.Count 'place'). This takes a few seconds..." }
$pc = if ($Demo) { Get-DemoFacts } else { Get-PcFacts -Doors $doors }
$result = Get-Result -Pc $pc -Now $now
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Page -Result $result -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

if ($PassThru) { return [pscustomobject]@{ Facts = $result.Facts; Findings = $result.Findings; Fine = $result.Fine; Unseen = $result.Unseen; Page = $OutFile } }

# What it found, then where it breaks. Nothing about the person who uses it.
if ($Demo) { 'Demo: this PC and everything on it are made up.' }
foreach ($fact in $result.Facts) { '{0,-34} {1}' -f $fact.Name, $fact.Note }
''
"Problems, most basic first: $(@($result.Findings).Count)"
$number = 0
foreach ($finding in $result.Findings) { $number++; "  $number. $($finding.Text)"; foreach ($line in $finding.Do) { "       - $line" } }
"Looks fine: $($result.Fine.Count)"
"Couldn't be checked: $($result.Unseen.Count)"
foreach ($item in $result.Unseen) { "  $($item.Name): $($item.Note)" }
"Never looked at by this script: $($script:NotCovered.Count) things, listed in the page"
"Page saved on this PC: $OutFile"
