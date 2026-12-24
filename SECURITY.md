# Security

These scripts only read. They can't switch off an account, an app or a policy, and a test fails the build if one ever tries. See [How it stays read-only](README.md#how-it-stays-read-only).

## Found a problem?

If a script could write to a tenant or a PC, leak names to the screen, or send data somewhere it shouldn't, please don't open a public issue. Use **Report a vulnerability** under the Security tab of this repo instead. Only I can see those.

Leave out real names, tenant IDs and anything else from your company. A made-up example is plenty.

I'll answer within a week, and say in the change log what was fixed and who found it, if you'd like the credit.

## Which version

Only the latest version on `main` gets fixes.
