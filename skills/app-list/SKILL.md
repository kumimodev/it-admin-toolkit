---
name: app-list
description: Lists the programs installed on a Windows PC, or looks for one by name, and points out remote access tools (which scammers also use), Office versions and classic Teams that Microsoft no longer supports, what was installed or updated in the last 7 days, and programs installed twice in different versions. Use when someone asks whether a program is installed or which version, what changed on a PC recently, after a suspicious phone call asking to install something, or for a quick software inventory.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# App list

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't uninstall, update or start any program yourself, even if the user says "just remove it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/app-list.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC with the problem, and that you're running as the person who has it. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/app-list.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads the list of installed programs, the same one Settings shows, sends nothing anywhere, and saves one page on the PC. The screen shows program names and versions. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/app-list.ps1"
```

- A normal window works. Add `-Name chrome` to look for one program.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/app-list.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. A remote access tool nobody can explain comes first: if someone phoned the person and asked them to install it, treat it as a possible scam and get the security team involved.
- For "it broke yesterday", the list of what was installed or updated in the last week is the place to start.
- Don't tell the user to remove anything without checking it's not needed. Runtimes like Visual C++ are meant to be there more than once.
- If nothing stands out, say so, and point to what it never looks at: Store apps, portable programs and browser extensions. Never call the result all clear.
