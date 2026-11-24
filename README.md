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

macOS 27 or later, on an Apple silicon Mac (a MacBook, or a desktop such as the Mac mini).

## Install

1. **Download.** Open [the latest release](https://github.com/tbgihu/macintake/releases/latest) and, under
   **Assets**, click `Macintake-<version>.dmg`. It goes to your Downloads folder.
2. **Open the disk image.** Double-click the downloaded file. A window opens with Macintake and an Applications
   folder.
3. **Copy Macintake.** Drag Macintake onto the Applications folder in that window. Then eject the disk image: click
   ⏏ next to Macintake in the sidebar of a Finder window.
4. **Open Macintake once.** In your Applications folder, double-click Macintake. macOS says **“Macintake” Not
   Opened**, as it does the first time for an app from outside the App Store that it hasn't checked itself, with
   **Done** and **Move to Trash**. Click **Done**.
5. **Allow it.** Open **System Settings › Privacy & Security** and scroll down to **Security**, where it says
   **“Macintake” was blocked to protect your Mac.** Click **Open Anyway** and confirm with Touch ID or your
   password. macOS asks once more: click **Open Anyway**. Macintake opens, and from now on it opens like any other
   app.
6. **What to expect.** Macintake's window opens and its recorder starts. macOS shows a notification that Macintake
   added an item that runs in the background: that is the recorder, which runs from login to shutdown, whether
   Macintake is open or not. macOS lists it under Macintake in **System Settings › General › Login Items &
   Extensions**. If it is turned off there, Macintake opens a sheet that walks you through turning it on: **Open
   Login Items Settings** goes to the right place in System Settings, and the sheet closes by itself, and recording
   starts, once it is on. Macintake asks for no other permission.

If you open Macintake straight from the disk image or your Downloads folder, it offers **Move to Applications**: it
copies itself there, checks the copy's signature and opens it.

### Verify the download (optional)

Each release has a `SHA256SUMS` file, signed with the publisher's SSH key, whose public half is in this
repository's `Support/allowed_signers`. In Terminal, in the folder holding the disk image:

```sh
base=https://github.com/tbgihu/macintake/releases/latest/download
curl -fL -O $base/SHA256SUMS -O $base/SHA256SUMS.sig
curl -fL https://raw.githubusercontent.com/tbgihu/macintake/main/Support/allowed_signers -o allowed_signers
ssh-keygen -Y verify -f allowed_signers -n file -s SHA256SUMS.sig \
  -I "$(ssh-keygen -Y find-principals -f allowed_signers -s SHA256SUMS.sig)" < SHA256SUMS
shasum -a 256 -c SHA256SUMS
```

It says `Good "file" signature`, then `Macintake-<version>.dmg: OK`. Anything else: don't open it.

### Build from source

With the Xcode Command Line Tools (`xcode-select --install`):

```sh
git clone https://github.com/tbgihu/macintake && cd macintake && make install
```

This builds Macintake from source, signs it with a certificate created for this Mac only, and installs it to
`/Applications/Macintake.app`, where a copy from the disk image goes too, with its recorder. An administrator account
can write there without `sudo`; on an account that can't, it installs to `~/Applications/Macintake.app` instead and
says how to have it in `/Applications`. Keep the folder you cloned: a copy built from it updates from it.

### One copy at a time

Macintake lives at `/Applications/Macintake.app`, however you install it, and one kind is installed at a time: the
release from the disk image, or a build from source. Switching between them is something you choose, and it leaves
one copy, one recorder, and the recorded history, settings and pinned signing key as they were. The recorder runs
from a place of its own, outside the app, so replacing or moving the app never takes it away. Settings says which
kind is installed, as **Installed from a release on GitHub** or **Installed from a source build in** the clone,
next to where updates come from.

- Where a release is installed, `make install` stops, says so and installs nothing. `make install SWITCH=1` switches
  to the build from source: it replaces the release and its recorder, whatever their version, and updates from the
  clone from then on.
- A release opened where a build from source is installed (from the disk image, or dragged into Applications) asks
  once: **Switch to Release** or **Keep Source Build**. Switch quits the build from source and takes its place, and
  the release's recorder takes over; Keep quits the release and moves it to the Trash, or leaves it on the disk image
  when it was opened there. The two never run together.
- `make install` replaces the copy there and any other copy (such as `Macintake 2.app`, or one in
  `~/Applications`): each goes to the Trash, and the new one's recorder takes over. It never replaces a newer build
  from source with an older one: it says which copy is newer, and installs nothing. Update the clone with `git pull`
  and install again, or run `make install DOWNGRADE=1` to install it anyway.
- A copy in `~/Applications` moves to `/Applications` by itself the next time it opens or updates.
- When Macintake opens and finds another copy, the one of the kind installed is kept; between copies of one kind,
  the newest, and between copies as new, the one in `/Applications`. The other goes to the Trash, and Macintake says
  so in one sentence. A clone a copy was built from stays where it is. A copy only an administrator can remove is
  named, to drag to the Trash in Finder.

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

Macintake updates itself, in one of three modes chosen in **Settings**: a copy installed from the disk image from
the newest GitHub release, one built from source from the clone it was built from. Settings says which, as
**Updates from signed releases on GitHub** or **Updates from signed commits of** the clone.

- **Automatically** checks every 2 hours, downloads or builds what is new and installs it as soon as it is ready.
- **Download Only** checks and downloads or builds the same way, then installs when you click **Restart to Update**.
- **Manually** checks only when you click **Check for Updates**.

In a clone, `make update` updates at once.

Every update is checked before any of it is used. A copy from the disk image installs a release only when it is
newer, never an older one, its `SHA256SUMS` is signed by a key of the signers file it pinned on its first update,
and the disk image matches it. A copy built from source installs only commits signed by such a key, pinned by `make
install`. Anything else is refused, and Settings says **Update not installed: not signed by a trusted key**.

## Privacy and security

Everything Macintake reads is on this Mac, and none of it needs administrator rights. What it records stays in
`~/Library/Application Support/Macintake`: energy per minute, sleeps, and nothing that names you. It connects
nowhere except, for updates, to GitHub (the newest release) or the repository you cloned. It collects nothing and
sends nothing. See [SECURITY.md](SECURITY.md) for the details.

## Uninstall

For a copy from the disk image, run in Terminal:

```sh
/Applications/Macintake.app/Contents/Resources/scripts/uninstall.sh
```

For a copy built from source, in the clone:

```sh
make uninstall
```

removes Macintake, any other copy of it, its recorder, everything it recorded, its settings, signing identity, caches and logs, then this
clone, to the Trash. It lists all of it and asks you to type `uninstall` first. A clone holding work that isn't on
GitHub is kept, and it says what. Should Macintake's entry still show in System Settings › General › Login Items,
remove it by hand.

Both do the same; the one inside the app has no clone to remove.

## License

[Apache License 2.0](LICENSE)
