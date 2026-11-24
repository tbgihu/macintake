# Macintake design

How Macintake measures what the Mac uses, how exact each figure is, and how it keeps what it records. The
[README](README.md) is the guide to using it; [SECURITY.md](SECURITY.md) lists what it reads and keeps, and where it
connects.

## How it measures

Apple silicon Macs report power telemetry through the IORegistry (`AppleSmartBattery` → `PowerTelemetryData`),
readable without privileges. Every second the controller adds a sample to running sums; about once a minute it
publishes them, stamped with the time (`UpdateTime`).

| Sum | What it is | Unit per sample |
| --- | --- | --- |
| `AccumulatedSystemLoad` | what the Mac used | mW |
| `AccumulatedBatteryDischarge` | out of the battery (negative) | mW |
| `AccumulatedBatteryPower` | into the battery | mW |
| `AccumulatedSystemPowerIn` | into the power port | mW |
| `AccumulatedAdapterEfficiencyLoss` | the adapter's loss, as macOS models it | µWh |

Each sum comes with a sample count. Between two readings, a sum's change is the energy of the seconds sampled
(1 s × mW = mJ). The load's count (`SystemLoadAccumulatorCount`) is every second counted, sampled or not: the time
it covers. The sums agree to the milliwatt: power in = use + into the battery − out of it.

- **Used** is the load. **From battery** is what came out of the battery; **from adapter** is the rest. Charging
  shows only as **Into battery**: a battery can give and take within the same minute, for example when the Mac draws
  more than the adapter supplies in bursts. When the adapter delivered no power in a minute (no input samples), all
  of it came from the battery.
- **From wall** is what the adapter delivered (what the Mac used from it plus what charged the battery) and the
  adapter's loss as macOS models it for the connected adapter, or the internal power supply's on a desktop. It is an
  estimate, shown with ≈, for periods the model covers.
- The sums jump by whole multiples of 2³² across some sleeps, a firmware quirk. The samples taken bound how much a
  sum can grow in a minute, which leaves exactly one plausible value; a change with no plausible value is recorded
  as unreadable.

## The SMC's sensor

The recorder also reads the SMC's power sensors once a second, and records from `PSTR` (what the Mac uses) and
`SBAP` (the battery). The sensor
keeps no sums: it gives the power at the moment it is read, so it is read every second and the readings added up.
It reads about 2 % apart from the controller, so it is scaled by how the two compare over the minutes the
controller sampled in full, averaged over about the last half hour.

- **The highest second.** Each minute keeps its highest reading, for each source: the **Max** a bar and a minute
  show. Where the sensor read nothing, it is the minute's mean.
- **Failed samples.** The controller fails some of its samples, and not at random: on a Mac mini, the seconds it
  fails are those above about 80 W. A failed second counts in the load's count but adds to no sum
  (`PowerTelemetryErrorCount` counts it; input samples + failed samples = load count), so taken as they are the
  sums would make it 0 W. A minute the controller didn't fully sample is measured by the sensor instead: each
  energy is the larger of what the sensor read and what the controller counted. macOS's modelled loss grows with
  what the adapter delivered; for a minute the controller sampled none of, it is taken at the rate of the minutes
  before.
- Where the sensor read too little of such a minute (the recorder had just started), the failed seconds take the mean
  of those sampled. A minute with no sample at all and no sensor reading is not measured, never 0 W.
- Firmware without the failure count keeps the sums as they are.

## Live power

The live figure under **Now** comes from the SMC's power sensors (`PSTR` what the Mac uses, `PDTR` what goes into
it, `SBAP` the battery), read once a second while the window is visible. Each recorded minute the controller
sampled in full calibrates them, so the live figure agrees with what is recorded. A minute it didn't fully sample
isn't used for that; until the window has compared a minute of its own, it scales the sensor as the recorder does.

## Sleep, shutdown and restarts

Asleep or off, the controller doesn't count. The recorder notes when the Mac sleeps and wakes, so the uncounted
time is placed exactly; the few awake seconds around it keep their measured energy.

- **On battery at both ends** of a sleep of 15 minutes or more, the battery's charge before and after
  (`AppleRawCurrentCapacity`, 1 mAh, × voltage) less what was measured is what the sleep cost. It shows separately,
  faint on the chart, as an estimate, spread evenly over the sleep.
- **On the adapter**, or on a Mac without a battery, what sleep cost is unknown and shows as not measured.
- **After a restart** the sums start again from zero, so what the Mac used since it booted is still exact; the
  time from the last reading until the boot stays unmeasured.
- If the recorder wasn't running for a while (it starts at login), the sums still hold everything in between: the
  energy is exact, but when within that stretch it was used isn't known, so it is spread evenly and marked.

## Accuracy

The energy of the seconds the controller sampled is exact to its resolution (1 mW, 1 s). Its timing is exact to the
minute: each minute is one row, and a period's edge splits the one minute straddling it by time. The firmware, not
Macintake, decides what is counted; the counters track the input power and the battery to within a fraction of a
percent of each other.

A minute the sensor measured is as good as the sensor and its calibration. The two read about 2 % apart, which the
calibration takes out where both measure; above the power where the controller fails, nothing else checks the
sensor. It reads once a second, so a minute's mean is that of 60 instants, and its minute and the controller's can
be a second out of step; across minutes this evens out. How the SMC averages within its own second isn't
documented: the highest second is the highest reading it gave.

## Storage

| What | Where |
| --- | --- |
| the recorded history | `~/Library/Application Support/Macintake/Macintake.sqlite` |
| the signing certificate | `~/Library/Application Support/Macintake/signing` |
| update builds | `~/Library/Caches/Macintake/update` |
| update log | `~/Library/Logs/Macintake/update.log` |

The database is SQLite in WAL mode: `rows` holds every recorded minute, with how much of it the controller sampled
and its highest second, and `quarters` the same rolled up into 15-minute totals for fast ranges (each fits any time
zone's offset, so local hours and days are always whole quarters). Energy is integer millijoules. Every minute is one
transaction (`synchronous=FULL`), so a crash or power loss loses at most the minute in progress, which the next
reading recovers from the sums anyway. A year adds about 20 MB. To copy it safely while it is recorded, use SQLite's
own backup (`sqlite3 Macintake.sqlite ".backup copy.sqlite"`).

## Code

`Sources/Core` is the measuring and storage logic, shared by the app (`Sources/App`) and the recorder
(`Sources/Recorder`), and tested on its own (`Tests/`). The recorder is built into the app, which copies it to
`~/Library/Application Support/Macintake/Recorder` and runs it from there, so it outlives any one copy of the app. `make build` builds `build/Macintake.app` (`DEBUG=1` for a
debug build) and `make test` runs the unit tests.
