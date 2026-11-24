# Changelog

All notable changes to Macintake are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Macintake uses
[Semantic Versioning](https://semver.org/).

## 0.1.0 - 2026-11-24

### Added

- What the Mac used, minute by minute, from the power controller's own counters, to the millijoule.
- The SMC's power sensor read every second: each minute's highest second, and the seconds the controller fails to
  sample measured rather than taken as 0 W.
- From Battery and From Adapter: what the Mac used from each, with charging kept apart (energy put into the battery
  counts when the battery gives it back).
- From wall: what the outlet supplied, with the power supply's loss, as macOS estimates it.
- Live power, the mean over the last second, minute or hour, beside the last hour's chart, each minute with its
  average and highest second.
- Day, week, month, year and all-time charts, in energy or average power, with each bar's figures on hover and click
  to open it.
- All time set beside everyday things that take about as much energy, from floors walked up to lightning strikes.
- Sleep on battery estimated from the battery's charge; other time asleep or off shown as not measured.
- A background recorder registered as Macintake's own login item, run from a place of its own outside the app, with
  the version that installed it beside it.
- Updates from the clone, automatically, download only or manually.
- A disk image for each release, to drag to Applications, with a `SHA256SUMS` file signed with the publisher's SSH
  key. A copy installed from it updates itself from GitHub releases, in place, and never to an older version.
- One place for Macintake, `/Applications/Macintake.app`, for the disk image and `make install` alike (in
  `~/Applications` only where an account can't write to `/Applications`), where no copy is replaced with an older
  one unasked; a copy in `~/Applications` moves there by itself; opened from the disk image, Macintake offers Move
  to Applications. One copy is kept, with one recorder, and the recorded history stays.
- One kind installed at a time, the release or a build from source, recorded with the app and shown in Settings as
  **Installed from**. `make install` replaces a release only with `make install SWITCH=1`, and a release opened over
  a build from source asks once, **Switch to Release** or **Keep Source Build**
  ([One copy at a time](https://github.com/tbgihu/macintake#one-copy-at-a-time)).
- A guided sheet for allowing the recorder in System Settings: step by step, a button to the exact pane, and it
  closes by itself, and recording starts, once the recorder is allowed.
- A warning banner whose text reads at WCAG AA contrast in light and dark mode.
- Updates install only what the publisher signed, checked against keys pinned at install: a release's checksums for
  a copy from the disk image, every new commit for one built from source. Anything else is refused with "Update not
  installed: not signed by a trusted key".
