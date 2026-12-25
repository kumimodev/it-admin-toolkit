---
name: user-lookup
description: Shows everything about one Microsoft 365 person on one page, and why they can't sign in. Reads whether the account is switched on, password date, licences and licence errors, second-step methods, their last ten sign-ins with the reason any failed (wrong password, locked out, blocked by Conditional Access, device not compliant), groups, admin roles, manager and devices. Use when someone can't sign in, is locked out, keeps getting asked for MFA, is missing a licence, Teams or their mailbox, or when the user asks what licences, groups or roles a person has.
license: MIT
compatibility: Needs PowerShell on the user's own computer and a sign-in to their Microsoft 365 tenant. Won't work in a web chat, which has no way to reach the tenant. The demo runs anywhere.
---

# User lookup

Runs one read-only PowerShell script and helps the user with what it finds. It reads, the user fixes. Never reset a password, unlock, switch on, or change an account or licence yourself, even if asked to.

## The demo

Made-up person, no sign-in, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/user-lookup.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up. The demo's person is called Lena. You can read the page it saves, and `example-page.html` here is the same thing.

## Before a real check

1. Check you can run PowerShell on the user's own computer. If you can't, say so, point them to `scripts/user-lookup.ps1`, and stop. Don't guess at results.
2. Look for Microsoft's sign-in module: `Get-Module -ListAvailable Microsoft.Graph.Authentication`. If it's missing, give the user this to run, and let them decide: `Install-Module Microsoft.Graph.Authentication -Scope CurrentUser`. Look in the same PowerShell you'll run the script in, since 5.1 and 7 keep separate ones.
3. Show the exact command and say what will happen: it only reads, it saves one page on their computer, and a Microsoft sign-in window opens. It asks for `Directory.Read.All` and `AuditLog.Read.All`, which an admin may have to approve. Sign-in dates, recent sign-ins and methods need Entra ID P1 or P2. Without them it still shows the rest.
4. Say the screen shows the person's account details, licences and sign-in results, and those go to the AI service. Other people's names, like their manager and groups, stay in the page.
5. Wait for a clear yes, even if the user already named the person.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/user-lookup.ps1" -User <sign-in name>
```

- The user signs in themselves. Never ask for a password or a code.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.
- Don't use `-PassThru`. It puts names on the screen.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/user-lookup.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Keep the names private

The page holds the person's name, their manager, groups and devices.

- Give the user the path and ask them to open the page.
- Don't open or read that page unless the user says you can. First tell them: "If I read it, the names in it go to the AI service you're using."
- Don't copy the page anywhere else.

## Help with the list

- Go from the top. A switched-off account comes first, then failed sign-ins, since those are why someone can't get in.
- For a sign-in error, give the plain reason from the page and the next step. If it says Conditional Access, send them to that sign-in in Entra's sign-in logs, which shows the policy.
- If the password changed lately and sign-ins fail with a wrong password, an old password saved on their phone is a common cause.
- Locked out: they can use self-service password reset, or an admin can reset the password. Don't do it for them.
- Say how many things couldn't be checked, and that the page lists what the script never looks at, like the mailbox. Never call the result all clear.
