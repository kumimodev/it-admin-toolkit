---
name: slow-pc
description: Finds out why a Windows PC is slow. Watches every running program for a few seconds and lists the likely reasons, biggest first, like memory nearly full, one program hogging the processor, a nearly full disk, an old hard disk, too many startup apps or no restart for weeks. Use when the user says a PC is slow, laggy, freezing, hanging, the fan is loud, or asks what's using the memory or the processor.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Slow PC

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't end programs, restart the PC, clean the disk or turn off startup apps yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/slow-pc.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the slow Windows PC, and that it's slow right now. It's one snapshot, so a quiet moment shows nothing. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/slow-pc.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads, sends nothing anywhere, and saves one page on the PC. Say the screen shows program names, like msedge or ms-teams, and that those go to the AI service if you run it. It never reads window titles, files or who is signed in. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/slow-pc.ps1"
```

- A normal window is fine. It watches for 3 seconds. Add `-Seconds 10` if the slowness comes and goes.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/slow-pc.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. The biggest reason comes first.
- If a program name means nothing to the user, say what it is if you know it, and tell them to search before ending it. Some belong to Windows.
- If an antivirus scan, Windows Update or OneDrive is the busy one, it usually calms down on its own. Suggest waiting, not ending it.
- After a fix, run it once more and compare.
- If nothing explains it, say so, and point to the list of what it never looks at: the network, overheating, a failing disk and malware are common causes it can't see. Never call the result all clear.
