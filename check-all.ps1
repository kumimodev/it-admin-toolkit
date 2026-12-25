#requires -Version 5.1

<#
.SYNOPSIS
Runs the six tenant-wide checks in one go, with one sign-in, and saves a front page that links to each.

.DESCRIPTION
Runs app-secrets, unused-accounts, admin-sign-in, ai-app-access, ownerless-groups and quiet-devices,
one after another. You sign in once, with every read permission they need between them. Each
check saves its own page in a new folder, and this saves index.html there, with what each check
found and a link to its page.

The leaver check and the Intune fault finder aren't in it. The leaver check needs a name, and the
fault finder runs on the PC with the problem.

It only reads, like each check on its own. On screen you get counts and what to look at first,
with no names from your tenant. The names are in the saved pages.

.PARAMETER Demo
Runs every check on the same made-up company. No sign-in, and nothing is sent anywhere.

.PARAMETER TenantId
Which tenant to sign in to, if your account can reach more than one.

.PARAMETER Folder
Where to save the pages. It must not exist yet. By default it's a new folder in the current one.

.EXAMPLE
./check-all.ps1 -Demo

.EXAMPLE
./check-all.ps1

.LINK
https://kumimo.dev
#>
[CmdletBinding()]
param(
    [switch] $Demo,
    [string] $TenantId,
    [string] $Folder
)

# The checks it runs, in this order. Only these, and only from this toolkit's own folder.
$script:Checks = @(
    [pscustomobject]@{ Name = 'admin-sign-in'; About = 'How your admins sign in, and how many Global Administrators you have' }
    [pscustomobject]@{ Name = 'app-secrets'; About = 'App secrets and single sign-on certificates that run out soon' }
    [pscustomobject]@{ Name = 'ai-app-access'; About = 'AI apps that can reach company data, and who let them in' }
    [pscustomobject]@{ Name = 'unused-accounts'; About = 'Accounts nobody has used in 90 days, and the licences they hold' }
    [pscustomobject]@{ Name = 'ownerless-groups'; About = 'Teams and groups with nobody looking after them' }
    [pscustomobject]@{ Name = 'quiet-devices'; About = 'Devices that stopped checking in, and old records in Entra' }
)

# Read-only. Every permission the six checks ask for, so one sign-in covers them all.
$script:GraphScopes = @(
    'Directory.Read.All'
    'AuditLog.Read.All'
    'Policy.Read.All'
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
            "To see sample reports without it, run: ./check-all.ps1 -Demo")
    }

    $context = Get-MgContext
    $missing = @($script:GraphScopes | Where-Object { $context.Scopes -notcontains $_ })
    $otherTenant = $TenantId -and $context.TenantId -ne $TenantId
    if ($context -and $missing.Count -eq 0 -and -not $otherTenant) { return $false }

    $signIn = @{
        Scopes       = $script:GraphScopes
        ContextScope = 'Process'
        NoWelcome    = $true
        ErrorAction  = 'Stop'
    }
    if ($TenantId) { $signIn.TenantId = $TenantId }
    Connect-MgGraph @signIn
    $true
}

function Protect { param([string] $Text) [System.Net.WebUtility]::HtmlEncode($Text) }

function Get-Count { param([int] $Number, [string] $One, [string] $Many = "${One}s") if ($Number -eq 1) { "1 $One" } else { "$Number $Many" } }

function ConvertTo-Index {
    # The front page. It holds only what the checks print on screen, so no names, plus links to their pages.
    param([object[]] $Runs, [datetime] $Now, [switch] $Demo)

    $found = ($Runs | ForEach-Object { $_.Findings.Count } | Measure-Object -Sum).Sum
    $failed = @($Runs | Where-Object { $_.Problem }).Count
    $text = [System.Text.StringBuilder]::new()
    $add = { param([string] $Line) $null = $text.AppendLine($Line) }

    & $add '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
    & $add '<meta http-equiv="Content-Security-Policy" content="default-src ''none''; style-src ''unsafe-inline''">'
    & $add '<title>Tenant check</title><style>'
    & $add $script:IndexStyle
    & $add '</style></head><body><main>'
    if ($Demo) { & $add '<p class="demo">Demo. The company and everything here are made up.</p>' }
    & $add "<h1>$(Protect "$(Get-Count $found 'thing') to look at, across $(Get-Count $Runs.Count 'check')")</h1>"
    & $add '<p class="purpose">Each check has its own page with the names and what to do. Start with the first line of each.</p>'
    if ($failed) { & $add "<p class=""alert"">$(Protect "$(Get-Count $failed 'check') didn't run, so this isn't the whole picture.")</p>" }

    foreach ($run in $Runs) {
        & $add '<section class="card">'
        if ($run.Problem) {
            & $add "<h2>$(Protect $run.Name)</h2><p class=""about"">$(Protect $run.About)</p>"
            & $add "<p class=""alert"">$(Protect "Didn't run: $($run.Problem)")</p>"
        }
        else {
            & $add "<h2><a href=""$(Protect $run.File)"">$(Protect $run.Name)</a> <span class=""num"">$(Protect (Get-Count $run.Findings.Count 'thing'))</span></h2><p class=""about"">$(Protect $run.About)</p>"
            if ($run.Findings.Count) {
                & $add '<ol>'
                foreach ($finding in $run.Findings) { & $add "<li>$(Protect $finding.Text)</li>" }
                & $add '</ol>'
            }
            else { & $add '<p>Nothing to look at, as far as it can see.</p>' }
            $rest = "$(Get-Count $run.Fine.Count 'thing') looked fine"
            if ($run.Unseen.Count) { $rest += ", $(Get-Count $run.Unseen.Count 'thing') couldn't be checked" }
            & $add "<p class=""rest"">$(Protect $rest). <a href=""$(Protect $run.File)"">Open the page</a></p>"
        }
        & $add '</section>'
    }

    & $add "<footer>$(Protect "Checked on $($Now.ToLocalTime().ToString('d MMMM yyyy, HH:mm', [cultureinfo]::InvariantCulture)). Nothing was changed, this only reads. The pages it links to name people, so keep the folder private.") Free tool from <a href=""https://kumimo.dev"" rel=""noreferrer"">kumimo.dev</a>.</footer>"
    & $add '</main></body></html>'
    $text.ToString()
}

