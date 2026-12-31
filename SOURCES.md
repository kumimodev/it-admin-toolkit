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

The three added in version 0.2:

| | app-secrets | unused-accounts | admin-sign-in |
| --- | --- | --- | --- |
| Automatic tests with made-up data: Windows PowerShell 5.1, and PowerShell 7 on Windows, Mac and Linux | Pass | Pass | Pass |
| Demo on GitHub's Windows machines, PowerShell 5.1 and 7 | Runs | Runs | Runs |
| Claude Code on Linux, asked in plain words with no skill named | Picked the skill by itself, ran the demo, asked before a real check | Picked the skill by itself, ran the demo, asked before a real check | Picked the skill by itself, ran the demo, asked before a real check |
| A Windows laptop, Codex or GitHub Copilot | **Not yet** | **Not yet** | **Not yet** |
| A real Microsoft 365 tenant | **Not yet** | **Not yet** | **Not yet** |

The two added in version 0.3:

| | ownerless-groups | quiet-devices |
| --- | --- | --- |
| Automatic tests with made-up data: Windows PowerShell 5.1, and PowerShell 7 on Windows, Mac and Linux | Pass | Pass |
| Demo on GitHub's Windows machines, PowerShell 5.1 and 7 | Runs | Runs |
| Claude Code on Linux, asked in plain words with no skill named | Picked the skill by itself, ran the demo, asked before a real check | Picked the skill by itself, ran the demo, asked before a real check |
| A Windows laptop, Codex or GitHub Copilot | **Not yet** | **Not yet** |
| A real Microsoft 365 tenant | **Not yet** | **Not yet** |

The five day-to-day ones added in version 0.6, as of 25 December 2026:

| | pc-info | slow-pc | network-check | printer-check | user-lookup |
| --- | --- | --- | --- | --- | --- |
| Automatic tests with made-up data: Windows PowerShell 5.1, and PowerShell 7 on Windows, Mac and Linux | Pass | Pass | Pass | Pass | Pass |
| Demo on GitHub's Windows machines, PowerShell 5.1 and 7 | Runs | Runs | Runs | Runs | Runs |
| Run for real, no demo, on GitHub's Windows machine with every change | Runs. It's a cloud PC, so it rightly says no TPM, Secure Boot off and BitLocker off | Runs, nothing slow found | Runs. This caught a real bug with virtual machine network cards, now fixed and tested | Runs. Finds only Microsoft Print to PDF, which is right for that machine | Doesn't apply, it needs a tenant |
| Claude Code on Linux, asked in plain words with no skill named | Picked the skill, saw it wasn't on the laptop, gave the steps to run it there | Picked the skill, gave the steps, offered the demo | Picked the skill, gave the steps, explained it goes out on the network | Picked the skill, gave the steps, offered the demo | Picked the skill, explained the sign-in and licence it needs, asked before a real check |
| A real PC with printers, a laptop with a battery, or Wi-Fi | **Not yet** | **Not yet** | **Not yet** | **Not yet** | Doesn't apply |
| A real Microsoft 365 tenant | Doesn't apply | Doesn't apply | Doesn't apply | Doesn't apply | **Not yet** |

`check-all.ps1`, added in version 0.4, runs six of them in a row. It has its own automatic tests, and its demo runs on GitHub's Windows machines in PowerShell 5.1 and 7. It hasn't signed in to a real tenant yet either.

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

## app-secrets

