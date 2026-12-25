---
name: share-check
description: Finds out why a mapped network drive or file share won't open on a Windows PC. For each mapped drive it checks, step by step, whether the server's name can be found, whether it answers on the file-sharing port, whether the person has access, whether Windows reconnected the drive, and whether an old saved password for the server is in the way. Use when someone can't reach the shared drive, the S: drive, a network drive shows a red X, a share asks for a password, or access is denied.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Share check

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't map, remove or reconnect drives, or change saved passwords yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/share-check.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC with the problem, and that you're running as the person who has it. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/share-check.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads, sends no data, and saves one page on the PC. Say it goes out on the network: it looks up each file server's name, opens a connection to port 445 and closes it straight away, and lists the top of each share. It lists the names of saved passwords for servers, never the passwords. The screen shows drive letters, server and share names. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/share-check.ps1"
```

- A normal window, as the person with the problem. Mapped drives are per person.
- Add `-Path \\server\share` to check a share that isn't mapped.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/share-check.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go in order: name, then answer, then access, then reconnect, then saved password. That's how a help desk would check.
- "Can't be found by name" off the office network almost always means the VPN.
- "No access" is for the share's owner or IT to fix. If the person was just added to a group, signing out and in again often fixes it.
- An old saved password after a password change is a classic. Credential Manager fixes it, and the user does it.
- If nothing explains it, say so, and point to what it never looks at: permissions inside the share and drives mapped by sign-in scripts. Never call the result all clear.
