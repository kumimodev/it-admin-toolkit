function Find-WriteRisk {
    <#
    Reads a script without running it and lists anything that could change a PC or a tenant.

    It works from a list of what is allowed, not a list of what is banned. So a new command
    fails the build until somebody adds it here on purpose, and that shows up in review.
    #>
    param(
        [Parameter(Mandatory)] [string] $Code,
        [string[]] $AlsoAllowed = @(),
        [string[]] $AlsoTypes = @(),
        [string[]] $AlsoMethods = @(),
        [string[]] $Exactly = @()
    )

    $commands = $AlsoAllowed + @(
        'Join-Path', 'Split-Path', 'Test-Path', 'Get-Command', 'Get-Date', 'ConvertFrom-Json', 'Where-Object'
        'ForEach-Object', 'Select-Object', 'Sort-Object', 'Group-Object', 'Add-Member', 'Write-Warning'
    )
    $types = $AlsoTypes + @(
        'string', 'string[]', 'int', 'int[]', 'long', 'bool', 'switch', 'datetime', 'object[]', 'hashtable', 'scriptblock', 'version'
        'pscustomobject', 'ordered', 'uri', 'regex', 'math', 'cultureinfo', 'CmdletBinding', 'OutputType', 'Parameter'
        'ValidateSet', 'ValidatePattern', 'ValidateNotNullOrEmpty', 'AllowEmptyCollection'
        'System.Exception', 'System.IO.File', 'System.Net.WebUtility', 'System.Text.StringBuilder', 'System.Text.UTF8Encoding'
        'System.Collections.Generic.List[object]', 'System.Collections.Generic.List[string]', 'System.Globalization.DateTimeStyles'
        'System.Management.Automation.PSPropertySet', 'System.Management.Automation.PSMemberInfo[]'
    )
    # WriteAllText saves the page. It may appear once per script, checked below.
    $methods = $AlsoMethods + @(
        'Add', 'AddDays', 'AddHours', 'AddMinutes', 'AppendLine', 'ContainsKey', 'Escape', 'EscapeDataString', 'Floor'
        'GetUnresolvedProviderPathFromPSPath', 'HtmlEncode', 'Matches', 'new', 'Parse', 'Replace', 'Substring', 'ToLocalTime'
        'ToLowerInvariant', 'ToString', 'ToUniversalTime', 'Trim', 'TrimEnd', 'UnescapeDataString', 'WriteAllText'
    )

    $errors = $null
    $tree = [System.Management.Automation.Language.Parser]::ParseInput($Code, [ref] $null, [ref] $errors)
    foreach ($problem in $errors) { "doesn't parse: $($problem.Message)" }

    $own = @($tree.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true).Name)
    foreach ($name in $own | Where-Object { $commands -contains $_ }) { "the script replaces the command $name with its own" }

    foreach ($command in $tree.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $line = "line $($command.Extent.StartLineNumber)"
        $text = $command.Extent.Text
        $name = $command.GetCommandName()
        if (-not $name) {
            # The page builder and the one-read wrapper are the only two that run something held in a variable.
            if (-not ($text.StartsWith('& $add ') -or $text -ceq '& $Read')) { "${line}: runs a command that is only known at run time: $text" }
        }
        elseif ($Exactly -ccontains $text) { continue }
        elseif ($commands -notcontains $name -and $own -notcontains $name) { "${line}: $text is not on the allowed list" }
    }

    foreach ($call in $tree.FindAll({ $args[0] -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) {
        $method = $call.Member.Extent.Text
        if ($methods -notcontains $method) { "line $($call.Extent.StartLineNumber): the method $method() is not on the allowed list" }
    }

    $saves = @($tree.FindAll({ $args[0] -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $args[0].Member.Extent.Text -eq 'WriteAllText' }, $true))
    if ($saves.Count -ne 1 -or $saves[0].Arguments[0].Extent.Text -ne '$OutFile') { 'the script should write one file, the page at $OutFile' }

    foreach ($redirect in $tree.FindAll({ $args[0] -is [System.Management.Automation.Language.FileRedirectionAst] }, $true)) {
        "line $($redirect.Extent.StartLineNumber): sends output to a file"
    }

    # Members set on objects or static properties written to, like $service.StartType = 'Disabled'.
    foreach ($set in $tree.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left -is [System.Management.Automation.Language.MemberExpressionAst] }, $true)) {
        if ($set.Left.Extent.Text -notmatch '^\$(check|signIn)\.') { "line $($set.Extent.StartLineNumber): changes something on an object: $($set.Extent.Text)" }
    }

    $used = $tree.FindAll({
            $args[0] -is [System.Management.Automation.Language.TypeExpressionAst] -or
            $args[0] -is [System.Management.Automation.Language.TypeConstraintAst] -or
            $args[0] -is [System.Management.Automation.Language.AttributeAst]
        }, $true)
    foreach ($type in $used) {
        if ($types -notcontains $type.TypeName.FullName) { "line $($type.Extent.StartLineNumber): the type [$($type.TypeName.FullName)] is not on the allowed list" }
    }
}
