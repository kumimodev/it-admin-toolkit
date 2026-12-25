---
name: update-check
description: Finds out why Windows Update keeps failing on a PC. Reads the update history and turns each error code into plain words from Microsoft's own list, and checks a waiting restart, low disk space, the update service turned off, automatic updates turned off by policy and Windows 10. Use when the user says Windows Update fails, is stuck, shows an error like 0x800f0922, updates won't install, or asks when the PC last updated.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Update check

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't run DISM or sfc, reset Windows Update, restart the PC or change services yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/update-check.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC with the problem. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/update-check.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads the update history and a few settings, doesn't search for or install updates, sends nothing anywhere, and saves one page on the PC. If the company has its own update server, its name goes in the page, not on screen. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/update-check.ps1"
```

- A normal window works. Add `-Days 90` to look further back.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/update-check.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. Most urgent first.
- Read the error lines to the user in plain words, and give the matching step. A restart that's waiting is the cheapest thing to try, so suggest that early.
- DISM and sfc need an administrator window and take a while. The user, or their IT team, runs them, not you.
- If the company manages updates (WSUS, Intune, a held version or delays), say the fix may be theirs, not the user's.
- If nothing explains it, say so, and point to what it never looks at: paused updates, Intune update rings and driver updates. Never call the result all clear.
