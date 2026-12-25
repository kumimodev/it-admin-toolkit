---
name: office-check
description: Checks how Office and Outlook are set up on a Windows PC: the Office version and whether Microsoft still supports it, the update channel and whether updates are on, Outlook add-ins that Outlook turned off after an error, Outlook data files (OST and PST) that are nearly full, PST files kept only on the PC, and how many accounts Office is signed in with. Use when Outlook is slow, crashes, a button or add-in is missing, mail stops arriving, it says the mailbox or data file is full, or someone asks which Office version or channel a PC is on.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Office check

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't turn add-ins on or off, delete or compact data files, or change update settings yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/office-check.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC with the problem, and that you're running as the person who has it. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/office-check.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads Office's settings and file sizes, never opens mail, sends nothing anywhere, and saves one page on the PC. The screen shows counts and sizes; email addresses and data file names go in the saved page only. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/office-check.ps1"
```

- A normal window, as the person with the problem. Outlook's add-ins and data files are per person.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/office-check.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. Most urgent first.
- A nearly full OST is common and easy: a shorter "download email for the past" setting shrinks it. A full PST needs archiving or deleting old mail.
- An add-in Outlook turned off usually explains a missing button. Only turn it back on if the person needs it.
- PST files are a backup risk. Suggest checking they're backed up, not deleting them.
- If nothing explains it, say so, and point to what it never looks at: activation, the mailbox in the cloud, the new Outlook and web add-ins. Never call the result all clear.
