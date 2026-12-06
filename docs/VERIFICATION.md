# Verification

## Local and CI checks

The macOS CI workflow builds the shared `IntervalRoom` scheme and runs XCTest with Xcode 16.4 on a macOS 15 runner. Unit and integration fixtures use the real session engine and deterministic trainer, a fake monotonic clock, and SQLite. They cover catalog and target resolution, a full saved 25-minute ride, shortened ride, the worked frame, delayed target confirmation, pause and explicit resume, trainer denial and timeout, stale telemetry, codec handling, FTP scoring and mode transitions, database rollback and migration, CSV, and FTP acceptance.

The development Mac has macOS 27.0.1 and Apple Swift 6.4 Command Line Tools. Its SwiftPM build produced the macOS executable, the app bundle passed signature verification, and the native fixture rendered at 2×. The stacked 200% text layout also rendered at the minimum window width. The catalog validator accepted all eight workouts. All 12 scenarios passed in a local assertion runner that called the XCTest fixture methods. Full-Xcode scheme execution is pending because this host's Command Line Tools do not supply XCTest or `xcodebuild`. VoiceOver and handlebar-distance validation also remain pending.

The painted 24 km course rendered through every terrain section and back into the opening bend. The first and second lap's starting frames matched byte for byte. Aerobic Base Long at a simulated FTP of 380 W crossed the line at 2,802.5 active seconds with 247 W acknowledged, then saved one completed 3,300-second ride covering approximately 28.08 km of estimated travel. The three checked-in scenery fixtures passed in the local assertion runner, including the full-route check for foliage clearance around cliff meshes. CI includes `swift test --filter AlpineLoopTests`.

The live Metal view averaged 30.0 draw callbacks per second on an Apple M5 at 2400 × 802 drawable pixels over 30 seconds, including a streaming boundary. The 95th-percentile callback interval was 34.2 ms. Pause and Resume worked, and the dashboard removed the Metal view for both its Reduce Motion input and Instruments Only. The 30-second opening clip uses the native dashboard and simulated 100 W warm-up. The 40-second course reel includes the lap crossing.

| Command run locally | Outcome |
|---|---|
| `python3 tools/check_catalog.py` | Passed eight presets. |
| `tools/build-local-app.sh --disable-sandbox -j 4` | Built the native app with SwiftPM. The command sandbox required workspace-local Swift and Clang module caches. |
| `codesign --verify --strict ".build/ERG Intervals.app"` | Passed. |
| `bash .build/verification/run.sh` | Passed 12 scenarios in the workspace's local assertion runner. |
| `xcodebuild -project IntervalRoom.xcodeproj -scheme IntervalRoom -destination 'platform=macOS' test` | Requires full Xcode on the build host. |

## First integrated KICKR CORE ride

Use Easy Fixed Watts with a first-generation CORE on verified FTMS firmware. Record macOS, app revision, trainer family and firmware. Close any competing trainer controller. Turn off Wi-Fi for the offline check when possible. Keep Bluetooth enabled.

1. Find and select the CORE. Confirm that the app receives live power and becomes ready before Start. The app requests an easy load and only starts active time after acknowledgment and the five-second lead-in.
2. Hold a steady cadence in one gear through both **60 → 80 W** and **80 → 60 W**. Observe resistance in each direction. From the local data, take a settled window of 20 consecutive valid seconds on each plateau. Compare its median with the acknowledged watts. The ride check uses ±10 W. Mark collapsed or unreachable targets inconclusive.
3. Use **Pause** at an easy load and verify resistance eases. Disconnect Bluetooth while safely paused, then reconnect. The ride must stay paused until an explicit **Resume**. Verify that the easy-load lead-in returns before work resumes.
4. Verify that finishing the ride unloads the trainer and saves the completed record. Quit, relaunch, and reopen it. Record unload and the saved ride as separate checks.
5. Verify manual resistance independently in the self-paced test preparation. Look for an accepted resistance command and an observable change to fixed-load behavior. Keep full physical FTP scoring pending unless a scored test was ridden.

The first app trial ran on macOS 27.0.1 with a KICKR CORE on firmware 1.3.17 and the 0.1.0 debug build (executable SHA-256 prefix `de05439a0ddb`). The rider ended the trial at 37 seconds active. The trainer acknowledged 60 W and the unload command, the app received nonzero measured watts, and SQLite stored one shortened ride. A settled window after the rider stopped pedaling cannot establish ERG tracking. Keep device identifiers and ride logs local.

| Check | Simulation or fixtures | Physical CORE |
|---|---|---|
| Discovery, live power and initial target acknowledgment | Simulated signal and command passed | Passed |
| Full workout, saved record, and reopen | Passed | Shortened ride saved. Full ride and reopening after relaunch pending |
| Power changes and acknowledgment at interval boundaries | Passed | Pending |
| Physical resistance changes and settled measured watts | Simulated response passed | Pending |
| Unload on End | Passed | Command acknowledgment passed. Mechanical response pending |
| Pause, timeout and explicit reconnect | Passed | Pending |
| Manual resistance and FTP scoring | Passed in simulated protocols | Pending |
| Offline operation with Wi-Fi off | No app network dependency | Pending |

### Local debug audit

Turn on **Debug audit logging** in **Trainer & Settings** before starting the ride. **Show Audit Log in Finder** selects the current JSON Lines file. One row corresponds to one event. Times use Unix seconds. Match control sends, responses and timeouts by procedure number within the ride. Ride samples record the trainer source, measured power and cadence, requested/sent/acknowledged commands, active time, checkpoint time and warning flags on phase changes and at five-second intervals. A missing measurement is JSON null.

Scenery rows report preparation time and five-second windows of draw callbacks, including the longest interval, estimated speed, course distance and resident/pending sections. These intervals include scheduling delays. The logs retain the current and previous files, each capped at approximately 2 MB, under IntervalRoom/Audits in Application Support. Turning logging off stops new records. Keep these files local when they contain physical ride data.
