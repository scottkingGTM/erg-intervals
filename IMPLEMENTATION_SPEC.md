# ERG Intervals for macOS
## Coding-agent implementation brief · v1

**Build a native, offline Mac app that runs timed power workouts on a Wahoo KICKR CORE, records the ride, and estimates cycling FTP.** Ridgeline is the name of the ride-screen design. The rider chooses a workout, pedals, watches the time until recovery, and reviews the result afterward. Deliver a working macOS project with a deterministic simulated trainer and a real Bluetooth adapter.

### 1. Start here

In the accompanying repository, run `python3 tools/check_catalog.py`, open `preview/ride.html`, and inspect `workouts/catalog.json`. The starter contains a design preview, original artwork, a versioned workout catalog, and a validator. Implement the native application in the same repository. Keep the existing MIT license and attribution.

Use this brief for implementation decisions, the JSON for interval sequences, and the preview for visual proportions. Preview-only features include scrubbing, skipping, a fixed 200 W FTP, and generated readings. Keep them in the demo. The physical ride advances through the session engine. Preserve the original artwork and give the app a keyboard-accessible instruments-only view.

**First runnable slice:** select Easy Fixed Watts → choose Simulated Trainer → start → see the first target acknowledged → ride through one interval change → end → relaunch → reopen the saved ride. Use this same path to integrate the CORE adapter. The hardware check belongs in a full app ride. Continue independent implementation when a trainer or macOS build host is unavailable, and report precisely which checks still need that equipment.

### 2. Scope and navigation

| Screen | Rider action | Successful result |
| --- | --- | --- |
| Workouts | Select one of eight presets and preview the profile | See duration, ordered blocks, resolved watts and any clipped target. Percentage presets require an FTP. Fixed watts and both FTP tests work on first launch. |
| Trainer and settings | Select a nearby trainer or opt into simulation. Set manual FTP and optional maximum watts. | Remember the selected device locally. Distinguish Bluetooth off, permission denied, searching, connected for data, control granted and ready. Offer a useful recovery action for each. |
| Ride | Start, pause, resume, end, or adjust intensity by five percentage points | Show actual power, acknowledged target, optional cadence, interval countdown, upcoming effort and both progress indicators. Keep End reachable throughout. |
| FTP tests | Choose a protocol, review its estimated duration and controls, complete the effort | Present a valid estimate or the reason scoring was withheld. Accept or keep the existing FTP. |
| History | Open a completed, shortened or interrupted ride | Show active and elapsed duration, average measured power, interval averages, data coverage, target/actual plot and CSV export. Label simulated rides. |

Ship for one rider and one trainer. Proposed minimum is macOS 14. Use SwiftUI, Core Bluetooth, Swift Charts or Canvas, SQLite and XCTest. Prefer system frameworks. Record the Xcode version and scheme used by CI. Keep workout execution, history and simulation usable offline. Defer accounts, multiplayer, virtual roads, GPS, third-party sync, FIT export, external sensors and a custom workout editor.

### 3. Structure and timing

| Component | Owns | Boundary |
| --- | --- | --- |
| Catalog and workout resolver | Decode, validate, expand and snapshot ordered steps | Pure functions. UI, trainer and export use the same resolved step definitions. |
| Session engine | State transitions, elapsed and active clocks, interval boundaries, intensity and test phases | Serialize events on one executor. Inject a monotonic clock and trainer interface. Views render immutable snapshots. |
| Trainer transport | Discovery, capabilities, request control, start, set power, manual resistance, stop, telemetry and control loss | One real adapter and one deterministic simulated adapter implement the same contract. Each callback carries a connection generation. |
| Recorder and scorer | One-second power buckets, validity decisions, interval statistics and FTP estimates | Score from captured measurements. Persist enough information to recalculate a result from the ride. |
| Session store | Transactions, migrations, recovery, history and CSV | Inject a temporary database for tests. Keep Bluetooth callbacks off the UI and storage queues. |

Elapsed time starts with the session; it includes pauses. Active time advances only during an acknowledged workout step. Five-second lead-ins, pauses and pending boundary changes are excluded. Keep UTC dates for history and monotonic offsets for durations. Intervals use half-open ranges. At the final boundary mark the workout complete, request unloading, and finalize once. Sleep never consumes unobserved workout steps.

### 4. Trainer control and failure handling

