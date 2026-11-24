# Macintake

What your Mac uses: how much energy, from the battery or the power adapter, by hour, day, month and year. Measured
by the Mac's own power controller, to the millijoule. Native macOS, no dependencies.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.png">
  <img src="docs/hero-light.png" width="880" alt="Macintake's window. At the top, Now: 11.2 W over the last minute, all from the adapter, about 12.3 W from the wall, on a 70W USB-C Power Adapter with the battery at 72 % and charging; beside it, the last hour's power minute by minute as blue steps with a few spikes near 50 W, the latest minute hovered at 11.2 W average and 28.0 W at its highest second. Below, yesterday: 195 Wh used, 175 Wh from the adapter and 19.6 Wh from the battery, 3.59 Wh asleep on battery, 30.9 Wh into the battery and 2 h 58 min not measured. Its chart by the hour has green battery bars early in the morning and in the evening, blue adapter bars through the working day, grey bands where the Mac slept, and the 09:00 hour hovered: 22.8 Wh from the adapter, about 30.5 Wh from the wall and 5.08 Wh into the battery. At the foot, All Time since 9 February 2026: 36.6 kWh, about as much energy as driving an electric car 229 km.">
</picture>

- **Measured, not modelled.** Every minute comes from the power controller's own counters, which sample the whole
  Mac once a second, and the Mac's power sensor fills in the seconds the controller misses.
- **Battery or adapter.** All, From Battery or From Adapter, for the live figure and any period. Charging is
  not use: energy put into the battery counts when the battery gives it back.
- **From the wall.** What the outlet supplied, as macOS estimates it: what the Mac used from it, what charged the
  battery, and what the power supply lost converting it. What you pay for.
- **Live power.** The mean over the last second, minute or hour, beside the last hour's chart, with each minute's
  average and highest second.
- **Clear about what it can't know.** The Mac doesn't measure its power while asleep or off. On battery, the
  battery's charge before and after tells what sleep cost, shown apart as an estimate; otherwise that time is shown
  as not measured.
- **Always recording.** A small recorder runs from login to shutdown, whether Macintake is open or not.
- **Light.** An app under 2 MB, and a recorder that reads one sensor a second and writes once a minute: well under a
  thousandth of one core.

## Requirements

- macOS 27 or later, on an Apple silicon Mac (a MacBook, or a desktop such as the Mac mini)
- The Xcode Command Line Tools (`xcode-select --install`)

## Install

```sh
git clone https://github.com/tbgihu/macintake && cd macintake && make install
```

This builds Macintake from source, signs it with a certificate created for this Mac only, and installs it to
`~/Applications/Macintake.app`, with its recorder. macOS lists the recorder under Macintake in **System Settings ›
General › Login Items & Extensions**, where it can be turned off. Keep the folder you cloned: Macintake updates from
it.

## Use

- **Day, Week, Month, Year, All** (`⌘1` to `⌘5`), under **Now**, choose the period the totals and chart show; `⌘←`
  and `⌘→` step through them, `⌘T` returns to now. Click a bar to open it: a month's day, a year's month.
- **All, From Battery, From Adapter** (`⌥⌘1` to `⌥⌘3`) choose the source: where the power the Mac used came from.
  A Mac without a battery shows only what it used.
- **Energy** or **Average Power** (`⇧⌘P`): a bar's energy, or its mean power while the Mac was awake.
- **Now** shows the mean power over the last second, minute (the default) or hour, live every second while the
  window is open, beside the last hour's chart. Hover over a minute for its average and its highest second.
- A band behind a bar shows how much of its time the Mac was asleep or off: the darker, the more.
- Hover over a bar for its figures, shown above the chart: the split, the estimate, the average power, what came from
  the wall, the highest second when the chart shows average power, and how long the Mac was asleep or off.
- **All Time**, at the foot, sets what the Mac has used beside an everyday thing that takes about as much
  energy, a new one each time Macintake opens: a typical figure, not a measurement.
- **Settings** (`⌘,`) shows whether the recorder is running, where the history is kept, and how Macintake updates.
  **Delete All Data…** clears the history; recording carries on from then.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/year-dark.png">
  <img src="docs/year-light.png" width="880" alt="Macintake's year 2026: 36.6 kWh used, 29.9 kWh from the adapter and 6.62 kWh from the battery, 1.23 kWh asleep on battery and 6.23 kWh into the battery. A bar for each month from February to November, blue for the adapter, green for the battery and pale green for sleep on battery, lowest in August and highest in October, which is hovered: 5.15 kWh used, 4.16 kWh from the adapter, 986 Wh from the battery, 134 Wh asleep and estimated, 17.9 W average while awake, 774 Wh into the battery and 2 d 19 h not measured. Below, All Time: about as much energy as driving an electric car 229 km.">
</picture>

How Macintake measures, how exact each figure is, and how it stores what it records: [DESIGN.md](DESIGN.md).

## Updates

Macintake updates itself from the clone you installed it from, in one of three modes, chosen in **Settings**:

- **Automatically** checks every 2 hours, builds what is new and installs it as soon as it is ready.
- **Download Only** checks and builds the same way, then installs when you click **Restart to Update**.
- **Manually** checks only when you click **Check for Updates**.

`make update` in the clone updates at once.

## Privacy and security

Everything Macintake reads is on this Mac, and none of it needs administrator rights. What it records stays in
`~/Library/Application Support/Macintake`: energy per minute, sleeps, and nothing that names you. It connects
nowhere except, for updates, to the repository you cloned. It collects nothing and sends nothing. See
[SECURITY.md](SECURITY.md) for the details.

## Uninstall

```sh
make uninstall
```

removes Macintake, its recorder, everything it recorded, its settings, signing identity, caches and logs, then this
clone, to the Trash. It lists all of it and asks you to type `uninstall` first. A clone holding work that isn't on
GitHub is kept, and it says what. Should Macintake's entry still show in System Settings › General › Login Items,
remove it by hand.

## License

[Apache License 2.0](LICENSE)
