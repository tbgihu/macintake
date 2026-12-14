# Security

## Reporting a vulnerability

Please report a vulnerability privately through
[GitHub's security advisories](https://github.com/tbgihu/macintake/security/advisories/new), not in a public issue.
Include what you found, how to reproduce it, and the commit you tested.

## Supported versions

Only the newest release, and the newest commit on `main`, which Macintake updates itself to.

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

Nowhere, except to update (below). It sends nothing about this Mac or what it recorded.

## Updates

Macintake updates itself every 2 hours unless updates are set to Manually, and when you click **Check for Updates**,
and only to what the publisher signed:

- A copy installed from the disk image fetches the newest release's `SHA256SUMS` and its signature from GitHub
  (`github.com`, and the download host it redirects to). On its first update it pins the signers file inside its
  bundle to `~/Library/Application Support/Macintake/allowed_signers`, yours and writable by you alone. From then on
  it takes a release only when `ssh-keygen` verifies that signature against the pinned copy, for files, the release
  is newer than itself, and the disk image it downloads matches the signed checksum and holds Macintake at that
  version with a valid code signature. It then replaces itself in place.
- A copy built from source runs `git fetch` in its clone. `make install` pins the clone's `Support/allowed_signers`
  the same way, and an update builds and installs only when every new commit verifies against the pinned copy with
  git's own SSH signature support, with no settings from the clone or what it fetched, and none changes the signers
  file.
- Anything else is refused before any of it is built or opened, and Settings says **Update not installed: not signed
  by a trusted key**. No update changes the pinned copy: only removing it and installing again pins another.

Both kinds install to `/Applications/Macintake.app` and share the pinned copy, which stays when one kind replaces
the other there. One kind is installed at a time, recorded in the copy's `Info.plist` and in
`~/Library/Application Support/Macintake/install-channel`, and only you switch it: `make install` replaces a release
only with `SWITCH=1`, and a release opened where a build from source is installed asks before it replaces it. Each prepares its updates in a folder of its own, `~/Library/Caches/Macintake/update-source` or
`update-release`. Move to Applications, offered when Macintake runs from the disk image, checks its copy with
`codesign --verify --strict` before it opens it, and clears the quarantine flag of that copy only.

A release is signed ad hoc, with the hardened runtime, and the same commit builds the same app: at a release's
commit, with the same Xcode, `RELEASE=1 scripts/build.sh` builds `build/Macintake.app` with the same `CDHash` that
`codesign -dvvv` prints for the one in the disk image.
