# Security

Please report a vulnerability privately through
[GitHub's security advisories](https://github.com/tbgihu/macintake/security/advisories/new), not in a public issue.
Include what you found, how to reproduce it, and the commit you tested.

## What Macintake reads

Everything it reads is on this Mac, and none of it needs administrator rights.

- **The power controller's counters**: `AppleSmartBattery`'s `PowerTelemetryData` in the IORegistry, once a minute,
  and the battery's charge and voltage on a Mac with one.
- **The SMC's power sensors**: `PSTR`, `PDTR` and `SBAP`, read-only through `AppleSMC`, once a second: in the
  recorder, and in the window while it is visible.
- **When the Mac slept and booted**: the system's power notifications, and `kern.sleeptime`, `kern.waketime` and
  `kern.boottime`.

## What Macintake keeps

- **What it recorded**, in `~/Library/Application Support/Macintake/Macintake.sqlite`: energy per minute and per
  quarter hour, sleeps, and the last reading. Nothing else, and nothing that names you.
- **Its signing certificate**, created at install for this Mac only, in a keychain of its own in
  `~/Library/Application Support/Macintake/signing`, outside your login keychain and search list. Its password is in
  the same folder, readable only by you.
- **The recorder**, copied from the app to `~/Library/Application Support/Macintake/Recorder`, with the version of
  the Macintake that put it there beside it, and **its launch agent**,
  `~/Library/LaunchAgents/io.github.tbgihu.macintake.recorder.plist`, which runs it from there. A copy of Macintake
  never replaces a recorder a newer one put there.

`make uninstall` lists all of it, asks, and removes it.

## Where Macintake connects

Nowhere, except to update: `git fetch` from the repository you cloned, every 2 hours unless updates are set to
Manually, and when you click **Check for Updates**. It sends nothing about this Mac or what it recorded.
