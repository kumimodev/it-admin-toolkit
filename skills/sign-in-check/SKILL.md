---
name: sign-in-check
description: Finds out why Teams, Outlook and other Microsoft 365 apps keep asking someone to sign in on a Windows PC. It reads dsregcmd /status: how the PC is joined (Microsoft Entra joined, hybrid joined, registered or not at all), whether Entra still knows the PC, whether Windows holds a Primary Refresh Token for the person and when it was renewed, the error Microsoft sent back when getting one failed, Windows Hello, and whether the clock is set automatically. Use when apps keep asking for a password, single sign-on doesn't work, someone sees AADSTS errors, or after a password change.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Sign-in check

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't join or leave Entra, run dsregcmd with any switch other than /status, or change settings yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/sign-in-check.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC with the problem, and that you're running as the person who has it. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/sign-in-check.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads what dsregcmd /status reports and one clock setting, sends nothing anywhere, and saves one page on the PC. The screen shows the join state and what to do; the organisation's name, the device ID and the person's sign-in name go in the saved page only. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/sign-in-check.ps1"
```

- A normal window, as the person who keeps getting asked. Not as administrator: the token belongs to the person signed in.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/sign-in-check.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. Most likely first.
- A missing token with an AADSTS code usually explains itself: a changed password, a locked account or a policy. Lock and unlock with the current password, while online, fixes most.
- A PC that Entra switched off or deleted is for an admin. Say the BitLocker key warning out loud before anyone has it leave and join again.
- If the account itself may be the problem, suggest user-lookup from this toolkit.
- If nothing explains it, say so, and point to what it never looks at: Conditional Access and the account itself. Never call the result all clear.
