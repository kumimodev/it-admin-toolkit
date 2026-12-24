---
name: leaver-check
description: Checks what to sort out before a Microsoft 365 account is disabled, and gives a short to-do list. Use when someone is leaving, resigning or being offboarded, or when the user asks what breaks if they disable or delete a Microsoft 365, Entra or Teams account.
license: MIT
compatibility: Needs PowerShell on the user's own computer and a sign-in to their Microsoft 365 tenant. Won't work in a web chat, which has no way to reach the tenant. The demo runs anywhere.
---

# Leaver check

Runs one read-only PowerShell script and helps the user work through what it finds. It finds the jobs, the user does them. Never disable, delete or change an account yourself, even if asked to.

If access has to stop right now, that comes first: in the Microsoft 365 admin centre, under Users, Active users, the user opens the person, picks Block sign-in (that is the same as disabling the account) and signs them out of all sessions. The check still works afterwards.

## The demo

Made-up person, no sign-in, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/leaver-check.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own leaver. The demo's leaver is called Sam. You can read the page it saves, and `example-page.html` here is the same thing.

## Before a real check

1. Check you can run PowerShell on the user's own computer. If you can't, say so, point them to `scripts/leaver-check.ps1`, and stop. Don't guess at results.
2. Look for Microsoft's sign-in module: `Get-Module -ListAvailable Microsoft.Graph.Authentication`. If it's missing, give the user this to run, and let them decide: `Install-Module Microsoft.Graph.Authentication -Scope CurrentUser`. Look in the same PowerShell you'll run the script in, since 5.1 and 7 keep separate ones.
3. Show the exact command and say what will happen: it only reads, it saves one page on their computer, and a Microsoft sign-in window opens. It asks for `Directory.Read.All` and `DeviceManagementManagedDevices.Read.All`, which an admin may have to approve.
4. Wait for a clear yes, even if the user already named the person and asked for the check. If they also want names, ask in the same message whether you may read the page (see below).

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/leaver-check.ps1" -User <sign-in name>
```

- The user signs in themselves. Never ask for a password or a code.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.
- Don't use `-PassThru`. It puts names on the screen.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/leaver-check.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Keep the names private

On a real check the script prints counts, not names. The names are in the page it saves.

- Give the user the path and ask them to open the page.
- Don't open or read that page unless the user says you can. A question like "which apps?" isn't that yes. First tell them: "If I read it, the names and devices in it go to the AI service you're using."
- Don't copy the page anywhere else.

## Help with the list

Go in this order. The page has the details for each one.

1. **Admin role:** give it to someone else before the account goes.
2. **App:** add another owner, or decide it can go. The page names only the apps that need something. The rest are counted, so for every app they own, point to the person's page in the Entra admin centre.
3. **Group or Team:** add an owner who is staying.
4. **People:** set a new manager for whoever reports to them.
5. **Company device:** get it back, then wipe or reuse it. **Personal device:** Retire takes off work data only.

Then go through what keeps running after they go, and what stops. Say how many things couldn't be checked, and that the page lists what the script never looks at. Never call the result all clear.
