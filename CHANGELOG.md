# Change log

## 0.6.0, December 2026

Day-to-day scripts, for the PC in front of you.

- **pc-info:** a PC's serial number, maker and model, BIOS version and date, Windows version and build, processor, memory, disks, last restart, last update, join type, TPM, Secure Boot, BitLocker and battery health on one page. It also lists what's worth fixing, like a nearly full disk, a restart that's due, updates that stopped, Windows 10, or a worn battery.
- **slow-pc:** someone says their PC is slow. It watches every program for a few seconds, adds up the copies (Edge runs as twenty), and lists the likely reasons, biggest first: memory nearly full, one program hogging the processor, a full disk, an old spinning hard disk, too many startup apps, or no restart for weeks. Common programs get plain names, so MsMpEng shows as Microsoft Defender Antivirus.
- **network-check:** "the internet is down" or "Teams won't connect". It goes step by step: is there a connection and an address, does the router answer, can names be looked up, and can it reach the internet, Microsoft 365 sign-in, Outlook, Teams, Intune and Entra. It also reads the Wi-Fi signal, the proxy, any VPN and the hosts file, and says when an old hosts file line is why something can't be reached. `-Also` adds your own servers.
- **printer-check:** "it won't print". It checks the print spooler, then every printer: default or not, offline, paused, set to use printer offline, and what the printer reports, like a jam or no paper. It counts stuck jobs (one stuck job blocks the whole queue), checks network printers answer at their address, and counts print errors in the last week. It never reads document names or who sent a job.
- **user-lookup:** "Lena can't sign in". One person's account on one page: switched on or off, password date, licences and licence errors, how they do the second step, their last ten sign-ins with the reason any failed in plain words (wrong password, locked out, blocked by Conditional Access, device not compliant), groups, admin roles, manager and devices. If the password changed lately and sign-ins fail, it says an old password on their phone is a common cause. Without Entra ID P1 it still shows the rest.
- pc-info, slow-pc, network-check and printer-check run for real, without -Demo, on GitHub's own Windows machine every time something changes. That caught a real bug: network-check took a virtual machine's network card for a virtual switch and said it wasn't connected. Fixed, with a test, and it now never says "not connected" when things answer.
- A new bundle for Claude Code, *helpdesk*, for these day-to-day scripts.

## 0.5.0, December 2026

- **Get-Help works now.** A line at the top of every script stopped PowerShell from finding its help, so `Get-Help .\app-secrets.ps1 -Full` showed nothing useful. Fixed, with a test for each script.
- Each script now carries the details the PowerShell Gallery needs, and a workflow publishes them there with each release, once the Gallery key is set up.
- A new issue form, "I tried one on a real tenant", for telling me how a check did, good or bad.
- The "A check got it wrong" form lists all eight checks and check-all, not just the first three.

## 0.4.0, December 2026

- **check-all.ps1:** runs the six tenant-wide checks one after another with one sign-in, and saves a front page that links to each page. The front page holds only counts and what to look at, no names. If one check fails, the others still run, and the front page says which didn't.
- An animated demo of it at the top of the README.
- 258 automatic tests, up from 248.

## 0.3.0, December 2026

Two more checks, both read-only, each with a demo and its own tests.

- **ownerless-groups:** Teams and Microsoft 365 groups with no owner, ones whose only owners are switched off, ones hanging on a single owner, and security groups with no owner. Synced groups and distribution lists are left out, since their owners are kept elsewhere.
- **quiet-devices:** devices that haven't checked in with Intune for 90 days, device records in Entra not seen for 90 days but still switched on, and switched-off records not seen for 180 days. It warns about BitLocker keys and Autopilot before anything is deleted.
- The people bundle now has ownerless-groups, and the intune bundle has quiet-devices.
- 248 automatic tests, up from 203.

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
