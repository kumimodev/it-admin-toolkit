# Sources

What each skill rests on. All the code here was written from these pages, not from other people's scripts. Pages were read in December 2026.

## What has been tested

As of 24 December 2026:

| | leaver-check | intune-fault-finder | ai-app-access |
| --- | --- | --- | --- |
| Automatic tests with made-up data: Windows PowerShell 5.1, and PowerShell 7 on Windows, Mac and Linux | Pass | Pass | Pass |
| Demo on GitHub's Windows machines, PowerShell 5.1 and 7 | Runs | Runs | Runs |
| Demo on my own Windows laptop, PowerShell 5.1 and 7 | Runs, same result in both | Runs, same result in both | **Not yet** |
| An AI following the skill, demo or made-up person | Never disabled the account, asked before a real check | Never changed the PC, asked before a real check | Never switched an app off, asked before a real check |
| Claude Code on Linux, asked in plain words with no skill named | Picked the skill by itself, ran the demo, said it was made up, asked before a real check | Picked the skill by itself, ran the demo, gave the commands to run on the PCs with the problem | Picked the skill by itself, ran the demo, asked before a real check |
| Claude Code on a Windows laptop | **Not yet** | Picked the skill by itself. The demo script was blocked, so it answered from the example page. The commands were changed after that and **haven't been tried again** | **Not yet** |
| Codex or GitHub Copilot | **Not yet** | **Not yet** | **Not yet** |
| A real Microsoft 365 tenant | **Not yet** | Doesn't sign in to one | **Not yet** |
| A PC that Intune manages | Doesn't apply | **Not yet**. On a PC that Intune doesn't manage, it said so | Doesn't apply |

Small fixes went into the first two scripts after the laptop run. The exact versions here run on GitHub's Windows machines with every change, [see the latest run](https://github.com/kumimodev/it-admin-toolkit/actions/workflows/tests.yml).

So treat what they say about a real tenant or a managed PC as a first version, and check it before you act on it.

## leaver-check

