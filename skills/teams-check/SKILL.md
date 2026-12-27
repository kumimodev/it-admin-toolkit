---
name: teams-check
description: Checks the Teams app on a Windows PC when the Teams button is missing from Outlook or Teams misbehaves. It checks whether the new Teams or classic Teams is installed and running, the WebView2 Runtime the new Teams needs, the Teams Meeting add-in for classic Outlook (installed, LoadBehavior 3, not blocked by policy), the size of the Teams cache, and the Windows build Teams needs. Use when the New Teams Meeting button is gone from Outlook, Teams won't start or load, shows old content, or after moving from classic to new Teams.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Teams check

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't clear the cache, reset Teams, register the add-in, or uninstall anything yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/teams-check.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC with the problem, and that you're running as the person who has it. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/teams-check.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads which Teams is installed, a few Outlook and WebView2 settings and the size of the Teams cache, reads no chats or meetings, sends nothing anywhere, and saves one page on the PC. The screen shows versions and sizes. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/teams-check.ps1"
```

- A normal window, as the person with the problem. Teams and Outlook's add-ins are per person.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/teams-check.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. Most likely first.
- An add-in Outlook turned off is the usual reason the Teams button is gone. The user can turn it back on in Outlook's COM Add-ins.
- Clearing the cache, or resetting the app, is Microsoft's usual first step when Teams misbehaves. Say that a reset also clears personal Teams settings.
- The new Outlook doesn't use the add-in: it has Teams meetings built in.
- If nothing explains it, say so, and point to what it never looks at: sign-in, devices and the network, which other scripts in this toolkit check. Never call the result all clear.
