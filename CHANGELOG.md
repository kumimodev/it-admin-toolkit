# Change log

## 0.2.0, December 2026

Three new checks, all read-only, each with a demo and its own tests.

- **app-secrets:** app secrets and certificates that run out in the next 90 days, single sign-on certificates included, with the owner of each app. Also the apps whose secrets have all run out already.
- **unused-accounts:** accounts nobody has signed in to for 90 days, the licences they still hold, guests nobody uses, and switched-off accounts that still hold licences.
- **admin-sign-in:** admins with no second sign-in step, or only a text, call or email, or nothing phishing-resistant. Also too many or too few Global Administrators, admin accounts synced from on-site Active Directory, and switched-off accounts that still hold a role.
- The people bundle now has unused-accounts, and the security bundle has app-secrets and admin-sign-in.
- 203 automatic tests, up from 129.

## 0.1.0, December 2026

First version.

- **leaver-check:** what to sort out before a Microsoft 365 account is disabled.
- **intune-fault-finder:** why a policy or app hasn't landed on a Windows PC.
- **ai-app-access:** which AI apps can reach company mail and files, and who let them in.
- Each one runs by hand or as a skill for Claude Code, in three bundles: people, intune and security.
- Automatic tests on Windows PowerShell 5.1, and PowerShell 7 on Windows, Mac and Linux.