Target the first-generation Wahoo KICKR CORE (model family WFBKTR4) over standard Bluetooth FTMS. Wahoo introduced FTMS in CORE firmware 1.1.1. The rider’s installed firmware and this app’s physical behavior require verification. Allow discovery while stationary and prompt the rider to pedal for fresh power. Include a Bluetooth usage string and the entitlement appropriate for a sandboxed Mac build.

Discover Fitness Machine Service, feature flags, Indoor Bike Data, Fitness Machine Control Point, status and supported target ranges as applicable. Decode optional fields according to flags and available bytes. Normalize units at the adapter boundary. Use the Bluetooth SIG specification for wire encodings, procedure ordering and results. Subscribe to indications before requesting control. Validate set-target-power support; validate manual resistance independently for self-paced tests.

| Event | Required transition |
| --- | --- |
| Start or explicit Resume | Require control and fresh measured power. Request a legal easy load, wait for acknowledgment, count a five-second lead-in, then request the step target. Start active time on success. |
| Interval boundary | Freeze progression while a changed target is pending. Begin the new step on its matching successful indication. If mode and acknowledged target already match, begin without a redundant write. |
| Intensity change | Apply the new multiplier to the original snapshot. Coalesce rapid requests to the latest desired value behind the outstanding command. Keep desired, sent and acknowledged watts distinct. |
| Pause or End | Stop the clock at once and clear queued work. After an outstanding procedure resolves, issue the supported stop or unload command. End also finalizes locally while offline. Show “Trainer load unknown — stop pedaling” when unloading cannot be confirmed. |
| Control error, three-second command timeout, five seconds without valid power, sleep or disconnect | Freeze the ride and clear stale metrics. Invalidate pending commands. A timeout invalidates the connection generation; require a new control session before sending another target. Reconnection alone cannot resume the ride. |
| Late responses or duplicate End | Discard stale callbacks. Keep a single terminal ride record. An older acknowledgment cannot change a new session or reapply load. |

Use one outstanding control procedure. A successful Bluetooth write only means the transport accepted the write. Mark a target applied after a matching successful trainer indication. Persist the control event separately from measured watts. If no usable power range can be established, retain telemetry mode and explain why ERG is unavailable.

### 5. Workout catalog and target resolution

| Preset | Exact blocks | Duration | Use |
| --- | --- | --- | --- |
| Easy Spin | 5 min at 50%, 15 min at 55%, 5 min at 45% | 25 min | Light spin after strength when legs feel good |
| Aerobic Base | 7 min at 55%, 28 min at 65%, 5 min at 50% | 40 min | Default standalone ride. Conversational effort |
| Aerobic Base Long | 8 min at 55%, 42 min at 65%, 5 min at 50% | 55 min | Saturday option when extra aerobic volume fits |
| Tempo 3 × 8 | 8 min at 55%, 3 × 8 min at 82% with 3 min at 55% between, 5 min at 50% | 43 min | First sustained interval ride |
| Threshold 3 × 8 | 10 min at 60%, 3 × 8 min at 95% with 3 min at 55% between, 5 min at 50% | 45 min | Progression from tempo once all reps feel repeatable |
| Over-Unders 3 × 9 | 8 min at 60%, 3 sets of 3 × (2 min at 90%, 1 min at 105%), 4 min at 55% between sets, 5 min at 50% | 48 min | Practice settling back into steady effort after a surge |
| Aerobic Power 4 × 4 | 10 min at 60%, 4 × 4 min at 108% with 3 min at 55% between, 5 min at 50% | 40 min | Optional hard ride when the week can absorb it |
| Easy Fixed Watts | 5 min at 60 W, 15 min at 80 W, 5 min at 60 W | 25 min | Ride before establishing FTP. Adjustable during the ride |

Use percentage targets as FTP × percentage / 100. Apply session intensity once, then choose the nearest legal device increment inside the device range and rider ceiling. Round ties down. Show any clipping before Start. Block an empty allowable range. During a test, withhold scoring if a ceiling or device limit would flatten a prescribed ramp. Keep a snapshot of the FTP and workout revision so a later FTP edit cannot change ride history.

For example, at FTP 200 W an 82% tempo step requests 164 W. At 105% session intensity the unquantized request is 172.2 W. If the device permits integer watts and the ceiling is 170 W, display and request 170 W. Preserve the original prescribed watts, the effective request and the acknowledged watts.

### 6. Ridgeline visual contract

Design at 1200 × 660 points with a stationary original alpine lake and ridge in the upper 300 points. Put the workout title, block label and largest element—the countdown—on the shaded left. On the right, a dot progresses along a short trail to a flag for the next change. Below the landscape, place measured watts, acknowledged ERG watts and the next block in one row. The bottom band carries the full-session power profile.

