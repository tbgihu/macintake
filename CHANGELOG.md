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
- A background recorder registered as Macintake's own login item.
- Updates from the clone, automatically, download only or manually.
