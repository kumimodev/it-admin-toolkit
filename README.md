# it-admin-toolkit

[![tests](https://github.com/kumimodev/it-admin-toolkit/actions/workflows/tests.yml/badge.svg)](https://github.com/kumimodev/it-admin-toolkit/actions/workflows/tests.yml) ![PowerShell 5.1 and 7](https://img.shields.io/badge/PowerShell-5.1%20%7C%207-5391FE) ![Read-only](https://img.shields.io/badge/changes%20to%20your%20tenant-none-2ea44f) [![MIT licence](https://img.shields.io/badge/licence-MIT-blue)](LICENSE)

**Small checks for Microsoft 365, Intune and the help desk. Twenty-three scripts: eight for your tenant, fifteen for the PC in front of you. Run them yourself, or let your AI run them for you.**

Each one answers a question you get at work, and ends with a short to-do list. The scripts only read. They can't switch off an account, an app or a policy: that part stays with you.

| When this happens | Use | You get |
| --- | --- | --- |
| Somebody resigns | [leaver-check](skills/leaver-check) | What to sort out before you disable the account |
| A policy or app won't land on a PC | [intune-fault-finder](skills/intune-fault-finder) | The likeliest reason, and what to try first |
| Your boss asks which AI apps can read company mail | [ai-app-access](skills/ai-app-access) | The apps, who let them in, and how to switch them off |
| You'd rather not find out on Monday that an app stopped working | [app-secrets](skills/app-secrets) | Secrets and single sign-on certificates that run out soon, and who owns each app |
| Someone asks where the licence money goes | [unused-accounts](skills/unused-accounts) | Accounts nobody has used in 90 days, and the licences they still hold |
| You want to know if your admins are an easy target | [admin-sign-in](skills/admin-sign-in) | Admins with no second step or a weak one, and how many Global Administrators you have |
| People left, and their Teams stayed | [ownerless-groups](skills/ownerless-groups) | Teams and groups with no owner, or only owners who have gone |
| Intune is full of laptops nobody has seen in months | [quiet-devices](skills/quiet-devices) | Devices that stopped checking in, and old records in Entra |

**For the PC in front of you**, day to day:

| When this happens | Use | You get |
| --- | --- | --- |
| The ticket needs the serial number, or someone asks "can it run Windows 11?" | [pc-info](skills/pc-info) | Serial number, model, BIOS, Windows, disk, battery and security on one page, and what's worth fixing |
| "My PC is so slow" | [slow-pc](skills/slow-pc) | What's eating the memory and the processor right now, and the likely reasons, biggest first |
| "The internet is down" or "Teams won't connect" | [network-check](skills/network-check) | Where it breaks, step by step: the connection, the router, DNS, then Microsoft 365, Teams and Intune |
| "My C: drive is full" | [disk-space](skills/disk-space) | What's taking the space, biggest first, and the safe way to free each part |
| "Windows Update keeps failing" | [update-check](skills/update-check) | What failed and why, each error code in plain words, and what to try |
| "My PC keeps crashing" | [crash-check](skills/crash-check) | Blue screens with what their stop codes usually mean, sudden power-offs, hardware errors, and apps that keep crashing |
| "Outlook is playing up" | [office-check](skills/office-check) | Office version and support, update channel, add-ins Outlook turned off, and data files that are nearly full |
| "I can't get to the shared drive" | [share-check](skills/share-check) | Each mapped drive, step by step: the server's name, its answer, your access, and an old saved password in the way |
| "Is it installed, and which version?" | [app-list](skills/app-list) | Every program with its version, plus remote access tools, unsupported software, and what changed this week |
| "Teams keeps asking me to sign in" | [sign-in-check](skills/sign-in-check) | How the PC is joined, whether Windows holds a sign-in token for the person, and the error Microsoft sent back when it didn't |
| "OneDrive isn't syncing" | [onedrive-check](skills/onedrive-check) | Running and signed in, Desktop and Documents backed up, and files OneDrive will struggle with, like paths too long to open |
| "My camera or headset doesn't work in Teams" | [device-check](skills/device-check) | Cameras, microphones and speakers, the privacy switches that block them, an app holding the camera, and Device Manager errors in plain words |
| "The Teams button is gone from Outlook" | [teams-check](skills/teams-check) | New or classic Teams, WebView2, the Teams Meeting add-in in Outlook, and how big the cache has grown |
| "It won't print" | [printer-check](skills/printer-check) | The spooler, stuck jobs, printers that are offline, paused or don't answer, and what the printer itself reports |
| "Lena can't sign in" | [user-lookup](skills/user-lookup) | One person's account, licences, sign-in methods, and their last ten sign-ins with why any failed, in plain words |

![A one-page list of 8 things to do before a made-up leaver called Sam goes](docs/leaver-check.png)

<details>
<summary><b>See what the other twenty-two give you</b></summary>

![A made-up PC with 7 things to look at, starting with a restart and a setting that won't work on Windows Pro](docs/intune-fault-finder.png)

![4 made-up AI apps that can reach company data, widest reach first](docs/ai-app-access.png)

![Made-up apps whose secrets and certificates run out in the next 90 days, soonest first](docs/app-secrets.png)

![4 made-up accounts nobody has used in 90 days, with the licences they hold](docs/unused-accounts.png)

![2 of 5 made-up admins have a phishing-resistant way to sign in, worst first](docs/admin-sign-in.png)

![3 made-up teams and groups with nobody looking after them](docs/ownerless-groups.png)

![5 made-up devices that have gone quiet for 90 days or more, Intune first](docs/quiet-devices.png)

![A made-up laptop's serial number, BIOS, Windows and disk on one page, with 5 things worth fixing](docs/pc-info.png)

![A made-up slow laptop: memory 94% used, the antivirus busy, and 4 likely reasons](docs/slow-pc.png)

![A made-up laptop where Outlook can't connect, because of an old line in the hosts file](docs/network-check.png)

![A made-up laptop with 6.5 GB left: an old copy of Windows, Downloads and an old profile take the most](docs/disk-space.png)

![A made-up laptop where two updates keep failing, with each error code in plain words](docs/update-check.png)

![A made-up laptop with 4 blue screens, three from the graphics driver, and Outlook crashing](docs/crash-check.png)

![A made-up laptop with a nearly full Outlook data file and an add-in Outlook turned off](docs/office-check.png)

![A made-up laptop at home with five mapped drives: one server not found, one share with no access](docs/share-check.png)

![A made-up laptop with AnyDesk installed yesterday, classic Teams and Java twice](docs/app-list.png)

![A made-up laptop with no sign-in token after a password change, and the clock not set automatically](docs/sign-in-check.png)

![A made-up laptop with two paths too long to open, an Outlook file inside OneDrive, and the Desktop not backed up](docs/onedrive-check.png)

![A made-up laptop where the microphone is off for desktop apps, Zoom holds the camera and Bluetooth has stopped](docs/device-check.png)

![A made-up laptop where Outlook turned the Teams add-in off, classic Teams is still there and the cache is 3.4 GB](docs/teams-check.png)

![A made-up office PC with 3 print jobs stuck behind a printer that moved to a new address](docs/printer-check.png)

![A made-up person locked out after four failed sign-ins, a day after changing her password](docs/user-lookup.png)

</details>

## Try one in a minute

The demos use a made-up company. No sign-in, and nothing leaves your PC. [Download the zip](https://github.com/kumimodev/it-admin-toolkit/archive/refs/heads/main.zip), unzip it, open PowerShell in that folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\skills\leaver-check\scripts\leaver-check.ps1 -Demo
```

Windows blocks downloaded scripts by default. The `Bypass` part lets this one run and changes no setting. On a Mac or Linux, use `pwsh -File` with the same path.

It saves a page, and that's the picture above.

## Or run six at once

`check-all.ps1` runs the six checks that look at the whole tenant, one after another, with one sign-in. Each saves its own page, and you get a front page that links to them all.

```powershell
powershell -ExecutionPolicy Bypass -File .\check-all.ps1 -Demo
```

![The demo of check-all: six checks run one after another, then a front page with 25 things to look at](docs/check-all.gif)

Leave out `-Demo` for your own tenant. It signs in once with every read permission the six need between them, listed in the table below. The leaver check and the fault finder aren't in it: one needs a name, the other runs on the PC with the problem.

## Use it by hand

Open a folder, read the script, copy it, run it. Each script is one file that stands on its own.

Each one explains itself too: `Get-Help .\app-secrets.ps1 -Full` shows what it checks and how to run it, with examples.

```powershell
powershell -ExecutionPolicy Bypass -File .\leaver-check.ps1 -User sam.okafor@contoso.com
powershell -ExecutionPolicy Bypass -File .\intune-fault-finder.ps1 -Setting AllowWindowsSpotlight
powershell -ExecutionPolicy Bypass -File .\ai-app-access.ps1
powershell -ExecutionPolicy Bypass -File .\app-secrets.ps1
powershell -ExecutionPolicy Bypass -File .\unused-accounts.ps1
powershell -ExecutionPolicy Bypass -File .\admin-sign-in.ps1
powershell -ExecutionPolicy Bypass -File .\ownerless-groups.ps1
powershell -ExecutionPolicy Bypass -File .\quiet-devices.ps1
powershell -ExecutionPolicy Bypass -File .\pc-info.ps1
powershell -ExecutionPolicy Bypass -File .\slow-pc.ps1
powershell -ExecutionPolicy Bypass -File .\network-check.ps1
powershell -ExecutionPolicy Bypass -File .\printer-check.ps1
powershell -ExecutionPolicy Bypass -File .\disk-space.ps1
powershell -ExecutionPolicy Bypass -File .\update-check.ps1
powershell -ExecutionPolicy Bypass -File .\crash-check.ps1
powershell -ExecutionPolicy Bypass -File .\office-check.ps1
powershell -ExecutionPolicy Bypass -File .\share-check.ps1
powershell -ExecutionPolicy Bypass -File .\app-list.ps1 -Name chrome
powershell -ExecutionPolicy Bypass -File .\sign-in-check.ps1
powershell -ExecutionPolicy Bypass -File .\onedrive-check.ps1
powershell -ExecutionPolicy Bypass -File .\device-check.ps1
powershell -ExecutionPolicy Bypass -File .\teams-check.ps1
powershell -ExecutionPolicy Bypass -File .\user-lookup.ps1 -User lena.fischer@contoso.com
```

The ones that look at your tenant sign in, so they need Microsoft's own module once: `Install-Module Microsoft.Graph.Authentication -Scope CurrentUser`. The fault finder and the fourteen PC ones (pc-info, slow-pc, network-check, printer-check, disk-space, update-check, crash-check, office-check, share-check, app-list, sign-in-check, onedrive-check, device-check and teams-check) need nothing. You just run them on the PC. Add `-Demo` to any of them to try it on made-up data first.

Signing in asks for read-only permissions only. An admin may have to approve them, and that approval is saved in your tenant for Microsoft's Graph PowerShell app.

| Check | Permissions | Also needs |
| --- | --- | --- |
| leaver-check | `Directory.Read.All`, `DeviceManagementManagedDevices.Read.All` | |
| ai-app-access | `Directory.Read.All`, `Policy.Read.All` | |
| app-secrets | `Directory.Read.All` | |
| unused-accounts | `Directory.Read.All`, `AuditLog.Read.All` | Entra ID P1 or P2 for sign-in dates |
| ownerless-groups | `Directory.Read.All` | |
| quiet-devices | `DeviceManagementManagedDevices.Read.All`, `Directory.Read.All` | An Intune licence for the Intune part |
| admin-sign-in | `Directory.Read.All`, `AuditLog.Read.All` | Entra ID P1 or P2 for sign-in methods |
| user-lookup | `Directory.Read.All`, `AuditLog.Read.All` | Entra ID P1 or P2 for sign-ins and sign-in methods |

Without P1 or P2, the last two still do what they can, and say what they couldn't check.

## Use it through your AI

Install the skill, then say something like *"Sam is leaving on Friday"* or *"Why hasn't this policy landed?"*. The skill tells the AI to show you the command, wait for your yes, and then help you work down the list.

It has to be an AI app that runs on your own PC. A web chat can't reach your tenant.

**Claude Code:** pick the bundles you want. *people* has leaver-check, unused-accounts and ownerless-groups, *intune* has the fault finder and quiet-devices, *security* has ai-app-access, app-secrets and admin-sign-in, and *helpdesk* has pc-info, slow-pc, network-check, printer-check, disk-space, update-check, crash-check, office-check, share-check, app-list, sign-in-check, onedrive-check, device-check, teams-check and user-lookup.

```
/plugin marketplace add kumimodev/it-admin-toolkit
/plugin install people@it-admin-toolkit
/plugin install intune@it-admin-toolkit
/plugin install security@it-admin-toolkit
/plugin install helpdesk@it-admin-toolkit
```

**Codex or GitHub Copilot:** copy a skill's folder into `.agents/skills` in your home folder. Both read skills from there, says [OpenAI](https://learn.chatgpt.com/docs/build-skills) and [GitHub](https://docs.github.com/en/copilot/concepts/customizations/agent-skills). I haven't tried either one yet.

## How it stays read-only

Saying "read-only" is easy, so here's how it's kept true:

- The eight that sign in talk to Microsoft Graph in one place only, and that line is written as `GET`. There's no switch to change it.
- They ask only for `.Read.All` permissions, and a test checks every one. The fault finder and the fourteen PC ones don't sign in at all.
- A test reads each script without running it, and fails the build on any command that isn't on a short allowed list. So `Update-MgUser`, `Remove-...`, a `PATCH`, a registry write or a web download can't slip in. A new command has to be added to the list on purpose, where it shows up in review. [The list is here](tests/ReadOnlyGuard.ps1).
- The one thing a script writes is its own page, in the folder you run it from. It won't replace a page that's already there unless you add `-Force`.
- The page holds no scripts and loads nothing from the internet.
- network-check, printer-check and share-check go out on the network, because that's their job. network-check looks up a few Microsoft names, opens a connection to each and closes it straight away, and pings the router. printer-check does the same to each network printer, and share-check to each file server, then lists the top of each share. None of them sends any data.

## What your AI gets to see

On a real tenant check, the screen shows counts and what to do. The names of people, apps and PCs it finds only go into the page saved on your PC.

The day-to-day ones are different, because the details are the point: pc-info shows the PC's name and serial number, slow-pc shows program names, network-check shows the PC's network addresses, printer-check shows printer names, crash-check and app-list show program names, device-check shows device and app names, share-check shows server and share names, and user-lookup shows the person's account details and sign-in results. user-lookup still keeps other people's names, like their manager and groups, in the page only. They never read who is signed in, and printer-check never reads document names. disk-space shows only sizes on screen: profile names and file names stay in the page. office-check keeps email addresses and data file names in the page too, and share-check reads only the names of saved passwords, never the passwords. sign-in-check keeps the organisation's name, the device ID and the person's sign-in name in the page, and onedrive-check keeps email addresses, folder and file names there. teams-check shows only versions and sizes, and reads no chats or meetings.

**If you let the AI open that page, those names go to the company behind it.** So does any name you type in the chat. Check your work is fine with that first.

## What's been tested, and what hasn't

This is a first version, so please read this bit.

- **Tested:** all twenty-three, and check-all, with made-up data, by 726 automatic tests that run on Windows PowerShell 5.1, and on PowerShell 7 on Windows, Mac and Linux, every time something changes. All twenty-three demos and check-all run on GitHub's Windows machines in both versions. The fourteen PC scripts also run for real there, without -Demo, on every change. That's how a real bug in network-check was caught before anyone used it. The leaver check and the fault finder also ran on my own Windows laptop. Claude Code on Linux picked each skill by itself from a plain request, ran the demo, and asked before going any further.
- **Not tested yet:** a real Microsoft 365 tenant, a PC managed by Intune, printer-check on a real PC with printers, update-check and crash-check on a PC that really has failed updates or crashes, office-check with real Outlook add-ins, share-check against a real file server, sign-in-check on a PC joined to Entra, onedrive-check with a real OneDrive, device-check with a real camera and headset, teams-check with classic Outlook and the Teams add-in, and a full run through an AI app on Windows. Claude Code found the Intune skill by itself, but blocked the demo script. I've changed the commands since and not tried them again. If you try one on a test tenant, [tell me how it went](https://github.com/kumimodev/it-admin-toolkit/issues/new?template=tried-it.yml), good or bad.

Try it on a test tenant first, and get an okay before you run it at work. [The full table is here](SOURCES.md#what-has-been-tested), with every Microsoft page the scripts are built on.

If one gets something wrong, [open an issue](https://github.com/kumimodev/it-admin-toolkit/issues/new/choose) and say what you saw. Leave out names and tenant details, because issues are public. Ideas for new checks are welcome too, and [here's how to help](CONTRIBUTING.md).

I built this with help from Claude, and checked it against Microsoft's own pages.

I write up what I build and break at [kumimo.dev](https://kumimo.dev). MIT licence, use it how you like.
