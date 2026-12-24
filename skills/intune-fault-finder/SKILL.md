---
name: intune-fault-finder
description: Finds out why an Intune policy or app hasn't landed on a Windows PC, and gives a short list of what to try first. Use when a setting, app or LAPS password from Intune is missing, stuck, pending, not applicable or failed on a PC, or when a PC isn't syncing with Intune.
license: MIT
compatibility: Needs PowerShell on the Windows PC that has the problem. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Intune fault finder

Runs one read-only PowerShell script on the PC with the problem, then helps the user work through what it finds. It finds the cause, the user makes the change. Don't restart the PC, change the registry or edit policies yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/intune-fault-finder.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC. The screen leaves out names, so read the page it saves if they ask which app or setting. That's fine for the demo, and `example-page.html` here is the same thing.

## Before a real check

1. Check this is the Windows PC with the problem. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/intune-fault-finder.ps1` there, run it and paste back what it prints. Don't guess at results.
2. Find out what isn't landing. If it's one setting, get its name for `-Setting`. If two names fit, run it once for each. For Spotlight on the lock screen, try `AllowWindowsSpotlight` and `ConfigureWindowsSpotlightOnLockScreen`.
3. Show the exact command. Say it only reads, sends nothing anywhere and saves one page on the PC. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/intune-fault-finder.ps1"
& "<this skill's folder>/scripts/intune-fault-finder.ps1" -Setting AllowWindowsSpotlight
```

- Run it first in a normal window of the person who has the problem. An admin window on another account can't see that person's settings.
- If it couldn't check something that matters, ask the user to run it once more as administrator.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.
- Don't use `-PassThru`. It puts names on the screen.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/intune-fault-finder.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Keep the names private

On a real check the script prints what it found and what to do, with no names. The names of the PC, settings and apps are in the page it saves.

- Give the user the path and ask them to open the page.
- Don't open or read that page unless the user says you can. A question like "which app?" isn't that yes. First tell them: "If I read it, the names in it go to the AI service you're using."
- Don't copy the page anywhere else.

## Help with the list

- Go from the top. An early one, like a PC that hasn't checked in, can cause the later ones.
- After each fix, have the user sync the PC (Settings, Accounts, Access work or school, the account, Info, Sync), then run the script again and compare.
- Say how many things couldn't be checked, and that the page lists what the script never looks at. Never call the result all clear.
- If it finds nothing, the reason is likely in Intune: whether the policy or app is assigned to this PC or person, a filter, or two policies that disagree.