| Element | Binding | Behavior |
| --- | --- | --- |
| Interval trail | Active seconds in current interval / interval duration | Reset at each acknowledged transition. Flag shows recovery, work or finish. Trail shape has no influence on resistance. |
| Countdown | Ceiling of remaining active seconds | Freeze on pause or pending boundary. Use the countdown area for a plain-language interruption state. |
| Workout profile | Width = prescribed duration. Height = effective target watts. Cursor = active time across the entire session. | Keep the scale stable during normal riding. If an intensity change exceeds the initial scale, expand once and preserve recorded history. |
| Measured trace | Valid one-second power buckets | Stop at the active cursor and break lines at missing data. Real zeroes draw at zero. |
| FTP effort | Ramp step or self-paced time window | Show the next increase and End Effort in a ramp. Replace ERG target with lap-average watts during the self-paced effort. |

Use pine #183334 surfaces, ivory #F6EFDA text, sage #BECBBB secondary labels and amber #F3CD89 for the cursor and confirmed target. Use Georgia or a native serif for titles and the system sans with tabular digits for live metrics. Mark states with text and geometry as well as color. Respect Reduce Motion. Support keyboard use, VoiceOver transitions announced once, and reflow at 200% text size. At handlebar distance on a 13-inch MacBook the rider should identify remaining time, next target and control status within five seconds.

**Visual acceptance fixture.** Load Tempo 3 × 8 at FTP 200 W, unmodified intensity and integer-watt steps. At 21:48 active, show block 4 of 7, second tempo effort, 164 W acknowledged, 5:12 remaining, recovery next at 110 W for 3:00. The trail dot is 35% across its interval and the profile cursor is 50.7% through the ride. The measured number must come from telemetry. At 27:00 hold the boundary until the recovery target is confirmed.

### 7. FTP tests

Use protocol-specific phases and version their parameters. Both protocols accept rider-selected easy warm-up and cooldown watts without a prior FTP. Display results as cycling FTP estimates. Use the same protocol for trend comparisons.

| Phase | Ramp | Self-paced 20-minute test |
| --- | --- | --- |
| Preparation | 8 min easy; select 80 W start and +20 W/min or 60 W start and +15 W/min. | 15 min building from easy to moderate, 5 min hard self-paced, 10 min easy. Confirm manual resistance before entering either self-paced effort. |
| Scored effort | 60-second ERG steps to rider-confirmed exhaustion. Distinguish End Effort from Abort. Lock intensity adjustments. | Ride exactly 1,200 scored seconds at a verified fixed resistance, using gears to pace. Show current power, lap average and remaining time. |
| Recovery and review | Freeze the scored window at End Effort, then offer 5 min easy. | Freeze the window at 20:00, then offer 5 min easy. |
| Score | 0.75 × best contiguous, fully observed 60-second mean. Windows may span steps and include the last partial step. | 0.95 × mean of valid one-second power buckets inside the scored effort. |

Ramp validity requires three complete steps, full coverage in the final 60 seconds, and a rider-confirmed exhaustion finish. Abort, clipping, lost control or a break in continuous effort invalidates the result. Normal successful control latency at a ramp boundary must not create artificial holes in the measured stream. Use a continuous monotonic time axis for scoring across those acknowledgments; record transition latency. Invalidate on command failure, timeout or an actual interruption. Retain the confirmed-target timeline separately.

For the 20-minute effort require at least 1,140 valid seconds and no run of four missing seconds. Any pause, loss of required mode, sleep or disconnect during the scored effort invalidates scoring even with adequate coverage. Missing cadence alone is allowed. Disable this test if manual resistance cannot be verified. Preserve the partial activity with a specific reason whenever either test is invalid.

Keep the unrounded estimate. Display nearest whole watts. Present Accept and Keep Current. Apply a valid real result to future rides once, in a transaction keyed by test ID. Simulation cannot change the rider’s real FTP.

### 8. Recording, recovery and export

| Record | Minimum fields and invariants |
| --- | --- |
| Session | Stable UUID, start UTC, terminal state, source (real/simulated), preset ID/revision and snapshot, FTP at start, elapsed/active durations, trainer model and firmware when available. |
| Sample | Session ID and unique elapsed-second index, active offset or null, step index or null, measured watts or null, optional cadence, requested and acknowledged watts. Preserve genuine zeroes. |
| Event | Ordered session sequence, elapsed offset, event type and relevant command result, transition or interruption reason. |
| Test and settings | Protocol/version, parameters, scored bounds, coverage, result or invalid reason, acceptance state and current FTP provenance. |

