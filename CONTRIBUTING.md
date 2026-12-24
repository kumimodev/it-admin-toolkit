# Helping out

Thanks for having a look. Issues are the easiest way to help: a check that got something wrong, a Microsoft page that moved, or an idea for a new check.

**Issues are public.** Leave out names, tenant IDs, PC names and anything else from work. Swap them for made-up ones.

## The rules every check keeps

1. **It only reads.** Nothing in a script may change a tenant or a PC. `tests/ReadOnlyGuard.ps1` reads each script and fails the build on any command, type or method that isn't on its allowed list. If you need a new one, add it there on purpose, so it shows up in review.
2. **No names on the screen.** The screen gets counts and what to do. Names only go into the page saved on the user's PC, because an AI helper may be reading the screen.
3. **One file per script.** People copy a single `.ps1` to a PC and run it. No modules of our own, no downloads.
4. **Built from Microsoft's pages.** Add every page you used to [SOURCES.md](SOURCES.md). Don't copy code from other people's scripts.
5. **PowerShell 5.1 and 7.** Plain ASCII in the scripts, so old PowerShell reads them right.
6. **A demo with made-up data,** so anyone can see what it does without signing in.

## Run the tests

You need PowerShell 7 or 5.1 and Pester 5.

```powershell
Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser -Force -SkipPublisherCheck
Invoke-Pester ./tests
```

GitHub runs the same tests on Windows PowerShell 5.1, and on PowerShell 7 on Windows, Mac and Linux, for every pull request.

## Writing

Short and plain, like you'd explain it to a colleague at the next desk. UK spelling. Say what was tested and what wasn't, and keep that true.
