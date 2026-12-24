---
name: ai-app-access
description: Lists which AI apps have been let into a company's Microsoft 365 mail, files, chats and calendars, who let them in, and how to switch them off. Use when the user asks about shadow AI, AI apps or agents with access to company data, app consent or OAuth permissions in Entra, or whether staff can connect AI tools by themselves.
license: MIT
compatibility: Needs PowerShell on the user's own computer and a sign-in to their Microsoft 365 tenant. Won't work in a web chat, which has no way to reach the tenant. The demo runs anywhere.
---

# AI app access

Runs one read-only PowerShell script and helps the user decide what to do about each AI app. It finds them, the user switches them off. Never disable an app, remove a permission or change a setting yourself, even if asked to.

## The demo

Made-up company, no sign-in, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/ai-app-access.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own company. The screen leaves out names, so read the page it saves if they ask which app. That's fine for the demo, and `example-page.html` here is the same thing.

## Before a real check

1. Check you can run PowerShell on the user's own computer. If you can't, say so, point them to `scripts/ai-app-access.ps1`, and stop. Don't guess at results.
2. Look for Microsoft's sign-in module: `Get-Module -ListAvailable Microsoft.Graph.Authentication`. If it's missing, give the user this to run, and let them decide: `Install-Module Microsoft.Graph.Authentication -Scope CurrentUser`. Look in the same PowerShell you'll run the script in, since 5.1 and 7 keep separate ones.
3. Show the exact command and say what will happen: it only reads, it saves one page on their computer, and a Microsoft sign-in window opens. It asks for `Directory.Read.All` and `Policy.Read.All`, which an admin may have to approve. The Global Reader role is enough to sign in with.
4. Wait for a clear yes, even if the user already asked for the check. If they also want names, ask in the same message whether you may read the page (see below).

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/ai-app-access.ps1"
```

- The user signs in themselves. Never ask for a password or a code.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.
- Don't use `-PassThru`. It puts names on the screen.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/ai-app-access.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Keep the names private

On a real check the script prints counts and what to do, with no names. The names of apps and people are in the page it saves.

- Give the user the path and ask them to open the page.
- Don't open or read that page unless the user says you can. A question like "which apps?" isn't that yes. First tell them: "If I read it, the names of apps and people in it go to the AI service you're using."
- Don't copy the page anywhere else.

## Help with the list

- Go from the top. Apps that work with nobody signed in come first, since they can reach everyone's data.
- Spotting AI is a guess from the name, publisher and web address. It can be wrong both ways, so have the user look at the "other outside apps" line too.
- If they ask which is worst, weigh three things: how many people's data it reaches, if it can change or send and not only read, and if Microsoft has checked who makes it. A checked publisher doesn't mean the app is safe.
- To switch one off, the user opens it under Enterprise apps in the Entra admin centre, then Properties, and sets "Enabled for users to sign in" to No. That needs a role such as Cloud Application Administrator, not Global Reader.
- Ask who uses an app before it gets switched off. People may rely on it, and this isn't about blaming them.
- After switching one off, run the script again to see it move to "switched off already".
- If it's for a boss, keep it to how many apps, the widest one, whether staff can let in more, and what you'd do first. Never pass on demo results as real.
- Say how many things couldn't be checked, and that the page lists what the script never looks at, like AI used in a browser. Never call the result all clear.