Bucket readings by monotonic arrival in half-open one-second bins. Average multiple readings within a bin, then weight each valid active bin equally for ride and interval averages. Persist samples, events and checkpoint in one transaction every five seconds and on pause/end. Use stable keys for retry. Finalize idempotently. A recording failure pauses the ride and attempts unloading. If storage stays unavailable, show which data is durable. On next launch, expose unfinished rides through their last committed checkpoint as interrupted; never restart a load automatically.

Export chronological CSV with a header, elapsed seconds, active seconds, step, requested watts, acknowledged watts, actual watts and cadence. Use empty fields for missing values. Write to a temporary file and replace the destination atomically. Keep the database in Application Support; version migrations and test them on existing histories. Keep IDs and personal paths out of exports and public bug reports.

### 9. Delivery milestones and release evidence

| Deliverable | Definition of done |
| --- | --- |
| 1 · Runnable simulated ride | A clean checkout opens in Xcode with a shared scheme. Workouts use the bundled JSON. The first runnable slice in section 1 passes offline, including saved history. |
| 2 · Trainer and ride screen | Both adapters run through the same engine and Ridgeline view. Exercise pending, pause, resume, end, denial, stale telemetry and reconnect using the simulator. |
| 3 · Tests and recording | Both FTP protocols work end to end in simulation. Add migrations, CSV, per-interval history and explicit recording-failure states. |
| 4 · Public handoff | README includes exact build/run/test commands, Bluetooth permissions, simulator steps, supported versions and known limitations. CI validates the catalog and builds/tests the shared macOS scheme without a device or signing secret. |
| 5 · Integrated hardware ride | Run a preset on the CORE with Wi-Fi off. Record app revision, macOS and firmware. Verify actual resistance changes, unload, reconnect, and manual-resistance capability separately. Report observed results; leave unexercised capabilities marked pending. |

**Regression cases to automate**

1. Decode all eight preset durations and preserve repeated-set recovery only between sets. Reject bad units and malformed durations. Verify the worked frame and target-clipping example above.
2. Use a fake clock across an interval boundary, a 30-second pause, and a system wall-clock change. Remaining active time must agree with the recorded intervals.
3. Drop an acknowledgment; issue End during the timeout; deliver the old indication after reconnect. Expect one saved session and zero subsequent hard-target commands.
4. Inject two power readings in one second, an empty second, a zero watt reading, and a truncated indoor-bike packet. The chart, averages and CSV must agree on all four.
5. Ramp fixture: three complete steps and an early partial step, best valid rolling minute 260 W, valid exhaustion → 195 W. Repeat as Abort and with missing data in the final minute → no score.
6. Twenty-minute fixture: 220 W mean → 209 W. Accept 1,140 populated buckets with isolated missing seconds. Reject 1,139 buckets, four consecutive missing seconds, or loss of manual mode.
7. Force quit after a committed checkpoint, retry finalization, simulate a disk-write failure, and interrupt an export. Preserve committed samples, one history record and the prior export file.
8. Accept the same FTP result twice and decline another. Only one effective change survives relaunch; past sessions retain their original FTP. A simulated test never updates the real setting.

**Agent completion report.** Return the build and test commands actually run, their outcomes, the implemented capabilities, and the remaining platform or hardware checks. Include a screenshot of the worked frame and instructions to reproduce it. Keep the public repository free of personal schedules, serial numbers, pairing identifiers and real ride logs.

### References

Use the Bluetooth specification for characteristic formats and Wahoo's release notes for model support. The existing projects are behavioral references for independent implementation.

- [Bluetooth SIG Fitness Machine Service 1.0.1](https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0-1/)
- [Wahoo CORE firmware release notes](https://support.wahoofitness.com/hc/en-us/articles/360000217839-KICKR-CORE-Firmware-Release-Notes)
- [Apple Core Bluetooth](https://developer.apple.com/documentation/corebluetooth)
- [TrainerRoad ramp scoring convention](https://support.trainerroad.com/hc/trainerroad-support/articles/360006903031-ramp-test-faqs) and [20-minute FTP reliability](https://pubmed.ncbi.nlm.nih.gov/31952081/)
- [Auuki](https://github.com/dvmarinoff/Auuki), [GoldenCheetah](https://github.com/GoldenCheetah/GoldenCheetah) and [Serpentine](https://github.com/chrisperkles/serpentine)
