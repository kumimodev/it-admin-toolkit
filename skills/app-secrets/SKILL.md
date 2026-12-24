---
name: app-secrets
description: Lists which app secrets and certificates in a company's Microsoft 365 run out soon, single sign-on certificates included, and who owns each app. Use when the user asks about expiring client secrets or certificates, app registrations, SAML certificates, an app or integration that suddenly stopped signing in, or wants to avoid that happening.
license: MIT
compatibility: Needs PowerShell on the user's own computer and a sign-in to their Microsoft 365 tenant. Won't work in a web chat, which has no way to reach the tenant. The demo runs anywhere.
---

# App secrets

Runs one read-only PowerShell script and helps the user renew what's about to run out. It finds them, the user renews them. Never add, delete or change a secret, certificate or app yourself, even if asked to.

## The demo

Made-up company, no sign-in, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/app-secrets.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own company. The screen leaves out names, so read the page it saves if they ask which app. That's fine for the demo, and `example-page.html` here is the same thing.

## Before a real check

1. Check you can run PowerShell on the user's own computer. If you can't, say so, point them to `scripts/app-secrets.ps1`, and stop. Don't guess at results.
2. Look for Microsoft's sign-in module: `Get-Module -ListAvailable Microsoft.Graph.Authentication`. If it's missing, give the user this to run, and let them decide: `Install-Module Microsoft.Graph.Authentication -Scope CurrentUser`. Look in the same PowerShell you'll run the script in, since 5.1 and 7 keep separate ones.
3. Show the exact command and say what will happen: it only reads, it saves one page on their computer, and a Microsoft sign-in window opens. It asks for `Directory.Read.All`, which an admin may have to approve. The Global Reader role is enough to sign in with.
4. Wait for a clear yes, even if the user already asked for the check. If they also want names, ask in the same message whether you may read the page (see below).

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/app-secrets.ps1"
```

- The user signs in themselves. Never ask for a password or a code.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.
- Don't use `-PassThru`. It puts names on the screen.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/app-secrets.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Keep the names private

On a real check the script prints counts and what to do, with no names. The names of apps and their owners are in the page it saves.

- Give the user the path and ask them to open the page.
- Don't open or read that page unless the user says you can. A question like "which ones?" isn't that yes. First tell them: "If I read it, the names in it go to the AI service you're using."
- Don't copy the page anywhere else.

## Help with the list

- Go from the top. Apps whose last secret ends within 30 days come first, since they stop working when it does.
- Entra only knows the dates. It doesn't know which script, server or service holds the secret, so the owner is the person to ask. If an app has no owner, say so: that's how these catch people out.
- Renewing goes in this order: make a new secret or certificate, put it where the app uses it, check it works, then delete the old one. Deleting first breaks things.
- For a single sign-on certificate, both sides have to change together. Make the new one, give it to whoever runs the other app, then make it active.
- An app with only run-out secrets may sign people in without one, or may be unused. Ask before anyone deletes it. Deleted apps can be brought back for 30 days.
- Say how many things couldn't be checked, and that the page lists what the script never looks at, like secrets kept on servers. Never call the result all clear.
