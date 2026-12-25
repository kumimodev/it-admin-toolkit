---
name: quiet-devices
description: Lists PCs and phones that haven't checked in with Intune for 90 days, device records in Entra that haven't been seen for 90 days but are still switched on, and old switched-off records. Use when the user asks about stale, inactive or old devices, device clean-up, devices missing updates, or tidying up Intune or Entra.
license: MIT
compatibility: Needs PowerShell on the user's own computer and a sign-in to their Microsoft 365 tenant. The Intune part needs an Intune licence. Won't work in a web chat, which has no way to reach the tenant. The demo runs anywhere.
---

# Quiet devices

Runs one read-only PowerShell script and helps the user decide what to do with each device. It finds them, the user decides. Never retire, wipe, switch off or delete a device yourself, even if asked to.

## The demo

Made-up company, no sign-in, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/quiet-devices.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own company. The screen leaves out names, so read the page it saves if they ask which ones. That's fine for the demo, and `example-page.html` here is the same thing.

## Before a real check

1. Check you can run PowerShell on the user's own computer. If you can't, say so, point them to `scripts/quiet-devices.ps1`, and stop. Don't guess at results.
2. Look for Microsoft's sign-in module: `Get-Module -ListAvailable Microsoft.Graph.Authentication`. If it's missing, give the user this to run, and let them decide: `Install-Module Microsoft.Graph.Authentication -Scope CurrentUser`. Look in the same PowerShell you'll run the script in, since 5.1 and 7 keep separate ones.
3. Show the exact command and say what will happen: it only reads, it saves one page on their computer, and a Microsoft sign-in window opens. It asks for `DeviceManagementManagedDevices.Read.All` and `Directory.Read.All`, which an admin may have to approve. The Global Reader role is enough to sign in with. Without Intune, it still checks the device records in Entra.
4. Wait for a clear yes, even if the user already asked for the check. If they also want names, ask in the same message whether you may read the page (see below).

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/quiet-devices.ps1"
```

- The user signs in themselves. Never ask for a password or a code.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.
- Don't use `-PassThru`. It puts names on the screen.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/quiet-devices.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Keep the names private

On a real check the script prints counts and what to do, with no names. The names of devices and the people who use them are in the page it saves.

- Give the user the path and ask them to open the page.
- Don't open or read that page unless the user says you can. A question like "which ones?" isn't that yes. First tell them: "If I read it, the names in it go to the AI service you're using."
- Don't copy the page anywhere else.

## Help with the list

- Go from the top. Devices Intune hasn't heard from come first, since they miss every policy and update.
- Quiet doesn't mean gone. Someone may be on long leave, or the device may be in a drawer. Ask the person who had it before anything changes.
- The order that's safe: retire it in Intune, switch off its record in Entra, wait, then delete. Microsoft's own example switches off at 90 days and deletes at 120.
- Before deleting a Windows device, copy its BitLocker recovery key if anyone might need it. Deleting the device deletes the key, and it can't be brought back.
- Don't delete Autopilot devices from Entra. They can't be set up again.
- Entra only updates its last-seen date every couple of weeks, so treat the dates as rough.
- Say how many things couldn't be checked, and that the page lists what the script never looks at. Never call the result all clear.