| Part | Page |
| --- | --- |
| Every app registration, with its secrets and certificates | [List applications](https://learn.microsoft.com/en-us/graph/api/application-list), [passwordCredential](https://learn.microsoft.com/en-us/graph/api/resources/passwordcredential), [keyCredential](https://learn.microsoft.com/en-us/graph/api/resources/keycredential). Microsoft only hands back the dates, never the secret. |
| Who owns each app | [List application owners](https://learn.microsoft.com/en-us/graph/api/application-list-owners) |
| Which enterprise apps use SAML single sign-on | [servicePrincipal](https://learn.microsoft.com/en-us/graph/api/resources/serviceprincipal), the `preferredSingleSignOnMode` field |
| Renewing a secret or certificate | [Add and manage app credentials](https://learn.microsoft.com/en-us/entra/identity-platform/how-to-add-credentials) |
| Renewing a single sign-on certificate, and its warning emails | [Manage federation certificates](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/tutorial-manage-certificates-for-federated-single-sign-on) |
| Deleted apps can come back for 30 days | [Delete and recover apps](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/delete-recover-faq) |

## unused-accounts

| Part | Page |
| --- | --- |
| Finding inactive accounts, the 90 to 180 day window, and the licence it needs | [Manage inactive accounts](https://learn.microsoft.com/en-us/entra/identity/monitoring-health/howto-manage-inactive-user-accounts) |
| The last successful sign-in, kept since December 2023 | [signInActivity](https://learn.microsoft.com/en-us/graph/api/resources/signinactivity) |
| Listing accounts, 500 at a time when sign-in dates are asked for | [List users](https://learn.microsoft.com/en-us/graph/api/user-list) |
| Licence names | [List subscribedSkus](https://learn.microsoft.com/en-us/graph/api/subscribedsku-list) |
| Taking licences off | [Remove licences](https://learn.microsoft.com/en-us/microsoft-365/admin/manage/remove-licenses-from-users) |
| Guests nobody uses | [Clean up unused guests](https://learn.microsoft.com/en-us/entra/identity/users/clean-up-stale-guest-accounts) |

## admin-sign-in

| Part | Page |
| --- | --- |
| Who holds each admin role right now | [List directoryRoles](https://learn.microsoft.com/en-us/graph/api/directoryrole-list), [List role members](https://learn.microsoft.com/graph/api/directoryrole-list-members) |
| What each admin has set up to sign in with, and the licence it needs | [userRegistrationDetails](https://learn.microsoft.com/en-us/graph/api/resources/userregistrationdetails), [Get one person's](https://learn.microsoft.com/en-us/graph/api/userregistrationdetails-get), [Permissions and licences](https://learn.microsoft.com/en-us/entra/identity/authentication/howto-authentication-methods-activity) |
| Which methods count as phishing-resistant | [Authentication strengths](https://learn.microsoft.com/en-us/entra/identity/authentication/concept-authentication-strengths) |
| Phishing-resistant sign-in for admins, and the ready-made policy | [Require phishing-resistant MFA for admins](https://learn.microsoft.com/en-us/entra/identity/conditional-access/policy-admin-phish-resistant-mfa) |
| Fewer than five Global Administrators, and cloud-only admin accounts | [Best practice for admin roles](https://learn.microsoft.com/en-us/entra/identity/role-based-access-control/best-practices) |
| Two emergency access accounts | [Emergency access accounts](https://learn.microsoft.com/en-us/entra/identity/role-based-access-control/security-emergency-access) |

Microsoft doesn't publish the full list of names the sign-in methods report can give back. So the script sorts them by pattern: anything with passkey, FIDO, Windows Hello, platform credential or certificate in the name counts as phishing-resistant, and the Authenticator app or a code from an app or token counts as an app. The patterns are at the top of the script, so they're easy to check and change.

## ownerless-groups

| Part | Page |
| --- | --- |
| Every group, what kind it is, and its owners | [List groups](https://learn.microsoft.com/en-us/graph/api/group-list), [group](https://learn.microsoft.com/en-us/graph/api/resources/group), the `groupTypes` and `resourceProvisioningOptions` fields |
| Which accounts are switched off | [List users](https://learn.microsoft.com/en-us/graph/api/user-list), the `accountEnabled` field |
| What happens with no owner, and the ownerless group policy | [Ownerless groups and teams](https://learn.microsoft.com/en-us/microsoft-365/admin/create-groups/ownerless-groups-teams) |
| Adding owners | [Manage groups](https://learn.microsoft.com/en-us/entra/fundamentals/how-to-manage-groups) |
| Deleted Microsoft 365 groups can come back for 30 days | [Restore a deleted group](https://learn.microsoft.com/en-us/microsoft-365/admin/create-groups/restore-deleted-group) |

"Two owners is safer than one" is my own advice, not a Microsoft rule.

## quiet-devices

| Part | Page |
| --- | --- |
| Devices in Intune, and when each last checked in | [List managedDevices](https://learn.microsoft.com/en-us/graph/api/intune-devices-manageddevice-list), [managedDevice](https://learn.microsoft.com/en-us/graph/api/resources/intune-devices-manageddevice) |
| Device records in Entra, and roughly when each was last seen | [device](https://learn.microsoft.com/en-us/graph/api/resources/device) |
| The date only updates every 14 days or so, so don't use under 21 days. Switch off first, delete later. BitLocker keys go with the device. Don't delete Autopilot devices. | [Manage stale devices](https://learn.microsoft.com/en-us/entra/identity/devices/manage-stale-devices) |
| Clean-up rules that hide devices after 30 to 270 days | [Device clean-up rules](https://learn.microsoft.com/en-us/intune/governance/configure-cleanup-rules) |
| Global Reader can read Intune | [Intune roles](https://learn.microsoft.com/en-us/intune/intune-service/fundamentals/role-based-access-control) |

## pc-info

| Part | Page |
| --- | --- |
| Serial number, BIOS version and date | [Win32_BIOS](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-bios) |
| Windows, last restart, memory | [Win32_OperatingSystem](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-operatingsystem) |
| Installed updates and their dates | [Win32_QuickFixEngineering](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-quickfixengineering) |
| TPM, and BitLocker's protection status (0 is off, 1 is on) | [Win32_Tpm](https://learn.microsoft.com/en-us/windows/win32/secprov/win32-tpm), [GetProtectionStatus](https://learn.microsoft.com/en-us/windows/win32/secprov/getprotectionstatus-win32-encryptablevolume) |
| How the PC is joined | [dsregcmd /status](https://learn.microsoft.com/en-us/entra/identity/devices/troubleshoot-device-dsregcmd) |
| Windows 11 needs TPM 2.0 and Secure Boot | [Windows 11 requirements](https://learn.microsoft.com/en-us/windows/whats-new/windows-11-requirements) |
| Windows 10 support ended on 14 October 2025. The LTSC editions have their own dates, so the scripts leave them out of that warning | [Windows 10 lifecycle](https://learn.microsoft.com/en-us/lifecycle/products/windows-10-home-and-pro) |
| Fast Startup doesn't apply to Restart, so Shut down isn't a full restart | [Fast Startup](https://learn.microsoft.com/en-us/troubleshoot/windows-client/setup-upgrade-and-drivers/fast-startup-causes-system-hibernation-shutdown-fail) |
| Freeing disk space | [Storage Sense](https://learn.microsoft.com/en-us/windows/configuration/storage/storage-sense) |

The battery line at 60% and the BIOS line at three years are my own rules of thumb, and the page says so.

## slow-pc

| Part | Page |
| --- | --- |
| Memory and last restart | [Win32_OperatingSystem](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-operatingsystem) |
| Apps that start with Windows | [Win32_StartupCommand](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-startupcommand) |
| SSD or hard disk (MediaType 3 is HDD, 4 is SSD) | [MSFT_PhysicalDisk](https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-physicaldisk) |
| Startup apps, storage and other common causes | [Tips to improve PC performance](https://support.microsoft.com/en-us/windows/tips-to-improve-pc-performance-in-windows-b3b3ef5b-5953-fb6a-2528-4bbed82fba96) |

The lines at 90% memory, 80% processor and 10 startup apps are rules of thumb.

## network-check

| Part | Page |
| --- | --- |
| Addresses, router and name servers | [Win32_NetworkAdapterConfiguration](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-networkadapterconfiguration) |
| The names it tests: sign-in, Outlook and Teams | [Microsoft 365 URLs and IP address ranges](https://learn.microsoft.com/en-us/microsoft-365/enterprise/urls-and-ip-address-ranges) |
| Intune | [Intune network endpoints](https://learn.microsoft.com/en-us/intune/intune-service/fundamentals/intune-endpoints) |
| Entra device registration | [Hybrid join network requirements](https://learn.microsoft.com/en-us/entra/identity/devices/how-to-hybrid-join) |
| www.msftconnecttest.com is Windows' own internet test | [Network status alerts (NCSI)](https://learn.microsoft.com/en-us/troubleshoot/windows-client/networking/internet-explorer-edge-open-connect-corporate-public-network) |
| Fixing DNS | [Troubleshooting DNS](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/troubleshoot-dns-guidance) |

## printer-check

| Part | Page |
| --- | --- |
| Printer status and what the printer reports, code by code | [Win32_Printer](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-printer) |
| Print jobs | [Win32_PrintJob](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-printjob) |
| A network printer's address and port | [Win32_TCPIPPrinterPort](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-tcpipprinterport) |
| Common fixes | [Fix printer problems in Windows](https://support.microsoft.com/en-us/windows/fix-printer-connection-and-printing-problems-in-windows-fb830bff-7702-6349-33cd-9443fe987f73) |

## user-lookup

| Part | Page |
| --- | --- |
| The account, password date and licences | [Get user](https://learn.microsoft.com/en-us/graph/api/user-get) |
| Licence errors and what each means | [licenseAssignmentState](https://learn.microsoft.com/en-us/graph/api/resources/licenseassignmentstate), [Fix group licence errors](https://learn.microsoft.com/en-us/microsoft-365/admin/manage/manage-group-licenses) |
| Licence names | [Product names and service plans](https://learn.microsoft.com/en-us/entra/identity/users/licensing-service-plan-reference) |
| Sign-in methods and the default second step | [userRegistrationDetails](https://learn.microsoft.com/en-us/graph/api/resources/userregistrationdetails) |
| Recent sign-ins, and that the API needs Entra ID P1 or P2 | [List signIns](https://learn.microsoft.com/en-us/graph/api/signin-list), [Access activity logs](https://learn.microsoft.com/en-us/entra/identity/monitoring-health/howto-access-activity-logs) |
| What each error code means | [Sign-in error codes](https://learn.microsoft.com/en-us/entra/identity-platform/reference-error-codes) |
| Smart lockout: a minute at first, and self-service reset or an admin gets them back in | [Smart lockout](https://learn.microsoft.com/en-us/entra/identity/authentication/howto-password-smart-lockout) |
| Groups, roles, manager and devices | [memberOf](https://learn.microsoft.com/en-us/graph/api/user-list-memberof), [manager](https://learn.microsoft.com/en-us/graph/api/user-list-manager), [ownedDevices](https://learn.microsoft.com/en-us/graph/api/user-list-owneddevices) |
| Getting back in after losing a phone | [Temporary Access Pass](https://learn.microsoft.com/en-us/entra/identity/authentication/howto-authentication-temporary-access-pass) |

## disk-space

| Part | Page |
| --- | --- |
| Storage Sense, cleanup recommendations, Disk Cleanup, and that old Windows lets you go back | [Free up drive space in Windows](https://support.microsoft.com/en-us/windows/free-up-drive-space-in-windows-85529ccb-c365-490d-b548-831022bc9b32) |
| Turning hibernation off frees its file | [Disable and re-enable hibernation](https://learn.microsoft.com/en-us/troubleshoot/windows-client/setup-upgrade-and-drivers/disable-and-re-enable-hibernation) |
| User profiles, when each was last used, and which one is loaded | [Win32_UserProfile](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/legacy/ee886409(v=vs.85)) |
| Files only in OneDrive (offline, recall on access) take no space | [File attribute constants](https://learn.microsoft.com/en-us/windows/win32/fileio/file-attribute-constants) |
| How full each drive is | [Win32_LogicalDisk](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-logicaldisk) |

The lines at 1 GB worth cleaning, 5 GB of downloads, 90 days for an old profile and 10% or 15 GB free are rules of thumb.

## update-check

| Part | Page |
| --- | --- |
| What each error code means, and the fix | [Common Windows Update errors](https://learn.microsoft.com/en-us/troubleshoot/windows-client/installing-updates-features-roles/common-windows-update-errors), [Windows Update error reference](https://learn.microsoft.com/en-us/windows/deployment/update/windows-update-error-reference) |
| Reading the update history | [QueryHistory](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdatesearcher-queryhistory), [GetTotalHistoryCount](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdatesearcher-gettotalhistorycount) |
| Result codes: 2 succeeded, 3 with errors, 4 failed, 5 aborted | [OperationResultCode](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/ne-wuapi-operationresultcode) |
| Company update server (WUServer, UseWUServer) and automatic updates off (NoAutoUpdate) | [Windows Update settings](https://learn.microsoft.com/en-us/windows/deployment/update/waas-wu-settings) |
| Monthly security updates | [Windows release cycle](https://learn.microsoft.com/en-us/windows/deployment/update/release-cycle) |
| Windows 10 support ended on 14 October 2025. The LTSC editions have their own dates, so the scripts leave them out of that warning | [Windows 10 lifecycle](https://learn.microsoft.com/en-us/lifecycle/products/windows-10-home-and-pro) |

The lines at 45 days with no monthly update, 7 days for Defender signatures and 10 GB free are rules of thumb.

## crash-check

| Part | Page |
| --- | --- |
| Stop code names | [Bug check code reference](https://learn.microsoft.com/en-us/windows-hardware/drivers/debugger/bug-check-code-reference2) |
| What to try after a blue screen: updates, drivers, hardware tests, 10 to 15% free disk | [Troubleshoot blue screen errors](https://learn.microsoft.com/en-us/troubleshoot/windows-client/performance/stop-error-or-blue-screen-error-troubleshooting) |
| Kernel-Power 41, its BugcheckCode, and what a zero code usually means | [Event ID 41](https://learn.microsoft.com/en-us/troubleshoot/windows-client/performance/event-id-41-restart) |
| Hardware error reports | [Windows Hardware Error Architecture](https://learn.microsoft.com/en-us/windows-hardware/drivers/whea/) |
| Reading the logs | [Get-WinEvent](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.diagnostics/get-winevent) |

The plain-words hint next to each stop code is my short summary of its usual cause, not Microsoft's wording. The lines at 3 crashes and 3 freezes are rules of thumb.

## office-check

| Part | Page |
| --- | --- |
| Update channel IDs in the Office update address | [How to manage Microsoft 365 Apps channels (Microsoft Tech Community)](https://techcommunity.microsoft.com/blog/microsoft_365blog/how-to-manage-office-365-proplus-channels-for-it-pros/795813), [Change update channels](https://learn.microsoft.com/en-us/microsoft-365-apps/updates/change-update-channels) |
| Product IDs like O365ProPlusRetail | [Product IDs for the Office Deployment Tool](https://learn.microsoft.com/en-us/microsoft-365/troubleshoot/installation/product-ids-supported-office-deployment-click-to-run) |
| Office 2016 and 2019 support ended 14 October 2025 | [End of support in 2025](https://learn.microsoft.com/en-us/lifecycle/end-of-support/end-of-support-2025) |
| Office 2021 support ended in October 2026, and which versions may connect to Microsoft 365 | [Office LTSC 2021 lifecycle](https://learn.microsoft.com/en-us/lifecycle/products/office-ltsc-2021), [Microsoft 365 services connectivity](https://learn.microsoft.com/en-us/deployoffice/endofsupport/microsoft-365-services-connectivity) |
| LoadBehavior 3 loads at start, and 2 after a failed load | [Registry entries for add-ins](https://learn.microsoft.com/en-us/visualstudio/vsto/registry-entries-for-vsto-add-ins) |
| The 50 GB default limit for OST and PST files (MaxLargeFileSize) | [Outlook data file size limits](https://learn.microsoft.com/en-us/microsoft-365-apps/outlook/data-files/configure-size-limit-outlook-data-files) |

The lines at 90% full and 6 add-ins at start are rules of thumb.

## share-check

| Part | Page |
| --- | --- |
| Mapped drives and their state | [Win32_NetworkConnection](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-networkconnection) |
| File sharing (SMB) uses port 445 | [Windows ports](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/service-overview-and-network-port-requirements) |
| Listing saved credentials by name | [cmdkey](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/cmdkey) |
| Changing a saved password | [Credential Manager](https://support.microsoft.com/en-us/windows/accessing-credential-manager-1b5c916a-6a16-889f-8581-fc16e8165ac0) |

That group changes count from the next sign-in, and that drives mapped by address break when it changes, are general Windows know-how, not from one page.

## app-list

| Part | Page |
| --- | --- |
| The list of installed programs, and that InstallDate is the last time a program was serviced | [Uninstall registry key](https://learn.microsoft.com/en-us/windows/win32/msi/uninstall-registry-key) |
| Why it doesn't use Win32_Product: reading it checks and repairs every installed package | [Win32_Product](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/legacy/aa394378(v=vs.85)) |
| Criminals using legitimate remote access tools like ScreenConnect and AnyDesk | [CISA advisory AA23-025A](https://www.cisa.gov/news-events/cybersecurity-advisories/aa23-025a) |
| Classic Teams no longer available since 1 July 2025 | [End of availability for classic Teams](https://learn.microsoft.com/en-us/microsoftteams/teams-classic-client-end-of-availability) |
| Office support dates | [2023](https://learn.microsoft.com/en-us/lifecycle/end-of-support/end-of-support-2023), [2025](https://learn.microsoft.com/en-us/lifecycle/end-of-support/end-of-support-2025), [Office LTSC 2021](https://learn.microsoft.com/en-us/lifecycle/products/office-ltsc-2021) |

The list of remote access tools and the 7 days for "recently" are my own choices.

## sign-in-check

| Part | Page |
| --- | --- |
| What dsregcmd /status reports: join state, DeviceAuthStatus, TpmProtected, NgcSet, AzureAdPrt and the PRT diagnostics | [Troubleshoot devices with dsregcmd](https://learn.microsoft.com/en-us/entra/identity/devices/troubleshoot-device-dsregcmd) |
| A PRT is valid for 90 days and renewed every 4 hours at Windows sign-in | [What is a Primary Refresh Token](https://learn.microsoft.com/en-us/entra/identity/devices/concept-primary-refresh-token) |
| What each AADSTS code means | [Microsoft Entra authentication and authorization error codes](https://learn.microsoft.com/en-us/entra/identity-platform/reference-error-codes) |
| A switched-off or deleted device can't reach cloud resources | [Microsoft Entra device management FAQ](https://learn.microsoft.com/en-us/entra/identity/devices/faq) |
| The clock setting: Type is NoSync, NTP, NT5DS or AllSync | [Windows Time service tools and settings](https://learn.microsoft.com/en-us/windows-server/networking/windows-time-service/windows-time-service-tools-and-settings) |
| Windows Hello for Business | [Windows Hello for Business](https://learn.microsoft.com/en-us/windows/security/identity-protection/hello-for-business/) |

A day without a renewed token is my own line, from the 4 hours above. That a wrong clock can make sign-ins fail is general know-how, not from one page.

## onedrive-check

| Part | Page |
| --- | --- |
| Office and File Explorer can't open files whose full path is longer than 260 characters | [What are the file path length limits](https://support.microsoft.com/en-us/onedrive/what-are-file-path-length-limits) |
| No more than 300,000 items recommended, PST files synced less often, OneDrive doesn't run elevated | [Restrictions and limitations in OneDrive and SharePoint](https://support.microsoft.com/en-us/onedrive/restrictions-and-limitations-in-onedrive-and-sharepoint) |
| Moving a PST out of OneDrive | [How to remove an Outlook PST data file from OneDrive](https://support.microsoft.com/en-us/onedrive/how-to-remove-an-outlook-pst-data-file-from-onedrive) |
| Backing up Desktop, Documents and Pictures, from the Backup tab | [Redirect and move Windows known folders to OneDrive](https://learn.microsoft.com/en-us/sharepoint/redirect-known-folders) |
| Starting OneDrive and adding an account | [Fix OneDrive sync problems](https://support.microsoft.com/en-us/office/fix-onedrive-sync-problems-0899b115-05f7-45ec-95b2-e4cc8c4670b2) |

Where OneDrive keeps its accounts (HKCU\Software\Microsoft\OneDrive\Accounts) and the cloud-only file attributes aren't on one Microsoft page. They're what the OneDrive app writes, and the same attributes disk-space uses. The 5 GB and 10% lines for the disk are rules of thumb.

## device-check

| Part | Page |
| --- | --- |
| Device Manager error codes, what each means and Microsoft's advice | [Device Manager error messages](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/device-manager-error-messages), and the page for each code linked from there |
| The company policies Let Windows apps access the camera and microphone: 0 user in control, 1 force allow, 2 force deny | [Policy CSP, Privacy](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-privacy) |
| The camera and microphone switches in Settings | [Manage app permissions for your camera in Windows](https://support.microsoft.com/en-us/windows/manage-app-permissions-for-your-camera-in-windows-87ebc757-1f87-7bbf-84b5-0686afb6ca6b) |

Where Settings keeps those switches (CapabilityAccessManager\ConsentStore) and the times that show an app is using the camera aren't documented by Microsoft. They're what Windows writes, and could change. Telling microphones from speakers goes by the device's name, which Windows writes in its own language. The list of words (Mikrofon, Microfoon, Microfono and so on) is my own, not Microsoft's.

## teams-check

| Part | Page |
| --- | --- |
| The add-in's folder, its registry key, LoadBehavior 3, Outlook in administrator mode, and the policy that blocks it; the new Outlook doesn't use it | [Resolve Teams Meeting add-in issues in classic Outlook](https://learn.microsoft.com/en-us/troubleshoot/microsoftteams/meetings/resolve-teams-meeting-add-in-issues) |
| The new Teams cache folder, and resetting the app | [Clear the Teams client cache](https://learn.microsoft.com/en-us/troubleshoot/microsoftteams/teams-administration/clear-teams-cache) |
| Teams needs Windows 10 build 19041 or later and the latest WebView2 | [Teams system requirements](https://learn.microsoft.com/en-us/microsoftteams/teams-client-system-requirements) |
| Where the WebView2 Runtime version is kept | [Distribute your app and the WebView2 Runtime](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/distribution) |
| Classic Teams no longer available since 1 July 2025 | [End of availability for classic Teams](https://learn.microsoft.com/en-us/microsoftteams/teams-classic-client-end-of-availability) |

The 2 GB line for the cache is my own rule of thumb.

## Software they use

| What | Licence | Used for |
| --- | --- | --- |
| [Microsoft.Graph.Authentication](https://github.com/microsoftgraph/msgraph-sdk-powershell) | MIT | leaver-check and ai-app-access: signing in and reading, on a real run. Not included here. |
| [Pester](https://github.com/pester/Pester) | Apache 2.0 | Tests only. Not included here. |
