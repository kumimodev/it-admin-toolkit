---
name: device-check
description: Finds out why the camera, microphone, speakers or headset don't work in Teams, Zoom or another app on a Windows PC. It lists the cameras, microphones and speakers Windows sees, reads the camera and microphone privacy switches (for everyone, for apps, for desktop apps and for Teams) and any company policy that turns them off, says when another app is holding the camera, checks the Windows Audio service, and explains every Device Manager error code in plain words. Use when someone has no picture or no sound in a call, the camera is black, the headset isn't found, or Bluetooth stopped working.
license: MIT
compatibility: Needs PowerShell on the Windows PC you want to know about. No sign-in needed. Won't work in a web chat, which can't see the PC. The demo runs anywhere.
---

# Device check

Runs one read-only PowerShell script on the PC, then helps the user with what it finds. It reads, the user decides. Don't change privacy switches, enable or uninstall devices, restart services or install drivers yourself, even if the user says "just fix it".

## The demo

Made-up PC, no yes needed. Run it from the user's own folder, since it saves a page there:

```
& "<this skill's folder>/scripts/device-check.ps1" -Demo
```

From bash, put `powershell -File` (Windows) or `pwsh -File` (Mac and Linux) in front in place of the `&`. If Windows says running scripts is disabled, run the demo once more with the one-off command under "If Windows blocks it". If your app won't let you run it at all, say the demo didn't run, answer from `example-page.html`, and say that's what you did.

Tell the user it's made up, so it says nothing about their own PC.

## Before a real check

1. Check this is the Windows PC with the problem, and that you're running as the person who has it. `$env:OS` says `Windows_NT` on Windows. If it's another PC, tell the user to copy `scripts/device-check.ps1` there, run it and paste back what it prints. Don't guess.
2. Show the exact command. Say it only reads Device Manager, the privacy switches and the audio services, records nothing, sends nothing anywhere, and saves one page on the PC. The screen shows device and app names. Wait for a yes.

## Run it

From the user's own folder, not from this skill's folder, because the page is saved where you run it:

```
& "<this skill's folder>/scripts/device-check.ps1"
```

- A normal window, as the person with the problem. The privacy switches are per person.
- Already in PowerShell? Run the script itself, as above. Don't start a second PowerShell for it, since some AI apps won't allow that. From bash, use the same swap as for the demo.

## If Windows blocks it

If it says "running scripts is disabled on this system", this is the one time to start a second PowerShell:

```
powershell -ExecutionPolicy Bypass -File "<this skill's folder>/scripts/device-check.ps1"
```

Add the same ending as before, like `-Demo`. It changes no setting on the PC. For the demo, just say you're doing it. For a real check, ask first. If it's still blocked, their company decided that, so stop.

## Help with the list

- Go from the top. A company policy that turns the camera off is for IT, not the user.
- A switch that's off in Settings is the easiest fix: the user turns it on in Settings, Privacy and security.
- An app holding the camera explains a black picture in Teams. Closing it fully, including from by the clock, usually fixes it.
- For Device Manager codes, follow the step shown for each code, and run the check again afterwards.
- If nothing explains it, say so, and point to what it never looks at: which device the app itself has chosen, and mute buttons on the headset. Never call the result all clear.
