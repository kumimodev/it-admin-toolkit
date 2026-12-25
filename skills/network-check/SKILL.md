---
name: network-check
description: Checks a Windows PC's network step by step and says where it breaks: no connection, a 169.254 address, no router, DNS, blocked connections, a leftover hosts file line, a weak Wi-Fi signal or a slow cable. Tests the internet, Microsoft 365 sign-in, Outlook, Teams, Intune and Entra. Use when the user says the internet is down, Wi-Fi or a cable isn't working, Teams or Outlook won't connect, a site won't load, or asks about IP address, DNS, gateway, proxy or VPN.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Network check

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't change network settings, the proxy or the hosts file, or restart anything yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/network-check.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC with the problem. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/network-check.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it changes nothing and saves one page on the PC. Say it does go out on the network: it looks up a few Microsoft names, opens a connection to each and closes it straight away, and pings the router, sending no data. Say the screen shows the PC's network addresses, and those go to the AI service if you run it. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/network-check.ps1"
```

- A normal window is fine.
- If the problem is with the company's own server or app, add it: `-Also fs01.contoso.local:445`. Ask the user for the name. Don't guess one.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/network-check.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. It's in order, most basic first: no connection, then the router, then names, then single places. Fix the top one and run it again, since it often fixes the rest.
- If the hosts file or the proxy is to blame, tell the user what the line or setting is and ask them to check with whoever set it up before changing it. Some are there on purpose.
- Behind a company proxy, direct connections can fail on purpose. If the browser and Teams work, that's fine.
- If everything answers but the problem stays, say so, and point to the list of what it never looks at, like Teams calls and SharePoint. Never call the result all clear.
