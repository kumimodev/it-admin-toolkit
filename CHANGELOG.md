# Change log

## 0.8.1, December 2026

Fixes from a review of every script, 31 December 2026.

- **When Windows wouldn't let a script read one part, some scripts got it wrong.** printer-check stopped with an error when it couldn't list the printers, which happens when the print service has stopped. share-check did the same when it couldn't list the mapped drives or test the servers. Other scripts reported a problem that wasn't there: crash-check a hardware error or a sudden power-off, network-check a changed hosts file, printer-check a print error, and onedrive-check long paths and Outlook data files. They now list that part under "couldn't be checked" and carry on. A new test makes every PC script cope with any one part failing.
- **device-check missed microphones on Windows in other languages.** It looked for the English word "Microphone", so on German, Dutch or Italian Windows it said no microphone was found. It now knows the usual European words too, like Mikrofon, Microfoon and Microfono.
- **onedrive-check on a PC where nobody had signed in to OneDrive yet** said it couldn't check the accounts, and so never said the real problem. Now it says OneDrive isn't signed in to a work account. And a Desktop or Documents folder redirected to a server is no longer called "only on this PC": it's listed as kept on that network share.
- **office-check missed Outlook data files when Documents had moved**, for example into OneDrive. It now asks Windows where Documents is.
- **pc-info and update-check said every Windows 10 PC had lost support in October 2025.** That's wrong for the Windows 10 LTSC editions, which have their own, longer dates. They're now left out of that warning, and pc-info points to Microsoft's lifecycle pages instead.
- **printer-check said no printer was installed when the print spooler had stopped.** Windows can't list printers then, so it now says it couldn't check them until the spooler is started.
## 0.8.0, December 2026

Four more day-to-day scripts, for the tickets that are about the person's own setup.

- **sign-in-check:** "Teams keeps asking me to sign in". It reads dsregcmd /status: how the PC is joined (Microsoft Entra joined, hybrid joined, registered or not at all), whether Entra still knows the PC, and whether Windows holds a Primary Refresh Token for the person and when it was last renewed. When getting one failed, it turns the AADSTS code Microsoft sent back into plain words, like a password change or a Conditional Access block, with the step to try. It also checks Windows Hello and that the clock is set automatically. The organisation's name, device ID and sign-in name stay in the page.
- **onedrive-check:** "OneDrive isn't syncing". It checks OneDrive is installed, running and signed in to a work account, and whether Desktop, Documents and Pictures are backed up to it. Then it walks the OneDrive folder without opening or downloading anything: how many items, how many only in the cloud, paths longer than the 260 characters Office and File Explorer can open, Outlook data files, and more than the 300,000 items Microsoft recommends.
- **device-check:** "my camera or headset doesn't work in Teams". It lists the cameras, microphones and speakers Windows sees, reads the camera and microphone privacy switches (for everyone, for apps, for desktop apps and for Teams) and any company policy that turns them off, says when another app is holding the camera, checks the Windows Audio service, and turns Device Manager error codes into plain words with Microsoft's advice.
- **teams-check:** "the Teams button is gone from Outlook". It checks whether the new Teams or classic Teams is installed, the WebView2 Runtime the new Teams needs, and for classic Outlook whether the Teams Meeting add-in is installed, set to load (LoadBehavior 3) and not blocked by the address-access policy. It also measures the Teams cache and checks the Windows build.
- All four run for real on GitHub's own Windows machine on every change, and join the *helpdesk* bundle.

## 0.7.0, December 2026

Six more day-to-day scripts, for the tickets that come in every week.

- **disk-space:** "my C: drive is full". It measures the usual space eaters: the old copy of Windows after an upgrade, Windows Update downloads, both temp folders, the recycle bin, crash dumps, Downloads, the hibernation file, and every user profile, including ones nobody has used for 90 days. Then it lists what's worth cleaning, biggest win first, each with the safe way to do it (mostly Settings, Storage). Files only in OneDrive are left out of the sums, since they take no space. The screen shows sizes only; profile and file names stay in the page.
- **update-check:** "Windows Update keeps failing". It reads the update history and turns each error code into plain words from Microsoft's own two lists, like 0x800F081F, "files Windows needs to install it are missing or damaged", with the step to try. It forgets failures that installed on a later try, keeps Defender's daily updates and the removal tool out of the count, and checks a waiting restart, low disk space, the update service turned off, automatic updates turned off by policy, a company update server and Windows 10.
- **crash-check:** "my PC keeps crashing". It reads the System and Application logs: blue screens, with each stop code's name from Microsoft's list and what usually causes it, sudden power-offs with no blue screen, hardware errors, and apps that keep crashing or freezing, with plain names like Outlook (OUTLOOK.EXE).
- **office-check:** "Outlook is playing up". Which Office is installed and whether Microsoft still supports it (2016 and 2019 ended in October 2025, 2021 in October 2026), the update channel and whether updates are on, Outlook add-ins that Outlook turned off after an error, OST and PST files nearly at their limit, PST files kept only on the PC, and how many accounts Office is signed in with. Email addresses and file names stay in the page.
- **share-check:** "I can't get to the shared drive". For each mapped drive, in the order a help desk checks: can the server's name be found, does it answer on port 445, does the person have access, did Windows reconnect the drive, and is an old saved password for the server in the way. It reads only the names of saved passwords, never the passwords. `-Path \\server\share` checks one that isn't mapped.
- **app-list:** "is it installed, and which version?" Every program in Settings, Apps with its version and date, or just one with `-Name`. It points out remote access tools (which scammers also use, as CISA warns), Office versions and classic Teams Microsoft no longer supports, what was installed or updated in the last 7 days, and programs installed twice in different versions. It never reads Win32_Product.
- All six run for real on GitHub's own Windows machine on every change, like the other PC scripts, and join the *helpdesk* bundle.
- The README now shows how to install the *helpdesk* bundle too. It was missing from the install lines.
- The README no longer links to intune-home-lab, which is private now.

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
