# it-admin-toolkit

[![tests](https://github.com/kumimodev/it-admin-toolkit/actions/workflows/tests.yml/badge.svg)](https://github.com/kumimodev/it-admin-toolkit/actions/workflows/tests.yml) ![PowerShell 5.1 and 7](https://img.shields.io/badge/PowerShell-5.1%20%7C%207-5391FE) ![Read-only](https://img.shields.io/badge/changes%20to%20your%20tenant-none-2ea44f) [![MIT licence](https://img.shields.io/badge/licence-MIT-blue)](LICENSE)

**Small checks for Microsoft 365 and Intune admins. Run the script yourself, or let your AI run it for you.**

Each one answers a question you get at work, and ends with a short to-do list. The scripts only read. They can't switch off an account, an app or a policy, that part stays with you.

| When this happens | Use | You get |
| --- | --- | --- |
| Somebody resigns | [leaver-check](skills/leaver-check) | What to sort out before you disable the account |
| A policy or app won't land on a PC | [intune-fault-finder](skills/intune-fault-finder) | The likeliest reason, and what to try first |
| Your boss asks which AI apps can read company mail | [ai-app-access](skills/ai-app-access) | The apps, who let them in, and how to switch them off |

![A one-page list of 8 things to do before a made-up leaver called Sam goes](docs/leaver-check.png)

<details>
<summary><b>See what the other two give you</b></summary>

![A made-up PC with 7 things to look at, starting with a restart and a setting that won't work on Windows Pro](docs/intune-fault-finder.png)

![4 made-up AI apps that can reach company data, widest reach first](docs/ai-app-access.png)

</details>

## Try one in a minute

The demos use a made-up company. No sign-in, and nothing leaves your PC. [Download the zip](https://github.com/kumimodev/it-admin-toolkit/archive/refs/heads/main.zip), unzip it, open PowerShell in that folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\skills\leaver-check\scripts\leaver-check.ps1 -Demo
```

Windows blocks downloaded scripts by default. The `Bypass` part lets this one run and changes no setting. On a Mac or Linux, use `pwsh -File` with the same path.

It saves a page, and that's the picture above.

## Use it by hand

Open a folder, read the script, copy it, run it. Each script is one file that stands on its own.

```powershell
powershell -ExecutionPolicy Bypass -File .\leaver-check.ps1 -User sam.okafor@contoso.com
powershell -ExecutionPolicy Bypass -File .\intune-fault-finder.ps1 -Setting AllowWindowsSpotlight
powershell -ExecutionPolicy Bypass -File .\ai-app-access.ps1
```

`leaver-check` and `ai-app-access` sign in to your tenant, so they need Microsoft's own module once: `Install-Module Microsoft.Graph.Authentication -Scope CurrentUser`. The fault finder needs nothing, you just run it on the PC with the problem.

Signing in asks for read-only permissions: `Directory.Read.All`, plus `DeviceManagementManagedDevices.Read.All` for the leaver check or `Policy.Read.All` for the AI apps. An admin may have to approve them, and that approval is saved in your tenant for Microsoft's Graph PowerShell app.

## Use it through your AI

Install the skill, then say something like *"Sam is leaving on Friday"* or *"Why hasn't this policy landed?"*. The skill tells the AI to show you the command, wait for your yes, and then help you work down the list.

It has to be an AI app that runs on your own PC. A web chat can't reach your tenant.

**Claude Code:** pick the bundles you want.

```
/plugin marketplace add kumimodev/it-admin-toolkit
/plugin install people@it-admin-toolkit
/plugin install intune@it-admin-toolkit
/plugin install security@it-admin-toolkit
```

**Codex or GitHub Copilot:** copy a skill's folder into `.agents/skills` in your home folder. Both read skills from there, says [OpenAI](https://learn.chatgpt.com/docs/build-skills) and [GitHub](https://docs.github.com/en/copilot/concepts/customizations/agent-skills). I haven't tried either one yet.

## How it stays read-only

Saying "read-only" is easy, so here's how it's kept true:

- The two that sign in talk to Microsoft Graph in one place only, and that line is written as `GET`. There's no switch to change it.
- They ask only for `.Read.All` permissions, and a test checks every one. The fault finder doesn't sign in at all.
- A test reads each script without running it, and fails the build on any command that isn't on a short allowed list. So `Update-MgUser`, `Remove-...`, a `PATCH`, a registry write or a web download can't slip in. A new command has to be added to the list on purpose, where it shows up in review. [The list is here](tests/ReadOnlyGuard.ps1).
- The one thing a script writes is its own page, in the folder you run it from. It won't replace a page that's already there unless you add `-Force`.
- The page holds no scripts and loads nothing from the internet.

## What your AI gets to see

On a real check, the screen shows counts and what to do. The names of people, apps and PCs it finds only go into the page saved on your PC.

**If you let the AI open that page, those names go to the company behind it.** So does any name you type in the chat. Check your work is fine with that first.

## What's been tested, and what hasn't

This is a first version, so please read this bit.

- **Tested:** all three with made-up data, by 129 automatic tests that run on Windows PowerShell 5.1, and on PowerShell 7 on Windows, Mac and Linux, every time something changes. All three demos run on GitHub's Windows machines in both versions. The first two demos also ran on my own Windows laptop. Claude Code on Linux picked each skill by itself from a plain request, ran the demo, and asked before going any further.
- **Not tested yet:** a real Microsoft 365 tenant, a PC managed by Intune, and a full run through an AI app on Windows. Claude Code found the Intune skill by itself, but blocked the demo script. I've changed the commands since and not tried them again.

Try it on a test tenant first, and get an okay before you run it at work. [The full table is here](SOURCES.md#what-has-been-tested), with every Microsoft page the scripts are built on.

If one gets something wrong, [open an issue](https://github.com/kumimodev/it-admin-toolkit/issues/new/choose) and say what you saw. Leave out names and tenant details, issues are public. Ideas for new checks are welcome too, and [here's how to help](CONTRIBUTING.md).

## Practise on something that isn't work

[intune-home-lab](https://github.com/kumimodev/intune-home-lab) has six short Intune puzzles. Give the fault finder the same clues and it gets five of them.

I built this with help from Claude, and checked it against Microsoft's own pages.

I write up what I build and break at [kumimo.dev](https://kumimo.dev). MIT licence, use it how you like.
