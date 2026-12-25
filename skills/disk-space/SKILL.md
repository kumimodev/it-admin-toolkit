---
name: disk-space
description: Finds out what's filling the disk on a Windows PC and the safe way to free each part, biggest first: old Windows after an upgrade, Windows Update downloads, temp folders, the recycle bin, crash dumps, Downloads, the hibernation file and old user profiles nobody uses. Use when the user says the C drive is full, low disk space, no space left, or asks what's taking up space or what's safe to delete.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Disk space

Runs one read-only PowerShell script on the PC, then helps the user free space safely. It measures, the user decides. Don't delete files, empty the recycle bin, remove profiles or run Disk Cleanup yourself, even if the user says "just clean it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/disk-space.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC with the problem. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/disk-space.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads, deletes nothing, sends nothing anywhere, and saves one page on the PC. Say the screen shows sizes only, and that profile names and the names of their biggest files go in the saved page, not on screen. Measuring can take a minute or two on a big disk. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/disk-space.ps1"
```

- A normal window works. As administrator it can also measure other people's profiles and the Windows folders that are locked otherwise.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/disk-space.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. The biggest win comes first.
- Steer the user to Settings, System, Storage, Cleanup recommendations or Temporary files. Windows does those safely. Don't suggest deleting Windows folders by hand.
- Before old Windows (Windows.old) goes, check the upgrade works: after that there's no going back.
- Old profiles belong to people. Check with them, or their manager, before anything is removed, and use System Properties, not by deleting the folder.
- Run it again after cleaning, to show what changed.
- If the disk is full but nothing big shows up, say so and point to what it never looks at: programs and games, restore points and other drives. Never call the result all clear.
