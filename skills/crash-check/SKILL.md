---
name: crash-check
description: Finds out why a Windows PC keeps crashing. Reads Windows' own logs for blue screens with their stop codes, sudden power-offs, hardware errors and apps that keep crashing or freezing, and says what each one usually means. Use when the user mentions a blue screen, BSOD, stop code, the PC restarting or switching off by itself, or an app like Outlook that keeps crashing or not responding.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Crash check

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't update or roll back drivers, change settings or delete dump files yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/crash-check.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC with the problem. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/crash-check.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads Windows' logs, never opens dump files, sends nothing anywhere, and saves one page on the PC. The screen shows app names and stop codes, nothing personal. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/crash-check.ps1"
```

- A normal window works. Add `-Days 90` to look further back.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/crash-check.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. Blue screens first.
- The stop code says the kind of problem, not which driver. Don't name a driver unless the user has a dump analysed.
- For sudden power-offs, ask whether they held the power button first. People often forget they did.
- For an app that keeps crashing, updating or repairing it comes first. For Outlook, safe mode rules out add-ins.
- If nothing explains it, say so, and point to what it never looks at: dump files, temperatures and disk health. Never call the result all clear.
