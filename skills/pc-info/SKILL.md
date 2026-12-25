---
name: pc-info
description: Shows a Windows PC's serial number, maker and model, BIOS version and date, Windows version and build, processor, memory, disk space, last restart, last update, join type, TPM, Secure Boot, BitLocker and battery health, and lists what's worth fixing. Use when the user asks for a serial number, BIOS version, model, specs or warranty details, wants to fill in a ticket, asks if a PC can run Windows 11, or says a PC needs a health check.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# PC info

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't restart the PC, clean the disk, change firmware settings or turn on BitLocker yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/pc-info.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC they mean. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/pc-info.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads, sends nothing anywhere, and saves one page on the PC. Say the screen will show the PC's details, like its serial number, and that those go to the AI service if you run it. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/pc-info.ps1"
```

- A normal window is fine. Run as administrator, it can also read the TPM and BitLocker. If those matter, ask the user to run it once more as administrator.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/pc-info.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. A nearly full disk comes first, because updates fail and everything slows down.
- For warranty, give the user the serial number and the maker's name, and tell them to look it up on the maker's website. Don't guess warranty dates.
- Before anyone updates the BIOS or turns Secure Boot on, check the BitLocker recovery key is saved, as the PC may ask for it.
- Can it run Windows 11? It needs TPM 2.0 and Secure Boot, which the page shows. Microsoft's PC Health Check app gives the full answer.
- Say how many things couldn't be checked, and that the page lists what the script never looks at. Never call the result all clear.