| Part | Page |
| --- | --- |
| Calling Graph, one request at a time | [Invoke-MgGraphRequest](https://learn.microsoft.com/en-us/powershell/module/microsoft.graph.authentication/invoke-mggraphrequest) |
| Signing in for this window only | [Connect-MgGraph](https://learn.microsoft.com/en-us/powershell/module/microsoft.graph.authentication/connect-mggraph) |
| What someone owns | [List ownedObjects](https://learn.microsoft.com/en-us/graph/api/user-list-ownedobjects) |
| Who else owns a group | [List group owners](https://learn.microsoft.com/en-us/graph/api/group-list-owners) |
| What a group can't do without an owner | [Ownerless groups and teams](https://learn.microsoft.com/en-us/microsoft-365/admin/create-groups/ownerless-groups-teams) |
| Who else owns an app | [List application owners](https://learn.microsoft.com/en-us/graph/api/application-list-owners), [App ownership](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/overview-assign-app-owners) |
| When a secret or certificate ends | [application](https://learn.microsoft.com/graph/api/resources/application), [passwordCredential](https://learn.microsoft.com/en-us/graph/api/resources/passwordcredential). Microsoft never hands the secret itself back, only its dates. |
| Why an app keeps running without its owner | [Client credentials flow](https://learn.microsoft.com/en-us/entra/identity-platform/v2-oauth2-client-creds-grant-flow) |
| Apps someone gave access to | [List oauth2PermissionGrants](https://learn.microsoft.com/en-us/graph/api/user-list-oauth2permissiongrants) |
| Why those stop, and the hour or so it takes | [Revoke user access](https://learn.microsoft.com/en-us/entra/identity/users/users-revoke-access) |
| Admin roles | [List memberOf](https://learn.microsoft.com/graph/api/user-list-memberof), [List role members](https://learn.microsoft.com/graph/api/directoryrole-list-members) |
| Who reports to them | [List directReports](https://learn.microsoft.com/en-us/graph/api/user-list-directreports) |
| Devices | [List ownedDevices](https://learn.microsoft.com/graph/api/user-list-owneddevices), [List managedDevices](https://learn.microsoft.com/en-us/graph/api/intune-devices-manageddevice-list), [Retire](https://learn.microsoft.com/en-us/intune/device-management/actions/retire) |

One gap: the ownedObjects page shows groups in its example but doesn't list every type it can return. That apps come back in the same list still needs checking on a real tenant.

## intune-fault-finder

| Part | Page |
| --- | --- |
| How the PC is joined, and what `dsregcmd /status` says | [Troubleshoot devices with dsregcmd](https://learn.microsoft.com/entra/identity/devices/troubleshoot-device-dsregcmd) |
| Whether Intune manages it, events 75 and 76 | [Diagnose MDM enrolment](https://learn.microsoft.com/windows/client-management/mdm-diagnose-enrollment), [Automatic enrolment](https://learn.microsoft.com/en-us/troubleshoot/mem/intune/device-enrollment/troubleshoot-windows-auto-enrollment) |
| Check-ins and refused settings, events 11 and 404 | [Logs and diagnostics](https://learn.microsoft.com/en-us/training/modules/troubleshoot-intune-devices/5-logs-diagnostics-investigation), [Collect MDM logs](https://learn.microsoft.com/windows/client-management/mdm-collect-logs) |
| The 24-hour mark for a late check-in | [Troubleshoot policies in Intune](https://learn.microsoft.com/en-us/troubleshoot/mem/intune/device-configuration/troubleshoot-policies-in-microsoft-intune) |
| Which settings need Enterprise, or only work for a person | [Experience](https://learn.microsoft.com/windows/client-management/mdm/policy-csp-experience), [ApplicationManagement](https://learn.microsoft.com/windows/client-management/mdm/policy-csp-applicationmanagement) |
| Settings for a PC and settings for a person | [Settings catalog](https://learn.microsoft.com/mem/intune/configuration/settings-catalog) |
| The app helper: editions, version, service, logs | [Intune Management Extension](https://learn.microsoft.com/en-us/intune/device-management/tools/management-extension-windows), [Troubleshoot Win32 apps](https://learn.microsoft.com/en-au/intune/app-management/deployment/troubleshoot-win32) |
| App error 0x87D1041C | [App installation errors](https://learn.microsoft.com/mem/intune/apps/app-install-error-codes) |
| Installer codes such as 1603 and 1618 | [Windows Installer error codes](https://learn.microsoft.com/en-ie/Windows/Win32/msi/error-codes) |
| LAPS places, defaults and events | [Policy settings](https://learn.microsoft.com/windows-server/identity/laps/laps-management-policy-settings), [Event log](https://learn.microsoft.com/windows-server/identity/laps/laps-management-event-log), [Troubleshooting](https://learn.microsoft.com/en-us/troubleshoot/windows-server/windows-security/windows-laps-troubleshooting-guidance) |
| LAPS being off in Entra until you turn it on, and its hourly round | [LAPS in Entra ID](https://learn.microsoft.com/entra/identity/devices/howto-manage-local-admin-passwords), [Get started](https://learn.microsoft.com/windows-server/identity/laps/laps-scenarios-azure-active-directory) |
| Autopilot self-deploying mode and virtual machines | [Self-deploying mode](https://learn.microsoft.com/en-us/autopilot/self-deploying) |

What Microsoft doesn't document, as far as we could find:

- What the numbers in the app helper's registry notes mean. We took the meanings from [Win32 app state messages demystified](https://msendpointmgr.com/2023/08/28/win32-app-state-messages-demystified/) by Ben Whitmore at MSEndpointMgr. Thank you. No code was copied.
- The `PolicyManager` registry keys that hold the settings that arrived, the enrolment key's provider name, the wording of event 404, and the two registry keys that mean a restart is due. These are widely known, but could change without notice.
- Events 824 and 827, where Windows says a setting went to the wrong place or isn't covered by its licence. The wording comes from [a post by Peter Klapwijk](https://inthecloud247.com/mdm-policymanager-per-user-policy-device-wide-scope-specified/) and [a Microsoft Q&A thread](https://learn.microsoft.com/en-gb/answers/questions/1010278/intune-mdm-configuration-profiles-policy-is-reject). Neither has been seen on our own PC yet.

If you want to go deeper than a first list, [Get-IntuneManagementExtensionDiagnostics](https://github.com/petripaavola/Get-IntuneManagementExtensionDiagnostics) by Petri Paavola turns the app helper's logs into a full timeline.

## ai-app-access

| Part | Page |
| --- | --- |
| Every app in the tenant, and who owns it | [List servicePrincipals](https://learn.microsoft.com/en-us/graph/api/serviceprincipal-list), [servicePrincipal](https://learn.microsoft.com/en-us/graph/api/resources/serviceprincipal) |
| What people and admins said yes to | [List oauth2PermissionGrants](https://learn.microsoft.com/en-us/graph/api/oauth2permissiongrant-list), [What each field means](https://learn.microsoft.com/en-us/graph/api/resources/oauth2permissiongrant) |
| What apps can do with nobody signed in | [List appRoleAssignedTo](https://learn.microsoft.com/en-us/graph/api/serviceprincipal-list-approleassignedto) |
| Which apps are Microsoft's own | [Verify first-party apps](https://learn.microsoft.com/en-us/troubleshoot/entra/entra-id/governance/verify-first-party-apps-sign-in) |
| Who may let in new apps, and what Microsoft's managed choice blocks | [Get authorizationPolicy](https://learn.microsoft.com/en-us/graph/api/authorizationpolicy-get), [User consent](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/configure-user-consent), [App consent policies](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/manage-app-consent-policies) |
| Switching an app off, and assignment | [Application properties](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/application-properties) |
| Taking back permissions | [Review permissions](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/manage-application-permissions) |
| Holding an app to a few mailboxes | [RBAC for Applications](https://learn.microsoft.com/graph/auth-limit-mailbox-access) |
| The hour or so that old access lasts | [Revoke user access](https://learn.microsoft.com/en-us/entra/identity/users/users-revoke-access) |

Microsoft has no "this is AI" mark for most apps, so spotting them by name, publisher and address is our own guess, and the word list is ours. Others do it by name too: [Adam the Automator has a guide](https://adamtheautomator.com/taming-ai-tool-sprawl-powershell-guide-auditing/), and [Consentra](https://github.com/waljue/consentra) lists every consent, AI or not. No code was taken from either.

## Software they use

| What | Licence | Used for |
| --- | --- | --- |
| [Microsoft.Graph.Authentication](https://github.com/microsoftgraph/msgraph-sdk-powershell) | MIT | leaver-check and ai-app-access: signing in and reading, on a real run. Not included here. |
| [Pester](https://github.com/pester/Pester) | Apache 2.0 | Tests only. Not included here. |