$script:IndexStyle = @'
:root { color-scheme: light dark; --page: #f6f7f5; --card: #ffffff; --ink: #1b2320; --soft: #56625c; --line: #dbe0dc; --tone: #b3431e; --link: #1f5f8b; }
@media (prefers-color-scheme: dark) { :root { --page: #131816; --card: #1c2320; --ink: #e8ece9; --soft: #a3aea8; --line: #323b37; --tone: #f0906b; --link: #8dbbe6; } }
* { box-sizing: border-box; }
body { margin: 0; background: var(--page); color: var(--ink); font: 16px/1.45 system-ui, "Segoe UI", sans-serif; }
main { max-width: 56rem; margin: 0 auto; padding: 1.5rem 1.25rem 2.5rem; }
h1 { font-size: clamp(1.45rem, 4vw, 1.9rem); line-height: 1.2; margin: 0; }
h2 { font-size: 1.1rem; margin: 0; }
a { color: var(--link); }
.demo, .about, .rest, footer { color: var(--soft); font-size: .9rem; }
.demo { margin: 0 0 .5rem; }
.purpose { font-size: 1.05rem; margin: .4rem 0 0; }
.alert { border-left: 4px solid var(--tone); background: var(--card); padding: .5rem .85rem; }
.card { background: var(--card); border: 1px solid var(--line); border-radius: .5rem; padding: .9rem 1rem; margin-top: 1rem; }
.about { margin: .2rem 0 0; }
.num { color: var(--tone); font-weight: 400; font-size: .95rem; margin-left: .35rem; }
ol { margin: .6rem 0 0; padding-left: 1.4rem; }
.rest { margin: .6rem 0 0; }
footer { margin-top: 1.25rem; }
'@

# ---- Run it ----

$now = (Get-Date).ToUniversalTime()
if (-not $Folder) { $Folder = 'tenant-check-{0}' -f $now.ToLocalTime().ToString('yyyy-MM-dd-HHmmss') }
$Folder = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($Folder)
if (Test-Path -LiteralPath $Folder) { throw "$Folder is already there. Pick a new folder, so no earlier pages get replaced." }
foreach ($check in $script:Checks) {
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot "skills/$($check.Name)/scripts/$($check.Name).ps1"))) { throw "Can't find the $($check.Name) check next to this script. Keep the toolkit's folders together." }
}

$opened = $false
$runs = [System.Collections.Generic.List[object]]::new()
try {
    if (-not $Demo) { $opened = Connect-GraphReadOnly -TenantId $TenantId }
    $null = New-Item -ItemType Directory -Path $Folder -ErrorAction Stop
    foreach ($check in $script:Checks) {
        $path = Join-Path $PSScriptRoot "skills/$($check.Name)/scripts/$($check.Name).ps1"
        $file = "$($check.Name).html"
        $options = @{ OutFile = (Join-Path $Folder $file); PassThru = $true }
        if ($Demo) { $options['Demo'] = $true }
        if ($TenantId) { $options['TenantId'] = $TenantId }
        Write-Host "Running $($check.Name)..."
        try {
            $result = & $path @options
            $runs.Add([pscustomobject]@{ Name = $check.Name; About = $check.About; File = $file; Findings = @($result.Findings); Fine = @($result.Fine); Unseen = @($result.Unseen); Problem = $null })
        }
        catch {
            $runs.Add([pscustomobject]@{ Name = $check.Name; About = $check.About; File = $file; Findings = @(); Fine = @(); Unseen = @(); Problem = $_.Exception.Message })
        }
    }
}
finally {
    if ($opened) { $null = Disconnect-MgGraph -ErrorAction SilentlyContinue }
}

$OutFile = Join-Path $Folder 'index.html'
[System.IO.File]::WriteAllText($OutFile, (ConvertTo-Index -Runs $runs -Now $now -Demo:$Demo), [System.Text.UTF8Encoding]::new($false))

# Counts and what to look at first, with no names. Those stay in the saved pages.
if ($Demo) { 'Demo: this company and everything in it are made up.' }
foreach ($run in $runs) {
    if ($run.Problem) { "  $($run.Name): didn't run. $($run.Problem)"; continue }
    $first = if ($run.Findings.Count) { " First: $($run.Findings[0].Text)" } else { '' }
    "  $($run.Name): $(Get-Count $run.Findings.Count 'thing') to look at.$first"
}
"Pages saved on this PC. Open this one first: $OutFile"
