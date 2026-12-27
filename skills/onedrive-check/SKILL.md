---
name: onedrive-check
description: Finds out why OneDrive isn't syncing on a Windows PC. It checks OneDrive is installed, running and signed in to a work account, whether Desktop, Documents and Pictures are backed up to OneDrive, how many items there are and how many are only in the cloud, files whose path is too long for Office and File Explorer, Outlook data files inside OneDrive, more items than Microsoft recommends, and a nearly full disk. Use when OneDrive won't sync, files won't open from OneDrive, someone asks whether their Desktop is backed up, or before replacing a PC.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# OneDrive check

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't start, stop, reset or sign in to OneDrive, move files, or change settings yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/onedrive-check.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC with the problem, and that you're running as the person who has it. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/onedrive-check.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads OneDrive's settings and walks the OneDrive folder without opening or downloading anything, sends nothing anywhere, and saves one page on the PC. It can take a minute or two on a big OneDrive. The screen shows counts; email addresses, folder names and file names go in the saved page only. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/onedrive-check.ps1"
```

- A normal window, as the person whose OneDrive it is. Not as administrator: OneDrive doesn't run elevated.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/onedrive-check.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. Most urgent first.
- Not running or not signed in comes before anything else. Nothing else matters until that's fixed.
- Long paths are a common reason a file synced but won't open. Shortening a folder near the top fixes many at once.
- If Desktop or Documents aren't backed up, say plainly that those files are only on this PC.
- If nothing explains it, say so, and point to OneDrive's own messages by the clock, which name the stuck file. Never call the result all clear.
