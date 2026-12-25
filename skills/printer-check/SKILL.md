---
name: printer-check
description: Finds out why a Windows PC won't print. Checks the print spooler, every printer, stuck jobs, use printer offline, paused printers, what the printer reports (jam, no paper, toner), whether network printers answer at their address, and print errors in the last week. Use when the user says they can't print, a print job is stuck, the printer shows offline, the wrong printer keeps being picked, or asks about the print queue or spooler.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Printer check

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't cancel jobs, restart the spooler, change the default printer or touch any printer yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/printer-check.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC that won't print. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/printer-check.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it changes nothing and saves one page on the PC. Say it opens a connection to each network printer and closes it straight away, sending no data. Say the screen shows printer names and addresses, and those go to the AI service if you run it. It never reads document names or who sent a job. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/printer-check.ps1"
```

- A normal window is fine.
- Running it as administrator isn't needed, but some print errors may only show up that way.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/printer-check.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. A stopped spooler or a printer that doesn't answer comes before stuck jobs, because it's usually why they're stuck.
- Cancelling jobs or restarting the spooler is the user's call. Tell them how, don't do it.
- If the spooler is switched off (Disabled), say it may be on purpose, since some companies disable it for security, and to ask their IT team.
- Many printers tell Windows very little. If nothing's found, ask the user what the printer's own screen says, and point to the list of what the script never looks at. Never call the result all clear.
