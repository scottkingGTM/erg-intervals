# Interval Room for macOS

Ride structured power intervals on a 24 km Dolomites-inspired loop. Interval Room pairs with a Bluetooth FTMS trainer, adjusts resistance as each interval begins, and saves your power trace to local SQLite history. You can also ride the full course with the built-in simulator. Workouts and scenery run offline.

![A simulated Tempo 3 × 8 ride approaches the chapel in the limestone gorge. The rider is holding 163 W against a 164 W target.](docs/media/ridgeline-chapel.png)

*The chapel approach at kilometre 5.34, twelve minutes into a simulated tempo workout.* [Square screenshot](docs/media/interval-room-linkedin.png)

Choose from nine bundled workouts, including a three-minute trainer check, or run a ramp or self-paced FTP test. During ordinary workouts, use the up and down arrows to change difficulty in five-percentage-point steps.

## Build and run

Requirements are macOS 14 or later and Xcode 16.4 or a newer Xcode compatible with your Mac. CI uses the shared `IntervalRoom` scheme and prints its Xcode version.

```sh
python3 tools/check_catalog.py
xcodebuild -version
xcodebuild -project IntervalRoom.xcodeproj -scheme IntervalRoom -destination 'platform=macOS' -derivedDataPath DerivedData build
xcodebuild -project IntervalRoom.xcodeproj -scheme IntervalRoom -destination 'platform=macOS' -derivedDataPath DerivedData test
open "DerivedData/Build/Products/Debug/Interval Room.app"
```

You can also open `IntervalRoom.xcodeproj` in Xcode and run **IntervalRoom**. The source has no remote package dependencies. A CLI build of the same app is available with compatible Apple Command Line Tools.

```sh
tools/build-local-app.sh
open ".build/Interval Room.app"
```

## First simulated ride

1. In **Workouts**, select **Easy Fixed Watts**. No FTP is needed.
2. Open **Choose Trainer**, choose **Simulated Trainer**, then choose **Done** and **Start Ride**.
3. Let the five-second lead-in finish. The workout runs 5 minutes at 60 W, 15 minutes at 80 W, and 5 minutes at 60 W. The app saves at completion. **End Ride** saves a shortened ride.
4. Quit and reopen Interval Room. In **History**, open the ride marked **Simulated** to see the trace, averages and sample coverage. **Export CSV** saves a copy where you choose.

Ridgeline renders a 24 km Alpine road in real time. A forward-facing camera follows a speed estimate from your measured power, covering a lap in about 63 minutes at a steady 100 W. Longer workouts flow straight into the next lap. Turn off **Animated scenery** in **Trainer & Settings** for a still view, or press **Shift–Command–I** for Instruments Only. The app respects macOS Reduce Motion. [Scenic route design](docs/RIDE_DESIGN.md#scenic-route)

## Bluetooth and FTP

Turn on Bluetooth and allow access for Interval Room in **System Settings → Privacy & Security → Bluetooth** if prompted. In **Trainer & Settings**, choose **Search Bluetooth**, select the trainer, then pedal until live power appears. Close other apps that may be controlling the trainer. If the trainer disconnects, search again, reconnect, and select **Resume** when the app shows fresh power. Follow the on-screen instruction to stop pedaling if unloading is unconfirmed.

The hardware target is the first-generation Wahoo KICKR CORE with FTMS firmware 1.1.1 or later. The app checks advertised capabilities and control responses at runtime. A working target-power mode does not establish manual-resistance support. Install and firmware checks, physical ride procedure, and test evidence are in [verification](docs/VERIFICATION.md).

Enter an FTP in Settings or run an FTP test using easy and cooldown watts you choose. The self-paced test requires supported manual resistance and confirms the mode before each self-paced effort. Valid physical FTP estimates affect future rides after you select **Accept FTP**. Simulated results stay in History.

## Worked-frame reproduction

Build Debug, then use the app executable to render the Tempo 3 × 8 snapshot from a simulated ride with FTP 200 W at 21:48 active.

```sh
"DerivedData/Build/Products/Debug/Interval Room.app/Contents/MacOS/Interval Room" \
  --capture-worked-frame "$PWD/docs/ridgeline-worked-frame.png"
```

The renderer uses an in-memory ride store. It leaves your actual FTP and history alone.

See the [implementation spec](IMPLEMENTATION_SPEC.md), [design reference](preview/ride.html), [workout catalog](workouts/catalog.json), and [contributor guide](CONTRIBUTING.md). The project is distributed under the [MIT license](LICENSE). The cliff texture maps are CC0. See [art credits](docs/RIDE_DESIGN.md#scenic-route).
